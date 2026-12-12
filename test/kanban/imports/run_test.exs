defmodule Kanban.Imports.RunTest do
  # Plans enforcement is global application env, and the race tests share the
  # sandbox connection with their tasks.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Run
  alias Kanban.Organizations

  setup do
    organization = organization_fixture()
    workspace = org_workspace_fixture(organization)
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)

    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace_member_fixture(workspace, member, :member)
    :ok = FeatureFlags.enable_for_user(:jira_import, member)

    %{
      organization: organization,
      workspace: workspace,
      admin: admin,
      member: member,
      admin_scope: workspace_scope(admin, workspace),
      member_scope: workspace_scope(member, workspace),
      connection: connection_fixture(workspace, admin)
    }
  end

  describe "the transition table" do
    test "holds the eight MVP statuses and no Phase 3 state" do
      assert Run.statuses() ==
               [:draft, :fetching, :fetched, :importing, :imported, :failed, :cancelled, :undone]
    end

    test "has the section 4 edges, each named by a Policy action" do
      assert Run.transitions() == [
               {:draft, :cancelled, :start_run},
               {:draft, :fetching, :fetch},
               {:fetched, :cancelled, :fetch},
               {:fetched, :importing, :import},
               {:fetching, :cancelled, :fetch},
               {:fetching, :failed, :fetch},
               {:fetching, :fetched, :fetch},
               {:imported, :importing, :import},
               {:imported, :undone, :undo},
               {:importing, :cancelled, :import},
               {:importing, :failed, :import},
               {:importing, :imported, :import}
             ]

      for {_from, _to, action} <- Run.transitions(),
          do: assert(action in Kanban.Imports.Policy.actions())
    end

    test "failed, cancelled and undone are final" do
      for final <- [:failed, :cancelled, :undone], to <- Run.statuses() do
        refute Run.allowed?(final, to)
        assert Run.edge(final, to) == :error
      end
    end

    test "fetched to undone is not an edge" do
      refute Run.allowed?(:fetched, :undone)
      assert Run.edge(:fetched, :undone) == :error
    end
  end

  describe "Queries.transition_run/2" do
    test "each allowed transition succeeds once, and a second attempt is stale", ctx do
      for {from, to, _action} <- Run.transitions() do
        run = run_fixture(ctx.workspace, status: from)

        assert {:ok, %Run{status: ^to} = moved} = Queries.transition_run(run, to)
        assert moved.id == run.id
        assert Queries.transition_run(run, to) == {:error, :stale}
        assert Repo.get!(Run, run.id).status == to
      end
    end

    test "a transition not in the table is refused and changes nothing", ctx do
      run = run_fixture(ctx.workspace, status: :fetched)

      assert Queries.transition_run(run, :undone) == {:error, :invalid_transition}
      assert Queries.transition_run(run, :fetched) == {:error, :invalid_transition}
      assert Repo.get!(Run, run.id).status == :fetched
    end

    test "entering fetching stamps last_fetched_at and updated_at", ctx do
      run = run_fixture(ctx.workspace)
      assert run.last_fetched_at == nil

      assert {:ok, moved} = Queries.transition_run(run, :fetching)
      assert abs(DateTime.diff(moved.last_fetched_at, DateTime.utc_now(), :second)) < 5
      assert DateTime.compare(moved.updated_at, run.updated_at) in [:gt, :eq]
    end

    test "a run struct naming another workspace moves nothing", ctx do
      other = org_workspace_fixture(ctx.organization)
      run = run_fixture(ctx.workspace)

      assert Queries.transition_run(%{run | workspace_id: other.id}, :fetching) ==
               {:error, :stale}

      assert Repo.get!(Run, run.id).status == :draft
    end

    test "an archived workspace refuses advancing a run, but it can still settle", ctx do
      run = run_fixture(ctx.workspace, status: :fetching)
      archive!(ctx.workspace)

      assert Queries.transition_run(run, :fetched) == {:error, :workspace_archived}
      assert Repo.get!(Run, run.id).status == :fetching

      assert {:ok, %Run{status: :cancelled}} = Queries.transition_run(run, :cancelled)

      failing = run_fixture(ctx.workspace, status: :importing)
      assert {:ok, %Run{status: :failed}} = Queries.transition_run(failing, :failed)
    end
  end

  describe "create_run/3" do
    test "starts a draft run for an org-admin", ctx do
      assert {:ok, %Run{} = run} =
               Imports.create_run(ctx.admin_scope, %{
                 "connection_id" => ctx.connection.id,
                 "scope" => %{"projects" => ["ACME"]},
                 "options" => %{"one_board" => true}
               })

      assert run.status == :draft
      assert run.workspace_id == ctx.workspace.id
      assert run.connection_id == ctx.connection.id
      assert run.created_by_id == ctx.admin.id
      assert run.scope == %{"projects" => ["ACME"]}
      assert run.options == %{"one_board" => true}
      assert run.progress == %{}
      assert AuditLog.list_events([action: "import_action_refused"], order: :asc) == []
    end

    test "refuses a member and audits the refusal", ctx do
      assert Imports.create_run(ctx.member_scope, %{"connection_id" => ctx.connection.id}) ==
               {:error, :forbidden}

      assert Repo.aggregate(Run, :count) == 0
      assert [refused] = AuditLog.list_events([action: "import_action_refused"], order: :asc)
      assert refused.metadata["action"] == "start_run"
      assert refused.metadata["user_id"] == ctx.member.id
    end

    test "is refused with the flag off, writing no audit row", ctx do
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.admin)

      assert Imports.create_run(ctx.admin_scope, %{"connection_id" => ctx.connection.id}) ==
               {:error, :not_found}

      assert Repo.aggregate(Run, :count) == 0
      assert AuditLog.list_events([action: "import_action_refused"], order: :asc) == []
    end

    test "re-reads the role, so an admin demoted since the page opened is refused", ctx do
      scope = ctx.admin_scope
      # Kept on the workspace, so the refusal comes from the role check.
      workspace_member_fixture(ctx.workspace, ctx.admin, :member)

      ctx.admin
      |> Organizations.get_membership()
      |> Ecto.Changeset.change(role: :member)
      |> Repo.update!()

      assert Imports.create_run(scope, %{"connection_id" => ctx.connection.id}) ==
               {:error, :forbidden}

      assert Repo.aggregate(Run, :count) == 0
    end

    test "is refused for an archived destination workspace", ctx do
      archived =
        org_workspace_fixture(ctx.organization, %{archived_at: DateTime.utc_now(:second)})

      connection = connection_fixture(archived, ctx.admin)

      archived_scope = workspace_scope(ctx.admin, archived)

      assert Imports.create_run(archived_scope, %{"connection_id" => connection.id}) ==
               {:error, :workspace_archived}

      assert Repo.aggregate(Run, :count) == 0
    end

    test "refuses another workspace's connection, or none", ctx do
      other_connection = connection_fixture(org_workspace_fixture(ctx.organization), ctx.admin)

      assert {:error, changeset} =
               Imports.create_run(ctx.admin_scope, %{"connection_id" => other_connection.id})

      assert %{connection_id: ["does not exist"]} = errors_on(changeset)

      assert {:error, changeset} = Imports.create_run(ctx.admin_scope, %{})
      assert %{connection_id: ["can't be blank"]} = errors_on(changeset)
      assert Repo.aggregate(Run, :count) == 0
    end

    test "never casts status, workspace or creator from attrs", ctx do
      other = org_workspace_fixture(ctx.organization)

      assert {:ok, run} =
               Imports.create_run(ctx.admin_scope, %{
                 "connection_id" => ctx.connection.id,
                 "status" => "imported",
                 "workspace_id" => other.id,
                 "created_by_id" => ctx.member.id
               })

      assert run.status == :draft
      assert run.workspace_id == ctx.workspace.id
      assert run.created_by_id == ctx.admin.id
    end
  end

  describe "get_run/2" do
    test "returns the workspace's run to an org-admin", ctx do
      run = run_fixture(ctx.workspace)
      assert {:ok, %Run{id: id}} = Imports.get_run(ctx.admin_scope, run.id)
      assert id == run.id
    end

    test "is not found for a member, another workspace's run or no run, auditing nothing",
         ctx do
      run = run_fixture(ctx.workspace)
      other_run = run_fixture(org_workspace_fixture(ctx.organization))

      assert Imports.get_run(ctx.member_scope, run.id) == {:error, :not_found}
      assert Imports.get_run(ctx.admin_scope, other_run.id) == {:error, :not_found}
      assert Imports.get_run(ctx.admin_scope, -1) == {:error, :not_found}
      assert Imports.get_run(nil, run.id) == {:error, :not_found}
      assert AuditLog.list_events([action: "import_action_refused"], order: :asc) == []
    end
  end

  describe "transition_run/4" do
    test "draft to fetching succeeds", ctx do
      run = run_fixture(ctx.workspace, created_by_id: ctx.admin.id)

      assert {:ok, %Run{status: :fetching}} =
               Imports.transition_run(ctx.admin_scope, run, :fetching)
    end

    test "a second fetching transition from draft is refused as stale", ctx do
      run = run_fixture(ctx.workspace)

      assert {:ok, _moved} = Imports.transition_run(ctx.admin_scope, run, :fetching)
      assert Imports.transition_run(ctx.admin_scope, run, :fetching) == {:error, :stale}
    end

    test "fetched to undone is refused, with no audit row", ctx do
      run = run_fixture(ctx.workspace, status: :fetched)

      assert Imports.transition_run(ctx.admin_scope, run, :undone) ==
               {:error, :invalid_transition}

      assert Repo.get!(Run, run.id).status == :fetched
      assert AuditLog.list_events([action: "import_action_refused"], order: :asc) == []
    end

    test "refuses a member, even one who created the run, auditing the run id", ctx do
      run = run_fixture(ctx.workspace, created_by_id: ctx.member.id)

      assert Imports.transition_run(ctx.member_scope, run, :fetching) == {:error, :forbidden}
      assert Repo.get!(Run, run.id).status == :draft

      assert [refused] = AuditLog.list_events([action: "import_action_refused"], order: :asc)
      assert refused.metadata["action"] == "fetch"
      assert refused.metadata["run_id"] == run.id
    end

    test "is refused with the flag off", ctx do
      run = run_fixture(ctx.workspace)
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.admin)

      assert Imports.transition_run(ctx.admin_scope, run, :fetching) == {:error, :not_found}
      assert Repo.get!(Run, run.id).status == :draft
    end

    test "names undo as the undo action on a refusal", ctx do
      run = run_fixture(ctx.workspace, status: :imported)

      assert Imports.transition_run(ctx.member_scope, run, :undone) == {:error, :forbidden}
      assert [refused] = AuditLog.list_events([action: "import_action_refused"], order: :asc)
      assert refused.metadata["action"] == "undo"
    end

    test "an archived destination refuses advancing a run but allows cancelling it", ctx do
      run = run_fixture(ctx.workspace)
      archive!(ctx.workspace)

      assert Imports.transition_run(ctx.admin_scope, run, :fetching) ==
               {:error, :workspace_archived}

      assert {:ok, %Run{status: :cancelled}} =
               Imports.transition_run(ctx.admin_scope, run, :cancelled)
    end
  end

  describe "concurrency" do
    test "two processes moving the same run: exactly one wins", ctx do
      run = run_fixture(ctx.workspace)

      results =
        1..2
        |> Enum.map(fn _ ->
          Task.async(fn -> Imports.transition_run(ctx.admin_scope, run, :fetching) end)
        end)
        |> Task.await_many()

      assert [{:error, :stale}, {:ok, %Run{status: :fetching}}] = Enum.sort(results)
      assert Repo.get!(Run, run.id).status == :fetching
    end

    test "a cancel arriving while the fetch finishes: exactly one wins", ctx do
      run = run_fixture(ctx.workspace, status: :fetching)

      [done, cancel] =
        [:fetched, :cancelled]
        |> Enum.map(fn to ->
          Task.async(fn -> Imports.transition_run(ctx.admin_scope, run, to) end)
        end)
        |> Task.await_many()

      assert [{:error, :stale}, {:ok, %Run{status: winner}}] = Enum.sort([done, cancel])
      assert winner in [:fetched, :cancelled]
      assert Repo.get!(Run, run.id).status == winner
    end
  end

  defp archive!(workspace) do
    workspace
    |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second))
    |> Repo.update!()
  end

  defp workspace_scope(user, workspace) do
    user
    |> Scope.for_user()
    |> Scope.put_organization_membership(Organizations.get_membership(user))
    |> Scope.put_workspace(workspace)
  end
end
