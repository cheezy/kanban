defmodule Kanban.Imports.MappingChoiceTest do
  # Feature flags are global application state.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Run
  alias Kanban.Organizations

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    workspace = org_workspace_fixture(organization)
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)

    run =
      run_fixture(workspace, %{
        status: :fetched,
        created_by_id: admin.id,
        scope: %{"projects" => ["PROJ"], "epics" => []}
      })

    stage_full_items(run, [
      jira_item("PROJ-1", status: jira_status(:in_progress), labels: ["api"]),
      # Rewritten, so its type is not listed.
      jira_item("PROJ-2", source_type: "Idea")
    ])

    %{
      scope: %Scope{user: admin, workspace: workspace},
      admin: admin,
      workspace: workspace,
      run: run
    }
  end

  defp stored(run), do: Repo.get!(Run, run.id)

  describe "save_mapping/5" do
    test "Version increments on save", ctx do
      assert stored(ctx.run).mapping_version == 0

      assert {:ok, %Run{mapping_version: 1}} =
               Imports.save_mapping(ctx.scope, ctx.run, 0, {:statuses, %{"3" => "Done"}})

      assert {:ok, %Run{mapping_version: 2} = run} =
               Imports.save_mapping(ctx.scope, ctx.run, 1, {:types, %{"Story" => "goal"}, false})

      assert run.mapping["statuses"] == %{"3" => %{"column" => "Done"}}
      assert run.mapping["types"] == %{"Story" => "goal"}
      # The format has its own version.
      assert run.mapping["version"] == Mapping.version()
      assert stored(run).mapping == run.mapping
    end

    test "a save that changes nothing keeps the version and tells nobody", ctx do
      :ok = Imports.subscribe_run(ctx.scope, ctx.run.id)

      assert {:ok, %Run{mapping_version: 0, mapping: nil}} =
               Imports.save_mapping(ctx.scope, ctx.run, 0, {:statuses, %{"3" => "Doing"}})

      refute_receive {:import_run_updated, _}, 50

      {:ok, _run} = Imports.save_mapping(ctx.scope, ctx.run, 0, {:statuses, %{"3" => "Done"}})
      id = ctx.run.id
      assert_receive {:import_run_updated, %{id: ^id}}
    end

    test "a save from a page of an older version is refused and overwrites nothing", ctx do
      {:ok, _} = Imports.save_mapping(ctx.scope, ctx.run, 0, {:statuses, %{"3" => "Done"}})

      for version <- [0, 2, nil] do
        assert Imports.save_mapping(ctx.scope, ctx.run, version, {:statuses, %{"3" => "Review"}}) ==
                 {:error, :mapping_changed}
      end

      assert %{mapping: %{"statuses" => %{"3" => %{"column" => "Done"}}}, mapping_version: 1} =
               stored(ctx.run)
    end

    test "a refused change comes back with its reasons and stores nothing", ctx do
      assert Imports.save_mapping(ctx.scope, ctx.run, 0, {:statuses, %{"3" => "Ready"}}) ==
               {:error, {:refused, [{:ready_column, "In Progress"}]}}

      assert Imports.save_mapping(ctx.scope, ctx.run, 0, {:types, %{"Idea" => "work"}, false}) ==
               {:error, {:refused, [:unknown_value]}}

      assert %{mapping: nil, mapping_version: 0} = stored(ctx.run)
    end

    test "a status change that undoes a merge or doubles a label's name is refused", ctx do
      stage_full_items(ctx.run, [jira_item("PROJ-3", status: jira_status(:done))])
      save = &Imports.save_mapping(ctx.scope, ctx.run, &1, &2)
      name = "jira-status: Done"

      # The status brings its label only while it is in another column than Done.
      {:ok, _run} = save.(0, {:label, "api", %{name: name, color: "gray"}})
      to_review = {:statuses, %{"5" => "Review"}}
      assert save.(1, to_review) == {:error, {:refused, [{:label_clash, name}]}}

      {:ok, _run} = save.(1, {:label, "api", %{name: "api", color: "gray"}})
      {:ok, _run} = save.(2, to_review)
      {:ok, _run} = save.(3, {:merge_label, "api", "jira-status: done"})

      assert save.(4, {:statuses, %{"5" => "Done"}}) ==
               {:error, {:refused, [{:label_target_gone, "api", name}]}}

      assert %{mapping_version: 4, mapping: %{"statuses" => statuses}} = stored(ctx.run)
      assert statuses == %{"5" => %{"column" => "Review"}}

      # Another column keeps the label, so nothing is in the way.
      assert {:ok, %Run{mapping_version: 5}} = save.(4, {:statuses, %{"5" => "Doing"}})
    end

    test "the role is read again, even for the person who started the run", ctx do
      ctx.admin
      |> Organizations.get_membership()
      |> Ecto.Changeset.change(role: :member)
      |> Repo.update!()

      workspace_member_fixture(ctx.workspace, ctx.admin, :member)

      assert Imports.save_mapping(ctx.scope, ctx.run, 0, {:statuses, %{"3" => "Done"}}) ==
               {:error, :forbidden}

      assert [event] = AuditLog.list_events([action: "import_action_refused"], order: :asc)
      assert event.metadata["run_id"] == ctx.run.id
      assert stored(ctx.run).mapping == nil
    end

    test "nothing is stored once the run has moved on or is gone", ctx do
      change = {:statuses, %{"3" => "Done"}}

      ctx.run |> Ecto.Changeset.change(status: :importing) |> Repo.update!()
      assert Imports.save_mapping(ctx.scope, ctx.run, 0, change) == {:error, :not_fetched}
      assert stored(ctx.run).mapping == nil

      Repo.delete!(ctx.run)
      assert Imports.save_mapping(ctx.scope, ctx.run, 0, change) == {:error, :stale}
    end

    test "with the flag off nothing is stored", ctx do
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.admin)

      assert {:error, _hidden} =
               Imports.save_mapping(ctx.scope, ctx.run, 0, {:statuses, %{"3" => "Done"}})

      assert stored(ctx.run).mapping == nil
    end
  end

  describe "load_mapping/2" do
    test "lists only what the issues imported directly have", ctx do
      assert {:ok, %{run: run, overview: overview}} = Imports.load_mapping(ctx.scope, ctx.run.id)
      assert run.id == ctx.run.id
      assert [%{name: "Story", count: 1}] = overview.types
      assert [%{name: "In Progress"}] = overview.statuses
    end

    test "lists nothing once the run is no longer fetched", ctx do
      ctx.run |> Ecto.Changeset.change(status: :imported) |> Repo.update!()
      assert {:ok, %{overview: nil}} = Imports.load_mapping(ctx.scope, ctx.run.id)
    end

    test "is not found for anyone who cannot import here", ctx do
      stranger = %Scope{user: user_fixture(), workspace: ctx.workspace}
      assert Imports.load_mapping(stranger, ctx.run.id) == {:error, :not_found}
      assert Imports.load_mapping(ctx.scope, 0) == {:error, :not_found}
    end
  end
end
