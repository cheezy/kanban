defmodule Kanban.Imports.Writer.BoardPlan do
  @moduledoc """
  What `Kanban.Imports.Writer` writes to one destination board, worked out
  in memory before the transaction opens (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  sections 10.2, 10.3, 10.7 and 16.3). Pure: it reads nothing and writes
  nothing.

  `build/2` takes the whole run as `Kanban.Imports.Planner.map_run/2`
  mapped it and keeps the items placed on one container, so it agrees with
  the preview: the same items, the same goal boards and columns, the same
  dependencies with the same cycles broken, and the same `:blocked`
  status (`Kanban.Imports.Mapping.Graph.put_blocked/2`).

  Each goal and task is an entry:

    * `attrs` - the task fields `Kanban.Imports.Mapping.Apply` validated,
      with the goal's column from its children (section 10.3)
    * `column` - the column name, resolved on the new board by the writer
    * `position` - 0-based within its column, goals first, then tasks, each
      in staging order
    * `goal_external_id` - the epic above a task, when that goal is on this
      board; a child on another board loses its parent (section 10.2)
    * `label_keys` - the merge keys (`Kanban.Imports.Mapping.label_key/1`)
      of its labels, which `labels` holds once each
    * `unmapped` - the issue's data with no Stride field (section 12), with
      the original parent's key when the parent is not the goal

  Keys and ids are untrusted Jira text and stay strings.
  """

  alias Kanban.Imports.Item
  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Graph
  alias Kanban.Imports.Mapping.Hierarchy
  alias Kanban.Imports.Planner

  # A board name is 5 to 50 characters; the suffix is 12.
  @board_name_suffix " (from Jira)"
  @board_name_key_max 38

  @type entry :: %{
          external_id: String.t(),
          external_key: String.t(),
          attrs: map(),
          column: String.t(),
          position: non_neg_integer(),
          goal_external_id: String.t() | nil,
          label_keys: [String.t()],
          created_at: DateTime.t() | nil,
          unmapped: map()
        }

  @type label :: %{key: String.t(), name: String.t(), color: String.t()}

  @type t :: %__MODULE__{
          container_key: String.t(),
          board_name: String.t(),
          goals: [entry()],
          tasks: [entry()],
          labels: [label()],
          dependencies: %{String.t() => [String.t()]}
        }

  @enforce_keys [:container_key, :board_name]
  defstruct [:container_key, :board_name, goals: [], tasks: [], labels: [], dependencies: %{}]

  @doc """
  The plan of the board for `container_key` (a Jira project key), from the
  run `mapped` by `Kanban.Imports.Planner.map_run/2`.

  Returns `{:error, :not_importable}` when the run has an issue that cannot
  be decoded, or this board has one the task changeset refuses: the
  preview blocks Import for both. Returns `{:error, :nothing_to_write}`
  when the board gets no goal, no task and no epic to rewrite, which the
  preview shows as an empty board and the writer skips.
  """
  @spec build(Planner.mapped(), String.t()) :: {:ok, t()} | {:error, atom()}
  def build(%{} = mapped, container_key) when is_binary(container_key) do
    pairs = placed_pairs(mapped, container_key)
    written = Enum.filter(pairs, &written?/1)

    cond do
      not importable?(mapped, pairs) -> {:error, :not_importable}
      empty?(mapped, container_key, written) -> {:error, :nothing_to_write}
      true -> {:ok, plan(mapped, container_key, written)}
    end
  end

  defp importable?(mapped, pairs),
    do: mapped.undecodable == [] and not Enum.any?(pairs, &invalid?/1)

  # The preview's empty board: nothing written and no epic to rewrite.
  defp empty?(mapped, container_key, written),
    do: written == [] and not rewrites?(mapped.rows, container_key)

  @doc "The name of the board for `container_key`: *KEY (from Jira)*."
  @spec board_name(String.t()) :: String.t()
  def board_name(container_key) when is_binary(container_key),
    do: String.slice(container_key, 0, @board_name_key_max) <> @board_name_suffix

  # -- selection ---------------------------------------------------------------

  # Each item placed on this board with its result, `:blocked` already set
  # over the whole run.
  defp placed_pairs(mapped, container_key) do
    results = Graph.put_blocked(mapped.results, mapped.dependencies.dependencies)

    mapped.items
    |> Enum.zip(results)
    |> Enum.filter(fn {item, _result} ->
      Planner.placed_board(item, mapped.goal_boards) == container_key
    end)
  end

  defp written?({_item, %{skip?: false, valid?: true}}), do: true
  defp written?(_pair), do: false

  defp invalid?({_item, %{skip?: false, valid?: false}}), do: true
  defp invalid?(_pair), do: false

  defp rewrites?(rows, container_key) do
    Enum.any?(rows, &(&1.project == container_key and &1.leavable? and is_nil(&1.left_in_jira)))
  end

  # -- the plan ----------------------------------------------------------------

  defp plan(mapped, container_key, pairs) do
    {goals, tasks} = pairs |> entries(mapped) |> position()

    %__MODULE__{
      container_key: container_key,
      board_name: board_name(container_key),
      goals: goals,
      tasks: tasks,
      labels: labels(pairs),
      dependencies: dependencies(mapped.dependencies.dependencies, tasks)
    }
  end

  # The goal and task entries, in staging order.
  defp entries(pairs, mapped) do
    {goal_pairs, task_pairs} = Enum.split_with(pairs, &goal?/1)
    {goal_entries(goal_pairs, mapped), task_entries(task_pairs, goal_pairs, mapped)}
  end

  defp goal_entries(goal_pairs, mapped) do
    goal_columns = Graph.goal_columns(mapped.items, mapped.results, board_of: &Planner.board_of/1)
    Enum.map(goal_pairs, &goal_entry(&1, goal_columns))
  end

  defp task_entries(task_pairs, goal_pairs, mapped) do
    goal_ids = MapSet.new(goal_pairs, fn {item, _result} -> item.external_id end)
    by_id = Map.new(mapped.items, &{&1.external_id, &1})
    Enum.map(task_pairs, &task_entry(&1, by_id, goal_ids))
  end

  defp goal?({_item, %{attrs: %{type: :goal}}}), do: true
  defp goal?(_pair), do: false

  defp goal_entry({item, result} = pair, goal_columns) do
    column = Map.get(goal_columns, item.external_id) || result.column
    pair |> entry(nil) |> Map.put(:column, column)
  end

  defp task_entry({item, _result} = pair, by_id, goal_ids) do
    goal_id = Hierarchy.goal_of(item, by_id)
    goal_id = if MapSet.member?(goal_ids, goal_id), do: goal_id

    pair
    |> entry(goal_id)
    |> Map.update!(:unmapped, &put_original_parent(&1, item, goal_id))
  end

  defp entry({%Item{} = item, result}, goal_id) do
    %{
      external_id: item.external_id,
      external_key: item.external_key,
      attrs: result.attrs,
      column: result.column,
      position: 0,
      goal_external_id: goal_id,
      label_keys: result.labels |> Enum.map(&Mapping.label_key(&1.name)) |> Enum.uniq(),
      created_at: item.created_at,
      unmapped: result.unmapped
    }
  end

  # Section 12: the original parent is kept when it is not the goal, as for
  # a sub-task under a story, or a child whose epic is on another board.
  defp put_original_parent(unmapped, %Item{parent_external_id: nil}, _goal_id), do: unmapped
  defp put_original_parent(unmapped, %Item{parent_external_id: goal_id}, goal_id), do: unmapped

  defp put_original_parent(unmapped, %Item{parent_external_key: key}, _goal_id),
    do: Map.put(unmapped, "parent_key", key)

  # Positions run from 0 in each column, goals first, so no two live tasks
  # in a column share one (the (column_id, position) unique index).
  defp position({goals, tasks}) do
    {goals, next} = number(goals, %{})
    {tasks, _next} = number(tasks, next)
    {goals, tasks}
  end

  defp number(entries, next) do
    Enum.map_reduce(entries, next, fn entry, next ->
      position = Map.get(next, entry.column, 0)
      {%{entry | position: position}, Map.put(next, entry.column, position + 1)}
    end)
  end

  # Each label once, by its merge key; the first name and colour seen win.
  defp labels(pairs) do
    pairs
    |> Enum.flat_map(fn {_item, result} -> result.labels end)
    |> Enum.map(&%{key: Mapping.label_key(&1.name), name: &1.name, color: &1.color})
    |> Enum.uniq_by(& &1.key)
  end

  # Graph keeps a dependency only between written tasks on one board, so a
  # task on this board waits only on tasks on this board.
  defp dependencies(dependencies, tasks) do
    ids = MapSet.new(tasks, & &1.external_id)
    Map.filter(dependencies, fn {blocked, _blockers} -> MapSet.member?(ids, blocked) end)
  end
end
