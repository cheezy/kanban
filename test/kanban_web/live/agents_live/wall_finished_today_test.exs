defmodule KanbanWeb.AgentsLive.WallFinishedTodayTest do
  @moduledoc """
  The Finished today card on the wall's page (W3361): the tasks its Completed count
  counts, on a load, on the tick that starts a new day, and under the page's filters.
  """
  # Not async: the LiveViews read the test's database connection, and a query counter
  # is global.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.AgentWorkflowHelpers, only: [set_review_status: 3, valid_complete_params: 0]
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import Phoenix.LiveViewTest

  alias Kanban.Accounts.Scope
  alias Kanban.ApiTokens
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Reviews
  alias Kanban.Tasks
  alias Kanban.Tasks.AgentWorkflow
  alias Kanban.Tasks.Task
  alias KanbanWeb.AgentsLive.Filters
  alias KanbanWeb.PlansProbes

  @agent "Claude Opus 5.6"
  @wall "/agents"
  @card "[data-wall-finished-today]"
  @toggle "#wall-finished-today-toggle"

  setup :register_and_log_in_user

  setup %{user: user} do
    %{team: team(user)}
  end

  defp team(owner) do
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    %{owner: owner, board: board, cols: cols}
  end

  # A task an agent claimed and completed through the API's own functions.
  defp complete(team, attrs \\ %{}) do
    task = task_fixture(team.cols["Ready"], Map.merge(%{needs_review: false}, attrs))

    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], team.owner, team.board.id, task.identifier, @agent)

    params = Map.put(valid_complete_params(), "completed_by_agent", @agent)

    {:ok, completed, _hooks} =
      claimed
      |> Repo.preload(:column)
      |> AgentWorkflow.complete_task(team.owner, params, @agent)

    Repo.preload(completed, :column, force: true)
  end

  defp set(task, changes),
    do: Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: changes)

  defp wall(conn, path \\ @wall) do
    {:ok, view, _html} = live(conn, path)
    view
  end

  defp all(view, selector),
    do: view |> render() |> LazyHTML.from_document() |> LazyHTML.query(selector)

  # What the card lists and what the second card counts, which always agree.
  defp finished(view) do
    listed = view |> all("[data-finished-task]") |> LazyHTML.attribute("data-finished-task")
    {Enum.sort(listed), length(listed) == completed_count(view)}
  end

  defp completed_count(view) do
    :sys.get_state(view.pid).socket.assigns.stats.completed_today
  end

  defp count_queries(view, fun) do
    pid = view.pid
    seen = :counters.new(1, [])
    id = "w3361-#{System.unique_integer([:positive])}"

    handler = fn _event, _measurements, _metadata, _config ->
      if self() == pid, do: :counters.add(seen, 1, 1)
    end

    :telemetry.attach(id, [:kanban, :repo, :query], handler, nil)

    try do
      fun.()
      render(view)
      :counters.get(seen, 1)
    after
      :telemetry.detach(id)
    end
  end

  test "A row opens the replay of its task", %{conn: conn, team: team} do
    task = complete(team)
    view = wall(conn)

    assert has_element?(view, "[data-wall-cards] #{@card}")
    assert finished(view) == {[task.identifier], true}

    {:error, {:live_redirect, %{to: path}}} =
      view |> element("[data-finished-task=#{task.identifier}] a") |> render_click()

    assert path =~ ~r{\A/agents/live/[^/]+/tasks/#{task.id}\z}

    {:ok, _replay, html} = live(conn, path)
    assert html =~ task.identifier
    assert html =~ "Earlier task"
  end

  test "Agents page: both cards show their compact rows and the links still open the task",
       %{conn: conn, team: team} do
    done = complete(team)
    next = task_fixture(team.cols["Ready"], %{title: "Open me"})

    for {row, path} <- [
          {"[data-finished-task=#{done.identifier}]", ~r{/tasks/#{done.id}\z}},
          {"[data-up-next-task=#{next.identifier}]", ~r{/tasks/#{next.id}/edit\z}}
        ] do
      view = wall(conn)
      link = row <> ~S( a.min-h-11.md\:min-h-6)
      assert view |> all(link) |> LazyHTML.attribute("href") |> hd() =~ path
      assert {:error, {:live_redirect, %{to: to}}} = view |> element(link) |> render_click()
      assert to =~ path
    end
  end

  # D523: the board, the wall and the API agree on a blocked task moved by hand.
  test "Board drag of a blocked task to Done shows it in Finished today and lets its dependent be claimed",
       %{conn: conn, team: team, user: user} do
    ready = team.cols["Ready"]
    [first, blocked, dependent] = for _ <- 1..3, do: task_fixture(ready)
    set(blocked, status: :blocked, dependencies: [first.identifier])
    set(dependent, status: :blocked, dependencies: [blocked.identifier])

    {:ok, {_token, token}} = ApiTokens.create_api_token(user, team.board, %{"name" => "Agent"})

    claim = fn ->
      token
      |> PlansProbes.api_conn()
      |> post(~p"/api/tasks/claim", %{
        "identifier" => dependent.identifier,
        "before_doing_result" => %{"exit_code" => 0, "output" => "ok", "duration_ms" => 1}
      })
    end

    assert json_response(claim.(), 409)

    {:ok, board_live, _html} = live(conn, ~p"/boards/#{team.board}")

    render_hook(board_live, "move_task", %{
      "task_id" => to_string(blocked.id),
      "old_column_id" => to_string(ready.id),
      "new_column_id" => to_string(team.cols["Done"].id),
      "new_position" => 0
    })

    assert conn |> wall() |> finished() == {[blocked.identifier], true}
    assert %{"data" => %{"status" => "in_progress"}} = json_response(claim.(), 200)
  end

  # D524: the form used to keep the completion time of a task it reopened.
  test "Task form: reopening a task takes it off Finished today",
       %{conn: conn, team: team} do
    task = complete(team)
    yesterday = :second |> DateTime.utc_now() |> DateTime.add(-1, :day)

    save_status = fn status ->
      {:ok, form, _html} = live(conn, ~p"/boards/#{team.board}/tasks/#{task}/edit")
      form |> form("#task-form", task: %{status: status}) |> render_submit()
    end

    assert conn |> wall() |> finished() == {[task.identifier], true}

    save_status.("in_progress")
    assert conn |> wall() |> finished() == {[], true}
    assert %{status: :in_progress, completed_at: nil} = Repo.reload!(task)

    save_status.("completed")
    assert conn |> wall() |> finished() == {[task.identifier], true}

    # A task finished on an earlier day, reopened and finished again counts today.
    set(task, completed_at: yesterday)
    assert conn |> wall() |> finished() == {[], true}
    save_status.("open")
    save_status.("completed")
    assert conn |> wall() |> finished() == {[task.identifier], true}
  end

  # D525: the agent and the approval of the first round used to stay.
  test "Agents page: a task reopened and finished by hand is not shown as the earlier agent's work",
       %{conn: conn, team: team, user: user} do
    task = complete(team, %{needs_review: true})
    {:ok, _task} = user |> Scope.for_user() |> Reviews.approve_review(task)
    row = "[data-finished-task=#{task.identifier}]"

    view = wall(conn)
    assert has_element?(view, "#{row} [data-finished-by]", @agent)
    assert has_element?(view, "#{row} [data-finished-ending=approved]")

    {:ok, board_live, _html} = live(conn, ~p"/boards/#{team.board}")

    drag = fn from, to ->
      render_hook(board_live, "move_task", %{
        "task_id" => to_string(task.id),
        "old_column_id" => to_string(team.cols[from].id),
        "new_column_id" => to_string(team.cols[to].id),
        "new_position" => 0
      })
    end

    drag.("Done", "Doing")
    view = wall(conn)
    assert finished(view) == {[], true}
    refute has_element?(view, "[data-wall-tile-title]", task.title)

    drag.("Doing", "Done")
    view = wall(conn)
    assert finished(view) == {[task.identifier], true}
    refute has_element?(view, row, @agent)
    refute has_element?(view, "#{row} [data-finished-ending=approved]")
    refute has_element?(view, "#{row} [data-finished-duration]")

    # The task's page and its edit form say so too, and their history still
    # names the agent and the approval.
    render_hook(board_live, "view_task", %{"id" => to_string(task.id)})
    # The page shows the task a moment later.
    send(board_live.pid, {:show_task_modal, task.id})
    assert has_element?(board_live, "[data-activity-log] li", @agent)
    assert has_element?(board_live, "[data-activity-log] li", "Approved")
    [shown, _history] = board_live |> render() |> String.split("data-activity-log", parts: 2)
    refute shown =~ @agent
    refute shown =~ "Approved"

    {:ok, form, _html} = live(conn, ~p"/boards/#{team.board}/tasks/#{task}/edit")
    assert has_element?(form, "p", "Completed by")
    assert has_element?(form, "p", "Approved")
    refute has_element?(form, "input[value='#{@agent}']")
  end

  # D524: a status saved in the edit form sends no agent event.
  test "an open page follows a task reopened and completed in the edit form",
       %{conn: conn, team: team, user: user} do
    task = complete(team)
    other_board = team(user).board
    view = wall(conn)
    elsewhere = wall(conn, "#{@wall}?board_id=#{other_board.id}")
    assert finished(view) == {[task.identifier], true}

    save = fn attrs -> task |> Repo.reload!() |> Tasks.update_task(attrs) end

    # What a row does not show changes nothing, and what it shows does (D538).
    {:ok, _task} = save.(%{description: "Another description"})
    refute waits?(view)

    {:ok, _task} = save.(%{title: "Another title"})
    assert waits?(view)
    send(view.pid, :refresh_agents_data)
    assert has_element?(view, "[data-finished-task]", "Another title")

    {:ok, _task} = save.(%{status: :open})
    assert waits?(view)
    send(view.pid, :refresh_agents_data)
    assert finished(view) == {[], true}

    # Not on the list, and not completed today.
    {:ok, _task} = save.(%{title: "A third title"})
    refute waits?(view)

    {:ok, _task} = save.(%{status: :completed})
    assert waits?(view)
    send(view.pid, :refresh_agents_data)
    assert finished(view) == {[task.identifier], true}

    # A page of another board has nothing to read again, and the list holds no goal.
    refute waits?(elsewhere)
    goal = task_fixture(team.cols["Done"], %{type: :goal})
    send(view.pid, :refresh_agents_data)
    assert finished(view) == {[task.identifier], true}
    {:ok, %{completed_at: %DateTime{}}} = Tasks.update_task(goal, %{title: "Another goal"})
    refute waits?(view)
  end

  test "Agents page: renaming in another session changes the list",
       %{conn: conn, team: team} do
    task = complete(team)
    # A new member makes the page read again too, so the colleague joins before it opens.
    colleague = user_fixture()
    {:ok, _} = Boards.add_user_to_board(team.board, colleague, :modify, team.owner)
    path = ~p"/boards/#{team.board}/tasks/#{task}/edit"
    {:ok, session, _html} = build_conn() |> log_in_user(colleague) |> live(path)
    row = "[data-finished-task=#{task.identifier}]"

    view = wall(conn)
    assert has_element?(view, row, task.title)
    refute waits?(view)

    session |> form("#task-form", task: %{title: "Renamed elsewhere"}) |> render_submit()

    reload_once(view)
    assert has_element?(view, row, "Renamed elsewhere")
    refute has_element?(view, row, task.title)
  end

  # Edge case: the task is counted but below the shown rows.
  test "a renamed task below the shown rows has its new title when the list is opened",
       %{conn: conn, team: team} do
    [first | _rest] = for _ <- 1..11, do: complete(team)
    set(first, completed_at: :second |> DateTime.utc_now() |> DateTime.add(-1))
    view = wall(conn)
    row = "[data-finished-task=#{first.identifier}]"
    refute has_element?(view, row)

    {:ok, _task} = first |> Repo.reload!() |> Tasks.update_task(%{title: "Renamed below"})
    reload_once(view)

    view |> element(@toggle) |> render_click()
    assert has_element?(view, row, "Renamed below")
  end

  # Edge case: "Pull the Rug: the listed task is deleted".
  test "deleting a listed task removes it from the open page", %{conn: conn, team: team} do
    [kept, deleted] = for _ <- 1..2, do: complete(team)
    view = wall(conn)

    {:ok, _task} = deleted |> Repo.reload!() |> Tasks.delete_task(team.owner)

    reload_once(view)
    assert finished(view) == {[kept.identifier], true}
  end

  defp waits?(view), do: :sys.get_state(view.pid).socket.assigns.refresh_scheduled?

  # The page has put a load in its timer, which runs now.
  defp reload_once(view) do
    assert waits?(view)
    send(view.pid, :refresh_agents_data)
  end

  test "A task sent back for changes leaves the list on the next load",
       %{conn: conn, team: team, user: user} do
    task = complete(team, %{needs_review: true})
    # A completion that waits for review has no completed_at of its own. The App
    # Review demo's data gives it one, and so did a status saved in the web form
    # before D524.
    set(task, completed_at: DateTime.utc_now(:second))

    view = wall(conn)
    assert finished(view) == {[task.identifier], true}
    assert has_element?(view, "[data-finished-ending=waiting]", "Waiting for review")

    {:ok, _doing} =
      Task
      |> Repo.get!(task.id)
      |> Repo.preload(:column)
      |> set_review_status(:changes_requested, user)
      |> AgentWorkflow.mark_reviewed(user)

    send(view.pid, :refresh_agents_data)
    assert finished(view) == {[], true}
    assert has_element?(view, "[data-finished-today-empty]")
  end

  test "The list empties with the Completed count when the viewer's day changes",
       %{conn: conn, team: team} do
    task = complete(team)
    view = wall(conn)
    assert finished(view) == {[task.identifier], true}

    # The page's tasks are a day older: the database is not, and nothing is read.
    :sys.replace_state(view.pid, fn state ->
      update_in(state.socket.assigns.task_sets.tasks, fn tasks ->
        Enum.map(tasks, &%{&1 | completed_at: DateTime.add(&1.completed_at, -1, :day)})
      end)
    end)

    assert count_queries(view, fn -> send(view.pid, :tick) end) == 0
    assert finished(view) == {[], true}
    assert completed_count(view) == 0
    assert has_element?(view, "[data-finished-today-empty]")
  end

  # Edge case: an archived task completed today.
  test "An archived task completed today is listed and counted", %{conn: conn, team: team} do
    task = complete(team)
    set(task, archived_at: DateTime.utc_now(:second))

    assert conn |> wall() |> finished() == {[task.identifier], true}
  end

  test "No status changes the list", %{conn: conn, team: team} do
    task = complete(team)

    for status <- Filters.statuses() do
      view = wall(conn, "#{@wall}?status=#{status}")
      assert {status, finished(view)} == {status, {[task.identifier], true}}
    end
  end

  test "the board menu narrows the list, and another user's tasks are never in it",
       %{conn: conn, team: team, user: user} do
    mine = complete(team)
    other_board = team(user)
    other = complete(other_board)
    complete(team(user_fixture()))

    assert conn |> wall() |> finished() ==
             {Enum.sort([mine.identifier, other.identifier]), true}

    assert conn |> wall("#{@wall}?board_id=#{other_board.board.id}") |> finished() ==
             {[other.identifier], true}
  end

  test "the button shows the rest, which stays open through a tick and a load",
       %{conn: conn, team: team} do
    for _ <- 1..11, do: complete(team)
    view = wall(conn)
    rows = fn -> view |> all("[data-finished-task]") |> Enum.count() end

    assert rows.() == 10
    assert has_element?(view, "#{@toggle}[aria-expanded=false]", "Show 1 more finished task")

    assert count_queries(view, fn -> view |> element(@toggle) |> render_click() end) == 0
    assert rows.() == 11
    assert has_element?(view, "#{@toggle}[aria-expanded=true]")

    for message <- [:tick, :refresh_agents_data] do
      send(view.pid, message)
      assert {message, rows.()} == {message, 11}
    end

    view |> element(@toggle) |> render_click()
    assert rows.() == 10
  end
end
