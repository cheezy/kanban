defmodule Kanban.Imports.Mapping.Graph do
  @moduledoc """
  The in-memory graph work of an import (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  sections 10.3, 10.7 and 13.2): which *blocks* links become dependencies,
  which are dropped and why, how each resolved duplicate is archived, which
  column each goal goes in, and which open tasks are written `:blocked`.

  Everything here is a pure function of the items (and, for goal columns
  and blocked status, of their `Kanban.Imports.Mapping.Apply` results), so
  the preview and the write compute the same answer from the same staged
  data. Nothing is written and nothing is broadcast.

  ## Dependencies (section 10.7)

  `dependencies/2` reads the `:blocks` links of every item. Jira reports one
  link on both issues (`:outward` on the blocker, `:inward` on the blocked
  issue), so each pair is counted once. A link becomes a dependency only when
  both ends are imported tasks (not an epic or an initiative) on the same
  destination board; any other link is dropped and reported with a reason:

    * `:not_imported` - the other end is not among the imported items
    * `:not_a_task` - either end is an epic or an initiative
    * `:not_written` - either end's `Mapping.Apply` result is skipped or
      invalid, so it is never written (only with the `:results` option)
    * `:other_board` - the ends land on different boards
    * `:self` - an issue that blocks itself
    * `:cycle` - the link was removed to break a cycle

  Stride refuses circular dependencies, but only by walking rows already
  written, so the import breaks cycles itself, before the preview. In each
  cycle it finds the most recently created issue (by `created_at`; an issue
  with none counts as the oldest, and a tie goes to the larger
  `external_id`) and drops that issue's link to the next issue in the cycle,
  the one it blocks. Nodes and edges are visited in sorted order, never map
  order, so the same edge is dropped on every run, whatever order the items
  and links arrive in.

  ## Duplicates (section 13.2)

  `duplicates/2` decides the archive reason of each item resolved as
  *Duplicate*: `:duplicate` with its original when an outward *duplicates*
  link names an imported item on the same board, else `:wontdo`, naming the
  original's key when the link carries one. When an issue names several, an
  imported original wins over one that is not, whatever their order.

  ## Goal columns (section 10.3)

  `goal_columns/3` places each epic by its children, with the rule of
  `Kanban.Tasks.GoalTargetColumn`: Done when every child is in Done or
  completed, else the leftmost column holding a child. A sub-task counts
  for the epic above its story, since the hierarchy is flattened under the
  goal (section 10.2). Only children on the goal's board count: the board
  holding most of its children, a tie going to the epic's own board, since
  children on other boards lose their parent link (section 10.2). Children
  whose result is skipped or invalid are not written, so they do not
  count. A child that is archived (`Kanban.Imports.Mapping.Closed`) never
  counts for the column, as in Stride, and counts for the board only when
  every child is archived: work nobody sees again must not take the goal
  away from the work that is still on a board (section 6.2). An epic with no
  child to place it is left out, and the caller places it by its own status.

  ## Blocked status (section 10.7)

  `put_blocked/2` sets `:blocked` on each valid result written as `:open`
  with a dependency that is not `:completed`. In-progress and completed
  tasks keep their status.

  Every key and id here is untrusted source text: it stays a string.
  """

  alias Kanban.Imports.Item
  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Hierarchy

  @type reason :: :not_imported | :not_a_task | :not_written | :other_board | :self | :cycle

  @type dropped :: %{
          blocker_id: String.t(),
          blocker_key: String.t() | nil,
          blocked_id: String.t(),
          blocked_key: String.t() | nil,
          reason: reason()
        }

  @type dependencies :: %{
          dependencies: %{String.t() => [String.t()]},
          dropped: [dropped()]
        }

  @type duplicate :: %{
          archive: :duplicate | :wontdo,
          original_id: String.t() | nil,
          original_key: String.t() | nil
        }

  @non_tasks [:epic, :initiative]

  @doc """
  Builds the dependencies of `items` from their *blocks* links and reports
  every link that is not written.

  `dependencies` maps a blocked item's `external_id` to the sorted
  `external_id`s of the items that block it. `dropped` lists each link that
  is not a dependency, once, with its reason, sorted.

  Options:

    * `:board_of` - a function from an item to its destination board;
      defaults to the item's `container_ref`
    * `:results` - the items' `Kanban.Imports.Mapping.Apply` results (a
      list, or a map by `external_id`). When given, a link to an item whose
      result is missing, skipped or invalid is dropped as `:not_written`,
      since that item is never written. Without it every item counts as
      written.
  """
  @spec dependencies([Item.t()], keyword()) :: dependencies()
  def dependencies(items, opts \\ []) when is_list(items) do
    by_id = index(items)
    rules = %{board_of: board_of(opts), written?: written?(opts)}
    {edges, dropped} = classify_links(items, by_id, rules)
    {kept, cycle_dropped} = break_cycles(edges, by_id)

    %{dependencies: to_dependencies(kept), dropped: sort_dropped(dropped ++ cycle_dropped)}
  end

  @doc """
  Decides how each item resolved as *Duplicate* is archived (section 13.2),
  keyed by its `external_id`. Items with any other resolution are absent.

  Takes the same `:board_of` option as `dependencies/2`.
  """
  @spec duplicates([Item.t()], keyword()) :: %{String.t() => duplicate()}
  def duplicates(items, opts \\ []) when is_list(items) do
    by_id = index(items)
    board_of = board_of(opts)

    for item <- items, resolved_duplicate?(item), into: %{} do
      {item.external_id, duplicate(item, by_id, board_of)}
    end
  end

  @doc """
  Computes the column of each epic in `items` from its children's
  `Kanban.Imports.Mapping.Apply` results, keyed by the epic's
  `external_id`. `results` is a list of those results (or a map of them by
  `external_id`). An epic with no counted children, or only archived ones,
  is absent.

  Only the children on the goal's board count: the board holding most of
  its children (section 10.2), a tie going to the epic's own board.

  Options:

    * `:board_of` - as in `dependencies/2`
    * `:parents` - items that are not imported but stand between an imported
      one and its epic, such as the not-started story of a done sub-task
      (`Kanban.Imports.Planner.map_run/2` finds them)
  """
  @spec goal_columns([Item.t()], [Mapping.Apply.result()] | map(), keyword()) ::
          %{String.t() => String.t()}
  def goal_columns(items, results, opts \\ []) when is_list(items) do
    board_of = board_of(opts)
    by_id = index(items)

    for {goal_id, children} <- children_by_goal(items, by_id, index_results(results), opts),
        column = place_goal(goal_id, children, by_id, board_of),
        into: %{},
        do: {goal_id, column}
  end

  @doc """
  The board each epic's goal goes on, keyed by the epic's `external_id`:
  the board holding most of its counted children, by the rule and with the
  arguments of `goal_columns/3`. An epic with no counted children is
  absent; it stays on its own board.
  """
  @spec goal_boards([Item.t()], [Mapping.Apply.result()] | map(), keyword()) ::
          %{String.t() => String.t()}
  def goal_boards(items, results, opts \\ []) when is_list(items) do
    board_of = board_of(opts)
    by_id = index(items)

    items
    |> children_by_goal(by_id, index_results(results), opts)
    |> Map.new(fn {goal_id, children} ->
      {board, _results} = goal_board(children, own_board(goal_id, by_id, board_of))
      {goal_id, board}
    end)
  end

  @doc """
  Sets `:blocked` on each valid result written as `:open` that has a
  dependency whose result is not `:completed`, given the `dependencies` map
  of `dependencies/2`. Returns the results in the order given.
  """
  @spec put_blocked([Mapping.Apply.result()], %{String.t() => [String.t()]}) ::
          [Mapping.Apply.result()]
  def put_blocked(results, dependencies) when is_list(results) and is_map(dependencies) do
    completed =
      for %{valid?: true, attrs: %{status: :completed}} = result <- results,
          into: MapSet.new(),
          do: result.external_id

    Enum.map(results, &block(&1, Map.get(dependencies, &1.external_id, []), completed))
  end

  # -- shared ------------------------------------------------------------------

  defp index(items), do: Map.new(items, &{&1.external_id, &1})

  defp board_of(opts), do: Keyword.get(opts, :board_of, & &1.container_ref)

  # Without results every item counts as written.
  defp written?(opts) do
    case Keyword.fetch(opts, :results) do
      {:ok, results} ->
        results = index_results(results)
        &counted?(Map.get(results, &1.external_id))

      :error ->
        fn _item -> true end
    end
  end

  # -- dependencies ------------------------------------------------------------

  # Splits the blocks links into dependency edges and dropped links.
  defp classify_links(items, by_id, rules) do
    items
    |> Enum.flat_map(&blocks_links/1)
    |> Enum.uniq()
    |> Enum.reduce({MapSet.new(), []}, &classify(&1, &2, by_id, rules))
  end

  # Each blocks link as {blocker_id, blocked_id, blocker_key, blocked_key}.
  defp blocks_links(%Item{links: links} = item) when is_list(links) do
    for %{type: :blocks, external_id: other_id} = link <- links, is_binary(other_id) do
      link_ends(item, link)
    end
  end

  defp blocks_links(%Item{}), do: []

  defp link_ends(item, %{direction: :inward} = link),
    do: {link.external_id, item.external_id, link[:external_key], item.external_key}

  defp link_ends(item, link),
    do: {item.external_id, link.external_id, item.external_key, link[:external_key]}

  defp classify({blocker, blocked, _, _} = link, {edges, dropped}, by_id, rules) do
    case link_problem(Map.get(by_id, blocker), Map.get(by_id, blocked), rules) do
      nil -> {MapSet.put(edges, {blocker, blocked}), dropped}
      reason -> {edges, [drop(link, by_id, reason) | dropped]}
    end
  end

  defp link_problem(nil, _blocked, _rules), do: :not_imported
  defp link_problem(_blocker, nil, _rules), do: :not_imported

  defp link_problem(%Item{kind: kind}, _blocked, _rules) when kind in @non_tasks,
    do: :not_a_task

  defp link_problem(_blocker, %Item{kind: kind}, _rules) when kind in @non_tasks,
    do: :not_a_task

  defp link_problem(blocker, blocked, %{written?: written?} = rules) do
    if written?.(blocker) and written?.(blocked),
      do: placement_problem(blocker, blocked, rules),
      else: :not_written
  end

  defp placement_problem(%Item{external_id: id}, %Item{external_id: id}, _rules), do: :self

  defp placement_problem(blocker, blocked, %{board_of: board_of}) do
    if board_of.(blocker) == board_of.(blocked), do: nil, else: :other_board
  end

  # A known item's own key wins over the key a link carries.
  defp drop({blocker, blocked, blocker_key, blocked_key}, by_id, reason) do
    %{
      blocker_id: blocker,
      blocker_key: key_of(by_id, blocker, blocker_key),
      blocked_id: blocked,
      blocked_key: key_of(by_id, blocked, blocked_key),
      reason: reason
    }
  end

  defp key_of(by_id, id, fallback) do
    case Map.get(by_id, id) do
      %Item{external_key: key} -> key
      nil -> fallback
    end
  end

  # Jira reports a link on both issues, so a drop can be found twice.
  defp sort_dropped(dropped) do
    dropped
    |> Enum.uniq()
    |> Enum.sort_by(&{id_order(&1.blocker_id), id_order(&1.blocked_id), &1.reason})
  end

  defp to_dependencies(edges) do
    edges
    |> Enum.group_by(fn {_blocker, blocked} -> blocked end, fn {blocker, _} -> blocker end)
    |> Map.new(fn {blocked, blockers} -> {blocked, Enum.sort_by(blockers, &id_order/1)} end)
  end

  # -- cycles ------------------------------------------------------------------

  # Finds one cycle at a time, in sorted order, and drops one edge of it,
  # until none is left. Each pass is a depth-first walk over the whole graph.
  defp break_cycles(edges, by_id), do: break_cycles(edges, by_id, [])

  defp break_cycles(edges, by_id, dropped) do
    case find_cycle(edges) do
      nil ->
        {edges, dropped}

      cycle ->
        {blocker, blocked} = edge = cycle_edge(cycle, by_id)
        link = {blocker, blocked, nil, nil}
        break_cycles(MapSet.delete(edges, edge), by_id, [drop(link, by_id, :cycle) | dropped])
    end
  end

  defp find_cycle(edges) do
    adjacency = adjacency(edges)

    adjacency
    |> Map.keys()
    |> Enum.sort_by(&id_order/1)
    |> Enum.reduce_while(%{}, &walk_from(&1, &2, adjacency))
    |> case do
      {:cycle, cycle} -> cycle
      _marks -> nil
    end
  end

  # Each node's successors, sorted, so the walk never follows map order.
  defp adjacency(edges) do
    edges
    |> Enum.group_by(fn {from, _to} -> from end, fn {_from, to} -> to end)
    |> Map.new(fn {from, tos} -> {from, Enum.sort_by(tos, &id_order/1)} end)
  end

  defp walk_from(node, marks, adjacency) do
    case visit(node, adjacency, marks, []) do
      {:ok, marks} -> {:cont, marks}
      cycle -> {:halt, cycle}
    end
  end

  # `path` holds the nodes being walked, innermost first. Reaching a node
  # still on the path closes a cycle.
  defp visit(node, adjacency, marks, path) do
    case Map.get(marks, node) do
      :done -> {:ok, marks}
      :walking -> {:cycle, cycle_from([node | path], node)}
      nil -> visit_next(node, adjacency, Map.put(marks, node, :walking), path)
    end
  end

  defp visit_next(node, adjacency, marks, path) do
    adjacency
    |> Map.get(node, [])
    |> Enum.reduce_while({:ok, marks}, fn next, {:ok, marks} ->
      case visit(next, adjacency, marks, [node | path]) do
        {:ok, marks} -> {:cont, {:ok, marks}}
        cycle -> {:halt, cycle}
      end
    end)
    |> case do
      {:ok, marks} -> {:ok, Map.put(marks, node, :done)}
      cycle -> cycle
    end
  end

  # The cycle in blocks order, from `node` round to the node before it.
  defp cycle_from([node | path], node) do
    [node | Enum.take_while(path, &(&1 != node))] |> Enum.reverse() |> rotate_to(node)
  end

  defp rotate_to(nodes, node) do
    {before, from} = Enum.split_while(nodes, &(&1 != node))
    from ++ before
  end

  # The newest issue's link to the issue it blocks in the cycle.
  defp cycle_edge(cycle, by_id) do
    newest = Enum.max_by(cycle, &recency(Map.fetch!(by_id, &1)))
    successors = Enum.zip(cycle, tl(cycle) ++ [hd(cycle)]) |> Map.new()
    {newest, Map.fetch!(successors, newest)}
  end

  defp recency(%Item{created_at: %DateTime{} = at, external_id: id}),
    do: {1, DateTime.to_unix(at, :microsecond), id_order(id)}

  defp recency(%Item{external_id: id}), do: {0, 0, id_order(id)}

  # Jira ids are numeric strings, so a shorter id is a smaller number.
  defp id_order(id) when is_binary(id), do: {String.length(id), id}

  # -- duplicates --------------------------------------------------------------

  defp resolved_duplicate?(%Item{resolution: resolution}) when is_binary(resolution),
    do: resolution |> String.trim() |> String.downcase() == "duplicate"

  defp resolved_duplicate?(%Item{}), do: false

  defp duplicate(%Item{} = item, by_id, board_of) do
    links = original_links(item)

    case Enum.find(links, &same_board_original?(&1, item, by_id, board_of)) do
      nil -> links |> Enum.find(List.first(links), &imported?(&1, by_id)) |> wontdo()
      link -> original(:duplicate, Map.fetch!(by_id, link.external_id))
    end
  end

  # Jira's Duplicate link is outward ("duplicates") on the duplicate.
  defp original_links(%Item{external_id: self, links: links}) when is_list(links) do
    links
    |> Enum.filter(&original_link?(&1, self))
    |> Enum.sort_by(&id_order(&1.external_id))
  end

  defp original_links(%Item{}), do: []

  defp original_link?(%{type: :duplicates, direction: :outward, external_id: id}, self)
       when is_binary(id),
       do: id != self

  defp original_link?(_link, _self), do: false

  defp same_board_original?(link, item, by_id, board_of) do
    case original_item(link, by_id) do
      %Item{} = original -> board_of.(original) == board_of.(item)
      nil -> false
    end
  end

  defp imported?(link, by_id), do: original_item(link, by_id) != nil

  # An initiative is never written.
  defp original_item(link, by_id) do
    case Map.get(by_id, link.external_id) do
      %Item{kind: :initiative} -> nil
      original -> original
    end
  end

  defp wontdo(nil), do: %{archive: :wontdo, original_id: nil, original_key: nil}

  defp wontdo(link),
    do: %{archive: :wontdo, original_id: link.external_id, original_key: link[:external_key]}

  defp original(archive, %Item{external_id: id, external_key: key}),
    do: %{archive: archive, original_id: id, original_key: key}

  # -- goal columns ------------------------------------------------------------

  defp index_results(results) when is_map(results), do: results
  defp index_results(results) when is_list(results), do: Map.new(results, &{&1.external_id, &1})

  # The counted children's {board, result}, grouped by the epic above them.
  defp children_by_goal(items, by_id, results, opts) do
    board_of = board_of(opts)
    above = opts |> Keyword.get(:parents, []) |> index() |> Map.merge(by_id)

    items
    |> Enum.filter(&counted_child?(&1, results))
    |> Enum.group_by(
      &imported_goal(&1, above, by_id),
      &{board_of.(&1), Map.fetch!(results, &1.external_id)}
    )
    |> Map.delete(nil)
  end

  defp counted_child?(%Item{kind: :epic}, _results), do: false
  defp counted_child?(%Item{external_id: id}, results), do: counted?(Map.get(results, id))

  # The epic above `item`, when it is one of the items itself.
  defp imported_goal(item, above, by_id) do
    goal_id = Hierarchy.goal_of(item, above)
    if is_map_key(by_id, goal_id), do: goal_id
  end

  defp place_goal(goal_id, children, by_id, board_of) do
    {_board, results} = goal_board(children, own_board(goal_id, by_id, board_of))
    results |> Enum.filter(&live?/1) |> goal_column()
  end

  defp live?(%{archive: %{}}), do: false
  defp live?(_result), do: true

  defp own_board(goal_id, by_id, board_of), do: by_id |> Map.fetch!(goal_id) |> board_of.()

  # Section 10.2: the goal goes on the board holding most of its children,
  # and children on other boards lose their parent link, so only that
  # board's children place it. A tie goes to the epic's own board, then to
  # the smallest board by term order. Archived children have a say only when
  # there are no others. Returns the board and the children that chose it.
  defp goal_board(children, own_board) do
    children
    |> live_or_all()
    |> Enum.group_by(fn {board, _result} -> board end, fn {_board, result} -> result end)
    |> Enum.min_by(fn {board, results} -> {-length(results), board != own_board, board} end)
  end

  defp live_or_all(children) do
    case Enum.filter(children, fn {_board, result} -> live?(result) end) do
      [] -> children
      live -> live
    end
  end

  defp counted?(%{skip?: false, valid?: true, column: column}) when is_binary(column), do: true
  defp counted?(_result), do: false

  defp goal_column([]), do: nil

  defp goal_column(children) do
    if Enum.all?(children, &done?/1),
      do: "Done",
      else: children |> Enum.map(& &1.column) |> Enum.min_by(&column_position/1)
  end

  defp done?(%{column: "Done"}), do: true
  defp done?(%{attrs: %{status: :completed}}), do: true
  defp done?(_result), do: false

  defp column_position(column) do
    Enum.find_index(Mapping.columns(), &(&1 == column)) || length(Mapping.columns())
  end

  # -- blocked status ----------------------------------------------------------

  defp block(%{valid?: true, attrs: %{status: :open} = attrs} = result, deps, completed) do
    if Enum.all?(deps, &MapSet.member?(completed, &1)),
      do: result,
      else: %{result | attrs: %{attrs | status: :blocked}}
  end

  defp block(result, _deps, _completed), do: result
end
