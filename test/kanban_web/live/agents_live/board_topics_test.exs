defmodule KanbanWeb.AgentsLive.BoardTopicsTest do
  @moduledoc """
  The board subscriptions of `/agents`. A loss between the read and the subscription
  is in `KanbanWeb.AgentsLive.AccessWhileOpeningTest`.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures

  alias Kanban.Boards
  alias KanbanWeb.AgentsLive.BoardTopics

  # The topics of `board` this process is subscribed to, each as often as it is.
  defp topics(board) do
    wanted = ["agents:#{board.id}", "board:#{board.id}"]
    Kanban.PubSub |> Registry.keys(self()) |> Enum.filter(&(&1 in wanted)) |> Enum.sort()
  end

  defp both(board), do: ["agents:#{board.id}", "board:#{board.id}"]
  defp ids(boards), do: boards |> Enum.map(& &1.id) |> Enum.sort()

  describe "follow/2" do
    setup do
      user = user_fixture()
      %{user: user, one: board_fixture(user), two: board_fixture(user)}
    end

    test "subscribes to each board the user can see and returns them", ctx do
      hidden = board_fixture(user_fixture())

      assert ctx.user |> BoardTopics.follow([]) |> ids() == ids([ctx.one, ctx.two])
      assert topics(ctx.one) == both(ctx.one)
      assert topics(ctx.two) == both(ctx.two)
      assert topics(hidden) == []
    end

    test "leaves a lost board and follows no kept board twice", ctx do
      boards = BoardTopics.follow(ctx.user, [])
      {:ok, _} = Boards.delete_board(ctx.two, ctx.user)

      assert ctx.user |> BoardTopics.follow(boards) |> ids() == [ctx.one.id]
      assert topics(ctx.one) == both(ctx.one)
      assert topics(ctx.two) == []
    end

    test "returns no board for a user who can see none" do
      assert BoardTopics.follow(user_fixture(), []) == []
    end
  end

  test "missing_from/2 keeps the boards the other list lacks, compared by id" do
    [one, two] = [%Boards.Board{id: 1, name: "One"}, %Boards.Board{id: 2}]

    assert BoardTopics.missing_from([one, two], [%{one | name: "Renamed"}]) == [two]
    assert BoardTopics.missing_from([one], [one, two]) == []
    assert BoardTopics.missing_from([one], []) == [one]
  end

  test "same_access?/2 compares the boards and the access to each, in any order" do
    [one, two] = [
      %Boards.Board{id: 1, name: "One", user_access: :modify},
      %Boards.Board{id: 2, user_access: :owner}
    ]

    assert BoardTopics.same_access?([], [])
    assert BoardTopics.same_access?([one, two], [two, %{one | name: "Renamed"}])
    refute BoardTopics.same_access?([one, two], [%{one | user_access: :owner}, two])
    refute BoardTopics.same_access?([one], [one, two])
    refute BoardTopics.same_access?([one, two], [one])
  end
end
