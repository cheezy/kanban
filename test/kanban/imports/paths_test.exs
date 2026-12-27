defmodule Kanban.Imports.PathsTest do
  # Feature flags are global state.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Paths
  alias Kanban.Imports.Rewrite.Split
  alias Kanban.Imports.Run
  alias Kanban.Imports.Staging
  alias Kanban.Organizations
  alias Kanban.Repo
  alias Kanban.Telemetry.Catalog

  # One epic of only not-started work, one mixed epic, one epic of done
  # work, and a project's mixed issues with no epic.
  @specs [
    %{key: "STRA-1", kind: "epic", title: "Billing"},
    %{key: "STRA-2", epic_key: "STRA-1", parent_key: "STRA-1"},
    %{key: "STRA-3", epic_key: "STRA-1", parent_key: "STRA-1"},
    %{key: "STRA-10", kind: "epic", title: "Search"},
    %{key: "STRA-11", epic_key: "STRA-10", status_category: "in_progress"},
    %{key: "STRA-12", epic_key: "STRA-10"},
    %{key: "STRA-20", kind: "epic", status_category: "done", title: "Login"},
    %{key: "STRA-21", epic_key: "STRA-20", status_category: "done"},
    %{key: "STRA-30"},
    %{key: "STRA-31", status_category: "in_progress"}
  ]

  setup do
    organization = organization_fixture()
    admin = user_fixture(%{name: "Ana Admin"})
    organization_member_fixture(organization, admin, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace = org_workspace_fixture(organization, name: "Platform")
    workspace_member_fixture(workspace, member, :member)

    for user <- [admin, member], do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    connection = connection_fixture(workspace, admin)

    run =
      run_fixture(workspace, %{
        status: :fetched,
        connection_id: connection.id,
        created_by_id: admin.id,
        scope: %{"projects" => ["STRA"], "epics" => []},
        options: %{"one_board" => true}
      })

    stage_items(run, @specs)

    %{
      admin: admin,
      member: member,
      admin_scope: Scope.for_user(admin),
      member_scope: Scope.for_user(member),
      admin_page_scope: page_scope(admin, workspace),
      workspace: workspace,
      run: run
    }
  end

  defp page_scope(user, workspace) do
    user
    |> Scope.for_user()
    |> Scope.put_organization_membership(Organizations.get_membership(user))
    |> Scope.put_workspace(workspace)
  end

  defp with_status(run, status),
    do: run |> Ecto.Changeset.change(status: status) |> Repo.update!()

  defp demote(ctx) do
    ctx.admin
    |> Organizations.get_membership()
    |> Ecto.Changeset.change(role: :member)
    |> Repo.update!()

    workspace_member_fixture(ctx.workspace, ctx.admin, :member)
  end

  defp left(run), do: Repo.reload!(run).options["left_in_jira"] || %{}

  # Every catalogued event, so a test can check that nothing it emits
  # carries the reason.
  defp attach_all_telemetry do
    Catalog.events()
    |> Enum.flat_map(&[&1.name, &1.name ++ [:start], &1.name ++ [:stop]])
    |> attach_telemetry()
  end

  defp received_telemetry do
    receive do
      {:telemetry_event, event, measurements, metadata} ->
        [{event, measurements, metadata} | received_telemetry()]
    after
      0 -> []
    end
  end

  describe "Staging.split_items/1" do
    test "loads only what Split reads: kind, resolution and its time, status, title and restriction",
         ctx do
      stage_full_items(ctx.run, [
        jira_item("STRA-40", status: jira_status(:done)),
        jira_item("STRA-41", restricted?: true)
      ])

      items = Staging.split_items(ctx.run)

      assert length(items) == length(@specs) + 2
      assert Enum.find(items, &(&1.key == "STRA-41")).data["restricted?"] == true
      epic = Enum.find(items, &(&1.key == "STRA-1"))

      assert epic.data == %{
               "kind" => "epic",
               "resolution" => nil,
               "resolved_at" => nil,
               "restricted?" => false,
               "status" => nil,
               "title" => "Billing",
               "transitions" => nil
             }

      assert epic.run_id == ctx.run.id
      assert Enum.find(items, &(&1.key == "STRA-11")).status_category == "in_progress"

      assert %{"id" => "5", "name" => "Done"} =
               Enum.find(items, &(&1.key == "STRA-40")).data["status"]
    end
  end

  describe "list_paths/2" do
    test "has one row per Split entry, in Split's order and with its counts", ctx do
      assert {:ok, %{run: %Run{id: id}, rows: rows}} =
               Imports.list_paths(ctx.admin_page_scope, ctx.run.id)

      assert id == ctx.run.id
      entries = Split.split(ctx.run, Staging.split_items(ctx.run))

      assert Enum.map(rows, &Map.take(&1, [:epic_key, :project, :path, :counts, :rewrite])) ==
               Enum.map(entries, &Map.take(&1, [:epic_key, :project, :path, :counts, :rewrite]))

      assert Enum.map(rows, & &1.id) == ["STRA-1", "STRA-10", "STRA-20", "no_epic:STRA"]
      assert Enum.map(rows, & &1.leavable?) == [true, true, false, true]
      assert hd(rows).epic_title == "Billing"
      assert Enum.all?(rows, &is_nil(&1.left_in_jira))
    end

    test "a row closed without being done is written only when all closed work is", ctx do
      cancelled = [status: jira_status(:done), resolution: "Won't Do"]
      stage_full_items(ctx.run, [jira_item("BIG-1", cancelled)])

      path = fn choice ->
        scope = Map.put(ctx.run.scope, "closed_work", choice)
        run = ctx.run |> Ecto.Changeset.change(scope: scope) |> Repo.update!()
        {:ok, %{rows: rows}} = Imports.list_paths(ctx.admin_page_scope, run.id)
        row = Enum.find(rows, &(&1.id == "no_epic:BIG"))
        {row.path, row.leavable?}
      end

      assert path.("recent") == {:closed, false}
      assert path.("all") == {:import, false}
    end

    test "is not found for a member", ctx do
      member_scope = page_scope(ctx.member, ctx.workspace)
      assert Imports.list_paths(member_scope, ctx.run.id) == {:error, :not_found}
    end

    test "shows a choice with the name of the person who made it", ctx do
      assert {:ok, _run} = Imports.leave_in_jira(ctx.admin_scope, ctx.run, "STRA-1", "Stale")

      {:ok, %{rows: [row | _rest]}} = Imports.list_paths(ctx.admin_page_scope, ctx.run.id)

      assert %{reason: "Stale", by_id: by_id, by_name: "Ana Admin", at: %DateTime{}} =
               row.left_in_jira

      assert by_id == ctx.admin.id
    end

    test "gives the signals of each row's not-started issues, as of the fetch", ctx do
      run = with_fetch_time(ctx.run, ~U[2026-06-30 12:00:00Z])

      stage_full_items(run, [
        jira_epic("BIG-1", jira_status(:todo)),
        # Not updated for 180 days when it was fetched, and one day short of it.
        complete_item("BIG-2", updated_at: ~U[2026-01-01 12:00:00Z]),
        complete_item("BIG-3", updated_at: ~U[2026-01-02 12:00:00Z]),
        # Started, so it is imported as it is and only its title counts.
        jira_item("BIG-4",
          status: jira_status(:in_progress),
          parent_external_key: "BIG-1",
          parent_kind: :epic
        ),
        jira_epic("BIG-5", jira_status(:todo)),
        jira_item("BIG-6",
          title: "Big-4 issue",
          parent_external_key: "BIG-5",
          parent_kind: :epic
        ),
        jira_epic("BIG-7", jira_status(:todo)),
        complete_item("BIG-8", parent_external_key: "BIG-7", updated_at: nil)
      ])

      {:ok, %{signals: signals}} = Imports.list_paths(ctx.admin_page_scope, run.id)

      assert signals["BIG-1"] == [stale: 1]

      assert signals["BIG-5"] ==
               [thin_description: 1, no_acceptance_criteria: 1, no_estimate: 1, repeated_title: 1]

      refute Map.has_key?(signals, "BIG-7")
      refute Map.has_key?(signals, "STRA-20")
    end

    test "counts staleness from now when the run has no fetch time", ctx do
      run = with_fetch_time(ctx.run, nil)
      now = DateTime.utc_now(:second)
      long_ago = DateTime.add(now, -181, :day)
      recently = DateTime.add(now, -179, :day)

      stage_full_items(run, [
        jira_epic("BIG-1", jira_status(:todo)),
        complete_item("BIG-2", updated_at: long_ago),
        complete_item("BIG-3", updated_at: recently)
      ])

      {:ok, %{signals: signals}} = Imports.list_paths(ctx.admin_page_scope, run.id)
      assert signals["BIG-1"] == [stale: 1]
    end

    test "gives no signals once the choice is closed", ctx do
      {:ok, %{signals: open}} = Imports.list_paths(ctx.admin_page_scope, ctx.run.id)
      assert Map.has_key?(open, "STRA-1")

      with_status(ctx.run, :importing)

      assert {:ok, %{signals: closed, rows: [_row | _rest]}} =
               Imports.list_paths(ctx.admin_page_scope, ctx.run.id)

      assert closed == %{}
    end

    defp with_fetch_time(run, at),
      do: run |> Ecto.Changeset.change(last_fetched_at: at) |> Repo.update!()

    # An issue of the epic BIG-1 that only its last update can be held against.
    defp complete_item(key, overrides) do
      jira_item(
        key,
        Keyword.merge(
          [
            body: String.duplicate("word ", 30) <> "\n\n## Acceptance criteria\n\n- Exports",
            estimate: 3,
            parent_external_key: "BIG-1",
            parent_kind: :epic
          ],
          overrides
        )
      )
    end
  end

  describe "leave_in_jira/4" do
    test "leave_in_jira/4 stores reason, user and time", ctx do
      attach_all_telemetry()
      before = DateTime.utc_now(:second)

      assert {:ok, %Run{} = run} =
               Imports.leave_in_jira(ctx.admin_scope, ctx.run, "STRA-1", "  Never started  ")

      assert %{"STRA-1" => choice} = run.options["left_in_jira"]

      assert Map.delete(choice, "at") == %{
               "epic_key" => "STRA-1",
               "project" => "STRA",
               "reason" => "Never started",
               "by_id" => ctx.admin.id
             }

      assert {:ok, at, 0} = DateTime.from_iso8601(choice["at"])
      assert DateTime.compare(at, before) in [:eq, :gt]
      assert abs(DateTime.diff(at, DateTime.utc_now(), :second)) < 5

      # The rest of options is kept, and what is stored survives a reload.
      reloaded = Repo.reload!(run)
      assert reloaded.options["one_board"] == true
      assert reloaded.options["left_in_jira"]["STRA-1"] == choice

      # The reason reaches neither telemetry nor the audit log.
      refute inspect(received_telemetry()) =~ "Never started"
      refute inspect(AuditLog.list_events([], order: :asc)) =~ "Never started"
    end

    test "stores a project's no-epic group and a mixed epic side by side", ctx do
      assert {:ok, _run} = Imports.leave_in_jira(ctx.admin_scope, ctx.run, "no_epic:STRA", "Old")
      assert {:ok, _run} = Imports.leave_in_jira(ctx.admin_scope, ctx.run, "STRA-10", "Later")

      assert %{
               "no_epic:STRA" => %{"epic_key" => nil, "project" => "STRA", "reason" => "Old"},
               "STRA-10" => %{"epic_key" => "STRA-10", "reason" => "Later"}
             } = left(ctx.run)
    end

    test "leaving a row again replaces its reason", ctx do
      assert {:ok, _run} = Imports.leave_in_jira(ctx.admin_scope, ctx.run, "STRA-1", "First")
      assert {:ok, _run} = Imports.leave_in_jira(ctx.admin_scope, ctx.run, "STRA-1", "Second")

      assert %{"STRA-1" => %{"reason" => "Second"}} = left(ctx.run)
    end

    test "leave_in_jira/4 refuses an empty reason", ctx do
      for reason <- ["", "   \n\t", nil] do
        assert Imports.leave_in_jira(ctx.admin_scope, ctx.run, "STRA-1", reason) ==
                 {:error, :reason_required}
      end

      assert left(ctx.run) == %{}
    end

    test "accepts a reason at the length limit and refuses one past it", ctx do
      max = Paths.reason_max()
      too_long = String.duplicate("é", max + 1)

      assert Imports.leave_in_jira(ctx.admin_scope, ctx.run, "STRA-1", too_long) ==
               {:error, :reason_too_long}

      assert left(ctx.run) == %{}

      at_limit = String.duplicate("é", max)
      assert {:ok, _run} = Imports.leave_in_jira(ctx.admin_scope, ctx.run, "STRA-1", at_limit)
      assert left(ctx.run)["STRA-1"]["reason"] == at_limit
    end

    test "leave_in_jira/4 refuses a member", ctx do
      assert Imports.leave_in_jira(ctx.member_scope, ctx.run, "STRA-1", "Stale") ==
               {:error, :forbidden}

      assert left(ctx.run) == %{}
      assert [refused] = AuditLog.list_events([action: "import_action_refused"], order: :asc)
      assert refused.metadata["action"] == "choose_paths"
      assert refused.metadata["run_id"] == ctx.run.id
    end

    test "re-reads the role, so a demoted org-admin is refused", ctx do
      demote(ctx)

      assert Imports.leave_in_jira(ctx.admin_scope, ctx.run, "STRA-1", "Stale") ==
               {:error, :forbidden}

      assert left(ctx.run) == %{}
    end

    test "refuses a run that is not fetched", ctx do
      for status <- [:draft, :fetching, :importing, :imported, :cancelled] do
        run = with_status(ctx.run, status)

        assert Imports.leave_in_jira(ctx.admin_scope, run, "STRA-1", "Stale") ==
                 {:error, :not_fetched}
      end

      assert left(ctx.run) == %{}
    end

    test "refuses a run that moved on after the caller loaded it", ctx do
      with_status(ctx.run, :importing)

      assert Imports.leave_in_jira(ctx.admin_scope, ctx.run, "STRA-1", "Stale") ==
               {:error, :not_fetched}
    end

    test "refuses a row that is not in the split or has nothing to rewrite", ctx do
      for group <- ["STRA-20", "STRA-99", "no_epic:OTHER", "STRA-2"] do
        assert Imports.leave_in_jira(ctx.admin_scope, ctx.run, group, "Stale") ==
                 {:error, :unknown_group}
      end

      assert left(ctx.run) == %{}
    end

    test "refuses a run in an archived workspace", ctx do
      ctx.workspace
      |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second))
      |> Repo.update!()

      assert {:error, reason} = Imports.leave_in_jira(ctx.admin_scope, ctx.run, "STRA-1", "x")
      assert reason in [:workspace_archived, :workspace_unreachable]
      assert left(ctx.run) == %{}
    end

    test "two choices made at once on different rows are both kept", ctx do
      [{"STRA-1", "One"}, {"STRA-10", "Two"}]
      |> Enum.map(fn {group, reason} ->
        Task.async(fn -> Imports.leave_in_jira(ctx.admin_scope, ctx.run, group, reason) end)
      end)
      |> Task.await_many()
      |> Enum.each(&assert {:ok, _run} = &1)

      assert %{"STRA-1" => %{"reason" => "One"}, "STRA-10" => %{"reason" => "Two"}} =
               left(ctx.run)
    end
  end

  test "the run's other open pages are told of each choice, and of nothing refused", ctx do
    :ok = Imports.subscribe_run(ctx.admin_page_scope, ctx.run.id)
    id = ctx.run.id

    {:ok, _run} = Imports.leave_in_jira(ctx.admin_scope, ctx.run, "STRA-1", "One")
    assert_receive {:import_run_updated, %{id: ^id}}

    {:ok, _run} = Imports.undo_leave(ctx.admin_scope, ctx.run, "STRA-1")
    assert_receive {:import_run_updated, %{id: ^id}}

    {:error, :unknown_group} = Imports.leave_in_jira(ctx.admin_scope, ctx.run, "STRA-20", "One")
    {:error, :forbidden} = Imports.undo_leave(ctx.member_scope, ctx.run, "STRA-1")
    refute_receive {:import_run_updated, _}, 50
  end

  describe "undo_leave/3" do
    test "puts a row back and keeps the others", ctx do
      {:ok, _run} = Imports.leave_in_jira(ctx.admin_scope, ctx.run, "STRA-1", "One")
      {:ok, _run} = Imports.leave_in_jira(ctx.admin_scope, ctx.run, "STRA-10", "Two")

      assert {:ok, run} = Imports.undo_leave(ctx.admin_scope, ctx.run, "STRA-1")
      assert Map.keys(run.options["left_in_jira"]) == ["STRA-10"]
      assert run.options["one_board"] == true
    end

    test "putting back a row that is not left changes nothing", ctx do
      assert {:ok, run} = Imports.undo_leave(ctx.admin_scope, ctx.run, "STRA-1")
      assert run.options == %{"one_board" => true}
    end

    test "refuses a member and a run that is not fetched", ctx do
      {:ok, _run} = Imports.leave_in_jira(ctx.admin_scope, ctx.run, "STRA-1", "One")

      assert Imports.undo_leave(ctx.member_scope, ctx.run, "STRA-1") == {:error, :forbidden}

      importing = with_status(ctx.run, :importing)
      assert Imports.undo_leave(ctx.admin_scope, importing, "STRA-1") == {:error, :not_fetched}

      assert ctx.run |> left() |> Map.keys() == ["STRA-1"]
    end
  end

  describe "split_rows/2" do
    test "gives list_paths/2's rows, with the imported keys and no names", ctx do
      {:ok, _run} = Imports.leave_in_jira(ctx.admin_scope, ctx.run, "STRA-1", "Later")
      run = Repo.reload!(ctx.run)

      rows = Paths.split_rows(run, Staging.split_items(run))
      {:ok, %{rows: listed}} = Imports.list_paths(ctx.admin_page_scope, run.id)

      assert Enum.map(rows, &Map.delete(&1, :left_in_jira)) ==
               Enum.map(listed, &Map.delete(&1, :left_in_jira))

      assert %{reason: "Later", by_id: by_id, by_name: nil} = hd(rows).left_in_jira
      assert by_id == ctx.admin.id
      assert hd(listed).left_in_jira.by_name == "Ana Admin"

      entries = Split.split(run, Staging.split_items(run))
      assert Enum.map(rows, & &1.import) == Enum.map(entries, & &1.import)
    end

    test "a row with nothing left to rewrite is not left in Jira", ctx do
      choice = %{"reason" => "Later", "by_id" => ctx.admin.id, "at" => "2026-12-13T10:00:00Z"}
      left = %{"STRA-10" => choice, "STRA-20" => choice}
      run = %{ctx.run | options: %{"left_in_jira" => left}}

      rows = run |> Paths.split_rows(Staging.split_items(run)) |> Map.new(&{&1.id, &1})
      assert rows["STRA-10"].left_in_jira.reason == "Later"
      assert rows["STRA-20"].left_in_jira == nil
    end
  end

  describe "left_choices/1" do
    test "reads each row left in Jira from the run's options", ctx do
      {:ok, _run} = Imports.leave_in_jira(ctx.admin_scope, ctx.run, "STRA-1", "Later")
      run = Repo.reload!(ctx.run)

      assert %{"STRA-1" => %{reason: "Later", by_id: by_id, at: %DateTime{}}} =
               Paths.left_choices(run)

      assert by_id == ctx.admin.id
    end

    test "is empty with no choice, and skips a choice with no reason", %{run: %Run{} = run} do
      assert Paths.left_choices(run) == %{}

      left = %{"STRA-1" => %{"by_id" => 1}, "STRA-2" => %{"reason" => 5, "by_id" => 1}}
      assert Paths.left_choices(%{run | options: %{"left_in_jira" => left}}) == %{}
    end
  end

  describe "put_back/2" do
    test "drops the rows' choices and keeps every other option" do
      left = %{"STRA-1" => %{"reason" => "Later"}, "STRA-2" => %{"reason" => "Never"}}
      options = %{"left_in_jira" => left, "link_only" => true}

      assert Paths.put_back(options, ["STRA-1", "STRA-9"]) ==
               %{options | "left_in_jira" => Map.delete(left, "STRA-1")}

      assert Paths.put_back(options, []) == options
      assert Paths.put_back(%{}, ["STRA-1"]) == %{}
    end
  end

  describe "read_choice/1" do
    test "reads who and when, each nil when it is not what is stored" do
      stored = %{"by_id" => 7, "at" => "2026-12-27T10:00:00Z", "reason" => "Later"}
      assert Paths.read_choice(stored) == %{by_id: 7, at: ~U[2026-12-27 10:00:00Z]}

      for odd <- [%{}, %{"by_id" => "7", "at" => "soon"}, %{"by_id" => nil, "at" => 5}],
          do: assert(Paths.read_choice(odd) == %{by_id: nil, at: nil})
    end
  end

  describe "user_names/1" do
    test "names each user by name, and ignores ids that are not users", ctx do
      assert Paths.user_names([ctx.admin.id, ctx.admin.id, nil, "x", -1]) ==
               %{ctx.admin.id => "Ana Admin"}

      assert Paths.user_names([]) == %{}
    end
  end

  describe "group_id/1" do
    test "is the epic key, or the project's no-epic id" do
      assert Paths.group_id(%{epic_key: "STRA-1", project: "STRA"}) == "STRA-1"
      assert Paths.group_id(%{epic_key: nil, project: "STRA"}) == "no_epic:STRA"
    end
  end
end
