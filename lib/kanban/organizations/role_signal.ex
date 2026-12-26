defmodule Kanban.Organizations.RoleSignal do
  @moduledoc """
  The per-user signal that a user became an org-admin or stopped being one (D533).

  An open page builds its `Kanban.Accounts.Scope` once, when it mounts, so its sidebar
  would keep the old role until the next page. The two writes that change the role,
  `Kanban.Organizations.MembershipWrites.appoint_org_admin/4` and `remove_org_admin/3`,
  therefore broadcast `{Kanban.Organizations, :role_changed}` on the user's own topic,
  `"user:<id>:organization_role"`, and `KanbanWeb.OrganizationRoleOnMount` reads the
  membership again.

  The message names nothing, neither the Organization nor the role: it is only a
  wake-up, and a listener reads what holds now. It says nothing of boards, which
  `Kanban.Boards.AccessSignal` does, and unlike that one it is also sent for an
  Organization that has none.

  SCIM deprovisioning, an admin disabling an account and a person deleting their own need
  no signal: they close the user's open pages. An admin deleting somebody's account
  neither closes those pages nor signals them, so they keep the sidebar they have until
  the next page.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Telemetry.AfterCommit

  @message {Kanban.Organizations, :role_changed}

  @doc "The PubSub topic of one user's Organization role."
  @spec topic(Scope.t() | pos_integer()) :: String.t()
  def topic(%Scope{user: %User{id: id}}), do: topic(id)
  def topic(user_id) when is_integer(user_id), do: "user:#{user_id}:organization_role"

  @doc """
  Subscribes the calling process to the topic of the scope's user. The scope comes from
  the server, never from a client.
  """
  @spec subscribe(Scope.t()) :: :ok | {:error, term()}
  def subscribe(%Scope{} = scope), do: Phoenix.PubSub.subscribe(Kanban.PubSub, topic(scope))

  @doc """
  Signals that the role of the user with `user_id` changed. Call it once the change has
  committed; inside `Kanban.Telemetry.AfterCommit.after_commit/1` it waits for the
  outer commit. Returns `:ok`.
  """
  @spec changed(pos_integer()) :: :ok
  def changed(user_id) when is_integer(user_id) do
    AfterCommit.defer(fn ->
      Phoenix.PubSub.broadcast(Kanban.PubSub, topic(user_id), @message)
    end)
  end
end
