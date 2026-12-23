defmodule Kanban.Tasks.AgentWorkflow.ResentCompletionTest do
  @moduledoc """
  `complete_task/4` when an agent sends the same completion again while the task
  is still in Review: the review and any verdict on it stand. Beside it, the
  second completions that do open a new round.
  """
  use Kanban.DataCase, async: true

  import Kanban.AgentWorkflowHelpers

  alias Kanban.Notifications.Notification
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.AgentWorkflow
  alias Kanban.Tasks.Task

  # Every field a completion can carry, with the maps and the list the database
  # stores as JSON.
  @reported %{
    "explorer_result" => %{
      "dispatched" => true,
      "summary" => String.duplicate("a", 40),
      "duration_ms" => 1000
    },
    "reviewer_result" => %{
      "dispatched" => true,
      "summary" => String.duplicate("b", 40),
      "duration_ms" => 500,
      "acceptance_criteria_checked" => 3,
      "issues_found" => 0
    },
    "completion_notes" => "Long notes\nwith two lines",
    "review_report" => "# Report",
    "completed_by_agent" => "Claude",
    "workflow_steps" => [
      %{"name" => "implementation", "dispatched" => true, "duration_ms" => 1200}
    ]
  }

  setup :setup_board

  setup ctx do
    {:ok, _} = Kanban.Boards.add_user_to_board(ctx.board, ctx.other, :modify, ctx.user)
    task = create_open_task(ctx.ready, ctx.user, %{"needs_review" => true})
    params = Map.merge(valid_complete_params(), @reported)

    {:ok, completed, hooks} =
      task |> claim_for(ctx.user, ctx.board) |> AgentWorkflow.complete_task(ctx.user, params)

    # The first completion, an hour ago: a new round's stamp would differ.
    asked = DateTime.utc_now(:second) |> DateTime.add(-1, :hour)

    in_review =
      completed
      |> Ecto.Changeset.change(
        review_requested_at: asked,
        completion_reported_at: %{asked | microsecond: {0, 6}},
        claimed_at: DateTime.add(asked, -1, :hour),
        updated_at: DateTime.to_naive(asked)
      )
      |> Repo.update!()

    %{task: in_review, params: params, hooks: hooks}
  end

  defp complete_again(ctx, params \\ nil) do
    Task
    |> Repo.get!(ctx.task.id)
    |> AgentWorkflow.complete_task(ctx.user, params || ctx.params)
  end

  defp review_requests(task_id) do
    Notification
    |> where(event_type: :review_requested, task_id: ^task_id)
    |> Repo.aggregate(:count)
  end

  defp drag_through(ctx, columns) do
    for column <- columns,
        do: {:ok, _task} = Task |> Repo.get!(ctx.task.id) |> Tasks.move_task(column, 0)
  end

  defp minutes_ago(minutes), do: DateTime.add(DateTime.utc_now(), -minutes, :minute)

  defp history_count(%Task{id: id}),
    do: Kanban.Tasks.TaskHistory |> where(task_id: ^id) |> Repo.aggregate(:count)

  describe "the same completion sent again" do
    for verdict <- [:changes_requested, :rejected, :approved] do
      test "keeps a verdict of #{verdict}, its reviewer and its time", ctx do
        decided = set_review_status(ctx.task, unquote(verdict), ctx.other)

        assert {:already_completed, answered, _hooks} = complete_again(ctx)

        stored = Repo.reload!(ctx.task)
        assert stored.review_status == unquote(verdict)
        assert stored.reviewed_by_id == ctx.other.id
        assert stored.reviewed_at == decided.reviewed_at
        assert answered.review_status == unquote(verdict)
      end
    end

    test "changes nothing on a task still waiting for its review", ctx do
      before = Repo.reload!(ctx.task)

      assert {:already_completed, _task, _hooks} = complete_again(ctx)

      assert Repo.reload!(ctx.task) == before
    end

    test "answers with the task and the hooks of the first answer", ctx do
      assert {:already_completed, answered, hooks} = complete_again(ctx)

      assert answered.column.name == "Review"
      assert answered.assigned_to.id == ctx.user.id
      assert Enum.map(hooks, & &1.name) == Enum.map(ctx.hooks, & &1.name)
    end

    test "asks no reviewer again", ctx do
      asked = review_requests(ctx.task.id)
      assert asked > 0

      assert {:already_completed, _task, _hooks} = complete_again(ctx)

      assert review_requests(ctx.task.id) == asked
    end

    test "broadcasts nothing and records no history", ctx do
      history = history_count(ctx.task)
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{ctx.board.id}")
      Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{ctx.board.id}")

      assert {:already_completed, _task, _hooks} = complete_again(ctx)

      refute_received {:task_moved_to_review, _task}
      refute_received {:agent_event, _event}
      assert history_count(ctx.task) == history
    end

    test "is the same when it leaves out an optional field the task holds", ctx do
      set_review_status(ctx.task, :changes_requested, ctx.other)

      assert {:already_completed, answered, _hooks} =
               complete_again(ctx, Map.delete(ctx.params, "completion_notes"))

      assert answered.review_status == :changes_requested
      assert answered.completion_notes == @reported["completion_notes"]
    end

    test "is refused for someone who is not the assignee", ctx do
      assert {:error, :not_authorized} =
               Task
               |> Repo.get!(ctx.task.id)
               |> AgentWorkflow.complete_task(ctx.other, ctx.params)
    end
  end

  describe "a completion that is not the same one" do
    for {field, value} <- [
          {"completion_summary", "Did it again, with the empty list handled"},
          {"completion_notes", "Other notes"},
          {"actual_files_changed", "lib/foo.ex"},
          {"time_spent_minutes", 31},
          {"workflow_steps", []}
        ] do
      test "with another #{field} opens a new round after changes were requested", ctx do
        set_review_status(ctx.task, :changes_requested, ctx.other)

        assert {:ok, _task, _hooks} =
                 complete_again(ctx, Map.put(ctx.params, unquote(field), unquote(value)))

        stored = Repo.reload!(ctx.task)
        assert is_nil(stored.review_status)
        assert is_nil(stored.reviewed_by_id)
        assert DateTime.after?(stored.review_requested_at, ctx.task.review_requested_at)
      end
    end

    test "with a field that does not validate is refused and leaves the verdict", ctx do
      set_review_status(ctx.task, :changes_requested, ctx.other)

      assert {:error, %Ecto.Changeset{}} =
               complete_again(ctx, Map.put(ctx.params, "time_spent_minutes", -1))

      assert Repo.reload!(ctx.task).review_status == :changes_requested
    end
  end

  describe "the same words for new work" do
    test "after a return to Doing opens a new round", ctx do
      decided = set_review_status(ctx.task, :changes_requested, ctx.other)
      {:ok, _doing} = AgentWorkflow.mark_reviewed(decided, ctx.user)

      assert {:ok, again, _hooks} = complete_again(ctx)

      assert again.column_id == ctx.review.id
      assert is_nil(again.review_status)
      assert DateTime.after?(again.review_requested_at, ctx.task.review_requested_at)
    end

    for field <- [:claimed_at, :returned_to_doing_at] do
      test "in Review with #{field} after the last request opens a new round", ctx do
        ctx.task
        |> set_review_status(:changes_requested, ctx.other)
        |> Ecto.Changeset.cast(%{unquote(field) => DateTime.utc_now()}, [unquote(field)])
        |> Repo.update!()

        assert {:ok, again, _hooks} = complete_again(ctx)

        assert is_nil(again.review_status)
        assert DateTime.after?(again.review_requested_at, ctx.task.review_requested_at)
      end
    end

    # A drag into Review stamps review_requested_at after the return or the new
    # claim it follows, so that stamp alone calls the finished rework a repeat.
    test "after a drag to Doing and back into Review opens a new round", ctx do
      {:ok, doing} =
        ctx.task
        |> set_review_status(:changes_requested, ctx.other)
        |> Tasks.move_task(ctx.doing, 0)

      doing |> Ecto.Changeset.change(returned_to_doing_at: minutes_ago(10)) |> Repo.update!()
      {:ok, dragged} = doing |> Repo.reload!() |> Tasks.move_task(ctx.review, 0)
      assert dragged.review_status == :changes_requested

      assert {:ok, again, _hooks} = complete_again(ctx)

      assert is_nil(again.review_status)
      assert DateTime.after?(again.completion_reported_at, ctx.task.completion_reported_at)
    end

    test "after a new claim and a drag into Review opens a new round", ctx do
      {:ok, ready} =
        ctx.task
        |> set_review_status(:changes_requested, ctx.other)
        |> Tasks.move_task(ctx.ready, 0)

      ready
      |> Ecto.Changeset.change(status: :open, assigned_to_id: nil, claimed_at: nil)
      |> Repo.update!()
      |> claim_for(ctx.user, ctx.board)
      |> Ecto.Changeset.change(claimed_at: 10 |> minutes_ago() |> DateTime.truncate(:second))
      |> Repo.update!()
      |> Tasks.move_task(ctx.review, 0)

      assert {:ok, again, _hooks} = complete_again(ctx)
      assert is_nil(again.review_status)
    end

    # Neither drag path stamps returned_to_doing_at, which only a move from
    # Review straight to Doing does.
    test "after a drag from Done back through Doing opens a new round", ctx do
      {:ok, _done, _hooks} =
        ctx.task
        |> set_review_status(:approved, ctx.other)
        |> AgentWorkflow.mark_reviewed(ctx.other)

      drag_through(ctx, [ctx.doing, ctx.review])

      assert {:ok, again, _hooks} = complete_again(ctx)
      assert again.column_id == ctx.review.id
      assert is_nil(again.review_status)
    end

    test "after a drag to Ready and back through Doing opens a new round", ctx do
      set_review_status(ctx.task, :changes_requested, ctx.other)
      drag_through(ctx, [ctx.ready, ctx.doing, ctx.review])

      assert {:ok, again, _hooks} = complete_again(ctx)
      assert is_nil(again.review_status)
    end

    test "a repeat right after a review stamp that runs ahead of the clock is a repeat", ctx do
      ahead = :second |> DateTime.utc_now() |> DateTime.add(5, :second)
      changed = Map.put(ctx.params, "completion_summary", "Handled the empty list")
      ctx.task |> Ecto.Changeset.change(review_requested_at: ahead) |> Repo.update!()

      assert {:ok, first, _hooks} = complete_again(ctx, changed)
      assert DateTime.after?(first.review_requested_at, ahead)

      assert {:already_completed, _task, _hooks} = complete_again(ctx, changed)
    end

    test "on a task completed before that time was stored opens a new round", ctx do
      ctx.task
      |> set_review_status(:changes_requested, ctx.other)
      |> Ecto.Changeset.change(completion_reported_at: nil)
      |> Repo.update!()

      assert {:ok, again, _hooks} = complete_again(ctx)

      assert is_nil(again.review_status)
      assert again.completion_reported_at
    end

    test "after the new round, the same words again are a repeat", ctx do
      decided = set_review_status(ctx.task, :changes_requested, ctx.other)
      {:ok, _doing} = AgentWorkflow.mark_reviewed(decided, ctx.user)
      assert {:ok, again, _hooks} = complete_again(ctx)

      assert {:already_completed, repeat, _hooks} = complete_again(ctx)
      assert repeat.completion_reported_at == again.completion_reported_at
    end

    test "on a task nobody completed yet asks for its first review", ctx do
      ctx.task
      |> Ecto.Changeset.change(
        completed_by_id: nil,
        completion_reported_at: nil,
        completion_announced_at: nil
      )
      |> Repo.update!()

      assert {:ok, first, _hooks} = complete_again(ctx)

      assert first.completed_by_id == ctx.user.id
      assert DateTime.after?(first.review_requested_at, ctx.task.review_requested_at)
    end

    test "on a task that no longer needs review goes on to Done", ctx do
      ctx.task |> Ecto.Changeset.change(needs_review: false) |> Repo.update!()

      assert {:ok, done, _hooks} = complete_again(ctx)

      assert done.column_id == ctx.done.id
      assert done.status == :completed
    end
  end
end
