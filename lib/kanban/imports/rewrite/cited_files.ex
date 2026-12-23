defmodule Kanban.Imports.Rewrite.CitedFiles do
  @moduledoc """
  The source files a draft's tasks cite, by whether the agent read them
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.5 and 6A.6).

  The coverage map names the files each task needs, and `download_results`
  what became of each file on the agent's side. Only a file the bundle lists
  and the agent reports as `downloaded` is copied onto its tasks at sign-off
  (`Kanban.Imports.Rewrite.Writer.Plan`); every other cited file is flagged
  in the coverage report (`Kanban.Imports.Rewrite.Coverage`). Both read this
  one rule, so a file is never copied and flagged, or neither.

  A pure function over untrusted agent data: an entry of the wrong shape
  cites nothing.
  """

  # The types of the warnings `refresh/5` works out.
  @types ~w(file_not_downloaded file_not_cited file_left_out)

  @type task_index :: non_neg_integer()

  @typedoc "Each cited file id with the indexes of the tasks citing it, ascending."
  @type cites :: %{integer() => [task_index()]}

  @doc """
  Splits the files cited in `coverage_map` into those the agent downloaded
  and those it never did. `listed_ids` are the ids in the bundle's `files`.
  A file with no download result, or that the bundle does not list, counts as
  not downloaded.

      iex> map = %{"tasks" => [%{"task_index" => 0, "files" => [7, 8]}]}
      iex> results = [%{"file_id" => 7, "result" => "downloaded"}]
      iex> Kanban.Imports.Rewrite.CitedFiles.split(map, results, [7, 8])
      %{downloaded: %{7 => [0]}, not_downloaded: %{8 => [0]}}
  """
  @spec split(term(), term(), [integer()]) :: %{downloaded: cites(), not_downloaded: cites()}
  def split(coverage_map, download_results, listed_ids) when is_list(listed_ids) do
    read = download_results |> downloaded_ids() |> MapSet.intersection(MapSet.new(listed_ids))

    {downloaded, not_downloaded} =
      coverage_map
      |> cites()
      |> Map.split_with(fn {file_id, _indexes} -> MapSet.member?(read, file_id) end)

    %{downloaded: downloaded, not_downloaded: not_downloaded}
  end

  @doc """
  The coverage report's warnings about files, each by file id: a
  `file_not_downloaded` for each cited file sign-off does not copy (`split/3`),
  with the citing task indexes, and a `file_not_cited` for each file of
  `listed_ids` that no task cites and that the map's `files_not_needed` does
  not name with a reason: sign-off deletes it. Only citations of the draft's
  first `task_count` tasks count.
  """
  @spec warnings(term(), term(), [integer()], non_neg_integer()) :: [map()]
  def warnings(coverage_map, download_results, listed_ids, task_count) do
    files = split(coverage_map, download_results, listed_ids)
    downloaded = by_tasks(files.downloaded, task_count)
    not_downloaded = by_tasks(files.not_downloaded, task_count)

    accounted_for =
      for({id, _tasks} <- downloaded ++ not_downloaded, do: id) ++ not_needed_ids(coverage_map)

    Enum.map(not_downloaded, &not_downloaded_warning/1) ++ not_cited(listed_ids, accounted_for)
  end

  @doc """
  The warnings of a stored coverage `report` (string keys) with those about
  files worked out again (`warnings/4`), for the page: a draft stored before
  Stride made them has none, and sign-off drops its files all the same.
  `draft` and `bundle` are the stored maps; with no report or no bundle there
  is nothing to work from, and the stored warnings are given as they are.

  The tasks at the indexes in `left_out`, the person's marks, cite nothing,
  as at sign-off. A listed file that only they cite gets a `file_left_out`
  warning with their indexes, since sign-off deletes it.
  """
  @spec refresh(map(), term(), map(), map(), list()) :: [map()]
  def refresh(report, coverage_map, draft, bundle, left_out) do
    stored = for %{} = warning <- List.wrap(report["warnings"]), do: warning

    if report == %{} or bundle == %{},
      do: stored,
      else:
        Enum.reject(stored, &(&1["type"] in @types)) ++
          again(coverage_map, draft, bundle, left_out)
  end

  defp again(coverage_map, draft, bundle, left_out) do
    count = task_count(draft)
    cited = coverage_map |> cites() |> by_tasks(count) |> Map.new()

    for warning <-
          coverage_map
          |> kept(left_out)
          |> warnings(draft["download_results"], listed_ids(bundle), count),
        do: warning |> left_out_warning(cited) |> Map.new(&string_key/1)
  end

  defp kept(%{"tasks" => entries} = coverage_map, left_out) when is_list(entries),
    do: %{coverage_map | "tasks" => Enum.reject(entries, &left_out?(&1, left_out))}

  defp kept(coverage_map, _left_out), do: coverage_map

  defp left_out?(%{"task_index" => index}, left_out), do: index in left_out
  defp left_out?(_entry, _left_out), do: false

  # `cited` has the citations of every task, so one that no kept task cites
  # but that is in it is cited by tasks left out.
  defp left_out_warning(%{type: "file_not_cited", file_id: id} = warning, cited)
       when is_map_key(cited, id),
       do: Map.merge(warning, %{type: "file_left_out", task_indexes: cited[id]})

  defp left_out_warning(warning, _cited), do: warning

  defp string_key({name, value}), do: {Atom.to_string(name), value}

  defp task_count(%{"tasks" => tasks}) when is_list(tasks), do: length(tasks)
  defp task_count(_draft), do: 0

  defp by_tasks(cites, task_count) do
    for {id, indexes} <- Enum.sort(cites),
        tasks = Enum.filter(indexes, &(&1 < task_count)),
        tasks != [],
        do: {id, tasks}
  end

  defp not_downloaded_warning({id, tasks}),
    do: %{type: "file_not_downloaded", file_id: id, task_indexes: tasks}

  defp not_cited(listed_ids, accounted_for) do
    listed_ids
    |> MapSet.new()
    |> MapSet.difference(MapSet.new(accounted_for))
    |> Enum.sort()
    |> Enum.map(&%{type: "file_not_cited", file_id: &1})
  end

  defp not_needed_ids(%{"files_not_needed" => entries}) when is_list(entries) do
    for %{"file_id" => id, "reason" => reason} when is_binary(reason) <- entries,
        String.trim(reason) != "",
        do: id
  end

  defp not_needed_ids(_coverage_map), do: []

  @doc "The ids in the `files` of a decoded bundle."
  @spec listed_ids(term()) :: [integer()]
  def listed_ids(%{"files" => files}) when is_list(files),
    do: for(%{"id" => id} when is_integer(id) <- files, do: id)

  def listed_ids(_bundle), do: []

  @doc "The Jira filename of each listed file of a decoded bundle, by id: untrusted text."
  @spec names(term()) :: %{integer() => String.t()}
  def names(%{"files" => files}) when is_list(files) do
    for %{"id" => id, "filename" => name} when is_integer(id) and is_binary(name) <- files,
        into: %{},
        do: {id, name}
  end

  def names(_bundle), do: %{}

  defp downloaded_ids(results) when is_list(results) do
    for %{"file_id" => id, "result" => "downloaded"} when is_integer(id) <- results,
        into: MapSet.new(),
        do: id
  end

  defp downloaded_ids(_results), do: MapSet.new()

  defp cites(%{"tasks" => entries}) when is_list(entries) do
    entries
    |> Enum.flat_map(&entry_files/1)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {file_id, indexes} -> {file_id, indexes |> Enum.uniq() |> Enum.sort()} end)
  end

  defp cites(_coverage_map), do: %{}

  defp entry_files(%{"task_index" => index, "files" => files})
       when is_integer(index) and index >= 0 and is_list(files),
       do: for(file_id when is_integer(file_id) <- files, do: {file_id, index})

  defp entry_files(_entry), do: []
end
