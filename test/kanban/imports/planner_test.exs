defmodule Kanban.Imports.PlannerTest do
  # preview/2 reads feature flags, which are global state.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Item
  alias Kanban.Imports.Planner
  alias Kanban.Imports.Run
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.Staging
  alias Kanban.Organizations

  @created ~U[2026-10-01 09:00:00Z]
  @resolved ~U[2026-11-02 10:00:00Z]

  @todo %{id: "1", name: "To Do", category: :todo}
  @doing %{id: "3", name: "In Progress", category: :in_progress}
  @review %{id: "4", name: "In Review", category: :review}
  @done %{id: "5", name: "Done", category: :done}

  @left %{"reason" => "Ops plans in Jira", "by_id" => 1, "at" => "2026-12-13T10:00:00Z"}

  # A credential-shaped value, built at run time so no literal token is in
  # the source.
  defp token, do: "ghp_" <> String.duplicate("a", 20)

  defp item(key, overrides) do
    [project, _number] = String.split(key, "-")

    struct!(
      %Item{
        external_id: "id-" <> key,
        external_key: key,
        container_ref: project,
        kind: :issue,
        source_type: "Story",
        title: "Issue #{key}",
        status: @todo,
        priority: %{id: nil, name: nil, rank: 0},
        created_at: @created
      },
      overrides
    )
  end

  defp epic(key, status, overrides \\ []),
    do: item(key, [kind: :epic, source_type: "Epic", status: status] ++ overrides)

  defp under(parent_key, kind \\ :epic),
    do: [
      parent_external_id: "id-" <> parent_key,
      parent_external_key: parent_key,
      parent_kind: kind
    ]

  defp blocks(key),
    do: %{type: :blocks, direction: :outward, external_id: "id-" <> key, external_key: key}

  # Two projects. STRA: an epic of only not-started work (rewritten), a
  # started epic with a started story, its not-started sub-task (imported
  # with the story) and a not-started bug (rewritten), a done epic with a
  # done bug, and a story in review with no epic. OPS: an epic left in
  # Jira, and a started story with no epic.
  defp fixture_items, do: rewritten_items() ++ started_items() ++ ops_items()

  defp rewritten_items do
    [
      epic("STRA-1", @todo),
      item("STRA-2", under("STRA-1")),
      item("STRA-3", under("STRA-1"))
    ]
  end

  defp started_items do
    [
      epic("STRA-10", @doing),
      item("STRA-11", [status: @doing, links: [blocks("STRA-12")]] ++ under("STRA-10")),
      item("STRA-12", [source_type: "Bug"] ++ under("STRA-10")),
      item("STRA-13", [kind: :subtask, source_type: "Sub-task"] ++ under("STRA-11", :issue)),
      epic("STRA-20", @done, resolved_at: @resolved),
      item(
        "STRA-21",
        [source_type: "Bug", status: @done, resolved_at: @resolved] ++ under("STRA-20")
      ),
      item("STRA-30", status: @review, links: [blocks("OPS-3")])
    ]
  end

  defp ops_items do
    [
      epic("OPS-1", @todo),
      item("OPS-2", under("OPS-1")),
      item("OPS-3", status: @doing)
    ]
  end

  defp run(overrides \\ []) do
    struct!(
      %Run{id: 1, status: :fetched, options: %{"left_in_jira" => %{"OPS-1" => @left}}},
      overrides
    )
  end

  defp staged(run, items),
    do: Enum.map(items, &struct!(StagedItem, Map.put(Staging.item_row(&1), :run_id, run.id)))

  defp plan(run, items), do: Planner.plan(run, staged(run, items))

  defp board(plan, project), do: Enum.find(plan.boards, &(&1.project == project))

  defp replace(items, key, fun),
    do: Enum.map(items, &if(&1.external_key == key, do: fun.(&1), else: &1))

  test "imported_items/2 gives the items Import writes directly, and none that is rewritten" do
    items = Planner.imported_items(run(), staged(run(), fixture_items()))

    assert items |> Enum.map(& &1.external_key) |> Enum.sort() ==
             ~w(OPS-3 STRA-10 STRA-11 STRA-13 STRA-20 STRA-21 STRA-30)
  end

  describe "plan/2" do
    test "plan/2 counts the fixture run" do
      plan = plan(run(), fixture_items())

      assert Enum.map(plan.boards, & &1.project) == ["OPS", "STRA"]
      assert plan.blocking_errors == []
      refute plan.blocking?
      assert plan.importable?

      stra = board(plan, "STRA")
      assert stra.tasks == 4
      assert stra.by_column == %{"Backlog" => 1, "Doing" => 1, "Review" => 1, "Done" => 1}
      assert stra.by_type == %{work: 3, defect: 1}
      assert stra.goals == 2

      assert [%{blocker_key: "STRA-11", blocked_key: "STRA-12", reason: :not_imported}] =
               stra.dropped_links

      # Not STRA-13, a not-started sub-task Import writes with its story.
      assert Enum.map(stra.rewrite, &{&1.id, &1.issues}) == [{"STRA-1", 2}, {"STRA-10", 1}]
      assert stra.left_in_jira == []
      assert stra.credential_warnings == []
      assert stra.blocking_errors == []
      refute stra.empty?

      ops = board(plan, "OPS")
      assert ops.tasks == 1
      assert ops.by_column == %{"Backlog" => 0, "Doing" => 1, "Review" => 0, "Done" => 0}
      assert ops.by_type == %{work: 1, defect: 0}
      assert ops.goals == 0

      assert [%{blocker_key: "STRA-30", blocked_key: "OPS-3", reason: :other_board}] =
               ops.dropped_links

      assert ops.rewrite == []

      assert ops.left_in_jira == [
               %{id: "OPS-1", epic_key: "OPS-1", project: "OPS", issues: 1}
             ]

      refute ops.empty?
    end

    test "A blocking error disables Import" do
      # A done issue with no resolution, update or creation time has no
      # completed_at, which the task changeset requires: even the defaults
      # are refused.
      broken = item("STRA-40", status: @done, created_at: nil)

      plan = plan(run(), fixture_items() ++ [broken])

      assert board(plan, "STRA").blocking_errors == [
               %{code: :invalid, project: "STRA", key: "STRA-40", field: "completed_at"}
             ]

      assert plan.blocking?
      refute plan.importable?

      # One step back from the boundary: without it Import is enabled.
      assert plan(run(), fixture_items()).importable?
    end

    test "a staged issue that cannot be read back blocks Import" do
      run = run()

      unreadable = %StagedItem{
        run_id: run.id,
        external_id: "id-STRA-50",
        key: "STRA-50",
        status_category: "in_progress",
        data: %{"kind" => "issue"}
      }

      plan = Planner.plan(run, staged(run, fixture_items()) ++ [unreadable])

      assert plan.blocking_errors == [
               %{code: :undecodable, project: nil, key: "STRA-50", field: nil}
             ]

      refute plan.importable?
    end

    test "a run that is not fetched cannot be imported, though nothing blocks" do
      plan = plan(run(status: :importing), fixture_items())

      refute plan.blocking?
      refute plan.importable?
    end

    test "A credential-shaped description gives a warning without the value" do
      items =
        replace(fixture_items(), "STRA-11", &%{&1 | body: "deploy with #{token()} today"})

      plan = plan(run(), items)

      assert board(plan, "STRA").credential_warnings == [
               %{key: "STRA-11", field: :description, name: nil}
             ]

      refute inspect(plan) =~ token()
      # A warning, not a blocking error.
      assert plan.importable?
    end

    test "credential-shaped text in an issue to rewrite is warned about apart" do
      file = %{
        external_id: "1",
        url: "https://jira.example/1",
        size: 3,
        mime_type: "text/plain",
        restricted?: false,
        filename: token()
      }

      items =
        fixture_items()
        |> replace("STRA-12", &%{&1 | attachments: [file]})
        |> replace("STRA-3", &%{&1 | labels: [token()], title: "Use #{token()}"})
        |> replace("STRA-2", &%{&1 | body: "token #{token()}"})

      plan = plan(run(), items)

      assert Enum.all?(plan.boards, &(&1.credential_warnings == []))

      assert board(plan, "STRA").held_out == [
               %{key: "STRA-2", field: :description, name: nil},
               %{key: "STRA-3", field: :title, name: nil},
               %{key: "STRA-3", field: :labels, name: nil},
               %{key: "STRA-12", field: :other, name: nil}
             ]

      refute inspect(plan) =~ token()
      # A warning, not a blocking error.
      assert plan.importable?
    end

    test "an issue no agent would be sent anyway is not warned about" do
      secret = &%{&1 | body: "token #{token()}"}

      items =
        fixture_items()
        # Left in Jira, restricted, and imported directly.
        |> replace("OPS-2", secret)
        |> replace("STRA-2", &%{secret.(&1) | restricted?: true})
        |> replace("STRA-11", secret)

      assert Enum.all?(plan(run(), items).boards, &(&1.held_out == []))
    end

    test "a restricted issue is neither counted nor warned about until the agent may have it" do
      secret = &%{&1 | restricted?: true, body: "token #{token()}"}
      items = replace(fixture_items(), "STRA-2", secret)
      plain = plan(run(), fixture_items())

      held = plan(run(), items)
      assert board(held, "STRA").restricted_held == ["STRA-2"]
      assert board(held, "STRA").held_out == []
      assert board(held, "OPS").restricted_held == []

      allowed = %{
        "left_in_jira" => %{"OPS-1" => @left},
        "restricted_rewrite" => %{"by_id" => 1, "keys" => ["STRA-2"]}
      }

      sent = plan(run(scope: %{"restricted" => true}, options: allowed), items)
      assert board(sent, "STRA").restricted_held == []
      assert [%{key: "STRA-2", field: :description}] = board(sent, "STRA").held_out
      assert board(sent, "STRA").rewrite == board(plain, "STRA").rewrite
      refute board(held, "STRA").rewrite == board(plain, "STRA").rewrite
    end

    test "a run with only restricted issues that have not started has nothing to import" do
      plan = plan(run(options: %{}), [item("STRA-1", restricted?: true)])

      assert [%{empty?: true, restricted_held: ["STRA-1"]}] = plan.boards
      assert [%{code: :nothing_to_import}] = plan.blocking_errors
    end

    test "a run where every epic is left in Jira has nothing to import" do
      left = %{"STRA-1" => @left, "OPS-1" => @left}

      items = [
        epic("STRA-1", @todo),
        item("STRA-2", under("STRA-1")),
        epic("OPS-1", @todo),
        item("OPS-2", under("OPS-1"))
      ]

      plan = plan(run(options: %{"left_in_jira" => left}), items)

      assert Enum.all?(plan.boards, & &1.empty?)

      assert Enum.map(plan.boards, &Enum.map(&1.left_in_jira, fn g -> g.id end)) == [
               ["OPS-1"],
               ["STRA-1"]
             ]

      assert plan.blocking_errors == [
               %{code: :nothing_to_import, project: nil, key: nil, field: nil}
             ]

      refute plan.importable?
    end

    test "a goal is counted on the board holding most of its children" do
      items = [
        epic("STRA-50", @doing),
        item("STRA-51", [status: @doing] ++ under("STRA-50")),
        item("OPS-60", [status: @doing] ++ under("STRA-50")),
        item("OPS-61", [status: @doing] ++ under("STRA-50"))
      ]

      plan = plan(run(options: %{}), items)

      assert {board(plan, "STRA").goals, board(plan, "STRA").tasks} == {0, 1}
      assert {board(plan, "OPS").goals, board(plan, "OPS").tasks} == {1, 2}
    end

    test "a run with nothing staged has nothing to import" do
      plan = plan(run(), [])

      assert plan.boards == []
      assert [%{code: :nothing_to_import}] = plan.blocking_errors
      refute plan.importable?
    end
  end

  describe "board_of/1" do
    test "is the item's project" do
      assert "STRA-1" |> item(container_ref: "ROOT") |> Planner.board_of() == "ROOT"
    end

    test "falls back to the key's project when the project is missing" do
      assert "STRA-1" |> item(container_ref: nil) |> Planner.board_of() == "STRA"
      assert "STRA-1" |> item(container_ref: "") |> Planner.board_of() == "STRA"
    end
  end

  describe "map_run/2" do
    test "maps only the issues imported directly, with what plan/2 counts" do
      run = run()
      mapped = Planner.map_run(run, staged(run, fixture_items()))

      keys = Enum.map(mapped.items, & &1.external_key)
      assert keys == ~w(STRA-10 STRA-11 STRA-13 STRA-20 STRA-21 STRA-30 OPS-3)
      assert Enum.map(mapped.results, & &1.external_key) == keys
      assert mapped.undecodable == []
      assert Enum.map(mapped.rows, & &1.project) |> Enum.uniq() |> Enum.sort() == ["OPS", "STRA"]

      # STRA-11 blocks a STRA issue that is rewritten, so the link is
      # dropped; STRA-30's link to OPS crosses boards.
      assert mapped.dependencies.dependencies == %{}
      assert Enum.any?(mapped.dependencies.dropped, &(&1.reason == :other_board))
      assert mapped.goal_boards == %{"id-STRA-10" => "STRA", "id-STRA-20" => "STRA"}
    end

    test "keeps the rewritten parents of imported sub-tasks, to find their goal" do
      items = [
        epic("STRA-1", @todo),
        item("STRA-2", under("STRA-1")),
        item("STRA-3", under("STRA-1")),
        item(
          "OPS-1",
          [kind: :subtask, status: @done, resolved_at: @resolved] ++ under("STRA-2", :issue)
        )
      ]

      run = run()
      staged = staged(run, items)
      mapped = Planner.map_run(run, staged)

      assert Enum.map(mapped.items, & &1.external_key) == ~w(STRA-1 OPS-1)
      # STRA-3 has no imported sub-task, so nothing needs it.
      assert Enum.map(mapped.parents, & &1.external_key) == ["STRA-2"]
      assert mapped.goal_boards == %{"id-STRA-1" => "OPS"}

      # A rewritten story that cannot be decoded blocks no import.
      broken = Enum.map(staged, &if(&1.key == "STRA-2", do: %{&1 | data: %{}}, else: &1))
      mapped = Planner.map_run(run, broken)
      assert {mapped.parents, mapped.undecodable, mapped.goal_boards} == {[], [], %{}}
    end

    # STRA-1, a cancelled epic, over the won't-do story STRA-2, which blocks the
    # started story STRA-3; and STRA-4, a done story with no epic.
    defp closed_items do
      done = [status: @done, resolved_at: @resolved]

      [
        epic("STRA-1", @done, resolution: "Cancelled", resolved_at: @resolved),
        item(
          "STRA-2",
          [resolution: "Won't Do", links: [blocks("STRA-3")]] ++ done ++ under("STRA-1")
        ),
        item("STRA-3", status: @doing),
        item("STRA-4", done)
      ]
    end

    defp run_of(closed_work) do
      run(
        scope: %{"projects" => ["STRA"], "epics" => [], "closed_work" => closed_work},
        options: %{}
      )
    end

    test "a run of all done work archives what was closed without being done" do
      run = run_of("all")
      mapped = Planner.map_run(run, staged(run, closed_items()))

      assert Enum.map(mapped.items, & &1.external_key) == ~w(STRA-1 STRA-2 STRA-3 STRA-4)

      assert Enum.map(mapped.results, &(&1.archive && &1.archive.reason)) ==
               [:cancelled, :wontdo, nil, nil]

      assert mapped.dependencies.dependencies == %{"id-STRA-3" => ["id-STRA-2"]}
      assert mapped.goal_boards == %{"id-STRA-1" => "STRA"}

      # Archived tasks are written in Done, so the preview counts them there.
      # It says how many the board will not show: a goal and a task.
      assert %{by_column: %{"Done" => 2}, goals: 1, archived: 2} =
               board(plan(run, closed_items()), "STRA")
    end

    test "archived children on another board do not take a goal from its live work" do
      cancelled = [status: @done, resolution: "Cancelled", resolved_at: @resolved]

      items = [
        epic("STRA-1", @doing),
        item("STRA-2", [status: @doing] ++ under("STRA-1")),
        item("OPS-3", cancelled ++ under("STRA-1")),
        item("OPS-4", cancelled ++ under("STRA-1")),
        # An epic that duplicates it is on the goal's board, STRA, so it is
        # archived as its duplicate.
        epic("STRA-5", @done,
          resolution: "Duplicate",
          resolved_at: @resolved,
          links: [%{blocks("STRA-1") | type: :duplicates}]
        )
      ]

      run = run_of("all")
      mapped = Planner.map_run(run, staged(run, items))

      assert mapped.goal_boards == %{"id-STRA-1" => "STRA"}
      assert %{archive: %{reason: :duplicate}} = List.last(mapped.results)
    end

    test "any other run leaves it out, and the preview does not count it" do
      for closed_work <- ["recent", "none"] do
        run = run_of(closed_work)
        mapped = Planner.map_run(run, staged(run, closed_items()))

        assert Enum.map(mapped.items, & &1.external_key) == ~w(STRA-3 STRA-4)
        assert Enum.map(mapped.results, & &1.external_key) == ~w(STRA-3 STRA-4)
        assert Enum.map(mapped.parents, & &1.external_key) == ~w(STRA-1 STRA-2)
        assert Enum.all?(mapped.results, &is_nil(&1.archive))
        assert mapped.dependencies.dependencies == %{}

        assert %{by_column: %{"Done" => 1}, goals: 0} =
                 board(plan(run, closed_items()), "STRA")
      end
    end

    test "a To Do epic whose only child is cancelled is previewed as a rewrite, not a goal" do
      cancelled = [status: @done, resolution: "Cancelled", resolved_at: @resolved]
      items = [epic("STRA-1", @todo), item("STRA-2", cancelled ++ under("STRA-1"))]

      for {closed_work, tasks} <- [{"recent", 0}, {"none", 0}, {"all", 1}] do
        run = run_of(closed_work)

        assert [%{id: "STRA-1", path: :rewrite, leavable?: true}] =
                 Planner.map_run(run, staged(run, items)).rows

        assert %{goals: 0, tasks: ^tasks, rewrite: [%{id: "STRA-1"}], empty?: false} =
                 board(plan(run, items), "STRA")
      end
    end

    test "a sub-task of a story left out still finds its epic" do
      items = [
        epic("STRA-1", @doing),
        item("STRA-2", [status: @done, resolution: "Won't Do"] ++ under("STRA-1")),
        item("STRA-3", [kind: :subtask, status: @doing] ++ under("STRA-2", :issue))
      ]

      run = run_of("recent")
      mapped = Planner.map_run(run, staged(run, items))

      assert Enum.map(mapped.items, & &1.external_key) == ~w(STRA-1 STRA-3)
      assert mapped.goal_boards == %{"id-STRA-1" => "STRA"}
    end

    test "reports an issue it cannot decode" do
      run = run()
      [bad | _] = staged = staged(run, started_items())
      staged = [%{bad | data: %{"kind" => "issue"}} | tl(staged)]

      assert [%{code: :undecodable, key: "STRA-10"}] = Planner.map_run(run, staged).undecodable
    end
  end

  describe "placed_board/2" do
    test "a goal goes where its children place it, anything else on its own board" do
      epic = epic("STRA-10", @doing)
      story = item("STRA-11", [])

      assert Planner.placed_board(epic, %{"id-STRA-10" => "OPS"}) == "OPS"
      assert Planner.placed_board(epic, %{}) == "STRA"
      assert Planner.placed_board(story, %{"id-STRA-10" => "OPS"}) == "STRA"
    end
  end

  describe "preview/2" do
    setup do
      organization = organization_fixture()
      admin = user_fixture()
      organization_member_fixture(organization, admin, :org_admin)
      member = user_fixture()
      organization_member_fixture(organization, member, :member)
      workspace = org_workspace_fixture(organization, name: "Platform")
      workspace_member_fixture(workspace, member, :member)

      for user <- [admin, member], do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

      run =
        run_fixture(workspace, %{
          status: :fetched,
          connection_id: connection_fixture(workspace, admin).id,
          created_by_id: admin.id,
          scope: %{"projects" => ["STRA", "OPS"], "epics" => []},
          options: %{"left_in_jira" => %{"OPS-1" => @left}}
        })

      stage_full_items(run, fixture_items())

      %{
        run: run,
        admin_scope: page_scope(admin, workspace),
        member_scope: page_scope(member, workspace)
      }
    end

    test "builds the plan from staging", ctx do
      assert {:ok, %{run: %Run{id: id}, plan: plan}} =
               Imports.preview(ctx.admin_scope, ctx.run.id)

      assert id == ctx.run.id
      assert plan == Planner.plan(ctx.run, Staging.plan_items(ctx.run))
      assert board(plan, "STRA").tasks == 4
      assert plan.importable?
    end

    test "gives the Jira site of the run's own connection, and nil without one", ctx do
      assert {:ok, %{source_site: "https://acme.atlassian.net"}} =
               Imports.preview(ctx.admin_scope, ctx.run.id)

      # A connection of another workspace is never read.
      other = connection_fixture(org_workspace_fixture(organization_fixture()), user_fixture())
      ctx.run |> Ecto.Changeset.change(connection_id: other.id) |> Kanban.Repo.update!()
      assert {:ok, %{source_site: nil}} = Imports.preview(ctx.admin_scope, ctx.run.id)

      ctx.run
      |> Ecto.Changeset.change()
      |> Ecto.Changeset.force_change(:connection_id, nil)
      |> Kanban.Repo.update!()

      assert {:ok, %{source_site: nil, plan: plan}} =
               Imports.preview(ctx.admin_scope, ctx.run.id)

      assert board(plan, "STRA").samples != []
    end

    test "the preview and the Rewrite or import page show the same epics", ctx do
      {:ok, %{plan: plan}} = Imports.preview(ctx.admin_scope, ctx.run.id)
      {:ok, %{rows: rows}} = Imports.list_paths(ctx.admin_scope, ctx.run.id)

      planned_rewrite = for b <- plan.boards, g <- b.rewrite, do: {g.id, g.issues}
      planned_left = for b <- plan.boards, g <- b.left_in_jira, do: {g.id, g.issues}

      issues = &(&1.rewrite |> List.delete(&1.epic_key) |> length())
      paths_rewrite = for r <- rows, r.leavable?, is_nil(r.left_in_jira), do: {r.id, issues.(r)}
      paths_left = for r <- rows, r.left_in_jira, do: {r.id, issues.(r)}

      assert Enum.sort(planned_rewrite) == Enum.sort(paths_rewrite)
      assert Enum.sort(planned_left) == Enum.sort(paths_left)
      assert planned_left == [{"OPS-1", 1}]
    end

    test "is not found for a member or a missing run", ctx do
      assert Imports.preview(ctx.member_scope, ctx.run.id) == {:error, :not_found}
      assert Imports.preview(ctx.admin_scope, -1) == {:error, :not_found}
    end
  end

  defp page_scope(user, workspace) do
    user
    |> Scope.for_user()
    |> Scope.put_organization_membership(Organizations.get_membership(user))
    |> Scope.put_workspace(workspace)
  end
end
