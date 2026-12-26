defmodule KanbanWeb.OrganizationRoleOnMount do
  @moduledoc """
  Keeps the sidebar of an open page in step with the user's Organization role (D533).

  `KanbanWeb.UserAuth` reads the user's membership and workspaces into `current_scope`
  once, when the page mounts. Someone who became an org-admin after that had no
  Organization link and no new workspaces in the switcher, and someone who stopped being
  one kept a link that refuses them. This hook runs after `KanbanWeb.UserAuth` in every
  `live_session` that shows the app shell to signed-in users. Once connected it
  subscribes to the user's `Kanban.Organizations.RoleSignal` topic, and on its message
  it reads both again.

  The message never moves a page into another workspace. Pages read
  `current_scope.workspace` when they save: a new board goes there, and so does a Jira
  connection. The current workspace is therefore the one the page was opened in, or
  none: none when the page was opened in none, and none while the user cannot reach it.
  `Kanban.Workspaces.Current.put_current/2` alone would pick the first workspace of the
  list instead, and a personal board would be saved where other people see it. The
  switcher then reads "Choose a workspace" until the next page.

  What a user may do is still checked where it is done, never by this: for example,
  `KanbanWeb.UserAuth.OrgAdminGate` and `Kanban.Boards.Creation` read the rights from the
  database themselves. The notification bell's lock (`current_scope.notifications_locked`)
  keeps its state until the next page, since `KanbanWeb.NotificationsOnMount` subscribes
  by it.

  The hook subscribes after `KanbanWeb.UserAuth` has read the membership, as
  `KanbanWeb.NotificationsOnMount` does, so a change that commits between the two is seen
  on the next page only. Reading again here would cost every page a query for that moment.

  The hook halts the message, so a LiveView without a clause for it never sees it.
  """

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [attach_hook: 4, connected?: 1]

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Organizations
  alias Kanban.Organizations.RoleSignal
  alias Kanban.Workspaces.Current

  def on_mount(:default, _params, _session, socket),
    do: {:cont, follow(socket, socket.assigns[:current_scope])}

  @doc false
  def handle_message({Organizations, :role_changed}, socket, opened_in) do
    scope = read_again(socket.assigns.current_scope, opened_in)
    {:halt, assign(socket, :current_scope, scope)}
  end

  def handle_message(_message, socket, _opened_in), do: {:cont, socket}

  defp follow(socket, %Scope{user: %User{}, workspace: workspace} = scope) do
    if connected?(socket) do
      RoleSignal.subscribe(scope)
      opened_in = workspace && workspace.id
      hook = &__MODULE__.handle_message(&1, &2, opened_in)
      attach_hook(socket, :organization_role, :handle_info, hook)
    else
      socket
    end
  end

  defp follow(socket, _no_user), do: socket

  defp read_again(%Scope{user: user} = scope, opened_in) do
    scope
    |> Scope.put_organization_membership(Organizations.get_membership(user))
    |> Current.put_current(opened_in)
    |> stay_in(opened_in)
  end

  defp stay_in(%Scope{workspace: %{id: id}} = scope, id), do: scope
  defp stay_in(%Scope{} = scope, _opened_in), do: Scope.put_workspace(scope, nil)
end
