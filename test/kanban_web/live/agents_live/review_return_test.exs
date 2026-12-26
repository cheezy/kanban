defmodule KanbanWeb.AgentsLive.ReviewReturnTest do
  @moduledoc """
  A task its agent takes back to Doing after a review, on the open agent pages
  (D539). The agent has no session between tasks, so the return's own event is all
  that the pages hear, and they read themselves again on their own timer: no test
  here sends a page its reload. Afterwards each page shows what a new one does.
  """
  # Not async: the LiveViews read the test's database connection, and the loads are
  # counted in every process.
  use KanbanWeb.ConnCase, async: false

  import Kanban.AgentSessionsFixtures
  import Kanban.AgentWorkflowHelpers, only: [set_review_status: 3, valid_complete_params: 0]
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import KanbanWeb.AgentsLiveHelpers, only: [count_calls: 2]
  import Phoenix.LiveViewTest

  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.AgentWorkflow
  alias KanbanWeb.AgentKey

  @moduletag capture_log: true

  @agent "Claude Opus 5.6"
  @panel "#wall-side > [data-wall-panel]"
  @page "#agent-live-view"
  @expiry "[data-live-panel-expiry]"
  @waiting "[data-live-panel-waiting]"

  setup :register_and_log_in_user

  # The review took longer than the claim's hour.
  setup %{user: user} do
    board = ai_optimized_board_fixture(user)
    ready = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))
    task = task_fixture(ready, %{needs_review: true})
    {:ok, claimed, _hook} = Tasks.claim_next_task([], user, board.id, task.identifier, @agent)

    {:ok, in_review, _hooks} =
      AgentWorkflow.complete_task(claimed, user, valid_complete_params(), @agent)

    now = DateTime.utc_now(:second)

    sent_back =
      in_review
      |> set_review_status(:changes_requested, user)
      |> Ecto.Changeset.change(
        claimed_at: DateTime.add(now, -90, :minute),
        claim_expires_at: DateTime.add(now, -30, :minute)
      )
      |> Repo.update!()

    %{board: board, task: sent_back, own_page: own_page(user)}
  end

  defp own_page(user), do: ~p"/agents/live/#{AgentKey.encode({@agent, to_string(user.id)})}"

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    view
  end

  defp open_wall(conn, task) do
    view = open(conn, ~p"/agents")
    view |> element("#{tile(task)} > [data-wall-open-panel]") |> render_click()
    view
  end

  defp tile(task), do: "#wall-tile-#{task.id}"
  defp release(task), do: "#release-task-button-#{task.id}"

  defp count(view, status),
    do: view |> element("[data-wall-stat=#{status}] [data-wall-stat-value]") |> text()

  defp text(element),
    do: element |> render() |> LazyHTML.from_fragment() |> LazyHTML.text() |> String.trim()

  defp reload_waits?(view), do: :sys.get_state(view.pid).socket.assigns.refresh_scheduled?

  # Waits until the page's own load, which it debounces, shows `selector`.
  defp await_element(view, selector, attempts \\ 100) do
    cond do
      has_element?(view, selector) -> :ok
      attempts == 0 -> flunk("the page never showed #{selector}")
      true -> Process.sleep(20) && await_element(view, selector, attempts - 1)
    end
  end

  # What the page says under `selectors`, without the ids and values of the one view.
  defp shown(view, selectors) do
    page = view |> render() |> LazyHTML.from_document()

    for selector <- selectors do
      found = LazyHTML.query(page, selector)
      {selector, found |> LazyHTML.text() |> String.split() |> Enum.join(" ")}
    end
  end

  test "Agents page: mark_reviewed after requested changes moves the tile to Working",
       %{conn: conn, user: user, task: task, own_page: own_page} do
    wall = open_wall(conn, task)
    page = open(conn, own_page)

    assert has_element?(wall, "#{tile(task)}[data-column=review]")
    assert {count(wall, :working), count(wall, :waiting)} == {"0", "1"}

    for {view, root} <- [{wall, @panel}, {page, @page}] do
      assert has_element?(view, "#{root} #{@waiting}")
      refute has_element?(view, "#{root} #{@expiry}")
      refute has_element?(view, "#{root} #{release(task)}")
    end

    {:ok, _doing} = AgentWorkflow.mark_reviewed(task, user)
    await_element(wall, "#wall-working #{tile(task)}[data-column=doing]")
    await_element(page, release(task))

    assert {count(wall, :working), count(wall, :waiting)} == {"1", "0"}

    for {view, root} <- [{wall, @panel}, {page, @page}] do
      refute has_element?(view, "#{root} #{@waiting}")
      assert has_element?(view, "#{root} #{@expiry}")
      assert has_element?(view, "#{root} #{release(task)}")
    end

    wall_parts = ["#wall-grid", "[data-wall-stats]", @panel]
    assert shown(wall, wall_parts) == conn |> open_wall(task) |> shown(wall_parts)
    assert shown(page, [@page]) == conn |> open(own_page) |> shown([@page])
  end

  test "a return that also ends a session makes each open page read itself once",
       %{conn: conn, user: user, board: board, task: task, own_page: own_page} do
    user |> session_token_fixture(board) |> live_session_fixture(%{agent_name: @agent})
    wall_load = {KanbanWeb.AgentsLive.DataLoader, :load_agents_data, 1}
    page_load = {Kanban.Agents.LivePanel, :build, 3}
    # With no panel open the wall builds none, so each count is of one page.
    wall = open(conn, ~p"/agents")
    page = open(conn, own_page)

    {_result, loads} =
      count_calls([wall_load, page_load], fn ->
        {:ok, _doing} = AgentWorkflow.mark_reviewed(task, user)
        await_element(wall, "#{tile(task)}[data-column=doing]")
        await_element(page, release(task))
        refute reload_waits?(wall) or reload_waits?(page)
      end)

    assert loads == %{wall_load => 1, page_load => 1}
  end

  # Edge case: the page is filtered to Waiting.
  test "a wall filtered to waiting drops the task when it returns",
       %{conn: conn, user: user, task: task} do
    view = open(conn, ~p"/agents?status=waiting")
    assert has_element?(view, tile(task))

    {:ok, _doing} = AgentWorkflow.mark_reviewed(task, user)
    await_element(view, "#wall-empty")
    refute has_element?(view, tile(task))

    view |> element("#agents-status-all") |> render_click()
    assert has_element?(view, "#wall-working #{tile(task)}[data-column=doing]")
  end
end
