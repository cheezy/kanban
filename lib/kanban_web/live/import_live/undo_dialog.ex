defmodule KanbanWeb.ImportLive.UndoDialog do
  @moduledoc """
  The run page's **Undo import** confirmation
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 13.7): the boards the run
  created, each with its task count, that are deleted with everything on
  them, and what has changed on them in Stride since the import, counted by
  kind. When anything has, it asks for the first board's name before Undo. It
  also says that the run's report goes, and its Jira data archive, when there
  is one.

  Rendering only: `KanbanWeb.ImportLive.Show` loads the preview
  (`Kanban.Imports.undo_preview/2`, a `t:Kanban.Imports.Undo.preview/0`) and
  handles `undo` and `cancel_undo`. Board names are user text and are only
  ever rendered escaped.
  """
  use KanbanWeb, :html

  alias Kanban.Imports.Undo.Changes

  @doc "The confirmation dialog."
  attr :preview, :map, required: true, doc: "a `t:Kanban.Imports.Undo.preview/0`"
  attr :archive?, :boolean, default: false, doc: "whether the run's Jira data can be downloaded"
  attr :form, Phoenix.HTML.Form, required: true
  attr :error, :string, default: nil

  def undo_dialog(assigns) do
    changes = for kind <- Changes.kinds(), assigns.preview.changes[kind] > 0, do: kind
    assigns = assign(assigns, :changed, changes)

    ~H"""
    <.modal
      id="undo-import-modal"
      label={gettext("Undo import")}
      show
      on_cancel={JS.push("cancel_undo")}
    >
      <.form
        for={@form}
        id="undo-import-form"
        phx-submit="undo"
        style="display: flex; flex-direction: column; gap: 14px;"
      >
        <h2 style="margin: 0; font-size: 17px; font-weight: 600; color: var(--ink);">
          {gettext("Undo this import?")}
        </h2>
        <p style="margin: 0; font-size: 13px; color: var(--ink-2); line-height: 1.55;">
          {gettext(
            "These boards are deleted with everything on them: their tasks, comments, files, labels, members, API tokens and webhook endpoints. Boards the import did not create are not touched. This cannot be reversed."
          )}
        </p>
        <p
          :if={@archive?}
          id="undo-import-archive"
          style="margin: 0; font-size: 13px; color: var(--ink-2); line-height: 1.55;"
        >
          {gettext(
            "The file of everything fetched from Jira is deleted too. To keep it, choose Download all Jira data first."
          )}
        </p>
        <p
          id="undo-import-report"
          style="margin: 0; font-size: 13px; color: var(--ink-2); line-height: 1.55;"
        >
          {gettext(
            "The import report is deleted too, with the reasons given for what was left out. To keep it, download it first."
          )}
        </p>

        <ul
          id="undo-import-boards"
          aria-label={gettext("Boards that are deleted")}
          style="list-style: none; margin: 0; padding: 0;"
        >
          <li
            :for={board <- @preview.boards}
            :key={board.id}
            style="display: flex; flex-wrap: wrap; justify-content: space-between; gap: 4px 12px; padding: 8px 0; border-top: 1px solid var(--line); font-size: 13px; color: var(--ink);"
          >
            <span style="font-weight: 600; overflow-wrap: anywhere;">{board.name}</span>
            <span style="color: var(--ink-2); font-variant-numeric: tabular-nums;">
              {ngettext("%{count} task", "%{count} tasks", board.task_count)}
            </span>
          </li>
        </ul>

        <div :if={@changed != []} id="undo-import-changes">
          <p style="margin: 0; font-size: 13px; font-weight: 600; color: var(--ink);">
            {gettext("Changed in Stride since the import")}
          </p>
          <ul style="margin: 6px 0 0; padding-left: 18px; font-size: 13px; color: var(--ink); line-height: 1.6;">
            <li :for={kind <- @changed} :key={kind} id={"undo-import-change-#{kind}"}>
              {change_label(kind, @preview.changes[kind])}
            </li>
          </ul>
        </div>

        <.input
          :if={@preview.confirm_name}
          field={@form[:confirm_name]}
          type="text"
          id="undo-import-confirm-name"
          label={gettext("Type %{name} to confirm", name: @preview.confirm_name)}
          autocomplete="off"
          required
        />
        <p
          :if={@error}
          id="undo-import-error"
          role="alert"
          style="margin: -6px 0 0; font-size: 12.5px; color: var(--st-blocked);"
        >
          {@error}
        </p>

        <div style="display: flex; flex-wrap: wrap; gap: 10px;">
          <.button id="confirm-undo-import" variant="primary" phx-disable-with={gettext("Undoing…")}>
            {gettext("Undo import")}
          </.button>
          <.button type="button" id="cancel-undo-import" phx-click="cancel_undo">
            {gettext("Keep the import")}
          </.button>
        </div>
      </.form>
    </.modal>
    """
  end

  @doc false
  def change_label(:tasks_added, count),
    do: ngettext("%{count} task added", "%{count} tasks added", count)

  def change_label(:tasks_edited, count),
    do: ngettext("%{count} task edited or moved", "%{count} tasks edited or moved", count)

  def change_label(:tasks_moved_away, count),
    do:
      ngettext(
        "%{count} task moved to another board, where it stays",
        "%{count} tasks moved to another board, where they stay",
        count
      )

  def change_label(:comments, count),
    do: ngettext("%{count} comment", "%{count} comments", count)

  def change_label(:files, count),
    do: ngettext("%{count} file uploaded", "%{count} files uploaded", count)

  def change_label(:agent_completions, count),
    do:
      ngettext(
        "%{count} task completed by an agent",
        "%{count} tasks completed by an agent",
        count
      )

  def change_label(:api_tokens, count),
    do: ngettext("%{count} API token", "%{count} API tokens", count)

  def change_label(:webhook_endpoints, count),
    do: ngettext("%{count} webhook endpoint", "%{count} webhook endpoints", count)

  def change_label(:members, count),
    do: ngettext("%{count} member added", "%{count} members added", count)
end
