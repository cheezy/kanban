defmodule Kanban.Reviews.ApprovalBroadcastTest do
  @moduledoc """
  When an approval tells the open pages (D539): after its transaction has committed,
  so that a page which reads the task on hearing of it reads the committed row.
  """
  use Kanban.DataCase, async: true

  import Kanban.AgentWorkflowHelpers

  alias Kanban.Accounts.Scope
  alias Kanban.Reviews
  alias Kanban.Tasks
  alias Kanban.Telemetry.AfterCommit

  setup :setup_board

  # The dependent waits for the task in Review.
  setup ctx do
    task =
      ctx.ready
      |> create_open_task(ctx.user, %{"needs_review" => true})
      |> claim_for(ctx.user, ctx.board)

    dependent =
      create_open_task(ctx.ready, ctx.user, %{"dependencies" => [task.identifier]})

    {:ok, in_review, _hooks} =
      Tasks.AgentWorkflow.complete_task(task, ctx.user, valid_complete_params(), "Claude")

    for topic <- ["board:#{ctx.board.id}", "agents:#{ctx.board.id}"],
        do: Phoenix.PubSub.subscribe(Kanban.PubSub, topic)

    %{task: in_review, dependent: dependent, scope: Scope.for_user(ctx.user)}
  end

  # Approves inside a transaction of the caller's own, as the app's approval does.
  # `finish` gets the approval's result once it has shown that nothing was sent yet.
  defp approve_inside(ctx, finish) do
    AfterCommit.after_commit(fn ->
      Repo.transaction(fn ->
        {:ok, approved} = Reviews.approve_review(ctx.scope, ctx.task)
        refute_received {:task_completed, _task}
        refute_received {:task_updated, _dependent}
        refute_received {:agent_event, _payload}
        finish.(approved)
      end)
    end)
  end

  test "an approval tells the open pages only after its transaction has committed", ctx do
    %{task: %{id: id}, dependent: %{id: dependent_id}} = ctx
    assert Repo.reload!(ctx.dependent).status == :blocked

    assert {:ok, %{id: ^id}} = approve_inside(ctx, & &1)

    assert_received {:task_completed, %{id: ^id, status: :completed}}
    assert_received {:agent_event, %{kind: :complete, task_id: ^id}}
    assert_received {:task_updated, %{id: ^dependent_id, status: :open}}
    refute_received {:task_completed, _again}
  end

  test "an approval that is rolled back tells the open pages nothing", ctx do
    assert {:error, :changed_my_mind} =
             approve_inside(ctx, fn _approved -> Repo.rollback(:changed_my_mind) end)

    assert Repo.reload!(ctx.dependent).status == :blocked
    refute_received {:task_completed, _task}
    refute_received {:task_updated, _dependent}
    refute_received {:agent_event, _payload}
  end
end
