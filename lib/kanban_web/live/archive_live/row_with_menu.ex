defmodule KanbanWeb.ArchiveLive.RowWithMenu do
  @moduledoc """
  One row of the archive page (`KanbanWeb.ArchiveLive.Index`) with its kebab
  action menu and, when the task has files, a disclosure listing them.

  The files are read-only here: each has Download, and the thumbnail and
  lightbox for an image, but no Delete. An archived task's files can be
  deleted again once the task is restored. The parent LiveView loads them
  through `Kanban.Attachments.list_attachments_by_task/3` and passes an empty
  list when the viewer may not see them or the board's plan hides them.
  """
  use KanbanWeb, :html

  alias KanbanWeb.TaskLive.Components.AttachmentItems

  @doc """
  Renders an archived row plus its action menu overlay. Passing the
  `toggle_*` attrs makes the row's leading cell render a chevron (a goal's
  own row); omitting them renders a plain archived row. `attachments` are
  the task's files, task-level and comment-level together. `held` (a legal
  hold covers the board) marks the row On hold and turns Delete forever off,
  with the lock and the hold sentence in the menu; Restore stays.
  """
  attr :task, :map, required: true
  attr :menu_open_for, :string, default: nil
  attr :can_modify, :boolean, default: false
  attr :toggle_event, :string, default: nil
  attr :toggle_group_key, :string, default: nil
  attr :expanded, :boolean, default: true
  attr :attachments, :list, default: []
  attr :held, :boolean, default: false
  attr :row_state, :any, default: nil

  def row_with_menu(assigns) do
    ~H"""
    <div data-archive-row-wrapper style="position: relative;">
      <KanbanWeb.ArchiveRow.archive_row
        task={@task}
        on_action_menu="open_archive_menu"
        toggle_event={@toggle_event}
        toggle_group_key={@toggle_group_key}
        expanded={@expanded}
        row_state={row_state(@held, @row_state)}
      />

      <div
        :if={@menu_open_for == to_string(@task.id)}
        data-archive-row-menu
        phx-click-away="close_archive_menu"
        style={[
          "position: absolute; right: 14px; top: 32px; z-index: 10;",
          "background: var(--surface);",
          "border: 1px solid var(--line); border-radius: 6px;",
          "box-shadow: 0 4px 14px rgba(0, 0, 0, 0.08);",
          "display: flex; flex-direction: column;",
          "min-width: 160px;"
        ]}
      >
        <button
          :if={@can_modify}
          type="button"
          data-archive-menu-restore
          phx-click="unarchive"
          phx-value-id={@task.id}
          style={[
            "padding: 8px 12px; border: 0; background: transparent;",
            "text-align: left; font: inherit; font-size: 12px;",
            "color: var(--ink); cursor: pointer;"
          ]}
        >
          {gettext("Restore")}
        </button>

        <div
          :if={@can_modify and @held}
          data-archive-menu-delete-held
          style="padding: 8px 12px; border-top: 1px solid var(--line); max-width: 240px;"
        >
          <button
            type="button"
            disabled
            aria-disabled="true"
            style={[
              "display: inline-flex; align-items: center; gap: 6px; padding: 0;",
              "border: 0; background: transparent; font: inherit; font-size: 12px;",
              "color: var(--ink-3); cursor: not-allowed;"
            ]}
          >
            <.icon name="hero-lock-closed" class="h-3.5 w-3.5" />
            {gettext("Delete forever")}
          </button>
          <p data-hold-sentence style="margin: 4px 0 0; font-size: 11px; color: var(--ink-2);">
            {KanbanWeb.HoldNotice.sentence()}
          </p>
        </div>

        <button
          :if={@can_modify and not @held}
          type="button"
          data-archive-menu-delete
          phx-click="delete"
          phx-value-id={@task.id}
          data-confirm={gettext("Are you sure you want to delete this task?")}
          style={[
            "padding: 8px 12px; border: 0; background: transparent;",
            "text-align: left; font: inherit; font-size: 12px;",
            "color: var(--st-blocked); cursor: pointer;",
            "border-top: 1px solid var(--line);"
          ]}
        >
          {gettext("Delete forever")}
        </button>

        <span
          :if={not @can_modify}
          data-archive-menu-read-only
          style="padding: 8px 12px; font-size: 11.5px; color: var(--ink-3); font-style: italic;"
        >
          {gettext("Read-only access")}
        </span>
      </div>

      <details
        :if={@attachments != []}
        id={"archive-files-#{@task.id}"}
        data-archive-row-files
        style={[
          "padding: 6px 14px 10px 136px;",
          "border-bottom: 1px solid var(--line); background: var(--surface);"
        ]}
      >
        <summary style="cursor: pointer; display: inline-flex; align-items: center; gap: 6px; font-size: 12px; color: var(--ink-2);">
          <.icon name="hero-paper-clip" class="w-4 h-4" />
          {ngettext("1 file", "%{count} files", length(@attachments))}
        </summary>
        <div style="margin-top: 8px; max-width: 640px;">
          <AttachmentItems.attachment_list
            attachments={@attachments}
            dom_prefix={"archive-files-#{@task.id}"}
          />
        </div>
      </details>
    </div>
    """
  end

  @doc """
  The row state `KanbanWeb.ArchiveRow.archive_row/1` shows: `:on_hold`
  while a legal hold covers the board, else the row's retention state. On
  hold comes first: no other state (such as a deletion date) applies while
  the row is held.
  """
  @spec row_state(boolean(), term()) :: term()
  def row_state(true, _retention_state), do: :on_hold
  def row_state(false, retention_state), do: retention_state
end
