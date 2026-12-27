defmodule Kanban.Imports.People.WaitingTest do
  @moduledoc """
  A decision made while an import invitation waits to be sent ends it
  (`Kanban.Imports.People.Waiting.withdraw/2`), however it was made.
  """
  # Feature flags are global application state.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts
  alias Kanban.Accounts.Scope
  alias Kanban.FeatureFlags
  alias Kanban.Imports.People
  alias Kanban.Imports.People.Waiting
  alias Kanban.Imports.Workers.InviteWorker
  alias Kanban.Organizations
  alias Kanban.Organizations.MemberRemoval
  alias Kanban.Organizations.OrgWorkspaces
  alias Kanban.Workspaces
  alias Kanban.Workspaces.Invitation
  alias Kanban.Workspaces.InvitationRevocation
  alias Kanban.Workspaces.Invitations

  setup do
    organization = organization_fixture()
    [admin, second] = for _ <- 1..2, do: org_admin(organization)
    workspace = org_workspace_fixture(organization)

    ctx = %{organization: organization, admin: admin, second: second, workspace: workspace}
    Map.put(ctx, :run, run(ctx, workspace))
  end

  defp org_admin(organization) do
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)
    admin
  end

  # A fetched run naming Ann and Bea.
  defp run(ctx, workspace) do
    run = run_fixture(workspace, %{status: :fetched, created_by_id: ctx.admin.id})

    stage_full_items(run, [
      jira_item("PROJ-1", assignee: %{jira_person("Ann") | email: "Ann@example.com"}),
      jira_item("PROJ-2", assignee: %{jira_person("Bea") | email: "bea@example.com"})
    ])

    run
  end

  defp wait_for(actor, run, workspace, name) do
    scope = %Scope{user: actor, workspace: workspace}
    :ok = People.invite(scope, run, "acc-" <> name)
  end

  # The Jira accounts whose invitation still waits.
  defp waiting do
    [worker: InviteWorker] |> all_enqueued() |> Enum.map(& &1.args["account_id"]) |> Enum.sort()
  end

  defp member_ann(ctx) do
    ann = user_fixture(%{email: "ann@example.com"})
    organization_member_fixture(ctx.organization, ann)
    ann
  end

  defp drain, do: Oban.drain_queue(queue: :notifications)

  describe "a decision that overrules a waiting invitation" do
    setup ctx do
      wait_for(ctx.admin, ctx.run, ctx.workspace, "Ann")
      wait_for(ctx.second, ctx.run, ctx.workspace, "Bea")
      :ok
    end

    test "removal from the Organization ends the person's", ctx do
      ann = member_ann(ctx)
      assert {:ok, _} = MemberRemoval.remove_member(ctx.second, ctx.organization.id, ann.id)
      assert waiting() == ["acc-Bea"]

      # The import may be over by then; it changes nothing.
      ctx.run |> Ecto.Changeset.change(status: :imported) |> Repo.update!()
      drain()
      assert ["bea@example.com"] = Invitation |> Repo.all() |> Enum.map(& &1.email)
    end

    test "removal from the workspace ends the person's", ctx do
      ann = member_ann(ctx)
      workspace_member_fixture(ctx.workspace, ann)
      assert {:ok, _} = Workspaces.remove_member(ctx.second, ctx.workspace, ann)
      assert waiting() == ["acc-Bea"]
    end

    test "revoking an invitation to the address ends the person's", ctx do
      attrs = %{"email" => "ann@example.com", "role" => "member"}
      url = &"https://example.test/invitations/#{&1}"
      {:ok, sent} = Invitations.invite_to_workspace(ctx.second, ctx.workspace, attrs, url)
      assert waiting() == ["acc-Ann", "acc-Bea"]

      assert {:ok, %{revoked_at: %DateTime{}}} = Invitations.revoke(ctx.second, sent.id)
      assert waiting() == ["acc-Bea"]

      drain()
      assert ["bea@example.com"] = open_addresses()
    end

    test "removing an org-admin ends theirs, also when they are appointed again", ctx do
      site_admin = admin_fixture()

      assert {:ok, _} =
               Organizations.remove_org_admin(site_admin, ctx.organization, ctx.admin)

      assert waiting() == ["acc-Bea"]

      assert {:ok, _} =
               Organizations.appoint_org_admin(site_admin, ctx.organization, ctx.admin)

      drain()
      assert ["bea@example.com"] = open_addresses()
    end

    test "deleting their own account ends a member's", ctx do
      ann = ctx |> member_ann() |> set_password()

      assert {:ok, _} =
               ann
               |> Scope.for_user()
               |> Accounts.delete_own_account(valid_user_password(), "delete my account")

      assert waiting() == ["acc-Bea"]
    end

    test "a site admin deleting the account ends a member's", ctx do
      assert {:ok, _} = ctx |> member_ann() |> Accounts.delete_user(admin_fixture())
      assert waiting() == ["acc-Bea"]
    end

    test "deleting the account of somebody outside the Organization ends none" do
      ann = user_fixture(%{email: "ann@example.com"})
      assert InvitationRevocation.withdraw_waiting(ann.id) == 0
      assert {:ok, _} = Accounts.delete_user(ann, admin_fixture())
      assert waiting() == ["acc-Ann", "acc-Bea"]
    end

    test "archiving the workspace ends all of them", ctx do
      assert {:ok, _} = OrgWorkspaces.archive_workspace(ctx.admin, ctx.workspace.id)
      assert waiting() == []
    end

    test "a change that is rolled back ends none", ctx do
      assert {:error, :undone} =
               Repo.transact(fn ->
                 1 = Waiting.withdraw({:workspace, ctx.workspace.id}, {:inviter, ctx.admin.id})
                 {:error, :undone}
               end)

      assert waiting() == ["acc-Ann", "acc-Bea"]
    end
  end

  describe "withdraw/2" do
    test "reaches one workspace, or every one of the Organization and no other", ctx do
      sibling = org_workspace_fixture(ctx.organization)
      wait_for(ctx.admin, ctx.run, ctx.workspace, "Ann")
      wait_for(ctx.admin, run(ctx, sibling), sibling, "Ann")

      assert Waiting.withdraw({:workspace, sibling.id}, {:address, " ANN@example.com"}) == 1
      assert waiting() == ["acc-Ann"]

      wait_for(ctx.admin, run(ctx, sibling), sibling, "Ann")
      elsewhere = organization_fixture()
      assert Waiting.withdraw({:organization, elsewhere.id}, :everyone) == 0

      assert Waiting.withdraw({:organization, ctx.organization.id}, {:address, "ann@example.com"}) ==
               2

      assert waiting() == []
    end

    test "with no address, or nothing waiting, ends nothing", ctx do
      assert Waiting.withdraw({:workspace, ctx.workspace.id}, :everyone) == 0
      wait_for(ctx.admin, ctx.run, ctx.workspace, "Ann")

      assert Waiting.withdraw({:workspace, ctx.workspace.id}, {:address, nil}) == 0
      assert Waiting.withdraw({:workspace, ctx.workspace.id}, {:inviter, ctx.second.id}) == 0
      assert waiting() == ["acc-Ann"]
    end
  end

  defp open_addresses, do: Invitation.open_query() |> Repo.all() |> Enum.map(& &1.email)
end
