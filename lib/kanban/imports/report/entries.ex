defmodule Kanban.Imports.Report.Entries do
  @moduledoc """
  The report of a run (`Kanban.Imports.Report`) with one entry for every issue
  and one for every file, for `Kanban.Imports.Report.Export` to write. Pure.

  Each entry has the outcome the run page counts it under, and a
  `reason_code`, a fixed word that says why where the outcome alone does not:

    * a dropped issue: `dropped_by_person` or `dropped_by_agent`, with the
      reason they gave in `reason`;
    * an issue left in Jira: `left_by_person`, with their reason;
    * an issue held out of a rewrite: `credential_shaped_text`;
    * a restricted issue not sent to the agent: `restricted_in_jira`;
    * an issue on a board that failed: the board's error code
      (`Kanban.Imports.Importing.board_error_codes/0`);
    * an issue not written: `closed_without_being_done` when the import left it
      out for that, or `not_covered_by_rewrite` when its epic was signed off
      with no task from it;
    * a file: why it is not in Stride
      (`t:Kanban.Imports.Rewrite.SourceFiles.reason/0`, or `not_used`), or
      `restricted_comment`.

  A file leaves Stride's control once downloaded, so some text is left out of
  it:

    * the title of an issue that is restricted in Jira or was ever held out of
      a rewrite, or may have been when its rewrite went with a deleted board, and
      the names and addresses of its files;
    * every reason given for dropping or leaving in Jira an issue of the same
      epic, or of the same project's issues with no epic, which can repeat its
      text;
    * everything about a file a restricted comment points at but its issue's
      key;
    * any title, reason or file name that looks like a credential
      (`Kanban.Imports.Report.SafeText`).

  The entry itself is always there. What is left is untrusted Jira text.
  """

  alias Kanban.Imports
  alias Kanban.Imports.Report
  alias Kanban.Imports.Report.Classify
  alias Kanban.Imports.Report.Files
  alias Kanban.Imports.Report.SafeText
  alias Kanban.Imports.Rewrite.Split
  alias Kanban.Imports.Run
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.TaskLink.Display

  @typedoc "One issue. `board` is the Jira project whose board it belongs to."
  @type issue :: %{
          key: String.t(),
          title: String.t() | nil,
          outcome: Classify.outcome(),
          reason_code: String.t() | nil,
          reason: String.t() | nil,
          board: String.t(),
          url: String.t() | nil
        }

  @typedoc "One file, with the key and the board of its issue."
  @type file :: %{
          key: String.t(),
          filename: String.t() | nil,
          outcome: Files.outcome(),
          reason_code: String.t() | nil,
          board: String.t(),
          url: String.t() | nil
        }

  @type t :: %{report: Report.t(), issues: [issue()], files: [file()]}

  @doc """
  The entries of `report`, the report of `run` built from `sources` and `files`
  (`Kanban.Imports.Report.Files.all/3`): the issues in the report's order, the
  files by their issue's key. `sources` also has `held_out`
  (`Kanban.Imports.Report.Sources.held_out/1`). The report's lists of dropped
  issues and of work left in Jira come back with the same reasons left out.
  """
  @spec build(Report.t(), Run.t(), map(), [Files.file()]) :: t()
  def build(report, %Run{} = run, sources, files) do
    context =
      Map.merge(sources, %{
        items: Map.new(sources.items, &{&1.key, &1}),
        uncovered: uncovered(run, sources),
        held_out: held_out(sources)
      })

    context = Map.put(context, :hidden_groups, hidden_groups(report.issues, context))

    %{
      report: safe_lists(report, context),
      issues: Enum.map(report.issues, &issue(&1, context)),
      files: files(files, report.issues, context)
    }
  end

  # The known ones, and every issue of a rewrite that can no longer say.
  defp held_out(%{rows: rows, held_out: known} = sources) do
    for %{rewrite: [_ | _]} = row <- bundled(rows, sources),
        unsaid?(row, sources.rewrites[row.id], sources),
        key <- row.rewrite ++ row.import,
        into: known,
        do: key
  end

  # What was left in Jira before the import never had a bundle.
  defp bundled(rows, %{left_choices: left}), do: Enum.reject(rows, &is_map_key(left, &1.id))

  # A deleted board took its rewrites along, and what they held out may be on
  # another board.
  defp unsaid?(%{project: project}, nil, %{boards: boards}),
    do: Enum.any?(boards, &(&1.key == project and deleted?(&1)))

  # Left in Jira before Stride kept the keys its bundle held out.
  defp unsaid?(_row, %{status: :left_in_jira, held_out_keys: nil}, _sources), do: true
  defp unsaid?(_row, _rewrite, _sources), do: false

  defp deleted?(board), do: match?(%{status: :written, board_name: nil}, board)

  # A reason given in one of these can name the issue that is not to be named,
  # whichever issue it was given for. An epic is an issue of its own group.
  defp hidden_groups(issues, context) do
    for %{key: key, group: group} <- issues,
        hidden?(key, context),
        into: MapSet.new(),
        do: group
  end

  defp safe_lists(report, context) do
    %{
      report
      | dropped: for(drop <- report.dropped, do: safe_reason(drop, drop.group, context)),
        left_in_jira:
          for(left <- report.left_in_jira, do: safe_reason(left, left.group_key, context))
    }
  end

  defp safe_reason(%{reason: reason} = entry, group, context),
    do: %{entry | reason: safe_reason_text(reason, group, context)}

  defp safe_reason_text(reason, group, %{hidden_groups: hidden}),
    do: if(group in hidden, do: nil, else: SafeText.text(reason))

  # -- issues ---------------------------------------------------------------------

  defp issue(%{key: key, outcome: outcome, project: project} = issue, context) do
    {code, reason} = reason(issue, context)

    %{
      key: key,
      title: title(key, context),
      outcome: outcome,
      reason_code: code,
      reason: safe_reason_text(reason, issue.group, context),
      board: project,
      url: Display.browse_url(%TaskLink{source_site: context.site, key: key})
    }
  end

  defp title(key, context) do
    if hidden?(key, context),
      do: nil,
      else: SafeText.text(context.items[key].data["title"])
  end

  # Text of it stays in Jira: restricted there, or held out for what it holds.
  defp hidden?(key, %{items: items, held_out: held_out}),
    do: key in held_out or match?(%{data: %{"restricted?" => true}}, items[key])

  defp reason(%{outcome: :dropped, key: key, group: group}, context) do
    %{by: by, reason: reason} = context.rewrites[group].drops[key]
    {"dropped_by_#{by}", reason}
  end

  defp reason(%{outcome: :left_in_jira, group: group}, context) do
    left =
      case context.rewrites[group] do
        %{status: :left_in_jira} = rewrite -> rewrite
        _no_rewrite -> context.left_choices[group]
      end

    {"left_by_person", left.reason}
  end

  defp reason(%{outcome: :held_out}, _context), do: {"credential_shaped_text", nil}
  defp reason(%{outcome: :restricted_not_sent}, _context), do: {"restricted_in_jira", nil}

  defp reason(%{outcome: :failed, project: project}, context),
    do: {Enum.find_value(context.boards, &(&1.key == project && &1.error)), nil}

  defp reason(%{outcome: :not_written, key: key}, context),
    do: {Map.get(context.uncovered, key), nil}

  defp reason(_in_stride_or_on_its_way, _context), do: {nil, nil}

  # Why an issue may not have been written, by key.
  defp uncovered(run, sources) do
    signed_off =
      for %{id: id, rewrite: keys} <- sources.rows,
          match?(%{status: :signed_off}, sources.rewrites[id]),
          key <- keys,
          into: %{},
          do: {key, "not_covered_by_rewrite"}

    run
    |> closed_keys(sources.items)
    |> Map.new(&{&1, "closed_without_being_done"})
    |> Map.merge(signed_off)
  end

  # An import of all closed work writes these too, archived.
  defp closed_keys(run, items) do
    if Imports.Scope.chosen(run.scope).closed_work == "all",
      do: [],
      else: Split.closed_keys(run, items)
  end

  # -- files ----------------------------------------------------------------------

  defp files(files, issues, context) do
    issues = Map.new(issues, &{&1.key, &1})

    for {_outcome, %{key: key}} = file <- Files.sort(files),
        do: file(file, Map.fetch!(issues, key), hidden?(key, context))
  end

  defp file({outcome, file}, issue, hidden?) do
    {name, url} = shown(file, hidden?)

    %{
      key: issue.key,
      filename: name,
      outcome: outcome,
      reason_code: file_reason(outcome, file),
      board: issue.project,
      url: url
    }
  end

  defp shown(_file, true), do: {nil, nil}
  defp shown(file, false), do: {SafeText.file_name(file.filename), file.url}

  defp file_reason(:restricted, _file), do: "restricted_comment"
  defp file_reason(_outcome, %{reason: reason}), do: reason
end
