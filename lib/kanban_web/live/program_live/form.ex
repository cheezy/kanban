defmodule KanbanWeb.ProgramLive.Form do
  @moduledoc """
  Create and edit a Program, and manage which Targets are in it.

  Modelled on `KanbanWeb.TargetLive.Form`. Only the program's owner may edit
  it; anyone else is sent back to the boards page with a flash. Adding and
  removing a target always goes through `Kanban.Programs`, which re-checks
  ownership and visibility, so the buttons this page hides are never the
  gate.
  """
  use KanbanWeb, :live_view

  alias Kanban.Programs
  alias Kanban.Programs.Program
  alias Kanban.Targets.DeliveryTarget
  alias KanbanWeb.IdParams
  alias KanbanWeb.ProgramTargetManageRow

  @impl true
  def mount(params, _session, socket) do
    socket = assign(socket, member_targets: [], assignable_targets: [], unavailable_targets: [])
    {:ok, apply_action(socket, socket.assigns.live_action, params)}
  end

  @impl true
  def handle_params(params, _url, socket) do
    {:noreply, apply_action(socket, socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :edit, %{"id" => id}) do
    scope = socket.assigns.current_scope

    with {:ok, id} <- IdParams.parse(id),
         {:ok, program} <- Programs.get_owned_program(scope, id) do
      apply_edit_action(socket, program)
    else
      _not_owned -> program_not_authorized(socket)
    end
  end

  defp apply_action(socket, :new, _params) do
    program = %Program{}

    socket
    |> assign(:page_title, "Stride")
    |> assign(:program, program)
    |> assign(:form, to_form(Programs.change_program(socket.assigns.current_scope, program)))
  end

  @impl true
  def handle_event("validate", %{"program" => program_params}, socket) do
    changeset =
      Programs.change_program(
        socket.assigns.current_scope,
        socket.assigns.program,
        program_params
      )

    {:noreply, assign(socket, form: to_form(changeset, action: :validate))}
  end

  @impl true
  def handle_event("save", %{"program" => program_params}, socket) do
    save_program(socket, socket.assigns.live_action, program_params)
  end

  # A program that is not saved yet has no members to manage, so a crafted
  # membership event on the new page is refused before it reaches a query.
  @impl true
  def handle_event(event, _params, %{assigns: %{program: %Program{id: nil}}} = socket)
      when event in ["assign_target", "unassign_target"] do
    {:noreply, put_flash(socket, :error, gettext("Save the program before adding targets"))}
  end

  @impl true
  def handle_event("assign_target", %{"target_id" => target_id}, socket) do
    scope = socket.assigns.current_scope
    program = socket.assigns.program

    with {:ok, target_id} <- IdParams.parse(target_id),
         {:ok, _target} <-
           Programs.assign_target(scope, program, %DeliveryTarget{id: target_id}) do
      {:noreply, assign_target_lists(socket, program)}
    else
      _refused ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("Could not add target"))
         |> assign_target_lists(program)}
    end
  end

  @impl true
  def handle_event("unassign_target", %{"target_id" => target_id}, socket) do
    scope = socket.assigns.current_scope
    program = socket.assigns.program

    with {:ok, target_id} <- IdParams.parse(target_id),
         {:ok, _target} <-
           Programs.unassign_target(scope, program, %DeliveryTarget{id: target_id}) do
      {:noreply, assign_target_lists(socket, program)}
    else
      _refused ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("Could not remove target"))
         |> assign_target_lists(program)}
    end
  end

  defp save_program(socket, :edit, program_params) do
    case Programs.update_program(
           socket.assigns.current_scope,
           socket.assigns.program,
           program_params
         ) do
      {:ok, program} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Program updated successfully"))
         |> push_navigate(to: program_path(program))}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, form: to_form(changeset, action: :validate))}

      {:error, :not_found} ->
        {:noreply, program_not_authorized(socket)}
    end
  end

  defp save_program(socket, :new, program_params) do
    case Programs.create_program(socket.assigns.current_scope, program_params) do
      {:ok, program} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Program created successfully"))
         |> push_navigate(to: program_path(program))}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, form: to_form(changeset, action: :validate))}

      {:error, :not_authorized} ->
        {:noreply, program_not_authorized(socket)}
    end
  end

  # The program detail page lands in a later task, so this is a plain path
  # rather than ~p, which would warn about a route that does not exist yet.
  defp program_path(%Program{id: id}), do: "/programs/#{id}"

  defp apply_edit_action(socket, program) do
    socket
    |> assign(:page_title, "Stride")
    |> assign(:program, program)
    |> assign(:form, to_form(Programs.change_program(socket.assigns.current_scope, program)))
    |> assign_target_lists(program)
  end

  defp assign_target_lists(socket, program) do
    scope = socket.assigns.current_scope

    socket
    |> assign(:member_targets, Programs.list_member_targets(scope, program))
    |> assign(:assignable_targets, Programs.list_assignable_targets(scope, program))
    |> assign(:unavailable_targets, Programs.list_unavailable_targets(scope, program))
  end

  defp program_not_authorized(socket) do
    socket
    |> put_flash(:error, gettext("Only the program owner can edit this program"))
    |> push_navigate(to: ~p"/boards")
  end
end
