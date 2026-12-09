defmodule KanbanWeb.OrgLive.LegalHoldDetail do
  @moduledoc """
  The org-admin page of one legal hold at `/org/legal-holds/:id` (W2882,
  `docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §6.6, §7.4, §13): its matter
  name, reason, what it covers and the boards, tasks and revisions it keeps,
  every release request with its note, who asked and when, its date and
  whether it was cancelled or applied, and **Release** or, while a release is
  pending, **Cancel release**. Release asks for a note and shows the release
  date, 7 days on, with the estimated count of archived tasks the next nightly
  run would then delete (`Kanban.LegalHolds.release_estimate/3`). A released
  hold offers neither, and nothing on the page edits or deletes a hold.

  The hold is loaded through `Kanban.LegalHolds`, scoped to the actor's own
  Organization, so another Organization's id, a missing id or one that is not
  a number redirects to the list as not found. Every event re-reads the actor
  and their org-admin role first (`KanbanWeb.OrgLive.OrgAdminCheck`) and acts
  on the hold id loaded at mount, never one from params; the context checks
  once more and refuses a second open release. A refused event is audited as
  `permission_denied` and redirects to `/boards`.

  **Export held data** (W2883, `KanbanWeb.OrgLive.LegalHoldExports`) starts
  one export per workspace the hold covers, released or not, through
  `Kanban.LegalHolds.export_held_data/2`, and lists the hold's exports with
  their status and download link. Once connected the page follows those
  workspaces' export topics and re-reads the list, after the org-admin check,
  when one changes.

  The reason is decrypted only for this page: it is never put in the page
  title, a flash, a URL or a `phx-value`, and the matter name never is either.
  """
  use KanbanWeb, :live_view

  import KanbanWeb.OrgLive.LegalHoldExports, only: [hold_exports: 1]
  import KanbanWeb.OrgLive.OrgAdminCheck, only: [with_org_admin: 2, refuse: 1]
  import KanbanWeb.UserLive.SettingsComponents, only: [settings_card: 1]

  on_mount {KanbanWeb.UserAuth, :require_org_admin}

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.LegalHolds
  alias Kanban.Workspaces.Export
  alias KanbanWeb.OrgLive.FormParams
  alias KanbanWeb.OrgLive.LegalHoldsView

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    socket =
      socket
      |> assign(:page_title, gettext("Legal hold"))
      |> assign(:organization, socket.assigns.current_organization)
      |> assign(:hold_id, id)
      |> assign(:subscribed, MapSet.new())
      |> assign_note(%{})

    {:ok, load(socket, socket.assigns.current_scope.user)}
  end

  @impl true
  def handle_event("validate_note", %{"release" => params}, socket) when is_map(params) do
    with_org_admin(socket, fn _actor -> {:noreply, assign_note(socket, params)} end)
  end

  def handle_event("request_release", %{"release" => params}, socket) when is_map(params) do
    params = FormParams.scalar(params)

    with_org_admin(socket, fn actor ->
      actor
      |> Scope.for_user()
      |> LegalHolds.request_release(socket.assigns.hold_id, %{note: params["note"]})
      |> respond(assign_note(socket, params), actor, gettext("Release requested."))
    end)
  end

  def handle_event("cancel_release", _params, socket) do
    with_org_admin(socket, fn actor ->
      actor
      |> Scope.for_user()
      |> LegalHolds.cancel_release(socket.assigns.hold_id)
      |> respond(socket, actor, gettext("Release cancelled. The hold stays in place."))
    end)
  end

  def handle_event("export_held_data", _params, socket) do
    with_org_admin(socket, fn actor ->
      actor
      |> Scope.for_user()
      |> LegalHolds.export_held_data(socket.assigns.hold_id)
      |> respond_export(socket, actor)
    end)
  end

  def handle_event(_event, _params, socket),
    do: with_org_admin(socket, fn _actor -> {:noreply, socket} end)

  @impl true
  def handle_info({Export, :export_updated, _workspace_id}, socket),
    do: with_org_admin(socket, fn actor -> {:noreply, load_exports(socket, actor)} end)

  def handle_info(_message, socket), do: {:noreply, socket}

  # Its own replies, so a half-typed release note is never cleared.
  defp respond_export({:ok, exports}, socket, actor) do
    message =
      ngettext(
        "Export started for %{count} workspace. Its status and download link appear below.",
        "Export started for %{count} workspaces. Their status and download links appear below.",
        length(exports)
      )

    {:noreply, socket |> load_exports(actor) |> put_flash(:info, message)}
  end

  defp respond_export({:error, :unauthorized}, socket, _actor), do: {:noreply, refuse(socket)}
  defp respond_export({:error, :not_found}, socket, _actor), do: {:noreply, not_found(socket)}

  defp respond_export({:error, reason}, socket, actor),
    do: {:noreply, socket |> load_exports(actor) |> put_flash(:error, error_text(reason))}

  defp respond({:ok, _request}, socket, actor, done) do
    {:noreply, socket |> assign_note(%{}) |> load(actor) |> put_flash(:info, done)}
  end

  defp respond({:error, %Ecto.Changeset{} = changeset}, socket, actor, _done),
    do: {:noreply, socket |> load(actor) |> assign(:note_form, to_form(changeset, as: :release))}

  defp respond({:error, :unauthorized}, socket, _actor, _done), do: {:noreply, refuse(socket)}

  defp respond({:error, :not_found}, socket, _actor, _done), do: {:noreply, not_found(socket)}

  defp respond({:error, reason}, socket, actor, _done),
    do: {:noreply, socket |> load(actor) |> put_flash(:error, error_text(reason))}

  defp error_text(:release_pending),
    do: gettext("A release of this hold is already pending. Nothing was requested.")

  defp error_text(:released), do: gettext("This hold has already been released.")
  defp error_text(:no_pending_release), do: gettext("This hold has no pending release.")

  defp error_text({:already_running, workspace}),
    do:
      gettext(
        "An export of this hold's data from %{workspace} is still being prepared. Nothing was started.",
        workspace: workspace.name
      )

  defp error_text(:nothing_to_export),
    do: gettext("This hold covers no workspace, so there is nothing to export.")

  defp error_text(:export_failed),
    do: gettext("The export could not be started. Please try again.")

  defp assign_note(socket, params) do
    changeset =
      params |> Map.take(["note"]) |> FormParams.scalar() |> LegalHolds.change_release_request()

    assign(socket, :note_form, to_form(changeset, as: :release))
  end

  defp load(socket, %User{} = actor) do
    actor
    |> Scope.for_user()
    |> fetch_page(socket.assigns.hold_id)
    |> assign_page(socket)
    |> load_exports(actor)
  end

  defp load_exports(%{assigns: %{page: nil}} = socket, _actor), do: assign(socket, :exports, [])

  defp load_exports(socket, %User{} = actor) do
    actor
    |> Scope.for_user()
    |> LegalHolds.list_held_data_exports(socket.assigns.hold_id)
    |> case do
      {:ok, %{exports: exports, workspace_ids: workspace_ids}} ->
        socket |> assign(:exports, exports) |> subscribe(workspace_ids)

      {:error, _reason} ->
        assign(socket, :exports, [])
    end
  end

  # Only after the org-admin check has passed, as Export.subscribe/1 requires.
  defp subscribe(socket, workspace_ids) do
    if connected?(socket) do
      new = Enum.reject(workspace_ids, &MapSet.member?(socket.assigns.subscribed, &1))
      Enum.each(new, &Export.subscribe/1)
      update(socket, :subscribed, &MapSet.union(&1, MapSet.new(new)))
    else
      socket
    end
  end

  defp fetch_page(scope, hold_id) do
    with {:ok, page} <- LegalHolds.get_hold(scope, hold_id),
         {:ok, estimate} <- LegalHolds.release_estimate(scope, page.hold.id) do
      {:ok, page, estimate}
    end
  end

  defp assign_page({:ok, page, estimate}, socket) do
    pending = Enum.find(page.release_requests, &(request_state(&1) == :open))
    assign(socket, page: page, estimate: estimate, pending: pending)
  end

  defp assign_page({:error, :unauthorized}, socket), do: socket |> assign_empty() |> refuse()
  defp assign_page({:error, :not_found}, socket), do: socket |> assign_empty() |> not_found()

  defp assign_empty(socket), do: assign(socket, page: nil, estimate: nil, pending: nil)

  defp not_found(socket) do
    socket
    |> put_flash(:error, gettext("Legal hold not found."))
    |> push_navigate(to: ~p"/org/legal-holds")
  end

  defdelegate scope_label(type, name), to: LegalHoldsView
  defdelegate person(email), to: LegalHoldsView
  defdelegate counts(row), to: LegalHoldsView
  defdelegate request_state(request), to: LegalHoldsView
  defdelegate request_state_label(state), to: LegalHoldsView
  defdelegate request_state_token(state), to: LegalHoldsView
  defdelegate estimate_sentence(at, count), to: LegalHoldsView
end
