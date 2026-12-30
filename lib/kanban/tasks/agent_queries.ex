defmodule Kanban.Tasks.AgentQueries do
  @moduledoc """
  Agent-specific task discovery queries.

  Provides read-only queries used by AI agents to find available work,
  filter by capabilities, check for file conflicts, and discover tasks
  by technology or verification steps.

  The rules that hand out tasks (what Ready holds, what can be claimed, the order,
  the dependencies and the shared files) are written once, here. `get_next_task/4`
  and `get_specific_task_for_claim/4` apply them to one board. The Up next card of the
  Agents page (`Kanban.Agents.UpNext`) reads them over several boards, through
  `ready_rows/2`, `held_tasks/1` and `conflicting_task/2`.
  """

  import Ecto.Query, warn: false

  alias Kanban.Columns
  alias Kanban.Columns.Column
  alias Kanban.Repo
  alias Kanban.Tasks.Task

  @typedoc "Limits a task query, whose column is bound as `:column`, to some boards."
  @type restrict :: (Ecto.Query.t() -> Ecto.Query.t())

  # The dependencies that no completed task of the same board has the identifier of,
  # in the order they are listed. `completed` is `completed_identifiers/1`.
  defmacrop unmet_dependencies(dependencies, board_id, completed) do
    quote do
      fragment(
        """
        ARRAY(
          SELECT dep.identifier
          FROM unnest(?) WITH ORDINALITY AS dep(identifier, place)
          WHERE (?, dep.identifier) NOT IN (?)
          ORDER BY dep.place
        )
        """,
        unquote(dependencies),
        unquote(board_id),
        subquery(unquote(completed))
      )
    end
  end

  # Whether a task's status alone keeps every agent from taking it, now and later. In
  # Progress does so without a claim only: with one, the task is an agent's until the
  # claim expires, and `claimable/0` from then on.
  defmacrop barred_by_status(task) do
    quote do
      unquote(task).status in [:blocked, :completed] or
        (unquote(task).status == :in_progress and is_nil(unquote(task).claim_expires_at))
    end
  end

  @doc """
  Returns tasks on the given board that modify a specific file.

  Uses PostgreSQL's @> (contains) operator with GIN index for fast lookups.
  `board_id` is required and scopes the results to a single board so the query
  can never leak tasks across board boundaries.
  """
  def get_tasks_modifying_file(board_id, file_path) do
    from(t in Task,
      join: c in assoc(t, :column),
      where: c.board_id == ^board_id,
      where:
        fragment(
          "EXISTS (SELECT 1 FROM jsonb_array_elements(?) elem WHERE elem->>'file_path' = ?)",
          t.key_files,
          ^file_path
        )
    )
    |> Repo.all()
  end

  @doc """
  Returns tasks on the given board that require a specific technology.

  Uses PostgreSQL's array contains operator. `board_id` is required and scopes
  the results to a single board.
  """
  def get_tasks_requiring_technology(board_id, tech) do
    from(t in Task,
      join: c in assoc(t, :column),
      where: c.board_id == ^board_id,
      where: fragment("? @> ?", t.technology_requirements, ^[tech])
    )
    |> Repo.all()
  end

  @doc """
  Returns tasks on the given board with command-based verification steps.

  `board_id` is required and scopes the results to a single board.
  """
  def get_tasks_with_automated_verification(board_id) do
    from(t in Task,
      join: c in assoc(t, :column),
      where: c.board_id == ^board_id,
      where:
        fragment(
          ~s|? @> '[{"step_type": "command"}]'::jsonb|,
          t.verification_steps
        )
    )
    |> Repo.all()
  end

  @doc """
  Gets the next task for an AI agent to work on.

  Returns the next available task from the "Ready" column using optimized filtering:
  1. Tasks in "Ready" column (the board's columns by index, the name matched as
     `Kanban.Columns.named?/2` matches it: case and surrounding whitespace ignored)
  2. Agent has all required capabilities (array operation)
  3. All dependencies completed (subquery check)
  4. No key_file conflicts with the tasks somebody works on in "Doing" or "Review"
     (`held_tasks/1`)
  5. Ordered by priority (descending), then position (ascending), then id, which
     decides only between two Ready columns of one board

  ## Priority-ordering guarantee

  Among the eligible tasks, the returned task is always the highest-priority
  one, ranked `critical > high > medium > low`; position (ascending) breaks ties
  within a priority band. Raising a task's priority (for example via
  `Kanban.Tasks.reprioritize_goal_unstarted/3`) therefore moves it ahead of
  lower-priority peers in the claim order on the next call. This guarantee is a
  contract the in-page intervention write paths rely on and is covered by
  regression tests in `test/kanban/tasks/agent_queries_test.exs`.

  Has status "open" (not claimed) OR has expired claim.
  Returns nil if no task available.

  When `user_id` is supplied, the result is restricted to tasks whose
  `assigned_to_id` is either `nil` or equal to `user_id`. When `user_id` is
  `nil`, no assignment filter is applied (legacy behavior).

  Options:

    * `:exclude` — task identifiers to leave out of the candidates (W3322),
      as `KanbanWeb.API.NextTaskExclude.parse/1` returns them. They are bound
      as one query parameter, and the query stays scoped to `board_id`, so an
      identifier from another board matches nothing. The order candidates are
      picked in does not change. An empty list (the default) filters nothing.
  """
  def get_next_task(agent_capabilities \\ [], board_id, user_id \\ nil, opts \\ []) do
    restrict = on_board(board_id)
    held = held_tasks(restrict)

    restrict
    |> claimable_tasks(agent_capabilities, user_id)
    |> filter_excluded(Keyword.get(opts, :exclude, []))
    |> agent_order()
    |> preload([:column, :assigned_to, :created_by, :labels])
    |> Repo.all()
    |> Enum.find(&is_nil(conflicting_task(&1, held)))
  end

  @doc """
  Gets a specific task for claiming by identifier, applying the same filters as get_next_task.

  When `user_id` is supplied, the result is restricted to tasks whose
  `assigned_to_id` is either `nil` or equal to `user_id`. When `user_id` is
  `nil`, no assignment filter is applied (legacy behavior).
  """
  def get_specific_task_for_claim(identifier, agent_capabilities, board_id, user_id \\ nil) do
    board_id
    |> on_board()
    |> claimable_tasks(agent_capabilities, user_id)
    |> where([t], t.identifier == ^identifier)
    |> preload([:column, :assigned_to, :created_by])
    |> Repo.one()
  end

  @doc """
  The tasks in the Ready columns of the boards `restrict` allows that an agent with
  every capability could take, and those that wait for something or whose status keeps
  every agent from taking them, in the order `get_next_task/4` hands them out. Only a
  task whose claim still runs is left out.

  One query, whatever the number of boards. Each row carries what `get_next_task/4`
  tests: `unmet`, the dependencies not completed on the task's own board, in the order
  the task lists them, and `barred_by`, the status that keeps it from being handed out,
  or nil. That is Blocked, Completed, or In Progress without a claim, which somebody
  saved by hand (D536). The last test is `conflicting_task/2`, with the held tasks of
  the row's board.

  `restrict` limits the completed tasks too. `restrict_ready` limits the rows alone.
  """
  @spec ready_rows(restrict(), restrict()) :: [map()]
  def ready_rows(restrict, restrict_ready \\ &Function.identity/1) do
    completed = completed_identifiers(restrict)

    restrict
    |> ready_tasks()
    |> restrict_ready.()
    |> where(^dynamic([t], barred_by_status(t) or ^claimable()))
    |> agent_order()
    |> join(:left, [t], u in assoc(t, :assigned_to), as: :assignee)
    |> select([t, column: c, assignee: u], %{
      id: t.id,
      identifier: t.identifier,
      title: t.title,
      type: t.type,
      priority: t.priority,
      board_id: c.board_id,
      key_files: t.key_files,
      dependencies: t.dependencies,
      unmet: unmet_dependencies(t.dependencies, c.board_id, completed),
      status: t.status,
      barred?: barred_by_status(t),
      assigned_to: %{name: u.name, email: u.email}
    })
    |> Repo.all()
    |> Enum.map(&barred_by/1)
  end

  defp barred_by(row) do
    {%{status: status, barred?: barred?}, row} = Map.split(row, [:status, :barred?])
    Map.put(row, :barred_by, if(barred?, do: status))
  end

  @doc """
  The tasks in Doing or Review on the boards `restrict` allows that somebody works on:
  those in progress, and those saved as Open or Blocked while a claim on them still
  runs, since the agent goes on with its work (D536). No task of the same board that
  shares a key file with one of them is handed out. A goal is none of them, since
  nobody works on the goal itself: it would hold its files until its own tasks were
  done (D589).

  Whether a claim runs is `Kanban.Tasks.ClaimHolder.live?/2`'s rule, written here as a
  query. The two must agree.
  """
  @spec held_tasks(restrict()) :: [map()]
  def held_tasks(restrict) do
    from(t in Task,
      join: c in Column,
      as: :column,
      on: t.column_id == c.id,
      where: ^Columns.name_matches(:column, ["Doing", "Review"]),
      where: t.type in [:work, :defect],
      where: ^dynamic([t], t.status == :in_progress or ^claim_runs()),
      where: is_nil(t.archived_at),
      order_by: t.id,
      select: %{
        id: t.id,
        identifier: t.identifier,
        title: t.title,
        board_id: c.board_id,
        key_files: t.key_files
      }
    )
    |> restrict.()
    |> Repo.all()
  end

  @doc """
  The first of `held_tasks` that shares a key file with `task`, or nil. Give it the
  held tasks of the task's own board only.
  """
  @spec conflicting_task(map(), [map()]) :: map() | nil
  def conflicting_task(task, held_tasks) do
    case extract_file_paths(task.key_files) do
      [] -> nil
      task_paths -> Enum.find(held_tasks, &files_overlap?(task_paths, &1.key_files))
    end
  end

  # `ClaimHolder.live?/2` for a task in Doing or Review: a claim runs through the second
  # it expires at, and one without an expiry has not expired.
  defp claim_runs do
    now = DateTime.utc_now(:second)

    dynamic(
      [t],
      t.status in [:open, :blocked] and not is_nil(t.assigned_to_id) and
        not is_nil(t.claimed_at) and
        (is_nil(t.claim_expires_at) or t.claim_expires_at >= ^now)
    )
  end

  defp on_board(board_id), do: &where(&1, [column: c], c.board_id == ^board_id)

  # The tasks in Ready that are an agent's to take, whatever they wait for.
  defp ready_tasks(restrict) do
    from(t in Task,
      join: c in Column,
      as: :column,
      on: t.column_id == c.id,
      where: ^Columns.name_matches(:column, "Ready"),
      where: t.type in [:work, :defect],
      where: t.human_task == false,
      where: is_nil(t.archived_at)
    )
    |> restrict.()
  end

  # Those of them that wait for no dependency and that this agent may claim.
  defp claimable_tasks(restrict, agent_capabilities, user_id) do
    completed = completed_identifiers(restrict)

    restrict
    |> ready_tasks()
    |> where(^claimable())
    |> where(
      [t, column: c],
      fragment("cardinality(?)", unmet_dependencies(t.dependencies, c.board_id, completed)) == 0
    )
    |> filter_by_capabilities(agent_capabilities)
    |> filter_by_assignment(user_id)
  end

  # Open, or held by a claim that has expired.
  defp claimable do
    now = DateTime.utc_now()
    dynamic([t], t.status == :open or (t.status == :in_progress and t.claim_expires_at < ^now))
  end

  defp completed_identifiers(restrict) do
    from(t in Task,
      join: c in assoc(t, :column),
      as: :column,
      where: t.status == :completed,
      select: %{board_id: c.board_id, identifier: t.identifier}
    )
    |> restrict.()
  end

  # The id settles what priority and position leave equal: tasks of two Ready columns,
  # or of several boards.
  defp agent_order(query) do
    order_by(query, [t],
      desc:
        fragment(
          "CASE ? WHEN 'critical' THEN 4 WHEN 'high' THEN 3 WHEN 'medium' THEN 2 WHEN 'low' THEN 1 ELSE 0 END",
          t.priority
        ),
      asc: t.position,
      asc: t.id
    )
  end

  defp filter_by_capabilities(query, []), do: query

  # A task without a list requires nothing, as one whose list is empty, which every
  # list contains (D587).
  defp filter_by_capabilities(query, agent_capabilities) do
    from(t in query,
      where:
        is_nil(t.required_capabilities) or
          fragment("?::varchar[] @> ?", ^agent_capabilities, t.required_capabilities)
    )
  end

  defp filter_by_assignment(query, nil), do: query

  defp filter_by_assignment(query, user_id) do
    from(t in query, where: is_nil(t.assigned_to_id) or t.assigned_to_id == ^user_id)
  end

  defp filter_excluded(query, []), do: query

  # A task with no identifier can never be named in exclude, and in SQL
  # `NULL NOT IN (...)` is NULL rather than true, so it is kept explicitly.
  defp filter_excluded(query, identifiers) when is_list(identifiers) do
    from(t in query, where: is_nil(t.identifier) or t.identifier not in ^identifiers)
  end

  defp extract_file_paths(nil), do: []
  defp extract_file_paths([]), do: []

  defp extract_file_paths(key_files) do
    key_files
    |> Enum.map(fn kf -> kf.file_path end)
    |> Enum.reject(&is_nil/1)
  end

  defp files_overlap?(_task_paths, nil), do: false
  defp files_overlap?(_task_paths, []), do: false

  defp files_overlap?(task_paths, conflict_key_files) do
    conflict_paths = extract_file_paths(conflict_key_files)
    Enum.any?(task_paths, fn path -> path in conflict_paths end)
  end
end
