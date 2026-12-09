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

  The reason is decrypted only for this page: it is never put in the page
  title, a flash, a URL or a `phx-value`, and the matter name never is either.
  """
  use KanbanWeb, :live_view

  import KanbanWeb.OrgLive.OrgAdminCheck, only: [with_org_admin: 2, refuse: 1]
  import KanbanWeb.UserLive.SettingsComponents, only: [settings_card: 1]

  on_mount {KanbanWeb.UserAuth, :require_org_admin}

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.LegalHolds
  alias KanbanWeb.OrgLive.FormParams
  alias KanbanWeb.OrgLive.LegalHoldsView

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    socket =
      socket
      |> assign(:page_title, gettext("Legal hold"))
      |> assign(:organization, socket.assigns.current_organization)
      |> assign(:hold_id, id)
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

  def handle_event(_event, _params, socket),
    do: with_org_admin(socket, fn _actor -> {:noreply, socket} end)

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
