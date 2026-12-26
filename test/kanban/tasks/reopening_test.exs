defmodule Kanban.Tasks.ReopeningTest do
  @moduledoc """
  What a task gives up when it is reopened, what it keeps, and what its history
  keeps for it (`Kanban.Tasks.Reopening`, D525). Each path that reopens a task has
  its own case beside that path's tests.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.AgentWorkflowHelpers

  alias Kanban.Accounts.Scope
  alias Kanban.Agents
  alias Kanban.Agents.LatestActivity
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.AgentWorkflow
  alias Kanban.Tasks.ClaimHolder
  alias Kanban.Tasks.Reopening
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim

  setup :setup_board

  @agent "Claude Opus 5.6"
  @claim_fields [:claimed_at, :claim_expires_at, :claimed_by_agent, :last_signal_at]

  defp in_column(task), do: Task |> Repo.get!(task.id) |> Repo.preload(:column)

  defp set(task, changes), do: task |> Ecto.Changeset.change(changes) |> Repo.update!()

  defp complete(task, ctx, agent \\ @agent) do
    params = Map.put(valid_complete_params(), "completed_by_agent", agent)

    {:ok, _task, _hooks} =
      task |> in_column() |> AgentWorkflow.complete_task(ctx.user, params, agent)

    in_column(task)
  end

  # A task an agent claimed and completed, approved by the board's owner.
  defp approved(ctx) do
    task =
      ctx.ready
      |> create_open_task(ctx.user, %{"needs_review" => true})
      |> claim_for(ctx.user, ctx.board)
      |> complete(ctx)
      |> set_review_status(:approved, ctx.other)

    {:ok, _task, _hooks} = task |> in_column() |> AgentWorkflow.mark_reviewed(ctx.user)
    in_column(task)
  end

  defp drag(task, column) do
    {:ok, _task} = task |> in_column() |> Tasks.move_task(column, 0)
    in_column(task)
  end

  defp outcomes(task) do
    for row <- Tasks.get_task_with_history!(task.id).task_histories,
        row.type in [:completion, :review],
        do: Map.take(row, [:type, :agent_name, :from_user_id, :review_status, :inserted_at])
  end

  test "the history shows the first completion and review of a reopened task", ctx do
    task = approved(ctx)
    rows_before = Tasks.get_task_with_history!(task.id).task_histories
    drag(task, ctx.doing)

    assert [completion, review] = task |> outcomes() |> Enum.sort_by(& &1.type)

    assert completion == %{
             type: :completion,
             agent_name: @agent,
             from_user_id: ctx.user.id,
             review_status: nil,
             inserted_at: naive(task.completed_at)
           }

    assert review == %{
             type: :review,
             agent_name: nil,
             from_user_id: ctx.other.id,
             review_status: :approved,
             inserted_at: naive(task.reviewed_at)
           }

    kept = Tasks.get_task_with_history!(task.id).task_histories
    assert rows_before -- kept == []
  end

  defp naive(time), do: time |> DateTime.to_naive() |> NaiveDateTime.truncate(:second)

  test "each round leaves its own rows, and a move between open columns leaves none", ctx do
    task = approved(ctx)
    task |> drag(ctx.doing) |> drag(ctx.ready)
    assert length(outcomes(task)) == 2

    task |> drag(ctx.done) |> drag(ctx.ready)
    assert length(outcomes(task)) == 2

    task |> claim_for(ctx.user, ctx.board) |> complete(ctx) |> drag(ctx.done) |> drag(ctx.ready)
    assert task |> outcomes() |> Enum.frequencies_by(& &1.type) == %{completion: 2, review: 1}
  end

  test "complete after reopening records the new agent", ctx do
    claimed = ctx |> approved() |> drag(ctx.ready) |> claim_for(ctx.user, ctx.board)
    assert %{completed_by_agent: nil, completed_by_id: nil, review_status: nil} = claimed

    # The new work waits for a review of its own.
    assert %{completed_by_agent: "Codex", review_status: nil} =
             again = complete(claimed, ctx, "Codex")

    assert again.completed_by_id == ctx.user.id
    assert again.column_id == ctx.review.id

    completions = for %{type: :completion} = row <- outcomes(again), do: row.agent_name
    assert completions == [@agent]
  end

  test "the notes, the reports, the assignee and the review request stay", ctx do
    task = ctx |> approved() |> set(%{review_notes: "Well done", completion_notes: "Notes"})
    reopened = drag(task, ctx.doing)

    kept = [
      :review_notes,
      :completion_notes,
      :completion_summary,
      :time_spent_minutes,
      :assigned_to_id,
      :review_requested_at,
      :completion_reported_at,
      :completion_announced_at
    ]

    assert Map.take(reopened, kept) == Map.take(task, kept)
    assert reopened.review_notes == "Well done"
  end

  describe "the earlier report" do
    @report [:completion_notes, :review_report, :workflow_steps, :explorer_result]

    defp with_report(task) do
      set(task, %{
        review_notes: "Add a test",
        completion_notes: "First notes",
        review_report: "First report",
        workflow_steps: [%{"name" => "explorer"}],
        explorer_result: %{"dispatched" => true}
      })
    end

    test "a completion after a reopening clears the parts it does not send", ctx do
      again =
        ctx
        |> approved()
        |> with_report()
        # As a task completed before that column existed.
        |> set(%{completion_reported_at: nil})
        |> drag(ctx.ready)
        |> claim_for(ctx.user, ctx.board)
        |> complete(ctx, "Codex")

      sent = valid_complete_params()
      unsent = Enum.reject(@report, &Map.has_key?(sent, Atom.to_string(&1)))
      assert :completion_notes in unsent and :review_report in unsent

      assert Map.take(again, [:review_notes | unsent]) ==
               Map.take(%Task{}, [:review_notes | unsent])

      assert again.completion_summary == sent["completion_summary"]
    end

    test "a completion after a reopening keeps what it sends, even when it is the same", ctx do
      task =
        ctx |> approved() |> with_report() |> drag(ctx.ready) |> claim_for(ctx.user, ctx.board)

      params = Map.put(valid_complete_params(), "completion_notes", "First notes")

      assert {:ok, _task, _hooks} =
               task |> in_column() |> AgentWorkflow.complete_task(ctx.user, params, @agent)

      assert in_column(task).completion_notes == "First notes"
    end

    test "a completion after requested changes still changes only what it sends", ctx do
      sent_back =
        ctx.ready
        |> create_open_task(ctx.user, %{"needs_review" => true})
        |> claim_for(ctx.user, ctx.board)
        |> complete(ctx)
        |> set_review_status(:changes_requested, ctx.other)
        |> with_report()

      {:ok, _task} = sent_back |> in_column() |> AgentWorkflow.mark_reviewed(ctx.user)
      again = complete(sent_back, ctx)

      assert %{completion_notes: "First notes", review_notes: "Add a test"} = again
    end
  end

  describe "a completion a review refused" do
    # Completed by @agent, sent back for changes and still held by it, in Doing.
    defp sent_back(ctx) do
      task =
        ctx.ready
        |> create_open_task(ctx.user, %{"needs_review" => true})
        |> claim_for(ctx.user, ctx.board)
        |> complete(ctx)
        |> set_review_status(:changes_requested, ctx.other)
        |> set(%{review_notes: "Add a test"})

      {:ok, _task} = task |> in_column() |> AgentWorkflow.mark_reviewed(ctx.user)
      in_column(task)
    end

    defp release(task, ctx) do
      {:ok, _task} = task |> in_column() |> AgentWorkflow.unclaim_task(ctx.user, nil)
      in_column(task)
    end

    defp claim_as(task, ctx, agent) do
      {:ok, _task, _hook} =
        AgentWorkflow.claim_next_task([], ctx.user, ctx.board.id, task.identifier, agent)

      in_column(task)
    end

    test "a task released after a review sent it back and then finished by hand names nobody",
         ctx do
      task = sent_back(ctx)
      released = release(task, ctx)

      assert %{completed_by_agent: nil, completed_by_id: nil} = released
      # Whoever works on it next still reads the verdict and the notes.
      assert %{review_status: :changes_requested, review_notes: "Add a test"} = released

      assert %{status: :completed, completed_by_agent: nil, completed_by_id: nil} =
               drag(released, ctx.done)

      assert [completion] = outcomes(task)
      assert %{type: :completion, agent_name: @agent} = completion
      assert completion.from_user_id == ctx.user.id
      assert completion.inserted_at == naive(task.completion_reported_at)
    end

    test "a task another agent took over and a person finished names nobody", ctx do
      # Dragged to Ready, so no release cleared it: the claim does.
      dragged = ctx |> sent_back() |> set(%{assigned_to_id: nil}) |> drag(ctx.ready)
      assert dragged.completed_by_agent == @agent

      taken = claim_as(dragged, ctx, "Codex")
      assert %{completed_by_agent: nil, completed_by_id: nil, claimed_by_agent: "Codex"} = taken
      assert [%{type: :completion, agent_name: @agent}] = outcomes(taken)

      in_review = drag(taken, ctx.review)
      {:ok, _task} = Tasks.mark_done(in_review, ctx.user)

      assert %{status: :completed, completed_by_agent: nil, completed_by_id: nil} =
               in_column(taken)
    end

    test "the wall says the agent that holds the task moved it to Review, not the earlier one",
         ctx do
      task = sent_back(ctx)
      set(task, %{review_requested_at: :second |> DateTime.utc_now() |> DateTime.add(-60)})
      taken = task |> release(ctx) |> claim_as(ctx, "Codex")
      review_entries = fn -> for %{kind: :review} = e <- latest_activity(ctx), do: e.name end

      assert review_entries.() == []
      drag(taken, ctx.review)
      assert review_entries.() == ["Codex"]
    end

    defp latest_activity(ctx),
      do: LatestActivity.merge([], Agents.fetch_tasks(scope: Scope.for_user(ctx.user)))

    test "the agent that keeps the task keeps its name until it completes it again", ctx do
      task = sent_back(ctx)
      assert task.completed_by_agent == @agent
      assert %{completed_by_agent: @agent} = complete(task, ctx)
      assert outcomes(task) == []
    end

    test "the next agent's completion keeps the review's notes, as the same agent's does", ctx do
      again =
        ctx |> sent_back() |> release(ctx) |> claim_as(ctx, "Codex") |> complete(ctx, "Codex")

      assert %{completed_by_agent: "Codex", review_notes: "Add a test"} = again
    end

    test "a task released while it waited in Review starts again without the earlier report",
         ctx do
      waiting =
        ctx.ready
        |> create_open_task(ctx.user, %{"needs_review" => true})
        |> claim_for(ctx.user, ctx.board)
        |> complete(ctx)
        |> set(%{review_notes: "Add a test", completion_notes: "First notes"})

      released = release(waiting, ctx)
      assert released.completed_by_agent == @agent

      again = released |> claim_as(ctx, "Codex") |> complete(ctx, "Codex")

      assert %{completed_by_agent: "Codex", review_notes: nil, completion_notes: nil} = again
      assert [%{type: :completion, agent_name: @agent}] = outcomes(again)
    end

    test "a completion no review refused keeps its agent when the task is released" do
      for status <- [nil, :pending, :approved] do
        task = %Task{completed_by_agent: @agent, completed_by_id: 1, review_status: status}
        assert Reopening.give_up(task) == %{}
      end
    end

    test "taking over a task nobody completed writes no history", ctx do
      task = create_open_task(ctx.ready, ctx.user)
      claim_as(task, ctx, "Codex")
      assert outcomes(task) == []
    end
  end

  describe "the review paths" do
    # The agent still has to read the verdict and the notes.
    test "a review that asks for changes keeps the verdict and the notes in Doing", ctx do
      task =
        ctx.ready
        |> create_open_task(ctx.user, %{"needs_review" => true})
        |> claim_for(ctx.user, ctx.board)
        |> complete(ctx)
        |> set_review_status(:changes_requested, ctx.other)
        |> set(%{review_notes: "Add a test"})

      {:ok, _task} = task |> in_column() |> AgentWorkflow.mark_reviewed(ctx.user)

      assert %{
               status: :in_progress,
               review_status: :changes_requested,
               review_notes: "Add a test",
               claimed_at: %DateTime{}
             } = returned = in_column(task)

      assert returned.reviewed_by_id == ctx.other.id
      assert returned.completed_by_agent == @agent
      assert outcomes(task) == []
    end

    test "an approval keeps the completion and the verdict", ctx do
      assert %{status: :completed, completed_by_agent: @agent, review_status: :approved} =
               task = approved(ctx)

      assert outcomes(task) == []
    end
  end

  describe "the claim" do
    test "a finished claim is cleared and the task can be claimed again", ctx do
      task = approved(ctx)
      reopened = drag(task, ctx.ready)

      assert Map.take(reopened, @claim_fields) == Map.new(@claim_fields, &{&1, nil})
      assert reopened.assigned_to_id == ctx.user.id

      claimed = claim_for(reopened, ctx.user, ctx.board)
      assert %{status: :in_progress, claimed_at: %DateTime{}} = claimed
      assert completed = complete(claimed, ctx)
      assert %{completed_by_agent: @agent, review_status: nil} = completed
    end

    test "an agent still at work keeps its claim when its task is completed and reopened by hand",
         ctx do
      task = ctx.ready |> create_open_task(ctx.user) |> claim_for(ctx.user, ctx.board)
      claim_id = TaskClaim.latest_id(task.id)
      reopened = task |> drag(ctx.done) |> drag(ctx.doing)

      assert Map.take(reopened, @claim_fields) == task |> in_column() |> Map.take(@claim_fields)
      assert reopened.claimed_at
      assert ClaimHolder.check(reopened, ctx.user, claim_id, DateTime.utc_now()) == :ok
      assert %{completed_by_agent: @agent} = complete(reopened, ctx)
    end

    test "which claims are over" do
      now = DateTime.utc_now()
      ago = &DateTime.add(now, -&1, :minute)

      running = %Task{
        status: :completed,
        claimed_at: ago.(30),
        claim_expires_at: DateTime.add(now, 30, :minute)
      }

      cleared? = fn times ->
        running |> struct(times) |> Reopening.cleared_fields(:open) |> Map.has_key?(:claimed_at)
      end

      refute cleared?.(%{})
      assert cleared?.(%{claim_expires_at: ago.(1)})
      assert cleared?.(%{claim_expires_at: nil})
      assert cleared?.(%{claimed_at: nil})
      assert cleared?.(%{completion_reported_at: ago.(10)})
      assert cleared?.(%{completion_reported_at: ago.(30)})
      # Reported before this claim, or before the work was sent back.
      refute cleared?.(%{completion_reported_at: ago.(40)})
      refute cleared?.(%{completion_reported_at: ago.(20), returned_to_doing_at: ago.(10)})
    end
  end

  test "cleared_fields/2 is empty unless the status leaves completed" do
    for status <- Ecto.Enum.values(Task, :status), new <- Ecto.Enum.values(Task, :status) do
      cleared = Reopening.cleared_fields(%Task{status: status}, new)
      assert cleared != %{} == (status == :completed and new != :completed)
    end
  end

  test "a task completed by nobody known leaves no history row for it", ctx do
    task = ctx.doing |> create_open_task(user_fixture()) |> drag(ctx.done) |> drag(ctx.doing)
    assert outcomes(task) == []
  end
end
