defmodule Kanban.Imports.Rewrite.WriterTest do
  # Feature flags are global state, and the deadlock test holds locks in a
  # second database session.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.DevicesFixtures, only: [device_fixture: 1]
  import Kanban.GoalProgressFixtures, only: [goal_follow_fixture: 3]
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.ColumnLockHelpers
  alias Kanban.Columns
  alias Kanban.Decisions.DecisionAction
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.SourceLink
  alias Kanban.Labels.Label
  alias Kanban.Labels.TaskLabel
  alias Kanban.Notifications.Notification
  alias Kanban.Organizations
  alias Kanban.Tasks
  alias Kanban.Tasks.Task

  @silent_workers [
    Kanban.Notifications.EmailWorker,
    Kanban.Notifications.GoalCompletedWorker,
    Kanban.Notifications.TargetStatusWorker,
    Kanban.Webhooks.DeliveryWorker,
    Kanban.Push.PushWorker,
    Kanban.AfterGoal.GraceWorker,
    Kanban.Forecasts.Worker,
    Kanban.Metrics.ThroughputRollupWorker,
    Kanban.AuditStream.DispatchWorker
  ]

  # Kanban.Tasks.Identifiers' board lock namespace.
  @identifier_lock_offset 1_000_000

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace = org_workspace_fixture(organization)
    workspace_member_fixture(workspace, member, :member)

    for user <- [admin, member], do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    connection = connection_fixture(workspace, admin)

    run =
      run_fixture(workspace, %{
        status: :imported,
        created_by_id: admin.id,
        connection_id: connection.id
      })

    board = ai_optimized_board_fixture(admin, %{name: "PAY (from Jira)"})
    columns = Columns.list_columns(board)
    backlog = Columns.first_named(columns, "Backlog")
    doing = Columns.first_named(columns, "Doing")

    ctx = %{
      admin: admin,
      member: member,
      workspace: workspace,
      connection: connection,
      run: run,
      board: board,
      backlog: backlog,
      doing: doing,
      rewrite: drafted_rewrite_fixture(run, board)
    }

    Map.merge(ctx, %{scope: page_scope(ctx, admin), member_scope: page_scope(ctx, member)})
  end

  # -- helpers -------------------------------------------------------------------

  defp page_scope(ctx, user) do
    user
    |> Scope.for_user()
    |> Scope.put_organization_membership(Organizations.get_membership(user))
    |> Scope.put_workspace(ctx.workspace)
  end

  # The rewrite as the Rewrite page loaded it.
  defp seen(ctx, rewrite \\ nil) do
    {:ok, page} = Imports.rewrite_page(ctx.scope, ctx.run.id, (rewrite || ctx.rewrite).id)
    page.rewrite
  end

  # Ticks every issue and drops what no task covers: PAY-3, and the
  # paragraphs of PAY-1 no task cites.
  defp make_signable(ctx, rewrite \\ nil) do
    seen = make_signable_covered(ctx, rewrite)
    drop_uncovered(ctx, rewrite)
    seen
  end

  defp drop_uncovered(ctx, rewrite) do
    {:ok, page} = Imports.rewrite_page(ctx.scope, ctx.run.id, (rewrite || ctx.rewrite).id)

    page.coverage.uncovered
    |> drop_targets()
    |> Enum.each(&drop!(ctx, page.rewrite, &1))
  end

  # Each uncovered key, then each uncovered id of a key not dropped whole.
  defp drop_targets(%{"keys" => keys, "ids" => ids}) do
    Enum.map(keys, &{&1, nil}) ++
      for %{"key" => key, "id" => id} <- ids, key not in keys, do: {key, id}
  end

  defp drop!(ctx, seen, {key, id}),
    do: {:ok, _} = Imports.mark_dropped(ctx.scope, seen, key, id, "Not needed")

  defp board_labels(board),
    do: from(l in Label, where: l.board_id == ^board.id, order_by: l.name) |> Repo.all()

  # Rewrites the stored draft's tasks with `fun`, keeping its hash, as if the
  # agent had sent that draft.
  defp put_tasks(rewrite, fun) do
    draft = Repo.reload!(rewrite).draft
    tasks = draft["tasks"] |> Enum.with_index() |> Enum.map(fn {task, i} -> fun.(task, i) end)

    from(r in Rewrite, where: r.id == ^rewrite.id)
    |> Repo.update_all(set: [draft: Map.put(draft, "tasks", tasks)])
  end

  defp board_tasks(board) do
    from(t in Task,
      join: c in assoc(t, :column),
      where: c.board_id == ^board.id,
      order_by: [t.column_id, t.position]
    )
    |> Repo.all()
  end

  defp first_source_id(rewrite) do
    %{"items" => [%{"description" => [%{"id" => id} | _rest]} | _items]} =
      Jason.decode!(Repo.reload!(rewrite).bundle_json)

    id
  end

  defp nothing_written(ctx) do
    assert board_tasks(ctx.board) == []
    assert Repo.aggregate(SourceLink, :count) == 0
    assert board_labels(ctx.board) == []
    assert Repo.reload!(ctx.rewrite).status == :drafted
    assert AuditLog.list_events([action: "import_rewrite_signed_off"], order: :asc) == []
  end

  # -- the write -----------------------------------------------------------------

  describe "sign_off/3" do
    test "Sign-off writes the goal and tasks", ctx do
      existing = Kanban.TasksFixtures.task_fixture(ctx.backlog, %{title: "Already here"})
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{ctx.board.id}")
      Phoenix.PubSub.subscribe(Kanban.PubSub, Fetch.topic(ctx.run.id))
      seen = make_signable(ctx)
      first_id = first_source_id(ctx.rewrite)

      assert {:ok, summary} = Imports.sign_off(ctx.scope, seen)

      assert summary.rewrite.status == :signed_off
      stored = Repo.reload!(ctx.rewrite)
      assert stored.status == :signed_off
      assert stored.signed_off_by_id == ctx.admin.id
      assert stored.signed_off_at

      assert [first | written] = board_tasks(ctx.board)
      assert first.id == existing.id
      assert [goal, charge, refund] = written
      assert goal.id == summary.goal_id
      assert Map.values(summary.task_ids) |> Enum.sort() == Enum.sort([charge.id, refund.id])

      assert goal.type == :goal
      assert goal.title == "Payments"
      assert goal.priority == :high
      assert {goal.identifier, charge.identifier, refund.identifier} == {"G1", "W2", "D1"}

      assert [goal.position, charge.position, refund.position] ==
               [first.position + 1, first.position + 2, first.position + 3]

      for task <- written do
        assert task.column_id == ctx.backlog.id
        assert task.created_via == :import
        assert task.created_by_id == ctx.admin.id
        assert task.assigned_to_id == nil
        assert task.claimed_at == nil
      end

      assert goal.parent_id == nil
      assert charge.parent_id == goal.id
      assert refund.parent_id == goal.id

      assert charge.title == "Charge saved cards"
      assert charge.type == :work
      assert charge.complexity == :medium
      assert charge.status == :open
      assert charge.dependencies == []
      assert [%{step_text: "mix test test/kanban/payments_test.exs"}] = charge.verification_steps
      assert [%{file_path: "lib/kanban/payments.ex"}] = charge.key_files
      assert charge.testing_strategy["unit_tests"] == ["charges a saved card"]
      assert charge.pitfalls == ["Do not store the card number"]

      assert refund.type == :defect
      assert refund.status == :blocked
      assert refund.dependencies == [charge.identifier]

      site = ctx.connection.site_url

      links =
        from(l in SourceLink, order_by: [l.task_id, l.external_key])
        |> Repo.all()
        |> Enum.map(&{&1.task_id, &1.external_key, &1.external_url, &1.covered_lines})

      assert links == [
               {charge.id, "PAY-1", site <> "/browse/PAY-1", [first_id]},
               {refund.id, "PAY-1", site <> "/browse/PAY-1", []},
               {refund.id, "PAY-2", site <> "/browse/PAY-2", []}
             ]

      assert Repo.get_by!(SourceLink, task_id: charge.id).external_id == "id-PAY-1"
      assert SourceLink |> Repo.all() |> Enum.all?(&(&1.rewrite_id == ctx.rewrite.id))
      assert summary.source_links == 3

      assert [event] = AuditLog.list_events([action: "import_rewrite_signed_off"], order: :asc)
      assert event.actor_user_id == ctx.admin.id
      assert event.metadata["rewrite_id"] == ctx.rewrite.id
      assert event.metadata["dropped_count"] == length(stored.coverage["review"]["dropped"])
      assert event.metadata["dropped_count"] > 1
      assert event.metadata["dropped_issues"] == ["PAY-3", "PAY-1"]

      board_id = ctx.board.id
      rewrite_id = ctx.rewrite.id
      assert_receive {Kanban.Columns, :columns_changed, ^board_id}
      assert_receive {:import_rewrite_updated, %{id: ^rewrite_id}}
      refute_received {Kanban.Columns, :columns_changed, ^board_id}
      refute_received {Kanban.Tasks, _event, _task}
    end

    test "keeps dropped_issues out of the audit telemetry", ctx do
      seen = make_signable(ctx)
      attach_telemetry([[:kanban, :audit, :import_rewrite_signed_off]])

      assert {:ok, _summary} = Imports.sign_off(ctx.scope, seen)

      assert_receive {:telemetry_event, [:kanban, :audit, :import_rewrite_signed_off], _m, meta}
      assert meta.rewrite_id == ctx.rewrite.id
      assert meta.dropped_count > 1
      refute Map.has_key?(meta, :dropped_issues)
    end

    test "emits rewrite_decided signed_off once it commits, and nothing when refused", ctx do
      attach_telemetry([[:kanban, :import, :rewrite_decided]])

      assert Imports.sign_off(ctx.scope, seen(ctx)) == {:error, :uncovered}
      refute_received {:telemetry_event, [:kanban, :import, :rewrite_decided], _, _}

      seen = make_signable(ctx)
      assert {:ok, _summary} = Imports.sign_off(ctx.scope, seen)

      assert_receive {:telemetry_event, [:kanban, :import, :rewrite_decided], measurements,
                      metadata}

      assert metadata == %{
               source: :jira_cloud,
               run_id: ctx.run.id,
               rewrite_id: ctx.rewrite.id,
               outcome: :signed_off
             }

      assert %{count: 1, tasks: 2, left_out: 0, dropped: dropped} = measurements
      assert dropped > 1
      assert is_float(measurements.hours_since_draft)
      refute_received {:telemetry_event, [:kanban, :import, :rewrite_decided], _, _}
    end

    test "Split epic uses its existing goal", ctx do
      {:ok, goal} =
        Tasks.create_task(ctx.doing, %{"title" => "PAY-10 epic", "type" => "goal"})

      rewrite = drafted_rewrite_fixture(ctx.run, ctx.board, %{}, rewrite: [goal_id: goal.id])
      assert Repo.reload!(rewrite).draft["goal"] == nil
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{ctx.board.id}")
      seen = make_signable(ctx, rewrite)

      assert {:ok, summary} = Imports.sign_off(ctx.scope, seen)
      assert summary.goal_id == goal.id

      tasks = board_tasks(ctx.board)
      assert [goal.id] == for(%Task{type: :goal, id: id} <- tasks, do: id)
      assert [charge, refund] = for(%Task{type: type} = t <- tasks, type != :goal, do: t)
      assert charge.parent_id == goal.id
      assert refund.parent_id == goal.id
      assert {charge.identifier, refund.identifier} == {"W1", "D1"}

      # The goal comes to Backlog with its new tasks, without a task broadcast.
      moved = Repo.reload!(goal)
      assert moved.column_id == ctx.backlog.id
      assert moved.identifier == goal.identifier
      board_id = ctx.board.id
      assert_receive {Kanban.Columns, :columns_changed, ^board_id}
      refute_received {Kanban.Tasks, _event, _task}
    end

    test "a split epic's followed goal has its progress queued", ctx do
      {:ok, goal} = Tasks.create_task(ctx.doing, %{"title" => "Epic", "type" => "goal"})
      scope = Scope.for_user(ctx.admin)
      goal_follow_fixture(scope, device_fixture(scope), goal: goal)
      rewrite = drafted_rewrite_fixture(ctx.run, ctx.board, %{}, rewrite: [goal_id: goal.id])
      seen = make_signable(ctx, rewrite)
      Repo.delete_all(Oban.Job)

      assert {:ok, _summary} = Imports.sign_off(ctx.scope, seen)

      assert [%{args: %{"goal_id" => goal_id}}] =
               all_enqueued(worker: Kanban.Push.GoalProgressWorker)

      assert goal_id == goal.id
    end

    test "a split epic whose goal was archived is refused", ctx do
      {:ok, goal} = Tasks.create_task(ctx.backlog, %{"title" => "Epic", "type" => "goal"})
      rewrite = drafted_rewrite_fixture(ctx.run, ctx.board, %{}, rewrite: [goal_id: goal.id])
      seen = make_signable(ctx, rewrite)

      from(t in Task, where: t.id == ^goal.id)
      |> Repo.update_all(set: [archived_at: DateTime.utc_now(:second)])

      assert Imports.sign_off(ctx.scope, seen) == {:error, :goal_missing}
      assert Repo.reload!(rewrite).status == :drafted
      assert [%Task{id: id}] = board_tasks(ctx.board)
      assert id == goal.id
    end

    test "Refused while uncovered", ctx do
      seen = seen(ctx)

      for key <- ["PAY-1", "PAY-2", "PAY-3"],
          do: {:ok, _} = Imports.tick(ctx.scope, seen, key, true)

      assert Imports.sign_off(ctx.scope, seen) == {:error, :uncovered}
      nothing_written(ctx)
    end

    test "refused while an issue is unticked", ctx do
      seen = seen(ctx)
      drop_uncovered(ctx, nil)
      {:ok, _} = Imports.tick(ctx.scope, seen, "PAY-1", true)

      assert Imports.sign_off(ctx.scope, seen) == {:error, :unticked}
      nothing_written(ctx)
    end

    test "a task left out uncovers what only it cited", ctx do
      seen = make_signable(ctx)
      {:ok, _} = Imports.leave_out_task(ctx.scope, seen, 1, true)

      assert Imports.sign_off(ctx.scope, seen) == {:error, :uncovered}
      nothing_written(ctx)
    end

    test "Refused for a changed draft", ctx do
      seen = make_signable(ctx)

      from(r in Rewrite, where: r.id == ^ctx.rewrite.id)
      |> Repo.update_all(set: [draft_sha256: "sha-resubmitted"])

      assert Imports.sign_off(ctx.scope, seen) == {:error, :stale}
      nothing_written(ctx)
    end

    test "Double sign-off writes once", ctx do
      seen = make_signable(ctx)

      assert {:ok, _summary} = Imports.sign_off(ctx.scope, seen)
      tasks = board_tasks(ctx.board)
      links = Repo.aggregate(SourceLink, :count)

      assert Imports.sign_off(ctx.scope, seen) == {:error, :stale}
      assert board_tasks(ctx.board) == tasks
      assert Repo.aggregate(SourceLink, :count) == links
      assert [_one] = AuditLog.list_events([action: "import_rewrite_signed_off"], order: :asc)
    end

    test "No notification job enqueued", ctx do
      seen = make_signable(ctx)
      before = all_enqueued()

      assert {:ok, _summary} = Imports.sign_off(ctx.scope, seen)

      for worker <- @silent_workers, do: refute_enqueued(worker: worker)
      assert all_enqueued() == before
      assert Repo.aggregate(DecisionAction, :count) == 0
      assert Repo.aggregate(Notification, :count) == 0
    end

    test "nothing is put in Ready", ctx do
      seen = make_signable(ctx)
      assert {:ok, _summary} = Imports.sign_off(ctx.scope, seen)
      assert ctx.board |> board_tasks() |> Enum.all?(&(&1.column_id == ctx.backlog.id))
    end

    test "refuses a member, with an import_action_refused row", ctx do
      seen = make_signable(ctx)

      assert Imports.sign_off(ctx.member_scope, seen) == {:error, :forbidden}
      nothing_written(ctx)
      assert [refused] = AuditLog.list_events([action: "import_action_refused"], order: :asc)
      assert refused.metadata["action"] == "sign_off"
    end

    test "refuses a run struct that names another workspace than the run's own", ctx do
      seen = make_signable(ctx)
      other = org_workspace_fixture(%{id: ctx.workspace.organization_id})
      forged = %{seen | run: %{seen.run | workspace_id: other.id}}
      other_scope = page_scope(%{ctx | workspace: other}, ctx.admin)

      assert Imports.sign_off(other_scope, forged) == {:error, :stale}

      nothing_written(ctx)
    end

    test "Pull the Rug: the destination board deleted before sign-off", ctx do
      seen = make_signable(ctx)
      Repo.delete!(ctx.board)

      assert Imports.sign_off(ctx.scope, seen) == {:error, :stale}
      assert Repo.aggregate(SourceLink, :count) == 0
      assert Repo.get(Rewrite, ctx.rewrite.id) == nil
    end
  end

  # -- left out, dependencies and labels -------------------------------------------

  describe "sign_off/3 with tasks left out" do
    test "skips a task left out", ctx do
      seen = make_signable(ctx)
      {:ok, _} = Imports.leave_out_task(ctx.scope, seen, 1, true)
      {:ok, _} = Imports.mark_dropped(ctx.scope, seen, "PAY-2", nil, "Later")

      assert {:ok, summary} = Imports.sign_off(ctx.scope, seen)
      assert Map.keys(summary.task_ids) == [0]

      assert ["Payments", "Charge saved cards"] ==
               ctx.board |> board_tasks() |> Enum.map(& &1.title)
    end

    test "refuses a kept task that depends on a task left out, on that task", ctx do
      seen = make_signable(ctx)
      {:ok, _} = Imports.leave_out_task(ctx.scope, seen, 0, true)

      {:ok, _} =
        Imports.mark_dropped(ctx.scope, seen, "PAY-1", first_source_id(ctx.rewrite), "Kept")

      assert {:error, {:invalid_task, 1, changeset}} = Imports.sign_off(ctx.scope, seen)
      assert %{dependencies: ["depends on a task that is left out"]} = errors_on(changeset)
      nothing_written(ctx)
    end

    test "refuses when every task is left out", ctx do
      seen = make_signable(ctx)
      {:ok, _} = Imports.leave_out_task(ctx.scope, seen, 0, true)
      {:ok, _} = Imports.leave_out_task(ctx.scope, seen, 1, true)

      for key <- ["PAY-1", "PAY-2"],
          do: {:ok, _} = Imports.mark_dropped(ctx.scope, seen, key, nil, "Later")

      assert Imports.sign_off(ctx.scope, seen) == {:error, :nothing_to_write}
      nothing_written(ctx)
    end
  end

  describe "sign_off/3 dependencies and labels" do
    test "adds the dependencies of Jira blocks links", ctx do
      items = payment_items(%{"PAY-2" => [links: [jira_blocks("PAY-3")]]})
      rewrite = drafted_rewrite_fixture(ctx.run, ctx.board, %{}, items: items)

      # Task 0 covers PAY-3 too, and no task names a dependency itself.
      put_tasks(rewrite, fn task, _index -> Map.delete(task, "dependencies") end)
      cover_pay3_with_task0(rewrite)
      seen = make_signable(ctx, rewrite)

      assert {:ok, summary} = Imports.sign_off(ctx.scope, seen)
      charge = Repo.get!(Task, summary.task_ids[0])
      refund = Repo.get!(Task, summary.task_ids[1])
      assert charge.dependencies == [refund.identifier]
      assert charge.status == :blocked
      assert refund.dependencies == []
      assert refund.status == :open
    end

    test "reuses the board's labels and creates the others, gray", ctx do
      {:ok, backend} =
        %Label{board_id: ctx.board.id}
        |> Label.changeset(%{name: "Backend", color: :blue})
        |> Repo.insert()

      put_tasks(ctx.rewrite, fn task, index ->
        Map.put(task, "labels", if(index == 0, do: [" backend ", "Urgent"], else: ["urgent"]))
      end)

      seen = make_signable(ctx)
      assert {:ok, summary} = Imports.sign_off(ctx.scope, seen)
      assert summary.labels == 2

      labels = board_labels(ctx.board)
      assert [{"Backend", :blue}, {"Urgent", :gray}] == Enum.map(labels, &{&1.name, &1.color})
      urgent = Enum.find(labels, &(&1.name == "Urgent"))

      pairs =
        from(tl in TaskLabel,
          select: {tl.task_id, tl.label_id},
          order_by: [tl.task_id, tl.label_id]
        )
        |> Repo.all()

      assert pairs ==
               Enum.sort([
                 {summary.task_ids[0], backend.id},
                 {summary.task_ids[0], urgent.id},
                 {summary.task_ids[1], urgent.id}
               ])
    end

    test "a failed transaction writes nothing and leaves the rewrite drafted", ctx do
      put_tasks(ctx.rewrite, fn task, index ->
        task = Map.put(task, "labels", ["Urgent"])
        if index == 1, do: Map.put(task, "priority", "whenever"), else: task
      end)

      seen = make_signable(ctx)

      assert {:error, {:invalid_task, 1, changeset}} = Imports.sign_off(ctx.scope, seen)
      assert %{priority: [_message]} = errors_on(changeset)
      nothing_written(ctx)
    end
  end

  describe "sign_off/3 under concurrency" do
    test "Two processes: sign-off and a task create on the same board finish without deadlock",
         ctx do
      seen = make_signable(ctx)

      # A second session plays a task create on the board: it holds the
      # Backlog column's lock, then asks for the board's identifier lock, as
      # Kanban.Tasks.Creation does. Were sign-off to take the identifier lock
      # before the column locks, the holder would wait for it (and time out
      # after two seconds) while sign-off waits for the column.
      holder =
        ColumnLockHelpers.hold_columns(
          [ctx.backlog.id],
          300,
          ctx.board.id + @identifier_lock_offset
        )

      started = System.monotonic_time(:millisecond)
      assert {:ok, _summary} = Imports.sign_off(ctx.scope, seen)
      waited = System.monotonic_time(:millisecond) - started

      assert {:ok, {:ok, %Postgrex.Result{}}} = Elixir.Task.await(holder, 10_000)
      assert waited >= 250
      assert Repo.reload!(ctx.rewrite).status == :signed_off
    end
  end

  # -- more helpers ----------------------------------------------------------------

  # Task 0's coverage entry also cites PAY-3, as if the agent had sent it.
  defp cover_pay3_with_task0(rewrite) do
    rewrite = Repo.reload!(rewrite)
    coverage = rewrite.coverage

    tasks =
      Enum.map(coverage["coverage_map"]["tasks"], fn
        %{"task_index" => 0} = entry ->
          Map.update!(entry, "covers", &(&1 ++ [%{"key" => "PAY-3", "ids" => []}]))

        entry ->
          entry
      end)

    coverage = put_in(coverage, ["coverage_map", "tasks"], tasks)

    from(r in Rewrite, where: r.id == ^rewrite.id)
    |> Repo.update_all(set: [coverage: coverage])
  end

  # Ticks every issue.
  defp make_signable_covered(ctx, rewrite) do
    seen = seen(ctx, rewrite)

    for key <- ["PAY-1", "PAY-2", "PAY-3"],
        do: {:ok, _} = Imports.tick(ctx.scope, seen, key, true)

    seen
  end
end
