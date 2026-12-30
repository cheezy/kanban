defmodule Kanban.Agents.UpNext do
  @moduledoc """
  What the Up next card of the Agents page shows (W3372): the tasks in Ready that an
  agent can start, in the order agents take them, and those that cannot start yet, each
  with what it waits for.

  The rules are `Kanban.Tasks.AgentQueries`' own, so the card and the agents agree: on
  one board its first ready task is the one `Kanban.Tasks.AgentQueries.get_next_task/4`
  gives an agent with every capability. That function answers for one board. Over
  several boards the tasks are put in one list by the same order: priority, then
  position, then id.

  Only AI optimized boards count (D535): no agent can connect to another board, so its
  tasks are in neither list. The setting is read with the tasks each time.

  A goal, a task marked for a person and an archived task are in neither list, nor is a
  task whose claim still runs. A task assigned to a person is ready, and its row says to
  whom, since only that person's agents can take it. One that nobody's agents can take is
  in neither list: its person is disabled or may no longer change the board, or it is
  assigned to nobody on a board where no enabled person may change tasks (D535). Such a
  task in progress still holds its files. Disabling or enabling an account causes no read
  of its own, so an open page shows it at the next one.

  A task in Ready that somebody saved as In Progress or Completed is never handed out, so
  it is with those that cannot start, until its status is corrected (D536).

  A task that waits for an archived task that was never completed cannot start either,
  and says so, since nobody will finish that one (D546). A completed one counts as done,
  archived or not. When a task waits for several, its row names the first of each state:
  unfinished, archived, and no longer on the board.

  A read takes two queries whatever the number of boards and tasks: the tasks somebody
  works on, whose files no other task can have, and the tasks in Ready. When one of the
  rows shown waits for another task, a third reads those tasks' titles and states.
  """

  import Ecto.Query, only: [from: 2, join: 5, subquery: 1, where: 3]

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Boards.Assignable
  alias Kanban.Boards.Board
  alias Kanban.Columns
  alias Kanban.Columns.Column
  alias Kanban.Queries.BoardScope
  alias Kanban.Repo
  alias Kanban.Tasks.AgentQueries
  alias Kanban.Tasks.ClaimHolder
  alias Kanban.Tasks.Task
  alias Kanban.Workspaces.Policy

  @limit 3
  @row_keys [:id, :identifier, :title, :type, :priority, :board_id, :assigned_to]

  @typedoc """
  Why a task cannot start: its status In Progress without a claim, or Completed, whatever
  else it waits for; the first unfinished task it waits for; the first archived one; a
  task it waits for that is not on its board; its status Blocked with nothing left to
  wait for; or the task in progress it shares a file with.
  """
  @type reason ::
          :in_progress
          | :completed
          | {:waiting_for, named_task()}
          | {:waiting_for_archived, named_task()}
          | :waiting_for_missing
          | :blocked
          | {:shares_files, map()}

  @type named_task :: %{identifier: String.t(), title: String.t()}

  @typedoc """
  A task. Only one that cannot start has a `reason`, and only one that waits for tasks in
  more than one state has `also`, the reasons after the first.
  """
  @type row :: %{
          required(:id) => integer(),
          required(:identifier) => String.t(),
          required(:title) => String.t(),
          required(:type) => :work | :defect,
          required(:priority) => atom(),
          required(:board_id) => integer(),
          required(:assigned_to) => map(),
          optional(:reason) => reason(),
          optional(:also) => [reason()]
        }

  @typedoc """
  The card: both counts, and the first tasks of each list. `board_id`, `task_ids` and
  `dependencies` are for `changed_by?/2`.
  """
  @type t :: %{
          board_id: integer() | nil,
          ready_count: non_neg_integer(),
          ready: [row()],
          blocked_count: non_neg_integer(),
          blocked: [row()],
          task_ids: MapSet.t(integer()),
          dependencies: MapSet.t(String.t())
        }

  @doc "The most tasks each of the two lists holds."
  @spec limit() :: pos_integer()
  def limit, do: @limit

  @doc """
  The card over the AI optimized boards `scope`'s user can see, or the one of them that
  `board_id` names. It is empty when there is no such board. A scope without a user has
  no card.
  """
  @spec read(Scope.t() | nil, integer() | nil) :: t() | nil
  def read(scope, board_id \\ nil)

  def read(%Scope{user: %User{}} = scope, board_id) do
    restrict =
      &(&1
        |> BoardScope.apply_board_scope(scope)
        |> on_ai_optimized_boards()
        |> on_board(board_id))

    # In this order, as when a task is handed out: a task claimed between the two reads
    # is then in neither, and never in conflict with itself.
    held = AgentQueries.held_tasks(restrict)
    rows = AgentQueries.ready_rows(restrict, &with_a_taker(&1, scope))

    rows
    |> lists(held, restrict)
    |> Map.merge(watched(rows, held))
    |> Map.put(:board_id, board_id)
  end

  def read(_scope, _board_id), do: nil

  defp lists(rows, held, restrict) do
    {ready, blocked} = split(rows, held)

    %{
      ready_count: length(ready),
      ready: ready |> Enum.take(@limit) |> Enum.map(&Map.take(&1, @row_keys)),
      blocked_count: length(blocked),
      blocked: blocked |> Enum.take(@limit) |> named(restrict)
    }
  end

  # The rows that can start, and the others each with its reason.
  defp split(rows, held) do
    held_by_board = Enum.group_by(held, & &1.board_id)
    reasons = Enum.map(rows, &{&1, reason(&1, Map.get(held_by_board, &1.board_id, []))})

    {for({row, nil} <- reasons, do: row), Enum.reject(reasons, &match?({_row, nil}, &1))}
  end

  # The tasks whose change can alter the card. With nothing in Ready there is none: a
  # task in progress then holds nothing up.
  defp watched([], _held), do: %{task_ids: MapSet.new(), dependencies: MapSet.new()}

  defp watched(rows, held) do
    %{
      task_ids: MapSet.new(rows ++ held, & &1.id),
      dependencies: rows |> Enum.flat_map(&(&1.dependencies || [])) |> MapSet.new()
    }
  end

  @doc """
  Whether a change to a task can change `up_next`, so that it has to be read again:
  the task is on the card, is one a listed task waits for or shares files with, or has
  just come to a column where it could be one of those. Goals, a person's tasks and
  work in the Backlog cause no read. Given a column, whether a new order of its tasks can:
  it is the Ready column of a board on the card.
  """
  @spec changed_by?(t() | nil, Task.t() | Column.t()) :: boolean()
  def changed_by?(nil, _change), do: false

  def changed_by?(up_next, %Column{} = column),
    do: up_next.board_id in [nil, column.board_id] and Columns.named?(column, "Ready")

  def changed_by?(up_next, %Task{} = task) do
    task.id in up_next.task_ids or
      (task.identifier in up_next.dependencies and not elsewhere?(up_next, task)) or
      comes_in?(up_next, task)
  end

  # Boards number their tasks alike, so another board can have the same identifier.
  defp elsewhere?(%{board_id: shown}, %Task{column: %Column{board_id: on}}),
    do: shown not in [nil, on]

  defp elsewhere?(_up_next, _task_without_its_column), do: false

  defp comes_in?(up_next, %Task{archived_at: nil, column: %Column{} = column} = task) do
    up_next.board_id in [nil, column.board_id] and
      (takes_a_place?(task, column) or
         (MapSet.size(up_next.task_ids) > 0 and holds_files?(task, column)))
  end

  defp comes_in?(_up_next, _task), do: false

  defp takes_a_place?(%{type: type, human_task: human?}, column),
    do: type != :goal and not human? and Columns.named?(column, "Ready")

  # As `AgentQueries.held_tasks/1`.
  defp holds_files?(%{type: :goal}, _column), do: false

  defp holds_files?(%{status: status} = task, column) do
    (status == :in_progress or ClaimHolder.live?(task, DateTime.utc_now())) and
      (Columns.named?(column, "Doing") or Columns.named?(column, "Review"))
  end

  # The only boards an agent can connect to (`Kanban.ApiTokens` refuses the others).
  defp on_ai_optimized_boards(query) do
    join(query, :inner, [column: c], b in Board, on: b.id == c.board_id and b.ai_optimized_board)
  end

  # The tasks with somebody whose agents may take them: the person a task is assigned to,
  # or anyone who may be assigned on its board.
  defp with_a_taker(query, scope) do
    takers = scope.user.id |> Policy.accessible_board_ids() |> Assignable.board_assignees()
    boards = from(a in subquery(takers), select: a.board_id)

    from([t, column: c] in query,
      left_join: a in subquery(takers),
      as: :taker,
      on: a.board_id == c.board_id and a.user_id == t.assigned_to_id,
      where:
        not is_nil(a.user_id) or
          (is_nil(t.assigned_to_id) and c.board_id in subquery(boards))
    )
  end

  defp on_board(query, nil), do: query
  defp on_board(query, board_id), do: where(query, [column: c], c.board_id == ^board_id)

  # The status goes first when finishing what the task waits for would not free it.
  defp reason(%{barred_by: status}, _held) when status in [:in_progress, :completed], do: status
  defp reason(%{unmet: [_ | _] = identifiers}, _held), do: {:waiting_for, identifiers}
  defp reason(%{barred_by: :blocked}, _held), do: :blocked

  defp reason(row, held) do
    case AgentQueries.conflicting_task(row, held) do
      nil -> nil
      task -> {:shares_files, Map.take(task, [:identifier, :title])}
    end
  end

  # The rows, with the title and the state of each task they wait for. It is read on the
  # boards of the card, so a task the viewer cannot see is never named.
  defp named(blocked, restrict) do
    tasks = blocked |> waited_for() |> tasks_named(restrict)

    for {row, reason} <- blocked,
        do: row |> Map.take(@row_keys) |> Map.merge(reasons(reason, row.board_id, tasks))
  end

  defp waited_for(blocked),
    do: for({_row, {:waiting_for, names}} <- blocked, name <- names, uniq: true, do: name)

  defp tasks_named([], _restrict), do: %{}

  defp tasks_named(identifiers, restrict) do
    from(t in Task,
      join: c in assoc(t, :column),
      as: :column,
      where: t.identifier in ^identifiers,
      select:
        {{c.board_id, t.identifier}, not is_nil(t.archived_at),
         %{identifier: t.identifier, title: t.title}}
    )
    |> restrict.()
    |> Repo.all()
    |> Map.new(fn {key, archived?, task} ->
      {key, {if(archived?, do: :waiting_for_archived, else: :waiting_for), task}}
    end)
  end

  # An identifier holds on its own board only.
  defp reasons({:waiting_for, identifiers}, board_id, tasks) do
    identifiers
    |> Enum.map(&Map.get(tasks, {board_id, &1}, :waiting_for_missing))
    |> Enum.uniq_by(&state/1)
    |> case do
      [reason] -> %{reason: reason}
      [reason | also] -> %{reason: reason, also: also}
    end
  end

  defp reasons(reason, _board_id, _tasks), do: %{reason: reason}

  defp state({state, _task}), do: state
  defp state(state), do: state
end
