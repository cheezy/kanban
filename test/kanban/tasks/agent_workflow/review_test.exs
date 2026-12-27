defmodule Kanban.Tasks.AgentWorkflow.ReviewTest do
  @moduledoc """
  `mark_reviewed/2` and the deprecated `mark_done/2` tests for
  `Kanban.Tasks.AgentWorkflow`. Split out of `agent_workflow_test.exs` (W2356)
  with every test moved unchanged.
  """
  use Kanban.DataCase, async: true
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.AgentSessionsFixtures
  import Kanban.AgentWorkflowHelpers
  import Kanban.WebhooksFixtures

  alias Kanban.Repo
  alias Kanban.Tasks.AgentWorkflow
  alias Kanban.Tasks.Task
  alias Kanban.Webhooks.DeliveryWorker
  alias Kanban.Webhooks.Endpoint
  alias Phoenix.PubSub

  # The agent `Kanban.AgentWorkflowHelpers.claim_for/3` claims for.
  @agent "Test Agent"

  describe "mark_reviewed/2" do
    setup ctx do
      ctx = setup_board(ctx)
      task = create_open_task(ctx.ready, ctx.user, %{"needs_review" => true})
      claimed = claim_for(task, ctx.user, ctx.board)

      {:ok, completed, _} =
        AgentWorkflow.complete_task(claimed, ctx.user, valid_complete_params(), "Claude")

      Map.put(ctx, :in_review_task, Repo.preload(completed, [:column]))
    end

    test "approved review moves the task to Done with status :completed", ctx do
      task = set_review_status(ctx.in_review_task, :approved, ctx.user)

      assert {:ok, done_task, hooks} = AgentWorkflow.mark_reviewed(task, ctx.user)

      assert done_task.column_id == ctx.done.id
      assert done_task.status == :completed
      assert done_task.completed_at
      # Post-W492: hooks is a list (consistent with /complete). For an
      # orphan task with no parent goal, the list contains after_review only.
      assert Enum.map(hooks, & &1.name) == ["after_review"]
    end

    test "approved review broadcasts {:agent_event, kind: :complete} to the agents topic", ctx do
      task = set_review_status(ctx.in_review_task, :approved, ctx.user)
      task_id = task.id

      Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{ctx.board.id}")

      assert {:ok, done_task, _hooks} = AgentWorkflow.mark_reviewed(task, ctx.user)
      assert done_task.id == task_id

      # Match this task's event on the board-scoped "agents:#{board_id}" topic (D125).
      assert_receive {:agent_event, %{kind: :complete, task_id: ^task_id}}
    end

    test "an approved review that still carries a diff reaches Done without it", ctx do
      task =
        ctx.in_review_task
        |> Ecto.Changeset.change(changed_files: [%{"path" => "lib/a.ex", "diff" => "+a"}])
        |> Repo.update!()
        |> set_review_status(:approved, ctx.user)

      assert {:ok, done_task, _hooks} = AgentWorkflow.mark_reviewed(task, ctx.user)

      assert done_task.column_id == ctx.done.id
      assert Repo.reload!(task).changed_files == []
    end

    test "a changes-requested review that still carries a diff returns to Doing without it",
         ctx do
      task =
        ctx.in_review_task
        |> Ecto.Changeset.change(changed_files: [%{"path" => "lib/a.ex", "diff" => "+a"}])
        |> Repo.update!()
        |> set_review_status(:changes_requested, ctx.user)

      assert {:ok, doing_task} = AgentWorkflow.mark_reviewed(task, ctx.user)

      assert doing_task.column_id == ctx.doing.id
      assert Repo.reload!(task).changed_files == []
    end

    test "both decisions clear a diff uploaded after the caller loaded the task", ctx do
      for {verdict, column_id} <- [approved: ctx.done.id, changes_requested: ctx.doing.id] do
        task = create_open_task(ctx.ready, ctx.user, %{"needs_review" => true})
        claimed = claim_for(task, ctx.user, ctx.board)

        {:ok, completed, _} =
          AgentWorkflow.complete_task(claimed, ctx.user, valid_complete_params(), "Claude")

        stale = completed |> Repo.preload([:column]) |> set_review_status(verdict, ctx.user)
        assert stale.changed_files == []
        upload_behind_the_struct(stale, [%{"path" => "lib/late.ex", "diff" => "+late"}])

        assert AgentWorkflow.mark_reviewed(stale, ctx.user) |> elem(0) == :ok
        reloaded = Repo.reload!(stale)
        assert reloaded.column_id == column_id
        assert reloaded.changed_files == []
      end
    end

    # Another session's committed upload, leaving the caller's struct stale.
    defp upload_behind_the_struct(%Task{id: id}, files) do
      {1, _} =
        from(t in Task, where: t.id == ^id)
        |> Repo.update_all(set: [changed_files: files])
    end

    test "changes_requested moves the task back to Doing with status :in_progress", ctx do
      task = set_review_status(ctx.in_review_task, :changes_requested, ctx.user)

      assert {:ok, doing_task} = AgentWorkflow.mark_reviewed(task, ctx.user)

      assert doing_task.column_id == ctx.doing.id
      assert doing_task.status == :in_progress
      assert doing_task.reviewed_by_id == ctx.user.id
    end

    test "a task returned to Doing keeps no completed_at", ctx do
      for verdict <- [:changes_requested, :rejected] do
        task =
          ctx.in_review_task
          |> Repo.reload!()
          |> Ecto.Changeset.change(
            column_id: ctx.review.id,
            completed_at: DateTime.utc_now(:second)
          )
          |> Repo.update!()
          |> Repo.preload(:column)
          |> set_review_status(verdict, ctx.user)

        assert {:ok, _doing_task} = AgentWorkflow.mark_reviewed(task, ctx.user)
        assert {verdict, Repo.reload!(task).completed_at} == {verdict, nil}
      end
    end

    for {verdict, name} <- [
          approved: "an approval",
          changes_requested: "a request for changes",
          rejected: "a rejection"
        ] do
      test "#{name} keeps its reviewer when someone else moves the task on", ctx do
        task = set_review_status(ctx.in_review_task, unquote(verdict), ctx.other)

        assert AgentWorkflow.mark_reviewed(task, ctx.user) |> elem(0) == :ok

        moved = Repo.reload!(task)
        assert moved.column_id != ctx.review.id
        assert moved.reviewed_by_id == ctx.other.id
        assert moved.reviewed_at == task.reviewed_at
      end
    end

    test "a verdict stored without a reviewer takes the caller", ctx do
      for verdict <- [:approved, :changes_requested] do
        completed =
          ctx.ready
          |> create_open_task(ctx.user, %{"needs_review" => true})
          |> claim_for(ctx.user, ctx.board)
          |> AgentWorkflow.complete_task(ctx.user, valid_complete_params(), "Claude")
          |> elem(1)

        task =
          completed
          |> set_review_status(verdict, ctx.other)
          |> Ecto.Changeset.change(reviewed_by_id: nil)
          |> Repo.update!()

        assert AgentWorkflow.mark_reviewed(task, ctx.user) |> elem(0) == :ok
        assert Repo.reload!(task).reviewed_by_id == ctx.user.id
      end
    end

    test "a return to Doing gives an expired claim a fresh hour", ctx do
      # The review outlasted the claim's hour; the holder's heartbeats would
      # otherwise be refused as claim_expired.
      expired =
        DateTime.utc_now() |> DateTime.add(-30 * 60, :second) |> DateTime.truncate(:second)

      task =
        ctx.in_review_task
        |> Ecto.Changeset.change(claim_expires_at: expired)
        |> Repo.update!()
        |> set_review_status(:changes_requested, ctx.user)

      assert {:ok, doing_task} = AgentWorkflow.mark_reviewed(task, ctx.user)

      remaining = DateTime.diff(doing_task.claim_expires_at, DateTime.utc_now(), :second)
      duration = AgentWorkflow.claim_duration_seconds()
      assert remaining in (duration - 5)..duration
    end

    test "a return to Doing stamps returned_to_doing_at; an approval does not", ctx do
      task = set_review_status(ctx.in_review_task, :changes_requested, ctx.user)
      assert {:ok, _doing_task} = AgentWorkflow.mark_reviewed(task, ctx.user)

      returned_at = Repo.reload!(task).returned_to_doing_at
      assert DateTime.diff(DateTime.utc_now(), returned_at) in 0..5

      other = create_open_task(ctx.ready, ctx.user, %{"needs_review" => true})
      claimed = claim_for(other, ctx.user, ctx.board)

      {:ok, completed, _} =
        AgentWorkflow.complete_task(claimed, ctx.user, valid_complete_params(), "Claude")

      approved =
        completed |> Repo.preload([:column]) |> set_review_status(:approved, ctx.user)

      assert {:ok, done_task, _hooks} = AgentWorkflow.mark_reviewed(approved, ctx.user)
      assert Repo.reload!(done_task).returned_to_doing_at == nil
    end

    # D529: without it an open agent page goes on showing the task in Review.
    test "return to Doing: the agents topic hears of it", ctx do
      for verdict <- [:changes_requested, :rejected] do
        claimed =
          ctx.ready
          |> create_open_task(ctx.user, %{"needs_review" => true})
          |> claim_for(ctx.user, ctx.board)

        {:ok, completed, _} =
          AgentWorkflow.complete_task(claimed, ctx.user, valid_complete_params(), "Claude")

        task = completed |> Repo.preload([:column]) |> set_review_status(verdict, ctx.user)
        topic = "agents:#{ctx.board.id}"
        Phoenix.PubSub.subscribe(Kanban.PubSub, topic)
        assert {:ok, _doing_task} = AgentWorkflow.mark_reviewed(task, ctx.user)

        task_id = task.id
        assert_receive {:agent_event, %{kind: :change, task_id: ^task_id}}
        Phoenix.PubSub.unsubscribe(Kanban.PubSub, topic)
      end
    end

    test "return to Doing: open pages hear of it once when a session also ends", ctx do
      ctx.user |> session_token_fixture(ctx.board) |> live_session_fixture(%{agent_name: @agent})
      task = set_review_status(ctx.in_review_task, :changes_requested, ctx.user)
      follow_everything(ctx.board)

      assert {:ok, _doing_task} = AgentWorkflow.mark_reviewed(task, ctx.user)

      assert sent() == %{
               agents: [{:session_ended, nil}, {:change, task.id}],
               board: [{:task_returned_to_doing, task.id}],
               webhooks: ["task.moved"]
             }
    end

    # Edge case: the task is approved instead.
    test "mark reviewed: an approval sends what it sends today", ctx do
      task = set_review_status(ctx.in_review_task, :approved, ctx.user)
      follow_everything(ctx.board)

      assert {:ok, _done_task, _hooks} = AgentWorkflow.mark_reviewed(task, ctx.user)

      assert sent() == %{
               agents: [{:complete, task.id}],
               board: [{:task_completed, task.id}],
               webhooks: ["task.completed"]
             }
    end

    # Edge case: the return is refused.
    test "return to Doing: a refused return sends nothing", ctx do
      reader = user_fixture()
      Kanban.Boards.add_user_to_board(ctx.board, reader, :read_only, ctx.user)
      undecided = ctx.in_review_task
      pending = %{undecided | review_status: :pending}
      sent_back = set_review_status(undecided, :changes_requested, ctx.user)
      in_ready = %{sent_back | column: ctx.ready, column_id: ctx.ready.id}
      follow_everything(ctx.board)

      for {task, user, reason} <- [
            {sent_back, ctx.other, :not_authorized},
            {sent_back, reader, :not_authorized},
            {in_ready, ctx.user, :invalid_column},
            {undecided, ctx.user, :review_not_performed},
            {pending, ctx.user, :invalid_review_status}
          ] do
        assert {:error, ^reason} = AgentWorkflow.mark_reviewed(task, user)
        assert {reason, sent()} == {reason, %{agents: [], board: [], webhooks: []}}
      end

      ctx.doing |> Ecto.Changeset.change(name: "Building") |> Repo.update!()
      assert {:error, :column_not_found} = AgentWorkflow.mark_reviewed(sent_back, ctx.user)
      assert sent() == %{agents: [], board: [], webhooks: []}
    end

    # Subscribes to the topics of `board` and gives it a webhook for every event.
    defp follow_everything(board) do
      webhook_endpoint_fixture(board, event_types: Endpoint.event_types())

      for topic <- ["agents", "board"],
          do: PubSub.subscribe(Kanban.PubSub, "#{topic}:#{board.id}")
    end

    # What was sent since `follow_everything/1`. A broadcast is delivered before it
    # returns, so there is nothing to wait for.
    defp sent do
      webhooks = for job <- all_enqueued(worker: DeliveryWorker), do: job.args["event"]
      messages = messages()

      %{
        agents: for({:agent_event, %{kind: kind, task_id: id}} <- messages, do: {kind, id}),
        board: for({event, %Task{id: id}} <- messages, do: {event, id}),
        webhooks: webhooks
      }
    end

    defp messages do
      receive do
        message -> [message | messages()]
      after
        0 -> []
      end
    end

    test "rejected moves the task back to Doing", ctx do
      task = set_review_status(ctx.in_review_task, :rejected, ctx.user)

      assert {:ok, doing_task} = AgentWorkflow.mark_reviewed(task, ctx.user)

      assert doing_task.column_id == ctx.doing.id
      assert doing_task.status == :in_progress
    end

    test "a return to Doing records the move in the task history", ctx do
      for status <- [:changes_requested, :rejected] do
        task = create_open_task(ctx.ready, ctx.user, %{"needs_review" => true})
        claimed = claim_for(task, ctx.user, ctx.board)

        {:ok, completed, _} =
          AgentWorkflow.complete_task(claimed, ctx.user, valid_complete_params(), "Claude")

        assert move_rows(task) == [{"Ready", "Doing"}, {"Doing", "Review"}]

        returned =
          completed |> Repo.preload([:column]) |> set_review_status(status, ctx.user)

        assert {:ok, _doing_task} = AgentWorkflow.mark_reviewed(returned, ctx.user)

        assert move_rows(task) == [
                 {"Ready", "Doing"},
                 {"Doing", "Review"},
                 {"Review", "Doing"}
               ]
      end
    end

    test "an approval records the move from Review to Done; a refusal records none", ctx do
      before = [{"Ready", "Doing"}, {"Doing", "Review"}]
      assert move_rows(ctx.in_review_task) == before

      assert {:error, :review_not_performed} =
               AgentWorkflow.mark_reviewed(ctx.in_review_task, ctx.user)

      approved = set_review_status(ctx.in_review_task, :approved, ctx.user)
      assert {:error, :not_authorized} = AgentWorkflow.mark_reviewed(approved, ctx.other)
      assert move_rows(approved) == before

      assert {:ok, _done_task, _hooks} = AgentWorkflow.mark_reviewed(approved, ctx.user)
      assert move_rows(approved) == before ++ [{"Review", "Done"}]
    end

    test "an approval on a board with no Done column records no move", ctx do
      ctx.done |> Ecto.Changeset.change(name: "Shipped") |> Repo.update!()
      approved = set_review_status(ctx.in_review_task, :approved, ctx.user)

      assert {:error, :column_not_found} = AgentWorkflow.mark_reviewed(approved, ctx.user)
      assert move_rows(approved) == [{"Ready", "Doing"}, {"Doing", "Review"}]
    end

    test "returns :review_not_performed when review_status is nil", ctx do
      assert {:error, :review_not_performed} =
               AgentWorkflow.mark_reviewed(ctx.in_review_task, ctx.user)
    end

    test "returns :invalid_column when the task is not in Review", ctx do
      task = create_open_task(ctx.ready, ctx.user)

      assert {:error, :invalid_column} = AgentWorkflow.mark_reviewed(task, ctx.user)
    end

    test "accepts a task in a Review column named in another case or padded", ctx do
      ctx.review |> Ecto.Changeset.change(name: " REVIEW ") |> Repo.update!()

      task =
        ctx.in_review_task
        |> set_review_status(:approved, ctx.user)
        |> Repo.preload(:column, force: true)

      assert {:ok, done_task, _hooks} = AgentWorkflow.mark_reviewed(task, ctx.user)
      assert done_task.column_id == ctx.done.id
    end

    test "returns :not_authorized when the caller is not a board member", ctx do
      # ctx.other is a real user but has no membership on ctx.board.
      task = set_review_status(ctx.in_review_task, :approved, ctx.user)

      assert {:error, :not_authorized} = AgentWorkflow.mark_reviewed(task, ctx.other)
    end

    test "returns :not_authorized when the caller is a read-only board member", ctx do
      task = set_review_status(ctx.in_review_task, :approved, ctx.user)
      Kanban.Boards.add_user_to_board(ctx.board, ctx.other, :read_only, ctx.user)

      assert {:error, :not_authorized} = AgentWorkflow.mark_reviewed(task, ctx.other)
    end

    test "approved review broadcasts task_completed", ctx do
      task = set_review_status(ctx.in_review_task, :approved, ctx.user)

      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{ctx.board.id}")

      {:ok, _, _} = AgentWorkflow.mark_reviewed(task, ctx.user)

      assert_receive {:task_completed, broadcast}
      assert broadcast.id == task.id
    end

    test "changes_requested broadcasts task_returned_to_doing", ctx do
      task = set_review_status(ctx.in_review_task, :changes_requested, ctx.user)

      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{ctx.board.id}")

      {:ok, _} = AgentWorkflow.mark_reviewed(task, ctx.user)

      assert_receive {:task_returned_to_doing, broadcast}
      assert broadcast.id == task.id
    end
  end

  describe "mark_done/2 (deprecated)" do
    setup ctx do
      ctx = setup_board(ctx)
      task = create_open_task(ctx.ready, ctx.user, %{"needs_review" => true})
      claimed = claim_for(task, ctx.user, ctx.board)

      {:ok, completed, _} =
        AgentWorkflow.complete_task(claimed, ctx.user, valid_complete_params(), "Claude")

      Map.put(ctx, :in_review_task, Repo.preload(completed, [:column]))
    end

    test "moves a Review-column task to Done with status :completed", ctx do
      assert {:ok, done_task} = AgentWorkflow.mark_done(ctx.in_review_task, ctx.user)

      assert done_task.column_id == ctx.done.id
      assert done_task.status == :completed
      assert done_task.completed_at
    end

    test "records the move from Review to Done; a refusal records none", ctx do
      before = [{"Ready", "Doing"}, {"Doing", "Review"}]

      assert {:error, :not_authorized} = AgentWorkflow.mark_done(ctx.in_review_task, ctx.other)
      assert move_rows(ctx.in_review_task) == before

      assert {:ok, _done_task} = AgentWorkflow.mark_done(ctx.in_review_task, ctx.user)
      assert move_rows(ctx.in_review_task) == before ++ [{"Review", "Done"}]
    end

    test "keeps an existing completed_at rather than overwriting it", ctx do
      past = ~U[2026-01-02 03:04:05Z]

      task =
        ctx.in_review_task
        |> Ecto.Changeset.change(completed_at: past)
        |> Repo.update!()

      assert {:ok, done_task} = AgentWorkflow.mark_done(task, ctx.user)

      assert done_task.completed_at == past
      assert Repo.get!(Kanban.Tasks.Task, task.id).completed_at == past
    end

    test "returns :invalid_column when the task is not in Review", ctx do
      task = create_open_task(ctx.ready, ctx.user)

      assert {:error, :invalid_column} = AgentWorkflow.mark_done(task, ctx.user)
    end

    test "accepts a task in a Review column named in another case or padded", ctx do
      ctx.review |> Ecto.Changeset.change(name: "review\t") |> Repo.update!()
      task = Repo.preload(ctx.in_review_task, :column, force: true)

      assert {:ok, done_task} = AgentWorkflow.mark_done(task, ctx.user)
      assert done_task.column_id == ctx.done.id
    end

    test "returns :not_authorized when the caller is not a board member", ctx do
      assert {:error, :not_authorized} = AgentWorkflow.mark_done(ctx.in_review_task, ctx.other)
    end

    test "returns :not_authorized when the caller is a read-only board member", ctx do
      Kanban.Boards.add_user_to_board(ctx.board, ctx.other, :read_only, ctx.user)

      assert {:error, :not_authorized} = AgentWorkflow.mark_done(ctx.in_review_task, ctx.other)
    end
  end

  defp move_rows(task) do
    from(h in Kanban.Tasks.TaskHistory,
      where: h.task_id == ^task.id and h.type == :move,
      order_by: h.id,
      select: {h.from_column, h.to_column}
    )
    |> Repo.all()
  end
end
