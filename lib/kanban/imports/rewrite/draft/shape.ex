defmodule Kanban.Imports.Rewrite.Draft.Shape do
  @moduledoc """
  The shape checks of a rewrite draft's coverage map and download results
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.5 and 16A.4), for
  `Kanban.Imports.Rewrite.Draft`.

  Only the shape is checked, and each task index against the draft's tasks.
  Whether the map covers the bundle is the coverage check that section 6A.5
  plans (`Rewrite.Coverage`, not yet built): the agent's claims are not
  trusted here. Errors name a JSON path and never quote a value.
  """

  @results ~w(downloaded skipped failed not_fetched)

  @doc """
  The download results a file may have.

      iex> Kanban.Imports.Rewrite.Draft.Shape.download_results()
      ["downloaded", "skipped", "failed", "not_fetched"]
  """
  @spec download_results() :: [String.t()]
  def download_results, do: @results

  @doc """
  The errors in `coverage_map`. Each `task_index` must be below `task_count`;
  when the draft's tasks are themselves unusable (`task_count` nil) the range
  is not checked.

      iex> Kanban.Imports.Rewrite.Draft.Shape.coverage_errors(%{"tasks" => [%{"task_index" => 0, "covers" => [%{"key" => "PAY-1"}]}]}, 1)
      []
  """
  @spec coverage_errors(term(), non_neg_integer() | nil) :: [map()]
  def coverage_errors(coverage_map, task_count) when is_map(coverage_map) do
    covered_task_errors(coverage_map["tasks"], task_count) ++
      optional_list_errors(coverage_map["dropped"], "coverage_map.dropped") ++
      optional_list_errors(coverage_map["files_not_needed"], "coverage_map.files_not_needed")
  end

  def coverage_errors(_coverage_map, _task_count),
    do: [error("coverage_map", "is required: an object with tasks, dropped and files_not_needed")]

  @doc """
  The errors in `download_results`: one entry per file, each with an integer
  `file_id` named once and a `result` from `download_results/0`.

      iex> Kanban.Imports.Rewrite.Draft.Shape.download_errors([%{"file_id" => 3, "result" => "skipped"}])
      []
  """
  @spec download_errors(term()) :: [map()]
  def download_errors(results) when is_list(results) do
    {errors, _seen} =
      results
      |> Enum.with_index()
      |> Enum.reduce({[], MapSet.new()}, fn {result, position}, {errors, seen} ->
        {new, seen} = download_result_errors(result, "download_results[#{position}]", seen)
        {errors ++ new, seen}
      end)

    errors
  end

  def download_errors(_results),
    do: [error("download_results", "is required: a list with the result of every file")]

  defp download_result_errors(%{"file_id" => id} = result, path, seen) when is_integer(id) do
    duplicate =
      if MapSet.member?(seen, id),
        do: [error("#{path}.file_id", "is named more than once")],
        else: []

    {duplicate ++ result_errors(result, path), MapSet.put(seen, id)}
  end

  defp download_result_errors(result, path, seen) when is_map(result),
    do:
      {[error("#{path}.file_id", "must be an integer file id")] ++ result_errors(result, path),
       seen}

  defp download_result_errors(_result, path, seen), do: {[error(path, "must be an object")], seen}

  defp result_errors(%{"result" => result}, _path) when result in @results, do: []

  defp result_errors(_result, path),
    do: [error("#{path}.result", "must be one of: #{Enum.join(@results, ", ")}")]

  # -- the coverage map's tasks ---------------------------------------------------

  defp covered_task_errors(tasks, task_count) when is_list(tasks) do
    tasks
    |> Enum.with_index()
    |> Enum.flat_map(fn {task, position} ->
      covered_task_error(task, "coverage_map.tasks[#{position}]", task_count)
    end)
  end

  defp covered_task_errors(_tasks, _task_count),
    do: [error("coverage_map.tasks", "must be a list with an entry per task")]

  defp covered_task_error(task, path, task_count) when is_map(task) do
    task_index_errors(task["task_index"], "#{path}.task_index", task_count) ++
      covers_errors(task["covers"], "#{path}.covers") ++
      optional_list_errors(
        task["files"],
        "#{path}.files",
        &is_integer/1,
        "must be a list of file ids"
      )
  end

  defp covered_task_error(_task, path, _task_count), do: [error(path, "must be an object")]

  defp task_index_errors(index, _path, nil) when is_integer(index) and index >= 0, do: []

  defp task_index_errors(index, _path, task_count)
       when is_integer(index) and index >= 0 and index < task_count,
       do: []

  defp task_index_errors(_index, path, nil), do: [error(path, "must be a task index")]

  defp task_index_errors(_index, path, task_count),
    do: [error(path, "must be a task index from 0 to #{task_count - 1}")]

  defp covers_errors(covers, path) when is_list(covers) do
    covers
    |> Enum.with_index()
    |> Enum.flat_map(fn {cover, position} -> cover_errors(cover, "#{path}[#{position}]") end)
  end

  defp covers_errors(_covers, path),
    do: [error(path, "must be a list of the keys and ids the task covers")]

  defp cover_errors(%{"key" => key} = cover, path) when is_binary(key),
    do:
      optional_list_errors(
        cover["ids"],
        "#{path}.ids",
        &is_binary/1,
        "must be a list of source ids"
      )

  defp cover_errors(cover, path) when is_map(cover),
    do: [error("#{path}.key", "must be a Jira key")]

  defp cover_errors(_cover, path), do: [error(path, "must be an object")]

  # An absent list is fine; a present one must be a list of objects, or of
  # values passing `valid?`.
  defp optional_list_errors(values, path),
    do: optional_list_errors(values, path, &is_map/1, "must be a list of objects")

  defp optional_list_errors(nil, _path, _valid?, _message), do: []

  defp optional_list_errors(values, path, valid?, message) when is_list(values) do
    if Enum.all?(values, valid?), do: [], else: [error(path, message)]
  end

  defp optional_list_errors(_values, path, _valid?, message), do: [error(path, message)]

  defp error(field, message), do: %{index: nil, field: field, message: message}
end
