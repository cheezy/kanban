defmodule Kanban.AgentActivity do
  @moduledoc """
  Activity reports from the agent that holds a task's claim
  (`POST /api/tasks/:id/activity`).

  In this phase a report carries heartbeats only: proof that the claim holder
  is still working, so the apps stop showing a working agent as Stuck. An
  accepted heartbeat moves the task's `last_signal_at` to the server's
  receive time and stores nothing else: no event row, no `updated_at` bump, no
  board broadcast and no task history. Step events arrive in a later phase.

  ## Who may report

  Only the claim holder, decided without the agent name:

    * the token's user has write access (`:owner` or `:modify`) to the task's
      board, else `{:error, :not_authorized_write}`;
    * the report names the task's latest claim (`Kanban.Tasks.TaskClaim`) as
      `claim_id`. A missing id, the id of an earlier claim or of another
      task's claim is `{:error, :not_claim_holder}`;
    * that claim is still held: the task is claimed, in Doing or Review and
      not completed, else `{:error, :claim_released}`;
    * and it is held by the token's user, else `{:error, :not_claim_holder}`.

  A field error in the body is `{:error, {:invalid_event, errors}}`
  (`Kanban.AgentActivity.Report`). The claim's expiry is not extended here.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity.Report
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Columns.Column
  alias Kanban.Repo
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim

  @write_access [:owner, :modify]
  @claimed_columns ["doing", "review"]

  @type error ::
          :not_authorized_write
          | :not_claim_holder
          | :claim_released
          | {:invalid_event, Report.errors()}

  @doc """
  Records the activity report `params` from `scope`'s user on `task`, whose
  `:column` must be loaded.

  Returns `{:ok, %{accepted: n, directive: nil}}`, where `n` is the number of
  events accepted, or `{:error, reason}` with a reason listed in the
  moduledoc. Emits `[:kanban, :api, :agent_activity_recorded]` for an accepted
  report.
  """
  @spec record_events(Scope.t(), Task.t(), map()) ::
          {:ok, %{accepted: pos_integer(), directive: nil}} | {:error, error()}
  def record_events(%Scope{user: user}, %Task{column: %Column{}} = task, params)
      when is_map(params) do
    with :ok <- authorize(task, user),
         {:ok, report} <- Report.validate(params),
         :ok <- signal(task, user, report) do
      accepted(report.count)
    end
  end

  # The claim-holder check, then the write that repeats it.
  defp signal(task, user, %{claim_id: claim_id}) do
    with :ok <- holder(task, user, claim_id), do: touch(task, user, claim_id)
  end

  defp accepted(count) do
    Kanban.Telemetry.emit(
      [:kanban, :api, :agent_activity_recorded],
      %{count: count},
      %{step: :heartbeat, state: :none}
    )

    {:ok, %{accepted: count, directive: nil}}
  end

  defp authorize(%Task{column: %Column{board_id: board_id}}, user) do
    if Boards.get_user_access(board_id, user.id) in @write_access,
      do: :ok,
      else: {:error, :not_authorized_write}
  end

  defp holder(%Task{} = task, user, claim_id) do
    latest = TaskClaim.latest_id(task.id)

    cond do
      is_nil(claim_id) or claim_id != latest -> {:error, :not_claim_holder}
      not held?(task) -> {:error, :claim_released}
      task.assigned_to_id != user.id -> {:error, :not_claim_holder}
      true -> :ok
    end
  end

  defp held?(%Task{assigned_to_id: nil}), do: false
  defp held?(%Task{claimed_at: nil}), do: false
  defp held?(%Task{status: :completed}), do: false

  defp held?(%Task{column: %Column{name: name}}),
    do: Columns.normalize_name(name) in @claimed_columns

  # The write repeats the holder check in SQL, so a claim that ends or changes
  # hands between the check and the write updates no row. `update_all` sets
  # neither `updated_at` nor anything a broadcast listens to, and GREATEST
  # keeps racing heartbeats from moving `last_signal_at` backwards.
  defp touch(%Task{} = task, user, claim_id) do
    now = DateTime.utc_now()

    query =
      from(t in Task,
        where: t.id == ^task.id and t.assigned_to_id == ^user.id,
        where: not is_nil(t.claimed_at) and t.status != :completed,
        where:
          fragment(
            "(SELECT max(c.id) FROM task_claims AS c WHERE c.task_id = ?) = ?",
            t.id,
            ^claim_id
          ),
        update: [set: [last_signal_at: fragment("GREATEST(?, ?)", t.last_signal_at, ^now)]]
      )

    case Repo.update_all(query, []) do
      {1, _} -> :ok
      {0, _} -> recheck(task, user, claim_id)
    end
  end

  # The claim changed between the check and the write: answer with what the
  # task is now, and never accept a report the write refused.
  defp recheck(%Task{id: id}, user, claim_id) do
    query = from(t in Task, where: t.id == ^id, preload: :column)

    with %Task{} = task <- Repo.one(query),
         :ok <- holder(task, user, claim_id) do
      {:error, :claim_released}
    else
      nil -> {:error, :claim_released}
      error -> error
    end
  end
end
