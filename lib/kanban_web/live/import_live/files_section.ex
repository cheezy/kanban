defmodule KanbanWeb.ImportLive.FilesSection do
  @moduledoc """
  The files part of the run page's import report
  (`KanbanWeb.ImportLive.ReportSection`, `docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  sections 14.3 and 21.3): how many Jira files ended in each outcome, the
  files that stay links to Jira and those that failed, each with its issue's
  key and the reason, and **Retry failed files** while one can be tried
  again.

  Rendering only: `files` is a `t:Kanban.Imports.Report.Files.t/0`, and
  `KanbanWeb.ImportLive.Show` handles `retry_failed_files`. Keys and names
  are untrusted Jira text, rendered escaped; a name is shown as an upload of
  it would be stored. Each list shows its first 200 files.
  """
  use KanbanWeb, :html

  alias Kanban.Imports.Report.Files
  alias KanbanWeb.ImportLive.FileReasons
  alias KanbanWeb.TaskLive.AttachmentUploads

  # A run set to leave its files in Jira can list thousands.
  @max_files 200

  @h3_style "margin: 16px 0 0; font-size: 13px; font-weight: 600; color: var(--ink);"
  @h4_style "margin: 12px 0 0; font-size: 13px; font-weight: 600; color: var(--ink-2);"
  @list_style "list-style: none; margin: 8px 0 0; padding: 0;"
  @scroll_style "list-style: none; margin: 8px 0 0; padding: 0; max-height: 320px; overflow-y: auto;"
  @row_style "display: flex; flex-wrap: wrap; align-items: baseline; gap: 4px 12px; padding: 8px 0; border-top: 1px solid var(--line); font-size: 13px; line-height: 1.5;"
  @note_style "margin: 4px 0 0; font-size: 13px; color: var(--ink-2); line-height: 1.55;"

  @doc "The files part. `retry?` is whether the run still takes files."
  attr :files, :map, required: true
  attr :retry?, :boolean, required: true

  def files(assigns) do
    assigns =
      assign(assigns,
        shown: for(outcome <- Files.outcomes(), assigns.files.counts[outcome] > 0, do: outcome),
        h3_style: @h3_style,
        list_style: @list_style,
        row_style: @row_style,
        note_style: @note_style
      )

    ~H"""
    <div id="import-report-files" data-total={@files.total}>
      <h3 style={@h3_style}>{gettext("Files")}</h3>
      <p style={@note_style}>
        {ngettext(
          "%{count} Jira file, each counted once below",
          "%{count} Jira files, each counted once below",
          @files.total
        )}
      </p>
      <ul id="import-report-file-counts" aria-label={gettext("Files by outcome")} style={@list_style}>
        <li
          :for={outcome <- @shown}
          :key={outcome}
          id={"import-report-files-#{outcome}"}
          data-count={@files.counts[outcome]}
          style={@row_style}
        >
          <span style="color: var(--ink);">{outcome_label(outcome)}</span>
          <span style="margin-left: auto; font-weight: 600; color: var(--ink); font-variant-numeric: tabular-nums;">
            {@files.counts[outcome]}
          </span>
        </li>
      </ul>
      <p :if={@files.counts.waiting > 0} id="import-report-files-waiting-note" style={@note_style}>
        {gettext(
          "Waiting files are copied in the background. A rewritten issue's file that the plan or a limit refuses waits too: its rewrite's page lists it, and it is tried again every day."
        )}
      </p>

      <.file_list
        :if={@files.failed != []}
        id="import-report-failed-files"
        title={gettext("Files that failed")}
        files={@files.failed}
      />
      <div :if={@retry? and @files.retryable > 0} style="margin-top: 12px;">
        <.button
          id="retry-failed-files"
          phx-click="retry_failed_files"
          phx-disable-with={gettext("Retrying…")}
        >
          {gettext("Retry failed files")}
        </.button>
      </div>
      <.file_list
        :if={@files.linked != []}
        id="import-report-linked-files"
        title={gettext("Files left as links to Jira")}
        files={@files.linked}
      />
    </div>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :files, :list, required: true

  defp file_list(assigns) do
    {shown, more} = Enum.split(assigns.files, @max_files)

    assigns =
      assign(assigns,
        shown: shown,
        more: length(more),
        h4_style: @h4_style,
        scroll_style: @scroll_style,
        row_style: @row_style,
        note_style: @note_style
      )

    ~H"""
    <h4 id={"#{@id}-title"} style={@h4_style}>{@title}</h4>
    <ul id={@id} tabindex="0" aria-labelledby={"#{@id}-title"} style={@scroll_style}>
      <li
        :for={file <- @shown}
        :key={{file.key, file.id}}
        data-reason={file.reason}
        style={@row_style}
      >
        <span style="font-weight: 600; color: var(--ink);">{file.key}</span>
        <a
          :if={file.url}
          href={file.url}
          target="_blank"
          rel="noopener noreferrer"
          style="min-width: 0; color: var(--ink); text-decoration: underline; overflow-wrap: anywhere;"
        >
          {AttachmentUploads.display_name(file.filename)}
        </a>
        <span :if={!file.url} style="min-width: 0; color: var(--ink); overflow-wrap: anywhere;">
          {AttachmentUploads.display_name(file.filename)}
        </span>
        <span style="flex-basis: 100%; color: var(--ink-2);">{FileReasons.message(file.reason)}</span>
      </li>
    </ul>
    <p :if={@more > 0} id={"#{@id}-more"} style={@note_style}>
      {ngettext("and %{count} more", "and %{count} more", @more)}
    </p>
    """
  end

  @doc "A file's outcome as the report names it."
  @spec outcome_label(Files.outcome()) :: String.t()
  def outcome_label(:copied), do: gettext("Copied to Stride")
  def outcome_label(:linked), do: gettext("Left as links to Jira")
  def outcome_label(:failed), do: gettext("Could not be copied")
  def outcome_label(:waiting), do: gettext("Waiting to be copied")
  def outcome_label(:in_rewrite), do: gettext("Waiting for a rewrite")
  def outcome_label(:board_deleted), do: gettext("On issues of a board deleted since")
  def outcome_label(:not_imported), do: gettext("On issues with no task in Stride")
  def outcome_label(:restricted), do: gettext("On restricted comments, never copied or listed")
end
