defmodule KanbanWeb.AgentsLive.AccessWhileOpeningTest do
  @moduledoc """
  Board access that changes between a page's read of the viewer's boards and its
  subscription to their topics (D521), on `/agents` and on `/agents/live/:agent_key`.

  The order is forced: a handler on the repo's query event runs the change in the
  page's own process, right after its read of the boards and before its next step.
  """
  # Not async: the query handler is global.
  use KanbanWeb.ConnCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import KanbanWeb.AgentsLiveHelpers, only: [show_events: 1]
  import Phoenix.LiveViewTest

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias KanbanWeb.AgentKey

  @agent "Claude Opus 5.5"
  @command "mix secret.task --lost"

  setup :register_and_log_in_user

  setup %{user: user} do
    owner = user_fixture()
    kept = team(owner)
    lost = team(owner)
    add(kept, user)
    add(lost, user)

    # Each board numbers its own tasks, so only the titles tell them apart.
    %{
      kept: kept,
      lost: lost,
      kept_task: claim(kept, "Kept task"),
      lost_task: claim(lost, "Lost task")
    }
  end

  defp team(owner) do
    board = ai_optimized_board_fixture(owner)

    %{
      owner: owner,
      board: board,
      cols: board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    }
  end

  defp add(team, user),
    do: {:ok, _} = Boards.add_user_to_board(team.board, user, :read_only, team.owner)

  defp remove(team, user),
    do: {:ok, _} = Boards.remove_user_from_board(team.board, user, team.owner)

  defp claim(team, title) do
    task = task_fixture(team.cols["Ready"], %{title: title})

    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], team.owner, team.board.id, task.identifier, @agent)

    claimed
  end

  # A failed hook reported as an agent does, so it is stored and broadcast.
  defp report_failure(team, task, command) do
    event = %{
      "step" => "after_doing",
      "state" => "failed",
      "attempt" => 1,
      "failed_command" => command
    }

    params = %{"claim_id" => task.claim_id, "agent_name" => @agent, "events" => [event]}
    task = Task |> Repo.get!(task.id) |> Repo.preload(:column)
    {:ok, _} = team.owner |> Scope.for_user() |> AgentActivity.record_events(task, params)
  end

  # Runs the nth of `changes` right after the nth read of the viewer's boards in a
  # process other than the test's, which makes the static render. `ran/1` checks that
  # each one ran, as a handler that raises is dropped without a word.
  defp after_board_reads(changes) do
    ref = make_ref()
    left = start_supervised!({Agent, fn -> Enum.with_index(changes, 1) end}, id: ref)
    config = %{test: self(), ref: ref, left: left}

    :ok = :telemetry.attach(ref, [:kanban, :repo, :query], &__MODULE__.on_query/4, config)
    on_exit(fn -> :telemetry.detach(ref) end)
    {ref, length(changes)}
  end

  @doc false
  def on_query(_event, _measurements, %{query: query}, config) do
    if self() != config.test and board_read?(query), do: run_next(config)
  end

  defp run_next(%{test: test, ref: ref, left: left}) do
    with {change, n} <- Agent.get_and_update(left, &pop/1) do
      change.()
      send(test, {ref, n})
    end
  end

  defp pop([]), do: {nil, []}
  defp pop([next | rest]), do: {next, rest}

  # The query of `Kanban.Boards.list_boards/1`.
  defp board_read?(query),
    do: query =~ ~r/^SELECT b0\."id".+\."access", .+ FROM "boards" AS b0/

  defp ran({ref, count}) do
    for n <- 1..count, do: assert_receive({^ref, ^n}, 2_000)
    :telemetry.detach(ref)
  end

  defp subscriptions(view, topic),
    do: Kanban.PubSub |> Registry.keys(view.pid) |> Enum.count(&(&1 == topic))

  defp followed(view, %{board: %{id: id}}),
    do: {subscriptions(view, "agents:#{id}"), subscriptions(view, "board:#{id}")}

  defp tile?(view, task), do: has_element?(view, "#wall-tile-#{task.id}")

  defp page(owner), do: ~p"/agents/live/#{AgentKey.encode({@agent, to_string(owner.id)})}"

  describe "/agents" do
    test "mount: access removed between the board read and the subscribe leaves no subscription to that board",
         %{conn: conn, user: user} = ctx do
      changes = after_board_reads([fn -> remove(ctx.lost, user) end])
      {:ok, view, _html} = live(conn, ~p"/agents?board_id=#{ctx.lost.board.id}")
      ran(changes)

      assert followed(view, ctx.lost) == {0, 0}
      assert followed(view, ctx.kept) == {1, 1}

      # The filter on the lost board is dropped, and nothing of the board is shown.
      assert tile?(view, ctx.kept_task)
      refute tile?(view, ctx.lost_task)
      refute render(view) =~ "Lost task"
      refute has_element?(view, "option[value='#{ctx.lost.board.id}']")
    end

    # The page follows both boards by then, so the board's own topic tells of the loss.
    test "mount: access removed after the page's last board read is heard of",
         %{conn: conn, user: user} = ctx do
      changes = after_board_reads([fn -> :ok end, fn -> remove(ctx.lost, user) end])
      {:ok, view, _html} = live(conn, ~p"/agents")
      ran(changes)
      send(view.pid, :refresh_agents_data)

      refute render(view) =~ "Lost task"
      assert followed(view, ctx.lost) == {0, 0}
      assert followed(view, ctx.kept) == {1, 1}
    end

    test "mount: losing every board while opening shows an empty page",
         %{conn: conn, user: user} = ctx do
      changes = after_board_reads([fn -> Enum.each([ctx.kept, ctx.lost], &remove(&1, user)) end])
      {:ok, view, _html} = live(conn, ~p"/agents")
      ran(changes)

      assert followed(view, ctx.kept) == {0, 0}
      assert followed(view, ctx.lost) == {0, 0}
      refute has_element?(view, "[data-wall-tile]")
      assert has_element?(view, "[data-latest-activity-empty]")
    end

    test "mount: access lost and regained while opening leaves one subscription to the board",
         %{conn: conn, user: user} = ctx do
      lose = fn -> remove(ctx.lost, user) end
      regain = fn -> add(ctx.lost, user) end

      both = fn ->
        lose.()
        regain.()
      end

      # Given back before the page reads its boards again, and after.
      for changes <- [[both], [lose, regain]] do
        changes = after_board_reads(changes)
        {:ok, view, _html} = live(conn, ~p"/agents")
        ran(changes)
        send(view.pid, :refresh_agents_data)

        assert tile?(view, ctx.lost_task)
        assert followed(view, ctx.lost) == {1, 1}
        assert followed(view, ctx.kept) == {1, 1}
      end
    end

    test "a failed step on a lost board never reaches the page",
         %{conn: conn, user: user} = ctx do
      changes = after_board_reads([fn -> remove(ctx.lost, user) end])
      {:ok, view, _html} = live(conn, ~p"/agents")
      ran(changes)

      report_failure(ctx.lost, ctx.lost_task, @command)

      refute show_events(view) =~ @command
      send(view.pid, :refresh_agents_data)
      refute show_events(view) =~ @command
    end

    test "Agents page: a step event on a board lost while opening changes nothing on the page",
         %{conn: conn, user: user} = ctx do
      changes = after_board_reads([fn -> remove(ctx.lost, user) end])
      {:ok, view, _html} = live(conn, ~p"/agents")
      ran(changes)
      before = render(view)

      report_failure(ctx.lost, ctx.lost_task, @command)
      assert show_events(view) == before

      # A board whose access did not change still updates.
      report_failure(ctx.kept, ctx.kept_task, "mix credo --strict")
      show_events(view)
      assert has_element?(view, "[data-latest-entry=failed]", "mix credo --strict")
    end

    test "sync_boards: access removed between the read and the subscribe leaves no subscription to that board",
         %{conn: conn, user: user} = ctx do
      gained = team(ctx.kept.owner)
      gained_task = claim(gained, "Gained task")
      {:ok, view, _html} = live(conn, ~p"/agents")

      # The gain makes the page read its boards again, and that read still has the board.
      changes = after_board_reads([fn -> remove(gained, user) end])
      add(gained, user)
      ran(changes)
      send(view.pid, :refresh_agents_data)

      refute tile?(view, gained_task)
      assert followed(view, gained) == {0, 0}
      assert followed(view, ctx.kept) == {1, 1}
      assert followed(view, ctx.lost) == {1, 1}

      report_failure(gained, gained_task, @command)
      refute show_events(view) =~ @command
    end
  end

  describe "/agents/live/:agent_key" do
    test "access removed between the board read and the subscribe leaves no agents subscription to that board",
         %{conn: conn, user: user} = ctx do
      changes = after_board_reads([fn -> remove(ctx.lost, user) end])
      {:ok, view, _html} = live(conn, page(ctx.lost.owner))
      ran(changes)

      # The lost board's own topic is kept: it only makes the page read itself again.
      assert followed(view, ctx.lost) == {0, 1}
      assert followed(view, ctx.kept) == {1, 1}
      assert render(view) =~ "Kept task"
      refute render(view) =~ "Lost task"

      report_failure(ctx.lost, ctx.lost_task, @command)
      refute show_events(view) =~ @command
    end

    test "losing every board while opening ends at /agents", %{conn: conn, user: user} = ctx do
      changes = after_board_reads([fn -> Enum.each([ctx.kept, ctx.lost], &remove(&1, user)) end])

      assert {:error, {:live_redirect, %{to: "/agents"}}} = live(conn, page(ctx.lost.owner))
      ran(changes)
    end

    test "access lost and regained while opening leaves one subscription to the board",
         %{conn: conn, user: user} = ctx do
      changes =
        after_board_reads([fn -> remove(ctx.lost, user) end, fn -> add(ctx.lost, user) end])

      {:ok, view, _html} = live(conn, page(ctx.lost.owner))
      ran(changes)

      assert render(view) =~ "Lost task"
      assert followed(view, ctx.lost) == {1, 1}
    end

    test "a board gained and lost between a re-read and the subscribe is not followed",
         %{conn: conn, user: user} = ctx do
      gained = team(ctx.kept.owner)
      claim(gained, "Gained task")
      {:ok, view, _html} = live(conn, page(ctx.kept.owner))

      add(gained, user)
      changes = after_board_reads([fn -> remove(gained, user) end])
      send(view.pid, {Kanban.Boards, :members_changed, ctx.kept.board.id})
      ran(changes)

      refute render(view) =~ "Gained task"
      assert followed(view, gained) == {0, 1}
      assert followed(view, ctx.kept) == {1, 1}
    end
  end
end
