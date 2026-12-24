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
      with the goal's column from its children (section 10.3), and, on a
      task in progress or done, `claimed_at` from the issue's first move
      into an *In Progress* status when it made one
      (`Kanban.Imports.Writer.History.claimed_at/2`, decision 23); never a
      `claim_expires_at`
    * `column` - the column name, resolved on the new board by the writer
    * `position` - 0-based within its column, goals first, then tasks, each
      in staging order, and the archived ones after all of those
    * `goal_external_id` - the epic above a task, when that goal is on this
      board; a child on another board loses its parent (section 10.2)
    * `archive` - how an issue closed without being done is archived
      (`t:Kanban.Imports.Mapping.Closed.archive/0`), or nil
    * `assignee` - the issue's Jira assignee, or nil, whom
      `Kanban.Imports.Writer.Assignees` matches to a Stride user
    * `label_keys` - the merge keys (`Kanban.Imports.Mapping.label_key/1`)
      of its labels, which `labels` holds once each
    * `unmapped` - the issue's data with no Stride field (section 12), with
      the original parent's key when the parent is not the goal
    * `comments` - the issue's comments, restricted ones included, which
      `Kanban.Imports.Writer.Comments` skips and counts
    * `history` - the history events of
      `Kanban.Imports.Writer.History.events/3`, under the run's mapping

  Each epic or no-epic group of the board's project with not-started work
  is a rewrite (sections 6A.2, 6A.4 and 16.3), which the writer creates as
  an `import_rewrites` row:

    * `group_key` - the group's id on the **Rewrite or import** page
      (`Kanban.Imports.Paths.group_id/1`): the epic's key, or
      `no_epic:<project>`
    * `epic_key` and `epic_external_id` - the epic's Jira key and id, nil
      for a no-epic group (the id is nil too for an epic that was not
      staged)
    * `left_in_jira` - the choice made on that page (`t:Kanban.Imports.Paths.left/0`),
      or nil for a group that is rewritten

  Keys and ids are untrusted Jira text and stay strings.
  """

  alias Kanban.Imports.Item
  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Closed
  alias Kanban.Imports.Mapping.Graph
  alias Kanban.Imports.Mapping.Hierarchy
  alias Kanban.Imports.Paths
  alias Kanban.Imports.Planner
  alias Kanban.Imports.Writer.History

  # The task statuses that get a claimed_at (decision 23: done and in
  # progress; a task in Review is in progress).
  @claimed_statuses [:in_progress, :completed]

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
          archive: Closed.archive() | nil,
          assignee: Item.person() | nil,
          label_keys: [String.t()],
          created_at: DateTime.t() | nil,
          unmapped: map(),
          comments: [Item.comment()],
          history: [History.event()]
        }

  @type label :: %{key: String.t(), name: String.t(), color: String.t()}

  @type rewrite :: %{
          group_key: String.t(),
          epic_key: String.t() | nil,
          epic_external_id: String.t() | nil,
          left_in_jira: Paths.left() | nil
        }

  @type t :: %__MODULE__{
          container_key: String.t(),
          board_name: String.t(),
          goals: [entry()],
          tasks: [entry()],
          labels: [label()],
          dependencies: %{String.t() => [String.t()]},
          rewrites: [rewrite()]
        }

  @enforce_keys [:container_key, :board_name]
  defstruct [
    :container_key,
    :board_name,
    goals: [],
    tasks: [],
    labels: [],
    dependencies: %{},
    rewrites: []
  ]

  @doc """
  The plan of the board for `container_key` (a Jira project key), from the
  run `mapped` by `Kanban.Imports.Planner.map_run/2`. `epic_ids` maps each
  staged epic's key to its Jira id, for the rewrites' `epic_external_id`.

  Returns `{:error, :not_importable}` when the run has an issue that cannot
  be decoded, or this board has one the task changeset refuses: the
  preview blocks Import for both. Returns `{:error, :nothing_to_write}`
  when the board gets no goal, no task and no epic to rewrite, which the
  preview shows as an empty board and the writer skips.
  """
  @spec build(Planner.mapped(), String.t(), %{String.t() => String.t()}) ::
          {:ok, t()} | {:error, atom()}
  def build(%{} = mapped, container_key, epic_ids \\ %{})
      when is_binary(container_key) and is_map(epic_ids) do
    pairs = placed_pairs(mapped, container_key)
    written = Enum.filter(pairs, &written?/1)

    with :ok <- check(mapped, container_key, pairs, written) do
      {:ok, plan(mapped, container_key, written, epic_ids)}
    end
  end

  defp check(mapped, container_key, pairs, written) do
    cond do
      not importable?(mapped, pairs) -> {:error, :not_importable}
      empty?(mapped, container_key, written) -> {:error, :nothing_to_write}
      true -> :ok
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

  defp plan(mapped, container_key, pairs, epic_ids) do
    {goals, tasks} = pairs |> entries(mapped) |> position()

    %__MODULE__{
      container_key: container_key,
      board_name: board_name(container_key),
      goals: goals,
      tasks: tasks,
      labels: labels(pairs),
      dependencies: dependencies(mapped.dependencies.dependencies, tasks),
      rewrites: rewrites(mapped.rows, container_key, epic_ids)
    }
  end

  # Every group of this project with not-started work, rewritten or left in
  # Jira, in the page's order.
  defp rewrites(rows, container_key, epic_ids) do
    for row <- rows, row.project == container_key and row.leavable? do
      %{
        group_key: row.id,
        epic_key: row.epic_key,
        epic_external_id: row.epic_key && Map.get(epic_ids, row.epic_key),
        left_in_jira: row.left_in_jira
      }
    end
  end

  # The goal and task entries, in staging order.
  defp entries(pairs, mapped) do
    {goal_pairs, task_pairs} = Enum.split_with(pairs, &goal?/1)
    {goal_entries(goal_pairs, mapped), task_entries(task_pairs, goal_pairs, mapped)}
  end

  defp goal_entries(goal_pairs, mapped) do
    opts = [board_of: &Planner.board_of/1, parents: mapped.parents]
    goal_columns = Graph.goal_columns(mapped.items, mapped.results, opts)
    Enum.map(goal_pairs, &goal_entry(&1, goal_columns, mapping(mapped)))
  end

  defp task_entries(task_pairs, goal_pairs, mapped) do
    goal_ids = MapSet.new(goal_pairs, fn {item, _result} -> item.external_id end)
    by_id = Map.new(mapped.parents ++ mapped.items, &{&1.external_id, &1})
    Enum.map(task_pairs, &task_entry(&1, by_id, goal_ids, mapping(mapped)))
  end

  # The mapping the run was mapped with (`Kanban.Imports.Planner.map_run/2`).
  defp mapping(%{mapping: %Mapping{} = mapping}), do: mapping

  defp goal?({_item, %{attrs: %{type: :goal}}}), do: true
  defp goal?(_pair), do: false

  defp goal_entry({item, result} = pair, goal_columns, mapping) do
    column = Map.get(goal_columns, item.external_id) || result.column

    pair |> entry(nil, {mapping, true}) |> Map.put(:column, column)
  end

  defp task_entry({item, _result} = pair, by_id, goal_ids, mapping) do
    goal_id = Hierarchy.goal_of(item, by_id)
    goal_id = if MapSet.member?(goal_ids, goal_id), do: goal_id

    pair
    |> entry(goal_id, {mapping, false})
    |> Map.update!(:unmapped, &put_original_parent(&1, item, goal_id))
    |> Map.update!(:attrs, &put_claimed_at(&1, item, mapping))
  end

  defp entry({%Item{} = item, result}, goal_id, {mapping, goal?}) do
    %{
      external_id: item.external_id,
      external_key: item.external_key,
      attrs: result.attrs,
      column: result.column,
      position: 0,
      goal_external_id: goal_id,
      archive: result.archive,
      assignee: item.assignee,
      label_keys: label_keys(result.labels),
      created_at: item.created_at,
      unmapped: result.unmapped,
      comments: item.comments || [],
      history: History.events(item, mapping, goal?)
    }
  end

  defp label_keys(labels),
    do: labels |> Enum.map(&Mapping.label_key(&1.name)) |> Enum.uniq()

  # Only set when there is one, so the task changeset casts and checks it.
  defp put_claimed_at(%{status: status} = attrs, item, mapping)
       when status in @claimed_statuses do
    case History.claimed_at(item, mapping) do
      nil -> attrs
      claimed_at -> Map.put(attrs, :claimed_at, claimed_at)
    end
  end

  defp put_claimed_at(attrs, _item, _mapping), do: attrs

  # Section 12: the original parent is kept when it is not the goal, as for
  # a sub-task under a story, or a child whose epic is on another board.
  defp put_original_parent(unmapped, %Item{parent_external_id: nil}, _goal_id), do: unmapped
  defp put_original_parent(unmapped, %Item{parent_external_id: goal_id}, goal_id), do: unmapped

  defp put_original_parent(unmapped, %Item{parent_external_key: key}, _goal_id),
    do: Map.put(unmapped, "parent_key", key)

  # Positions run from 0 in each column, goals first, so no two tasks in a
  # column share one (the (column_id, position) unique index holds for live
  # tasks, as a duplicate is until its original is written). The archived ones
  # come last, so the live cards run on without a gap. The entries keep their
  # order, which their identifiers follow.
  defp position({goals, tasks}) do
    {live, archived} = Enum.split_with(goals ++ tasks, &is_nil(&1.archive))
    {positions, _next} = Enum.map_reduce(live ++ archived, %{}, &number/2)
    positions = Map.new(positions)

    {put_positions(goals, positions), put_positions(tasks, positions)}
  end

  defp put_positions(entries, positions),
    do: Enum.map(entries, &%{&1 | position: Map.fetch!(positions, &1.external_id)})

  defp number(entry, next) do
    position = Map.get(next, entry.column, 0)
    {{entry.external_id, position}, Map.put(next, entry.column, position + 1)}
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
