defmodule Kanban.LegalHolds.HeldBoardTest do
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.LabelsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Labels.TaskLabel
  alias Kanban.LegalHolds
  alias Kanban.LegalHolds.HeldBoard
  alias Kanban.Tasks.Task

  setup do
    user = user_fixture()
    board = board_fixture(user)
    open_column = column_fixture(board)
    archived_column = column_fixture(board)
    empty_column = column_fixture(board)
    task = task_fixture(open_column)
    archived = task_fixture(archived_column)

    from(t in Task, where: t.id == ^archived.id)
    |> Repo.update_all(set: [archived_at: DateTime.utc_now(:second)])

    carried = label_fixture(board)
    unused = label_fixture(board)
    Repo.insert!(%TaskLabel{task_id: task.id, label_id: carried.id})

    %{
      user: user,
      board: board,
      open_column: open_column,
      archived_column: archived_column,
      empty_column: empty_column,
      carried: carried,
      unused: unused
    }
  end

  describe "state/1" do
    test "is not held, with empty sets, for a board no hold covers", ctx do
      assert HeldBoard.state(ctx.board.id) == HeldBoard.not_held()
      assert LegalHolds.board_hold_state(ctx.board.id) == HeldBoard.not_held()
      assert HeldBoard.state("abc") == HeldBoard.not_held()
    end

    test "on a held board names the columns holding an open or archived task and the carried labels",
         ctx do
      %{board: board} = held_board_fixture(ctx.board, ctx.user)

      state = LegalHolds.board_hold_state(board.id)

      assert state.held?
      assert state.used_column_ids == MapSet.new([ctx.open_column.id, ctx.archived_column.id])
      refute MapSet.member?(state.used_column_ids, ctx.empty_column.id)
      assert state.carried_label_ids == MapSet.new([ctx.carried.id])
      refute MapSet.member?(state.carried_label_ids, ctx.unused.id)
    end

    test "is not held again once the hold is released", ctx do
      %{hold: hold} = held_board_fixture(ctx.board, ctx.user)
      assert HeldBoard.state(ctx.board.id).held?

      release_legal_hold_fixture(hold, ctx.user)
      assert HeldBoard.state(ctx.board.id) == HeldBoard.not_held()
    end
  end
end
