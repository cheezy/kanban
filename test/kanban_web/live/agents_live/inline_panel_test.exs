defmodule KanbanWeb.AgentsLive.InlinePanelTest do
  @moduledoc """
  The live agent panel a roster card opens on `/agents` (W3291): the link to
  the agent's own page, the telemetry, a second viewer, an agent that leaves
  the roster, and the same panel as the full page shows.
  """
  # Not async: the LiveViews read the test's database connection, and a
  # telemetry handler is global.
  use KanbanWeb.ConnCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import Phoenix.LiveViewTest

  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim
  alias Kanban.TelemetryHelpers
  alias KanbanWeb.AgentKey

  setup :register_and_log_in_user

  @agent "Claude"
  @panel "[data-live-agent-panel]"
  @link "#{@panel} [data-live-panel-link]"
  @chip "[data-agent-filter-indicator]"
  @clear "[data-clear-agent-filter]"
  @apps_toggle ~s([data-live-panel-section-toggle="apps"])
  @opened [:kanban, :agents_live, :panel_opened]

  setup %{user: user} do
    %{team: team(user)}
  end

  defp team(owner) do
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    %{owner: owner, board: board, cols: cols}
  end

  defp claim(team, name \\ @agent) do
    task = task_fixture(team.cols["Ready"])

    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], team.owner, team.board.id, task.identifier, name)

    claimed
  end

  # Every sign of the agent's work moves 30 days back, so the next load finds
  # it dormant.
  defp go_dormant(task) do
    old = DateTime.utc_now(:second) |> DateTime.add(-30, :day)
    naive = DateTime.to_naive(old)

    Task
    |> Repo.get!(task.id)
    |> Ecto.Changeset.change(claimed_at: old, last_signal_at: nil)
    |> Ecto.Changeset.force_change(:updated_at, naive)
    |> Ecto.Changeset.force_change(:inserted_at, naive)
    |> Repo.update!()

    Repo.update_all(TaskClaim, set: [claimed_at: DateTime.add(old, 0, :microsecond)])
  end

  defp open_agents(conn) do
    {:ok, view, _html} = live(conn, ~p"/agents")
    view
  end

  defp card(name, owner), do: card(name) <> ~s([phx-value-owner="#{owner.id}"])
  defp card(name), do: ~s([data-agent-roster-card][data-agent-name="#{name}"])

  defp select(view, card \\ card(@agent)) do
    view |> element(card) |> render_click()
    view
  end

  defp refresh(view) do
    send(view.pid, :refresh_agents_data)
    render(view)
  end

  defp key(name, owner), do: AgentKey.encode({name, to_string(owner.id)})

  # Polls until `fun` is true, for a reload the page debounces.
  defp eventually?(fun, attempts \\ 40)
  defp eventually?(fun, 0), do: fun.()

  defp eventually?(fun, attempts) do
    if fun.() do
      true
    else
      Process.sleep(50)
      eventually?(fun, attempts - 1)
    end
  end

  # The task cards of a page's panel, in order.
  defp panel_tasks(view) do
    view
    |> render()
    |> LazyHTML.from_document()
    |> LazyHTML.query("[data-live-panel-task]")
    |> LazyHTML.attribute("data-live-panel-task")
  end

  describe "the Open live view link" do
    test "leads to the agent's own page", %{conn: conn, user: user, team: team} do
      task = claim(team)
      view = conn |> open_agents() |> select()

      path = ~p"/agents/live/#{key(@agent, user)}"
      assert has_element?(view, ~s(#{@link}[href="#{path}"]), "Open live view")

      {:ok, page, _html} = live(conn, path)
      assert has_element?(page, @panel, task.identifier)
    end

    test "carries a name with a space and a slash", %{conn: conn, user: user, team: team} do
      name = "Claude Opus 5.5/beta"
      claim(team, name)
      view = conn |> open_agents() |> select(card(name))

      assert has_element?(view, ~s(#{@link}[href="/agents/live/#{key(name, user)}"]))
    end
  end

  describe "two agents under one name" do
    setup %{user: user} do
      other = user_fixture()
      theirs = team(other)
      {:ok, _} = Boards.add_user_to_board(theirs.board, user, :read_only, other)
      %{other: other, theirs: theirs}
    end

    test "each card opens its own agent's panel", ctx do
      mine = claim(ctx.team)
      their_task = claim(ctx.theirs)
      view = open_agents(ctx.conn)

      select(view, card(@agent, ctx.user))
      assert panel_tasks(view) == [mine.identifier]
      assert has_element?(view, ~s(#{@link}[href="/agents/live/#{key(@agent, ctx.user)}"]))

      select(view, card(@agent, ctx.other))
      assert panel_tasks(view) == [their_task.identifier]
      assert has_element?(view, ~s(#{@link}[href="/agents/live/#{key(@agent, ctx.other)}"]))
    end

    test "an expanded apps section follows the selection to the other agent", ctx do
      claim(ctx.team)
      their_task = claim(ctx.theirs)
      view = ctx.conn |> open_agents() |> select(card(@agent, ctx.user))
      view |> element(@apps_toggle) |> render_click()

      select(view, card(@agent, ctx.other))
      assert has_element?(view, "[data-live-panel-apps]", their_task.identifier)
    end

    test "a board filter keeps the panel to that board's tasks and agents", ctx do
      claim(ctx.team)
      claim(ctx.theirs)
      view = ctx.conn |> open_agents() |> select(card(@agent, ctx.user))

      filter = fn id ->
        view |> form("#agents-filter-form", %{"board_id" => id}) |> render_change()
      end

      filter.(ctx.theirs.board.id)
      refute has_element?(view, @panel)
      assert has_element?(view, @chip)

      filter.(ctx.team.board.id)
      assert has_element?(view, @panel)
    end
  end

  describe "one agent working two boards" do
    test "the panel shows the filtered board's task, as the card does", ctx do
      first = claim(ctx.team)
      second_team = team(ctx.user)
      second = claim(second_team)
      view = ctx.conn |> open_agents() |> select()

      assert view |> panel_tasks() |> Enum.sort() ==
               Enum.sort([first.identifier, second.identifier])

      view
      |> form("#agents-filter-form", %{"board_id" => second_team.board.id})
      |> render_change()

      assert panel_tasks(view) == [second.identifier]

      # Selecting under the filter reads that board alone too.
      view |> select() |> select()
      assert panel_tasks(view) == [second.identifier]
    end
  end

  describe "a second viewer selecting the same agent" do
    setup %{team: team, user: user} do
      second = user_fixture()
      {:ok, _} = Boards.add_user_to_board(team.board, second, :read_only, user)
      %{second_conn: log_in_user(build_conn(), second)}
    end

    test "opens a panel of their own with the same task", ctx do
      task = claim(ctx.team)
      first = ctx.conn |> open_agents() |> select()
      second = open_agents(ctx.second_conn)
      refute has_element?(second, @panel)

      select(second)
      assert panel_tasks(first) == [task.identifier]
      assert panel_tasks(second) == [task.identifier]
    end

    test "clearing one panel leaves the other open", ctx do
      claim(ctx.team)
      first = ctx.conn |> open_agents() |> select()
      second = ctx.second_conn |> open_agents() |> select()

      first |> element(@clear) |> render_click()
      refute has_element?(first, @panel)
      assert has_element?(second, @panel)
    end

    test "expanding the apps section in one leaves the other's collapsed", ctx do
      claim(ctx.team)
      first = ctx.conn |> open_agents() |> select()
      second = ctx.second_conn |> open_agents() |> select()

      first |> element(@apps_toggle) |> render_click()
      assert has_element?(first, ~s(#{@apps_toggle}[aria-expanded="true"]))
      assert has_element?(second, ~s(#{@apps_toggle}[aria-expanded="false"]))
    end

    test "a new claim reaches both open panels", ctx do
      claim(ctx.team)
      first = ctx.conn |> open_agents() |> select()
      second = ctx.second_conn |> open_agents() |> select()

      added = claim(ctx.team)

      for view <- [first, second] do
        refresh(view)
        assert added.identifier in panel_tasks(view)
      end
    end

    test "a viewer who cannot see the board opens no panel with a forged selection", ctx do
      claim(ctx.team)
      stranger = build_conn() |> log_in_user(user_fixture()) |> open_agents()

      html =
        render_click(stranger, "select_agent", %{
          "agent" => @agent,
          "owner" => to_string(ctx.user.id)
        })

      refute html =~ "data-live-agent-panel"
      refute html =~ "data-agent-filter-indicator"
    end
  end

  test "A claim broadcast while the panel is open keeps it open and refreshed", ctx do
    first = claim(ctx.team)
    view = ctx.conn |> open_agents() |> select()
    view |> element(@apps_toggle) |> render_click()

    # The claim itself broadcasts on the board's topic; the page reloads once
    # its debounce has passed, with nothing sent to it by this test.
    second = claim(ctx.team)

    assert eventually?(fn -> second.identifier in panel_tasks(view) end)
    assert first.identifier in panel_tasks(view)
    assert has_element?(view, @chip, @agent)
    assert has_element?(view, "[data-live-panel-apps]", second.identifier)
  end

  describe "a selected agent that leaves the roster" do
    setup %{conn: conn, team: team} do
      task = claim(team)
      view = conn |> open_agents() |> select()
      go_dormant(task)
      refresh(view)
      %{view: view}
    end

    test "closes the panel and keeps the selection and its Clear", %{view: view} do
      refute has_element?(view, card(@agent))
      refute has_element?(view, @panel)
      assert has_element?(view, @chip, @agent)
      assert has_element?(view, @clear)
    end

    test "Clear then ends the selection", %{view: view} do
      view |> element(@clear) |> render_click()
      refute has_element?(view, @chip)
      refute has_element?(view, @panel)
    end

    test "gets its panel back when it claims again", %{view: view, team: team} do
      task = claim(team)
      refresh(view)
      assert task.identifier in panel_tasks(view)
    end

    test "can no longer be selected", %{view: view, user: user} do
      view |> element(@clear) |> render_click()

      html =
        render_click(view, "select_agent", %{"agent" => @agent, "owner" => to_string(user.id)})

      refute html =~ "data-live-agent-panel"
      refute html =~ "data-agent-filter-indicator"
    end
  end

  test "an agent that went dormant since the last load opens no panel", ctx do
    task = claim(ctx.team)
    view = open_agents(ctx.conn)
    TelemetryHelpers.attach_telemetry(@opened)
    go_dormant(task)

    select(view)
    refute has_element?(view, @panel)
    refute_received {:telemetry_event, @opened, _measurements, _metadata}
  end

  test "a database error on a refresh keeps the open panel", ctx do
    task = claim(ctx.team)
    view = ctx.conn |> open_agents() |> select()

    # Shadows the real tasks table inside this test's transaction, so the next
    # load raises a Postgrex.Error (see the D125 tests in agents_live_test.exs).
    Repo.query!("CREATE TEMPORARY TABLE tasks (shadow integer)")

    {html, log} = ExUnit.CaptureLog.with_log(fn -> refresh(view) end)
    assert log =~ "load_agents_data failed, keeping last-good data"
    assert html =~ "Agent data could not be refreshed just now."
    assert panel_tasks(view) == [task.identifier]
  end

  describe "the inline panel against the full page" do
    test "both show the same tasks, and only the inline one links to the page", ctx do
      claim(ctx.team)
      claim(ctx.team)
      inline = ctx.conn |> open_agents() |> select()
      {:ok, page, _html} = live(ctx.conn, ~p"/agents/live/#{key(@agent, ctx.user)}")

      assert length(panel_tasks(inline)) == 2
      assert panel_tasks(inline) == panel_tasks(page)
      assert has_element?(inline, @link)
      refute has_element?(page, @link)
    end

    test "both show a subagent's task on its parent's panel", ctx do
      task = claim(ctx.team, "#{@agent} (stride:task-runner)")
      inline = ctx.conn |> open_agents() |> select()
      {:ok, page, _html} = live(ctx.conn, ~p"/agents/live/#{key(@agent, ctx.user)}")

      for view <- [inline, page] do
        assert panel_tasks(view) == [task.identifier]
        assert has_element?(view, "#{@panel} [data-live-panel-via]", "stride:task-runner")
      end
    end
  end

  describe "telemetry" do
    setup %{conn: conn, team: team} do
      claim(team)
      TelemetryHelpers.attach_telemetry(@opened)
      %{view: open_agents(conn)}
    end

    test "Selecting a card emits panel_opened with view :inline", %{view: view} do
      refute_received {:telemetry_event, @opened, _measurements, _metadata}
      select(view)

      assert_receive {:telemetry_event, @opened, %{count: 1}, metadata}
      assert metadata == %{view: :inline}
      refute_received {:telemetry_event, @opened, _measurements, _metadata}
    end

    test "a refresh, the apps section, a deselection and a clear emit nothing", %{view: view} do
      select(view)
      assert_receive {:telemetry_event, @opened, _measurements, _metadata}

      refresh(view)
      view |> element(@apps_toggle) |> render_click()
      select(view)
      refute has_element?(view, @panel)
      refute_received {:telemetry_event, @opened, _measurements, _metadata}

      select(view)
      assert_receive {:telemetry_event, @opened, _measurements, _metadata}
      view |> element(@clear) |> render_click()
      refute_received {:telemetry_event, @opened, _measurements, _metadata}
    end

    test "a forged selection emits nothing", %{view: view} do
      render_click(view, "select_agent", %{"agent" => "Nobody", "owner" => "0"})
      refute_received {:telemetry_event, @opened, _measurements, _metadata}
    end
  end

  describe "forged payloads" do
    test "A forged select_agent payload leaves the page unchanged", ctx do
      claim(ctx.team)
      view = ctx.conn |> open_agents() |> select()
      before = render(view)

      for payload <- [
            %{"agent" => "Nobody", "owner" => to_string(ctx.user.id)},
            %{"agent" => @agent, "owner" => "0"},
            %{"agent" => @agent},
            %{"agent" => %{"name" => @agent}, "owner" => nil},
            %{}
          ] do
        render_click(view, "select_agent", payload)
        assert panel_tasks(view) != []
        assert has_element?(view, @chip, @agent)
      end

      assert before =~ "data-live-agent-panel"
    end

    test "a forged toggle_detail_section payload opens nothing", ctx do
      claim(ctx.team)
      view = ctx.conn |> open_agents() |> select()

      for payload <- [%{"section" => "current"}, %{"section" => ["apps"]}, %{}] do
        render_click(view, "toggle_detail_section", payload)
        assert :sys.get_state(view.pid).socket.assigns.expanded_detail_sections == MapSet.new()
        assert has_element?(view, ~s(#{@apps_toggle}[aria-expanded="false"]))
        refute has_element?(view, "[data-apps-view-entry]")
      end
    end
  end
end
