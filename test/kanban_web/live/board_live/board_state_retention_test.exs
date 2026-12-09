defmodule KanbanWeb.BoardLive.BoardStateRetentionTest do
  # Not async: sets the site setting through Application.put_env/3.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures

  alias KanbanWeb.BoardLive.BoardState

  defp socket, do: %Phoenix.LiveView.Socket{assigns: %{__changed__: %{}}}

  describe "assign_archive_retention/2" do
    test "assigns the board's period" do
      Kanban.RetentionFixtures.put_site_archived_days(45)
      board = board_fixture(user_fixture())

      assigns = BoardState.assign_archive_retention(socket(), board).assigns

      assert assigns.archive_retention_days == 45
      assert assigns.archive_retention_board_id == board.id
    end

    test "keeps the period on later loads of the same board and re-reads it for another board" do
      Kanban.RetentionFixtures.put_site_archived_days(45)
      board = board_fixture(user_fixture())
      loaded = BoardState.assign_archive_retention(socket(), board)

      Kanban.RetentionFixtures.put_site_archived_days(nil)

      assert BoardState.assign_archive_retention(loaded, board).assigns.archive_retention_days ==
               45

      other = board_fixture(user_fixture())

      assert BoardState.assign_archive_retention(loaded, other).assigns.archive_retention_days ==
               :infinity
    end
  end
end
