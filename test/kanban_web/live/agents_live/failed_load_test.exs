defmodule KanbanWeb.AgentsLive.FailedLoadTest do
  @moduledoc """
  How an open Agents page recovers from a load that failed with a database error (D522):
  it tries again by itself, later after each failure in a row, with one timer at most.

  A test never waits for a retry. It reads the timer the page holds, and then sends the
  page the message that timer would.
  """
  # Not async: the LiveViews read the test's database connection.
  use KanbanWeb.ConnCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import Phoenix.LiveViewTest

  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks

  @message "Agent data could not be refreshed just now."
  @refusal "It may have been deleted, or you are not an owner of its board."

  setup :register_and_log_in_user

  setup %{user: user} do
    owner = user_fixture()
    %{owner: owner, kept: team(owner, user), lost: team(owner, user)}
  end

  defp team(owner, user) do
    board = ai_optimized_board_fixture(owner)
    {:ok, _} = Boards.add_user_to_board(board, user, :modify, owner)
    ready = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))
    %{owner: owner, board: board, ready: ready}
  end

  defp claim(team, title) do
    task = task_fixture(team.ready, %{title: title})

    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], team.owner, team.board.id, task.identifier, "Runner")

    claimed
  end

  # A task that the agent "Finisher", who holds nothing, completed just now.
  defp finish(team, title) do
    done = team.board |> Columns.list_columns() |> Enum.find(&(&1.name == "Done"))

    team
    |> claim(title)
    |> Ecto.Changeset.change(
      column_id: done.id,
      status: :completed,
      completed_at: DateTime.utc_now(:second),
      completed_by_agent: "Finisher",
      completed_by_id: team.owner.id
    )
    |> Repo.update!()
  end

  # Selects the agent `name` of `owner`, as a click on it does.
  defp select(view, name, owner),
    do: render_click(view, "select_agent", %{"agent" => name, "owner" => "#{owner.id}"})

  # The viewer loses the board `lost`, and the page hears of it once the reads fail.
  defp lose(view, %{lost: lost, user: user}) do
    :ok = :sys.suspend(view.pid)
    {:ok, _} = Boards.remove_user_from_board(lost.board, user, lost.owner)
    break_reads()
    :ok = :sys.resume(view.pid)
  end

  defp wall(conn) do
    {:ok, view, _html} = live(conn, ~p"/agents")
    view
  end

  # A temporary table shadows the real one, so the read of the tasks fails and the
  # read of the viewer's boards does not. A plan made before it would still read the real
  # table, so the plans go too.
  defp break_reads do
    Repo.query!("CREATE TEMPORARY TABLE tasks (shadow integer)")
    Repo.query!("DISCARD PLANS")
  end

  defp mend_reads, do: Repo.query!("DROP TABLE pg_temp.tasks")

  # The page runs the load its timer asks for. Gives the page's HTML.
  defp load(view) do
    send(view.pid, :refresh_agents_data)
    render(view)
  end

  defp fail(view) do
    log = ExUnit.CaptureLog.capture_log(fn -> load(view) end)
    assert log =~ "load failed, keeping last-good data"
    render(view)
  end

  defp assigns(view), do: :sys.get_state(view.pid).socket.assigns
  defp timer(view), do: assigns(view).load_timer
  defp left(view), do: view |> timer() |> Process.read_timer()

  # Sends the test the result of each query that `view` runs.
  defp follow_queries(view) do
    test = self()
    handler = "failed-load-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:kanban, :repo, :query],
      fn _event, _measurements, %{result: {result, _}}, pid ->
        if self() == pid, do: send(test, {:query, result})
      end,
      view.pid
    )

    on_exit(fn -> :telemetry.detach(handler) end)
  end

  defp queries do
    receive do
      {:query, result} -> [result | queries()]
    after
      0 -> []
    end
  end

  test "loader: a failed read is tried again and then shows fresh data", ctx do
    view = wall(ctx.conn)
    break_reads()
    assert fail(view) =~ @message
    assert left(view) in 1_000..3_000

    mend_reads()
    claim(ctx.kept, "Fresh task")
    html = load(view)
    assert html =~ "Fresh task"
    refute html =~ @message
    assert timer(view) == nil
  end

  test "loader: repeated failures keep trying without piling up timers", ctx do
    view = wall(ctx.conn)
    break_reads()

    timers =
      for longest <- [3_000, 6_000, 12_000, 24_000, 48_000, 90_000, 90_000] do
        fail(view)
        assert left(view) in div(longest, 2)..longest
        timer(view)
      end

    # Only the last one still waits.
    assert [last | earlier] = Enum.reverse(timers)
    assert is_integer(Process.read_timer(last))
    for timer <- earlier, do: refute(Process.read_timer(timer))

    # A read that works ends the row, so the next failure waits as the first did.
    mend_reads()
    refute load(view) =~ @message
    refute Process.read_timer(last)
    break_reads()
    assert fail(view) =~ @message
    assert left(view) in 1_000..3_000
  end

  test "loader: a page closed while a retry waits leaves nothing behind", ctx do
    view = wall(ctx.conn)
    break_reads()
    fail(view)
    timer = timer(view)
    assert is_integer(Process.read_timer(timer))

    GenServer.stop(view.pid)
    refute Process.read_timer(timer)
  end

  test "loader: a board lost while a retry waits is not shown by the retry", ctx do
    claim(ctx.kept, "Kept task")
    claim(ctx.lost, "Lost task")
    view = wall(ctx.conn)
    break_reads()
    assert fail(view) =~ "Lost task"

    # The removal reads the tasks itself, so the database works for just that long. The
    # page stands still meanwhile, and then hears of the loss before the retry.
    :sys.suspend(view.pid)
    mend_reads()
    {:ok, _} = Boards.remove_user_from_board(ctx.lost.board, ctx.user, ctx.owner)
    break_reads()
    :sys.resume(view.pid)
    html = fail(view)
    refute html =~ "Lost task"
    assert html =~ "Kept task"

    mend_reads()
    html = load(view)
    refute html =~ "Lost task"
    assert html =~ "Kept task"
  end

  test "Agents page: a failed reload recovers without the person doing anything", ctx do
    view = wall(ctx.conn)
    follow_queries(view)

    # The page hears of the claim, and the reload it causes fails.
    :sys.suspend(view.pid)
    claim(ctx.kept, "Claimed task")
    break_reads()

    ExUnit.CaptureLog.capture_log(fn ->
      :sys.resume(view.pid)
      assert_receive {:query, :error}, 2_000
      html = render(view)
      assert html =~ @message
      refute html =~ "Claimed task"
    end)

    # Nothing else happens: only the page's own timer is left to bring the data.
    mend_reads()
    refute assigns(view).refresh_scheduled?
    assert left(view) in 1..3_000
    html = load(view)
    assert html =~ "Claimed task"
    refute html =~ @message
  end

  test "a first load that fails is tried again too", ctx do
    claim(ctx.kept, "Kept task")
    break_reads()
    {view, _log} = ExUnit.CaptureLog.with_log(fn -> wall(ctx.conn) end)
    assert render(view) =~ @message
    refute render(view) =~ "Kept task"
    assert left(view) in 1_000..3_000

    mend_reads()
    html = load(view)
    assert html =~ "Kept task"
    refute html =~ @message
  end

  test "a change on a board does not wait for a long retry", ctx do
    view = wall(ctx.conn)
    break_reads()
    for _ <- 1..6, do: fail(view)
    assert left(view) > 50_000
    mend_reads()

    follow_queries(view)
    claim(ctx.kept, "Changed task")
    assert_receive {:query, :ok}, 2_000
    assert render(view) =~ "Changed task"
    assert timer(view) == nil
  end

  test "a message the viewer closed does not come back with the next failure", ctx do
    view = wall(ctx.conn)
    break_reads()
    assert fail(view) =~ @message
    refute render_click(view, "lv:clear-flash", %{"key" => "error"}) =~ @message
    refute fail(view) =~ @message
  end

  test "another action's message outlives the retries and the recovery", ctx do
    view = wall(ctx.conn)
    break_reads()
    fail(view)

    ExUnit.CaptureLog.capture_log(fn ->
      assert render_click(view, "release_task", %{"id" => "none"}) =~ @refusal
    end)

    assert fail(view) =~ @refusal
    mend_reads()
    assert load(view) =~ @refusal
  end

  test "dropping a lost board's content asks nothing of a database that is failing", ctx do
    claim(ctx.kept, "Kept task")
    claim(ctx.lost, "Lost task")
    view = wall(ctx.conn)
    {:ok, _} = Boards.remove_user_from_board(ctx.lost.board, ctx.user, ctx.owner)
    # The page has read its boards again, and its load is still to come.
    assert assigns(view).board_lost?

    break_reads()
    follow_queries(view)
    refute fail(view) =~ "Lost task"
    assert List.last(queries()) == :error
  end

  describe "what the viewer does while the reads fail" do
    test "a choice of board or status leaves the message on the page", ctx do
      claim(ctx.kept, "Kept task")
      view = wall(ctx.conn)
      break_reads()
      fail(view)

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          board = [board_id: ctx.lost.board.id]
          assert render_patch(view, ~p"/agents?#{board}") =~ @message
          assert render_patch(view, ~p"/agents?#{board ++ [status: "active"]}") =~ @message
        end)

      # The log says what failed, and names no task.
      assert log =~ "load failed"
      refute log =~ "Kept task"

      mend_reads()
      refute load(view) =~ @message
      refute render_patch(view, ~p"/agents") =~ @message
    end

    test "unfollowing an agent leaves the message on the page", ctx do
      claim(ctx.kept, "Kept task")
      view = wall(ctx.conn)
      select(view, "Runner", ctx.owner)
      render_click(view, "toggle_follow", %{"follow" => "true"})
      break_reads()
      fail(view)
      assert render_click(view, "toggle_follow", %{"follow" => "false"}) =~ @message
      refute assigns(view).agent_panel.following
    end

    test "an action that succeeds brings the message back in place of a refusal", ctx do
      claim(ctx.kept, "Kept task")
      view = wall(ctx.conn)
      select(view, "Runner", ctx.owner)
      render_click(view, "toggle_follow", %{"follow" => "true"})
      break_reads()
      fail(view)

      ExUnit.CaptureLog.capture_log(fn ->
        refute render_click(view, "release_task", %{"id" => "none"}) =~ @message
      end)

      html = render_click(view, "toggle_follow", %{"follow" => "false"})
      assert html =~ @message
      refute html =~ @refusal
    end

    test "a failing reload leaves an action's refusal, and says so once that is closed", ctx do
      view = wall(ctx.conn)
      break_reads()

      ExUnit.CaptureLog.capture_log(fn ->
        html = render_click(view, "release_task", %{"id" => "none"})
        assert html =~ @refusal
        refute html =~ @message
      end)

      render_click(view, "lv:clear-flash", %{"key" => "error"})
      assert fail(view) =~ @message
    end

    test "an action does not bring back a message the viewer closed", ctx do
      claim(ctx.kept, "Kept task")
      view = wall(ctx.conn)
      select(view, "Runner", ctx.owner)
      render_click(view, "toggle_follow", %{"follow" => "true"})
      break_reads()
      fail(view)
      render_click(view, "lv:clear-flash", %{"key" => "error"})

      refute render_click(view, "toggle_follow", %{"follow" => "false"}) =~ @message
    end
  end

  describe "an agent's own page" do
    setup ctx do
      claim(ctx.kept, "Kept task")
      key = KanbanWeb.AgentKey.encode({"Runner", to_string(ctx.owner.id)})
      {:ok, view, _html} = live(ctx.conn, ~p"/agents/live/#{key}")
      render_click(view, "toggle_follow", %{"follow" => "true"})
      %{view: view}
    end

    test "an action leaves the message there until a load works", %{view: view} do
      break_reads()
      assert refresh(view) =~ @message
      assert render_click(view, "toggle_follow", %{"follow" => "false"}) =~ @message

      mend_reads()
      refute refresh(view) =~ @message
    end

    test "an action that succeeds brings the message back in place of a refusal", %{view: view} do
      break_reads()
      refresh(view)

      ExUnit.CaptureLog.capture_log(fn ->
        refute render_click(view, "release_task", %{"id" => "none"}) =~ @message
      end)

      assert render_click(view, "toggle_follow", %{"follow" => "false"}) =~ @message
    end

    test "a change of the board's members reads the page again and takes the message off", ctx do
      break_reads()
      assert refresh(ctx.view) =~ @message
      mend_reads()

      {:ok, _} = Boards.add_user_to_board(ctx.kept.board, user_fixture(), :modify, ctx.owner)
      refute render(ctx.view) =~ @message
    end

    test "an agent that has left the page's data takes the message off too", ctx do
      break_reads()
      refresh(ctx.view)
      mend_reads()
      Repo.delete_all(Kanban.Tasks.Task)

      refute refresh(ctx.view) =~ @message
    end

    defp refresh(view) do
      ExUnit.CaptureLog.capture_log(fn ->
        send(view.pid, :refresh)
        render(view)
      end)

      render(view)
    end
  end

  describe "a choice while the reads fail" do
    test "selecting an agent keeps the page, and says why no panel opened", ctx do
      claim(ctx.kept, "Kept task")
      view = wall(ctx.conn)
      break_reads()

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          html = select(view, "Runner", ctx.owner)
          assert html =~ @message
          assert html =~ "Kept task"
        end)

      assert log =~ "load failed"
      assert assigns(view).selected_agent == nil
      # The page tries again by itself, as after a load that failed.
      assert left(view) in 1_000..3_000

      # Another click neither puts that try off nor adds one.
      waiting = timer(view)
      ExUnit.CaptureLog.capture_log(fn -> select(view, "Runner", ctx.owner) end)
      assert timer(view) == waiting

      mend_reads()
      refute load(view) =~ @message
      select(view, "Runner", ctx.owner)
      assert assigns(view).agent_panel
    end

    test "a change of board leaves an idle agent's panel open and marked", ctx do
      finish(ctx.kept, "Kept work")
      view = wall(ctx.conn)
      select(view, "Finisher", ctx.owner)
      break_reads()

      ExUnit.CaptureLog.capture_log(fn ->
        render_patch(view, ~p"/agents?board_id=#{ctx.kept.board.id}")
      end)

      assert %{selected_agent: {"Finisher", _}, agent_panel: %{}} = assigns(view)

      # The agent has no work on this board, so the load that works closes its panel.
      mend_reads()
      render_patch(view, ~p"/agents?board_id=#{ctx.lost.board.id}")
      assert %{selected_agent: nil, agent_panel: nil} = assigns(view)
    end
  end

  describe "an idle agent's open panel, when a board is lost and the load fails" do
    test "stays open when the agent has work on a board that is left", ctx do
      finish(ctx.kept, "Kept work")
      claim(ctx.lost, "Lost task")
      view = wall(ctx.conn)
      select(view, "Finisher", ctx.owner)

      lose(view, ctx)
      refute fail(view) =~ "Lost task"
      assert %{agent_panel: %{last_completed: %{title: "Kept work"}}} = assigns(view)

      mend_reads()
      load(view)
      assert %{agent_panel: %{last_completed: %{title: "Kept work"}}} = assigns(view)
    end

    test "holds nothing of the lost board", ctx do
      finish(ctx.kept, "Kept work")
      finish(ctx.lost, "Lost work")
      view = wall(ctx.conn)
      select(view, "Finisher", ctx.owner)
      assert render(view) =~ "Lost work"

      lose(view, ctx)
      refute fail(view) =~ "Lost work"
      assert %{earlier_today: [%{title: "Kept work"}]} = assigns(view).agent_panel
    end

    test "closes when all the agent's work is on the lost board", ctx do
      finish(ctx.lost, "Lost work")
      view = wall(ctx.conn)
      select(view, "Finisher", ctx.owner)

      lose(view, ctx)
      refute fail(view) =~ "Lost work"
      assert %{selected_agent: nil, agent_panel: nil} = assigns(view)
    end
  end
end
