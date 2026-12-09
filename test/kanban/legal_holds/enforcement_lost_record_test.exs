defmodule Kanban.LegalHolds.EnforcementLostRecordTest do
  @moduledoc """
  A refusal inside an outer transaction writes its record from a supervised
  task. When that write does not finish in time, `Kanban.LegalHolds.Enforcement`
  logs the ids so the attempt still leaves a trace, and never the matter or
  reason. The timeout is application config, so this runs alone.
  """
  use Kanban.DataCase, async: false

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.TasksFixtures

  alias Kanban.LegalHolds.Enforcement

  # An entity id the audit insert cannot store: stringifying it exits, so
  # AuditLog.record_event/2 catches the failure and returns :error.
  defmodule UnstorableId do
    @moduledoc false
    defstruct []

    defimpl String.Chars do
      def to_string(_id), do: exit(:boom)
    end
  end

  setup do
    previous = Application.get_env(:kanban, Enforcement)
    Application.put_env(:kanban, Enforcement, record_timeout_ms: 0)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:kanban, Enforcement, previous),
        else: Application.delete_env(:kanban, Enforcement)
    end)

    user = user_fixture()
    board = board_fixture(user)
    task = board |> column_fixture() |> task_fixture()
    %{board: board} = held_board_fixture(board, user)
    %{user: user, board: board, task: task}
  end

  test "a record that is not written in time is logged with its ids only",
       %{user: user, board: board, task: task} do
    ctx = %{user_id: user.id, entity_type: :task, entity_id: task.id, board_id: board.id}

    log =
      capture_log(fn ->
        assert {:ok, {:error, :legal_hold}} =
                 Repo.transaction(fn ->
                   Enforcement.guard(ctx, fn -> flunk("the delete must not run") end)
                 end)
      end)

    # A zero timeout almost always ends in "timeout"; a writer that exits
    # first is logged as "exit", which is also a lost record.
    assert log =~ ~r/legal_hold_deletion_refused record lost \((timeout|exit)\)/
    assert log =~ "entity_id: #{task.id}"
    assert log =~ "board_id: #{board.id}"
    refute log =~ ~r/matter/i
    refute log =~ ~r/reason/i
  end

  test "a record whose direct write fails is logged with its ids, outside any transaction",
       %{user: user, board: board} do
    ctx = %{user_id: user.id, entity_type: :task, entity_id: %UnstorableId{}, board_id: board.id}

    log =
      capture_log(fn ->
        assert Enforcement.guard(ctx, fn -> flunk("the delete must not run") end) ==
                 {:error, :legal_hold}
      end)

    assert log =~ "legal_hold_deletion_refused record lost (not written)"
    assert log =~ "user_id: #{user.id}"
    assert log =~ "board_id: #{board.id}"
    refute log =~ ~r/matter/i
    assert deletion_refusals() == []
  end
end
