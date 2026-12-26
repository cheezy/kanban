defmodule Kanban.Imports.Rewrite.Split do
  @moduledoc """
  Splits a run's staged items into what is imported directly and what is
  rewritten, one entry per epic and one per project for the issues with no
  epic (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.2, 6A.3, 6A.4
  and 10.2). The import and the rewrite are both built from this split.

  The path of an issue follows its status category (`status_category`),
  never its status name:

    * an issue that is in progress or in review is imported directly, and so
      is every done issue the run's scope fetched: done work is never
      rewritten, whatever its epic or its parent;
    * a not-started sub-task of a story that is in progress or in review is
      imported directly with its story, because it is part of the plan of the
      person doing the story;
    * every other issue, including one whose category is missing or unknown,
      is not started and is rewritten. There is no direct import of work not
      known to have started.

  The epic's own row goes where its goal comes from: it is imported when it is
  itself started or done, or when any **live** issue of the epic is imported
  (the import then creates the goal from the epic), and it is rewritten
  otherwise. A done issue whose resolution says it was closed without being
  done (`Kanban.Imports.Mapping.Resolution`) is not live: the import leaves
  it out or archives it, so a goal made only for it would be an open goal
  with no work, and the epic would never be offered for the rewrite. An
  entry whose directly imported issues are all like that has the path
  `:rewrite`, though `import` still names them. An issue in a done status the
  run's mapping puts in another column is live whatever its resolution, since
  the import writes it there as open work, which needs its goal.

  An issue belongs to the epic it names in `epic_key`. A sub-task names no
  epic: it belongs to its story's epic, when its story is staged and has one.
  Every other issue, including a sub-task whose story is not staged (a story
  the run's scope left out, such as one done before its window) and an
  initiative, belongs to the no-epic group of its project, the project being
  the part of its key before the dash.

  Split is a pure function. It reads only the run's id and `mapping`, and
  `run_id`, `key`, `status_category`, `epic_key`, `parent_key`,
  `data["kind"]`, `data["resolution"]` and `data["status"]` of each item, so a
  caller can load just those. Staged text is untrusted Jira text: it is
  compared and sorted, never turned into an atom.
  """

  alias Kanban.Imports.Mapping.Defaults
  alias Kanban.Imports.Mapping.Overlay
  alias Kanban.Imports.Mapping.Resolution
  alias Kanban.Imports.Run
  alias Kanban.Imports.StagedItem

  # Categories imported directly whatever the issue's parent.
  @imported ~w(in_progress review done)

  # A story in one of these categories brings its not-started sub-tasks.
  @in_progress ~w(in_progress review)

  @typedoc """
  What happens to an epic or a no-epic group: only `:rewrite`, only
  `:import`, or `:import_and_rewrite` when it holds both. Issues closed
  without being done do not make a `:rewrite` an `:import_and_rewrite`.
  """
  @type path :: :rewrite | :import | :import_and_rewrite

  @typedoc """
  The issues an entry holds by status category, the epic's own row left out.
  `in_progress` counts issues in review too.
  """
  @type counts :: %{
          not_started: non_neg_integer(),
          in_progress: non_neg_integer(),
          done: non_neg_integer()
        }

  @typedoc """
  One epic (`epic_key` set) or one project's issues with no epic (`epic_key`
  nil), with the keys imported directly and the keys rewritten.
  """
  @type entry :: %{
          epic_key: String.t() | nil,
          project: String.t(),
          path: path(),
          import: [String.t()],
          rewrite: [String.t()],
          counts: counts()
        }

  @doc """
  Splits `items`, the staged items of `run`, into one entry per epic and one
  per project for the issues with no epic.

  Every item's key lands in exactly one list of exactly one entry. Entries
  are ordered by project, each project's epics by issue number and then its
  no-epic group; the keys in a list are ordered by project and issue number.
  An epic none of whose issues is staged has no entry, and an entry may name
  an epic that is not itself staged.

  Raises `ArgumentError` when an item belongs to another run or has no key,
  which is a bug in the caller.

  ## Example

      iex> alias Kanban.Imports.{Run, StagedItem}
      iex> items = [
      ...>   %StagedItem{run_id: 1, key: "PROJ-1", status_category: "in_progress", data: %{"kind" => "epic"}},
      ...>   %StagedItem{run_id: 1, key: "PROJ-2", status_category: "in_progress", epic_key: "PROJ-1", parent_key: "PROJ-1", data: %{"kind" => "issue"}},
      ...>   %StagedItem{run_id: 1, key: "PROJ-3", status_category: "todo", epic_key: "PROJ-1", parent_key: "PROJ-1", data: %{"kind" => "issue"}}
      ...> ]
      iex> Kanban.Imports.Rewrite.Split.split(%Run{id: 1}, items)
      [
        %{
          epic_key: "PROJ-1",
          project: "PROJ",
          path: :import_and_rewrite,
          import: ["PROJ-1", "PROJ-2"],
          rewrite: ["PROJ-3"],
          counts: %{not_started: 1, in_progress: 1, done: 0}
        }
      ]
  """
  @spec split(Run.t(), [StagedItem.t()]) :: [entry()]
  def split(%Run{id: run_id} = run, items) when is_list(items) do
    Enum.each(items, &check_item!(&1, run_id))
    by_key = Map.new(items, &{&1.key, &1})

    items
    |> entries(by_key, run.mapping)
    |> Enum.sort_by(&entry_order/1)
  end

  defp entries(items, by_key, stored) do
    closed = closed_keys(items, Overlay.read!(stored).statuses)

    items
    |> Enum.group_by(&group(&1, by_key))
    |> Enum.map(&entry(&1, by_key, closed))
  end

  # The keys of the issues closed without being done that the mapping still
  # puts in Done. `changed` holds only the statuses an org-admin moved.
  defp closed_keys(items, changed) do
    for %StagedItem{status_category: "done", data: data} = item <- items,
        Resolution.reason(data["resolution"]) != nil,
        not moved_off_done?(data["status"], changed),
        into: MapSet.new(),
        do: item.key
  end

  defp moved_off_done?(%{} = status, changed) do
    key = Defaults.status_key(%{id: status["id"], name: status["name"]})
    match?(%{^key => %{"column" => column}} when column != "Done", changed)
  end

  defp moved_off_done?(_unknown, _changed), do: false

  defp check_item!(%StagedItem{run_id: run_id, key: key}, run_id) when is_binary(key), do: :ok

  defp check_item!(%StagedItem{run_id: run_id}, run_id),
    do: raise(ArgumentError, "staged item has no key")

  defp check_item!(_item, _run_id),
    do: raise(ArgumentError, "staged item belongs to another run")

  # -- grouping ------------------------------------------------------------------

  defp group(item, by_key), do: group(kind(item), item, by_key)

  defp group("epic", %StagedItem{key: key}, _by_key), do: {:epic, key}

  defp group(_kind, %StagedItem{epic_key: epic_key}, _by_key) when is_binary(epic_key),
    do: {:epic, epic_key}

  defp group("subtask", %StagedItem{} = item, by_key) do
    case Map.get(by_key, item.parent_key) do
      %StagedItem{epic_key: epic_key} when is_binary(epic_key) -> {:epic, epic_key}
      _no_epic -> {:no_epic, project(item.key)}
    end
  end

  defp group(_kind, %StagedItem{key: key}, _by_key), do: {:no_epic, project(key)}

  # -- paths ---------------------------------------------------------------------

  defp entry({{:epic, epic_key}, members}, by_key, closed) do
    {epics, issues} = Enum.split_with(members, &(&1.key == epic_key))
    paths = issues |> paths(by_key) |> place_epics(epics, closed)

    build(epic_key, project(epic_key), issues, paths, closed)
  end

  defp entry({{:no_epic, project}, members}, by_key, closed),
    do: build(nil, project, members, paths(members, by_key), closed)

  # {imported directly, rewritten}
  defp paths(issues, by_key), do: Enum.split_with(issues, &import?(&1, by_key))

  defp place_epics(paths, epics, closed),
    do: Enum.reduce(epics, paths, &place_epic(&1, &2, closed))

  defp import?(%StagedItem{status_category: category}, _by_key) when category in @imported,
    do: true

  defp import?(%StagedItem{} = item, by_key),
    do: kind(item) == "subtask" and story_in_progress?(Map.get(by_key, item.parent_key))

  defp story_in_progress?(%StagedItem{status_category: category}), do: category in @in_progress
  defp story_in_progress?(nil), do: false

  defp place_epic(epic, {imported, rewritten}, closed) do
    if epic.status_category in @imported or Enum.any?(imported, &live?(&1, closed)) do
      {[epic | imported], rewritten}
    else
      {imported, [epic | rewritten]}
    end
  end

  defp build(epic_key, project, issues, {imported, rewritten}, closed) do
    %{
      epic_key: epic_key,
      project: project,
      path: path(imported, rewritten, closed),
      import: sorted_keys(imported),
      rewrite: sorted_keys(rewritten),
      counts: counts(issues)
    }
  end

  defp path(_imported, [], _closed), do: :import

  defp path(imported, _rewritten, closed),
    do: if(Enum.any?(imported, &kept?(&1, closed)), do: :import_and_rewrite, else: :rewrite)

  # An imported epic is the entry's goal, whatever its own resolution: the
  # import keeps it while the entry has work to rewrite.
  defp kept?(item, closed), do: kind(item) == "epic" or live?(item, closed)

  # Not closed without being done.
  defp live?(%StagedItem{key: key}, closed), do: key not in closed

  defp counts(issues) do
    Map.merge(%{not_started: 0, in_progress: 0, done: 0}, Enum.frequencies_by(issues, &bucket/1))
  end

  defp bucket(%StagedItem{status_category: "done"}), do: :done

  defp bucket(%StagedItem{status_category: category}) when category in @in_progress,
    do: :in_progress

  defp bucket(_item), do: :not_started

  # -- keys and order ------------------------------------------------------------

  defp kind(%StagedItem{data: %{"kind" => kind}}), do: kind
  defp kind(_item), do: nil

  defp sorted_keys(items) do
    items
    |> Enum.map(& &1.key)
    |> Enum.sort_by(&key_order/1)
  end

  defp entry_order(%{epic_key: nil, project: project}), do: {project, 1, 0, ""}

  defp entry_order(%{epic_key: epic_key, project: project}),
    do: {project, 0, number(epic_key), epic_key}

  @doc """
  The sort key that orders issue keys by project, then issue number, then
  the key itself, so `PROJ-2` comes before `PROJ-10`. A key with no number
  after its dash sorts as number 0.

      iex> Enum.sort_by(["PAY-10", "API-3", "PAY-2"], &Split.key_order/1)
      ["API-3", "PAY-2", "PAY-10"]
  """
  @spec key_order(String.t()) :: {String.t(), integer(), String.t()}
  def key_order(key) when is_binary(key), do: {project(key), number(key), key}

  defp project(key), do: key |> String.split("-", parts: 2) |> hd()

  defp number(key) do
    with [_project, number] <- String.split(key, "-", parts: 2),
         {number, ""} <- Integer.parse(number) do
      number
    else
      _not_an_issue_key -> 0
    end
  end
end
