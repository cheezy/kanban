defmodule KanbanWeb.OrgLive.LegalHoldForm do
  @moduledoc """
  The org-admin Place a hold page at `/org/legal-holds/new` (W2882,
  `docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §6.1, §6.3, §13): a matter
  name (at most 120 characters), a reason (at most 2,000, stored encrypted),
  what the hold covers (the Organization, one of its workspaces or one of its
  boards) and, for an Organization hold only, **Pause audit log retention**,
  on by default. **Review** shows what the hold will stop before **Place
  hold** saves it.

  The choices come from `Kanban.LegalHolds.scope_options/1`, from the
  Organization's own rows. The chosen scope is sent to
  `Kanban.LegalHolds.place_hold/2` as a type and an id, and the context checks
  the id against the Organization, so a tampered id places nothing. A pause
  sent for a workspace or board is passed on, so the context and the
  database refuse it. Every event re-reads the actor and their org-admin role
  first (`KanbanWeb.OrgLive.OrgAdminCheck`); a refused event is audited as
  `permission_denied` and redirects to `/boards`.

  The matter name and reason never reach the page title, a flash, a URL or a
  `phx-value`.
  """
  use KanbanWeb, :live_view

  import KanbanWeb.OrgLive.OrgAdminCheck, only: [with_org_admin: 2, refuse: 1]
  import KanbanWeb.UserLive.SettingsComponents, only: [settings_card: 1]

  on_mount {KanbanWeb.UserAuth, :require_org_admin}

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.LegalHolds
  alias KanbanWeb.OrgLive.FormParams

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:page_title, gettext("Place a legal hold"))
      |> assign(:organization, socket.assigns.current_organization)
      |> assign(:confirming, false)
      |> assign(:error, nil)

    {:ok, load(socket, socket.assigns.current_scope.user)}
  end

  @impl true
  def handle_event("validate", %{"hold" => params}, socket) when is_map(params) do
    with_org_admin(socket, fn _actor ->
      {:noreply, socket |> assign(:error, nil) |> put_params(drop_hidden_pause(params))}
    end)
  end

  def handle_event("review", %{"hold" => params}, socket) when is_map(params) do
    with_org_admin(socket, fn _actor ->
      socket = socket |> assign(:error, nil) |> put_params(params)
      {:noreply, assign(socket, :confirming, socket.assigns.form.source.valid?)}
    end)
  end

  def handle_event("edit", _params, socket),
    do: with_org_admin(socket, fn _actor -> {:noreply, assign(socket, :confirming, false)} end)

  def handle_event("place", _params, socket) do
    with_org_admin(socket, fn actor ->
      attrs = attrs(socket.assigns.params, socket.assigns.organization.id)

      actor
      |> Scope.for_user()
      |> LegalHolds.place_hold(attrs)
      |> respond(socket)
    end)
  end

  def handle_event(_event, _params, socket),
    do: with_org_admin(socket, fn _actor -> {:noreply, socket} end)

  defp respond({:ok, hold}, socket) do
    {:noreply,
     socket
     |> put_flash(:info, gettext("Legal hold placed. Every org-admin has been emailed."))
     |> push_navigate(to: ~p"/org/legal-holds/#{hold.id}")}
  end

  defp respond({:error, %Ecto.Changeset{} = changeset}, socket) do
    {:noreply,
     socket
     |> assign(:confirming, false)
     |> assign(:form, to_form(changeset, as: :hold))}
  end

  defp respond({:error, :unauthorized}, socket), do: {:noreply, refuse(socket)}

  defp respond({:error, reason}, socket),
    do: {:noreply, socket |> assign(:confirming, false) |> assign(:error, error_text(reason))}

  @doc false
  def error_text(:hold_limit_reached) do
    ngettext(
      "The Organization already has %{count} active legal hold, the most it can have. Release one to place another.",
      "The Organization already has %{count} active legal holds, the most it can have. Release one to place another.",
      LegalHolds.max_active_holds()
    )
  end

  def error_text(:not_found),
    do: gettext("That workspace or board is not in your Organization. Choose another.")

  defp load(socket, %User{} = actor) do
    case actor |> Scope.for_user() |> LegalHolds.scope_options() do
      {:ok, options} ->
        socket
        |> assign(:options, options)
        |> put_params(%{"scope" => "organization", "pauses_audit_retention" => "true"})

      {:error, :unauthorized} ->
        socket
        |> assign(:options, %{workspaces: [], boards: []})
        |> put_params(%{"scope" => "organization"})
        |> refuse()
    end
  end

  # The form's params are kept as typed; the changeset is built from the
  # attrs the context will get, so its errors are the ones a save would give.
  defp put_params(socket, params) do
    params =
      params
      |> Map.take(["matter_name", "reason", "scope", "pauses_audit_retention"])
      |> FormParams.scalar(["pauses_audit_retention"])
      |> default_pause()

    changeset = params |> attrs(socket.assigns.organization.id) |> LegalHolds.change_hold()

    socket
    |> assign(:params, params)
    |> assign(:scope_value, params["scope"])
    |> assign(:organization_scope?, params["scope"] in [nil, "organization"])
    |> assign(:form, to_form(changeset, as: :hold))
  end

  # Pause audit log retention is on by default for an Organization hold, so
  # the key is always sent for one and the context never has to guess.
  defp default_pause(%{"scope" => scope} = params) when scope in [nil, "organization"],
    do: Map.put_new(params, "pauses_audit_retention", "true")

  defp default_pause(%{"scope" => _scope} = params), do: params
  defp default_pause(params), do: default_pause(Map.put(params, "scope", "organization"))

  # While the form is being filled in, the change that moves the scope away
  # from the Organization still carries the checkbox it is about to hide;
  # drop it there so no error shows for a box the user can no longer see.
  # Review keeps whatever is sent, so a pause sent for a workspace or board
  # reaches the changeset and is refused.
  defp drop_hidden_pause(%{"scope" => scope} = params) when scope not in [nil, "organization"],
    do: Map.delete(params, "pauses_audit_retention")

  defp drop_hidden_pause(params), do: params

  @doc false
  # The attrs for the context from the form's params. Only the three scope
  # types are mapped; anything else has no scope, which the changeset
  # refuses. The id is passed on as sent: the context checks it.
  def attrs(params, organization_id) do
    params
    |> Map.take(["matter_name", "reason", "pauses_audit_retention"])
    |> Map.merge(scope_attrs(params["scope"], organization_id))
  end

  defp scope_attrs("organization", organization_id),
    do: %{"scope_type" => "organization", "scope_id" => organization_id}

  defp scope_attrs("workspace:" <> id, _organization_id),
    do: %{"scope_type" => "workspace", "scope_id" => id}

  defp scope_attrs("board:" <> id, _organization_id),
    do: %{"scope_type" => "board", "scope_id" => id}

  defp scope_attrs(_other, _organization_id), do: %{}

  @doc false
  # The scope select's options: the Organization, then a group per kind.
  def scope_options(organization, %{workspaces: workspaces, boards: boards}) do
    [{gettext("The Organization: %{name}", name: organization.name), "organization"}] ++
      group(gettext("Workspaces"), workspaces, &{&1.name, "workspace:#{&1.id}"}) ++
      group(
        gettext("Boards"),
        boards,
        &{gettext("%{board} (in %{workspace})", board: &1.name, workspace: &1.workspace_name),
         "board:#{&1.id}"}
      )
  end

  defp group(_label, [], _option), do: []
  defp group(label, items, option), do: [{label, Enum.map(items, option)}]

  @doc false
  # What the chosen scope is called on the confirmation.
  def chosen_scope_label(organization, options, scope_value) do
    organization
    |> scope_options(options)
    |> Enum.flat_map(fn
      {_group, items} when is_list(items) -> items
      item -> [item]
    end)
    |> Enum.find_value(fn {label, value} -> if value == scope_value, do: label end)
  end

  @doc false
  def pause_on?(params), do: params["pauses_audit_retention"] in ["true", true]
end
