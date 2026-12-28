defmodule KanbanWeb.ImportLive.ArchiveSection do
  @moduledoc """
  The run page's **Download all Jira data**
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 4): a link to the run's
  archive (`KanbanWeb.ImportArchiveController`), with how many issues it
  holds, its size, and how long it is kept.

  `load/1` puts the archive of the page's run in `@archive`, nil for a run
  that has none: one still fetching, one that ended without an import, or one
  fetched before archives existed. The page has loaded the run for the
  signed-in org-admin; the download checks the role again itself.
  """
  use KanbanWeb, :html

  alias Kanban.Imports.Archive
  alias Kanban.Imports.RunArchive
  alias KanbanWeb.WorkspaceLive.Exports

  @doc "Assigns the archive of the socket's `@run`, or nil, as `@archive`."
  @spec load(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def load(%{assigns: %{run: %{status: status} = run}} = socket)
      when status in [:fetched, :importing, :imported],
      do: Phoenix.Component.assign(socket, :archive, Archive.get(run))

  def load(socket), do: Phoenix.Component.assign(socket, :archive, nil)

  @doc "The download button and what the file is."
  attr :archive, RunArchive, required: true

  def archive_section(assigns) do
    ~H"""
    <div id="jira-data-archive" style="margin-top: 14px;">
      <.button
        id="download-jira-data"
        href={~p"/imports/#{@archive.run_id}/archive"}
        aria-describedby="jira-data-archive-note"
      >
        {gettext("Download all Jira data")}
      </.button>
      <p
        id="jira-data-archive-note"
        style="margin: 6px 0 0; font-size: 12.5px; color: var(--ink-2); line-height: 1.55;"
      >
        {ngettext(
          "Everything this import fetched: %{count} issue in one file (%{size}). It is deleted when the import is cancelled, is undone or fails.",
          "Everything this import fetched: %{count} issues in one file (%{size}). It is deleted when the import is cancelled, is undone or fails.",
          @archive.item_count,
          size: Exports.format_bytes(@archive.byte_size)
        )}
      </p>
    </div>
    """
  end
end
