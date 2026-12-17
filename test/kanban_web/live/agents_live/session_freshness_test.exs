defmodule KanbanWeb.AgentsLive.SessionFreshnessTest do
  @moduledoc """
  An open /agents page drops a session between tasks as soon as it stops
  being live or visible: its board is deleted, the viewer loses the board,
  the session's owner is removed from it, its token is revoked, or it passes
  the Silent threshold with no further broadcast.
  """
  use KanbanWeb.ConnCase

  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.AgentSessionsFixtures
  import Kanban.BoardsFixtures

  alias Kanban.ApiTokens
  alias Kanban.Boards

  @between_card "[data-agent-between-tasks]"

  setup [:register_and_log_in_user]

  # Polls render/1 until `check` holds; the refresh is debounced 250 ms behind
  # the broadcast.
  defp eventually(view, check, timeout \\ 2_000) do
    deadline = System.monotonic_time(:millisecond) + timeout
    do_eventually(view, check, deadline)
  end

  defp do_eventually(view, check, deadline) do
    cond do
      check.(view) ->
        true

      System.monotonic_time(:millisecond) >= deadline ->
        false

      true ->
        Process.sleep(50)
        do_eventually(view, check, deadline)
    end
  end

  defp card?(view), do: has_element?(view, @between_card)

  defp subscribed?(view, topic),
    do: topic in Registry.keys(Kanban.PubSub, view.pid)

  test "deleting the board drops its session from the open page", %{conn: conn, user: user} do
    board = board_fixture(user)
    user |> session_token_fixture(board) |> live_session_fixture(%{agent_name: "Codex"})

    {:ok, view, _html} = live(conn, ~p"/agents")
    assert card?(view)

    {:ok, _} = Boards.delete_board(board, user)

    assert eventually(view, &(not card?(&1)))
    refute subscribed?(view, "agents:#{board.id}")
    refute subscribed?(view, "board:#{board.id}")
  end

  test "a viewer removed from a board stops seeing its sessions", %{conn: conn, user: user} do
    owner = user_fixture()
    board = board_fixture(owner)
    {:ok, _} = Boards.add_user_to_board(board, user, :read_only, owner)
    owner |> session_token_fixture(board) |> live_session_fixture(%{agent_name: "Codex"})

    {:ok, view, _html} = live(conn, ~p"/agents?board_id=#{board.id}")
    assert card?(view)

    {:ok, _} = Boards.remove_user_from_board(board, user, owner)

    assert eventually(view, &(not card?(&1)))
    refute subscribed?(view, "agents:#{board.id}")
    refute subscribed?(view, "board:#{board.id}")
  end

  test "a session whose owner is removed from the board leaves the page",
       %{conn: conn, user: user} do
    board = board_fixture(user)
    member = user_fixture()
    {:ok, _} = Boards.add_user_to_board(board, member, :modify, user)
    member |> session_token_fixture(board) |> live_session_fixture(%{agent_name: "Codex"})

    {:ok, view, _html} = live(conn, ~p"/agents")
    assert card?(view)

    {:ok, _} = Boards.remove_user_from_board(board, member, user)

    assert eventually(view, &(not card?(&1)))
    assert subscribed?(view, "agents:#{board.id}")
  end

  test "revoking the session's token drops it from the open page", %{conn: conn, user: user} do
    board = board_fixture(user)
    token = session_token_fixture(user, board)
    live_session_fixture(token, %{agent_name: "Codex"})

    {:ok, view, _html} = live(conn, ~p"/agents")
    assert card?(view)

    {:ok, _} = ApiTokens.revoke_api_token(token)

    assert eventually(view, &(not card?(&1)))
  end

  test "a session that goes silent leaves the page with no broadcast",
       %{conn: conn, user: user} do
    board = board_fixture(user)
    # Silent in about 1.5 seconds: the page's timer refreshes it away.
    signal_at = DateTime.add(DateTime.utc_now(), -silent_seconds() * 1000 + 1_500, :millisecond)

    user
    |> session_token_fixture(board)
    |> live_session_fixture(%{agent_name: "Codex"}, now: signal_at)

    {:ok, view, _html} = live(conn, ~p"/agents")
    assert card?(view)

    assert eventually(view, &(not card?(&1)), 5_000)
  end

  test "other messages on a board topic leave the page as it is", %{conn: conn, user: user} do
    board = board_fixture(user)
    user |> session_token_fixture(board) |> live_session_fixture(%{agent_name: "Codex"})

    {:ok, view, _html} = live(conn, ~p"/agents")
    send(view.pid, {:task_moved, :anything})

    assert card?(view)
    assert subscribed?(view, "board:#{board.id}")
  end
end
