defmodule Kanban.Tasks.AgentWorkflow.Claiming do
  @moduledoc """
  The claim lifecycle of the agent workflow: claiming a task (the next
  available one, or a specific one by identifier) and releasing a claim.

  A claim records its move from Ready to Doing, and an unclaim its move back
  to Ready, as a `task_history` move row
  (`Kanban.Tasks.History.record_move/3`), inside the transaction that moves
  the task, so a refused or failed move records nothing. Both place the task's
  parent goal once that transaction has committed, so the placement waits for
  the column locks it needs in their order and holds none of the move's.

  `Kanban.Tasks.AgentWorkflow.OwnerRelease` reuses the unclaim's transaction
  and side effects (`perform_unclaim_transaction/2`, `after_unclaim/5`), so an
  owner's release and an agent's unclaim cannot drift.

  Not a public entry point. `Kanban.Tasks.AgentWorkflow` owns the public API,
  its defaults and its documentation, and delegates `claim_next_task/6`,
  `unclaim_task/3`, `claim_duration_seconds/0` and `waiting_claim_seconds/0`
  here with every argument; callers outside the agent workflow call the facade,
  never this module.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.AgentActivity.UserWait
  alias Kanban.ChangesetText
  alias Kanban.Hooks
  alias Kanban.Notifications.Events
  alias Kanban.Repo
  alias Kanban.Tasks.AgentName
  alias Kanban.Tasks.AgentQueries
  alias Kanban.Tasks.AgentWorkflow.Support
  alias Kanban.Tasks.Broadcaster
  alias Kanban.Tasks.ClaimHolder
  alias Kanban.Tasks.Dependencies
  alias Kanban.Tasks.Goals
  alias Kanban.Tasks.History
  alias Kanban.Tasks.LockedGoalPlacement
  alias Kanban.Tasks.Positioning
  alias Kanban.Tasks.Queries
  alias Kanban.Tasks.Reopening
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim
  alias Kanban.Tasks.TaskTelemetry

  require Logger

  # How long a claim lasts: from the claim, and from each heartbeat the
  # holder sends (`Kanban.AgentActivity`).
  @claim_duration_seconds 60 * 60

  # How long a claim lasts from the start of a wait for the user
  # (`Kanban.AgentActivity.UserWait`), whatever is reported during the wait.
  @waiting_claim_seconds 4 * 60 * 60

  @doc false
  def claim_duration_seconds, do: @claim_duration_seconds

  @doc false
  def waiting_claim_seconds, do: @waiting_claim_seconds

  @doc false
  def claim_next_task(agent_capabilities, user, board_id, task_identifier, agent_name, claimed_by) do
    if Support.board_write_access?(board_id, user) do
      # Sanitised here, before the update_all in run_claim_transaction, which
      # runs no changeset that could validate it.
      claimed_by = AgentName.sanitize(claimed_by || agent_name)
      agent = %{name: agent_name, claimed_by: claimed_by}
      do_claim_next_task(agent_capabilities, user, board_id, task_identifier, agent)
    else
      {:error, :not_authorized}
    end
  end

  defp do_claim_next_task(agent_capabilities, user, board_id, task_identifier, agent) do
    task =
      if task_identifier do
        AgentQueries.get_specific_task_for_claim(
          task_identifier,
          agent_capabilities,
          board_id,
          user.id
        )
      else
        AgentQueries.get_next_task(agent_capabilities, board_id, user.id)
      end

    case task do
      nil ->
        if task_identifier do
          claim_failure_for_specific_task(task_identifier, board_id, user.id)
        else
          {:error, :no_tasks_available}
        end

      task ->
        perform_claim(task, user, board_id, agent)
    end
  end

  # When a specific identifier is requested but the assignment-aware query
  # returns nil, distinguish "this task is assigned to a different user" from
  # "this task does not exist / is not eligible for any agent". The unfiltered
  # lookup tells us if the row exists and who owns it.
  #
  # Capabilities are intentionally passed as `[]` here so this disambiguation
  # step never hides an assignment conflict behind a capability filter — we
  # are answering "is this row assigned to someone else?", not "is the caller
  # capable of claiming it?".
  defp claim_failure_for_specific_task(task_identifier, board_id, user_id) do
    case AgentQueries.get_specific_task_for_claim(task_identifier, [], board_id) do
      %{assigned_to_id: assigned_id} when not is_nil(assigned_id) and assigned_id != user_id ->
        {:error, :assigned_to_other_user}

      _ ->
        {:error, :no_tasks_available}
    end
  end

  defp perform_claim(task, user, board_id, agent) do
    board = Repo.get!(Kanban.Boards.Board, board_id)
    doing_column = Support.get_column_by_name(board_id, "Doing")
    now = DateTime.utc_now()
    expires_at = DateTime.add(now, @claim_duration_seconds, :second)
    claim = %{now: now, expires_at: expires_at, claimed_by: agent.claimed_by}

    task
    |> run_claim_transaction(user, doing_column, claim)
    |> handle_claim_result(task, board, board_id, doing_column, agent.name)
    |> TaskTelemetry.claimed(user.id, board_id)
  end

  defp run_claim_transaction(task, user, doing_column, %{now: now} = claim) do
    Repo.transaction(fn ->
      next_position = Positioning.get_next_position_locked(doing_column)

      # The atomic update_query carries the assignment predicate so that a
      # concurrent claim attempt by a different user cannot race past an
      # Elixir-level guard while the row is still :open. It also requires the
      # task to still be in the column it was found in, so a card a person
      # drags out of Ready while the claim runs stays where they put it. If 0
      # rows update, disambiguate the failure by inspecting the row inside the
      # same transaction.
      update_query =
        from(t in Task,
          where: t.id == ^task.id and t.column_id == ^task.column_id,
          where: t.status == :open or (t.status == :in_progress and t.claim_expires_at < ^now),
          where: is_nil(t.assigned_to_id) or t.assigned_to_id == ^user.id
        )

      placed = [column_id: doing_column.id, position: next_position]

      case Repo.update_all(update_query, set: placed ++ claimed_fields(task, user, claim)) do
        {1, _} ->
          # Claim history outlives the claim, so a later reader can tell this
          # claim happened even after an unclaim or a release clears it.
          {:ok, claim_id} = TaskClaim.record(task.id, now)
          # The task was found in this column (the update above required it).
          History.record_move(task, task.column, doing_column)
          {:claimed, claim_id}

        {0, _} ->
          Repo.rollback(claim_zero_row_reason(task.id, user.id))
      end
    end)
  end

  # What the claim sets on the row. An earlier completion is cleared and written to
  # the task's history, so this runs inside the claim's transaction.
  defp claimed_fields(task, user, claim) do
    given_up = Reopening.take_over(task)

    held = [
      status: :in_progress,
      claimed_at: claim.now,
      claim_expires_at: claim.expires_at,
      claimed_by_agent: claim.claimed_by,
      last_signal_at: claim.now,
      assigned_to_id: user.id,
      updated_at: claim.now
    ]

    held ++ UserWait.cleared() ++ Map.to_list(given_up)
  end

  # The claimed task carries its claim's id (the virtual `claim_id`), so the
  # claim response can name the claim without changing this tuple's shape.
  defp handle_claim_result(
         {:ok, {:claimed, claim_id}},
         task,
         board,
         board_id,
         _doing_column,
         agent_name
       ) do
    updated_task = %{Queries.get_task_for_view!(task.id) | claim_id: claim_id}

    Goals.update_parent_goal_position_locked(updated_task)

    Phoenix.PubSub.broadcast(
      Kanban.PubSub,
      "board:#{board_id}",
      {:task_updated, updated_task}
    )

    # The board-topic broadcast above only reaches board LiveViews. The agents
    # surface subscribes to the board-scoped "agents:#{board_id}" topic, so
    # notify it directly — mirroring the completion path — otherwise a claim
    # never reaches the agent activity feed live and only appears after some
    # later event triggers a refresh (or a manual reload).
    Broadcaster.broadcast_agent_event(updated_task, :task_claimed, board_id)
    Broadcaster.emit_webhook(updated_task, :task_claimed, board_id)

    {:ok, hook_info} = Hooks.get_hook_info(updated_task, board, "before_doing", agent_name)
    {:ok, updated_task, hook_info}
  end

  defp handle_claim_result({:error, :no_tasks_available}, _task, _board, _board_id, _col, _agent),
    do: {:error, :no_tasks_available}

  defp handle_claim_result(
         {:error, :assigned_to_other_user},
         _task,
         _board,
         _board_id,
         _col,
         _agent
       ),
       do: {:error, :assigned_to_other_user}

  # After the atomic update_all returns 0 rows, inspect the live row to decide
  # whether the failure was caused by a competing claim/state change
  # (:no_tasks_available) or by a non-matching assignment
  # (:assigned_to_other_user).
  defp claim_zero_row_reason(task_id, user_id) do
    case Repo.get(Task, task_id) do
      %Task{assigned_to_id: assigned_id}
      when not is_nil(assigned_id) and assigned_id != user_id ->
        :assigned_to_other_user

      _ ->
        :no_tasks_available
    end
  end

  # The API's unclaim has one answer for a task no longer held as it was read,
  # whatever changed.
  @doc false
  def unclaim_task(task, user, reason) do
    with {:error, :claim_changed} <- unclaim_own(task, user, reason),
         do: {:error, :not_claimed}
  end

  # The unclaim itself, for the owner release too, which tells its caller that
  # the claim changed.
  @doc false
  def unclaim_own(task, user, reason) do
    task = Repo.preload(task, [:column, :assigned_to])

    case unclaim_refusal(task, user, reason) do
      nil ->
        ready_column = Support.get_column_by_name(task.column.board_id, "Ready")

        case perform_unclaim_transaction(task, ready_column) do
          {:ok, updated_task} ->
            notify = &Events.task_unclaimed(&1, user, reason)
            {:ok, after_unclaim(updated_task, task, user, reason, notify)}

          {:error, refusal} ->
            {:error, refusal}
        end

      refusal ->
        refusal
    end
  end

  defp unclaim_refusal(task, user, reason) do
    cond do
      not unclaimable?(task) ->
        {:error, :not_claimed}

      task.assigned_to_id != user.id ->
        {:error, :not_authorized}

      # D109: live board-write re-check (W1430 in-depth), matching claim/complete.
      # An assignee who lost :owner/:modify access (and whose token escaped
      # revocation) can no longer unclaim.
      not Support.board_write_access?(task.column.board_id, user) ->
        {:error, :not_authorized}

      not ChangesetText.storable?(reason) ->
        {:error, ChangesetText.unstorable_changeset(:reason)}

      true ->
        nil
    end
  end

  # The edit form can set a held task to Blocked or Open, and tasks nobody holds
  # have those statuses too, so its claim and column decide (D530).
  defp unclaimable?(%Task{status: :in_progress}), do: true
  defp unclaimable?(%Task{} = task), do: ClaimHolder.held?(task)

  # The move itself, shared by `unclaim_task/3` and
  # `Kanban.Tasks.AgentWorkflow.OwnerRelease`, which do their own authorization
  # first. `task` carries its `:column`; a task no longer held as it was read
  # rolls back with the reason of `Support.check_claim_under_lock/1`.
  @doc false
  def perform_unclaim_transaction(task, ready_column) do
    Repo.transaction(fn ->
      next_position = Positioning.get_next_position_locked(ready_column)

      with :ok <- Support.check_claim_under_lock(task),
           {:ok, updated_task} <-
             task |> unclaimed(ready_column, next_position) |> Repo.update() do
        # Recorded as the claim records its move to Doing: the task history
        # shows it and the app's in_column_since reads it.
        History.record_move(updated_task, task.column, ready_column)
        updated_task
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  defp unclaimed(task, ready_column, position) do
    task
    |> Ecto.Changeset.change(Reopening.give_up(task))
    |> Ecto.Changeset.change(%{
      status: Dependencies.status_when_released(task, ready_column),
      claimed_at: nil,
      claim_expires_at: nil,
      claimed_by_agent: nil,
      last_signal_at: nil,
      assigned_to_id: nil,
      column_id: ready_column.id,
      position: position
    })
    |> UserWait.clear()
  end

  # The after-commit side effects of an unclaim, shared with the owner release.
  # `task` is the row before the release cleared it, so the event and telemetry
  # name the agent that held the claim. `notify` receives `task` and sends the
  # path's own notification. Returns the released task, preloaded.
  @doc false
  def after_unclaim(updated_task, task, user, reason, notify) do
    LockedGoalPlacement.place_after_release(updated_task)

    updated_task =
      updated_task
      |> with_stored_position()
      |> Repo.preload([:column, :assigned_to, :created_by])

    Logger.info(
      "Task #{task.id} unclaimed by user #{user.id}. Reason given: #{reason_given?(reason)}"
    )

    Phoenix.PubSub.broadcast(
      Kanban.PubSub,
      "board:#{task.column.board_id}",
      {:task_updated, updated_task}
    )

    Broadcaster.broadcast_agent_event(task, :task_unclaimed, task.column.board_id)
    notify.(task)
    Broadcaster.emit_webhook(updated_task, :task_unclaimed, task.column.board_id)
    TaskTelemetry.unclaimed(task, user.id, task.column.board_id, reason_given?(reason))
    updated_task
  end

  # A goal placed above its task in Ready moved the task down after it was read.
  # A task that has left the column since keeps the position it was given.
  defp with_stored_position(%Task{parent_id: nil} = task), do: task

  defp with_stored_position(%Task{id: id, column_id: column_id} = task) do
    stored =
      from(t in Task, where: t.id == ^id and t.column_id == ^column_id, select: t.position)
      |> Repo.one()

    %{task | position: stored || task.position}
  end

  # Only whether a reason was given reaches telemetry and the log, never the
  # reason.
  defp reason_given?(reason) when is_binary(reason), do: String.trim(reason) != ""
  defp reason_given?(_reason), do: false
end
