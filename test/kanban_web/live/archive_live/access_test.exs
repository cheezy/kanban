defmodule KanbanWeb.ArchiveLive.AccessTest do
  @moduledoc """
  Tests for `KanbanWeb.ArchiveLive.Access`: the viewer's access assigns on the
  Archive view, and reading them again after the board's members change.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures

  alias Kanban.Accounts.Scope
  alias KanbanWeb.ArchiveLive.Access

  defp socket(assigns),
    do: %Phoenix.LiveView.Socket{assigns: Map.put(assigns, :__changed__, %{})}

  defp access_assigns(level),
    do: %{} |> socket() |> Access.assign_access(level) |> Map.get(:assigns)

  describe "assign_access/2" do
    test "owner, modify, read-only and no access" do
      assert %{user_access: :owner, can_modify: true, is_owner: true} =
               access_assigns(:owner)

      assert %{user_access: :modify, can_modify: true, is_owner: false} =
               access_assigns(:modify)

      assert %{user_access: :read_only, can_modify: false, is_owner: false} =
               access_assigns(:read_only)

      assert %{user_access: nil, can_modify: false, is_owner: false} =
               access_assigns(nil)
    end
  end

  describe "refresh/1" do
    test "follows a downgrade and a removal made after the access was first read" do
      owner = user_fixture()
      member = user_fixture()
      board = board_fixture(owner)
      {:ok, _} = Kanban.Boards.add_user_to_board(board, member, :modify, owner)

      sock =
        %{board: board, current_scope: Scope.for_user(member)}
        |> socket()
        |> Access.assign_access(:modify)

      {:ok, _} = Kanban.Boards.update_user_access(board, member, :read_only, owner)
      assert %{user_access: :read_only, can_modify: false} = Access.refresh(sock).assigns

      {:ok, _} = Kanban.Boards.remove_user_from_board(board, member, owner)
      assert %{user_access: nil, can_modify: false} = Access.refresh(sock).assigns
    end
  end
end
