defmodule KanbanWeb.OrgLive.LegalHoldExports do
  @moduledoc """
  The Export held data section of `KanbanWeb.OrgLive.LegalHoldDetail`
  (W2883): the button that starts an export of everything the hold covers,
  one archive per covered workspace, and the hold's exports with their
  workspace, status, date and, once ready, a download link.

  The event it sends (`export_held_data`) is handled, and re-authorized, by
  the LiveView, and the download link goes through
  `KanbanWeb.WorkspaceExportController`, which re-checks org-admin of the
  export's workspace. It shows no matter name or reason.

  Each ready or expired export is marked signed or unsigned from its own
  row's `signed_key_id` (W2884), never from the current signing config, so
  what it says stays true for the export's whole life; a
  `signing_key_changed` failure says to request the export again
  (`KanbanWeb.WorkspaceLive.Exports.error_label/1`).
  """
  use KanbanWeb, :html

  import KanbanWeb.UserLive.SettingsComponents, only: [settings_card: 1]

  alias Kanban.Workspaces.Export
  alias Kanban.Workspaces.Export.WorkspaceExport
  alias KanbanWeb.WorkspaceLive.Exports

  attr :exports, :list, required: true

  def hold_exports(assigns) do
    assigns = assign(assigns, :active?, Exports.active?(assigns.exports))

    ~H"""
    <.settings_card
      id="legal-hold-export"
      title={gettext("Export held data")}
      hint={
        gettext(
          "One zip archive for each workspace this hold covers, with the boards it covers, the earlier versions it kept and this hold's record and release requests. The reason is never included. Archives are kept for %{days} days.",
          days: Export.retention_days()
        )
      }
    >
      <div class="flex flex-col gap-3 @md:flex-row @md:items-center">
        <.button
          id="legal-hold-export-request"
          type="button"
          variant="primary"
          class="btn btn-primary btn-sm"
          phx-click="export_held_data"
          phx-disable-with={gettext("Requesting...")}
          disabled={@active?}
        >
          {gettext("Export held data")}
        </.button>
        <p
          :if={@active?}
          id="legal-hold-export-in-progress"
          role="status"
          style="margin: 0; font-size: 12.5px; color: var(--ink-2);"
        >
          {gettext("An export is being prepared. You can leave this page; it keeps going.")}
        </p>
      </div>
    </.settings_card>

    <.settings_card
      id="legal-hold-exports"
      title={gettext("Exports of this hold")}
      hint={gettext("Only org-admins of this Organization can download an archive.")}
      compact
    >
      <p
        :if={@exports == []}
        id="legal-hold-exports-empty"
        style="margin: 0; padding: 10px 0; font-size: 13px; color: var(--ink-2);"
      >
        {gettext("No exports yet.")}
      </p>
      <ul id="legal-hold-export-rows" style="list-style: none; margin: 0; padding: 0;">
        <li
          :for={export <- @exports}
          id={"legal-hold-export-#{export.id}"}
          data-export-status={export.status}
          class="flex flex-col gap-2 @md:flex-row @md:items-center @md:gap-4"
          style="padding: 10px 0; border-bottom: 1px solid var(--line);"
        >
          <span class="@md:flex-1 min-w-0" style="font-size: 12.5px; overflow-wrap: anywhere;">
            <span style="display: block; font-weight: 600; color: var(--ink);">
              {export.workspace.name}
            </span>
            <span style="display: block; color: var(--ink-2);">
              {gettext("By %{requester}", requester: requester(export))} ·
              <.local_time value={export.inserted_at} /> · {Exports.format_bytes(export.byte_size)}
              <span :if={export.expires_at}>
                · {gettext("expires")} <.local_time value={export.expires_at} />
              </span>
            </span>
            <span
              :if={export.status == "failed"}
              id={"legal-hold-export-error-#{export.id}"}
              style="display: block; margin-top: 2px; color: var(--ink);"
            >
              {Exports.error_label(export.error)}
            </span>
            <span
              :if={export.status in ["succeeded", "expired"]}
              id={"legal-hold-export-signature-#{export.id}"}
              data-signed={to_string(signed?(export))}
              style="display: flex; align-items: center; gap: 4px; margin-top: 2px; color: var(--ink-2);"
            >
              <.icon
                name={if signed?(export), do: "hero-check-badge", else: "hero-exclamation-triangle"}
                class="size-4 flex-shrink-0"
              />
              <span :if={signed?(export)}>
                {gettext("Signed with key %{key_id}", key_id: export.signed_key_id)}
              </span>
              <span :if={!signed?(export)}>
                {gettext("Unsigned: this archive can't be verified.")}
              </span>
            </span>
          </span>
          <span
            id={"legal-hold-export-status-#{export.id}"}
            class="@md:w-24 @md:flex-shrink-0"
            style="font-size: 12px; font-family: var(--font-mono); color: var(--ink-2);"
          >
            {Exports.status_label(export.status)}
          </span>
          <div class="flex flex-wrap items-center gap-2 @md:flex-shrink-0 @md:w-24">
            <.link
              :if={Exports.downloadable?(export)}
              id={"download-legal-hold-export-#{export.id}"}
              href={~p"/workspace/exports/#{export.id}/download"}
              class="btn btn-soft btn-sm"
            >
              {gettext("Download")}
            </.link>
          </div>
        </li>
      </ul>
    </.settings_card>
    """
  end

  # From the row only, never the current signing config, so an export built
  # unsigned stays unsigned after a key is added.
  defp signed?(%WorkspaceExport{signed_key_id: key_id}), do: is_binary(key_id) and key_id != ""

  defp requester(%WorkspaceExport{requested_by: %{name: name}})
       when is_binary(name) and name != "",
       do: name

  defp requester(%WorkspaceExport{requested_by: %{email: email}}) when is_binary(email), do: email
  defp requester(_export), do: "—"
end
