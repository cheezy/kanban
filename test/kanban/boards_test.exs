defmodule Kanban.BoardsTest do
  use Kanban.DataCase

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.DevicesFixtures, only: [device_fixture: 1]
  import Kanban.GoalProgressFixtures
  import Kanban.LegalHoldsFixtures, only: [held_board_fixture: 2]
  import Kanban.TasksFixtures
  import Kanban.OrganizationsFixtures, only: [organization_fixture: 0]
  import Kanban.TelemetryHelpers

  import Kanban.WorkspacesFixtures,
    only: [
      join_board_organization: 2,
      org_workspace_fixture: 1,
      place_board_in_workspace: 1,
      remove_personal_workspace: 1
    ]

  alias Kanban.Accounts.Scope
  alias Kanban.Boards
  alias Kanban.Boards.Board
  alias Kanban.Boards.BoardUser
  alias Kanban.Notifications
  alias Kanban.Notifications.Notification
  alias Kanban.Tasks
  alias Kanban.Workspaces
  alias Kanban.Workspaces.Workspace
  alias KanbanWeb.AvatarPalette

  describe "user_has_boards?/1" do
    test "returns false for a user with no board memberships" do
      user = user_fixture()
      refute Boards.user_has_boards?(user)
    end

    test "returns true when the user owns at least one board" do
      user = user_fixture()
      _ = board_fixture(user, %{name: "Owned board"})
      assert Boards.user_has_boards?(user)
    end

    test "is scoped to the given user — another user's boards do not leak in" do
      owner = user_fixture()
      other = user_fixture()
      _ = board_fixture(owner, %{name: "Owner's board"})
      refute Boards.user_has_boards?(other)
    end

    test "returns false for any non-user argument" do
      refute Boards.user_has_boards?(nil)
      refute Boards.user_has_boards?(%{})
    end
  end

  describe "list_boards/1" do
    test "returns all boards for a specific user" do
      user1 = user_fixture()
      user2 = user_fixture()

      board1 = board_fixture(user1, %{name: "User 1 Board 1"})
      board2 = board_fixture(user1, %{name: "User 1 Board 2"})
      _board3 = board_fixture(user2, %{name: "User 2 Board"})

      boards = Boards.list_boards(user1)

      assert length(boards) == 2
      assert Enum.any?(boards, &(&1.id == board1.id))
      assert Enum.any?(boards, &(&1.id == board2.id))
    end

    test "returns boards ordered by most recent first" do
      user = user_fixture()

      _board1 = board_fixture(user, %{name: "First Board"})
      _board2 = board_fixture(user, %{name: "Second Board"})
      _board3 = board_fixture(user, %{name: "Third Board"})

      boards = Boards.list_boards(user)

      assert length(boards) == 3
      # Verify boards are ordered by inserted_at descending
      assert Enum.at(boards, 0).inserted_at >= Enum.at(boards, 1).inserted_at
      assert Enum.at(boards, 1).inserted_at >= Enum.at(boards, 2).inserted_at
    end

    test "returns empty list when user has no boards" do
      user = user_fixture()
      boards = Boards.list_boards(user)

      assert boards == []
    end
  end

  describe "get_board/2" do
    test "returns {:ok, board} when board belongs to the user" do
      user = user_fixture()
      board = board_fixture(user)

      assert {:ok, fetched_board} = Boards.get_board(board.id, user)
      assert fetched_board.id == board.id
      assert fetched_board.name == board.name
    end

    test "returns {:error, :not_found} when board does not exist" do
      user = user_fixture()

      assert {:error, :not_found} = Boards.get_board(999_999, user)
    end

    test "returns {:error, :not_found} when board belongs to a different user" do
      user1 = user_fixture()
      user2 = user_fixture()
      board = board_fixture(user1)

      assert {:error, :not_found} = Boards.get_board(board.id, user2)
    end

    test "accepts string ID and converts to integer" do
      user = user_fixture()
      board = board_fixture(user)

      assert {:ok, fetched_board} = board.id |> Integer.to_string() |> Boards.get_board(user)
      assert fetched_board.id == board.id
    end

    test "returns {:error, :not_found} for invalid string ID" do
      user = user_fixture()

      assert {:error, :not_found} = Boards.get_board("not_a_number", user)
    end

    test "returns {:error, :not_found} for string ID with trailing characters" do
      user = user_fixture()
      board = board_fixture(user)

      assert {:error, :not_found} = Boards.get_board("#{board.id}abc", user)
    end

    test "returns {:error, :not_found} for ids past the bigint range instead of raising" do
      user = user_fixture()
      max = 9_223_372_036_854_775_807

      for id <- ["99999999999999999999", Integer.to_string(max + 1), max + 1] do
        assert {:error, :not_found} = Boards.get_board(id, user)
      end
    end

    test "returns {:error, :not_found} for nil, zero, negative and non-integer ids" do
      user = user_fixture()

      for id <- [nil, 0, -1, "0", "-1", "", 1.5] do
        assert {:error, :not_found} = Boards.get_board(id, user)
      end
    end

    test "accepts the largest bigint id and finds nothing" do
      user = user_fixture()

      assert {:error, :not_found} = Boards.get_board(9_223_372_036_854_775_807, user)
      assert {:error, :not_found} = Boards.get_board("9223372036854775807", user)
    end

    test "non-member can access read-only board" do
      owner = user_fixture()
      non_member = user_fixture()
      board = board_fixture(owner, %{name: "Public Board"})
      {:ok, board} = Boards.update_board(board, %{read_only: true}, owner)

      assert {:ok, fetched_board} = Boards.get_board(board.id, non_member)
      assert fetched_board.id == board.id
      assert fetched_board.user_access == nil
    end

    test "non-member cannot access private board" do
      owner = user_fixture()
      non_member = user_fixture()
      board = board_fixture(owner, %{name: "Private Board"})

      assert {:error, :not_found} = Boards.get_board(board.id, non_member)
    end
  end

  describe "get_board!/2" do
    test "returns the board when it belongs to the user" do
      user = user_fixture()
      board = board_fixture(user)

      fetched_board = Boards.get_board!(board.id, user)

      assert fetched_board.id == board.id
      assert fetched_board.name == board.name
    end

    test "raises when board does not exist" do
      user = user_fixture()

      assert_raise Ecto.NoResultsError, fn ->
        Boards.get_board!(999_999, user)
      end
    end

    test "raises when board belongs to a different user" do
      user1 = user_fixture()
      user2 = user_fixture()
      board = board_fixture(user1)

      assert_raise Ecto.NoResultsError, fn ->
        Boards.get_board!(board.id, user2)
      end
    end

    test "accepts string ID and converts to integer" do
      user = user_fixture()
      board = board_fixture(user)

      # Pass ID as string
      fetched_board = Integer.to_string(board.id) |> Boards.get_board!(user)

      assert fetched_board.id == board.id
      assert fetched_board.name == board.name
    end

    test "raises when string ID is not a valid integer" do
      user = user_fixture()

      assert_raise Ecto.NoResultsError, fn ->
        Boards.get_board!("not_a_number", user)
      end
    end

    test "raises when string ID has trailing characters" do
      user = user_fixture()
      board = board_fixture(user)

      assert_raise Ecto.NoResultsError, fn ->
        Boards.get_board!("#{board.id}abc", user)
      end
    end

    test "non-member can access read-only board" do
      owner = user_fixture()
      non_member = user_fixture()
      board = board_fixture(owner, %{name: "Public Board"})

      # Make the board read-only
      {:ok, board} = Boards.update_board(board, %{read_only: true}, owner)

      # Non-member should be able to access it with user_access: nil
      fetched_board = Boards.get_board!(board.id, non_member)
      assert fetched_board.id == board.id
      assert fetched_board.user_access == nil
    end

    test "non-member cannot access private board" do
      owner = user_fixture()
      non_member = user_fixture()
      board = board_fixture(owner, %{name: "Private Board"})

      # Board is private by default (read_only: false)
      assert_raise Ecto.NoResultsError, fn ->
        Boards.get_board!(board.id, non_member)
      end
    end

    test "member gets their user_access regardless of read_only flag" do
      owner = user_fixture()
      member = user_fixture()
      board = board_fixture(owner, %{name: "Board"})

      # Add member with read_only access
      {:ok, _} = Boards.add_user_to_board(board, member, :read_only, owner)

      # Make board read-only
      {:ok, board} = Boards.update_board(board, %{read_only: true}, owner)

      # Member should get their actual access level
      fetched_board = Boards.get_board!(board.id, member)
      assert fetched_board.user_access == :read_only

      # Owner should still be owner
      owner_board = Boards.get_board!(board.id, owner)
      assert owner_board.user_access == :owner
    end
  end

  describe "create_board/2 workspace placement" do
    test "puts the board in the caller's personal workspace, never one from attrs" do
      user = user_fixture()
      other = user_fixture()
      other_workspace = Workspaces.get_personal_workspace(other)

      for attrs <- [
            %{name: "Placed", workspace_id: other_workspace.id},
            %{"name" => "Placed", "workspace_id" => other_workspace.id}
          ] do
        assert {:ok, board} = Boards.create_board(user, attrs)
        assert board.workspace_id == Workspaces.get_personal_workspace(user).id
      end
    end

    test "create_ai_optimized_board/2 ignores a workspace_id in attrs too" do
      user = user_fixture()
      other_workspace = Workspaces.get_personal_workspace(user_fixture())

      assert {:ok, board} =
               Boards.create_ai_optimized_board(user, %{
                 name: "AI Board",
                 workspace_id: other_workspace.id
               })

      assert board.workspace_id == Workspaces.get_personal_workspace(user).id
    end

    test "creates the personal workspace first for a user who has none" do
      user = remove_personal_workspace(user_fixture())

      assert {:ok, board} = Boards.create_board(user, %{name: "First"})

      assert %Workspace{id: workspace_id} =
               Workspaces.get_personal_workspace(user)

      assert board.workspace_id == workspace_id
    end

    test "an invalid board creates nothing, not even the workspace" do
      user = remove_personal_workspace(user_fixture())

      assert {:error, %Ecto.Changeset{}} = Boards.create_board(user, %{name: nil})
      assert Workspaces.get_personal_workspace(user) == nil
    end
  end

  describe "create_board/2" do
    test "creates a board with valid attributes" do
      user = user_fixture()
      attrs = %{name: "My Board", description: "My board description"}

      assert {:ok, %Board{} = board} = Boards.create_board(user, attrs)
      assert board.name == "My Board"
      assert board.description == "My board description"
      # Verify user is owner
      assert Boards.get_user_access(board.id, user.id) == :owner
    end

    test "creates a board without description" do
      user = user_fixture()
      attrs = %{name: "My Board"}

      assert {:ok, %Board{} = board} = Boards.create_board(user, attrs)
      assert board.name == "My Board"
      assert is_nil(board.description)
    end

    test "returns error changeset when name is missing" do
      user = user_fixture()
      attrs = %{description: "Description only"}

      assert {:error, %Ecto.Changeset{} = changeset} = Boards.create_board(user, attrs)
      assert %{name: ["can't be blank"]} = errors_on(changeset)
    end

    test "returns error changeset when name is empty" do
      user = user_fixture()
      attrs = %{name: "", description: "Description"}

      assert {:error, %Ecto.Changeset{} = changeset} = Boards.create_board(user, attrs)
      assert %{name: ["can't be blank"]} = errors_on(changeset)
    end

    test "returns error changeset when name is too long" do
      user = user_fixture()
      long_name = String.duplicate("a", 51)
      attrs = %{name: long_name}

      assert {:error, %Ecto.Changeset{} = changeset} = Boards.create_board(user, attrs)
      assert %{name: ["should be at most 50 character(s)"]} = errors_on(changeset)
    end
  end

  describe "update_board/2" do
    test "updates the board with valid attributes" do
      user = user_fixture()
      board = board_fixture(user, %{name: "Old Name", description: "Old Description"})

      attrs = %{name: "New Name", description: "New Description"}

      assert {:ok, %Board{} = updated_board} = Boards.update_board(board, attrs, user)
      assert updated_board.id == board.id
      assert updated_board.name == "New Name"
      assert updated_board.description == "New Description"
    end

    test "updates only the name" do
      user = user_fixture()
      board = board_fixture(user, %{name: "Old Name", description: "Description"})

      attrs = %{name: "New Name"}

      assert {:ok, %Board{} = updated_board} = Boards.update_board(board, attrs, user)
      assert updated_board.name == "New Name"
      assert updated_board.description == "Description"
    end

    test "updates only the description" do
      user = user_fixture()
      board = board_fixture(user, %{name: "Name1", description: "Old Description"})

      attrs = %{description: "New Description"}

      assert {:ok, %Board{} = updated_board} = Boards.update_board(board, attrs, user)
      assert updated_board.name == "Name1"
      assert updated_board.description == "New Description"
    end

    test "returns error changeset when name is invalid" do
      user = user_fixture()
      board = board_fixture(user)

      attrs = %{name: ""}

      assert {:error, %Ecto.Changeset{} = changeset} = Boards.update_board(board, attrs, user)
      assert %{name: ["can't be blank"]} = errors_on(changeset)
    end

    test "returns error changeset when name is too long" do
      user = user_fixture()
      board = board_fixture(user)

      long_name = String.duplicate("a", 256)
      attrs = %{name: long_name}

      assert {:error, %Ecto.Changeset{} = changeset} = Boards.update_board(board, attrs, user)
      assert %{name: ["should be at most 50 character(s)"]} = errors_on(changeset)
    end
  end

  describe "delete_board/2" do
    test "delete_board/2 refuses a held board, and a non-owner still gets :unauthorized first" do
      owner = user_fixture()
      stranger = user_fixture()
      %{board: board, hold: hold} = owner |> board_fixture() |> held_board_fixture(owner)

      assert Boards.delete_board(board, stranger) == {:error, :unauthorized}
      assert Kanban.LegalHoldsFixtures.deletion_refusals() == []

      assert Boards.delete_board(board, owner) == {:error, :legal_hold}
      assert Repo.get(Board, board.id)

      assert [event] = Kanban.LegalHoldsFixtures.deletion_refusals()
      assert event.metadata["entity_type"] == "board"
      assert event.metadata["hold_ids"] == [hold.id]
    end

    test "deletes the board" do
      user = user_fixture()
      board = board_fixture(user)

      assert {:ok, %Board{}} = Boards.delete_board(board, user)
      assert_raise Ecto.NoResultsError, fn -> Boards.get_board!(board.id, user) end
    end

    test "broadcasts members_changed on the board topic once it is deleted" do
      user = user_fixture()
      board = board_fixture(user)
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{board.id}")

      assert {:ok, %Board{}} = Boards.delete_board(board, user)

      board_id = board.id
      assert_receive {Kanban.Boards, :members_changed, ^board_id}
    end

    test "a refused deletion broadcasts nothing" do
      owner = user_fixture()
      board = board_fixture(owner)
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{board.id}")

      assert {:error, :unauthorized} = Boards.delete_board(board, user_fixture())

      refute_receive {Kanban.Boards, :members_changed, _board_id}, 50
    end

    test "deleted board is removed from user's board list" do
      user = user_fixture()
      board1 = board_fixture(user, %{name: "Board 1"})
      board2 = board_fixture(user, %{name: "Board 2"})

      assert length(Boards.list_boards(user)) == 2

      Boards.delete_board(board1, user)

      boards = Boards.list_boards(user)
      assert length(boards) == 1
      assert hd(boards).id == board2.id
    end
  end

  describe "change_board/2" do
    test "returns a board changeset" do
      user = user_fixture()
      board = board_fixture(user)

      assert %Ecto.Changeset{} = changeset = Boards.change_board(board)
      assert changeset.data == board
    end

    test "returns a changeset with changes" do
      user = user_fixture()
      board = board_fixture(user)

      attrs = %{name: "New Name"}
      changeset = Boards.change_board(board, attrs)

      assert %Ecto.Changeset{} = changeset
      assert changeset.changes.name == "New Name"
    end
  end

  describe "cascade deletion" do
    test "board_users are deleted when user is deleted" do
      user = user_fixture()
      board1 = board_fixture(user)
      board2 = board_fixture(user)

      # Verify boards exist and user has access
      assert Boards.get_board!(board1.id, user)
      assert Boards.get_board!(board2.id, user)

      # Delete the user - this deletes board_users but not boards
      Repo.delete(user)

      # Boards still exist but without the user relationship
      assert Repo.get(Board, board1.id)
      assert Repo.get(Board, board2.id)
    end
  end

  describe "get_user_access/2" do
    test "returns the access level for a user with owner access" do
      user = user_fixture()
      board = board_fixture(user)

      assert Boards.get_user_access(board.id, user.id) == :owner
    end

    test "returns the access level for a user with read_only access" do
      owner = user_fixture()
      board = board_fixture(owner)
      reader = user_fixture()

      {:ok, _} = Boards.add_user_to_board(board, reader, :read_only, owner)

      assert Boards.get_user_access(board.id, reader.id) == :read_only
    end

    test "returns the access level for a user with modify access" do
      owner = user_fixture()
      board = board_fixture(owner)
      collaborator = user_fixture()

      {:ok, _} = Boards.add_user_to_board(board, collaborator, :modify, owner)

      assert Boards.get_user_access(board.id, collaborator.id) == :modify
    end

    test "returns nil when user has no access to board" do
      user1 = user_fixture()
      user2 = user_fixture()
      board = board_fixture(user1)

      assert Boards.get_user_access(board.id, user2.id) == nil
    end
  end

  describe "owner?/2" do
    test "returns true when user is owner" do
      user = user_fixture()
      board = board_fixture(user)

      assert Boards.owner?(board, user) == true
    end

    test "returns false when user has read_only access" do
      owner = user_fixture()
      board = board_fixture(owner)
      reader = user_fixture()

      {:ok, _} = Boards.add_user_to_board(board, reader, :read_only, owner)

      assert Boards.owner?(board, reader) == false
    end

    test "returns false when user has modify access" do
      owner = user_fixture()
      board = board_fixture(owner)
      collaborator = user_fixture()

      {:ok, _} = Boards.add_user_to_board(board, collaborator, :modify, owner)

      assert Boards.owner?(board, collaborator) == false
    end

    test "returns false when user has no access" do
      user1 = user_fixture()
      user2 = user_fixture()
      board = board_fixture(user1)

      assert Boards.owner?(board, user2) == false
    end
  end

  describe "can_modify?/2" do
    test "returns true when user is owner" do
      user = user_fixture()
      board = board_fixture(user)

      assert Boards.can_modify?(board, user) == true
    end

    test "returns true when user has modify access" do
      owner = user_fixture()
      board = board_fixture(owner)
      collaborator = user_fixture()

      {:ok, _} = Boards.add_user_to_board(board, collaborator, :modify, owner)

      assert Boards.can_modify?(board, collaborator) == true
    end

    test "returns false when user has read_only access" do
      owner = user_fixture()
      board = board_fixture(owner)
      reader = user_fixture()

      {:ok, _} = Boards.add_user_to_board(board, reader, :read_only, owner)

      assert Boards.can_modify?(board, reader) == false
    end

    test "returns false when user has no access" do
      user1 = user_fixture()
      user2 = user_fixture()
      board = board_fixture(user1)

      assert Boards.can_modify?(board, user2) == false
    end
  end

  describe "add_user_to_board/3" do
    test "prevents adding a second owner to a board" do
      owner = user_fixture()
      board = board_fixture(owner)
      new_user = user_fixture()

      assert {:error, changeset} = Boards.add_user_to_board(board, new_user, :owner, owner)
      assert "board already has an owner" in errors_on(changeset).board_id
    end

    test "refuses a disabled account, read from the database, and adds nothing" do
      owner = user_fixture()
      board = board_fixture(owner)
      user = user_fixture()

      user
      |> Kanban.Accounts.User.disabled_changeset(DateTime.utc_now(:second))
      |> Repo.update!()

      # `user` is the struct loaded before the disable.
      assert {:error, :user_disabled} = Boards.add_user_to_board(board, user, :modify, owner)
      refute board |> Boards.list_board_users() |> Enum.any?(&(&1.user.id == user.id))
    end

    test "adds a user with read_only access" do
      owner = user_fixture()
      board = board_fixture(owner)
      reader = user_fixture()

      assert {:ok, board_user} = Boards.add_user_to_board(board, reader, :read_only, owner)
      assert board_user.access == :read_only

      # Verify user can see the board
      assert Boards.get_board!(board.id, reader)
    end

    test "adds a user with modify access" do
      owner = user_fixture()
      board = board_fixture(owner)
      collaborator = user_fixture()

      assert {:ok, board_user} = Boards.add_user_to_board(board, collaborator, :modify, owner)
      assert board_user.access == :modify

      # Verify user can see the board
      assert Boards.get_board!(board.id, collaborator)
    end

    test "returns error when adding duplicate user" do
      owner = user_fixture()
      board = board_fixture(owner)
      reader = user_fixture()

      {:ok, _} = Boards.add_user_to_board(board, reader, :read_only, owner)

      assert {:error, changeset} = Boards.add_user_to_board(board, reader, :modify, owner)
      assert %{board_id: ["has already been taken"]} = errors_on(changeset)
    end

    test "board appears in user's board list after being added" do
      owner = user_fixture()
      board = board_fixture(owner)
      reader = user_fixture()

      # Reader has no boards initially
      assert Boards.list_boards(reader) == []

      {:ok, _} = Boards.add_user_to_board(board, reader, :read_only, owner)

      # Reader now sees the board
      boards = Boards.list_boards(reader)
      assert length(boards) == 1
      assert hd(boards).id == board.id
    end
  end

  describe ":members_changed broadcast" do
    setup do
      owner = user_fixture()
      board = board_fixture(owner)
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{board.id}")
      %{owner: owner, board: board, member: user_fixture()}
    end

    test "adding, changing and removing a member broadcast the board id", ctx do
      board_id = ctx.board.id

      {:ok, _} = Boards.add_user_to_board(ctx.board, ctx.member, :read_only, ctx.owner)
      assert_receive {Boards, :members_changed, ^board_id}

      {:ok, _} = Boards.update_user_access(ctx.board, ctx.member, :modify, ctx.owner)
      assert_receive {Boards, :members_changed, ^board_id}

      {:ok, _} = Boards.remove_user_from_board(ctx.board, ctx.member, ctx.owner)
      assert_receive {Boards, :members_changed, ^board_id}
    end

    test "a refused or failed membership write broadcasts nothing", ctx do
      outsider = user_fixture()

      assert {:error, :unauthorized} =
               Boards.add_user_to_board(ctx.board, ctx.member, :modify, outsider)

      assert {:error, :not_found} =
               Boards.remove_user_from_board(ctx.board, ctx.member, ctx.owner)

      assert {:error, %Ecto.Changeset{}} =
               Boards.add_user_to_board(ctx.board, ctx.member, :owner, ctx.owner)

      assert {:error, :owner_required} =
               Boards.remove_user_from_board(ctx.board, ctx.owner, ctx.owner)

      assert {:error, :owner_required} =
               Boards.update_user_access(ctx.board, ctx.owner, :read_only, ctx.owner)

      refute_receive {Boards, :members_changed, _}, 50
    end
  end

  describe "remove_user_from_board/2" do
    test "refuses to remove the owner and changes nothing" do
      owner = user_fixture()
      board = board_fixture(owner)
      task = board |> column_fixture() |> task_fixture(%{assigned_to_id: owner.id})
      create_tokens(owner, board, 1)

      assert {:error, :owner_required} = Boards.remove_user_from_board(board, owner, owner)

      assert Boards.owner?(board, owner)
      assert [%Board{}] = Boards.list_boards(owner)
      assert Kanban.Repo.get!(Kanban.Tasks.Task, task.id).assigned_to_id == owner.id
      assert [%{revoked_at: nil}] = Kanban.ApiTokens.list_api_tokens(board)
    end

    test "unassigns the removed user from the board's open tasks only" do
      owner = user_fixture()
      member = user_fixture()
      other_member = user_fixture()
      board = board_fixture(owner)
      other_board = board_fixture(owner)
      column = column_fixture(board)
      other_column = column_fixture(other_board)

      for b <- [board, other_board], u <- [member, other_member] do
        {:ok, _} = Boards.add_user_to_board(b, u, :modify, owner)
      end

      open = task_fixture(column, %{assigned_to_id: member.id})
      archived = task_fixture(column, %{assigned_to_id: member.id})
      {:ok, _} = Tasks.archive_task(archived)
      elsewhere = task_fixture(other_column, %{assigned_to_id: member.id})
      someone_else = task_fixture(column, %{assigned_to_id: other_member.id})

      {:ok, _} = Boards.remove_user_from_board(board, member, owner)

      assignee = fn task -> Kanban.Repo.get!(Kanban.Tasks.Task, task.id).assigned_to_id end
      assert assignee.(open) == nil
      assert assignee.(archived) == member.id
      assert assignee.(elsewhere) == member.id
      assert assignee.(someone_else) == other_member.id
    end

    test "a refused removal unassigns nothing" do
      owner = user_fixture()
      member = user_fixture()
      board = board_fixture(owner)
      {:ok, _} = Boards.add_user_to_board(board, member, :modify, owner)
      task = board |> column_fixture() |> task_fixture(%{assigned_to_id: member.id})

      assert {:error, :unauthorized} = Boards.remove_user_from_board(board, member, member)
      assert Kanban.Repo.get!(Kanban.Tasks.Task, task.id).assigned_to_id == member.id
    end

    test "removes a user from a board" do
      owner = user_fixture()
      board = board_fixture(owner)
      reader = user_fixture()

      {:ok, _} = Boards.add_user_to_board(board, reader, :read_only, owner)

      # Verify user can see the board
      assert Boards.get_board!(board.id, reader)

      assert {:ok, _} = Boards.remove_user_from_board(board, reader, owner)

      # Verify user can no longer see the board
      assert_raise Ecto.NoResultsError, fn ->
        Boards.get_board!(board.id, reader)
      end
    end

    test "returns error when user is not on the board" do
      owner = user_fixture()
      board = board_fixture(owner)
      other_user = user_fixture()

      assert {:error, :not_found} = Boards.remove_user_from_board(board, other_user, owner)
    end

    test "board is removed from user's board list after being removed" do
      owner = user_fixture()
      board = board_fixture(owner)
      reader = user_fixture()

      {:ok, _} = Boards.add_user_to_board(board, reader, :read_only, owner)

      # Reader sees the board
      assert length(Boards.list_boards(reader)) == 1

      {:ok, _} = Boards.remove_user_from_board(board, reader, owner)

      # Reader no longer sees the board
      assert Boards.list_boards(reader) == []
    end

    test "ends the goals the removed user follows on that board only" do
      owner = user_fixture()
      member = user_fixture()
      board = board_fixture(owner)
      other_board = board_fixture(owner)
      {:ok, _} = Boards.add_user_to_board(board, member, :modify, owner)
      {:ok, _} = Boards.add_user_to_board(other_board, member, :modify, owner)
      scope = Scope.for_user(member)
      phone = device_fixture(scope)
      lost = goal_follow_fixture(scope, phone, board: board)
      kept = goal_follow_fixture(scope, phone, board: other_board)

      {:ok, _} = Boards.remove_user_from_board(board, member, owner)

      assert %{ended_at: %DateTime{}, message_due_at: %DateTime{}} = reload_follow(lost)
      assert is_nil(reload_follow(kept).ended_at)
    end

    test "a refused removal keeps the goals the owner follows" do
      owner = user_fixture()
      board = board_fixture(owner)
      scope = Scope.for_user(owner)
      follow = goal_follow_fixture(scope, device_fixture(scope), board: board)

      assert {:error, :owner_required} = Boards.remove_user_from_board(board, owner, owner)

      assert is_nil(reload_follow(follow).ended_at)
    end

    test "revokes the removed user's board-scoped API tokens (W1430)" do
      owner = user_fixture()
      board = board_fixture(owner)
      member = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, member, :modify, owner)

      {:ok, {token, _plain}} =
        Kanban.ApiTokens.create_api_token(member, board, %{
          name: "M",
          agent_model: "claude",
          agent_version: "v1",
          agent_purpose: "x"
        })

      refute token.revoked_at

      assert {:ok, _} = Boards.remove_user_from_board(board, member, owner)

      assert Kanban.Repo.get!(Kanban.ApiTokens.ApiToken, token.id).revoked_at
    end
  end

  describe "update_user_access/3" do
    test "refuses to demote the owner and changes nothing" do
      owner = user_fixture()
      board = board_fixture(owner)
      create_tokens(owner, board, 1)

      for access <- [:modify, :read_only] do
        assert {:error, :owner_required} = Boards.update_user_access(board, owner, access, owner)
      end

      assert Boards.owner?(board, owner)
      assert [%{revoked_at: nil}] = Kanban.ApiTokens.list_api_tokens(board)
    end

    test "re-saving the owner as owner changes nothing" do
      owner = user_fixture()
      board = board_fixture(owner)

      assert {:ok, %BoardUser{access: :owner}} =
               Boards.update_user_access(board, owner, :owner, owner)

      assert Boards.owner?(board, owner)
    end

    test "updates a user's access from read_only to modify" do
      owner = user_fixture()
      board = board_fixture(owner)
      user = user_fixture()

      {:ok, _} = Boards.add_user_to_board(board, user, :read_only, owner)
      assert Boards.get_user_access(board.id, user.id) == :read_only

      assert {:ok, board_user} = Boards.update_user_access(board, user, :modify, owner)
      assert board_user.access == :modify
      assert Boards.get_user_access(board.id, user.id) == :modify
    end

    test "updates a user's access from modify to read_only" do
      owner = user_fixture()
      board = board_fixture(owner)
      user = user_fixture()

      {:ok, _} = Boards.add_user_to_board(board, user, :modify, owner)
      assert Boards.get_user_access(board.id, user.id) == :modify

      assert {:ok, board_user} = Boards.update_user_access(board, user, :read_only, owner)
      assert board_user.access == :read_only
      assert Boards.get_user_access(board.id, user.id) == :read_only
    end

    test "prevents updating a user's access to owner when board already has an owner" do
      owner = user_fixture()
      board = board_fixture(owner)
      user = user_fixture()

      {:ok, _} = Boards.add_user_to_board(board, user, :modify, owner)

      assert {:error, changeset} = Boards.update_user_access(board, user, :owner, owner)
      assert "board already has an owner" in errors_on(changeset).board_id
    end

    test "returns error when user is not on the board" do
      owner = user_fixture()
      board = board_fixture(owner)
      other_user = user_fixture()

      assert {:error, :not_found} = Boards.update_user_access(board, other_user, :modify, owner)
    end

    test "downgrading to read_only revokes the user's board-scoped API tokens (W1430)" do
      owner = user_fixture()
      board = board_fixture(owner)
      member = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, member, :modify, owner)

      {:ok, {token, _plain}} =
        Kanban.ApiTokens.create_api_token(member, board, %{
          name: "M",
          agent_model: "claude",
          agent_version: "v1",
          agent_purpose: "x"
        })

      assert {:ok, _} = Boards.update_user_access(board, member, :read_only, owner)
      assert Kanban.Repo.get!(Kanban.ApiTokens.ApiToken, token.id).revoked_at
    end

    test "upgrading from read_only to modify leaves the user's API tokens active (W1430)" do
      owner = user_fixture()
      board = board_fixture(owner)
      member = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, member, :read_only, owner)

      {:ok, {token, _plain}} =
        Kanban.ApiTokens.create_api_token(member, board, %{
          name: "M",
          agent_model: "claude",
          agent_version: "v1",
          agent_purpose: "x"
        })

      assert {:ok, _} = Boards.update_user_access(board, member, :modify, owner)
      refute Kanban.Repo.get!(Kanban.ApiTokens.ApiToken, token.id).revoked_at
    end
  end

  describe "membership notifications" do
    setup do
      owner = user_fixture()
      %{owner: owner, board: board_fixture(owner), member: user_fixture()}
    end

    test "adding a user notifies them once with their access level", ctx do
      assert {:ok, %BoardUser{access: :modify}} =
               Boards.add_user_to_board(ctx.board, ctx.member, :modify, ctx.owner)

      assert [%Notification{} = row] = access_rows()
      assert row.user_id == ctx.member.id
      assert row.board_id == ctx.board.id
      assert row.title == ctx.board.name
      assert row.url_path == "/boards/#{ctx.board.id}"
      assert row.metadata == %{"change" => "added", "access" => "modify", "tokens_revoked" => 0}
    end

    test "removing a user with two active tokens tells them both were revoked", ctx do
      {:ok, _} = Boards.add_user_to_board(ctx.board, ctx.member, :modify, ctx.owner)
      create_tokens(ctx.member, ctx.board, 2)

      assert {:ok, %BoardUser{}} =
               Boards.remove_user_from_board(ctx.board, ctx.member, ctx.owner)

      assert [%Notification{} = removed] = access_rows("removed")
      assert removed.user_id == ctx.member.id
      assert removed.board_id == nil
      assert removed.url_path == "/boards"
      assert removed.metadata == %{"change" => "removed", "tokens_revoked" => 2}

      # The removal notice outlives the membership; the add notice does not.
      assert [%Notification{id: id}] =
               ctx.member |> Scope.for_user() |> Notifications.list_notifications()

      assert id == removed.id
    end

    test "removing a user with no tokens reports a count of zero", ctx do
      {:ok, _} = Boards.add_user_to_board(ctx.board, ctx.member, :read_only, ctx.owner)
      {:ok, _} = Boards.remove_user_from_board(ctx.board, ctx.member, ctx.owner)

      assert [%Notification{metadata: %{"tokens_revoked" => 0}}] = access_rows("removed")
    end

    test "a downgrade to read_only names the level and reports revoked tokens", ctx do
      {:ok, _} = Boards.add_user_to_board(ctx.board, ctx.member, :modify, ctx.owner)
      create_tokens(ctx.member, ctx.board, 1)

      assert {:ok, %BoardUser{access: :read_only}} =
               Boards.update_user_access(ctx.board, ctx.member, :read_only, ctx.owner)

      assert [%Notification{user_id: user_id, board_id: board_id, metadata: metadata}] =
               access_rows("access_changed")

      assert user_id == ctx.member.id
      assert board_id == ctx.board.id

      assert metadata == %{
               "change" => "access_changed",
               "access" => "read_only",
               "tokens_revoked" => 1
             }
    end

    test "an upgrade from read_only to modify reports no revoked tokens", ctx do
      {:ok, _} = Boards.add_user_to_board(ctx.board, ctx.member, :read_only, ctx.owner)
      create_tokens(ctx.member, ctx.board, 1)

      {:ok, _} = Boards.update_user_access(ctx.board, ctx.member, :modify, ctx.owner)

      assert [%Notification{metadata: metadata}] = access_rows("access_changed")

      assert metadata == %{
               "change" => "access_changed",
               "access" => "modify",
               "tokens_revoked" => 0
             }
    end

    test "re-saving the same level notifies nobody", ctx do
      {:ok, _} = Boards.add_user_to_board(ctx.board, ctx.member, :modify, ctx.owner)

      assert {:ok, %BoardUser{access: :modify}} =
               Boards.update_user_access(ctx.board, ctx.member, :modify, ctx.owner)

      assert access_rows("access_changed") == []
    end

    test "re-saving read_only that still revokes tokens notifies with the count", ctx do
      {:ok, _} = Boards.add_user_to_board(ctx.board, ctx.member, :read_only, ctx.owner)
      create_tokens(ctx.member, ctx.board, 1)

      {:ok, _} = Boards.update_user_access(ctx.board, ctx.member, :read_only, ctx.owner)

      assert [%Notification{metadata: %{"tokens_revoked" => 1}}] = access_rows("access_changed")
    end

    test "two successive revoking re-saves of read_only both notify", ctx do
      {:ok, _} = Boards.add_user_to_board(ctx.board, ctx.member, :read_only, ctx.owner)

      for _ <- 1..2 do
        create_tokens(ctx.member, ctx.board, 1)
        {:ok, _} = Boards.update_user_access(ctx.board, ctx.member, :read_only, ctx.owner)
      end

      assert [%Notification{}, %Notification{}] = access_rows("access_changed")
    end

    test "a refused change to the owner's own row notifies nobody", ctx do
      assert {:error, :owner_required} =
               Boards.update_user_access(ctx.board, ctx.owner, :modify, ctx.owner)

      assert {:error, :owner_required} =
               Boards.remove_user_from_board(ctx.board, ctx.owner, ctx.owner)

      assert access_rows() == []
    end

    test "a non-owner gets an error and nobody is notified", ctx do
      {:ok, _} = Boards.add_user_to_board(ctx.board, ctx.member, :modify, ctx.owner)
      Repo.delete_all(Notification)
      other = user_fixture()

      assert {:error, :unauthorized} =
               Boards.add_user_to_board(ctx.board, other, :modify, ctx.member)

      assert {:error, :unauthorized} =
               Boards.update_user_access(ctx.board, ctx.member, :read_only, ctx.member)

      assert {:error, :unauthorized} =
               Boards.remove_user_from_board(ctx.board, ctx.member, other)

      assert access_rows() == []
    end

    test "a failed add or a missing member notifies nobody", ctx do
      {:ok, _} = Boards.add_user_to_board(ctx.board, ctx.member, :modify, ctx.owner)
      Repo.delete_all(Notification)
      other = user_fixture()

      assert {:error, %Ecto.Changeset{}} =
               Boards.add_user_to_board(ctx.board, ctx.member, :read_only, ctx.owner)

      assert {:error, :not_found} =
               Boards.update_user_access(ctx.board, other, :modify, ctx.owner)

      assert {:error, :not_found} = Boards.remove_user_from_board(ctx.board, other, ctx.owner)

      assert access_rows() == []
    end

    test "re-adding a removed user notifies them again", ctx do
      {:ok, _} = Boards.add_user_to_board(ctx.board, ctx.member, :modify, ctx.owner)
      {:ok, _} = Boards.remove_user_from_board(ctx.board, ctx.member, ctx.owner)
      {:ok, _} = Boards.add_user_to_board(ctx.board, ctx.member, :modify, ctx.owner)

      assert length(access_rows("added")) == 2
    end
  end

  defp access_rows(change \\ nil) do
    Notification
    |> where(event_type: :board_access_changed)
    |> order_by(:id)
    |> Repo.all()
    |> Enum.filter(&(is_nil(change) or &1.metadata["change"] == change))
  end

  defp create_tokens(user, board, count) do
    for n <- 1..count do
      {:ok, {_token, _plain}} =
        Kanban.ApiTokens.create_api_token(user, board, %{
          name: "Token #{n}",
          agent_model: "claude",
          agent_version: "v1",
          agent_purpose: "x"
        })
    end
  end

  describe "list_boards/1 with shared access" do
    test "returns boards shared with user" do
      owner = user_fixture()
      reader = user_fixture()

      _board1 = board_fixture(owner, %{name: "Owner's Board"})
      board2 = board_fixture(owner, %{name: "Shared Board"})

      {:ok, _} = Boards.add_user_to_board(board2, reader, :read_only, owner)

      boards = Boards.list_boards(reader)

      assert length(boards) == 1
      assert hd(boards).id == board2.id
      assert hd(boards).name == "Shared Board"
    end

    test "returns both owned and shared boards" do
      user1 = user_fixture()
      user2 = user_fixture()

      owned_board = board_fixture(user1, %{name: "My Board"})
      other_board = board_fixture(user2, %{name: "Shared with Me"})

      {:ok, _} = Boards.add_user_to_board(other_board, user1, :modify, user2)

      boards = Boards.list_boards(user1)

      assert length(boards) == 2
      board_ids = Enum.map(boards, & &1.id)
      assert owned_board.id in board_ids
      assert other_board.id in board_ids
    end
  end

  describe "create_ai_optimized_board/2" do
    test "creates board with ai_optimized_board flag set" do
      user = user_fixture()
      {:ok, board} = Boards.create_ai_optimized_board(user, %{name: "AI Board"})

      assert board.ai_optimized_board == true
      assert board.name == "AI Board"
    end

    test "creates five default columns in correct order" do
      user = user_fixture()
      {:ok, board} = Boards.create_ai_optimized_board(user, %{name: "AI Board"})

      column_names = Enum.map(board.columns, & &1.name)
      assert column_names == ["Backlog", "Ready", "Doing", "Review", "Done"]
    end

    test "sets user as owner" do
      user = user_fixture()
      {:ok, board} = Boards.create_ai_optimized_board(user, %{name: "AI Board"})

      assert Boards.owner?(board, user)
      assert Boards.get_user_access(board.id, user.id) == :owner
    end

    test "returns error when name is missing" do
      user = user_fixture()
      assert {:error, %Ecto.Changeset{}} = Boards.create_ai_optimized_board(user, %{})
    end

    test "returns error when name is too long" do
      user = user_fixture()
      long_name = String.duplicate("a", 256)

      assert {:error, %Ecto.Changeset{}} =
               Boards.create_ai_optimized_board(user, %{name: long_name})
    end

    test "works with default empty attrs" do
      user = user_fixture()
      assert {:error, %Ecto.Changeset{}} = Boards.create_ai_optimized_board(user)
    end
  end

  describe "list_board_users/1" do
    test "returns users with their access levels" do
      owner = user_fixture()
      board = board_fixture(owner)

      users = Boards.list_board_users(board)

      assert length(users) == 1
      assert hd(users).access == :owner
      assert hd(users).user.id == owner.id
    end

    test "returns multiple users sorted by access priority" do
      owner = user_fixture()
      board = board_fixture(owner)
      modify_user = user_fixture()
      read_only_user = user_fixture()

      {:ok, _} = Boards.add_user_to_board(board, read_only_user, :read_only, owner)
      {:ok, _} = Boards.add_user_to_board(board, modify_user, :modify, owner)

      users = Boards.list_board_users(board)

      assert length(users) == 3
      access_levels = Enum.map(users, & &1.access)
      assert access_levels == [:owner, :modify, :read_only]
    end

    test "sorts alphabetically by email within same access level" do
      owner = user_fixture()
      board = board_fixture(owner)

      user_b = user_fixture(%{email: "bravo@example.com"})
      user_a = user_fixture(%{email: "alpha@example.com"})

      {:ok, _} = Boards.add_user_to_board(board, user_b, :read_only, owner)
      {:ok, _} = Boards.add_user_to_board(board, user_a, :read_only, owner)

      users = Boards.list_board_users(board)
      read_only_users = Enum.filter(users, &(&1.access == :read_only))

      emails = Enum.map(read_only_users, & &1.user.email)
      assert emails == ["alpha@example.com", "bravo@example.com"]
    end

    test "returns only users for the specified board" do
      owner = user_fixture()
      board1 = board_fixture(owner)
      board2 = board_fixture(owner)
      other_user = user_fixture()

      {:ok, _} = Boards.add_user_to_board(board2, other_user, :modify, owner)

      users = Boards.list_board_users(board1)
      assert length(users) == 1
      assert hd(users).user.id == owner.id
    end
  end

  describe "search_board_members/4" do
    setup do
      owner =
        named_user("Owner Person", "owner-#{System.unique_integer([:positive])}@example.com")

      board = board_fixture(owner)
      ada = named_user("Ada Lovelace", "ada-#{System.unique_integer([:positive])}@example.com")
      bob = named_user("Bob Builder", "bob-#{System.unique_integer([:positive])}@calc.test")
      {:ok, _} = Boards.add_user_to_board(board, ada, :modify, owner)
      {:ok, _} = Boards.add_user_to_board(board, bob, :read_only, owner)
      %{owner: owner, board: board, ada: ada, bob: bob}
    end

    test "matches the name case-insensitively", %{owner: owner, board: board, ada: ada} do
      assert {:ok, [%{id: id, name: "Ada Lovelace", email: email}]} =
               owner |> Scope.for_user() |> Boards.search_board_members(board, "aDA lOV", 10)

      assert {id, email} == {ada.id, ada.email}
    end

    test "matches the email case-insensitively", %{owner: owner, board: board, bob: bob} do
      assert {:ok, [%{id: id}]} =
               owner |> Scope.for_user() |> Boards.search_board_members(board, "CALC.TEST", 10)

      assert id == bob.id
    end

    test "an empty query returns members ordered by display name",
         %{owner: owner, board: board, ada: ada, bob: bob} do
      assert {:ok, results} =
               owner |> Scope.for_user() |> Boards.search_board_members(board, "  ", 10)

      assert Enum.map(results, & &1.id) == [ada.id, bob.id, owner.id]
    end

    test "returns at most the given limit", %{owner: owner, board: board} do
      assert {:ok, [_one]} =
               owner |> Scope.for_user() |> Boards.search_board_members(board, "", 1)

      assert {:ok, [_, _]} =
               owner |> Scope.for_user() |> Boards.search_board_members(board, "", 2)
    end

    test "clamps the limit to 1..20", %{owner: owner, board: board} do
      for _ <- 1..22 do
        {:ok, _} = Boards.add_user_to_board(board, user_fixture(), :read_only, owner)
      end

      scope = Scope.for_user(owner)
      assert {:ok, [_one]} = Boards.search_board_members(scope, board, "", 0)
      assert {:ok, [_one]} = Boards.search_board_members(scope, board, "", -5)
      assert {:ok, results} = Boards.search_board_members(scope, board, "", 100)
      assert length(results) == 20
    end

    test "never returns users from another board", %{owner: owner, board: board} do
      other_owner =
        named_user("Ada Other", "ada-other-#{System.unique_integer([:positive])}@example.com")

      _other_board = board_fixture(other_owner)

      assert {:ok, results} =
               owner |> Scope.for_user() |> Boards.search_board_members(board, "ada", 10)

      refute Enum.any?(results, &(&1.id == other_owner.id))
      assert length(results) == 1
    end

    test "never returns a disabled member", %{owner: owner, board: board, ada: ada} do
      {:ok, _} = Kanban.Accounts.disable_user(ada, admin_fixture())

      assert {:ok, []} =
               owner |> Scope.for_user() |> Boards.search_board_members(board, "ada", 10)
    end

    test "treats % and _ in the query literally", %{owner: owner, board: board} do
      scope = Scope.for_user(owner)
      assert {:ok, []} = Boards.search_board_members(scope, board, "%", 10)
      assert {:ok, []} = Boards.search_board_members(scope, board, "a_a", 10)
      assert {:ok, []} = Boards.search_board_members(scope, board, "\\", 10)
    end

    test "a read-only member may search", %{board: board, bob: bob, ada: ada} do
      assert {:ok, [%{id: id}]} =
               bob |> Scope.for_user() |> Boards.search_board_members(board, "ada", 10)

      assert id == ada.id
    end

    test "refuses a non-member, even on a public read-only board", %{board: board} do
      stranger = user_fixture()

      assert {:error, :unauthorized} =
               stranger |> Scope.for_user() |> Boards.search_board_members(board, "", 10)

      public = board |> Ecto.Changeset.change(read_only: true) |> Kanban.Repo.update!()
      assert {:ok, %Board{}} = Boards.get_board(public.id, stranger)

      assert {:error, :unauthorized} =
               stranger |> Scope.for_user() |> Boards.search_board_members(public, "", 10)
    end

    test "refuses a nil scope", %{board: board} do
      assert {:error, :unauthorized} = Boards.search_board_members(nil, board, "", 10)
    end
  end

  describe "members_among/2" do
    test "returns only the given ids that belong to the board" do
      owner = user_fixture()
      board = board_fixture(owner)
      member = user_fixture()
      outsider = user_fixture()
      _outsiders_board = board_fixture(outsider)
      {:ok, _} = Boards.add_user_to_board(board, member, :read_only, owner)

      results = Boards.members_among(board.id, [member.id, outsider.id, owner.id, -1])

      assert results |> Enum.map(& &1.id) |> Enum.sort() == Enum.sort([member.id, owner.id])
      assert Enum.all?(results, &Map.has_key?(&1, :email))
    end

    test "keeps disabled members by default and drops them with active_only: true" do
      owner = user_fixture()
      board = board_fixture(owner)
      member = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, member, :modify, owner)
      {:ok, _} = Kanban.Accounts.disable_user(member, admin_fixture())

      assert board.id
             |> Boards.members_among([member.id, owner.id])
             |> Enum.map(& &1.id)
             |> Enum.sort() ==
               Enum.sort([member.id, owner.id])

      assert board.id
             |> Boards.members_among([member.id, owner.id], active_only: true)
             |> Enum.map(& &1.id) ==
               [owner.id]
    end
  end

  describe "update_field_visibility/3" do
    test "owner can update field visibility" do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)

      new_visibility =
        Map.put(board.field_visibility, "complexity", false)

      assert {:ok, updated_board} =
               Boards.update_field_visibility(board, new_visibility, owner)

      assert updated_board.field_visibility["complexity"] == false
    end

    test "persists changes to the database" do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)

      new_visibility =
        board.field_visibility
        |> Map.put("complexity", false)
        |> Map.put("key_files", false)

      {:ok, _} = Boards.update_field_visibility(board, new_visibility, owner)

      reloaded = Boards.get_board!(board.id, owner)
      assert reloaded.field_visibility["complexity"] == false
      assert reloaded.field_visibility["key_files"] == false
    end

    test "returns unauthorized for non-owner" do
      owner = user_fixture()
      board = board_fixture(owner)
      other_user = user_fixture()

      {:ok, _} = Boards.add_user_to_board(board, other_user, :modify, owner)

      assert {:error, :unauthorized} =
               Boards.update_field_visibility(board, %{"complexity" => false}, other_user)
    end

    test "returns unauthorized for read-only user" do
      owner = user_fixture()
      board = board_fixture(owner)
      reader = user_fixture()

      {:ok, _} = Boards.add_user_to_board(board, reader, :read_only, owner)

      assert {:error, :unauthorized} =
               Boards.update_field_visibility(board, %{"complexity" => false}, reader)
    end

    test "returns unauthorized for user with no access" do
      owner = user_fixture()
      board = board_fixture(owner)
      stranger = user_fixture()

      assert {:error, :unauthorized} =
               Boards.update_field_visibility(board, %{"complexity" => false}, stranger)
    end

    test "broadcasts field_visibility_updated via PubSub" do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)

      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{board.id}")

      new_visibility = Map.put(board.field_visibility, "complexity", false)
      {:ok, _} = Boards.update_field_visibility(board, new_visibility, owner)

      assert_receive {:field_visibility_updated, received_visibility}
      assert received_visibility["complexity"] == false
    end
  end

  # ── W396 authorization tests ──
  #
  # The 5 mutators (update_board, delete_board, add_user_to_board,
  # remove_user_from_board, update_user_access) all require the caller to be
  # the board owner. These tests assert the new {:error, :unauthorized}
  # behavior for non-owners across each mutator.

  describe "W396: mutator authorization" do
    setup do
      owner = user_fixture()
      stranger = user_fixture()
      modify_user = user_fixture()
      read_only_user = user_fixture()
      board = board_fixture(owner)

      {:ok, _} = Boards.add_user_to_board(board, modify_user, :modify, owner)
      {:ok, _} = Boards.add_user_to_board(board, read_only_user, :read_only, owner)

      %{
        owner: owner,
        stranger: stranger,
        modify_user: modify_user,
        read_only_user: read_only_user,
        board: board
      }
    end

    test "update_board: non-owner :modify returns :unauthorized",
         %{board: board, modify_user: u} do
      assert {:error, :unauthorized} = Boards.update_board(board, %{name: "Hacked"}, u)
    end

    test "update_board: stranger returns :unauthorized",
         %{board: board, stranger: u} do
      assert {:error, :unauthorized} = Boards.update_board(board, %{name: "Hacked"}, u)
    end

    test "update_board: owner cannot have read_only mass-assigned via base changeset",
         %{board: board, owner: owner} do
      # Owner still succeeds and read_only flips through owner_changeset.
      assert {:ok, updated} = Boards.update_board(board, %{read_only: true}, owner)
      assert updated.read_only == true

      # change_board still uses the public (non-owner) changeset which excludes read_only.
      changeset = Boards.change_board(board, %{read_only: true})
      refute Map.has_key?(changeset.changes, :read_only)
    end

    test "delete_board: non-owner :modify returns :unauthorized",
         %{board: board, modify_user: u} do
      assert {:error, :unauthorized} = Boards.delete_board(board, u)
    end

    test "delete_board: stranger returns :unauthorized",
         %{board: board, stranger: u} do
      assert {:error, :unauthorized} = Boards.delete_board(board, u)
    end

    test "add_user_to_board: non-owner :modify returns :unauthorized",
         %{board: board, modify_user: actor} do
      victim = user_fixture()
      assert {:error, :unauthorized} = Boards.add_user_to_board(board, victim, :modify, actor)
    end

    test "remove_user_from_board: non-owner :modify returns :unauthorized",
         %{board: board, modify_user: actor, read_only_user: target} do
      assert {:error, :unauthorized} = Boards.remove_user_from_board(board, target, actor)
    end

    test "update_user_access: non-owner :modify returns :unauthorized",
         %{board: board, modify_user: actor, read_only_user: target} do
      assert {:error, :unauthorized} = Boards.update_user_access(board, target, :modify, actor)
    end

    test "update_user_access: stranger returns :unauthorized",
         %{board: board, stranger: stranger, read_only_user: target} do
      assert {:error, :unauthorized} = Boards.update_user_access(board, target, :modify, stranger)
    end
  end

  describe "list_boards_with_metrics/2" do
    setup do
      user = user_fixture()
      now = ~U[2026-05-15 12:00:00Z]
      %{user: user, now: now}
    end

    test "returns empty list when user has no boards", %{user: user, now: now} do
      assert Boards.list_boards_with_metrics(user, now: now) == []
    end

    test "returns the expected metrics shape for an empty board", %{user: user, now: now} do
      board = ai_optimized_board_fixture(user, %{name: "Empty Board"})

      assert [%Board{id: board_id, metrics: metrics}] =
               Boards.list_boards_with_metrics(user, now: now)

      assert board_id == board.id

      assert metrics == %{
               open: 0,
               doing: 0,
               review: 0,
               done: 0,
               throughput_14d: 0,
               pulse_14d: List.duplicate(0, 14),
               active_agents_14d: 0,
               last_activity_at: nil
             }
    end

    test "counts open/doing/review/done by column name", %{user: user, now: now} do
      board = ai_optimized_board_fixture(user, %{name: "Counts Board"})
      cols = columns_by_name(board)

      _backlog_task = task_fixture(cols["Backlog"], %{title: "B1"})
      _ready_a = task_fixture(cols["Ready"], %{title: "R1"})
      _ready_b = task_fixture(cols["Ready"], %{title: "R2"})
      _doing_task = task_fixture(cols["Doing"], %{title: "D1"})
      _review_a = task_fixture(cols["Review"], %{title: "V1"})
      _review_b = task_fixture(cols["Review"], %{title: "V2"})
      _done_task = task_fixture(cols["Done"], %{title: "Z1"})

      [%Board{metrics: metrics}] = Boards.list_boards_with_metrics(user, now: now)

      # Backlog (1) + Ready (2) -> open: 3
      assert metrics.open == 3
      assert metrics.doing == 1
      assert metrics.review == 2
      assert metrics.done == 1
    end

    test "counts columns named in another case or padded in their buckets",
         %{user: user, now: now} do
      board = ai_optimized_board_fixture(user, %{name: "Renamed Board"})
      cols = columns_by_name(board)

      for {name, new_name} <- [
            {"Backlog", "BACKLOG"},
            {"Ready", " ready "},
            {"Doing", " doing "},
            {"Review", "REVIEW\n"},
            {"Done", "\tdone"}
          ] do
        cols[name] |> Ecto.Changeset.change(name: new_name) |> Repo.update!()
      end

      for name <- ["Backlog", "Ready", "Doing", "Review", "Review", "Done"],
          do: task_fixture(cols[name], %{title: name})

      [%Board{metrics: metrics}] = Boards.list_boards_with_metrics(user, now: now)

      assert {metrics.open, metrics.doing, metrics.review, metrics.done} == {2, 1, 2, 1}
    end

    test "two columns of one name count only the leftmost, as the app's board list counts",
         %{user: user, now: now} do
      board = board_fixture(user, %{name: "Twin Columns"})
      # Created first, so the lower ids, but moved right of their namesakes.
      right_ready = column_fixture(board, %{name: "Ready"})
      right_doing = column_fixture(board, %{name: "Doing"})
      left_ready = column_fixture(board, %{name: " ready "})
      left_doing = column_fixture(board, %{name: "DOING"})
      backlog = column_fixture(board, %{name: "Backlog"})

      :ok =
        Kanban.Columns.reorder_columns(
          board,
          [backlog.id, left_ready.id, left_doing.id, right_ready.id, right_doing.id],
          user
        )

      task_fixture(backlog)
      task_fixture(left_ready)
      for _ <- 1..3, do: task_fixture(right_ready)
      # The leftmost Doing is empty; a second Doing's tasks are not counted.
      for _ <- 1..2, do: task_fixture(right_doing)

      [%Board{metrics: metrics}] = Boards.list_boards_with_metrics(user, now: now)
      assert {metrics.open, metrics.doing, metrics.review, metrics.done} == {2, 0, 0, 0}

      [%{counts: counts}] = user |> Scope.for_user() |> Boards.list_boards_for_app()
      assert metrics.open == counts.backlog + counts.ready

      assert {metrics.doing, metrics.review, metrics.done} ==
               {counts.doing, counts.review, counts.done}

      assert {:ok, ^metrics} = Boards.get_board_metrics(user, board.id, now: now)
    end

    test "excludes archived tasks from the four buckets", %{user: user, now: now} do
      board = ai_optimized_board_fixture(user, %{name: "Archive Board"})
      cols = columns_by_name(board)

      _active = task_fixture(cols["Ready"], %{title: "Active"})
      archived = task_fixture(cols["Ready"], %{title: "Archived"})
      {:ok, _} = Tasks.update_task(archived, %{archived_at: now})

      [%Board{metrics: metrics}] = Boards.list_boards_with_metrics(user, now: now)

      assert metrics.open == 1
    end

    test "excludes goals from the four buckets", %{user: user, now: now} do
      board = ai_optimized_board_fixture(user, %{name: "Goal Board"})
      cols = columns_by_name(board)

      _work_task = task_fixture(cols["Ready"], %{title: "Work", type: :work})
      _goal_task = task_fixture(cols["Ready"], %{title: "Goal", type: :goal})

      [%Board{metrics: metrics}] = Boards.list_boards_with_metrics(user, now: now)

      assert metrics.open == 1
    end

    test "ignores tasks in custom-named columns for the four buckets", %{user: user, now: now} do
      board = board_fixture(user, %{name: "Custom Board"})

      {:ok, custom_col} =
        Kanban.Columns.create_column(board, %{name: "Triage", wip_limit: 0}, user)

      _task = task_fixture(custom_col)

      [%Board{metrics: metrics}] = Boards.list_boards_with_metrics(user, now: now)

      assert metrics.open == 0
      assert metrics.doing == 0
      assert metrics.review == 0
      assert metrics.done == 0
    end

    test "pulse_14d is exactly 14 elements with the most recent day LAST", %{user: user, now: now} do
      board = ai_optimized_board_fixture(user, %{name: "Pulse Board"})
      cols = columns_by_name(board)

      # Complete one task today (anchored to `now`) and one 5 days ago.
      done = cols["Done"]
      today_task = task_fixture(done, %{title: "Today"})
      old_task = task_fixture(done, %{title: "Five days ago"})

      {:ok, _} =
        Tasks.update_task(today_task, %{completed_at: now, completed_by_agent: "Claude"})

      five_days_ago = DateTime.add(now, -5, :day)

      {:ok, _} =
        Tasks.update_task(old_task, %{completed_at: five_days_ago, completed_by_agent: "GPT"})

      [%Board{metrics: metrics}] = Boards.list_boards_with_metrics(user, now: now)

      assert length(metrics.pulse_14d) == 14
      # Today is the LAST element
      assert List.last(metrics.pulse_14d) == 1
      # Index 8 (zero-indexed) corresponds to 5 days ago: 13 - 5 = 8.
      assert Enum.at(metrics.pulse_14d, 8) == 1
      # Everything else is zero.
      assert Enum.sum(metrics.pulse_14d) == 2
      assert metrics.throughput_14d == 2
    end

    test "completions older than 14 days do not appear in pulse or throughput", %{
      user: user,
      now: now
    } do
      board = ai_optimized_board_fixture(user, %{name: "Old Completions"})
      cols = columns_by_name(board)
      old_task = task_fixture(cols["Done"], %{title: "Ancient"})

      # 30 days ago — well outside the 14-day window.
      ancient = DateTime.add(now, -30, :day)

      {:ok, _} =
        Tasks.update_task(old_task, %{completed_at: ancient, completed_by_agent: "Claude"})

      [%Board{metrics: metrics}] = Boards.list_boards_with_metrics(user, now: now)

      assert metrics.throughput_14d == 0
      assert metrics.pulse_14d == List.duplicate(0, 14)
      assert metrics.active_agents_14d == 0
      # Last activity does pick it up — it's the latest completed_at on record.
      assert metrics.last_activity_at == DateTime.truncate(ancient, :second)
    end

    test "no recent activity returns last_activity_at = nil for a fresh board", %{
      user: user,
      now: now
    } do
      board = ai_optimized_board_fixture(user, %{name: "Fresh Board"})
      cols = columns_by_name(board)
      _ = task_fixture(cols["Ready"], %{title: "Open task"})

      [%Board{metrics: metrics}] = Boards.list_boards_with_metrics(user, now: now)

      assert metrics.last_activity_at == nil
    end

    test "active_agents_14d counts DISTINCT completed_by_agent within 14 days", %{
      user: user,
      now: now
    } do
      board = ai_optimized_board_fixture(user, %{name: "Agents Board"})
      cols = columns_by_name(board)

      one = task_fixture(cols["Done"], %{title: "T1"})
      two = task_fixture(cols["Done"], %{title: "T2"})
      three = task_fixture(cols["Done"], %{title: "T3"})

      {:ok, _} = Tasks.update_task(one, %{completed_at: now, completed_by_agent: "Claude"})

      {:ok, _} =
        Tasks.update_task(two, %{
          completed_at: DateTime.add(now, -2, :day),
          completed_by_agent: "Claude"
        })

      {:ok, _} =
        Tasks.update_task(three, %{
          completed_at: DateTime.add(now, -3, :day),
          completed_by_agent: "GPT-4"
        })

      [%Board{metrics: metrics}] = Boards.list_boards_with_metrics(user, now: now)

      assert metrics.active_agents_14d == 2
    end

    test "active_agents_14d excludes blank and whitespace-only agent names", %{
      user: user,
      now: now
    } do
      board = ai_optimized_board_fixture(user, %{name: "Blank Agents Board"})
      cols = columns_by_name(board)

      real = task_fixture(cols["Done"], %{title: "Real"})
      empty = task_fixture(cols["Done"], %{title: "Empty"})
      spaces = task_fixture(cols["Done"], %{title: "Spaces"})

      {:ok, _} = Tasks.update_task(real, %{completed_at: now, completed_by_agent: "Claude"})
      {:ok, _} = Tasks.update_task(empty, %{completed_at: now, completed_by_agent: ""})
      {:ok, _} = Tasks.update_task(spaces, %{completed_at: now, completed_by_agent: "   "})

      [%Board{metrics: metrics}] = Boards.list_boards_with_metrics(user, now: now)

      assert metrics.active_agents_14d == 1
    end

    test "last_activity_at picks the latest of claimed_at and completed_at", %{
      user: user,
      now: now
    } do
      board = ai_optimized_board_fixture(user, %{name: "Activity Board"})
      cols = columns_by_name(board)

      claim_time = DateTime.add(now, -2, :hour)
      older_completion = DateTime.add(now, -10, :hour)
      claimed = task_fixture(cols["Doing"], %{title: "Recent claim"})
      older = task_fixture(cols["Done"], %{title: "Older completion"})

      {:ok, _} = Tasks.update_task(claimed, %{claimed_at: claim_time})
      {:ok, _} = Tasks.update_task(older, %{completed_at: older_completion})

      # Recent claim wins over older completion.
      [%Board{metrics: metrics}] = Boards.list_boards_with_metrics(user, now: now)
      assert metrics.last_activity_at == DateTime.truncate(claim_time, :second)

      # Now add a completion that is more recent than the claim.
      newest = task_fixture(cols["Done"], %{title: "Newest"})
      {:ok, _} = Tasks.update_task(newest, %{completed_at: now})

      [%Board{metrics: metrics2}] = Boards.list_boards_with_metrics(user, now: now)
      assert metrics2.last_activity_at == DateTime.truncate(now, :second)
    end

    test "does NOT return boards the user has no access to", %{user: user, now: now} do
      _mine = ai_optimized_board_fixture(user, %{name: "Mine Board"})

      other = user_fixture()
      _theirs = ai_optimized_board_fixture(other, %{name: "Theirs Board"})

      boards = Boards.list_boards_with_metrics(user, now: now)
      assert length(boards) == 1
      assert hd(boards).name == "Mine Board"
    end

    test "populates the :members list with each board's users", %{user: user, now: now} do
      board = ai_optimized_board_fixture(user, %{name: "Members Board"})
      teammate = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, teammate, :modify, user)

      [%Board{members: members}] = Boards.list_boards_with_metrics(user, now: now)

      assert length(members) == 2
      assert Enum.all?(members, &(&1.kind == :human))

      palettes = Enum.map(members, & &1.palette)
      assert Enum.all?(palettes, &(&1 in ~w(human-blue human-amber human-green human-pink)))
    end

    test "members display name falls back to email local-part when name is blank",
         %{user: _user, now: now} do
      user = user_fixture()
      _board = ai_optimized_board_fixture(user, %{name: "Solo Board"})

      [%Board{members: [member]}] = Boards.list_boards_with_metrics(user, now: now)

      assert member.kind == :human
      assert is_binary(member.name)
      refute String.contains?(member.name, "@")
    end

    test "returns boards in the same order as list_boards/1", %{user: user, now: now} do
      _ = ai_optimized_board_fixture(user, %{name: "First"})
      _ = ai_optimized_board_fixture(user, %{name: "Second"})
      _ = ai_optimized_board_fixture(user, %{name: "Third"})

      list_only = Boards.list_boards(user) |> Enum.map(& &1.id)
      with_metrics = Boards.list_boards_with_metrics(user, now: now) |> Enum.map(& &1.id)

      assert with_metrics == list_only
    end

    test "aggregates each board independently (no cross-board leakage)", %{user: user, now: now} do
      a = ai_optimized_board_fixture(user, %{name: "Board A"})
      b = ai_optimized_board_fixture(user, %{name: "Board B"})
      cols_a = columns_by_name(a)
      cols_b = columns_by_name(b)

      _ = task_fixture(cols_a["Ready"], %{title: "A open"})
      _ = task_fixture(cols_b["Doing"], %{title: "B doing"})

      done_b = task_fixture(cols_b["Done"], %{title: "B done"})
      {:ok, _} = Tasks.update_task(done_b, %{completed_at: now, completed_by_agent: "Claude"})

      results = Boards.list_boards_with_metrics(user, now: now)
      by_id = Map.new(results, &{&1.id, &1.metrics})

      assert by_id[a.id].open == 1
      assert by_id[a.id].doing == 0
      assert by_id[a.id].throughput_14d == 0

      assert by_id[b.id].open == 0
      assert by_id[b.id].doing == 1
      assert by_id[b.id].throughput_14d == 1
      assert by_id[b.id].active_agents_14d == 1
    end
  end

  describe "get_board_metrics/3" do
    setup do
      user = user_fixture()
      now = ~U[2026-05-15 12:00:00Z]
      %{user: user, now: now}
    end

    test "returns the same shape as list_boards_with_metrics for a single board",
         %{user: user, now: now} do
      board = ai_optimized_board_fixture(user, %{name: "Metrics Board"})
      cols = columns_by_name(board)
      _ = task_fixture(cols["Ready"], %{title: "open task"})
      _ = task_fixture(cols["Doing"], %{title: "doing task"})

      assert {:ok, metrics} = Boards.get_board_metrics(user, board.id, now: now)

      assert is_integer(metrics.open) and metrics.open == 1
      assert metrics.doing == 1
      assert metrics.review == 0
      assert metrics.done == 0
      assert metrics.throughput_14d == 0
      assert is_list(metrics.pulse_14d) and length(metrics.pulse_14d) == 14
      assert metrics.active_agents_14d == 0
      assert metrics.last_activity_at == nil
    end

    test "returns {:error, :not_found} when the board does not exist",
         %{user: user, now: now} do
      assert {:error, :not_found} = Boards.get_board_metrics(user, 999_999, now: now)
    end

    test "returns {:error, :not_found} for an id past the bigint range instead of raising",
         %{user: user, now: now} do
      assert {:error, :not_found} =
               Boards.get_board_metrics(user, "99999999999999999999", now: now)

      assert {:error, :not_found} = Boards.get_board_metrics(user, nil, now: now)
    end

    test "returns {:error, :not_found} for boards the user has no access to",
         %{user: user, now: now} do
      other = user_fixture()
      other_board = ai_optimized_board_fixture(other, %{name: "Other Board"})

      assert {:error, :not_found} = Boards.get_board_metrics(user, other_board.id, now: now)
    end

    test "returns metrics for boards the user has read-only access on",
         %{user: user, now: now} do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner, %{name: "Shared Board"})
      {:ok, _} = Boards.add_user_to_board(board, user, :read_only, owner)

      assert {:ok, _metrics} = Boards.get_board_metrics(user, board.id, now: now)
    end

    defp columns_by_name(board) do
      board
      |> Kanban.Repo.preload(:columns)
      |> Map.fetch!(:columns)
      |> Map.new(fn col -> {col.name, col} end)
    end
  end

  describe "workspace_metrics/2" do
    setup do
      user = user_fixture()
      now = ~U[2026-05-15 12:00:00Z]
      %{user: user, now: now}
    end

    test "returns zeroed counts when the user has no boards", %{user: user, now: now} do
      assert Boards.workspace_metrics(user, now: now) == %{open: 0, doing: 0, review: 0, done: 0}
    end

    test "sums open/doing/review/done across every board", %{user: user, now: now} do
      a = ai_optimized_board_fixture(user, %{name: "Board A"})
      b = ai_optimized_board_fixture(user, %{name: "Board B"})
      _empty = ai_optimized_board_fixture(user, %{name: "Board C"})

      cols_a = columns_by_name(a)
      cols_b = columns_by_name(b)

      _ = task_fixture(cols_a["Backlog"], %{title: "A backlog"})
      _ = task_fixture(cols_a["Ready"], %{title: "A ready 1"})
      _ = task_fixture(cols_a["Ready"], %{title: "A ready 2"})
      _ = task_fixture(cols_a["Doing"], %{title: "A doing"})

      _ = task_fixture(cols_b["Ready"], %{title: "B ready"})
      _ = task_fixture(cols_b["Review"], %{title: "B review 1"})
      _ = task_fixture(cols_b["Review"], %{title: "B review 2"})
      _ = task_fixture(cols_b["Done"], %{title: "B done"})

      assert Boards.workspace_metrics(user, now: now) ==
               %{open: 4, doing: 1, review: 2, done: 1}
    end

    test "totals equal the sum of the per-board metrics", %{user: user, now: now} do
      a = ai_optimized_board_fixture(user, %{name: "Sum A"})
      b = ai_optimized_board_fixture(user, %{name: "Sum B"})

      _ = task_fixture(columns_by_name(a)["Ready"], %{title: "A open"})
      _ = task_fixture(columns_by_name(b)["Doing"], %{title: "B doing"})

      boards = Boards.list_boards_with_metrics(user, now: now)

      expected =
        Enum.reduce(boards, %{open: 0, doing: 0, review: 0, done: 0}, fn board, acc ->
          Map.new(acc, fn {bucket, total} -> {bucket, total + board.metrics[bucket]} end)
        end)

      assert Boards.workspace_metrics(user, now: now) == expected
    end

    test "excludes boards the user has no access to", %{user: user, now: now} do
      mine = ai_optimized_board_fixture(user, %{name: "Mine Board"})
      _ = task_fixture(columns_by_name(mine)["Ready"], %{title: "Mine open"})

      other = user_fixture()
      theirs = ai_optimized_board_fixture(other, %{name: "Theirs"})
      _ = task_fixture(columns_by_name(theirs)["Doing"], %{title: "Theirs doing"})
      _ = task_fixture(columns_by_name(theirs)["Doing"], %{title: "Theirs doing 2"})

      assert Boards.workspace_metrics(user, now: now) ==
               %{open: 1, doing: 0, review: 0, done: 0}
    end

    test "is isolated between two users", %{user: user, now: now} do
      mine = ai_optimized_board_fixture(user, %{name: "Mine Board"})
      _ = task_fixture(columns_by_name(mine)["Ready"], %{title: "Mine open"})

      other = user_fixture()
      theirs = ai_optimized_board_fixture(other, %{name: "Theirs"})
      _ = task_fixture(columns_by_name(theirs)["Doing"], %{title: "Theirs doing"})

      assert Boards.workspace_metrics(other, now: now) ==
               %{open: 0, doing: 1, review: 0, done: 0}
    end

    test "includes boards shared with the user", %{user: user, now: now} do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner, %{name: "Shared"})
      {:ok, _} = Boards.add_user_to_board(board, user, :read_only, owner)

      _ = task_fixture(columns_by_name(board)["Review"], %{title: "Shared review"})

      assert Boards.workspace_metrics(user, now: now) ==
               %{open: 0, doing: 0, review: 1, done: 0}
    end

    test "excludes archived and goal tasks", %{user: user, now: now} do
      board = ai_optimized_board_fixture(user, %{name: "Filtered"})
      cols = columns_by_name(board)

      _active = task_fixture(cols["Ready"], %{title: "Active"})
      archived = task_fixture(cols["Ready"], %{title: "Archived"})
      {:ok, _} = Tasks.update_task(archived, %{archived_at: now})
      _goal = task_fixture(cols["Ready"], %{title: "Goal", type: :goal})

      assert Boards.workspace_metrics(user, now: now) ==
               %{open: 1, doing: 0, review: 0, done: 0}
    end
  end

  describe "workspace_metrics_from/1" do
    setup do
      user = user_fixture()
      now = ~U[2026-05-15 12:00:00Z]
      %{user: user, now: now}
    end

    test "returns zeros for an empty list" do
      assert Boards.workspace_metrics_from([]) == %{open: 0, doing: 0, review: 0, done: 0}
    end

    test "agrees with workspace_metrics/2 for the same boards", %{user: user, now: now} do
      board = ai_optimized_board_fixture(user, %{name: "Agree"})
      cols = columns_by_name(board)
      _ = task_fixture(cols["Ready"], %{title: "open"})
      _ = task_fixture(cols["Done"], %{title: "done"})

      boards = Boards.list_boards_with_metrics(user, now: now)

      assert Boards.workspace_metrics_from(boards) == Boards.workspace_metrics(user, now: now)
    end

    test "sums plain maps carrying a :metrics key" do
      boards = [
        %{metrics: %{open: 1, doing: 2, review: 3, done: 4}},
        %{metrics: %{open: 10, doing: 20, review: 30, done: 40}}
      ]

      assert Boards.workspace_metrics_from(boards) ==
               %{open: 11, doing: 22, review: 33, done: 44}
    end

    test "treats boards without loaded metrics as zeros", %{user: user} do
      _ = ai_optimized_board_fixture(user, %{name: "No metrics"})

      boards = Boards.list_boards(user)
      assert Enum.all?(boards, &is_nil(&1.metrics))

      assert Boards.workspace_metrics_from(boards) == %{open: 0, doing: 0, review: 0, done: 0}
    end
  end

  describe "list_workspace_members/2" do
    setup do
      user = user_fixture()
      now = ~U[2026-05-15 12:00:00Z]
      %{user: user, now: now}
    end

    defp complete_task_by(column, agent_name, completed_at) do
      task = task_fixture(column, %{title: "Done by #{agent_name} #{System.unique_integer()}"})

      {:ok, task} =
        Tasks.update_task(task, %{completed_at: completed_at, completed_by_agent: agent_name})

      task
    end

    test "returns an empty list when the user has no boards", %{user: user, now: now} do
      assert Boards.list_workspace_members(user, now: now) == []
    end

    test "returns one avatar-stack entry per person across boards", %{user: user, now: now} do
      board = ai_optimized_board_fixture(user, %{name: "People"})
      teammate = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, teammate, :modify, user)

      members = Boards.list_workspace_members(user, now: now)

      assert length(members) == 2
      assert Enum.all?(members, &(&1.kind == :human))
      assert Enum.all?(members, &is_binary(&1.name))
      assert Enum.all?(members, &(&1.palette in AvatarPalette.human_palettes()))
    end

    test "deduplicates a person who belongs to more than one board", %{user: user, now: now} do
      a = ai_optimized_board_fixture(user, %{name: "Dedup A"})
      b = ai_optimized_board_fixture(user, %{name: "Dedup B"})

      teammate = user_fixture()
      {:ok, _} = Boards.add_user_to_board(a, teammate, :modify, user)
      {:ok, _} = Boards.add_user_to_board(b, teammate, :modify, user)

      members = Boards.list_workspace_members(user, now: now)

      assert length(members) == 2
      assert Enum.count(members, &(&1.user_id == teammate.id)) == 1
    end

    test "keeps two different people who share a display name", %{user: user, now: now} do
      board = ai_optimized_board_fixture(user, %{name: "Same Name"})

      alex_one = user_fixture(%{name: "Alex"})
      alex_two = user_fixture(%{name: "Alex"})
      {:ok, _} = Boards.add_user_to_board(board, alex_one, :modify, user)
      {:ok, _} = Boards.add_user_to_board(board, alex_two, :modify, user)

      members = Boards.list_workspace_members(user, now: now)
      alexes = Enum.filter(members, &(&1.name == "Alex"))

      assert length(alexes) == 2

      assert alexes |> Enum.map(& &1.user_id) |> Enum.sort() ==
               Enum.sort([alex_one.id, alex_two.id])
    end

    test "deduplicates an agent that completed work on multiple boards", %{user: user, now: now} do
      a = ai_optimized_board_fixture(user, %{name: "Agent A"})
      b = ai_optimized_board_fixture(user, %{name: "Agent B"})

      _ = complete_task_by(columns_by_name(a)["Done"], "Claude", now)
      _ = complete_task_by(columns_by_name(b)["Done"], "Claude", now)

      agents =
        user |> Boards.list_workspace_members(now: now) |> Enum.filter(&(&1.kind == :agent))

      assert agents == [%{kind: :agent, name: "Claude", palette: "agent-claude"}]
    end

    test "excludes agents whose completions fall outside the 14-day window",
         %{user: user, now: now} do
      board = ai_optimized_board_fixture(user, %{name: "Window"})
      cols = columns_by_name(board)

      _ = complete_task_by(cols["Done"], "Claude", now)
      _ = complete_task_by(cols["Done"], "Aider", DateTime.add(now, -20, :day))

      names =
        user
        |> Boards.list_workspace_members(now: now)
        |> Enum.filter(&(&1.kind == :agent))
        |> Enum.map(& &1.name)

      assert names == ["Claude"]
    end

    test "ignores blank and whitespace-only agent names", %{user: user, now: now} do
      board = ai_optimized_board_fixture(user, %{name: "Blank"})
      cols = columns_by_name(board)

      _ = complete_task_by(cols["Done"], "", now)
      _ = complete_task_by(cols["Done"], "   ", now)

      members = Boards.list_workspace_members(user, now: now)

      assert Enum.all?(members, &(&1.kind == :human))
    end

    test "excludes agents from boards the user cannot access", %{user: user, now: now} do
      mine = ai_optimized_board_fixture(user, %{name: "Mine Board"})
      _ = complete_task_by(columns_by_name(mine)["Done"], "Claude", now)

      other = user_fixture()
      theirs = ai_optimized_board_fixture(other, %{name: "Theirs"})
      _ = complete_task_by(columns_by_name(theirs)["Done"], "Cursor", now)

      assert agent_names(user, now) == ["Claude"]
      assert agent_names(other, now) == ["Cursor"]
    end

    test "orders humans before agents, alphabetically within each kind",
         %{user: _user, now: now} do
      owner = user_fixture(%{name: "Zoe"})
      board = ai_optimized_board_fixture(owner, %{name: "Ordered"})

      teammate = user_fixture(%{name: "amy"})
      {:ok, _} = Boards.add_user_to_board(board, teammate, :modify, owner)

      cols = columns_by_name(board)
      _ = complete_task_by(cols["Done"], "Cursor", now)
      _ = complete_task_by(cols["Done"], "Claude", now)

      members = Boards.list_workspace_members(owner, now: now)

      assert Enum.map(members, &{&1.kind, &1.name}) == [
               {:human, "amy"},
               {:human, "Zoe"},
               {:agent, "Claude"},
               {:agent, "Cursor"}
             ]
    end

    defp agent_names(user, now) do
      user
      |> Boards.list_workspace_members(now: now)
      |> Enum.filter(&(&1.kind == :agent))
      |> Enum.map(& &1.name)
    end
  end

  defp named_user(name, email) do
    %{email: email}
    |> user_fixture()
    |> Ecto.Changeset.change(name: name)
    |> Kanban.Repo.update!()
  end

  describe "list_assignable_board_members/1 (D385)" do
    test "lists enabled members only, while list_board_members/1 keeps a disabled one" do
      owner = user_fixture(%{name: "Owner"})
      enabled = user_fixture(%{name: "Enabled"})
      disabled = user_fixture(%{name: "Disabled"})
      board = board_fixture(owner)
      {:ok, _} = Boards.add_user_to_board(board, enabled, :modify, owner)
      {:ok, _} = Boards.add_user_to_board(board, disabled, :modify, owner)

      # `disabled` is the struct loaded before the disable; the database row decides.
      disabled
      |> Kanban.Accounts.User.disabled_changeset(DateTime.utc_now(:second))
      |> Kanban.Repo.update!()

      ids = fn members -> members |> Enum.map(& &1.user_id) |> Enum.sort() end

      assert board.id |> Boards.list_assignable_board_members() |> ids.() ==
               Enum.sort([owner.id, enabled.id])

      assert board.id |> Boards.list_board_members() |> ids.() ==
               Enum.sort([owner.id, enabled.id, disabled.id])

      [assignable | _] = Boards.list_assignable_board_members(board.id)
      assert Map.keys(assignable) |> Enum.sort() == [:kind, :name, :palette, :user_id]
    end

    test "returns an empty list for a board with no rows" do
      assert Boards.list_assignable_board_members(-1) == []
    end
  end

  describe "board and membership telemetry" do
    @board_updated [:kanban, :board, :updated]
    @board_deleted [:kanban, :board, :deleted]
    @visibility_changed [:kanban, :board, :field_visibility_changed]
    @member_added [:kanban, :board, :member_added]
    @member_removed [:kanban, :board, :member_removed]
    @access_changed [:kanban, :board, :member_access_changed]
    @bulk_revoked [:kanban, :api, :token_bulk_revoked]

    @membership_events [@member_added, @member_removed, @access_changed, @bulk_revoked]

    test "board updated carries field names only" do
      owner = user_fixture()
      board = board_fixture(owner)
      attach_telemetry(@board_updated)

      assert {:ok, _} =
               Boards.update_board(
                 board,
                 %{name: "Quarterly secrets", description: "Private plan text"},
                 owner
               )

      board_id = board.id
      owner_id = owner.id

      assert_received {:telemetry_event, @board_updated, %{count: 1},
                       %{board_id: ^board_id, actor_user_id: ^owner_id} = metadata}

      assert metadata.fields == [:description, :name]
      refute inspect(metadata) =~ "Quarterly secrets"
      refute inspect(metadata) =~ "Private plan text"
    end

    test "no-op board update emits nothing" do
      owner = user_fixture()
      board = board_fixture(owner)
      attach_telemetry(@board_updated)

      assert {:ok, _} = Boards.update_board(board, %{name: board.name}, owner)
      refute_received {:telemetry_event, @board_updated, _, _}
    end

    test "a refused or invalid board update emits nothing" do
      owner = user_fixture()
      stranger = user_fixture()
      board = board_fixture(owner)
      attach_telemetry(@board_updated)

      assert {:error, :unauthorized} = Boards.update_board(board, %{name: "New"}, stranger)
      assert {:error, %Ecto.Changeset{}} = Boards.update_board(board, %{name: "abc"}, owner)
      refute_received {:telemetry_event, @board_updated, _, _}
    end

    test "delete_board emits board.deleted only when the board is deleted" do
      owner = user_fixture()
      stranger = user_fixture()
      board = board_fixture(owner)
      attach_telemetry(@board_deleted)

      assert {:error, :unauthorized} = Boards.delete_board(board, stranger)
      refute_received {:telemetry_event, @board_deleted, _, _}

      assert {:ok, _} = Boards.delete_board(board, owner)

      assert_received {:telemetry_event, @board_deleted, %{count: 1}, metadata}
      assert metadata == %{board_id: board.id, actor_user_id: owner.id}
    end

    test "update_field_visibility emits the toggled field names" do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)
      attach_telemetry(@visibility_changed)

      toggled = Map.update!(board.field_visibility, "complexity", &(not &1))
      assert {:ok, _} = Boards.update_field_visibility(board, toggled, owner)

      assert_received {:telemetry_event, @visibility_changed, %{count: 1}, metadata}

      assert metadata == %{board_id: board.id, actor_user_id: owner.id, fields: ["complexity"]}
    end

    test "an unchanged, refused or invalid field visibility update emits nothing" do
      owner = user_fixture()
      stranger = user_fixture()
      board = ai_optimized_board_fixture(owner)
      attach_telemetry(@visibility_changed)

      assert {:ok, _} = Boards.update_field_visibility(board, board.field_visibility, owner)

      assert {:error, :unauthorized} =
               Boards.update_field_visibility(board, board.field_visibility, stranger)

      unknown = Map.put(board.field_visibility, "not_a_field", true)
      assert {:error, %Ecto.Changeset{}} = Boards.update_field_visibility(board, unknown, owner)

      refute_received {:telemetry_event, @visibility_changed, _, _}
    end

    test "add_user_to_board emits member_added" do
      owner = user_fixture()
      member = user_fixture()
      board = board_fixture(owner)
      attach_telemetry(@membership_events)

      assert {:ok, _} = Boards.add_user_to_board(board, member, :modify, owner)

      assert_received {:telemetry_event, @member_added, %{count: 1}, metadata}

      assert metadata == %{
               board_id: board.id,
               user_id: member.id,
               access: :modify,
               actor_user_id: owner.id
             }

      refute_received {:telemetry_event, @bulk_revoked, _, _}
    end

    test "a duplicate or refused add emits nothing" do
      owner = user_fixture()
      member = user_fixture()
      stranger = user_fixture()
      board = board_fixture(owner)
      {:ok, _} = Boards.add_user_to_board(board, member, :modify, owner)
      attach_telemetry(@membership_events)

      assert {:error, _} = Boards.add_user_to_board(board, member, :read_only, owner)
      assert {:error, :unauthorized} = Boards.add_user_to_board(board, stranger, :modify, member)
      refute_received {:telemetry_event, _, _, _}
    end

    test "remove_user_from_board emits both events" do
      owner = user_fixture()
      member = user_fixture()
      board = board_fixture(owner)
      {:ok, _} = Boards.add_user_to_board(board, member, :modify, owner)
      create_tokens(member, board, 2)
      attach_telemetry(@membership_events)

      assert {:ok, _} = Boards.remove_user_from_board(board, member, owner)

      assert_received {:telemetry_event, @member_removed, %{count: 1}, removed}

      assert removed == %{
               board_id: board.id,
               user_id: member.id,
               access: :modify,
               actor_user_id: owner.id
             }

      assert_received {:telemetry_event, @bulk_revoked, %{count: 2}, revoked}

      assert revoked == %{
               board_id: board.id,
               user_id: member.id,
               actor_user_id: owner.id,
               reason: :member_removed
             }
    end

    test "a refused or missing removal emits nothing" do
      owner = user_fixture()
      member = user_fixture()
      outsider = user_fixture()
      board = board_fixture(owner)
      {:ok, _} = Boards.add_user_to_board(board, member, :modify, owner)
      attach_telemetry(@membership_events)

      assert {:error, :unauthorized} = Boards.remove_user_from_board(board, owner, member)
      assert {:error, :not_found} = Boards.remove_user_from_board(board, outsider, owner)
      refute_received {:telemetry_event, _, _, _}
    end

    test "update_user_access emits from and to access levels" do
      owner = user_fixture()
      member = user_fixture()
      board = board_fixture(owner)
      {:ok, _} = Boards.add_user_to_board(board, member, :read_only, owner)
      attach_telemetry(@membership_events)

      assert {:ok, _} = Boards.update_user_access(board, member, :modify, owner)

      assert_received {:telemetry_event, @access_changed, %{count: 1}, metadata}

      assert metadata == %{
               board_id: board.id,
               user_id: member.id,
               from_access: :read_only,
               to_access: :modify,
               actor_user_id: owner.id
             }

      refute_received {:telemetry_event, @bulk_revoked, _, _}
    end

    test "a downgrade to read_only also emits token_bulk_revoked" do
      owner = user_fixture()
      member = user_fixture()
      board = board_fixture(owner)
      {:ok, _} = Boards.add_user_to_board(board, member, :modify, owner)
      create_tokens(member, board, 1)
      attach_telemetry(@membership_events)

      assert {:ok, _} = Boards.update_user_access(board, member, :read_only, owner)

      assert_received {:telemetry_event, @access_changed, %{count: 1},
                       %{from_access: :modify, to_access: :read_only}}

      assert_received {:telemetry_event, @bulk_revoked, %{count: 1},
                       %{reason: :read_only_access, user_id: user_id}}

      assert user_id == member.id
    end

    test "re-saving the same access level emits nothing" do
      owner = user_fixture()
      member = user_fixture()
      board = board_fixture(owner)
      {:ok, _} = Boards.add_user_to_board(board, member, :modify, owner)
      attach_telemetry(@membership_events)

      assert {:ok, _} = Boards.update_user_access(board, member, :modify, owner)
      refute_received {:telemetry_event, _, _, _}
    end

    test "re-saving read_only that still revokes tokens emits only token_bulk_revoked" do
      owner = user_fixture()
      member = user_fixture()
      board = board_fixture(owner)
      {:ok, _} = Boards.add_user_to_board(board, member, :read_only, owner)
      create_tokens(member, board, 1)
      attach_telemetry(@membership_events)

      assert {:ok, _} = Boards.update_user_access(board, member, :read_only, owner)

      assert_received {:telemetry_event, @bulk_revoked, %{count: 1}, %{reason: :read_only_access}}

      refute_received {:telemetry_event, @access_changed, _, _}
    end

    test "an access change that is refused or for a non-member emits nothing" do
      owner = user_fixture()
      member = user_fixture()
      outsider = user_fixture()
      board = board_fixture(owner)
      {:ok, _} = Boards.add_user_to_board(board, member, :modify, owner)
      attach_telemetry(@membership_events)

      assert {:error, :unauthorized} = Boards.update_user_access(board, member, :owner, member)
      assert {:error, :not_found} = Boards.update_user_access(board, outsider, :modify, owner)
      refute_received {:telemetry_event, _, _, _}
    end
  end

  describe "over_cap_boards/0" do
    # A board in its owner's personal workspace with the owner row plus `extra`
    # added members, so it has `extra + 1` board_users rows.
    defp personal_board_with_members(extra) do
      owner = user_fixture()
      board = board_fixture(owner)
      add_board_members(board, owner, extra)
      %{owner: owner, board: board}
    end

    defp add_board_members(board, owner, count) do
      for _ <- List.duplicate(nil, count) do
        member = join_board_organization(board, user_fixture())
        {:ok, _} = Boards.add_user_to_board(board, member, :modify, owner)
      end
    end

    # Counts the Repo queries this test process runs while `fun` executes.
    defp count_repo_queries(fun) do
      test_pid = self()
      ref = :counters.new(1, [])
      handler_id = "over-cap-boards-#{System.unique_integer([:positive])}"

      :telemetry.attach(
        handler_id,
        [:kanban, :repo, :query],
        fn _event, _measurements, _metadata, _config ->
          if self() == test_pid, do: :counters.add(ref, 1, 1)
        end,
        nil
      )

      try do
        {fun.(), :counters.get(ref, 1)}
      after
        :telemetry.detach(handler_id)
      end
    end

    test "lists a 4-member personal board and excludes a 3-member board and an org board" do
      %{owner: owner, board: over} = personal_board_with_members(3)
      %{board: at_cap} = personal_board_with_members(2)

      org_board = organization_fixture() |> org_workspace_fixture() |> place_board_in_workspace()
      org_owner = Repo.get_by!(BoardUser, board_id: org_board.id, access: :owner)
      add_board_members(org_board, Repo.preload(org_owner, :user).user, 4)

      report = Boards.over_cap_boards()

      assert report == [%{board_id: over.id, owner_user_id: owner.id, member_count: 4}]
      refute Enum.any?(report, &(&1.board_id in [at_cap.id, org_board.id]))
    end

    test "counts every access level and orders boards by id" do
      %{owner: first_owner, board: first} = personal_board_with_members(4)
      second_owner = user_fixture()
      second = board_fixture(second_owner)

      for access <- [:read_only, :read_only, :modify] do
        {:ok, _} = Boards.add_user_to_board(second, user_fixture(), access, second_owner)
      end

      assert Boards.over_cap_boards() == [
               %{board_id: first.id, owner_user_id: first_owner.id, member_count: 5},
               %{board_id: second.id, owner_user_id: second_owner.id, member_count: 4}
             ]
    end

    test "keeps a board with no owner row and reports its owner as nil" do
      %{board: board} = personal_board_with_members(4)

      {1, _} =
        from(bu in BoardUser, where: bu.board_id == ^board.id and bu.access == :owner)
        |> Repo.delete_all()

      assert Boards.over_cap_boards() == [
               %{board_id: board.id, owner_user_id: nil, member_count: 4}
             ]
    end

    test "returns ids and counts only, from one query" do
      personal_board_with_members(3)
      personal_board_with_members(5)

      {report, queries} = count_repo_queries(&Boards.over_cap_boards/0)

      assert length(report) == 2
      assert queries == 1

      assert Enum.all?(
               report,
               &(Enum.sort(Map.keys(&1)) == [:board_id, :member_count, :owner_user_id])
             )
    end

    test "returns an empty list when no board is over the cap" do
      personal_board_with_members(2)

      assert Boards.over_cap_boards() == []
    end
  end
end
