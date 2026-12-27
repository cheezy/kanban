defmodule Kanban.Workspaces.InvitationRevocation do
  @moduledoc """
  Revokes open workspace invitations when a membership change makes them
  stale, so accepting one later cannot undo the change:

    * removal from an Organization (`Kanban.Organizations.MemberRemoval`, and
      `Kanban.Organizations.remove_org_admin/3` for an org-admin) revokes the
      invitations addressed to the user in every workspace of the
      Organization;
    * removal from a workspace (`Kanban.Workspaces.remove_member/3`) and a
      downgrade to `:guest` (`Kanban.Workspaces.update_member_role/4`) revoke
      the ones addressed to the user in that workspace;
    * removing an org-admin also revokes the invitations they sent in the
      Organization, which would otherwise come back to life if they were
      appointed again;
    * archiving a workspace (`Kanban.Organizations.OrgWorkspaces.archive_workspace/2`)
      revokes every open invitation to it, which no one could accept, resend
      or revoke any more.

  An invitation is addressed to a user when its email is the user's address,
  ignoring case and surrounding space, or when the user registered through it
  (`registered_user_id`).

  An invitation chosen on the People tab of a Jira import can wait hours to be
  sent, and has no row here until then. `revoke/1` ends those too
  (`Kanban.Imports.People.Waiting.withdraw/2`), so each of `addressed_to/2`,
  `to_workspace/1` and `sent_by/2` returns both: the query of the open
  invitations and which waiting ones go with them. Deleting an account
  withdraws only the waiting ones (`withdraw_waiting/1`).

  Acceptance locks the invitation row before the Organization row and the
  workspace member row, so the caller locks the rows with `lock/1` at the
  start of its transaction, before it takes any of those locks, and revokes
  them with `revoke/1` once the change is made. Taking the locks in the other
  order would let a removal and an acceptance deadlock.
  """

  import Ecto.Query, warn: false

  alias Kanban.Accounts.User
  alias Kanban.Imports.People.Waiting
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Repo
  alias Kanban.Workspaces.Invitation
  alias Kanban.Workspaces.Workspace

  @enforce_keys [:query, :waiting]
  defstruct [:query, :waiting]

  @typedoc """
  The invitations a change makes stale: `query` matches the open ones, and
  `waiting` names the ones not sent yet, as arguments of
  `Kanban.Imports.People.Waiting.withdraw/2`.
  """
  @type t :: %__MODULE__{query: Ecto.Query.t(), waiting: {Waiting.scope(), Waiting.whose()}}

  @doc """
  Open invitations addressed to the user with `user_id`, in the workspaces
  `scope` names: `{:organization, id}` for every workspace of an Organization,
  archived ones included, or `{:workspace, id}` for one workspace.
  """
  @spec addressed_to(integer(), {:organization | :workspace, integer()}) :: t()
  def addressed_to(user_id, scope) when is_integer(user_id) do
    email = user_id |> user_email() |> Invitation.normalize_email()

    query =
      from(i in Invitation.open_query(),
        where: i.workspace_id in subquery(workspace_ids(scope)),
        where: i.registered_user_id == ^user_id or i.email == ^(email || "")
      )

    %__MODULE__{query: query, waiting: {scope, {:address, email}}}
  end

  @doc "Every open invitation to the workspace with `workspace_id`."
  @spec to_workspace(integer()) :: t()
  def to_workspace(workspace_id) when is_integer(workspace_id) do
    query = from(i in Invitation.open_query(), where: i.workspace_id == ^workspace_id)
    %__MODULE__{query: query, waiting: {{:workspace, workspace_id}, :everyone}}
  end

  @doc """
  Open invitations the user with `user_id` sent in the workspaces of the
  Organization `organization_id`.
  """
  @spec sent_by(integer(), integer()) :: t()
  def sent_by(user_id, organization_id) when is_integer(user_id) do
    scope = {:organization, organization_id}

    query =
      from(i in Invitation.open_query(),
        where: i.invited_by_id == ^user_id,
        where: i.workspace_id in subquery(workspace_ids(scope))
      )

    %__MODULE__{query: query, waiting: {scope, {:inviter, user_id}}}
  end

  @doc """
  Locks the invitations each of `invitations`, or a query of invitations,
  matches, in id order. Call it inside the transaction, before the
  Organization or workspace member locks. Returns `:ok`.
  """
  @spec lock([t() | Ecto.Query.t()]) :: :ok
  def lock(invitations) when is_list(invitations) do
    invitations
    |> Enum.flat_map(fn one -> one |> query() |> select([i], i.id) |> Repo.all() end)
    |> Enum.uniq()
    |> Enum.sort()
    |> case do
      [] ->
        :ok

      ids ->
        from(i in Invitation, where: i.id in ^ids, order_by: i.id, lock: "FOR UPDATE")
        |> select([i], i.id)
        |> Repo.all()

        :ok
    end
  end

  defp query(%__MODULE__{query: query}), do: query
  defp query(query), do: query

  @doc """
  Revokes every invitation `invitations` match, and withdraws the ones still
  waiting to be sent. Call it inside the transaction that made the change.
  Returns the number revoked, the withdrawn ones not counted.
  """
  @spec revoke([t()]) :: non_neg_integer()
  def revoke(invitations) when is_list(invitations) do
    now = DateTime.utc_now(:second)

    Enum.reduce(invitations, 0, fn %__MODULE__{query: query, waiting: {scope, whose}}, total ->
      {count, _} = Repo.update_all(query, set: [revoked_at: now, updated_at: now])
      Waiting.withdraw(scope, whose)
      total + count
    end)
  end

  @doc """
  Withdraws the invitations still waiting to be sent to a member of an
  Organization whose account is being deleted, in every workspace of it.
  Without it, the import of an Organization they belonged to would email them
  hours after they left. Call it in the deleting transaction, before the user
  row and the membership go. The invitations they already received stay open,
  as for anybody. Returns how many were withdrawn.
  """
  @spec withdraw_waiting(integer()) :: non_neg_integer()
  def withdraw_waiting(user_id) when is_integer(user_id) do
    address = {:address, user_email(user_id)}

    from(m in OrganizationMember, where: m.user_id == ^user_id, select: m.organization_id)
    |> Repo.all()
    |> Enum.sum_by(&Waiting.withdraw({:organization, &1}, address))
  end

  defp workspace_ids({:organization, organization_id}),
    do: from(w in Workspace, where: w.organization_id == ^organization_id, select: w.id)

  defp workspace_ids({:workspace, workspace_id}),
    do: from(w in Workspace, where: w.id == ^workspace_id, select: w.id)

  defp user_email(user_id) do
    from(u in User, where: u.id == ^user_id, select: u.email) |> Repo.one()
  end
end
