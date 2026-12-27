defmodule Kanban.Imports.Mapping.Closed do
  @moduledoc """
  The issues Jira closed without doing them, and what an import does with
  each (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6.2 and 13.2).
  Pure: `Kanban.Imports.Planner.map_run/2` calls it for the preview and the
  write alike, so both show the same.

  `reason/1` reads the resolution (`Kanban.Imports.Mapping.Resolution`), and
  `closed_ids/4` picks those issues out of a run. Only one whose task is
  written as completed counts, so a resolution left on a reopened issue
  changes nothing. That holds too when the mapping puts the status it was
  reopened into, or moved on to, in Done: it was finished there after Jira
  resolved it, so the old resolution says nothing about that work.

  **An epic counts only when nothing alive is under it**: no imported issue
  that is not itself closed this way, and no not-started work, whether it is
  rewritten, left in Jira or restricted and kept from the agent.
  Archiving a goal in Stride archives the tasks under it with the goal's reason
  (`Kanban.Tasks.Archiving`), so a goal that still holds work stays on the
  board, done children included.

  The run's choice of done work then decides (section 6.2): under **All**
  they are written and archived (`put_archive/4`); otherwise they are not
  imported at all (`leave_out/3`).

  The resolution and the keys are untrusted Jira text. A resolution goes into
  a note only when it is one of the names
  `Kanban.Imports.Mapping.Resolution` knows, and a key only when it has the
  shape of an issue key.
  """

  alias Kanban.Imports.Item
  alias Kanban.Imports.Mapping.Apply
  alias Kanban.Imports.Mapping.Graph
  alias Kanban.Imports.Mapping.Hierarchy
  alias Kanban.Imports.Mapping.Resolution
  alias Kanban.Imports.Paths
  alias Kanban.Imports.Sources.JiraCloud

  @typedoc """
  How a written issue is archived. `note` is nil for a `:duplicate`, whose
  `original_id` is the external id of an issue on the same board. A
  `:wontdo` duplicate may name its original in `original_id` too: one that
  is on another board, or not imported.
  """
  @type archive :: %{
          reason: Resolution.reason(),
          note: String.t() | nil,
          original_id: String.t() | nil
        }

  @doc """
  Why `item` was closed without being done, or nil when it was done.

      iex> alias Kanban.Imports.Item
      iex> Kanban.Imports.Mapping.Closed.reason(%Item{external_id: "1", external_key: "A-1", resolution: "Won't Do"})
      :wontdo
      iex> Kanban.Imports.Mapping.Closed.reason(%Item{external_id: "1", external_key: "A-1", resolution: "Fixed"})
      nil
  """
  @spec reason(Item.t()) :: Resolution.reason() | nil
  def reason(%Item{resolution: resolution}), do: Resolution.reason(resolution)

  @doc """
  The `external_id`s of the `items` closed without being done, by the rule in
  the module documentation. `results` are their
  `Kanban.Imports.Mapping.Apply` results in the same order, `rows` the run's
  **Rewrite or import** rows, and `parents` the items that are not imported
  but lead from an imported one to its epic.
  """
  @spec closed_ids([Item.t()], [Apply.result()], [Paths.row()], [Item.t()]) ::
          MapSet.t(String.t())
  def closed_ids(items, results, rows, parents) when is_list(items) and is_list(results) do
    closed = resolved_undone(items, results)
    alive = Enum.reject(items, &(&1.kind == :epic or &1.external_id in closed))

    closed
    |> MapSet.difference(epics_over(alive, parents ++ items))
    |> MapSet.difference(epics_with_open_work(items, rows))
  end

  # The ids of the items closed without being done, whatever is under them.
  defp resolved_undone(items, results) do
    for {item, result} <- Enum.zip(items, results),
        completed?(result) and reason(item) != nil and not leftover?(item, result),
        into: MapSet.new(),
        do: item.external_id
  end

  # A resolution from before the work was finished, on an issue Jira itself does
  # not call done now (`Kanban.Imports.Mapping.Completion` gave the later time).
  defp leftover?(%Item{status: %{category: :done}}, _result), do: false

  defp leftover?(%Item{resolved_at: %DateTime{} = resolved_at}, %{
         attrs: %{completed_at: %DateTime{} = completed_at}
       }),
       do: DateTime.after?(completed_at, resolved_at)

  defp leftover?(_item, _result), do: false

  defp completed?(%{skip?: false, valid?: true, attrs: %{status: :completed}}), do: true
  defp completed?(_result), do: false

  # The ids of the epics above `children`, found through `all`.
  defp epics_over(children, all) do
    by_id = Map.new(all, &{&1.external_id, &1})
    MapSet.new(children, &Hierarchy.goal_of(&1, by_id))
  end

  # The ids of the epics with not-started work: to rewrite, left in Jira, or
  # restricted and kept from the agent.
  defp epics_with_open_work(items, rows) do
    keys = for row <- rows, row.rewrite != [] or row.restricted_held != [], do: row.epic_key

    for %Item{kind: :epic} = epic <- items,
        epic.external_key in keys,
        into: MapSet.new(),
        do: epic.external_id
  end

  @doc """
  Takes the items `ids` out of `items` and their `results`. Returns
  `{items, results, left_out}`, each in the order given.
  """
  @spec leave_out([Item.t()], [Apply.result()], MapSet.t(String.t())) ::
          {[Item.t()], [Apply.result()], [Item.t()]}
  def leave_out(items, results, ids) when is_list(items) and is_list(results) do
    closed? = &MapSet.member?(ids, &1.external_id)
    {left_out, kept} = Enum.split_with(items, closed?)

    {kept, Enum.reject(results, closed?), left_out}
  end

  @doc """
  Sets `archive` (`t:archive/0`) on the result of each item in `ids`.

  A won't-do or cancelled issue is noted *Imported: <resolution>*. A
  duplicate whose original is imported on the same board is archived as its
  `:duplicate`; any other is `:wontdo`, noted *Imported: duplicate of
  <key>* (`Kanban.Imports.Mapping.Graph.duplicates/2`).

  `:board_of`, required, gives an item's destination board, an epic's being
  the board its goal goes on.
  """
  @spec put_archive([Item.t()], [Apply.result()], MapSet.t(String.t()), keyword()) ::
          [Apply.result()]
  def put_archive(items, results, ids, opts) when is_list(items) and is_list(results) do
    duplicates = Graph.duplicates(items, board_of: Keyword.fetch!(opts, :board_of))

    archives = archives(items, ids, duplicates)

    for result <- results, do: %{result | archive: archives[result.external_id]}
  end

  defp archives(items, ids, duplicates) do
    for %Item{external_id: id} = item <- items,
        id in ids,
        into: %{},
        do: {id, archive(reason(item), item, duplicates)}
  end

  defp archive(:duplicate, item, duplicates) do
    case Map.fetch!(duplicates, item.external_id) do
      %{archive: :duplicate, original_id: id} ->
        %{reason: :duplicate, note: nil, original_id: id}

      %{archive: :wontdo, original_id: id, original_key: key} ->
        %{reason: :wontdo, note: "Imported: " <> duplicate_text(key), original_id: id}
    end
  end

  defp archive(reason, %Item{resolution: resolution}, _duplicates),
    do: %{reason: reason, note: "Imported: " <> String.trim(resolution), original_id: nil}

  defp duplicate_text(key),
    do: if(JiraCloud.issue_key?(key), do: "duplicate of #{key}", else: "Duplicate")
end
