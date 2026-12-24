defmodule KanbanWeb.AgentsLive.FollowActionTest do
  @moduledoc """
  Following an agent from the live agent panel, on `/agents` and on the
  agent's own page (W3309).
  """
  # Not async: the LiveViews read the test's database connection, and a
  # telemetry handler is global.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import Phoenix.LiveViewTest

  alias Kanban.Accounts.Scope
  alias Kanban.AgentFollows
  alias Kanban.AgentFollows.AgentFollow
  alias Kanban.Boards
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.TelemetryHelpers
  alias KanbanWeb.AgentKey

  setup :register_and_log_in_user

  @agent "Claude"
  @button "#follow-agent-button"
  @on ~s(#{@button}[aria-pressed="true"])
  @off ~s(#{@button}[aria-pressed="false"])
  @back "[data-agent-live-back]"
  @taken [:kanban, :agents_live, :action_taken]
  @hosts [:inline, :wall, :page]

  setup %{user: user} do
    team = team(user)
    claim(team)
    %{team: team}
  end

  defp team(owner) do
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    %{owner: owner, board: board, cols: cols}
  end

  # A board someone else owns, with `user` on it under `access`, whose agent
  # holds a task.
  defp shared_team(user, access) do
    theirs = team(user_fixture())
    {:ok, _} = Boards.add_user_to_board(theirs.board, user, access, theirs.owner)
    claim(theirs)
    theirs
  end

  defp claim(team) do
    task = task_fixture(team.cols["Ready"])

    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], team.owner, team.board.id, task.identifier, @agent)

    claimed
  end

  defp key(team), do: AgentKey.encode({@agent, to_string(team.owner.id)})

  # The panel of the team's agent, beside the wall, on the roster or on its own page.
  defp open(conn, :wall, team) do
    {:ok, view, _html} = live(conn, ~p"/agents?view=wall")
    view |> element(~s([data-wall-open-panel][data-wall-opener="#{key(team)}"])) |> render_click()
    view
  end

  defp open(conn, :inline, team) do
    {:ok, view, _html} = live(conn, ~p"/agents")

    view
    |> element(
      ~s([data-agent-roster-card][data-agent-name="#{@agent}"][phx-value-owner="#{team.owner.id}"])
    )
    |> render_click()

    view
  end

  defp open(conn, :page, team) do
    {:ok, view, _html} = live(conn, ~p"/agents/live/#{key(team)}")
    view
  end

  defp click(view), do: view |> element(@button) |> render_click()

  # The reloads the page runs after a broadcast, and on its timer.
  defp settle(view, host) do
    send(view.pid, if(host == :page, do: :refresh, else: :refresh_agents_data))
    send(view.pid, :tick)
    render(view)
  end

  defp follows(user) do
    AgentFollow
    |> where([f], f.user_id == ^user.id)
    |> select([f], {f.agent_name, f.owner_key})
    |> Repo.all()
  end

  defp follow_up_to_the_cap(user) do
    now = DateTime.utc_now()

    rows =
      for n <- 1..AgentFollows.max_follows(),
          do: %{user_id: user.id, agent_name: "Agent #{n}", owner_key: "none", inserted_at: now}

    Repo.insert_all(AgentFollow, rows)
  end

  # With no broadcast, so an open page still shows the agent.
  defp take_access(user, team) do
    BoardUser
    |> where([bu], bu.board_id == ^team.board.id and bu.user_id == ^user.id)
    |> Repo.delete_all()
  end

  for host <- @hosts do
    describe "follow on the #{host} panel" do
      @host host

      test "AgentsLive follows and unfollows an agent from the panel", ctx do
        view = open(ctx.conn, @host, ctx.team)
        assert has_element?(view, @off, "Follow")

        click(view)

        assert has_element?(view, @on, "Following")
        assert follows(ctx.user) == [{@agent, to_string(ctx.user.id)}]

        # A reload and a tick keep it.
        settle(view, @host)
        assert has_element?(view, @on, "Following")

        click(view)

        assert has_element?(view, @off, "Follow")
        assert follows(ctx.user) == []

        settle(view, @host)
        assert has_element?(view, @off, "Follow")
      end

      test "a read-only member can follow", ctx do
        theirs = shared_team(ctx.user, :read_only)
        view = open(ctx.conn, @host, theirs)

        click(view)

        assert has_element?(view, @on, "Following")
        assert follows(ctx.user) == [{@agent, to_string(theirs.owner.id)}]
      end

      test "Double-clicking Follow leaves one follow", ctx do
        view = open(ctx.conn, @host, ctx.team)

        # Both clicks carry what the button said when they were made.
        render_click(view, "toggle_follow", %{"follow" => "true"})
        render_click(view, "toggle_follow", %{"follow" => "true"})

        assert has_element?(view, @on, "Following")
        assert [_one] = follows(ctx.user)
      end

      test "AgentsLive.Live shows a flash when the follow cap is reached", ctx do
        follow_up_to_the_cap(ctx.user)
        view = open(ctx.conn, @host, ctx.team)

        assert click(view) =~
                 "You can follow at most 100 agents. Stop following one to follow another."

        assert has_element?(view, @off, "Follow")
        assert length(follows(ctx.user)) == AgentFollows.max_follows()
      end

      test "a follow that succeeds takes the earlier refusal off the page", ctx do
        follow_up_to_the_cap(ctx.user)
        view = open(ctx.conn, @host, ctx.team)
        click(view)
        assert has_element?(view, "#flash-error")

        # Room for one more, made on another page.
        scope = Scope.for_user(ctx.user)
        :ok = AgentFollows.unfollow(scope, {"Agent 1", "none"})
        click(view)

        assert has_element?(view, @on, "Following")
        refute has_element?(view, "#flash-error")
      end

      test "an agent the viewer can no longer see is not followed", ctx do
        theirs = shared_team(ctx.user, :modify)
        view = open(ctx.conn, @host, theirs)
        take_access(ctx.user, theirs)

        assert click(view) =~
                 "This agent has no activity you can see right now, so it was not followed."

        assert has_element?(view, @off, "Follow")
        assert follows(ctx.user) == []
      end

      test "AgentsLive.Live ignores a client-sent agent name on toggle_follow", ctx do
        theirs = team(user_fixture())
        claim(theirs)
        view = open(ctx.conn, @host, ctx.team)

        render_click(view, "toggle_follow", %{
          "follow" => "true",
          "name" => "Somebody else",
          "agent_name" => "Somebody else",
          "owner_key" => to_string(theirs.owner.id)
        })

        assert follows(ctx.user) == [{@agent, to_string(ctx.user.id)}]
      end

      test "an event that asks for neither state changes nothing", ctx do
        view = open(ctx.conn, @host, ctx.team)
        TelemetryHelpers.attach_telemetry(@taken)

        for params <- [%{}, %{"follow" => "maybe"}, %{"follow" => ["true"]}, %{"follow" => true}] do
          render_click(view, "toggle_follow", params)
        end

        assert has_element?(view, @off, "Follow")
        assert follows(ctx.user) == []
        refute_receive {:telemetry_event, @taken, _, _}
      end

      test "action_taken is emitted with action follow", ctx do
        view = open(ctx.conn, @host, ctx.team)
        TelemetryHelpers.attach_telemetry(@taken)

        click(view)
        assert_receive {:telemetry_event, @taken, %{count: 1}, metadata}
        assert metadata == %{action: :follow, result: :ok}

        click(view)
        assert_receive {:telemetry_event, @taken, %{count: 1}, metadata}
        assert metadata == %{action: :unfollow, result: :ok}

        follow_up_to_the_cap(ctx.user)
        click(view)
        assert_receive {:telemetry_event, @taken, %{count: 1}, metadata}
        assert metadata == %{action: :follow, result: :refused}
      end
    end
  end

  test "the panel and the full page show the same state", %{conn: conn, team: team} do
    conn |> open(:inline, team) |> click()

    assert conn |> open(:page, team) |> has_element?(@on, "Following")
    assert conn |> open(:inline, team) |> has_element?(@on, "Following")
  end

  test "a click on a second panel that shows the old state does what it said", ctx do
    first = open(ctx.conn, :inline, ctx.team)
    second = open(ctx.conn, :page, ctx.team)

    click(first)
    assert has_element?(second, @off, "Follow")

    # It said Follow, so it follows, and does not undo the first.
    click(second)
    assert has_element?(second, @on, "Following")
    assert [_one] = follows(ctx.user)
  end

  test "a refusal after the agent's only task is released does not blame access", ctx do
    theirs = team(user_fixture())
    {:ok, _} = Boards.add_user_to_board(theirs.board, ctx.user, :read_only, theirs.owner)
    task = claim(theirs)
    view = open(ctx.conn, :page, theirs)

    {:ok, _task} = Tasks.unclaim_task(task, theirs.owner)
    settle(view, :page)

    # The page keeps its last panel, so the button is still there.
    click(view)

    assert has_element?(
             view,
             "#flash-error",
             "This agent has no activity you can see right now, so it was not followed."
           )

    assert follows(ctx.user) == []
  end

  test "one viewer's follow is not another's", ctx do
    watcher = user_fixture()
    {:ok, _} = Boards.add_user_to_board(ctx.team.board, watcher, :read_only, ctx.team.owner)
    ctx.conn |> open(:page, ctx.team) |> click()

    theirs = open(log_in_user(build_conn(), watcher), :page, ctx.team)
    assert has_element?(theirs, @off, "Follow")
  end

  test "a replay offers no Follow and ignores a forged one", ctx do
    task = claim(ctx.team)
    {:ok, view, _html} = live(ctx.conn, ~p"/agents/live/#{key(ctx.team)}/tasks/#{task.id}")

    refute has_element?(view, @button)
    render_click(view, "toggle_follow", %{"follow" => "true"})

    assert follows(ctx.user) == []
  end

  test "the wall and the roster with no panel open ignore a follow", ctx do
    {:ok, roster, _html} = live(ctx.conn, ~p"/agents")
    render_click(roster, "toggle_follow", %{"follow" => "true"})
    assert follows(ctx.user) == []

    # A change of view closes the panel, so a click from before it follows nobody.
    wall = open(ctx.conn, :inline, ctx.team)
    render_patch(wall, ~p"/agents?view=wall")
    render_click(wall, "toggle_follow", %{"follow" => "true"})
    assert follows(ctx.user) == []
  end

  test "the inline panel on /agents has no back link", %{conn: conn, team: team} do
    view = open(conn, :inline, team)

    assert has_element?(view, @button)
    refute has_element?(view, @back)
  end
end
