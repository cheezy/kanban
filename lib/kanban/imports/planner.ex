defmodule Kanban.Imports.Planner do
  @moduledoc """
  Builds the preview of a fetched import run: what Import would write to
  each destination board, and what stops it
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 16.3 and 18).

  `plan/2` is a pure function of the run and its staged items. It:

    1. splits the items into epics and no-epic groups with
       `Kanban.Imports.Paths.split_rows/2`, the rows the **Rewrite or
       import** page shows, so the two pages count the same epics. Only the
       keys a row imports directly are mapped; not-started work is
       rewritten (or left in Jira), never imported field by field;
    2. decodes those items (`Kanban.Imports.Item.Decoder`), lays the run's
       saved mapping over the default one (`Kanban.Imports.Mapping.Overlay`),
       gives the issues that become goals the kind of an epic
       (`Kanban.Imports.Mapping.Promotion`) and runs each item through
       `Kanban.Imports.Mapping.Apply`. An issue closed
       as won't do, cancelled or duplicate is marked to be archived when the
       run imports **all** done work, and taken out otherwise
       (`Kanban.Imports.Mapping.Closed`);
    3. finds the *blocks* links that will be dropped with
       `Kanban.Imports.Mapping.Graph.dependencies/2`, and the board each
       goal goes on with `Kanban.Imports.Mapping.Graph.goal_boards/3`;
    4. totals, per destination board (one per Jira project, `board_of/1`;
       a goal is counted on the board holding most of its live children, as
       the write places it, section 10.2), the tasks by column and by type, the
       goals, the dropped links, the
       epics to rewrite and those left in Jira, the credential-shaped text
       found by `Kanban.Imports.Planner.CredentialScan`, and the blocking
       errors.

  A **blocking error** stops Import until it is fixed:

    * `:undecodable` - a staged issue to import cannot be read back
    * `:invalid` - an issue whose mapped task the task changeset refuses
      even with the defaults (`Mapping.Apply` returns `valid?: false`), one
      error per refused field
    * `:nothing_to_import` - no board gets a task, a goal or a rewrite,
      for instance when every epic is left in Jira

  An archived task counts in the Done column, where it is written.

  Everything else is shown but does not block: dropped links, values the
  mapping replaced with a default, and credential-shaped text, which the
  importer should remove in Jira and fetch again. A board with nothing to
  write is kept with `empty?: true` so its epics left in Jira still show;
  the writer skips it. Import is possible (`importable?`) only for a
  `fetched` run with no blocking error.

  Warnings and errors name the issue and the field, never a Jira value.
  Keys and project names stay strings, never atoms.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Imports
  alias Kanban.Imports.Item
  alias Kanban.Imports.Item.Decoder
  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Apply
  alias Kanban.Imports.Mapping.Closed
  alias Kanban.Imports.Mapping.Graph
  alias Kanban.Imports.Mapping.Overlay
  alias Kanban.Imports.Mapping.Promotion
  alias Kanban.Imports.Paths
  alias Kanban.Imports.Planner.CredentialScan
  alias Kanban.Imports.Run
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.Staging

  @typedoc """
  An epic or no-epic group, with its not-started issue count as the
  Rewrite or import page shows it (the epic's own row left out).
  """
  @type group :: %{
          id: String.t(),
          epic_key: String.t() | nil,
          project: String.t(),
          not_started: non_neg_integer()
        }

  @typedoc """
  Something that stops Import: its code, and the board, issue and field it
  concerns when there is one.
  """
  @type blocking_error :: %{
          code: :undecodable | :invalid | :nothing_to_import,
          project: String.t() | nil,
          key: String.t() | nil,
          field: String.t() | nil
        }

  @typedoc "What Import would write to one destination board."
  @type board :: %{
          project: String.t(),
          tasks: non_neg_integer(),
          by_column: %{String.t() => non_neg_integer()},
          by_type: %{work: non_neg_integer(), defect: non_neg_integer()},
          goals: non_neg_integer(),
          dropped_links: [Graph.dropped()],
          rewrite: [group()],
          left_in_jira: [group()],
          credential_warnings: [CredentialScan.warning()],
          blocking_errors: [blocking_error()],
          empty?: boolean()
        }

  @typedoc "The whole run mapped, as `map_run/2` returns it."
  @type mapped :: %{
          rows: [Paths.row()],
          items: [Item.t()],
          parents: [Item.t()],
          results: [Apply.result()],
          undecodable: [blocking_error()],
          dependencies: Graph.dependencies(),
          goal_boards: %{String.t() => String.t()},
          mapping: Mapping.t()
        }

  @type t :: %{
          run_id: integer(),
          boards: [board()],
          blocking_errors: [blocking_error()],
          blocking?: boolean(),
          importable?: boolean()
        }

  @doc """
  The preview of the run `run_id`: `{:ok, %{run: run, plan: plan}}`, or
  `{:error, :not_found}` for anyone who cannot import into the scope's
  destination workspace (`Kanban.Imports.get_run/2`). Reads the whole of
  staging (`Kanban.Imports.Staging.plan_items/1`) and writes nothing.
  """
  @spec preview(Scope.t() | nil, integer()) ::
          {:ok, %{run: Run.t(), plan: t()}} | {:error, :not_found}
  def preview(scope, run_id) when is_integer(run_id) do
    with {:ok, run} <- Imports.get_run(scope, run_id) do
      {:ok, %{run: run, plan: plan(run, Staging.plan_items(run))}}
    end
  end

  @doc """
  The plan of `run` for `staged_items`, its staged items with their whole
  `data`. Pure. See the module documentation.
  """
  @spec plan(Run.t(), [StagedItem.t()]) :: t()
  def plan(%Run{} = run, staged_items) when is_list(staged_items) do
    mapped = map_run(run, staged_items)
    pairs = Enum.zip(mapped.items, mapped.results)
    boards = boards({pairs, mapped.dependencies.dropped, mapped.goal_boards}, mapped.rows)

    finish(run, boards, mapped.undecodable ++ nothing_to_import(boards))
  end

  @doc """
  Maps the whole of `run` for `staged_items` the way `plan/2` counts it,
  so the write (`Kanban.Imports.Writer`) writes exactly what the preview
  showed. Pure.

  Returns the Rewrite or import page's `rows`, the decoded `items` to
  import and their `Kanban.Imports.Mapping.Apply` `results` (in the same
  order), the `parents` that are not imported (rewritten, or closed without
  being done and taken out) but can lead from an imported sub-task to its
  epic, so its goal is found through them, the
  `undecodable` blocking errors, the `dependencies` of
  `Kanban.Imports.Mapping.Graph.dependencies/2` (cycles already broken) and
  the `goal_boards` of `Kanban.Imports.Mapping.Graph.goal_boards/3`, and
  the `mapping` the items were mapped with, which the writer reads again for
  the columns and priorities of each issue's changelog. The dependencies and
  goal boards are computed over the whole run, since a link or a goal can
  span boards.
  """
  @spec map_run(Run.t(), [StagedItem.t()]) :: mapped()
  def map_run(%Run{} = run, staged_items) when is_list(staged_items) do
    rows = Paths.split_rows(run, staged_items)
    import_keys = import_keys(rows)
    {items, undecodable} = decode(staged_items, import_keys)
    # A parent that cannot be decoded blocks nothing: it is not written here.
    {parents, _undecodable} = decode(staged_items, parent_keys(staged_items, import_keys))

    run
    |> map_items(items, parents, rows)
    |> Map.merge(%{rows: rows, undecodable: undecodable})
  end

  @doc """
  The items of `run` that Import writes directly, decoded from
  `staged_items`, before any mapping: the ones the Mapping page lists. An
  issue that cannot be decoded is left out; the preview reports it.
  """
  @spec imported_items(Run.t(), [StagedItem.t()]) :: [Item.t()]
  def imported_items(%Run{} = run, staged_items) when is_list(staged_items) do
    keys = run |> Paths.split_rows(staged_items) |> import_keys()
    {items, _undecodable} = decode(staged_items, keys)
    items
  end

  # Each item through the run's mapping, then the issues closed without
  # being done, then the graph over what is left.
  defp map_items(run, items, parents, rows) do
    mapping = Overlay.build(items, run.mapping)
    items = Promotion.promote(items, mapping)
    results = Enum.map(items, &Apply.apply(&1, mapping))
    closed = Closed.closed_ids(items, results, rows, parents)

    Imports.Scope.chosen(run.scope).closed_work
    |> place_closed({items, results, parents}, closed)
    |> with_graph()
    |> Map.put(:mapping, mapping)
  end

  # Section 6.2: only a run that imports all done work archives the issues
  # `closed` without being done; any other leaves them out. Which children are
  # archived decides the goals' boards, and those decide how a duplicate epic
  # is archived, so they are marked once by project and then by board.
  defp place_closed("all", {items, results, parents}, closed) do
    put_archive = &Closed.put_archive(items, results, closed, board_of: &1)
    goal_boards = goal_boards(items, put_archive.(&board_of/1), parents)

    {items, put_archive.(&placed_board(&1, goal_boards)), parents}
  end

  defp place_closed(_recent_or_none, {items, results, parents}, closed) do
    {items, results, left_out} = Closed.leave_out(items, results, closed)
    {items, results, parents ++ left_out}
  end

  defp with_graph({items, results, parents}) do
    %{
      items: items,
      parents: parents,
      results: results,
      dependencies: Graph.dependencies(items, results: results, board_of: &board_of/1),
      goal_boards: goal_boards(items, results, parents)
    }
  end

  defp goal_boards(items, results, parents),
    do: Graph.goal_boards(items, results, board_of: &board_of/1, parents: parents)

  @doc """
  The board `item` is written to, given the `goal_boards` of `map_run/2`:
  a goal goes on the board `Kanban.Imports.Mapping.Graph` places it on,
  every other item on its own (`board_of/1`).
  """
  @spec placed_board(Item.t(), %{String.t() => String.t()}) :: String.t()
  def placed_board(%Item{} = item, goal_boards) when is_map(goal_boards),
    do: Map.get(goal_boards, item.external_id) || board_of(item)

  @doc """
  The destination board of `item`: its project (`container_ref`), or the
  part of its key before the dash when the project is missing.
  """
  @spec board_of(Item.t()) :: String.t()
  def board_of(%Item{container_ref: project}) when is_binary(project) and project != "",
    do: project

  def board_of(%Item{external_key: key}), do: key |> String.split("-", parts: 2) |> hd()

  # -- mapping --------------------------------------------------------------

  # Only the keys a row imports directly are mapped.
  defp import_keys(rows), do: rows |> Enum.flat_map(& &1.import) |> MapSet.new()

  # The parents of the items to import that are not imported themselves: a
  # done or started sub-task's story when that one has not started.
  defp parent_keys(staged_items, import_keys) do
    for %{parent_key: parent} = staged <- staged_items,
        MapSet.member?(import_keys, staged.key),
        not MapSet.member?(import_keys, parent),
        into: MapSet.new(),
        do: parent
  end

  defp decode(staged_items, keys) do
    staged_items
    |> Enum.filter(&MapSet.member?(keys, &1.key))
    |> Enum.map(&decode_staged/1)
    |> split_decoded()
  end

  defp split_decoded(tagged) do
    {decoded, errors} = Enum.split_with(tagged, &match?({:ok, _item}, &1))
    {untag(decoded), untag(errors)}
  end

  defp untag(tagged), do: Enum.map(tagged, &elem(&1, 1))

  defp decode_staged(staged) do
    case Decoder.decode(staged.data) do
      {:ok, item} -> {:ok, item}
      :error -> {:error, error(:undecodable, nil, staged.key, nil)}
    end
  end

  defp finish(run, boards, run_errors) do
    blocking? = run_errors != [] or Enum.any?(boards, &(&1.blocking_errors != []))

    %{
      run_id: run.id,
      boards: boards,
      blocking_errors: run_errors,
      blocking?: blocking?,
      importable?: run.status == :fetched and not blocking?
    }
  end

  # -- boards -----------------------------------------------------------------

  # One board per project that has an item to map or a row on the Rewrite
  # or import page.
  defp boards({pairs, dropped, goal_boards}, rows) do
    by_board = by_board(pairs, dropped, goal_boards, rows)

    (Map.keys(by_board.pairs) ++ Map.keys(by_board.rows))
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.map(&board(&1, by_board))
  end

  defp by_board(pairs, dropped, goal_boards, rows) do
    %{
      pairs: Enum.group_by(pairs, fn {item, _result} -> placed_board(item, goal_boards) end),
      dropped: group_dropped(pairs, dropped),
      rows: Enum.group_by(rows, & &1.project)
    }
  end

  defp board(project, by_board) do
    board(
      project,
      Map.get(by_board.pairs, project, []),
      Map.get(by_board.dropped, project, []),
      Map.get(by_board.rows, project, [])
    )
  end

  defp group_dropped(pairs, dropped) do
    board_by_id = Map.new(pairs, fn {item, _result} -> {item.external_id, board_of(item)} end)
    Enum.group_by(dropped, &dropped_board(&1, board_by_id))
  end

  # A dropped link is shown on the board of its blocked issue, or of its
  # blocker when the blocked issue is not imported.
  defp dropped_board(link, board_by_id),
    do: Map.get(board_by_id, link.blocked_id) || Map.get(board_by_id, link.blocker_id)

  defp board(project, pairs, dropped, rows) do
    written = for {_item, result} <- pairs, written?(result), do: result
    {rewrite, left} = groups(rows)

    written
    |> counts()
    |> Map.merge(%{
      project: project,
      dropped_links: dropped,
      rewrite: rewrite,
      left_in_jira: left,
      credential_warnings: credential_warnings(pairs),
      blocking_errors: Enum.flat_map(pairs, &invalid_errors(&1, project)),
      empty?: written == [] and rewrite == []
    })
  end

  defp counts(written) do
    {goals, tasks} = Enum.split_with(written, &(&1.attrs[:type] == :goal))

    %{
      tasks: length(tasks),
      by_column: by_column(tasks),
      by_type: by_type(tasks),
      goals: length(goals)
    }
  end

  # The epics and groups rewritten, and those left in Jira.
  defp groups(rows) do
    {for(row <- rows, row.leavable? and is_nil(row.left_in_jira), do: group(row)),
     for(row <- rows, row.left_in_jira, do: group(row))}
  end

  defp credential_warnings(pairs),
    do: Enum.flat_map(pairs, fn {item, _result} -> CredentialScan.scan(item) end)

  defp written?(%{skip?: false, valid?: true}), do: true
  defp written?(_result), do: false

  defp by_column(tasks) do
    zeros = Map.new(Mapping.columns(), &{&1, 0})

    Enum.reduce(tasks, zeros, fn task, counts -> Map.update(counts, task.column, 1, &(&1 + 1)) end)
  end

  defp by_type(tasks) do
    zeros = %{work: 0, defect: 0}

    Enum.reduce(tasks, zeros, fn task, counts ->
      Map.update(counts, task.attrs[:type], 1, &(&1 + 1))
    end)
  end

  defp group(row),
    do: %{
      id: row.id,
      epic_key: row.epic_key,
      project: row.project,
      not_started: row.counts.not_started
    }

  defp invalid_errors({item, %{skip?: false, valid?: false, warnings: warnings}}, project) do
    case for(%{code: :invalid, field: field} <- warnings, do: field) do
      [] -> [error(:invalid, project, item.external_key, nil)]
      fields -> Enum.map(fields, &error(:invalid, project, item.external_key, &1))
    end
  end

  defp invalid_errors(_pair, _project), do: []

  defp nothing_to_import(boards) do
    if Enum.all?(boards, & &1.empty?), do: [error(:nothing_to_import, nil, nil, nil)], else: []
  end

  defp error(code, project, key, field),
    do: %{code: code, project: project, key: key, field: field}
end
