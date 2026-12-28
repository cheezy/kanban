defmodule Kanban.Imports.Archive.Line do
  @moduledoc """
  One staged issue as the archive holds it
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 4 and 20): the JSON
  staging keeps, which is a `Kanban.Imports.Item`, without what a restricted
  Jira comment hides.

  An org-admin who may download the archive may not be allowed to read those
  comments in Jira, so, as everywhere else in the import, they are only
  counted:

    * a restricted comment is `{"restricted?": true}`: no id, author or time
      (staging already dropped its text);
    * a file a restricted comment points at, on this issue or another one
      (`Kanban.Imports.HiddenFiles`), is `{"restricted?": true}`: no id,
      name, address, size or author;
    * a changelog entry about a file that is not among the visible ones is
      left out, because Jira logs the file's name there
      (`Kanban.Imports.Rewrite.Bundle.Entry` does the same);
    * a changelog entry about a comment is `{"restricted?": true}`: Jira logs
      a deleted comment's text there, and not whether it was restricted;
    * a restricted worklog, or anything else among the fields that Jira marks
      as a restricted comment is marked, is `{"restricted?": true}`;
    * a changelog entry about logged time is `{"restricted?": true}` on an
      issue with a restricted worklog, or with worklogs Jira did not send:
      it says who logged how much and when, and not for which worklog;
    * `hidden_file_ids` and `hidden_file_marks` are left out: they say what
      those comments point at.

  Anything that does not say it is visible counts as restricted. Everything
  else is kept as it was staged, an issue without a key included. Pure.
  """

  alias Kanban.Imports.HiddenFiles

  @restricted %{"restricted?" => true}
  @internal ["hidden_file_ids", "hidden_file_marks"]
  # What Jira logs a change of for each worklog.
  @time_fields ~w(worklogid timespent timeestimate)

  @doc """
  `data`, the staged JSON of the issue with Jira id `external_id`, as the
  archive holds it. `hidden` is `Kanban.Imports.Staging.hidden_files/1` of
  the run.
  """
  @spec build(String.t(), map(), HiddenFiles.t()) :: map()
  def build(external_id, data, hidden) when is_binary(external_id) and is_map(data) do
    data
    |> Map.drop(@internal)
    |> replace("comments", &visible_comments/1)
    |> replace("attachments", &visible_files(&1, external_id, hidden))
    |> replace_transitions()
    |> replace_fields()
    |> replace_time_changes()
    |> replace_initiative(hidden)
  end

  # After the fields, where a restricted worklog is a marker by now.
  defp replace_time_changes(data) do
    if open_worklogs?(data),
      do: data,
      else: replace(data, "transitions", &mark_time_changes/1)
  end

  defp open_worklogs?(%{"fields" => %{"worklog" => %{"value" => value}}}),
    do: open_list?(value)

  defp open_worklogs?(_data), do: true

  defp open_list?(%{"worklogs" => worklogs, "total" => total})
       when is_list(worklogs) and is_integer(total),
       do: length(worklogs) >= total and @restricted not in worklogs

  defp open_list?(_unknown), do: false

  defp mark_time_changes(transitions),
    do: Enum.map(transitions, &if(changed(&1) in @time_fields, do: @restricted, else: &1))

  defp replace_fields(%{"fields" => fields} = data), do: %{data | "fields" => visible(fields)}
  defp replace_fields(data), do: data

  # Jira's own marks, as `Normalize.Activity.restricted?/1` reads them.
  defp visible(%{"visibility" => %{}}), do: @restricted
  defp visible(%{"jsdPublic" => false}), do: @restricted
  defp visible(%{} = map), do: Map.new(map, fn {key, value} -> {key, visible(value)} end)
  defp visible(list) when is_list(list), do: Enum.map(list, &visible/1)
  defp visible(value), do: value

  defp visible_comments(comments), do: Enum.map(comments, &visible_or_marker/1)

  defp visible_files(files, issue_id, hidden), do: Enum.map(files, &file(&1, issue_id, hidden))

  # After the files, so only the visible ones still have an id.
  defp replace_transitions(data),
    do: replace(data, "transitions", &visible_transitions(&1, list(data, "attachments")))

  # The epic's own parent is an item too. Nothing fills its comments or files
  # today; it gets the same rules, so it cannot start to leak them.
  defp replace_initiative(%{"initiative" => %{"external_id" => id} = initiative} = data, hidden)
       when is_binary(id),
       do: %{data | "initiative" => build(id, initiative, hidden)}

  defp replace_initiative(data, _hidden), do: data

  defp replace(data, key, fun) do
    case data do
      %{^key => values} when is_list(values) -> %{data | key => fun.(values)}
      _none -> data
    end
  end

  defp list(data, key) do
    case data do
      %{^key => values} when is_list(values) -> values
      _none -> []
    end
  end

  defp visible_or_marker(%{"restricted?" => false} = entry), do: entry
  defp visible_or_marker(_restricted), do: @restricted

  defp file(%{"restricted?" => false, "external_id" => id} = file, issue_id, hidden)
       when is_binary(id) do
    names = %{external_id: id, filename: file["filename"]}
    if HiddenFiles.hidden?(names, issue_id, hidden), do: @restricted, else: file
  end

  defp file(_restricted, _issue_id, _hidden), do: @restricted

  defp visible_transitions(transitions, files) do
    ids = for %{"external_id" => id} <- files, into: MapSet.new(), do: id

    transitions
    |> Enum.reject(&(changed(&1) == "attachment" and not only_of?(&1, ids)))
    |> Enum.map(&if(changed(&1) == "comment", do: @restricted, else: &1))
  end

  defp only_of?(transition, ids) do
    named = Enum.reject([transition["from_id"], transition["to_id"]], &is_nil/1)
    named != [] and Enum.all?(named, &(&1 in ids))
  end

  # The name of the field a changelog entry is about.
  defp changed(%{"field" => field}) when is_binary(field),
    do: field |> String.trim() |> String.downcase()

  defp changed(_transition), do: nil
end
