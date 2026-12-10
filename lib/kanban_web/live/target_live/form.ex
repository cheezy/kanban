defmodule KanbanWeb.TargetLive.Form do
  @moduledoc """
  The New Target and Edit Target pages.

  The edit page is owner-only (`Kanban.Targets.get_owned_target/2`). It
  manages the target's member goals and, behind the `:target_dependencies`
  flag, its predecessors: a Depends on list with Remove, an Available
  targets list with Add (`Kanban.Targets.list_available_predecessors/2`),
  and a warning when the target is due before a predecessor is estimated to
  finish. Every add and remove is re-checked in `Kanban.Targets`, and each
  event re-reads the flag with the current scope, so a forged event is
  refused whatever the page shows. A second tab showing the same target is
  not refreshed until it reloads.
  """
  use KanbanWeb, :live_view

  alias Kanban.FeatureFlags
  alias Kanban.Targets
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Tasks.Task
  alias KanbanWeb.TargetDependencyRow
  alias KanbanWeb.TargetGoalManageRow

  @impl true
  def mount(params, _session, socket) do
    socket =
      assign(socket,
        member_goals: [],
        assignable_goals: [],
        hide_archived: true,
        dependencies?: dependencies_enabled?(socket),
        dependency_overview: nil,
        available_targets: []
      )

    {:ok, apply_action(socket, socket.assigns.live_action, params)}
  end

  @impl true
  def handle_params(params, _url, socket) do
    {:noreply, apply_action(socket, socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :edit, %{"id" => id}) do
    scope = socket.assigns.current_scope

    case Targets.get_owned_target(scope, id) do
      {:ok, target} -> apply_edit_action(socket, target)
      {:error, :not_found} -> target_not_authorized(socket)
    end
  end

  defp apply_action(socket, :new, _params) do
    user = socket.assigns.current_scope.user

    socket
    |> assign(:page_title, "Stride")
    |> assign(:target, %DeliveryTarget{})
    |> assign(:owner_email, user.email)
    |> assign(:form, to_form(Targets.change_target(%DeliveryTarget{})))
  end

  @impl true
  def handle_event("validate", %{"delivery_target" => target_params}, socket) do
    changeset = Targets.change_target(socket.assigns.target, target_params)
    {:noreply, assign(socket, form: to_form(changeset, action: :validate))}
  end

  @impl true
  def handle_event("save", %{"delivery_target" => target_params}, socket) do
    save_target(socket, socket.assigns.live_action, target_params)
  end

  @impl true
  def handle_event("assign_goal", %{"goal_id" => goal_id}, socket) do
    scope = socket.assigns.current_scope
    target = socket.assigns.target

    with {:ok, goal_id} <- KanbanWeb.IdParams.parse(goal_id),
         {:ok, _goal} <- Targets.assign_goal(scope, %Task{id: goal_id}, target) do
      {:noreply, assign_goal_lists(socket, target)}
    else
      _refused -> {:noreply, put_flash(socket, :error, gettext("Could not assign goal"))}
    end
  end

  @impl true
  def handle_event("unassign_goal", %{"goal_id" => goal_id}, socket) do
    scope = socket.assigns.current_scope
    target = socket.assigns.target

    with {:ok, goal_id} <- KanbanWeb.IdParams.parse(goal_id),
         {:ok, _goal} <- Targets.unassign_goal(scope, %Task{id: goal_id}) do
      {:noreply, assign_goal_lists(socket, target)}
    else
      _refused -> {:noreply, put_flash(socket, :error, gettext("Could not unassign goal"))}
    end
  end

  @impl true
  def handle_event("add_dependency", %{"target_id" => id}, socket) do
    scope = socket.assigns.current_scope
    target = socket.assigns.target

    with :ok <- require_dependencies(socket),
         {:ok, id} <- KanbanWeb.IdParams.parse(id),
         {:ok, _edge} <- Targets.add_dependency(scope, target, id) do
      {:noreply, assign_dependency_lists(socket, target)}
    else
      error -> {:noreply, refuse_dependency(socket, add_error_message(error))}
    end
  end

  @impl true
  def handle_event("remove_dependency", %{"target_id" => id}, socket) do
    scope = socket.assigns.current_scope
    target = socket.assigns.target

    with :ok <- require_dependencies(socket),
         {:ok, id} <- KanbanWeb.IdParams.parse(id),
         {:ok, _edge} <- Targets.remove_dependency(scope, target, id) do
      {:noreply, assign_dependency_lists(socket, target)}
    else
      _refused ->
        {:noreply, refuse_dependency(socket, gettext("Could not remove dependency"))}
    end
  end

  @impl true
  def handle_event("toggle_hide_archived", _params, socket) do
    socket = assign(socket, :hide_archived, not socket.assigns.hide_archived)
    {:noreply, assign_goal_lists(socket, socket.assigns.target)}
  end

  defp save_target(socket, :edit, target_params) do
    case Targets.update_target(
           socket.assigns.current_scope,
           socket.assigns.target,
           target_params
         ) do
      {:ok, _target} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Target updated successfully"))
         |> push_navigate(to: ~p"/boards")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, form: to_form(changeset, action: :validate))}

      {:error, :not_authorized} ->
        {:noreply, target_not_authorized(socket)}
    end
  end

  defp save_target(socket, :new, target_params) do
    case Targets.create_target(socket.assigns.current_scope, target_params) do
      {:ok, target} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Target created successfully"))
         |> push_navigate(to: ~p"/targets/#{target}/edit")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, form: to_form(changeset, action: :validate))}

      {:error, :not_authorized} ->
        {:noreply, target_not_authorized(socket)}
    end
  end

  defp apply_edit_action(socket, target) do
    socket
    |> assign(:page_title, "Stride")
    |> assign(:target, target)
    |> assign(:owner_email, target.owner.email)
    |> assign(:form, to_form(Targets.change_target(target)))
    |> assign_goal_lists(target)
    |> assign_dependency_lists(target)
  end

  defp assign_goal_lists(socket, target) do
    scope = socket.assigns.current_scope

    assignable =
      Targets.list_assignable_goal_details(scope, target,
        exclude_archived: socket.assigns.hide_archived
      )

    socket
    |> assign(:member_goals, Targets.list_member_goal_details(scope, target))
    |> assign(:assignable_goals, assignable)
  end

  defp dependencies_enabled?(socket) do
    FeatureFlags.enabled?(socket.assigns.current_scope, :target_dependencies)
  end

  # The flag is read again on every event, not taken from the assign, so an
  # event sent after the flag is turned off is refused.
  # The New Target page has no saved target to depend on anything.
  defp require_dependencies(%{assigns: %{live_action: :edit}} = socket) do
    if dependencies_enabled?(socket), do: :ok, else: {:error, :disabled}
  end

  defp require_dependencies(_socket), do: {:error, :disabled}

  defp assign_dependency_lists(%{assigns: %{dependencies?: false}} = socket, _target),
    do: socket

  defp assign_dependency_lists(socket, %DeliveryTarget{id: nil}), do: socket

  defp assign_dependency_lists(socket, target) do
    scope = socket.assigns.current_scope
    now = Kanban.Timezone.local_now(socket.assigns.timezone)

    socket
    |> assign(:dependency_overview, Targets.dependency_overview(scope, target, now))
    |> assign(:available_targets, Targets.list_available_predecessors(scope, target))
  end

  # A refused write reloads the lists, since a refusal usually means the page
  # is stale: a predecessor archived, or no longer visible, since it loaded.
  defp refuse_dependency(socket, message) do
    socket
    |> put_flash(:error, message)
    |> assign_dependency_lists(socket.assigns.target)
  end

  defp add_error_message({:error, :cycle}),
    do: gettext("Adding this dependency would create a cycle")

  defp add_error_message({:error, :too_many_dependencies}),
    do: gettext("A target can depend on at most %{max} targets", max: Targets.max_predecessors())

  defp add_error_message({:error, :archived}),
    do: gettext("An archived target cannot be a dependency")

  defp add_error_message({:error, :already_depends}),
    do: gettext("This target already depends on that one")

  defp add_error_message({:error, :self_dependency}),
    do: gettext("A target cannot depend on itself")

  defp add_error_message(_refused), do: gettext("Could not add dependency")

  defp target_not_authorized(socket) do
    socket
    |> put_flash(:error, gettext("Only the target owner can edit this target"))
    |> push_navigate(to: ~p"/boards")
  end
end
