defmodule Kanban.Tasks.AgentWorkflow.OwnerRelease do
  @moduledoc """
  A board owner releasing a task another member's agent holds.

  It authorizes the owner, then moves the task exactly as an unclaim does:
  the transaction and the after-commit side effects are
  `Kanban.Tasks.AgentWorkflow.Claiming`'s own. Releasing another member's
  claim adds a `task_released_by_owner` audit row, holding ids only, and tells
  the assignee the board owner released it. The agent learns on its next
  heartbeat, which `Kanban.AgentActivity` answers `claim_released`.

  Only a task held in Doing is released, whether it is in progress, Blocked or
  Open (`Kanban.Tasks.ClaimHolder.releasable?/2`). `unclaim_task/3` lets its
  assignee release a task in Review, but an owner release refuses it.

  The claim the owner confirmed is its time and its assignee. The two are
  compared before the release, and the row is checked again under its lock, so
  a task given to someone else is refused with `:claim_changed` at either
  point (D531).

  Not a public entry point. `Kanban.Tasks.AgentWorkflow` owns the public API
  and its documentation, and delegates `release_task_as_owner/3` here; callers
  outside the agent workflow call the facade, never this module.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.Boards
  alias Kanban.Boards.Board
  alias Kanban.Notifications.Events
  alias Kanban.Repo
  alias Kanban.Tasks.AgentWorkflow.Claiming
  alias Kanban.Tasks.AgentWorkflow.Support
  alias Kanban.Tasks.ClaimHolder
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim

  @doc false
  def release_task_as_owner(scope, task, confirmed \\ nil)

  def release_task_as_owner(%Scope{user: %{id: user_id} = owner}, %Task{id: task_id}, confirmed)
      when is_integer(user_id) do
    # Access is checked before claim state, so a caller who is not the owner
    # learns nothing about the task, not even whether it exists.
    with {:ok, task} <- fetch_as_owner(task_id, user_id),
         :ok <- ensure_held_in_doing(task),
         :ok <- ensure_same_claim(task, confirmed) do
      release(task, owner)
    end
  end

  def release_task_as_owner(_scope, _task, _confirmed), do: {:error, :not_authorized}

  defp ensure_same_claim(_task, nil), do: :ok

  # The assignee can change without a new claim: the task's edit form keeps the
  # claim time (D531). A nil `assigned_to_id` was shown as nobody, and matches
  # only a task that still has nobody.
  defp ensure_same_claim(
         %Task{assigned_to_id: assignee} = task,
         %{claimed_at: %DateTime{} = claimed_at, assigned_to_id: assignee}
       ) do
    current = current_claim(task)
    if DateTime.compare(current, claimed_at) == :eq, do: :ok, else: {:error, :claim_changed}
  end

  defp ensure_same_claim(_task, %{claimed_at: _, assigned_to_id: _}),
    do: {:error, :claim_changed}

  # Read as the live panel reads it: from the claim history, to the
  # microsecond, or from the task when it has none.
  defp current_claim(%Task{id: id, claimed_at: claimed_at}),
    do: [id] |> TaskClaim.latest_claims() |> Map.get(id, claimed_at)

  # Reloaded from the database: the board is the one of the task's column, never
  # one the caller supplies.
  defp fetch_as_owner(task_id, user_id) do
    with %Task{} = task <- Repo.get(Task, task_id),
         task = Repo.preload(task, [:column, :assigned_to]),
         :owner <- Boards.get_user_access(task.column.board_id, user_id) do
      {:ok, task}
    else
      _ -> {:error, :not_authorized}
    end
  end

  defp ensure_held_in_doing(%Task{archived_at: nil} = task) do
    if ClaimHolder.releasable?(task, task.column.name), do: :ok, else: {:error, :not_claimed}
  end

  defp ensure_held_in_doing(_task), do: {:error, :not_claimed}

  # A board with no Ready column is refused here for both paths, since
  # `unclaim_task/3` expects one.
  defp release(task, owner) do
    case Support.get_column_by_name(task.column.board_id, "Ready") do
      nil -> {:error, :column_not_found}
      ready_column -> release_to(task, owner, ready_column)
    end
  end

  # The owner's own claim is an ordinary unclaim.
  defp release_to(%Task{assigned_to_id: id} = task, %{id: id} = owner, _ready_column),
    do: Claiming.unclaim_own(task, owner, nil)

  defp release_to(task, owner, ready_column) do
    with {:ok, released} <- Claiming.perform_unclaim_transaction(task, ready_column) do
      audit(task, owner)
      notify = &Events.task_released_by_owner(&1, owner)
      {:ok, Claiming.after_unclaim(released, task, owner, nil, notify)}
    end
  end

  defp audit(task, owner) do
    board_id = task.column.board_id

    metadata =
      [
        user_id: owner.id,
        organization_id: organization_id(board_id),
        board_id: board_id,
        task_id: task.id,
        assignee_user_id: task.assigned_to_id
      ]
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)

    AuditLog.event(:task_released_by_owner, metadata)
  end

  # The Organization of the board's workspace, so the row is listed in that
  # Organization's audit log; nil for a board outside any Organization.
  defp organization_id(board_id) do
    from(b in Board,
      join: w in assoc(b, :workspace),
      where: b.id == ^board_id,
      select: w.organization_id
    )
    |> Repo.one()
  end
end
