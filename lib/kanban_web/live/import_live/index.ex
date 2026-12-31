defmodule KanbanWeb.ImportLive.Index do
  @moduledoc """
  The Imports page (`/imports`), the entry point of the Jira import pilot.

  It is hidden behind the `:jira_import` flag: with the flag off the page
  redirects to the boards with a flash, and the SideNav has no entry. With it
  on, `Kanban.Imports.page_state/2` decides what shows, without writing
  anything: an org-admin sees the runs (none yet) and the New import button,
  which opens the Connect page (`KanbanWeb.ImportLive.New`), a
  member sees which org-admins run imports, and a workspace outside an
  Organization sees the plan prompt (plans enforced) or a note that imports
  are for Organization workspaces.

  Every event re-reads the user and the workspace and re-checks the flag, the
  plan and the role through `Kanban.Imports.recheck/4`, so a person demoted
  while the page is open is refused on their next action.
  """
  use KanbanWeb, :live_view

  import KanbanWeb.LockedFeature, only: [locked_feature: 1]

  alias Kanban.Imports

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    if Imports.enabled?(scope) do
      workspace = Imports.destination_workspace(scope)

      {:ok,
       socket
       |> assign(:page_title, gettext("Imports"))
       |> assign(:workspace, workspace)
       |> assign_state(scope, workspace)}
    else
      {:ok, refuse_hidden(socket)}
    end
  end

  @impl true
  def handle_event("new_import", _params, socket) do
    scope = socket.assigns.current_scope

    with %{id: workspace_id} <- socket.assigns.workspace,
         {:ok, _scope, _workspace} <-
           Imports.recheck(scope, workspace_id, :start_run, surface: :live_view) do
      # A new import starts on the Connect page.
      {:noreply, push_navigate(socket, to: ~p"/imports/new")}
    else
      # A plan refusal is not about the role: show the plan prompt instead.
      {:error, {:plan_required, :imports}} ->
        {:noreply, redraw(socket)}

      {:error, :forbidden} ->
        message = gettext("Only an org-admin can start an import here.")
        {:noreply, socket |> put_flash(:error, message) |> redraw()}

      # The flag is off, there is no destination workspace, the user is gone
      # or disabled, or the workspace is out of reach.
      _unavailable ->
        {:noreply, refuse_hidden(socket)}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # As the person and the workspace are now, not as they were at mount.
  defp redraw(socket) do
    case Imports.reload(socket.assigns.current_scope, socket.assigns.workspace.id) do
      {:ok, scope, workspace} -> assign_state(socket, scope, workspace)
      {:error, _unavailable} -> refuse_hidden(socket)
    end
  end

  defp assign_state(socket, scope, workspace) do
    state = Imports.page_state(scope, workspace)

    socket
    |> assign(:state, state)
    |> assign(:admin_names, admin_names(state, scope, workspace))
  end

  defp admin_names(:member, scope, workspace), do: Imports.org_admin_names(scope, workspace)
  defp admin_names(_state, _scope, _workspace), do: []

  defp refuse_hidden(socket) do
    socket
    |> put_flash(:error, gettext("Imports are not available."))
    |> redirect(to: ~p"/boards")
  end
end
