defmodule Kanban.AgentActivity.LatestEvents do
  @moduledoc """
  The newest step and hook events across every board a user can read, for the
  wall's Latest activity list (Live Agent View design, section 8).

  Call it as `Kanban.AgentActivity.list_latest/2`.

  ## What is left out

  A skipped step, which the design does not list, and the steps
  `Kanban.Agents.LatestActivity` shows from the task's own times instead
  (`LatestActivity.moment_steps/0`). They are left out in the query, so they
  never use up the limit.

  ## One query, read from the reader's own tasks

  The newest N events belong to at most N tasks, and those tasks are among the
  N whose own latest event is newest. So the query takes each readable task's
  latest event, keeps the N newest of those tasks, then takes the N newest
  events of each. Both steps read the `(task_id, occurred_at)` index, so the
  events of boards the user cannot read are never touched, however many there
  are. An index on `occurred_at` would instead walk everyone's events until it
  found enough of this user's.
  """

  import Ecto.Query, only: [from: 2, subquery: 1]

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.Agents.LatestActivity
  alias Kanban.Queries.BoardScope
  alias Kanban.Repo
  alias Kanban.Tasks.Task

  @typedoc "One event with its task's identity; for `after_goal` the task is the goal."
  @type row :: %{
          id: integer(),
          task_id: integer(),
          identifier: String.t(),
          title: String.t(),
          claimed_by_agent: String.t() | nil,
          assigned_to_id: integer() | nil,
          agent_name: String.t() | nil,
          owner_id: integer() | nil,
          step: String.t(),
          state: String.t(),
          attempt: integer() | nil,
          duration_ms: integer() | nil,
          reason_code: String.t() | nil,
          failed_command: String.t() | nil,
          source: String.t(),
          occurred_at: DateTime.t()
        }

  @doc "See `Kanban.AgentActivity.list_latest/2`."
  @spec list(Scope.t(), keyword()) :: [row()]
  def list(%Scope{user: nil}, _opts), do: []

  def list(%Scope{} = scope, opts) do
    limit = limit(opts[:limit])

    from(t in subquery(active_tasks(scope, opts[:board_id], limit)),
      as: :task,
      inner_lateral_join: e in subquery(newest_events(limit)),
      on: true,
      order_by: [desc: e.occurred_at, desc: e.id],
      limit: ^limit,
      select: %{
        id: e.id,
        task_id: t.id,
        identifier: t.identifier,
        title: t.title,
        claimed_by_agent: t.claimed_by_agent,
        assigned_to_id: t.assigned_to_id,
        agent_name: e.agent_name,
        owner_id: e.owner_id,
        step: e.step,
        state: e.state,
        attempt: e.attempt,
        duration_ms: e.duration_ms,
        reason_code: e.reason_code,
        failed_command: e.failed_command,
        source: e.source,
        occurred_at: e.occurred_at
      }
    )
    |> Repo.all()
  end

  # The list never holds more than LatestActivity.limit/0 entries, so neither
  # does the read.
  defp limit(nil), do: LatestActivity.limit()
  defp limit(limit) when is_integer(limit), do: limit |> max(1) |> min(LatestActivity.limit())

  # The readable tasks with the newest latest events. The board is the task's
  # current one, not the one stored on the event, so a moved task follows its
  # board. Goals are included: an after_goal outcome is stored on the goal.
  defp active_tasks(scope, board_id, limit) do
    from(t in Task,
      as: :task,
      join: c in assoc(t, :column),
      as: :column,
      inner_lateral_join: e in subquery(newest_events(1)),
      on: true,
      order_by: [desc: e.occurred_at, desc: e.id],
      limit: ^limit,
      select: map(t, [:id, :identifier, :title, :claimed_by_agent, :assigned_to_id])
    )
    |> on_board(board_id)
    |> BoardScope.apply_board_scope(scope)
  end

  # Any other value raises rather than widening the read to every board.
  defp on_board(query, nil), do: query

  defp on_board(query, board_id) when is_integer(board_id),
    do: from([column: c] in query, where: c.board_id == ^board_id)

  # The parent task's newest listed events. No reason text is selected.
  defp newest_events(limit) do
    from(e in ActivityEvent,
      where: e.task_id == parent_as(:task).id,
      where: e.state != "skipped" and e.step not in ^LatestActivity.moment_steps(),
      order_by: [desc: e.occurred_at, desc: e.id],
      limit: ^limit,
      select:
        map(e, [
          :id,
          :agent_name,
          :owner_id,
          :step,
          :state,
          :attempt,
          :duration_ms,
          :reason_code,
          :failed_command,
          :source,
          :occurred_at
        ])
    )
  end
end
