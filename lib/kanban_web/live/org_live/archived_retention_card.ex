defmodule KanbanWeb.OrgLive.ArchivedRetentionCard do
  @moduledoc """
  The Archived task retention card of the org-admin Security page
  (`KanbanWeb.OrgLive.Security`): its markup, its confirmation dialog and the
  bodies of its events.

  The card has its own form, outside `#security-policy-form` (D12), so the
  shared Save security policy button never sends these fields, and the
  shared changeset would not cast them anyway. Every event reaches here from
  `KanbanWeb.OrgLive.Security` inside `with_org_admin/2`, with the freshly
  read actor; the Organization is always `socket.assigns.organization`, and
  `Kanban.Organizations.SecurityPolicies` checks the actor again before
  writing.

  Saving asks the context for a preview first. A period no shorter than the
  one in force is saved at once. A shorter one opens a confirmation, an
  assign the server holds with the sanitised params, the estimated count and
  the date: the browser sends nothing when it is confirmed, and confirming
  calls `set_archived_task_retention/2`, which decides again on the current
  state, so a change another org-admin or the nightly run made meanwhile is
  never overwritten by a stale preview.

  H7 adds its held-task and audit-pause notices to this card later.
  """
  use KanbanWeb, :html

  import Phoenix.LiveView, only: [clear_flash: 1, put_flash: 3]
  import KanbanWeb.OrgLive.OrgAdminCheck, only: [refuse: 1]
  import KanbanWeb.UserLive.SettingsComponents, only: [settings_card: 1]

  alias Kanban.Organizations.SecurityPolicies
  alias Kanban.Organizations.SecurityPolicy
  alias KanbanWeb.LocalTime
  alias KanbanWeb.OrgLive.FormParams
  alias Phoenix.LiveView.Socket

  @form_as :archived_retention

  @doc "The params key the card's form sends."
  @spec form_key() :: String.t()
  def form_key, do: Atom.to_string(@form_as)

  @doc "Assigns the card's view, an empty form and no open confirmation."
  @spec assign_retention(Socket.t(), map()) :: Socket.t()
  def assign_retention(socket, %{policy: %SecurityPolicy{} = policy} = view) do
    socket
    |> assign(:retention, view)
    |> assign(:retention_confirmation, nil)
    |> assign_form(SecurityPolicies.change_archived_task_retention(policy))
  end

  @doc """
  The form's params made safe for the changeset: every non-string value
  blank (`FormParams.scalar/2`), and the days dropped unless the choice is
  `"days"`, since the changeset refuses days for any other choice.
  """
  @spec params(map()) :: map()
  def params(params) when is_map(params) do
    case FormParams.scalar(params) do
      %{"archived_task_retention" => "days"} = scalar -> scalar
      scalar -> Map.delete(scalar, "archived_task_retention_days")
    end
  end

  @doc "Re-renders the form with the changeset's errors for `params`."
  @spec validate(Socket.t(), map()) :: {:noreply, Socket.t()}
  def validate(socket, params) do
    changeset =
      SecurityPolicies.change_archived_task_retention(
        socket.assigns.retention.policy,
        params(params)
      )

    {:noreply, assign_form(socket, Map.put(changeset, :action, :validate))}
  end

  @doc """
  Saves `params` at once when the period is no shorter, or opens the
  confirmation for a shorter one. The message about an earlier save is cleared,
  so it never stands beside a refused one.
  """
  @spec save(Socket.t(), Kanban.Accounts.User.t(), map()) :: {:noreply, Socket.t()}
  def save(socket, actor, params) do
    socket = clear_flash(socket)
    params = params(params)

    case SecurityPolicies.preview_archived_task_retention(actor, params) do
      {:ok, %{outcome: :at_once}} ->
        apply_change(socket, actor, params)

      {:ok, %{outcome: :scheduled} = preview} ->
        {:noreply, assign(socket, :retention_confirmation, confirmation(params, preview))}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign_form(socket, Map.put(changeset, :action, :validate))}

      {:error, :unauthorized} ->
        {:noreply, refuse(socket)}
    end
  end

  @doc """
  Confirms the open confirmation with the params it holds. With none open
  (a stale or forged confirm) it does nothing.
  """
  @spec confirm(Socket.t(), Kanban.Accounts.User.t()) :: {:noreply, Socket.t()}
  def confirm(%{assigns: %{retention_confirmation: %{params: params}}} = socket, actor),
    do: apply_change(socket, actor, params)

  def confirm(socket, _actor), do: {:noreply, socket}

  @doc "Closes the confirmation without saving."
  @spec cancel_confirmation(Socket.t()) :: {:noreply, Socket.t()}
  def cancel_confirmation(socket), do: {:noreply, assign(socket, :retention_confirmation, nil)}

  @doc "Cancels the waiting change."
  @spec cancel_change(Socket.t(), Kanban.Accounts.User.t()) :: {:noreply, Socket.t()}
  def cancel_change(socket, actor) do
    case SecurityPolicies.cancel_archived_task_retention_change(actor) do
      {:ok, _policy} ->
        {:noreply,
         socket |> refresh() |> put_flash(:info, gettext("The waiting change was cancelled."))}

      {:error, :no_pending_change} ->
        {:noreply, socket |> refresh() |> put_flash(:info, gettext("No change is waiting now."))}

      {:error, :unauthorized} ->
        {:noreply, refuse(socket)}

      {:error, %Ecto.Changeset{}} ->
        {:noreply,
         put_flash(socket, :error, gettext("The change could not be cancelled. Try again."))}
    end
  end

  defp apply_change(socket, actor, params) do
    before = view(socket).policy

    case SecurityPolicies.set_archived_task_retention(actor, params) do
      {:ok, _policy} ->
        socket = refresh(socket)

        {:noreply,
         put_flash(socket, :info, saved_message(before, socket.assigns.retention.policy))}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         socket
         |> assign(:retention_confirmation, nil)
         |> assign_form(Map.put(changeset, :action, :validate))
         |> put_flash(:error, gettext("Archived task retention could not be saved."))}

      {:error, :unauthorized} ->
        {:noreply, refuse(socket)}
    end
  end

  @doc """
  The flash after a save, from the policy read just before it and the one
  read after: scheduled, replaced, applied, or nothing changed.
  """
  @spec saved_message(SecurityPolicy.t(), SecurityPolicy.t()) :: String.t()
  def saved_message(%SecurityPolicy{pending_archived_task_retention: nil}, %SecurityPolicy{
        pending_archived_task_retention: pending,
        archived_task_retention_effective_at: at
      })
      when not is_nil(pending),
      do: gettext("The shorter period is scheduled. It applies from %{date}.", date: date(at))

  def saved_message(%SecurityPolicy{}, %SecurityPolicy{
        pending_archived_task_retention: pending,
        archived_task_retention_effective_at: at
      })
      when not is_nil(pending),
      do:
        gettext("Your shorter period replaced the waiting change. It applies from %{date}.",
          date: date(at)
        )

  def saved_message(%SecurityPolicy{pending_archived_task_retention: waiting}, %SecurityPolicy{})
      when not is_nil(waiting),
      do: gettext("The waiting change was replaced. The new period applies now.")

  def saved_message(%SecurityPolicy{} = before, %SecurityPolicy{} = saved) do
    if in_force(before) == in_force(saved),
      do: gettext("Nothing changed. That period is already in force."),
      else: gettext("Archived task retention saved. It applies now.")
  end

  defp in_force(policy), do: {policy.archived_task_retention, policy.archived_task_retention_days}

  defp confirmation(params, preview) do
    %{
      params: params,
      effective_at: preview.effective_at,
      estimated_count: preview.estimated_count,
      opening: System.unique_integer([:positive])
    }
  end

  defp view(socket),
    do: SecurityPolicies.archived_task_retention_view(socket.assigns.organization.id)

  defp refresh(socket), do: assign_retention(socket, view(socket))

  defp assign_form(socket, changeset),
    do: assign(socket, :retention_form, to_form(changeset, as: @form_as))

  defp date(at), do: LocalTime.format(at, :date)

  # --- markup -----------------------------------------------------------------

  attr :retention, :map, required: true
  attr :form, Phoenix.HTML.Form, required: true

  @doc "The Archived task retention card."
  def card(assigns) do
    ~H"""
    <.settings_card
      id="archived-task-retention"
      title={gettext("Archived task retention")}
      hint={
        gettext(
          "A daily job deletes your Organization's archived tasks older than this period. Deleted archived tasks can't be recovered, and their files are deleted with them."
        )
      }
    >
      <div class="flex flex-col gap-3">
        <p
          :if={@retention.held_count > 0}
          id="archived-retention-held"
          class="m-0 rounded-lg p-3 text-sm"
          style="background: var(--surface-2); border: 1px solid var(--line); color: var(--ink);"
        >
          {ngettext(
            "%{count} archived task is past this period and kept by legal holds.",
            "%{count} archived tasks are past this period and kept by legal holds.",
            @retention.held_count
          )}
        </p>
        <.pending_notice
          :if={@retention.policy.pending_archived_task_retention}
          retention={@retention}
        />

        <.form
          for={@form}
          id="archived-task-retention-form"
          phx-change="validate_archived_task_retention"
          phx-submit="save_archived_task_retention"
          class="flex flex-col gap-3"
        >
          <.input
            field={@form[:archived_task_retention]}
            type="select"
            label={gettext("Keep archived tasks")}
            options={[
              {gettext("Follow the site setting"), "site"},
              {gettext("Forever"), "forever"},
              {gettext("A number of days"), "days"}
            ]}
          />
          <p
            id="archived-retention-site-value"
            style="margin: 0; font-size: 12px; color: var(--ink-2);"
          >
            {site_value(@retention.site_days)}
          </p>
          <.input
            :if={to_string(@form[:archived_task_retention].value) == "days"}
            field={@form[:archived_task_retention_days]}
            type="number"
            min={days_range().first}
            max={days_range().last}
            label={
              gettext("Retention in days (%{min} to %{max})",
                min: days_range().first,
                max: days_range().last
              )
            }
          />
          <div>
            <.button
              id="save-archived-task-retention"
              type="submit"
              variant="primary"
              phx-disable-with={gettext("Saving...")}
            >
              {gettext("Save archived task retention")}
            </.button>
          </div>
        </.form>
      </div>
    </.settings_card>
    """
  end

  attr :retention, :map, required: true

  defp pending_notice(assigns) do
    ~H"""
    <div
      id="archived-retention-pending"
      class="flex flex-col gap-2 rounded-lg p-3"
      style="background: var(--surface-2); border: 1px solid var(--line);"
    >
      <p class="m-0 text-sm font-semibold" style="color: var(--ink);">
        {gettext("A shorter period is waiting")}
      </p>
      <dl class="m-0 grid grid-cols-[auto_1fr] gap-x-3 gap-y-1 text-sm">
        <dt style="color: var(--ink-2);">{gettext("New period")}</dt>
        <dd class="m-0" style="color: var(--ink);" id="archived-retention-pending-period">
          {period_label(
            @retention.policy.pending_archived_task_retention,
            @retention.policy.pending_archived_task_retention_days
          )}
        </dd>
        <dt style="color: var(--ink-2);">{gettext("Asked by")}</dt>
        <dd class="m-0" style="color: var(--ink);" id="archived-retention-pending-requester">
          {requester_label(@retention.requester)}
        </dd>
        <dt style="color: var(--ink-2);">{gettext("Applies from")}</dt>
        <dd class="m-0" style="color: var(--ink);" id="archived-retention-pending-date">
          {date(@retention.policy.archived_task_retention_effective_at)}
        </dd>
      </dl>
      <div>
        <.button
          id="cancel-archived-retention-change"
          type="button"
          phx-click="cancel_archived_task_retention_change"
        >
          {gettext("Cancel change")}
        </.button>
      </div>
    </div>
    """
  end

  attr :confirmation, :map, default: nil

  @doc "The confirmation for a shorter period, open while `confirmation` is set."
  def confirm_dialog(assigns) do
    ~H"""
    <KanbanWeb.DelayedModal.delayed_modal
      :if={@confirmation}
      id="archived-retention-confirm"
      label={gettext("Schedule a shorter period?")}
      show
      opening={@confirmation.opening}
      on_cancel={JS.push("cancel_archived_task_retention")}
      max_width="max-w-lg"
    >
      <div class="flex flex-col gap-4">
        <h2 class="text-lg font-semibold text-base-content">
          {gettext("Schedule a shorter period?")}
        </h2>
        <p id="archived-retention-confirm-text" class="text-sm" style="color: var(--ink-2);">
          {confirmation_sentence(@confirmation.estimated_count, @confirmation.effective_at)}
        </p>
        <div class="flex justify-end gap-2">
          <.button
            id="cancel-archived-retention-confirm"
            type="button"
            phx-click="cancel_archived_task_retention"
          >
            {gettext("Cancel")}
          </.button>
          <.button
            id="confirm-archived-retention"
            type="button"
            variant="primary"
            phx-click="confirm_archived_task_retention"
          >
            {gettext("Schedule change")}
          </.button>
        </div>
      </div>
    </KanbanWeb.DelayedModal.delayed_modal>
    """
  end

  @doc "The confirmation's sentence, with the plural the count needs."
  @spec confirmation_sentence(non_neg_integer(), DateTime.t()) :: String.t()
  def confirmation_sentence(count, effective_at) do
    ngettext(
      "This shorter period applies from %{date}. It will delete about %{count} archived task then.",
      "This shorter period applies from %{date}. It will delete about %{count} archived tasks then.",
      count,
      date: date(effective_at)
    )
  end

  defp site_value(nil), do: gettext("Follow the site setting: currently kept forever.")

  defp site_value(days),
    do:
      ngettext(
        "Follow the site setting: currently %{count} day.",
        "Follow the site setting: currently %{count} days.",
        days
      )

  defp period_label(:site, _days), do: gettext("Follow the site setting")
  defp period_label(:forever, _days), do: gettext("Forever")
  defp period_label(:days, days), do: ngettext("%{count} day", "%{count} days", days)

  defp requester_label({:user, label}), do: label
  defp requester_label(_deleted), do: gettext("A deleted account")

  defp days_range, do: SecurityPolicy.archived_task_retention_days_range()
end
