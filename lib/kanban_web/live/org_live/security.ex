defmodule KanbanWeb.OrgLive.Security do
  @moduledoc """
  The org-admin Security page at `/org/security`: the signed-in org-admin's
  own Organization's security policy (`Kanban.Organizations.SecurityPolicy`).

  The Organization comes from `current_organization`, which the
  `:require_org_admin` gate assigns from the membership loaded into
  `current_scope`; it is never read from params. `current_scope` is loaded once
  at mount and an event does not run the gate's `handle_params` hook, so every
  `validate` and `save` re-reads the actor and their org-admin role from the
  database first (`KanbanWeb.OrgLive.OrgAdminCheck`), and
  `Kanban.Organizations.SecurityPolicies.update_policy/2` checks again before
  writing. A refused event is audited as `permission_denied` and redirects to
  `/boards`.

  The form's params pass through `KanbanWeb.OrgLive.FormParams.scalar/2`
  first (D441): a value that is not a string becomes blank, and the
  `require_two_factor`, `hide_titles_in_notifications` and
  `refuse_code_diffs` checkboxes are kept
  only as the `"true"` or `"false"` they send, so a crafted payload cannot crash the re-rendered inputs. A
  `validate` or `save` event whose `"security_policy"` param is missing or not
  a map runs the same org-admin check and changes nothing.

  The `refuse_code_diffs` checkbox (W2991) is always rendered. Turning it on
  stops Stride storing code diffs for the Organization's boards and clears
  the ones already stored (`Kanban.Organizations.CodeDiffPolicy`).

  The Mobile approvals card (W3452) has the four approval limits, files and
  lines for phones and for tablets. The changeset casts only
  `SecurityPolicy.editable_fields/0`, so no other param is read, and refuses a
  value that is not a whole number in its range beside the field. A blank one,
  which a crafted value that is not a string also becomes, stores no limit of
  the Organization's own. `Kanban.Reviews.MobileLimits` works out which limits
  count for a device.

  The Archived task retention card (W2871) sits below the policy form with a
  form of its own (D12); its markup, confirmation and event bodies live in
  `KanbanWeb.OrgLive.ArchivedRetentionCard`. Its events go through
  `with_org_admin/2` like the others, and its params through
  `FormParams.scalar/2`. A `validate_archived_task_retention` or
  `save_archived_task_retention` whose param is missing or not a map runs the
  org-admin check and changes nothing, and a confirm with no confirmation
  open does nothing.
  """
  use KanbanWeb, :live_view

  import KanbanWeb.OrgLive.OrgAdminCheck, only: [with_org_admin: 2, refuse: 1]
  import KanbanWeb.UserLive.SettingsComponents, only: [settings_card: 1]

  # The router's live_session :require_authenticated_user lets in every
  # signed-in user. Re-declaring the org-admin gate here keeps the page closed
  # to members, free users and site admins even if the route is moved.
  on_mount {KanbanWeb.UserAuth, :require_org_admin}

  alias Kanban.LegalHolds
  alias Kanban.Organizations.SecurityPolicies
  alias Kanban.Organizations.SecurityPolicy
  alias Kanban.Reviews.MobileGuard
  alias KanbanWeb.LocalTime
  alias KanbanWeb.OrgLive.ArchivedRetentionCard
  alias KanbanWeb.OrgLive.FormParams

  @impl true
  def mount(_params, _session, socket) do
    organization = socket.assigns.current_organization
    policy = SecurityPolicies.policy_for_organization(organization.id)

    {:ok,
     socket
     |> assign(:page_title, gettext("Organization security"))
     |> assign(:organization, organization)
     |> assign_policy(policy)
     |> assign(:audit_retention_paused?, LegalHolds.audit_retention_paused?(organization.id))
     |> ArchivedRetentionCard.assign_retention(
       SecurityPolicies.archived_task_retention_view(organization.id)
     )}
  end

  @impl true
  def handle_event("validate", %{"security_policy" => params}, socket) when is_map(params) do
    with_org_admin(socket, fn _actor ->
      form =
        socket.assigns.policy
        |> SecurityPolicies.change_policy(scalar_params(params))
        |> Map.put(:action, :validate)
        |> to_form()

      {:noreply, assign(socket, :form, form)}
    end)
  end

  def handle_event("save", %{"security_policy" => params}, socket) when is_map(params) do
    with_org_admin(socket, fn actor ->
      actor
      |> SecurityPolicies.update_policy(scalar_params(params))
      |> policy_saved(socket)
    end)
  end

  # A missing or non-map "security_policy" would raise in the changeset cast.
  # It cannot come from the page, so it runs the org-admin check and does
  # nothing.
  def handle_event(event, _params, socket) when event in ["validate", "save"] do
    with_org_admin(socket, fn _actor -> {:noreply, socket} end)
  end

  def handle_event(event, params, socket)
      when event in ["validate_archived_task_retention", "save_archived_task_retention"] and
             is_map(params) do
    with_org_admin(socket, fn actor -> retention_event(event, params, socket, actor) end)
  end

  def handle_event("confirm_archived_task_retention", _params, socket) do
    with_org_admin(socket, fn actor -> ArchivedRetentionCard.confirm(socket, actor) end)
  end

  def handle_event("cancel_archived_task_retention", _params, socket) do
    with_org_admin(socket, fn _actor -> ArchivedRetentionCard.cancel_confirmation(socket) end)
  end

  def handle_event("cancel_archived_task_retention_change", _params, socket) do
    with_org_admin(socket, fn actor -> ArchivedRetentionCard.cancel_change(socket, actor) end)
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # The card's form params; a missing or non-map one cannot come from the page
  # and changes nothing.
  defp retention_event(event, params, socket, actor) do
    case Map.get(params, ArchivedRetentionCard.form_key()) do
      form when is_map(form) and event == "validate_archived_task_retention" ->
        ArchivedRetentionCard.validate(socket, form)

      form when is_map(form) ->
        ArchivedRetentionCard.save(socket, actor, form)

      _missing_or_not_a_map ->
        {:noreply, socket}
    end
  end

  defp scalar_params(params),
    do:
      FormParams.scalar(params, [
        "require_two_factor",
        "hide_titles_in_notifications",
        "refuse_code_diffs"
      ])

  defp policy_saved({:ok, policy}, socket) do
    {:noreply,
     socket |> assign_policy(policy) |> put_flash(:info, gettext("Security policy saved."))}
  end

  # A message about the save before this one would read as if this one was saved.
  defp policy_saved({:error, %Ecto.Changeset{} = changeset}, socket),
    do: {:noreply, socket |> clear_flash() |> assign(:form, to_form(changeset))}

  defp policy_saved({:error, :unauthorized}, socket), do: {:noreply, refuse(socket)}

  defp assign_policy(socket, %SecurityPolicy{} = policy) do
    socket
    |> assign(:policy, policy)
    |> assign(:form, policy |> SecurityPolicies.change_policy() |> to_form())
  end

  attr :id, :string, required: true
  attr :legend, :string, required: true
  attr :files, Phoenix.HTML.FormField, required: true
  attr :lines, Phoenix.HTML.FormField, required: true
  attr :files_placeholder, :string, required: true
  attr :lines_placeholder, :string, required: true

  # The two limits of one kind of device. Each fieldset may shrink (min-w-0), and
  # the two fields stack on a narrow screen, where long labels would overflow.
  defp approval_limits(assigns) do
    ~H"""
    <fieldset id={@id} class="min-w-0" aria-describedby="mobile-approval-help">
      <legend class="mb-1 text-sm font-semibold" style="color: var(--ink);">{@legend}</legend>
      <div class="grid grid-cols-1 gap-x-4 sm:grid-cols-2">
        <.input
          field={@files}
          type="number"
          min={files_range().first}
          max={files_range().last}
          placeholder={@files_placeholder}
          label={
            gettext("Changed files (%{min} to %{max})",
              min: files_range().first,
              max: files_range().last
            )
          }
        />
        <.input
          field={@lines}
          type="number"
          min={lines_range().first}
          max={lines_range().last}
          placeholder={@lines_placeholder}
          label={
            gettext("Changed lines (%{min} to %{max})",
              min: lines_range().first,
              max: lines_range().last
            )
          }
        />
      </div>
    </fieldset>
    """
  end

  defp format_time(%DateTime{} = at), do: LocalTime.format(at, :datetime)

  defp grace_range, do: SecurityPolicy.grace_days_range()
  defp retention_range, do: SecurityPolicy.retention_days_range()
  defp files_range, do: SecurityPolicy.mobile_max_files_range()
  defp lines_range, do: SecurityPolicy.mobile_max_lines_range()
  defp stride_max_files, do: MobileGuard.max_files()
  defp stride_max_lines, do: MobileGuard.max_changed_lines()
end
