defmodule Kanban.Imports.RewriteRebuildTest do
  @moduledoc """
  Rebuild bundle and Discard draft on a rewrite whose board, bundle and draft
  were made the real way: the board writer, the freeze and the agent's draft
  through `Kanban.Imports.RewriteDrafts`.
  """

  # Feature flags are global state.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures, only: [rewrite_file_fixture: 2]
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.ApiTokens
  alias Kanban.AuditLog
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Rebuild
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.FileCopy
  alias Kanban.Imports.Rewrite.Freeze
  alias Kanban.Imports.Rewrite.KeptDraft
  alias Kanban.Imports.RewriteApi
  alias Kanban.Imports.RewriteDrafts
  alias Kanban.Imports.Run
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.Workers.RewriteFileWorker
  alias Kanban.Imports.Writer
  alias Kanban.Organizations

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace = org_workspace_fixture(organization)
    workspace_member_fixture(workspace, member, :member)
    for user <- [admin, member], do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    run =
      run_fixture(workspace, %{
        status: :importing,
        connection_id: connection_fixture(workspace, admin).id,
        created_by_id: admin.id
      })

    stage_full_items(run, items())
    {:ok, %{board: board}} = Writer.write_board(run, "STRA", admin)
    %{frozen: 1} = Freeze.freeze_board(run, board.id)

    run = run |> Ecto.Changeset.change(status: :imported) |> Repo.update!()

    ctx = %{admin: admin, member: member, workspace: workspace, run: run, board: board}

    Map.merge(ctx, %{
      rewrite: Repo.get_by!(Rewrite, run_id: run.id),
      scope: page_scope(ctx, admin),
      member_scope: page_scope(ctx, member)
    })
  end

  test "run_open?/1 is true only while a run has its bundles built" do
    open = Enum.filter(Run.statuses(), &Rebuild.run_open?/1)
    assert Enum.sort(open) == [:imported, :importing]
  end

  # A not-started epic with one story.
  defp items(story \\ "Charge the saved card.") do
    [
      jira_epic("STRA-50", jira_status(:todo)),
      jira_item("STRA-51", jira_under("STRA-50") ++ [body: story])
    ]
  end

  defp page_scope(ctx, user) do
    user
    |> Scope.for_user()
    |> Scope.put_organization_membership(Organizations.get_membership(user))
    |> Scope.put_workspace(ctx.workspace)
  end

  # What a later mapping change or a corrected fetch would leave in staging.
  defp restage(ctx, items) do
    StagedItem |> where([s], s.run_id == ^ctx.run.id) |> Repo.delete_all()
    stage_full_items(ctx.run, items)
  end

  defp stored(ctx), do: Repo.reload!(ctx.rewrite)

  defp page(ctx) do
    {:ok, page} = Imports.rewrite_page(ctx.scope, ctx.run.id, ctx.rewrite.id)
    page
  end

  # The rewrite as an open page holds it.
  defp seen(ctx), do: page(ctx).rewrite

  defp access(ctx, purpose \\ :draft) do
    {:ok, {token, _plain}} =
      ApiTokens.create_workspace_api_token(ctx.admin, ctx.workspace, %{
        name: "Rewrites #{System.unique_integer([:positive])}",
        agent_capabilities: ["code_generation"]
      })

    token
    |> Repo.preload([:user, :board, :workspace], force: true)
    |> RewriteApi.fetch(ctx.rewrite.id, purpose)
  end

  # A draft of one task that cites every issue and source id of the bundle.
  defp draft_body(ctx) do
    %{bundle_json: json, bundle_sha256: sha256} = stored(ctx)

    covers =
      for item <- Jason.decode!(json)["items"],
          do: %{"key" => item["key"], "ids" => Enum.map(item["description"], & &1["id"])}

    %{
      "bundle_sha256" => sha256,
      "goals" => [
        %{
          "title" => "Payments",
          "priority" => "high",
          "tasks" => [%{"title" => "Charge cards", "type" => "work", "priority" => "medium"}]
        }
      ],
      "coverage_map" => %{
        "tasks" => [%{"task_index" => 0, "covers" => covers, "files" => []}],
        "dropped" => [],
        "files_not_needed" => []
      },
      "download_results" => [],
      "drafted_by_agent" => "Claude",
      "drafted_with" => "stride-claude-import 0.1.0"
    }
  end

  # Drafted by an agent that read the note there is.
  defp draft(ctx) do
    {:ok, %{rewrite: %{send_back_note: note}} = access} = access(ctx)
    named = note && Rewrite.sha256_hex(note)
    body = ctx |> draft_body() |> Map.put("send_back_note_sha256", named)
    {:ok, _result} = RewriteDrafts.submit(access, body)
    ctx
  end

  defp tick_all(ctx) do
    for %{key: key} <- page(ctx).issues,
        do: {:ok, _} = Imports.tick(ctx.scope, seen(ctx), key, true)

    ctx
  end

  defp run_job, do: assert(%{success: 1, failure: 0} = Oban.drain_queue(queue: :imports))

  defp rebuild(ctx) do
    {:ok, _rewrite} = Imports.rebuild_rewrite(ctx.scope, seen(ctx))
    run_job()
    ctx
  end

  # What must not change when an action is refused.
  defp untouched(ctx, fun) do
    before = stored(ctx)
    result = fun.()
    assert stored(ctx) == before
    assert all_enqueued(worker: RewriteFileWorker) == []
    result
  end

  describe "rebuild_rewrite/3" do
    test "Rebuild to preparing keeps stale draft", ctx do
      draft(ctx)
      before = stored(ctx)

      assert {:ok, %Rewrite{status: :preparing}} = Imports.rebuild_rewrite(ctx.scope, seen(ctx))

      rebuilding = stored(ctx)
      assert %{status: :preparing, stale: true} = rebuilding
      assert {rebuilding.draft, rebuilding.draft_sha256} == {before.draft, before.draft_sha256}
      assert rebuilding.bundle_json == before.bundle_json

      assert [job] = all_enqueued(worker: RewriteFileWorker)
      assert job.args == %{"run_id" => ctx.run.id, "rewrite_id" => ctx.rewrite.id}
    end

    test "the job returns a drafted rewrite to drafted, its draft stale", ctx do
      ctx |> draft() |> tick_all()
      before = stored(ctx)
      restage(ctx, items("Charge the saved card.\n\nRetry a failed charge."))
      rebuild(ctx)

      rebuilt = stored(ctx)
      assert %{status: :drafted, stale: true} = rebuilt
      assert {rebuilt.draft, rebuilt.draft_sha256} == {before.draft, before.draft_sha256}
      assert rebuilt.bundle_json =~ "Retry a failed charge."
      assert [%{"key" => "STRA-51"}] = page(ctx).coverage.uncovered["ids"]
      assert page(ctx).ticked == 0
    end

    test "Sign-off refused for stale draft until the new ids are covered", ctx do
      ctx |> draft() |> tick_all()
      restage(ctx, items("Charge the saved card.\n\nRetry a failed charge."))
      ctx |> rebuild() |> tick_all()

      assert Imports.sign_off(ctx.scope, seen(ctx)) == {:error, :uncovered}
      assert stored(ctx).status == :drafted

      [%{"key" => key, "id" => id}] = page(ctx).coverage.uncovered["ids"]
      {:ok, _} = Imports.mark_dropped(ctx.scope, seen(ctx), key, id, "Not now")

      assert {:ok, _summary} = Imports.sign_off(ctx.scope, seen(ctx))
      assert stored(ctx).status == :signed_off
    end

    test "a new draft that covers the new ids is no longer stale", ctx do
      draft(ctx)
      restage(ctx, items("Charge the saved card.\n\nRetry a failed charge."))
      ctx |> rebuild() |> draft()

      assert %{status: :drafted, stale: false} = stored(ctx)
      assert page(ctx).coverage.uncovered == %{"keys" => [], "ids" => []}
    end

    test "an unchanged group gives the same bundle, no stale mark and the same ticks", ctx do
      ctx |> draft() |> tick_all()
      before = stored(ctx)
      rebuild(ctx)

      assert %{status: :drafted, stale: false} = rebuilt = stored(ctx)
      assert rebuilt.bundle_json == before.bundle_json
      assert {:ok, _summary} = Imports.sign_off(ctx.scope, seen(ctx))
    end

    test "is audited, with no Jira text", ctx do
      {:ok, _} = Imports.rebuild_rewrite(ctx.scope, seen(ctx))
      id = ctx.rewrite.id

      assert [event] = AuditLog.list_events([action: "import_rewrite_rebuilt"], order: :asc)
      assert event.actor_user_id == ctx.admin.id
      assert event.organization_id == ctx.workspace.organization_id
      assert %{"run_id" => _, "rewrite_id" => ^id} = event.metadata
      refute inspect(event.metadata) =~ "STRA"
    end

    test "a pending rewrite returns to pending, a sent-back draft and its note kept", ctx do
      draft(ctx)
      {:ok, _} = Imports.send_back(ctx.scope, seen(ctx), "Split the epic")
      draft = stored(ctx).draft
      rebuild(ctx)

      assert %{status: :pending, stale: false, send_back_note: "Split the epic", draft: ^draft} =
               stored(ctx)
    end

    test "clears the Rebuild needed mark", ctx do
      ctx.run |> Ecto.Changeset.change(mapping_version: 5) |> Repo.update!()

      assert {:ok, %{rewrites: [%{rebuild_needed: true}]}} =
               Imports.list_rewrites(ctx.scope, ctx.run.id)

      rebuild(ctx)

      assert {:ok, %{rewrites: [%{rebuild_needed: false}]}} =
               Imports.list_rewrites(ctx.scope, ctx.run.id)
    end

    test "keeps the files it holds, listing only those of its issues", ctx do
      rewrite_file_fixture(ctx.rewrite, %{external_id: "gone"})
      rebuild(ctx)

      assert %{"gone" => _file} = Freeze.stored(ctx.rewrite)
      bundle = Jason.decode!(stored(ctx).bundle_json)
      assert bundle["files"] == []
    end

    test "tells an open page, before and after the job", ctx do
      :ok = Imports.subscribe_run(ctx.scope, ctx.run.id)
      id = ctx.rewrite.id

      {:ok, _} = Imports.rebuild_rewrite(ctx.scope, seen(ctx))
      assert_receive {:import_rewrite_updated, %{id: ^id}}
      run_job()
      assert_receive {:import_rewrite_updated, %{id: ^id}}
    end
  end

  describe "a rebuild that cannot finish returns the rewrite to the bundle it had" do
    # The staging as it can be left between Rebuild and its job.
    defp break_staging(ctx, :group_missing), do: restage(ctx, [])

    defp break_staging(ctx, :undecodable),
      do: stage_items(ctx.run, [%{key: "STRA-52", epic_key: "STRA-50"}])

    defp break_staging(ctx, :nothing_to_rewrite) do
      restage(ctx, [
        jira_epic("STRA-50", jira_status(:in_progress)),
        jira_item("STRA-51", jira_under("STRA-50") ++ [status: jira_status(:done)])
      ])
    end

    defp held(rewrite) do
      Map.take(rewrite, [
        :status,
        :bundle_json,
        :bundle_sha256,
        :bundle_mapping_version,
        :draft,
        :draft_sha256,
        :stale
      ])
    end

    for code <- [:group_missing, :undecodable, :nothing_to_rewrite] do
      test "a drafted one, with its marks, when the job finds #{code}", ctx do
        ctx |> draft() |> tick_all()
        before = stored(ctx)
        ctx.run |> Ecto.Changeset.change(mapping_version: 5) |> Repo.update!()
        {:ok, _} = Imports.rebuild_rewrite(ctx.scope, seen(ctx))
        :ok = Imports.subscribe_run(ctx.scope, ctx.run.id)
        break_staging(ctx, unquote(code))

        log = capture_log(&run_job/0)

        assert log =~ "rewrite #{ctx.rewrite.id} kept the bundle it had: #{unquote(code)}"
        refute log =~ "STRA"
        assert held(stored(ctx)) == held(before)
        assert_receive {:import_rewrite_updated, _rewrite}

        # Still built by the older mapping, and still ready to sign off.
        assert {:ok, %{rewrites: [%{rebuild_needed: true}]}} =
                 Imports.list_rewrites(ctx.scope, ctx.run.id)

        assert {:ok, _summary} = Imports.sign_off(ctx.scope, seen(ctx))
      end
    end

    test "a pending one, which the agent can go on with", ctx do
      before = stored(ctx)
      {:ok, _} = Imports.rebuild_rewrite(ctx.scope, seen(ctx))
      break_staging(ctx, :group_missing)
      capture_log(&run_job/0)

      assert held(stored(ctx)) == held(before)
      draft(ctx)
      assert stored(ctx).status == :drafted
    end

    test "a draft that was stale before it is stale after it", ctx do
      draft(ctx)
      restage(ctx, items("Charge the saved card.\n\nRetry a failed charge."))
      rebuild(ctx)
      assert stored(ctx).stale

      {:ok, _} = Imports.rebuild_rewrite(ctx.scope, seen(ctx))
      break_staging(ctx, :group_missing)
      capture_log(&run_job/0)
      assert %{status: :drafted, stale: true} = stored(ctx)
    end

    test "when the job crashed on its last attempt", ctx do
      before = ctx |> draft() |> stored()
      {:ok, _} = Imports.rebuild_rewrite(ctx.scope, seen(ctx))
      break_staging(ctx, :group_missing)

      capture_log(fn -> assert :ok = FileCopy.give_up(ctx.run.id, ctx.rewrite.id) end)
      assert held(stored(ctx)) == held(before)
      # One that has moved on is left alone.
      assert Freeze.keep_bundle(ctx.rewrite) == :moved
    end

    test "but one that never had a bundle stays preparing", ctx do
      set(ctx, status: :preparing, bundle_json: nil, bundle_sha256: nil)
      assert Freeze.keep_bundle(ctx.rewrite) == {:error, :no_bundle}
      assert stored(ctx).status == :preparing
    end
  end

  describe "a kept task whose issues all left the new bundle" do
    # The story STRA-52, which a later rebuild no longer finds.
    defp two_stories(ctx) do
      restage(ctx, items() ++ [jira_item("STRA-52", jira_under("STRA-50") ++ [body: "Refund."])])
      rebuild(ctx)
    end

    # A task for STRA-52 and a task for the rest.
    defp draft_two(ctx) do
      tasks =
        for title <- ["Charge cards", "Refund cards"],
            do: %{"title" => title, "type" => "work", "priority" => "medium"}

      body =
        ctx
        |> draft_body()
        |> put_in(["goals", Access.at(0), "tasks"], tasks)
        |> update_in(["coverage_map", "tasks"], &split_refund/1)

      {:ok, access} = access(ctx)
      {:ok, _result} = RewriteDrafts.submit(access, body)
      ctx
    end

    defp split_refund([%{"covers" => covers}]) do
      {refund, rest} = Enum.split_with(covers, &(&1["key"] == "STRA-52"))

      for {covers, index} <- Enum.with_index([rest, refund]),
          do: %{"task_index" => index, "covers" => covers, "files" => []}
    end

    test "is refused at sign-off, naming the task, until it is left out", ctx do
      ctx |> two_stories() |> draft_two() |> restage(items())
      ctx |> rebuild() |> tick_all()
      assert stored(ctx).stale

      assert Imports.sign_off(ctx.scope, seen(ctx)) == {:error, {:issues_gone, 1}}
      assert stored(ctx).status == :drafted

      {:ok, _} = Imports.leave_out_task(ctx.scope, seen(ctx), 1, true)
      assert {:ok, %{task_ids: written}} = Imports.sign_off(ctx.scope, seen(ctx))
      assert Map.keys(written) == [0]
    end

    test "is not refused while the bundle still holds one of them, or it cites none", ctx do
      ctx |> two_stories() |> draft_two()

      # Task 0 cites STRA-50 too, and task 1 now cites nothing.
      coverage = put_in(stored(ctx).coverage, ["coverage_map", "tasks", Access.at(1)], %{})
      set(ctx, coverage: coverage)

      restage(ctx, [jira_epic("STRA-50", jira_status(:todo))])
      ctx |> rebuild() |> tick_all()

      assert {:ok, %{task_ids: written}} = Imports.sign_off(ctx.scope, seen(ctx))
      assert map_size(written) == 2
    end
  end

  describe "a draft's goal whose epic left the new bundle" do
    # The epic taken back from the agent, as a restricted one can be.
    defp without_epic do
      [
        jira_epic("STRA-50", jira_status(:todo), restricted?: true),
        jira_item("STRA-51", jira_under("STRA-50") ++ [body: "Charge the saved card."])
      ]
    end

    test "is refused at sign-off, and the page names the epic", ctx do
      draft(ctx)
      restage(ctx, without_epic())
      ctx |> rebuild() |> tick_all()

      assert stored(ctx).bundle_json |> Jason.decode!() |> KeptDraft.keys() == {["STRA-51"], []}
      assert %{goal: %{missing: ["STRA-50"]}, tasks: [task]} = page(ctx)
      assert task.missing == ["STRA-50"]
      assert Enum.map(task.covers, & &1["key"]) == ["STRA-51"]

      assert Imports.sign_off(ctx.scope, seen(ctx)) == {:error, {:issues_gone, :goal}}
      assert stored(ctx).status == :drafted
    end

    test "is not refused when the agent never had the epic", ctx do
      restage(ctx, without_epic())
      ctx |> rebuild() |> draft()
      # As if the bundle had been built once more since.
      set(ctx, stale: true)
      tick_all(ctx)

      assert %{goal: %{missing: []}} = page(ctx)
      assert {:ok, _summary} = Imports.sign_off(ctx.scope, seen(ctx))
    end
  end

  describe "rebuild_rewrite/3 is refused, changing nothing," do
    test "for a member, with an import_action_refused row", ctx do
      page_rewrite = seen(ctx)

      assert untouched(ctx, fn -> Imports.rebuild_rewrite(ctx.member_scope, page_rewrite) end) ==
               {:error, :forbidden}

      assert [refused] = AuditLog.list_events([action: "import_action_refused"], order: :asc)
      assert refused.metadata["action"] == "sign_off"
    end

    test "for an org-admin demoted since the page opened", ctx do
      page_rewrite = seen(ctx)

      ctx.admin
      |> Organizations.get_membership()
      |> Ecto.Changeset.change(role: :member)
      |> Repo.update!()

      assert {:error, _refused} =
               untouched(ctx, fn -> Imports.rebuild_rewrite(ctx.scope, page_rewrite) end)
    end

    test "when the staging no longer holds the group", ctx do
      page_rewrite = seen(ctx)
      restage(ctx, [])

      assert untouched(ctx, fn -> Imports.rebuild_rewrite(ctx.scope, page_rewrite) end) ==
               {:error, :group_missing}
    end

    test "when an issue cannot be read back", ctx do
      page_rewrite = seen(ctx)
      stage_items(ctx.run, [%{key: "STRA-52", epic_key: "STRA-50"}])

      assert untouched(ctx, fn -> Imports.rebuild_rewrite(ctx.scope, page_rewrite) end) ==
               {:error, :undecodable}
    end

    test "when nothing is left to rewrite", ctx do
      page_rewrite = seen(ctx)
      done = [status: jira_status(:done)]

      restage(ctx, [
        jira_epic("STRA-50", jira_status(:in_progress)),
        jira_item("STRA-51", jira_under("STRA-50") ++ done)
      ])

      assert untouched(ctx, fn -> Imports.rebuild_rewrite(ctx.scope, page_rewrite) end) ==
               {:error, :nothing_to_rewrite}
    end

    test "when a draft arrived or the bundle changed since the page loaded", ctx do
      page_rewrite = seen(ctx)
      draft(ctx)

      assert untouched(ctx, fn -> Imports.rebuild_rewrite(ctx.scope, page_rewrite) end) ==
               {:error, :stale}

      drafted_page = seen(ctx)
      restage(ctx, items("Charge the saved card.\n\nRetry a failed charge."))
      rebuild(ctx)

      assert untouched(ctx, fn -> Imports.rebuild_rewrite(ctx.scope, drafted_page) end) ==
               {:error, :stale}
    end

    test "once it is signed off", ctx do
      ctx |> draft() |> tick_all()
      {:ok, _summary} = Imports.sign_off(ctx.scope, seen(ctx))

      assert untouched(ctx, fn -> Imports.rebuild_rewrite(ctx.scope, seen(ctx)) end) ==
               {:error, :invalid_transition}

      assert AuditLog.list_events([action: "import_rewrite_rebuilt"], order: :asc) == []
    end

    test "once it is left in Jira", ctx do
      {:ok, _} =
        Imports.leave_rewrite_in_jira(ctx.scope, ctx.run, ctx.rewrite.id, "Stays in Jira")

      assert untouched(ctx, fn -> Imports.rebuild_rewrite(ctx.scope, seen(ctx)) end) ==
               {:error, :invalid_transition}
    end

    test "once its run is undone", ctx do
      page_rewrite = seen(ctx)
      ctx.run |> Ecto.Changeset.change(status: :undone) |> Repo.update!()

      assert untouched(ctx, fn -> Imports.rebuild_rewrite(ctx.scope, page_rewrite) end) ==
               {:error, :stale}
    end
  end

  describe "a change that lands while the rebuild reads the group" do
    # Runs `fun` once, right after the staged issues are read and so before
    # the rewrite is locked.
    defp after_staging_read(fun) do
      test_pid = self()
      once = :atomics.new(1, [])
      handler_id = "after-staging-read-#{System.unique_integer([:positive])}"

      :telemetry.attach(
        handler_id,
        [:kanban, :repo, :query],
        fn _event, _measurements, %{query: query}, _config ->
          if self() == test_pid and query =~ ~s("import_staged_items") and
               :atomics.add_get(once, 1, 1) == 1,
             do: fun.()
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler_id) end)
    end

    defp set(ctx, fields) do
      {1, _} = Rewrite |> where([r], r.id == ^ctx.rewrite.id) |> Repo.update_all(set: fields)
    end

    test "another person's rebuild, a new draft or a new bundle makes it stale", ctx do
      draft(ctx)
      page_rewrite = seen(ctx)
      before = stored(ctx)
      original = Map.take(before, [:status, :draft_sha256, :bundle_sha256])

      for fields <- [[status: :preparing], [draft_sha256: "new"], [bundle_sha256: "new"]] do
        after_staging_read(fn -> set(ctx, fields) end)

        assert Imports.rebuild_rewrite(ctx.scope, page_rewrite) == {:error, :stale}
        assert stored(ctx) == struct!(before, fields)
        assert all_enqueued(worker: RewriteFileWorker) == []
        set(ctx, Enum.to_list(original))
      end
    end

    test "an Undo that wins makes it stale, leaving nothing preparing", ctx do
      page_rewrite = seen(ctx)

      after_staging_read(fn ->
        ctx.run |> Ecto.Changeset.change(status: :undone) |> Repo.update!()
      end)

      assert Imports.rebuild_rewrite(ctx.scope, page_rewrite) == {:error, :stale}
      assert stored(ctx).status == :pending
      assert all_enqueued(worker: RewriteFileWorker) == []
    end

    test "a purge of the staging leaves the rewrite with the bundle it had", ctx do
      before = stored(ctx)
      page_rewrite = seen(ctx)
      # After the check has read all of the group.
      {:ok, _group} = Freeze.load(ctx.run, before)
      {:ok, _} = Imports.rebuild_rewrite(ctx.scope, page_rewrite)
      Repo.delete_all(StagedItem)
      capture_log(&run_job/0)

      assert {stored(ctx).status, stored(ctx).bundle_json} == {:pending, before.bundle_json}
    end

    test "a board deleted with its rewrite is stale, not a crash", ctx do
      page_rewrite = seen(ctx)
      after_staging_read(fn -> Repo.delete_all(Rewrite) end)

      assert Imports.rebuild_rewrite(ctx.scope, page_rewrite) == {:error, :stale}
      assert all_enqueued(worker: RewriteFileWorker) == []
    end
  end

  describe "while a rebuild runs" do
    test "a freeze still holding the old group stamps its older mapping version", ctx do
      {:ok, old_group} = Freeze.load(ctx.run, ctx.rewrite)
      ctx.run |> Ecto.Changeset.change(mapping_version: 5) |> Repo.update!()
      {:ok, rebuilding} = Imports.rebuild_rewrite(ctx.scope, seen(ctx))

      assert :ok = Freeze.freeze(rebuilding, old_group)

      # So the page still says Rebuild needed, and the job finds it done.
      assert {:ok, %{rewrites: [%{rebuild_needed: true}]}} =
               Imports.list_rewrites(ctx.scope, ctx.run.id)

      frozen = stored(ctx)
      run_job()
      assert stored(ctx) == frozen
    end

    test "a second rebuild, a tick, a sign-off, Leave in Jira and Discard are refused", ctx do
      draft(ctx)
      page_rewrite = seen(ctx)
      {:ok, _} = Imports.rebuild_rewrite(ctx.scope, page_rewrite)
      rebuilding = stored(ctx)

      assert Imports.rebuild_rewrite(ctx.scope, page_rewrite) == {:error, :stale}
      assert Imports.rebuild_rewrite(ctx.scope, seen(ctx)) == {:error, :invalid_transition}
      assert Imports.tick(ctx.scope, page_rewrite, "STRA-51", true) == {:error, :stale}
      assert Imports.sign_off(ctx.scope, page_rewrite) == {:error, :stale}
      assert Imports.discard_draft(ctx.scope, page_rewrite) == {:error, :stale}

      assert Imports.leave_rewrite_in_jira(ctx.scope, ctx.run, ctx.rewrite.id, "Stays") ==
               {:error, :invalid_transition}

      assert stored(ctx) == rebuilding
      assert [_one] = all_enqueued(worker: RewriteFileWorker)
    end

    test "a page that shows the bundle before it marks nothing after it", ctx do
      draft(ctx)
      page_rewrite = seen(ctx)
      restage(ctx, items("Charge the saved card.\n\nRetry a failed charge."))
      rebuild(ctx)

      assert Imports.tick(ctx.scope, page_rewrite, "STRA-51", true) == {:error, :stale}
      assert Imports.sign_off(ctx.scope, page_rewrite) == {:error, :stale}
      assert Imports.discard_draft(ctx.scope, page_rewrite) == {:error, :stale}
      assert %{status: :drafted} = stored(ctx)
    end

    test "Rebuild while the agent is fetching: its draft is not_ready, then stale_bundle", ctx do
      {:ok, fetched} = access(ctx)
      body = draft_body(ctx)

      {:ok, _} = Imports.rebuild_rewrite(ctx.scope, seen(ctx))

      for purpose <- [:bundle, :draft],
          do: assert(access(ctx, purpose) == {:error, :not_ready})

      assert RewriteDrafts.submit(fetched, body) == {:error, :not_ready}
      assert %{status: :preparing, draft: nil} = stored(ctx)

      restage(ctx, items("Charge the saved card.\n\nRetry a failed charge."))
      run_job()

      assert RewriteDrafts.submit(fetched, body) == {:error, :stale_bundle}
      {:ok, fetched_again} = access(ctx)
      assert RewriteDrafts.submit(fetched_again, body) == {:error, :stale_bundle}
      assert %{status: :pending, draft: nil} = stored(ctx)
    end
  end

  describe "discard_draft/3" do
    test "Discard deletes draft, keeping the bundle", ctx do
      ctx |> draft() |> tick_all()
      before = stored(ctx)

      assert {:ok, %Rewrite{status: :pending}} = Imports.discard_draft(ctx.scope, seen(ctx))

      assert %{status: :pending, draft: nil, draft_sha256: nil, coverage: nil, stale: false} =
               discarded = stored(ctx)

      assert {discarded.drafted_by_agent, discarded.drafted_at} == {nil, nil}

      assert {discarded.bundle_json, discarded.bundle_sha256} ==
               {before.bundle_json, before.bundle_sha256}
    end

    test "the agent can draft it again, with no note from before", ctx do
      draft(ctx)
      {:ok, _} = Imports.send_back(ctx.scope, seen(ctx), "Split the epic")
      draft(ctx)
      {:ok, _} = Imports.discard_draft(ctx.scope, seen(ctx))

      assert {:ok, %{rewrite: %{send_back_note: nil}}} = access(ctx)
      draft(ctx)
      assert %{status: :drafted} = stored(ctx)
    end

    test "is audited, counted and broadcast, with no Jira text", ctx do
      draft(ctx)
      page_rewrite = seen(ctx)
      attach_telemetry([[:kanban, :import, :rewrite_decided]])
      :ok = Imports.subscribe_run(ctx.scope, ctx.run.id)
      id = ctx.rewrite.id

      {:ok, _} = Imports.discard_draft(ctx.scope, page_rewrite)

      assert [event] =
               AuditLog.list_events([action: "import_rewrite_draft_discarded"], order: :asc)

      assert event.actor_user_id == ctx.admin.id
      assert event.organization_id == ctx.workspace.organization_id
      assert %{"run_id" => _, "rewrite_id" => ^id} = event.metadata
      refute inspect(event.metadata) =~ "STRA"

      assert_receive {:telemetry_event, [:kanban, :import, :rewrite_decided], %{tasks: 1},
                      %{outcome: :discarded, rewrite_id: ^id}}

      assert_receive {:import_rewrite_updated, %{id: ^id}}
    end

    test "is refused for a member, a pending rewrite and a draft replaced since", ctx do
      pending = seen(ctx)

      assert untouched(ctx, fn -> Imports.discard_draft(ctx.scope, pending) end) ==
               {:error, :stale}

      draft(ctx)
      page_rewrite = seen(ctx)

      assert untouched(ctx, fn -> Imports.discard_draft(ctx.member_scope, page_rewrite) end) ==
               {:error, :forbidden}

      {:ok, access} = access(ctx)
      {:ok, _} = RewriteDrafts.submit(access, draft_body(ctx), draft_sha256: "f00d")

      assert untouched(ctx, fn -> Imports.discard_draft(ctx.scope, page_rewrite) end) ==
               {:error, :stale}

      assert AuditLog.list_events([action: "import_rewrite_draft_discarded"], order: :asc) == []
    end
  end
end
