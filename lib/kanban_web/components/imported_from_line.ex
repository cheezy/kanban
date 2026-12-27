defmodule KanbanWeb.ImportedFromLine do
  @moduledoc """
  The "Imported from PAY-88" line of an imported task
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 12): under the task's title
  in the task view (`KanbanWeb.TaskLive.ImportedFromComponent`), and under each
  sample card of an import's preview (`KanbanWeb.ImportLive.PreviewSamples`).

  The key is untrusted Jira text and is rendered escaped. Pass as `url` only
  what `Kanban.Imports.TaskLink.Display.browse_url/1` returns, which checks the
  site and the key; with nil the key is shown without a link.
  """
  use KanbanWeb, :html

  attr :key, :string, default: nil, doc: "the issue's key; \"Jira\" is shown for nil"
  attr :url, :string, default: nil
  attr :at, :any, default: nil, doc: "when the task was imported; no date is shown for nil"

  def imported_from_line(assigns) do
    ~H"""
    <p
      data-imported-from-line
      style="display: flex; flex-wrap: wrap; align-items: baseline; gap: 6px; margin: 6px 0 0; font-size: 12px; color: var(--ink-3); overflow-wrap: anywhere;"
    >
      <.icon name="hero-arrow-down-tray" class="w-3 h-3 self-center" />
      <span>{gettext("Imported from")}</span>
      <a
        :if={@url}
        href={@url}
        target="_blank"
        rel="noopener noreferrer"
        data-imported-from-key
        style="font-family: var(--font-mono); text-decoration: underline;"
      >
        {@key}
      </a>
      <span
        :if={!@url}
        data-imported-from-key
        style="font-family: var(--font-mono); color: var(--ink-2);"
      >
        {@key || gettext("Jira")}
      </span>
      <span :if={@at} aria-hidden="true">·</span>
      <.local_time :if={@at} value={@at} style={:short_date} />
    </p>
    """
  end
end
