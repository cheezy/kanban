defmodule Kanban.Tasks.AgentQueries do
  @moduledoc """
  Agent-specific task discovery queries.

  Provides read-only queries used by AI agents to find available work,
  filter by capabilities, check for file conflicts, and discover tasks
  by technology or verification steps.
  """

  import Ecto.Query, warn: false

  alias Kanban.Columns
  alias Kanban.Columns.Column
  alias Kanban.Repo
  alias Kanban.Tasks.Task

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
  4. No key_file conflicts with tasks in "Doing" or "Review" (JSONB comparison)
  5. Ordered by priority (descending), then position (ascending)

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
    now = DateTime.utc_now()

    completed_task_identifiers =
      from(t in Task,
        join: c in assoc(t, :column),
        where: c.board_id == ^board_id,
        where: t.status == :completed,
        select: t.identifier
      )

    conflicting_task_ids =
      from(t in Task,
        join: c in Column,
        as: :column,
        on: t.column_id == c.id,
        where: ^Columns.name_matches(:column, ["Doing", "Review"]),
        where: c.board_id == ^board_id,
        where: t.status == :in_progress,
        where: is_nil(t.archived_at),
        select: %{
          id: t.id,
          key_files: t.key_files
        }
      )
      |> Repo.all()

    query =
      from(t in Task,
        join: c in Column,
        as: :column,
        on: t.column_id == c.id,
        where: ^Columns.name_matches(:column, "Ready"),
        where: c.board_id == ^board_id,
        where: t.type in [:work, :defect],
        where: t.human_task == false,
        where: t.status == :open or (t.status == :in_progress and t.claim_expires_at < ^now),
        where: is_nil(t.archived_at),
        order_by: [
          desc:
            fragment(
              "CASE ? WHEN 'critical' THEN 4 WHEN 'high' THEN 3 WHEN 'medium' THEN 2 WHEN 'low' THEN 1 ELSE 0 END",
              t.priority
            ),
          asc: t.position
        ],
        preload: [:column, :assigned_to, :created_by, :labels]
      )

    query =
      if agent_capabilities == [] do
        from(t in query)
      else
        from(t in query,
          where:
            fragment("cardinality(?)", t.required_capabilities) == 0 or
              fragment("?::varchar[] @> ?", ^agent_capabilities, t.required_capabilities)
        )
      end

    query =
      from(t in query,
        where:
          fragment("cardinality(?)", t.dependencies) == 0 or
            fragment(
              "NOT EXISTS (
                SELECT 1
                FROM unnest(?) AS dep_id
                WHERE dep_id NOT IN (?)
              )",
              t.dependencies,
              subquery(completed_task_identifiers)
            )
      )

    query =
      query
      |> filter_by_assignment(user_id)
      |> filter_excluded(Keyword.get(opts, :exclude, []))

    tasks = Repo.all(query)

    Enum.find(tasks, fn task ->
      not has_key_file_conflict?(task, conflicting_task_ids)
    end)
  end

  @doc """
  Gets a specific task for claiming by identifier, applying the same filters as get_next_task.

  When `user_id` is supplied, the result is restricted to tasks whose
  `assigned_to_id` is either `nil` or equal to `user_id`. When `user_id` is
  `nil`, no assignment filter is applied (legacy behavior).
  """
  def get_specific_task_for_claim(identifier, agent_capabilities, board_id, user_id \\ nil) do
    now = DateTime.utc_now()

    completed_task_identifiers =
      from(t in Task,
        join: c in assoc(t, :column),
        where: c.board_id == ^board_id,
        where: t.status == :completed,
        select: t.identifier
      )

    query =
      from(t in Task,
        join: c in Column,
        as: :column,
        on: t.column_id == c.id,
        where: t.identifier == ^identifier,
        where: c.board_id == ^board_id,
        where: ^Columns.name_matches(:column, "Ready"),
        where: t.type in [:work, :defect],
        where: t.human_task == false,
        where: t.status == :open or (t.status == :in_progress and t.claim_expires_at < ^now),
        where: is_nil(t.archived_at),
        preload: [:column, :assigned_to, :created_by]
      )

    query =
      if agent_capabilities == [] do
        from(t in query)
      else
        from(t in query,
          where:
            fragment("cardinality(?)", t.required_capabilities) == 0 or
              fragment("?::varchar[] @> ?", ^agent_capabilities, t.required_capabilities)
        )
      end

    query =
      from(t in query,
        where:
          fragment("cardinality(?)", t.dependencies) == 0 or
            fragment(
              "NOT EXISTS (
                SELECT 1
                FROM unnest(?) AS dep_id
                WHERE dep_id NOT IN (?)
              )",
              t.dependencies,
              subquery(completed_task_identifiers)
            )
      )

    query = filter_by_assignment(query, user_id)

    Repo.one(query)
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

  defp has_key_file_conflict?(task, conflicting_tasks) do
    case extract_file_paths(task.key_files) do
      [] -> false
      task_paths -> Enum.any?(conflicting_tasks, &files_overlap?(task_paths, &1.key_files))
    end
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
