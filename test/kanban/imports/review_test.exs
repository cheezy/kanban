defmodule Kanban.Imports.ReviewTest do
  # Feature flags are global state.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  import Ecto.Query, only: [where: 3]

  alias Kanban.Accounts.Scope
  alias Kanban.ApiTokens
  alias Kanban.AuditLog
  alias Kanban.Boards.Board
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Paths
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Review.View
  alias Kanban.Imports.RewriteApi
  alias Kanban.Imports.RewriteDrafts
  alias Kanban.Imports.Workers.TaskFileWorker
  alias Kanban.Organizations

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    other_admin = user_fixture()
    organization_member_fixture(organization, other_admin, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace = org_workspace_fixture(organization)
    workspace_member_fixture(workspace, member, :member)

    for user <- [admin, other_admin, member],
        do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    run = run_fixture(workspace, %{status: :imported, created_by_id: admin.id})
    board = board_fixture(admin, %{name: "PAY (from Jira)"})
    rewrite = drafted_rewrite_fixture(run, board)

    ctx = %{
      admin: admin,
      other_admin: other_admin,
      member: member,
      workspace: workspace,
      run: run,
      board: board,
      rewrite: rewrite
    }

    Map.merge(ctx, %{
      scope: page_scope(ctx, admin),
      other_scope: page_scope(ctx, other_admin),
      member_scope: page_scope(ctx, member)
    })
  end

  defp page_scope(ctx, user) do
    user
    |> Scope.for_user()
    |> Scope.put_organization_membership(Organizations.get_membership(user))
    |> Scope.put_workspace(ctx.workspace)
  end

  defp demote(ctx) do
    ctx.admin
    |> Organizations.get_membership()
    |> Ecto.Changeset.change(role: :member)
    |> Repo.update!()

    workspace_member_fixture(ctx.workspace, ctx.admin, :member)
  end

  # The rewrite as the page loaded it.
  defp seen(ctx, scope \\ nil) do
    {:ok, page} = Imports.rewrite_page(scope || ctx.scope, ctx.run.id, ctx.rewrite.id)
    page.rewrite
  end

  defp review(ctx), do: View.review(Repo.reload!(ctx.rewrite).coverage)

  defp redraft(ctx) do
    rewrite = Repo.reload!(ctx.rewrite)

    {:ok, _redrafted} =
      Queries.transition_rewrite(rewrite, :drafted,
        draft: rewrite.draft,
        draft_sha256: "sha-redraft",
        coverage: Map.delete(rewrite.coverage, "review")
      )
  end

  describe "rewrite_page/3" do
    test "builds the cards, fields, issues, coverage, findings and assignees", ctx do
      assert {:ok, page} = Imports.rewrite_page(ctx.scope, ctx.run.id, ctx.rewrite.id)

      assert page.status == :drafted
      assert page.rewrite.draft_sha256 == ctx.rewrite.draft_sha256
      assert page.rewrite.run.id == ctx.run.id
      assert page.rewrite.draft == nil
      assert page.goal.task["title"] == "Payments"
      assert [task0, task1] = page.tasks

      names = Enum.map(task0.fields, &elem(&1, 0))

      for name <- ~w(description acceptance_criteria verification_steps testing_strategy
                     key_files patterns_to_follow pitfalls complexity type priority),
          do: assert(name in names)

      refute "title" in names
      assert {"description", full} = List.keyfind(task0.fields, "description", 0)
      assert String.length(full) == 1550
      assert task0.aimed?
      refute task1.aimed?
      assert Enum.map(task1.covers, & &1["key"]) == ["PAY-1", "PAY-2"]

      assert Enum.map(page.issues, & &1.key) == ["PAY-1", "PAY-2", "PAY-3"]
      [pay1, pay2, pay3] = page.issues
      assert pay1.citing == [0, 1]
      assert pay1.assignee == "Ana Lima"
      assert Enum.any?(pay1.description, &(&1["text"] =~ "<script>"))
      assert [%{"paragraphs" => [%{"text" => "Use the new gateway."}]}] = pay1.comments
      assert pay2.citing == [1]
      assert pay3.citing == []
      assert pay3.uncovered?

      assert "PAY-3" in page.coverage.uncovered["keys"]
      assert page.findings.independent == false
      assert [%{"kind" => "instruction_aimed_at_agent"}] = page.findings.items

      assert Enum.map(page.assignees, & &1.name) == ["Ana Lima", "Ben Ito", nil]
      assert page.not_started == ["PAY-1", "PAY-2", "PAY-3"]
      assert page.ticked == 0
    end

    test "is not_found for a member, another run's rewrite or an unknown id", ctx do
      assert Imports.rewrite_page(ctx.member_scope, ctx.run.id, ctx.rewrite.id) ==
               {:error, :not_found}

      other_run = run_fixture(ctx.workspace, %{status: :imported, created_by_id: ctx.admin.id})
      assert Imports.rewrite_page(ctx.scope, other_run.id, ctx.rewrite.id) == {:error, :not_found}

      assert Imports.rewrite_page(ctx.scope, ctx.run.id, ctx.rewrite.id + 1_000) ==
               {:error, :not_found}
    end

    test "shows a pending rewrite with no draft as having no tasks", ctx do
      pending = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})
      assert {:ok, page} = Imports.rewrite_page(ctx.scope, ctx.run.id, pending.id)
      assert page.tasks == []
      assert page.goal == nil
      assert page.findings == nil
    end

    test "keeps findings of another shape as raw JSON text", ctx do
      rewrite =
        drafted_rewrite_fixture(ctx.run, ctx.board, %{"reviewer_findings" => [%{"note" => "x"}]})

      assert {:ok, page} = Imports.rewrite_page(ctx.scope, ctx.run.id, rewrite.id)
      assert page.findings.items == []
      assert page.findings.raw =~ "\"note\""
    end
  end

  describe "View.uncovered/2" do
    setup do
      report = %{
        "uncovered" => %{"keys" => ["PAY-3"], "ids" => [%{"key" => "PAY-2", "id" => "d:2"}]},
        "covered" => [
          %{
            "key" => "PAY-1",
            "task_indexes" => [0],
            "ids" => [%{"id" => "d:1", "task_indexes" => [0]}]
          },
          %{"key" => "PAY-2", "task_indexes" => [0, 1], "ids" => []}
        ]
      }

      %{report: report}
    end

    test "a key cited only by tasks left out is uncovered again, with its ids", %{report: report} do
      review = %{"ticks" => [], "dropped" => [], "left_out" => [0]}

      assert View.uncovered(report, review) == %{
               "keys" => ["PAY-3", "PAY-1"],
               "ids" => [%{"key" => "PAY-2", "id" => "d:2"}, %{"key" => "PAY-1", "id" => "d:1"}]
             }
    end

    test "a dropped key removes its ids; a dropped id removes only itself", %{report: report} do
      review = %{
        "ticks" => [],
        "left_out" => [],
        "dropped" => [
          %{"key" => "PAY-3", "id" => nil, "reason" => "Later"},
          %{"key" => "PAY-2", "id" => "d:2", "reason" => "Old"}
        ]
      }

      assert View.uncovered(report, review) == %{"keys" => [], "ids" => []}

      key_drop = %{review | "dropped" => [%{"key" => "PAY-2", "id" => nil, "reason" => "x"}]}
      assert View.uncovered(report, key_drop) == %{"keys" => ["PAY-3"], "ids" => []}
    end

    test "a key still cited by a task not left out stays covered", %{report: report} do
      review = %{"ticks" => [], "dropped" => [], "left_out" => [1]}

      assert View.uncovered(report, review) == %{
               "keys" => ["PAY-3"],
               "ids" => [%{"key" => "PAY-2", "id" => "d:2"}]
             }
    end
  end

  describe "View helpers" do
    test "command_line?/1 spots command-shaped text" do
      assert View.command_line?("mix test test/x_test.exs")
      assert View.command_line?("Run this:\n$ curl https://example.com")
      refute View.command_line?("Charge the saved card.")
      refute View.command_line?(nil)
    end

    test "task_fields/1 orders known fields first and keeps unknown keys" do
      task = %{
        "title" => "T",
        "zeta" => "z",
        "pitfalls" => ["p"],
        "description" => "d",
        "why" => ""
      }

      assert View.task_fields(task) == [
               {"description", "d"},
               {"pitfalls", ["p"]},
               {"zeta", "z"}
             ]
    end

    test "review/1 defaults every list" do
      assert View.review(nil) == %{"ticks" => [], "dropped" => [], "left_out" => []}

      assert View.review(%{"review" => %{"ticks" => ["PAY-1"], "left_out" => "x"}}) ==
               %{"ticks" => ["PAY-1"], "dropped" => [], "left_out" => []}
    end
  end

  describe "View.signable?/1" do
    defp signable_view(overrides \\ %{}) do
      Map.merge(
        %{
          status: :drafted,
          issues: [%{key: "PAY-1", ticked?: true}, %{key: "PAY-2", ticked?: true}],
          tasks: [%{index: 0, left_out?: false}, %{index: 1, left_out?: true}],
          coverage: %{uncovered: %{"keys" => [], "ids" => []}}
        },
        overrides
      )
    end

    test "is true once every issue is ticked, nothing is uncovered and a task is kept" do
      assert View.signable?(signable_view())
    end

    test "is false until everything is covered and ticked" do
      unticked = [%{key: "PAY-1", ticked?: true}, %{key: "PAY-2", ticked?: false}]
      uncovered_id = [%{"key" => "PAY-1", "id" => "p"}]

      for overrides <- [
            %{status: :pending},
            %{status: :signed_off},
            %{issues: unticked},
            %{coverage: %{uncovered: %{"keys" => ["PAY-3"], "ids" => []}}},
            %{coverage: %{uncovered: %{"keys" => [], "ids" => uncovered_id}}},
            %{tasks: [%{index: 0, left_out?: true}]},
            %{tasks: []}
          ] do
        view = signable_view(overrides)
        refute View.signable?(view), "signable with #{inspect(overrides)}"
      end

      refute View.signable?(%{})
    end

    test "follows the page: the drafted fixture becomes signable once ticked and dropped", ctx do
      {:ok, page} = Imports.rewrite_page(ctx.scope, ctx.run.id, ctx.rewrite.id)
      refute View.signable?(page)

      for key <- Enum.map(page.issues, & &1.key),
          do: {:ok, _} = Imports.tick(ctx.scope, seen(ctx), key, true)

      {:ok, page} = Imports.rewrite_page(ctx.scope, ctx.run.id, ctx.rewrite.id)
      refute View.signable?(page)

      %{"keys" => keys, "ids" => ids} = page.coverage.uncovered

      targets =
        Enum.map(keys, &{&1, nil}) ++
          for(%{"key" => k, "id" => id} <- ids, k not in keys, do: {k, id})

      for {key, id} <- targets,
          do: {:ok, _} = Imports.mark_dropped(ctx.scope, seen(ctx), key, id, "Not needed")

      {:ok, page} = Imports.rewrite_page(ctx.scope, ctx.run.id, ctx.rewrite.id)
      assert View.signable?(page)
    end
  end

  describe "tick/4" do
    test "tick/4 records a reviewed issue", ctx do
      report = Repo.reload!(ctx.rewrite).coverage["report"]

      assert {:ok, _rewrite} = Imports.tick(ctx.scope, seen(ctx), "PAY-1", true)
      assert review(ctx)["ticks"] == ["PAY-1"]
      assert Repo.reload!(ctx.rewrite).coverage["report"] == report

      assert {:ok, _rewrite} = Imports.tick(ctx.scope, seen(ctx), "PAY-1", false)
      assert review(ctx)["ticks"] == []
    end

    test "two org-admins ticking from the same page both keep their ticks", ctx do
      first = seen(ctx)
      second = seen(ctx, ctx.other_scope)

      assert {:ok, _} = Imports.tick(ctx.scope, first, "PAY-1", true)
      assert {:ok, _} = Imports.tick(ctx.other_scope, second, "PAY-2", true)

      assert Enum.sort(review(ctx)["ticks"]) == ["PAY-1", "PAY-2"]
    end

    test "refuses a key that is not an issue of the bundle", ctx do
      assert Imports.tick(ctx.scope, seen(ctx), "PAY-99", true) == {:error, :unknown_target}
      assert review(ctx)["ticks"] == []
    end

    test "is stale once a new draft arrives, whose marks start empty", ctx do
      page_rewrite = seen(ctx)
      assert {:ok, _} = Imports.tick(ctx.scope, page_rewrite, "PAY-1", true)
      redraft(ctx)

      assert Imports.tick(ctx.scope, page_rewrite, "PAY-2", true) == {:error, :stale}
      assert review(ctx)["ticks"] == []
    end

    test "refuses a member with an import_action_refused row", ctx do
      assert Imports.tick(ctx.member_scope, seen(ctx), "PAY-1", true) ==
               {:error, :forbidden}

      assert review(ctx)["ticks"] == []
      assert [refused] = AuditLog.list_events([action: "import_action_refused"], order: :asc)
      assert refused.metadata["action"] == "sign_off"
      assert refused.metadata["run_id"] == ctx.run.id
    end

    test "re-reads the role, so a demoted org-admin is refused", ctx do
      page_rewrite = seen(ctx)
      demote(ctx)

      assert Imports.tick(ctx.scope, page_rewrite, "PAY-1", true) == {:error, :forbidden}
      assert review(ctx)["ticks"] == []
    end

    test "broadcasts the change on the run's topic once it commits", ctx do
      :ok = Imports.subscribe_run(ctx.scope, ctx.run.id)
      rewrite_id = ctx.rewrite.id

      assert {:ok, _} = Imports.tick(ctx.scope, seen(ctx), "PAY-1", true)
      assert_receive {:import_rewrite_updated, %{id: ^rewrite_id}}
    end
  end

  describe "mark_dropped/5" do
    test "mark_dropped/5 requires a reason", ctx do
      too_long = String.duplicate("a", Paths.reason_max() + 1)

      for {reason, error} <- [
            {nil, :reason_required},
            {"   ", :reason_required},
            {"​", :reason_required},
            {too_long, :reason_too_long},
            {"bad\0text", :invalid_changes}
          ] do
        assert Imports.mark_dropped(ctx.scope, seen(ctx), "PAY-3", nil, reason) == {:error, error}
      end

      assert review(ctx)["dropped"] == []
    end

    test "stores a key or id drop trimmed, and a second drop replaces the reason", ctx do
      [_pay1, pay2 | _rest] = Jason.decode!(Repo.reload!(ctx.rewrite).bundle_json)["items"]
      assert pay2["description"] == []

      assert {:ok, _} = Imports.mark_dropped(ctx.scope, seen(ctx), "PAY-3", nil, "  Later  ")
      assert {:ok, _} = Imports.mark_dropped(ctx.scope, seen(ctx), "PAY-3", nil, "Never")

      assert review(ctx)["dropped"] == [%{"key" => "PAY-3", "id" => nil, "reason" => "Never"}]

      {:ok, page} = Imports.rewrite_page(ctx.scope, ctx.run.id, ctx.rewrite.id)
      refute "PAY-3" in page.coverage.uncovered["keys"]
      assert %{"by" => "person", "key" => "PAY-3"} = List.last(page.coverage.dropped)
    end

    test "accepts a reason of exactly the longest length", ctx do
      longest = String.duplicate("a", Paths.reason_max())

      assert {:ok, _} = Imports.mark_dropped(ctx.scope, seen(ctx), "PAY-3", nil, longest)
      assert [%{"reason" => ^longest}] = review(ctx)["dropped"]
    end

    test "drops a source id of the issue", ctx do
      [pay1 | _rest] = Jason.decode!(Repo.reload!(ctx.rewrite).bundle_json)["items"]
      id = List.last(pay1["description"])["id"]

      assert {:ok, _} = Imports.mark_dropped(ctx.scope, seen(ctx), "PAY-1", id, "Out of scope")

      assert review(ctx)["dropped"] == [
               %{"key" => "PAY-1", "id" => id, "reason" => "Out of scope"}
             ]
    end

    test "refuses a key or id the bundle does not hold", ctx do
      assert Imports.mark_dropped(ctx.scope, seen(ctx), "PAY-99", nil, "x") ==
               {:error, :unknown_target}

      assert Imports.mark_dropped(ctx.scope, seen(ctx), "PAY-1", "d:nope", "x") ==
               {:error, :unknown_target}

      assert review(ctx)["dropped"] == []
    end

    test "refuses a member", ctx do
      assert Imports.mark_dropped(ctx.member_scope, seen(ctx), "PAY-3", nil, "x") ==
               {:error, :forbidden}
    end
  end

  describe "leave_out_task/4" do
    test "leaves a task out and puts it back, without changing the draft", ctx do
      draft = Repo.reload!(ctx.rewrite).draft

      assert {:ok, _} = Imports.leave_out_task(ctx.scope, seen(ctx), 1, true)
      assert review(ctx)["left_out"] == [1]
      assert Repo.reload!(ctx.rewrite).draft == draft

      {:ok, page} = Imports.rewrite_page(ctx.scope, ctx.run.id, ctx.rewrite.id)
      assert Enum.map(page.tasks, & &1.left_out?) == [false, true]
      assert "PAY-2" in page.coverage.uncovered["keys"]

      assert {:ok, _} = Imports.leave_out_task(ctx.scope, seen(ctx), 1, false)
      assert review(ctx)["left_out"] == []
    end

    test "refuses an index the draft does not hold, or a stale draft", ctx do
      assert Imports.leave_out_task(ctx.scope, seen(ctx), 2, true) == {:error, :unknown_target}
      assert Imports.leave_out_task(ctx.scope, seen(ctx), -1, true) == {:error, :unknown_target}

      page_rewrite = seen(ctx)
      redraft(ctx)
      assert Imports.leave_out_task(ctx.scope, page_rewrite, 0, true) == {:error, :stale}
    end
  end

  describe "a new draft from the agent" do
    # The real draft store: the agent's draft through the rewrite API.
    defp submit_draft(ctx) do
      {1, _} =
        Board
        |> where([b], b.id == ^ctx.board.id)
        |> Repo.update_all(set: [workspace_id: ctx.workspace.id])

      {:ok, {token, _plain}} =
        ApiTokens.create_workspace_api_token(ctx.admin, ctx.workspace, %{
          name: "Rewrites",
          agent_capabilities: ["code_generation"]
        })

      token = Repo.preload(token, [:user, :board, :workspace], force: true)
      {:ok, access} = RewriteApi.fetch(token, ctx.rewrite.id, :draft)
      stored = Repo.reload!(ctx.rewrite)
      [%{"covers" => [%{"ids" => [first_id]}]} | _] = stored.coverage["coverage_map"]["tasks"]

      RewriteDrafts.submit(access, draft_params(stored.bundle_sha256, first_id),
        draft_sha256: "f00d"
      )
    end

    test "starts its marks empty and tells an open page", ctx do
      {:ok, _} = Imports.tick(ctx.scope, seen(ctx), "PAY-1", true)
      {:ok, _} = Imports.mark_dropped(ctx.scope, seen(ctx), "PAY-3", nil, "Later")
      {:ok, _} = Imports.leave_out_task(ctx.scope, seen(ctx), 1, true)
      assert review(ctx)["ticks"] == ["PAY-1"]

      :ok = Imports.subscribe_run(ctx.scope, ctx.run.id)
      rewrite_id = ctx.rewrite.id

      assert {:ok, _result} = submit_draft(ctx)

      assert review(ctx) == %{"ticks" => [], "dropped" => [], "left_out" => []}
      assert Repo.reload!(ctx.rewrite).draft_sha256 == "f00d"
      assert_receive {:import_rewrite_updated, %{id: ^rewrite_id}}
    end
  end

  describe "send_back/4" do
    test "send_back/4 moves drafted to pending", ctx do
      {:ok, _} = Imports.mark_dropped(ctx.scope, seen(ctx), "PAY-3", nil, "Later")

      attach_telemetry([
        [:kanban, :audit, :import_rewrite_sent_back],
        [:kanban, :telemetry, :metadata_dropped]
      ])

      draft = Repo.reload!(ctx.rewrite).draft

      assert {:ok, moved} = Imports.send_back(ctx.scope, seen(ctx), "  Cover PAY-3 too  ")
      assert moved.status == :pending

      stored = Repo.reload!(ctx.rewrite)
      assert stored.status == :pending
      assert stored.send_back_note == "Cover PAY-3 too"
      assert stored.draft == draft

      assert [event] = AuditLog.list_events([action: "import_rewrite_sent_back"], order: :asc)
      assert event.metadata["dropped_count"] == 1
      assert event.metadata["dropped_issues"] == ["PAY-3"]
      assert event.metadata["rewrite_id"] == ctx.rewrite.id

      assert_receive {:telemetry_event, [:kanban, :audit, :import_rewrite_sent_back], _measure,
                      metadata}

      refute Map.has_key?(metadata, :dropped_issues)
      assert metadata.dropped_count == 1
      # Kept out on purpose, not dropped as an undeclared key.
      refute_received {:telemetry_event, [:kanban, :telemetry, :metadata_dropped], _, _}
    end

    test "emits rewrite_decided with outcome sent_back, and nothing when refused", ctx do
      attach_telemetry([:kanban, :import, :rewrite_decided])

      assert Imports.send_back(ctx.scope, seen(ctx), " ") == {:error, :reason_required}
      refute_received {:telemetry_event, [:kanban, :import, :rewrite_decided], _, _}

      {:ok, _} = Imports.mark_dropped(ctx.scope, seen(ctx), "PAY-3", nil, "Later")
      assert {:ok, _} = Imports.send_back(ctx.scope, seen(ctx), "Cover PAY-3 too")

      assert_receive {:telemetry_event, [:kanban, :import, :rewrite_decided], measurements,
                      metadata}

      assert metadata == %{
               source: :jira_cloud,
               run_id: ctx.run.id,
               rewrite_id: ctx.rewrite.id,
               outcome: :sent_back
             }

      assert %{count: 1, dropped: 1, left_out: 0, tasks: tasks} = measurements
      assert tasks == length(Repo.reload!(ctx.rewrite).draft["tasks"])
      assert is_float(measurements.hours_since_draft)
    end

    test "refuses a blank note, and a second send back is stale", ctx do
      page_rewrite = seen(ctx)
      assert Imports.send_back(ctx.scope, page_rewrite, "  ") == {:error, :reason_required}
      assert Repo.reload!(ctx.rewrite).status == :drafted

      assert {:ok, _} = Imports.send_back(ctx.scope, page_rewrite, "Again")
      assert Imports.send_back(ctx.scope, page_rewrite, "Again") == {:error, :stale}
      assert [_one] = AuditLog.list_events([action: "import_rewrite_sent_back"], order: :asc)
    end

    test "refuses a member", ctx do
      assert Imports.send_back(ctx.member_scope, seen(ctx), "No") ==
               {:error, :forbidden}

      assert Repo.reload!(ctx.rewrite).status == :drafted
      assert AuditLog.list_events([action: "import_rewrite_sent_back"], order: :asc) == []
    end
  end

  describe "retry_files/3" do
    setup ctx do
      ctx.rewrite |> Ecto.Changeset.change(status: :signed_off) |> Repo.update!()
      %{waiting: rewrite_file_fixture(ctx.rewrite, pending_task_ids: [1])}
    end

    defp copy_jobs, do: all_enqueued(worker: TaskFileWorker)

    test "Retry enqueues one copy job for a rewrite holding refused files", ctx do
      rewrite_file_fixture(ctx.rewrite, pending_task_ids: [])

      assert Imports.retry_files(ctx.scope, seen(ctx)) == {:ok, 1}

      # The ids and nothing else: a filename is untrusted Jira text.
      assert [job] = copy_jobs()
      assert job.args == %{"run_id" => ctx.run.id, "rewrite_id" => ctx.rewrite.id}
    end

    test "Retry with a job already waiting enqueues no second one", ctx do
      page_rewrite = seen(ctx)

      assert Imports.retry_files(ctx.scope, page_rewrite) == {:ok, 1}
      assert Imports.retry_files(ctx.other_scope, page_rewrite) == {:ok, 1}

      assert [_one] = copy_jobs()
    end

    test "Retry by a person demoted while the page was open is refused", ctx do
      page_rewrite = seen(ctx)
      demote(ctx)

      assert Imports.retry_files(ctx.scope, page_rewrite) == {:error, :forbidden}

      assert copy_jobs() == []
      assert [refused] = AuditLog.list_events([action: "import_action_refused"], order: :asc)
      assert refused.metadata["action"] == "sign_off"
    end

    test "refuses a member, and nobody", ctx do
      page_rewrite = seen(ctx)

      assert Imports.retry_files(ctx.member_scope, page_rewrite) == {:error, :forbidden}
      assert Imports.retry_files(nil, page_rewrite) == {:error, :user_unavailable}
      assert copy_jobs() == []
    end

    test "Retry after Undo import enqueues nothing", ctx do
      page_rewrite = seen(ctx)
      assert {:ok, %{status: :undone}} = Imports.undo_run(ctx.scope, ctx.run)

      assert Imports.retry_files(ctx.scope, page_rewrite) == {:error, :stale}
      assert copy_jobs() == []
    end

    test "with no file waiting enqueues nothing", ctx do
      page_rewrite = seen(ctx)
      Repo.delete!(ctx.waiting)

      assert Imports.retry_files(ctx.scope, page_rewrite) == {:ok, 0}
      assert copy_jobs() == []
    end

    test "is stale for a rewrite that is not signed off, or is gone", ctx do
      page_rewrite = seen(ctx)
      ctx.rewrite |> Repo.reload!() |> Ecto.Changeset.change(status: :drafted) |> Repo.update!()
      assert Imports.retry_files(ctx.scope, page_rewrite) == {:error, :stale}

      Repo.delete!(ctx.rewrite)
      assert Imports.retry_files(ctx.scope, page_rewrite) == {:error, :stale}
      assert copy_jobs() == []
    end

    test "reaches no run of another workspace", ctx do
      page_rewrite = seen(ctx)

      elsewhere =
        org_workspace_fixture(
          Repo.get!(Organizations.Organization, ctx.workspace.organization_id)
        )

      forged = %{page_rewrite | run: %{page_rewrite.run | workspace_id: elsewhere.id}}

      assert Imports.retry_files(ctx.scope, forged) == {:error, :stale}
      assert copy_jobs() == []
    end
  end
end
