defmodule Kanban.Tasks.AgentWorkflow.UnclaimLogTest do
  @moduledoc """
  What `Kanban.Tasks.AgentWorkflow.unclaim_task/3` writes to the server log
  (D598): whether a reason was given, never the reason. Apart from
  `claiming_test.exs`, which is async, because these tests raise the global
  log level.
  """
  use Kanban.DataCase, async: false

  import ExUnit.CaptureLog
  import Kanban.AgentWorkflowHelpers

  alias Kanban.Notifications.Notification
  alias Kanban.Tasks.AgentWorkflow

  setup :setup_board

  setup do
    # config/test.exs logs at :warning.
    previous_level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: previous_level) end)
  end

  defp unclaim_log(ctx, reason) do
    claimed = ctx.ready |> create_open_task(ctx.user) |> claim_for(ctx.user, ctx.board)

    log =
      capture_log(fn ->
        assert {:ok, _unclaimed} = AgentWorkflow.unclaim_task(claimed, ctx.user, reason)
      end)

    {claimed, log}
  end

  test "claiming: an unclaim logs that a reason was given and not the reason", ctx do
    {task, log} = unclaim_log(ctx, "D598-probe-reason")

    assert log =~ "Task #{task.id} unclaimed by user #{ctx.user.id}. Reason given: true"
    refute log =~ "D598-probe"
  end

  test "claiming: the reason still reaches the notification it was written for", ctx do
    {task, _log} = unclaim_log(ctx, "D598-probe-reason")

    assert %Notification{body: "D598-probe-reason"} =
             Repo.get_by!(Notification, task_id: task.id, event_type: :task_unclaimed)
  end

  test "claiming: an unclaim with no reason logs that none was given", ctx do
    {task, log} = unclaim_log(ctx, nil)

    assert log =~ "Task #{task.id} unclaimed by user #{ctx.user.id}. Reason given: false"
  end

  test "claiming: an unclaim with an empty reason logs that none was given", ctx do
    {task, log} = unclaim_log(ctx, "")

    assert log =~ "Task #{task.id} unclaimed by user #{ctx.user.id}. Reason given: false"
  end
end
