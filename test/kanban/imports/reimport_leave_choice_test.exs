defmodule Kanban.Imports.ReimportLeaveChoiceTest do
  # Undo, then import the same scope again with a different Leave in Jira
  # choice (the W3097 pilot demo's edge case). Feature flags are global state.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Run
  alias Kanban.Imports.Workers.ImportWorker
  alias Kanban.Organizations

  @keys ["STRA-1", "STRA-2", "STRA-10", "STRA-11", "STRA-12"]

  # STRA-1 is not started, so it is rewritten unless left in Jira. STRA-10 is
  # split: STRA-11 is started and imported, STRA-12 is rewritten or left.
  defp items do
    doing = jira_status(:in_progress)

    [
      jira_epic("STRA-1", jira_status(:todo)),
      jira_item("STRA-2", jira_under("STRA-1")),
      jira_epic("STRA-10", doing),
      jira_item("STRA-11", [status: doing] ++ jira_under("STRA-10")),
      jira_item("STRA-12", jira_under("STRA-10"))
    ]
  end

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    workspace = org_workspace_fixture(organization, name: "Platform")
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)

    scope =
      admin
      |> Scope.for_user()
      |> Scope.put_organization_membership(Organizations.get_membership(admin))
      |> Scope.put_workspace(workspace)

    %{
      admin: admin,
      workspace: workspace,
      connection: connection_fixture(workspace, admin),
      scope: scope
    }
  end

  describe "Undo then re-import" do
    test "takes a different Leave in Jira choice, with nothing carried over", ctx do
      first = imported_run(ctx, "STRA-1")
      assert left(ctx, first) == %{"STRA-1" => ["STRA-1", "STRA-2"]}
      assert {:ok, %Run{status: :undone}} = Imports.undo_run(ctx.scope, first)

      second = imported_run(ctx, "STRA-10")
      assert left(ctx, second) == %{"STRA-10" => ["STRA-12"]}

      {:ok, report} = Imports.run_report(ctx.scope, second.id)
      outcomes = Map.new(report.issues, &{&1.key, &1.outcome})

      assert report.total == length(@keys)
      assert outcomes |> Map.keys() |> Enum.sort() == Enum.sort(@keys)
      assert outcomes["STRA-11"] == :imported
      assert outcomes["STRA-12"] == :left_in_jira
      refute outcomes["STRA-1"] == :left_in_jira
      refute outcomes["STRA-2"] == :left_in_jira
    end

    test "refuses a leave without a reason on the new run", ctx do
      first = imported_run(ctx, "STRA-1")
      assert {:ok, _undone} = Imports.undo_run(ctx.scope, first)

      run = fetched_run(ctx)
      assert Imports.leave_in_jira(ctx.scope, run, "STRA-10", "  ") == {:error, :reason_required}
      assert {:ok, %{rows: rows}} = Imports.list_paths(ctx.scope, run.id)
      assert Enum.all?(rows, &is_nil(&1.left_in_jira))
    end
  end

  # A run fetched with items/0, with `group` left in Jira, imported through its
  # job as the Preview page and the queue would. Asserts that no Leave in Jira
  # choice of an earlier run carried over before making this run's choice.
  defp imported_run(ctx, group) do
    run = fetched_run(ctx)

    assert {:ok, %{rows: rows}} = Imports.list_paths(ctx.scope, run.id)
    assert Enum.all?(rows, &is_nil(&1.left_in_jira))

    {:ok, run} = Imports.leave_in_jira(ctx.scope, run, group, "Stays in Jira for now")
    {:ok, _importing} = Imports.start_import(ctx.scope, run)
    :ok = perform_job(ImportWorker, %{run_id: run.id, container_key: "STRA"})

    %Run{status: :imported} = Repo.reload!(run)
  end

  defp fetched_run(ctx) do
    run =
      run_fixture(ctx.workspace, %{
        status: :fetched,
        connection_id: ctx.connection.id,
        created_by_id: ctx.admin.id,
        scope: %{"projects" => ["STRA"], "epics" => []}
      })

    stage_full_items(run, items())
    run
  end

  defp left(ctx, run) do
    {:ok, report} = Imports.run_report(ctx.scope, run.id)
    Map.new(report.left_in_jira, &{&1.group_key, &1.keys})
  end
end
