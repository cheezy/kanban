defmodule KanbanWeb.AgentsLive.WallUpNextTest do
  @moduledoc """
  The Up next card on `/agents` (W3372): where it shows, and that it follows the tasks
  in Ready by itself.

  The changes are made through `Kanban.Tasks` and `Kanban.Columns`, and the page is
  never told to reload, so each test also shows that the change's own broadcast
  reaches it.
  """
  # Not async: the LiveViews read the test's database connection.
  use KanbanWeb.ConnCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers
  import Phoenix.LiveViewTest

  alias Kanban.Agents
  alias Kanban.ApiTokens
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.BulkActions
  alias KanbanWeb.AgentsLive.Filters

  @agent "Claude Opus 5.6"

  setup :register_and_log_in_user

  setup %{user: user} do
    %{team: team(user)}
  end

  defp team(owner) do
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    %{owner: owner, board: board, cols: cols}
  end

  defp wall(conn, path \\ "/agents") do
    {:ok, view, _html} = live(conn, path)
    view
  end

  defp refresh_scheduled?(view), do: :sys.get_state(view.pid).socket.assigns.refresh_scheduled?

  # Waits until the reload the page has scheduled for itself has run.
  defp settle(view, attempts \\ 100) do
    cond do
      not refresh_scheduled?(view) ->
        view

      attempts == 0 ->
        flunk("the page's own refresh never ran")

      true ->
        Process.sleep(20)
        settle(view, attempts - 1)
    end
  end

  defp listed(view, list) do
    view
    |> render()
    |> LazyHTML.from_document()
    |> LazyHTML.query("[data-up-next-#{list}] [data-up-next-task]")
    |> LazyHTML.attribute("data-up-next-task")
  end

  defp ready(view), do: view |> settle() |> listed("ready")
  defp blocked(view), do: view |> settle() |> listed("blocked")

  describe "where the card shows" do
    test "the card is below Finished today and shows with every status", ctx do
      task = task_fixture(ctx.team.cols["Ready"])

      for status <- [nil | Filters.statuses()] do
        view = wall(ctx.conn, ~p"/agents?#{Filters.query(nil, status)}")
        assert {status, listed(view, "ready")} == {status, [task.identifier]}
      end

      cards = ctx.conn |> wall() |> render() |> LazyHTML.from_document()

      assert cards
             |> LazyHTML.query("[data-wall-cards] > div:last-child > [data-wall-up-next]")
             |> Enum.count() == 1
    end

    test "each task opens its page", ctx do
      task = task_fixture(ctx.team.cols["Ready"], %{title: "Open me"})
      view = wall(ctx.conn)

      result =
        view |> element("[data-up-next-task=#{task.identifier}] a") |> render_click()

      {:ok, _page, html} =
        follow_redirect(result, ctx.conn, ~p"/boards/#{ctx.team.board}/tasks/#{task}/edit")

      assert html =~ "Open me"
    end

    test "it follows the board menu", ctx do
      two = team(ctx.user)
      one_task = task_fixture(ctx.team.cols["Ready"])
      two_task = task_fixture(two.cols["Ready"])

      view = wall(ctx.conn)
      # Of two with the same priority and position, the older one is first.
      assert ready(view) == [one_task.identifier, two_task.identifier]

      render_patch(view, "/agents?board_id=#{two.board.id}")
      assert ready(view) == [two_task.identifier]
    end

    # Edge case: a viewer with no board.
    test "a viewer with no board sees no card", ctx do
      conn = log_in_user(build_conn(), user_fixture())

      refute has_element?(wall(conn), "[data-wall-up-next]")
      assert has_element?(wall(ctx.conn), "[data-wall-up-next]", "Nothing is ready to start.")
    end

    test "the first paint, before anything is read, has no card", ctx do
      refute ctx.conn |> get("/agents") |> html_response(200) =~ "data-wall-up-next"
    end

    test "it says that no agent is working by the page's Working number", ctx do
      task_fixture(ctx.team.cols["Ready"])
      other = task_fixture(ctx.team.cols["Ready"])
      view = wall(ctx.conn, "/agents?status=waiting")
      assert has_element?(view, "[data-up-next-nobody]", "No agent is working.")

      claim(ctx.team, other)
      refute has_element?(settle(view), "[data-up-next-nobody]")
      assert has_element?(view, "[data-wall-stat=working] [data-wall-stat-value]", "1")
    end
  end

  defp claim(team, task) do
    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], team.owner, team.board.id, task.identifier, @agent)

    claimed
  end

  describe "how the card follows the tasks" do
    test "a task claimed since the last load leaves the card on the next one", ctx do
      first = task_fixture(ctx.team.cols["Ready"])
      second = task_fixture(ctx.team.cols["Ready"])
      view = wall(ctx.conn)
      assert ready(view) == [first.identifier, second.identifier]

      claim(ctx.team, first)
      assert ready(view) == [second.identifier]
    end

    test "moving a task to Ready puts it on the card", ctx do
      task = task_fixture(ctx.team.cols["Backlog"])
      view = wall(ctx.conn)
      assert ready(view) == []

      {:ok, moved} = Tasks.move_task(task, ctx.team.cols["Ready"], 0)
      assert ready(view) == [task.identifier]

      {:ok, _moved} = Tasks.move_task(moved, ctx.team.cols["Backlog"], 0)
      assert ready(view) == []
    end

    test "an edit, an archive and a delete of an unclaimed task show", ctx do
      [first, second, third] = for _ <- 1..3, do: task_fixture(ctx.team.cols["Ready"])
      view = wall(ctx.conn)

      {:ok, third} = Tasks.update_task(third, %{priority: :critical, title: "Now first"})
      assert ready(view) == [third.identifier, first.identifier, second.identifier]
      assert has_element?(view, "[data-up-next-task=#{third.identifier}]", "Now first")

      {:ok, _task} = Tasks.archive_task(first)
      assert ready(view) == [third.identifier, second.identifier]

      {:ok, _task} = Tasks.delete_task(second, ctx.user)
      assert ready(view) == [third.identifier]
    end

    test "a task that is unblocked moves to the ready ones", ctx do
      first = task_fixture(ctx.team.cols["Backlog"])
      waiting = task_fixture(ctx.team.cols["Ready"])
      {:ok, waiting} = Tasks.update_task(waiting, %{dependencies: [first.identifier]})
      view = wall(ctx.conn)
      assert {ready(view), blocked(view)} == {[], [waiting.identifier]}

      # A drag to Done, of a task nobody claimed.
      {:ok, _moved} = Tasks.move_task(first, ctx.team.cols["Done"], 0)
      assert {ready(view), blocked(view)} == {[waiting.identifier], []}
    end

    test "Agents page: archiving a dependency changes the reason on the open card", ctx do
      first = task_fixture(ctx.team.cols["Backlog"], %{title: "The first"})
      waiting = task_fixture(ctx.team.cols["Ready"])
      {:ok, waiting} = Tasks.update_task(waiting, %{dependencies: [first.identifier]})
      view = wall(ctx.conn)
      row = "[data-up-next-task=#{waiting.identifier}]"
      # The whole text, as the reason without the archive begins the same way.
      reason = fn text -> has_element?(view, "#{row} [data-up-next-reason]", text) end
      plain = "Waiting for #{first.identifier} The first"

      assert blocked(view) == [waiting.identifier]
      assert reason.(~r/^\s*#{plain}\s*$/)

      {:ok, archived} = Tasks.archive_task(first)
      assert blocked(view) == [waiting.identifier]
      assert reason.("#{plain}, which is archived")

      {:ok, _task} = Tasks.unarchive_task(archived)
      assert blocked(view) == [waiting.identifier]
      assert reason.(~r/^\s*#{plain}\s*$/)
    end

    test "Task form: saving In Progress on a Ready task changes the open card", ctx do
      task = task_fixture(ctx.team.cols["Ready"])
      view = wall(ctx.conn)
      reason = "[data-up-next-task=#{task.identifier}] [data-up-next-reason]"
      assert {ready(view), blocked(view)} == {[task.identifier], []}

      for {status, shown} <- [
            {"in_progress", "Marked as in progress"},
            {"completed", "Marked as completed"}
          ] do
        save_status(ctx, task, status)
        assert {ready(view), blocked(view)} == {[], [task.identifier]}
        assert has_element?(view, reason, shown)
        assert has_element?(view, "#wall-up-next-blocked", "1 task in Ready cannot start yet")
        # The API still hands out nothing.
        assert api_next(ctx.team) == {404, nil}

        save_status(ctx, task, "open")
        assert {ready(view), blocked(view)} == {[task.identifier], []}
        refute has_element?(view, reason)
      end

      assert api_next(ctx.team) == {200, task.identifier}
    end

    test "Task form: a claimed task saved as Blocked or Open keeps its files on the open card",
         ctx do
      files = %{key_files: [%{file_path: "lib/shared.ex", position: 0}]}
      [first, second] = for _ <- 1..2, do: task_fixture(ctx.team.cols["Ready"], files)
      claim(ctx.team, first)
      view = wall(ctx.conn)

      # From Completed, whose task is not on the card, as well as from In Progress.
      for status <- ["blocked", "completed", "open", "completed", "blocked"] do
        save_status(ctx, first, status)

        expected =
          if status == "completed",
            do: {[second.identifier], []},
            else: {[], [second.identifier]}

        assert {status, {ready(view), blocked(view)}} == {status, expected}
      end

      assert has_element?(view, "[data-up-next-reason]", "Shares files with #{first.identifier}")
    end

    defp save_status(ctx, task, status) do
      {:ok, form, _html} =
        live(ctx.conn, ~p"/boards/#{ctx.team.board}/tasks/#{task}/edit")

      form |> form("#task-form", task: %{status: status}) |> render_submit()
    end

    test "Agents page: moving a goal to Doing leaves its task ready on the open card", ctx do
      files = [%{file_path: "lib/kanban/shared.ex", position: 0}]
      %{"Backlog" => backlog, "Ready" => ready, "Doing" => doing} = ctx.team.cols
      goal = task_fixture(backlog, %{type: :goal, key_files: files})
      task = task_fixture(ready, %{key_files: files, parent_id: goal.id})
      view = wall(ctx.conn)

      {:ok, moved} = goal |> Repo.reload!() |> Tasks.move_task(doing, 0)
      assert {moved.column_id, moved.status} == {doing.id, :in_progress}
      assert {ready(view), blocked(view)} == {[task.identifier], []}

      # Read again as well, not only left as it was.
      assert ctx.conn |> wall() |> ready() == [task.identifier]
    end

    test "a review that sends an unclaimed task back holds its files on the open card (D589)",
         ctx do
      files = [%{file_path: "lib/kanban/shared.ex", position: 0}]
      %{"Backlog" => backlog, "Ready" => ready, "Doing" => doing} = ctx.team.cols
      first = task_fixture(backlog)
      sent = task_fixture(ready, %{key_files: files, needs_review: true})
      task = task_fixture(ready, %{key_files: files})
      {:ok, sent} = Tasks.update_task(sent, %{dependencies: [first.identifier]})
      {:ok, _moved} = Tasks.move_task(sent, ctx.team.cols["Review"], 0)

      sent =
        sent
        |> Repo.reload!()
        |> Ecto.Changeset.change(review_status: :changes_requested)
        |> Repo.update!()

      # Blocked, it holds no file in Review.
      assert sent.status == :blocked
      view = wall(ctx.conn)
      assert {ready(view), blocked(view)} == {[task.identifier], []}

      {:ok, back} = Tasks.mark_reviewed(sent, ctx.user)
      assert {back.column_id, back.status} == {doing.id, :in_progress}
      assert {ready(view), blocked(view)} == {[], [task.identifier]}
    end

    test "a column renamed to Ready puts its tasks on the card", ctx do
      task = task_fixture(ctx.team.cols["Backlog"])
      view = wall(ctx.conn)

      rename = &Columns.update_column(ctx.team.cols[&1], %{name: &2}, ctx.user)
      {:ok, _column} = rename.("Ready", "Later")
      {:ok, _column} = rename.("Backlog", "Ready")
      assert ready(view) == [task.identifier]
    end

    test "a new order of the tasks in Ready shows", ctx do
      [first, second] = for _ <- 1..2, do: task_fixture(ctx.team.cols["Ready"])
      view = wall(ctx.conn)
      assert ready(view) == [first.identifier, second.identifier]

      :ok = Tasks.reorder_tasks(ctx.team.cols["Ready"], [second.id, first.id])
      assert ready(view) == [second.identifier, first.identifier]
    end

    test "a bulk archive of a ready task and a task of the Backlog shows", ctx do
      task = task_fixture(ctx.team.cols["Ready"])
      last = task_fixture(ctx.team.cols["Backlog"])
      view = wall(ctx.conn)
      assert ready(view) == [task.identifier]

      {:ok, %{count: 2}} =
        BulkActions.archive(ctx.scope, ctx.team.board, [task.id, last.id])

      assert ready(view) == []
    end

    test "a bulk assign of a ready task and a task of the Backlog shows", ctx do
      task = task_fixture(ctx.team.cols["Ready"])
      last = task_fixture(ctx.team.cols["Backlog"])
      view = wall(ctx.conn)
      name = Agents.owner_label(ctx.user)
      row = "[data-up-next-task=#{task.identifier}]"
      refute has_element?(settle(view), row, name)

      {:ok, %{count: 2}} =
        BulkActions.assign(ctx.scope, ctx.team.board, [task.id, last.id], ctx.user.id)

      assert has_element?(settle(view), row, name)
    end

    test "a bulk action and a new order that cannot change the card cause no reload", ctx do
      task_fixture(ctx.team.cols["Ready"])
      backlog = for _ <- 1..2, do: task_fixture(ctx.team.cols["Backlog"])
      [first, second] = Enum.map(backlog, & &1.id)
      view = settle(wall(ctx.conn))

      :ok = Tasks.reorder_tasks(ctx.team.cols["Backlog"], [second, first])
      refute refresh_scheduled?(view)

      {:ok, %{count: 2}} = BulkActions.archive(ctx.scope, ctx.team.board, [first, second])
      refute refresh_scheduled?(view)
    end

    test "an edit that cannot change the card causes no reload", ctx do
      task_fixture(ctx.team.cols["Ready"])
      backlog = task_fixture(ctx.team.cols["Backlog"])
      goal = task_fixture(ctx.team.cols["Ready"], %{type: :goal})
      view = settle(wall(ctx.conn))

      for task <- [backlog, goal] do
        {:ok, _task} = Tasks.update_task(task, %{title: "Another title"})
        refute refresh_scheduled?(view)
      end

      {:ok, _task} = backlog |> Repo.reload!() |> Tasks.move_task(ctx.team.cols["Ready"], 0)
      assert refresh_scheduled?(view)
      settle(view)
    end

    test "a repeated change waits for one reload", ctx do
      task = task_fixture(ctx.team.cols["Ready"])
      view = settle(wall(ctx.conn))
      attach_telemetry([:kanban, :repo, :query], any_process: true)

      {:ok, task} = Tasks.update_task(task, %{title: "One"})
      assert refresh_scheduled?(view)
      {:ok, _task} = Tasks.update_task(task, %{title: "Two"})
      assert has_element?(settle(view), "[data-up-next-task]", "Two")

      # Long enough for a reload of the second change's own.
      Process.sleep(100)
      render(view)
      assert reads_of_ready() == 1
    end
  end

  describe "which boards count" do
    # Edge case: the board filter picks a board that is not AI optimized.
    test "up next: filtering to such a board shows the empty state", ctx do
      plain = plain_team(ctx.user)
      ready_task(plain, "W701")
      ready_task(ctx.team, "W702")
      view = wall(ctx.conn)
      assert ready(view) == ["W702"]

      render_patch(view, "/agents?board_id=#{plain.board.id}")
      assert {ready(view), blocked(view)} == {[], []}
      assert has_element?(view, "[data-up-next-none]", "Nothing is ready to start.")
      refute has_element?(view, "[data-up-next-nobody]")
    end

    # Edge case: the setting changes while the page is open. Nothing in Stride changes
    # it after a board is created, so the row is changed here, and an edit of a task
    # makes the page read again.
    test "up next: turning the setting on or off updates the open page", ctx do
      plain = plain_team(ctx.user)
      task = task_fixture(plain.cols["Ready"])
      view = wall(ctx.conn)
      assert ready(view) == []

      board = set_ai_optimized(plain.board, true)
      {:ok, task} = Tasks.update_task(task, %{title: "Turned on"})
      assert ready(view) == [task.identifier]
      assert has_element?(view, "[data-up-next-task=#{task.identifier}]", "Turned on")

      set_ai_optimized(board, false)
      {:ok, _task} = Tasks.update_task(task, %{title: "Turned off"})
      assert ready(view) == []
    end

    test "Agents page: the card matches the API's next task across both kinds of board", ctx do
      two = team(ctx.user)
      plain = plain_team(ctx.user)
      ready_task(plain, "W701", %{priority: :critical})
      ready_task(ctx.team, "W702", %{priority: :low})
      ready_task(two, "W703", %{priority: :high})

      assert api_next(ctx.team) == {200, "W702"}
      assert api_next(two) == {200, "W703"}
      # No agent can connect to this board, so nothing on it is ever handed out.
      assert api_next(plain) == {401, nil}

      view = wall(ctx.conn)
      assert ready(view) == ["W703", "W702"]
      assert has_element?(view, "#wall-up-next-ready", "2 tasks are ready to start")

      for team <- [ctx.team, two, plain] do
        render_patch(view, "/agents?board_id=#{team.board.id}")
        {_status, next} = api_next(team)
        assert {team.board.id, ready(view)} == {team.board.id, List.wrap(next)}
      end
    end
  end

  # A board that is not AI optimized, with a Ready column.
  defp plain_team(owner) do
    board = board_fixture(owner)
    %{owner: owner, board: board, cols: %{"Ready" => column_fixture(board, %{name: "Ready"})}}
  end

  # Boards number their tasks alike, so a task gets an identifier no other board has.
  defp ready_task(team, identifier, attrs \\ %{}) do
    team.cols["Ready"]
    |> task_fixture(attrs)
    |> Ecto.Changeset.change(identifier: identifier)
    |> Repo.update!()
  end

  defp set_ai_optimized(board, value),
    do: board |> Ecto.Changeset.change(ai_optimized_board: value) |> Repo.update!()

  # What `GET /api/tasks/next` answers an agent with a token for the team's board.
  defp api_next(%{owner: owner, board: board}) do
    {:ok, {_token, plain_text}} = ApiTokens.create_api_token(owner, board, %{"name" => "Next"})

    conn =
      build_conn()
      |> put_req_header("accept", "application/json")
      |> put_req_header("authorization", "Bearer #{plain_text}")
      |> get(~p"/api/tasks/next")

    {conn.status, json_response(conn, conn.status)["data"]["identifier"]}
  end

  # How many times the tasks in Ready were read for the card.
  defp reads_of_ready(count \\ 0) do
    receive do
      {:telemetry_event, [:kanban, :repo, :query], _measurements, %{query: query}} ->
        reads_of_ready(if(query =~ "WITH ORDINALITY", do: count + 1, else: count))
    after
      0 -> count
    end
  end
end
