defmodule Kanban.Imports.Report.Export do
  @moduledoc """
  Writes the report of a run (`Kanban.Imports.Report.Entries`) as a JSON or CSV
  file (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 21.3). Pure.

  Both account for every issue and every file and cut no list. The names of
  the columns, the keys and the codes are fixed English words, not translated,
  so a script that reads one keeps working; `docs/imports.md` explains them.

  The CSV is one table: a row for each issue and then one for each file, told
  apart by `kind`. Every cell goes through `Kanban.CSV`, so Jira text that a
  spreadsheet would run as a formula stays text. The JSON holds the same
  entries with the counts and lists of the run page, and its text exactly as it
  is, since nothing runs it.
  """

  alias Kanban.CSV
  alias Kanban.Imports.Report.Entries

  @schema "stride.jira_import_report.v1"
  @header ~w(kind issue_key title file_name outcome reason_code reason board jira_url)

  @doc "The report as CSV; only the header when the run has no issues."
  @spec csv(Entries.t()) :: binary()
  def csv(%{issues: issues, files: files}) do
    rows = Enum.map(issues, &issue_row/1) ++ Enum.map(files, &file_row/1)
    CSV.encode([@header | rows])
  end

  defp issue_row(issue) do
    [
      "issue",
      issue.key,
      issue.title,
      nil,
      issue.outcome,
      issue.reason_code,
      issue.reason,
      issue.board,
      issue.url
    ]
  end

  defp file_row(file) do
    [
      "file",
      file.key,
      nil,
      file.filename,
      file.outcome,
      file.reason_code,
      nil,
      file.board,
      file.url
    ]
  end

  @doc "The report as JSON, generated at `now`."
  @spec json(Entries.t(), DateTime.t()) :: binary()
  def json(%{report: report} = entries, %DateTime{} = now) do
    ([schema: @schema, generated_at: now] ++ head(report) ++ lines(entries) ++ lists(report))
    |> Jason.OrderedObject.new()
    |> Jason.encode!()
  end

  defp head(report) do
    [
      run_id: report.run_id,
      status: report.status,
      counted: report.counted?,
      restricted_issues_included: report.restricted?,
      totals: %{issues: report.total, files: report.files.total},
      issue_counts: report.counts,
      file_counts: report.files.counts,
      boards: report.boards
    ]
  end

  defp lines(%{issues: issues, files: files}),
    do: [issues: Enum.map(issues, &issue_map/1), files: Enum.map(files, &file_map/1)]

  defp lists(report) do
    [
      left_in_jira: Enum.map(report.left_in_jira, &left_map/1),
      dropped: Enum.map(report.dropped, &dropped_map/1),
      unmatched_people: people(report)
    ]
  end

  defp issue_map(issue) do
    %{
      issue_key: issue.key,
      title: issue.title,
      outcome: issue.outcome,
      reason_code: issue.reason_code,
      reason: issue.reason,
      board: issue.board,
      jira_url: issue.url
    }
  end

  defp file_map(file) do
    %{
      issue_key: file.key,
      file_name: file.filename,
      outcome: file.outcome,
      reason_code: file.reason_code,
      board: file.board,
      jira_url: file.url
    }
  end

  # Without the epic's title: it may be restricted, and its issue says so.
  defp left_map(left) do
    %{
      epic_key: left.epic_key,
      project: left.project,
      issue_keys: left.keys,
      reason: left.reason,
      left_by: left.by_name,
      left_at: left.at
    }
  end

  defp dropped_map(drop), do: %{issue_key: drop.key, reason: drop.reason, by: drop.by}

  # Unknown once staging is purged, which an empty list would not say.
  defp people(%{staged?: false}), do: nil

  defp people(report),
    do: Enum.map(report.unmatched_people, &Map.take(&1, [:name, :roles, :issues]))
end
