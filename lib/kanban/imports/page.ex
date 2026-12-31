defmodule Kanban.Imports.Page do
  @moduledoc """
  What the Imports page shows a person
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 18 and 19), split out of
  `Kanban.Imports`, which delegates `page_state/2` and `org_admin_names/2`
  here.

  Both are side-effect free: they write nothing and emit nothing, so viewing
  the page never writes an audit row. The caller has already checked the
  `:jira_import` flag.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Imports.Policy
  alias Kanban.Organizations
  alias Kanban.Plans
  alias Kanban.Workspaces.Workspace

  @type page_state :: :admin | :member | :locked | :organization_only

  @doc """
  What the Imports page shows for this scope and destination workspace:

    * `:admin`: an enabled org-admin who may import (`Kanban.Imports.can_import?/2`).
    * `:member`: someone in an Organization workspace who is not an org-admin.
    * `:locked`: a personal workspace, or none, for someone without paid
      access while plans are enforced (the plan prompt).
    * `:organization_only`: a personal workspace, or none, for anyone else.
      Imports run into Organization workspaces only, whether or not plans are
      enforced, so they are asked to switch to one.

  Writes nothing and emits nothing. The caller has already checked the
  `:jira_import` flag.
  """
  @spec page_state(Scope.t() | nil, Workspace.t() | nil) :: page_state()
  def page_state(scope, %Workspace{organization_id: organization_id} = workspace)
      when is_integer(organization_id) do
    if Policy.can_import?(scope, workspace), do: :admin, else: :member
  end

  def page_state(scope, _personal_or_none) do
    if Plans.user_unlocked?(scope), do: :organization_only, else: :locked
  end

  @doc """
  The display names of the enabled org-admins who can run imports into
  `workspace`, for a person in the same Organization; an empty list for anyone
  else, or for a workspace outside an Organization. A name falls back to the
  email address.
  """
  @spec org_admin_names(Scope.t() | nil, Workspace.t() | nil) :: [String.t()]
  def org_admin_names(
        %Scope{organization_membership: %{organization_id: organization_id}},
        %Workspace{organization_id: organization_id}
      )
      when is_integer(organization_id) do
    organization_id
    |> Organizations.list_enabled_org_admins()
    |> Enum.map(&display_name/1)
  end

  def org_admin_names(_scope, _workspace), do: []

  defp display_name(%User{name: name}) when is_binary(name) and name != "", do: name
  defp display_name(%User{email: email}), do: email
end
