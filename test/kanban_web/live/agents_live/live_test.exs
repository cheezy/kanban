defmodule KanbanWeb.AgentsLive.LiveTest do
  @moduledoc """
  `/agents/live/:agent_key` and its replay of an earlier task (W3290).
  """
  # Not async: the query counter and the telemetry handler are global.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Phoenix.LiveViewTest

  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.Retention
  alias Kanban.Agents.LivePanel
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Organizations.SecurityPolicies
  alias Kanban.Organizations.SecurityPolicy
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias Kanban.TelemetryHelpers
  alias KanbanWeb.AgentKey
  alias KanbanWeb.LiveAgentPanel

  @agent "Claude Opus 5.5"
  @opened [:kanban, :agents_live, :panel_opened]
  # Where a page that is not found goes, and the flash it carries.
  @not_found {"/agents", %{"error" => "Agent activity not found"}}
  @settings "/users/settings?section=two_factor"

  setup :register_and_log_in_user

  setup %{user: user} do
    team(user)
  end

  # A board of `owner`, with its columns by name and the agent's identity on it.
  defp team(owner) do
    board = ai_optimized_board_fixture(owner)

    %{
      owner: owner,
      board: board,
      cols: board |> Columns.list_columns() |> Map.new(&{&1.name, &1}),
      key: AgentKey.encode({@agent, to_string(owner.id)})
    }
  end

  defp claim(team, title \\ "Build the importer") do
    task = task_fixture(team.cols["Ready"], %{title: title})

    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], team.owner, team.board.id, task.identifier, @agent)

    claimed
  end

  defp report(team, task, events) do
    params = %{"claim_id" => task.claim_id, "agent_name" => @agent, "events" => events}
    task = Task |> Repo.get!(task.id) |> Repo.preload(:column)
    scope = user_scope(team.owner)
    {:ok, _} = AgentActivity.record_events(scope, task, params)
  end

  defp user_scope(user), do: Kanban.Accounts.Scope.for_user(user)

  defp complete(team, task, attrs) do
    changes =
      Keyword.merge(
        [
          column_id: team.cols["Done"].id,
          position: task.id,
          status: :completed,
          completed_at: DateTime.utc_now(:second),
          completed_by_agent: @agent,
          completed_by_id: team.owner.id
        ],
        attrs
      )

    Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: changes)
    task
  end

  # A finished task that reported a step and a failed hook.
  defp past_task(team, attrs \\ []) do
    task = claim(team, "Earlier work")

    report(team, task, [
      %{"step" => "implementation", "state" => "started"},
      %{
        "step" => "after_doing",
        "state" => "failed",
        "attempt" => 1,
        "failed_command" => "mix credo --strict"
      }
    ])

    complete(team, task, attrs)
  end

  defp page(key), do: ~p"/agents/live/#{key}"
  defp replay(key, id), do: ~p"/agents/live/#{key}/tasks/#{id}"

  defp part(name), do: "[data-live-panel-part=#{name}]"

  defp texts(html, selector) do
    html
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.split() |> Enum.join(" ")))
  end

  # The path and flash a connected mount left for. Its flash is signed.
  defp left_to(conn, path) do
    assert {:error, {:live_redirect, %{to: to, flash: flash}}} = live(conn, path)
    {to, Phoenix.LiveView.Utils.verify_flash(KanbanWeb.Endpoint, flash)}
  end

  # The sources of the queries made while `fun` runs.
  defp query_sources(fun) do
    test = self()
    ref = make_ref()
    handler_id = "w3290-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, metadata, _config -> send(test, {ref, metadata.source}) end,
      nil
    )

    try do
      fun.()
    after
      :telemetry.detach(handler_id)
    end

    drain(ref, [])
  end

  defp drain(ref, sources) do
    receive do
      {^ref, source} -> drain(ref, [source | sources])
    after
      0 -> sources
    end
  end

  describe "the full page" do
    test "/agents/live/:agent_key renders the panel for a visible agent", ctx do
      task = claim(ctx)
      {:ok, lv, _html} = live(ctx.conn, page(ctx.key))

      assert has_element?(lv, "[data-live-agent-panel] h2", @agent)
      assert has_element?(lv, "[data-live-panel-task=#{task.identifier}]", "Build the importer")
      assert has_element?(lv, "[data-agent-live-view=show]")
      refute has_element?(lv, "[data-agent-live-loading]")
      # The page is where the link of the inline panel leads.
      refute has_element?(lv, "[data-live-panel-link]")
    end

    test "has a page title and the Workspace / Agents breadcrumb", ctx do
      claim(ctx)
      {:ok, lv, html} = live(ctx.conn, page(ctx.key))

      assert page_title(lv) =~ "Live agent view"
      assert html =~ "Workspace"
      assert has_element?(lv, ~s(a[href="/agents"]), "Agents")
    end

    test "is translated", ctx do
      past = past_task(ctx)
      conn = put_session(ctx.conn, :locale, "fr")
      {:ok, show, _html} = live(conn, page(ctx.key))
      {:ok, replay, _html} = live(conn, replay(ctx.key, past.id))

      assert page_title(show) =~ "Vue en direct de l'agent"
      assert page_title(replay) =~ "Tâche précédente"
    end

    test "an agent that holds no task says so and links to its replay", ctx do
      task = past_task(ctx)
      {:ok, lv, _html} = live(ctx.conn, page(ctx.key))

      assert has_element?(lv, "[data-live-panel-no-task]")

      assert has_element?(
               lv,
               ~s([data-live-panel-earlier-task] a[href="#{replay(ctx.key, task.id)}"]),
               task.identifier
             )
    end

    test "the static render of /agents/live runs no panel query", ctx do
      claim(ctx)
      test = self()

      sources =
        query_sources(fn ->
          send(test, {:html, html_response(get(ctx.conn, page(ctx.key)), 200)})
        end)

      assert_received {:html, html}
      assert html =~ "data-agent-live-loading"
      refute html =~ "data-live-agent-panel"
      refute html =~ @agent

      for source <- ~w(tasks columns task_claims agent_activity_events agent_sessions) do
        refute source in sources
      end
    end

    test "two viewers open the same agent page at once", ctx do
      task = claim(ctx)
      teammate = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, teammate, :read_only, ctx.user)

      {:ok, first, _html} = live(ctx.conn, page(ctx.key))
      {:ok, second, _html} = build_conn() |> log_in_user(teammate) |> live(page(ctx.key))

      for lv <- [first, second] do
        assert has_element?(lv, "[data-live-panel-task=#{task.identifier}]")
      end

      # What one viewer opens stays closed for the other.
      first |> element("[data-live-panel-section-toggle=apps]") |> render_click()
      assert has_element?(first, "[data-live-panel-section-toggle=apps][aria-expanded=true]")
      assert has_element?(second, "[data-live-panel-section-toggle=apps][aria-expanded=false]")
    end

    test "one viewer losing the board leaves the other's page open", ctx do
      claim(ctx)
      teammate = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, teammate, :read_only, ctx.user)

      {:ok, first, _html} = live(ctx.conn, page(ctx.key))
      {:ok, second, _html} = build_conn() |> log_in_user(teammate) |> live(page(ctx.key))

      {:ok, _} = Boards.remove_user_from_board(ctx.board, teammate, ctx.user)

      assert_redirect(second, "/agents")
      assert has_element?(first, "[data-live-agent-panel]")
    end
  end

  describe "heading levels" do
    # The level of each heading of the page, in order.
    defp levels(lv) do
      for {"h" <> level, _attributes, _children} <-
            lv
            |> render()
            |> LazyHTML.from_fragment()
            |> LazyHTML.query("h1, h2, h3, h4, h5, h6")
            |> Enum.flat_map(&LazyHTML.to_tree/1),
          do: String.to_integer(level)
    end

    defp skipped(levels),
      do: [0 | levels] |> Enum.zip(levels) |> Enum.filter(fn {last, next} -> next > last + 1 end)

    test "Earlier task page: heading levels go up by one at a time", ctx do
      {:ok, lv, _html} = live(ctx.conn, replay(ctx.key, past_task(ctx).id))

      assert has_element?(lv, "h2", "Earlier work")
      assert levels(lv) == [1, 2, 3, 3, 3]
    end

    test "agent page with a task and an earlier one skips no level", ctx do
      past_task(ctx)
      claim(ctx)
      {:ok, lv, _html} = live(ctx.conn, page(ctx.key))

      assert levels(lv) == [1, 2, 3, 4, 4, 4, 3, 3]
    end

    test "agent page with no current task skips no level", ctx do
      past_task(ctx)
      {:ok, lv, _html} = live(ctx.conn, page(ctx.key))

      assert has_element?(lv, "[data-live-panel-no-task] h3")
      assert levels(lv) == [1, 2, 3, 3, 3]
    end

    test "the wall with its panel open skips no level", ctx do
      task = claim(ctx)
      {:ok, lv, _html} = live(ctx.conn, ~p"/agents")
      lv |> element("#wall-tile-#{task.id} > [data-wall-open-panel]") |> render_click()

      assert has_element?(lv, "[data-live-agent-panel] h3", "Build the importer")
      assert skipped(levels(lv)) == []
    end
  end

  describe "as the apps see it" do
    test "opens, reads the apps' entry, and closes again", ctx do
      claim(ctx)
      {:ok, lv, _html} = live(ctx.conn, page(ctx.key))
      toggle = element(lv, "[data-live-panel-section-toggle=apps]")
      closed = lv |> element("[data-live-panel-apps]") |> render()

      render_click(toggle)
      assert has_element?(lv, "[data-live-panel-section-toggle=apps][aria-expanded=true]")

      assert lv |> element("[data-live-panel-apps]") |> render() |> byte_size() >
               byte_size(closed)

      render_click(toggle)
      assert lv |> element("[data-live-panel-apps]") |> render() == closed
    end

    test "an unknown or missing section changes nothing", ctx do
      claim(ctx)
      {:ok, lv, _html} = live(ctx.conn, page(ctx.key))
      before = render(lv)

      for params <- [%{"section" => "hooks"}, %{"section" => ["apps"]}, %{}] do
        render_hook(lv, "toggle_section", params)

        assert texts(render(lv), "[data-live-panel-apps]") ==
                 texts(before, "[data-live-panel-apps]")
      end
    end
  end

  describe "the replay" do
    test "/agents/live/:agent_key/tasks/:task_id renders a read-only replay", ctx do
      task = past_task(ctx)
      {:ok, lv, _html} = live(ctx.conn, replay(ctx.key, task.id))

      assert page_title(lv) =~ "Earlier task"
      assert has_element?(lv, "[data-agent-live-replay-agent]", @agent)
      assert has_element?(lv, "[data-live-panel-task=#{task.identifier}]", "Earlier work")
      assert has_element?(lv, "#{part("steps")} [data-step=implementation]")

      assert has_element?(
               lv,
               "#{part("hooks")} [data-hook-run=after_doing] [data-failing-command]",
               "mix credo --strict"
             )

      assert has_element?(lv, "#{part("log")} [data-activity-event=after_doing]")

      view = lv |> element("#agent-live-view") |> render()
      refute view =~ "phx-click"
      refute view =~ "<form"
    end

    test "an agent's replay keeps showing its own claim after another agent took the task over",
         ctx do
      task = claim(ctx, "Taken over")
      report(ctx, task, [%{"step" => "implementation", "state" => "started"}])

      # Finished once by this agent, sent back and released.
      Task
      |> where([t], t.id == ^task.id)
      |> Repo.update_all(
        set: [
          column_id: ctx.cols["Ready"].id,
          status: :open,
          completed_by_agent: @agent,
          completed_by_id: ctx.owner.id,
          claimed_by_agent: nil,
          claimed_at: nil,
          claim_expires_at: nil,
          assigned_to_id: nil
        ]
      )

      {:ok, second, _hook} =
        Tasks.claim_next_task([], ctx.owner, ctx.board.id, task.identifier, "Second Agent")

      # As a task claimed before a claim cleared the earlier completion.
      earlier = %{second | completed_by_agent: @agent, completed_by_id: ctx.owner.id}

      {:ok, :recorded} =
        AgentActivity.record_result_outcome(earlier, "before_doing", %{"exit_code" => 0})

      complete(ctx, second, completed_by_agent: "Second Agent")

      {:ok, first_lv, _html} = live(ctx.conn, replay(ctx.key, task.id))
      assert has_element?(first_lv, "[data-agent-live-replay-agent]", @agent)
      assert has_element?(first_lv, "#{part("log")} [data-activity-event=implementation]")
      refute has_element?(first_lv, "#{part("log")} [data-activity-event=before_doing]")

      second_key = AgentKey.encode({"Second Agent", to_string(ctx.owner.id)})
      {:ok, second_lv, _html} = live(ctx.conn, replay(second_key, task.id))
      assert has_element?(second_lv, "[data-agent-live-replay-agent]", "Second Agent")
      assert has_element?(second_lv, "#{part("log")} [data-activity-event=before_doing]")
      refute has_element?(second_lv, "#{part("log")} [data-activity-event=implementation]")
    end

    test "shows only the task asked for, not what the agent holds now", ctx do
      past = past_task(ctx)
      held = claim(ctx, "Current work")
      {:ok, lv, _html} = live(ctx.conn, replay(ctx.key, past.id))

      assert has_element?(lv, "[data-live-panel-task=#{past.identifier}]")
      refute has_element?(lv, "[data-live-panel-task=#{held.identifier}]")
      refute has_element?(lv, "[data-live-agent-panel]")
    end

    test "its static render reads no task either", ctx do
      task = past_task(ctx)
      sources = query_sources(fn -> get(ctx.conn, replay(ctx.key, task.id)) end)

      refute "tasks" in sources
      refute "agent_activity_events" in sources
    end

    test "a replayed task whose events have passed retention keeps its workflow_steps", ctx do
      task = past_task(ctx, workflow_steps: [%{"name" => "reviewer", "dispatched" => true}])
      assert DateTime.utc_now() |> DateTime.add(60) |> Retention.delete_events_before(100) > 0

      {:ok, lv, _html} = live(ctx.conn, replay(ctx.key, task.id))

      assert has_element?(lv, "#{part("steps")} [data-step=reviewer]")
      assert has_element?(lv, "#{part("hooks")} [data-hooks-empty]")
      assert has_element?(lv, "#{part("log")} [data-activity-log-empty]")
    end

    test "a replayed task with neither events nor workflow_steps still opens", ctx do
      task = past_task(ctx, workflow_steps: nil)
      DateTime.utc_now() |> DateTime.add(60) |> Retention.delete_events_before(100)

      {:ok, lv, _html} = live(ctx.conn, replay(ctx.key, task.id))

      assert has_element?(lv, "[data-live-panel-task=#{task.identifier}]")
      refute has_element?(lv, "[data-failing-command]")
    end

    test "a replay of a deleted task redirects with the same flash", ctx do
      task = past_task(ctx)
      Task |> Repo.get!(task.id) |> Repo.delete!()

      assert left_to(ctx.conn, replay(ctx.key, task.id)) == @not_found
    end

    test "a task deleted under an open replay leaves at the next reading", ctx do
      task = past_task(ctx)
      {:ok, lv, _html} = live(ctx.conn, replay(ctx.key, task.id))
      Task |> Repo.get!(task.id) |> Repo.delete!()

      # The page is a record of what was read, so it stays until it reads again.
      assert has_element?(lv, "[data-live-panel-task=#{task.identifier}]")
      send(lv.pid, {Kanban.Boards, :members_changed, ctx.board.id})

      assert assert_redirect(lv, "/agents") == %{"error" => "Agent activity not found"}
    end
  end

  describe "what is not found" do
    test "a malformed agent key redirects to /agents with the not-found flash", ctx do
      claim(ctx)

      for key <- ["x", "%%%", "not a key", String.duplicate("A", 5000), "..", "\u0000"] do
        path = "/agents/live/" <> URI.encode(key, &URI.char_unreserved?/1)
        assert {key, left_to(ctx.conn, path)} == {key, @not_found}
      end
    end

    test "a malformed agent key on the replay redirects with the same flash", ctx do
      task = past_task(ctx)
      assert left_to(ctx.conn, replay("not-a-key", task.id)) == @not_found
    end

    test "an agent that does not exist redirects with the same flash", ctx do
      claim(ctx)
      key = AgentKey.encode({"Nobody", to_string(ctx.user.id)})

      assert left_to(ctx.conn, page(key)) == @not_found
    end

    test "an agent only on another user's board redirects with the same flash", ctx do
      other = team(user_fixture())
      task = past_task(other)
      claim(other)

      assert left_to(ctx.conn, page(other.key)) == @not_found
      assert left_to(ctx.conn, replay(other.key, task.id)) == @not_found
    end

    test "an agent of another Organization's member redirects with the same flash", ctx do
      stranger = user_fixture()
      organization_member_fixture(organization_fixture(), ctx.user)
      organization_member_fixture(organization_fixture(), stranger)
      other = team(stranger)
      claim(other)

      assert left_to(ctx.conn, page(other.key)) == @not_found
    end

    test "a replay of a task the agent never held redirects with the same flash", ctx do
      past_task(ctx)
      never_held = task_fixture(ctx.cols["Ready"])

      assert left_to(ctx.conn, replay(ctx.key, never_held.id)) == @not_found
    end

    test "a replay of another board's task under a visible agent redirects the same way", ctx do
      claim(ctx)
      foreign = past_task(team(user_fixture()))

      assert left_to(ctx.conn, replay(ctx.key, foreign.id)) == @not_found
    end

    test "a task id that is no id redirects with the same flash", ctx do
      past_task(ctx)

      for id <- ["0", "-1", "abc", "1.5", "99999999999999999999", "9223372036854775807", "%20"] do
        assert {id, left_to(ctx.conn, "/agents/live/#{ctx.key}/tasks/#{id}")} == {id, @not_found}
      end
    end

    test "the static response is the same for a hidden and a missing agent", ctx do
      other = team(user_fixture())
      claim(other)
      missing = AgentKey.encode({"Nobody", to_string(ctx.user.id)})

      for key <- [other.key, missing, "not-a-key"] do
        conn = get(ctx.conn, page(key))
        assert conn.status == 200

        assert texts(conn.resp_body, "#agent-live-view") == [
                 "← Agents Live agent view Loading the agent's activity…"
               ]
      end
    end
  end

  describe "the back link" do
    @back ~s(#agent-live-view > [data-agent-live-back][href="/agents"])

    test "AgentsLive.Live shows a back link to /agents on the agent page and on a replay", ctx do
      claim(ctx)
      past = past_task(ctx)

      for path <- [page(ctx.key), replay(ctx.key, past.id)] do
        {:ok, lv, _html} = live(ctx.conn, path)

        assert has_element?(lv, "[data-live-panel-task]")
        assert has_element?(lv, "#{@back}:first-child", "Agents")
        assert has_element?(lv, ~s(#{@back}[aria-label="Back to Agents"]))
        assert has_element?(lv, ~s(#{@back} [aria-hidden="true"]), "←")
        assert has_element?(lv, ~s(#{@back}[class*="focus-visible:outline"]))

        lv |> element(@back) |> render_click()
        assert_redirect(lv, "/agents")
      end
    end

    test "AgentsLive.Live shows the back link while the page loads", ctx do
      past = past_task(ctx)

      for path <- [page(ctx.key), replay(ctx.key, past.id)] do
        html = ctx.conn |> get(path) |> html_response(200) |> LazyHTML.from_document()

        assert html |> LazyHTML.query("[data-agent-live-loading]") |> Enum.count() == 1
        assert html |> LazyHTML.query(@back) |> Enum.count() == 1
      end
    end

    test "every locale translates the link's name" do
      for locale <- ~w(de es fr ja pt zh) do
        name =
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            Gettext.gettext(KanbanWeb.Gettext, "Back to Agents")
          end)

        refute name in ["Back to Agents", ""], locale
      end
    end
  end

  describe "access changes while the page is open" do
    setup ctx do
      other = team(user_fixture())
      {:ok, _} = Boards.add_user_to_board(other.board, ctx.user, :read_only, other.owner)
      %{other: other}
    end

    test "a viewer removed from the board leaves the live page", %{other: other} = ctx do
      claim(other)
      {:ok, lv, _html} = live(ctx.conn, page(other.key))
      assert has_element?(lv, "[data-live-agent-panel]")

      {:ok, _} = Boards.remove_user_from_board(other.board, ctx.user, other.owner)

      assert assert_redirect(lv, "/agents") == %{"error" => "Agent activity not found"}
    end

    test "a viewer removed from the board leaves the replay", %{other: other} = ctx do
      task = past_task(other)
      {:ok, lv, _html} = live(ctx.conn, replay(other.key, task.id))

      {:ok, _} = Boards.remove_user_from_board(other.board, ctx.user, other.owner)

      assert assert_redirect(lv, "/agents") == %{"error" => "Agent activity not found"}
    end

    test "a deleted board's agent leaves the page", %{other: other} = ctx do
      claim(other)
      {:ok, lv, _html} = live(ctx.conn, page(other.key))

      {:ok, _} = Boards.delete_board(other.board, other.owner)

      assert_redirect(lv, "/agents")
    end

    test "losing one of two boards drops only that board's task", %{other: other} = ctx do
      kept = claim(other, "Kept")
      second = team(other.owner)
      {:ok, _} = Boards.add_user_to_board(second.board, ctx.user, :read_only, other.owner)
      lost = claim(second, "Lost")

      {:ok, lv, _html} = live(ctx.conn, page(other.key))
      assert has_element?(lv, "[data-live-panel-task=#{kept.identifier}]", "Kept")
      assert has_element?(lv, "[data-live-panel-task=#{lost.identifier}]", "Lost")

      {:ok, _} = Boards.remove_user_from_board(second.board, ctx.user, other.owner)

      html = render(lv)
      assert html =~ "Kept"
      refute html =~ "Lost"
    end

    test "a board gained and lost again while the page is open is followed",
         %{other: other} = ctx do
      claim(other, "Kept")
      {:ok, lv, _html} = live(ctx.conn, page(other.key))

      gained = team(other.owner)
      claim(gained, "Gained")
      {:ok, _} = Boards.add_user_to_board(gained.board, ctx.user, :read_only, other.owner)
      send(lv.pid, {Kanban.Boards, :members_changed, other.board.id})
      assert render(lv) =~ "Gained"

      {:ok, _} = Boards.remove_user_from_board(gained.board, ctx.user, other.owner)
      refute render(lv) =~ "Gained"
    end

    test "someone else's change keeps the page and its open section", %{other: other} = ctx do
      claim(other)
      {:ok, lv, _html} = live(ctx.conn, page(other.key))
      lv |> element("[data-live-panel-section-toggle=apps]") |> render_click()

      {:ok, _} =
        Boards.add_user_to_board(other.board, user_fixture(), :read_only, other.owner)

      send(lv.pid, {Kanban.Boards, :members_changed, other.board.id})

      assert has_element?(lv, "[data-live-panel-section-toggle=apps][aria-expanded=true]")
    end

    test "someone else's change keeps a page whose agent has no work left",
         %{other: other} = ctx do
      task = claim(other)
      {:ok, lv, _html} = live(ctx.conn, page(other.key))
      lv |> element("#comment-task-button-#{task.id}") |> render_click()
      {:ok, _} = Task |> Repo.get!(task.id) |> Tasks.unclaim_task(other.owner, nil)

      send(lv.pid, {Kanban.Boards, :members_changed, other.board.id})
      render(lv)

      assert has_element?(lv, "[data-comment-dialog]", task.identifier)

      # Losing the board still ends the page.
      {:ok, _} = Boards.remove_user_from_board(other.board, ctx.user, other.owner)
      assert_redirect(lv, "/agents")
    end

    test "other messages on a board topic are ignored", %{other: other} = ctx do
      claim(other)
      {:ok, lv, _html} = live(ctx.conn, page(other.key))
      before = render(lv)

      send(lv.pid, {Kanban.Tasks, :task_moved, %{id: 1}})
      send(lv.pid, :anything)

      assert texts(render(lv), "[data-live-panel-task]") ==
               texts(before, "[data-live-panel-task]")
    end
  end

  # D507. The agent only claimed these tasks, so without one it has no panel.
  describe "a held task changed by hand while the page is open" do
    setup ctx do
      task = claim(ctx)
      {:ok, lv, _html} = live(ctx.conn, page(ctx.key))
      assert [_card] = texts(render(lv), "[data-live-panel-task]")
      %{lv: lv, task: Task |> Repo.get!(task.id) |> Repo.preload(:column)}
    end

    # The page must have asked for the reading itself, which then runs now
    # instead of after the debounce.
    defp cards_after_reading(lv) do
      assert :sys.get_state(lv.pid).socket.assigns.refresh_scheduled?
      send(lv.pid, :refresh)
      texts(render(lv), "[data-live-panel-task]")
    end

    test "its card goes when it is archived, and comes back when restored", ctx do
      {:ok, archived} = Tasks.archive_task(ctx.task)
      assert cards_after_reading(ctx.lv) == []
      assert has_element?(ctx.lv, "#agent-live-view", @agent)

      # The tick does not bring the card back from what the page read before.
      send(ctx.lv.pid, :tick)
      assert texts(render(ctx.lv), "[data-live-panel-task]") == []

      {:ok, _} = Tasks.unarchive_task(archived)
      assert [card] = cards_after_reading(ctx.lv)
      assert card =~ ctx.task.identifier
    end

    test "its card goes when it is deleted", ctx do
      {:ok, _} = Tasks.delete_task(ctx.task, ctx.user)
      assert cards_after_reading(ctx.lv) == []
    end

    test "a finished task goes from the page of an agent with no other when it is deleted", ctx do
      complete(ctx, ctx.task, [])
      {:ok, lv, _html} = live(ctx.conn, page(ctx.key))
      assert has_element?(lv, "[data-live-panel-last]")
      assert has_element?(lv, "[data-live-panel-earlier-task]")

      {:ok, _} = ctx.task |> Repo.reload!() |> Tasks.delete_task(ctx.user)
      assert cards_after_reading(lv) == []
      refute has_element?(lv, "[data-live-panel-last]")
      refute has_element?(lv, "[data-live-panel-earlier-task]")
    end

    test "its card goes when it is moved to Done or Ready", ctx do
      for column <- ["Done", "Ready"] do
        {:ok, moved} = Tasks.move_task(ctx.task, ctx.cols[column], 0)
        assert cards_after_reading(ctx.lv) == []

        {:ok, _} = Tasks.move_task(moved, ctx.cols["Doing"], 0)
        assert [_card] = cards_after_reading(ctx.lv)
      end
    end

    test "the agent's other task stays", ctx do
      other = claim(ctx, "Another task")
      assert [_, _] = cards_after_reading(ctx.lv)

      {:ok, _} = Tasks.archive_task(ctx.task)
      assert [card] = cards_after_reading(ctx.lv)
      assert card =~ other.identifier
    end

    test "the open apps section follows too", ctx do
      ctx.lv |> element("[data-live-panel-section-toggle=apps]") |> render_click()
      before = :sys.get_state(ctx.lv.pid).socket.assigns.apps_view
      assert {:ok, _entry} = before

      {:ok, _} = Tasks.archive_task(ctx.task)
      cards_after_reading(ctx.lv)
      assert :sys.get_state(ctx.lv.pid).socket.assigns.apps_view == :no_entry
    end
  end

  describe "the inline panel and the full page" do
    setup ctx do
      task = claim(ctx)

      report(ctx, task, [
        %{"step" => "explorer", "state" => "skipped", "reason" => "small task"},
        %{
          "step" => "before_doing",
          "state" => "failed",
          "attempt" => 1,
          "failed_command" => "mix deps.get"
        }
      ])

      {:ok, panel} = LivePanel.build(ctx.scope, {@agent, to_string(ctx.user.id)})

      inline =
        render_component(&LiveAgentPanel.live_agent_panel/1, panel: panel, show_live_link: true)

      {:ok, lv, _html} = live(ctx.conn, page(ctx.key))
      %{task: task, inline: inline, full: render(lv)}
    end

    test "show the same task, title and facts", %{inline: inline, full: full} do
      for selector <- ["[data-live-panel-task-link]", "[data-live-panel-complexity]"] do
        assert [_ | _] = texts(inline, selector)
        assert texts(inline, selector) == texts(full, selector)
      end
    end

    test "show the same steps", %{inline: inline, full: full} do
      assert [_ | _] = texts(inline, "[data-step-state]")
      assert texts(inline, "[data-step-name]") == texts(full, "[data-step-name]")
      assert texts(inline, "[data-step-state]") == texts(full, "[data-step-state]")
    end

    test "show the same hook runs and failing commands", %{inline: inline, full: full} do
      assert ["mix deps.get"] = texts(inline, "#{part("hooks")} [data-failing-command]")

      for selector <- ["[data-hook-ref]", "[data-hook-state]", "[data-failing-command]"] do
        assert texts(inline, selector) == texts(full, selector)
      end
    end

    test "show the same activity", %{inline: inline, full: full} do
      assert [_, _ | _] = texts(inline, "[data-event-text]")
      assert texts(inline, "[data-event-text]") == texts(full, "[data-event-text]")
    end

    test "the inline panel's link opens the full page", %{conn: conn} = ctx do
      [href] =
        ctx.inline
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-live-panel-link]")
        |> LazyHTML.attribute("href")

      {:ok, lv, _html} = live(conn, href)
      assert has_element?(lv, "[data-live-panel-task=#{ctx.task.identifier}]")
    end
  end

  describe "who may open it" do
    test "signed-out access to /agents/live redirects to log in", ctx do
      task = past_task(ctx)

      for path <- [page(ctx.key), replay(ctx.key, task.id), page("not-a-key")] do
        assert {:error, {:redirect, %{to: to}}} = live(build_conn(), path)
        assert to =~ "/users/log-in"
      end
    end

    test "a member past the two-factor deadline is sent to set it up, as on /agents", ctx do
      claim(ctx)
      org = organization_fixture()
      admin = user_fixture()
      organization_member_fixture(org, admin, :org_admin)
      organization_member_fixture(org, ctx.user)
      {:ok, _} = SecurityPolicies.update_policy(admin, %{"require_two_factor" => "true"})

      assert {:ok, _lv, _html} = live(ctx.conn, page(ctx.key))

      past = :second |> DateTime.utc_now() |> DateTime.add(-30, :day)

      SecurityPolicy
      |> where([p], p.organization_id == ^org.id)
      |> Repo.update_all(set: [two_factor_enforced_at: past])

      OrganizationMember
      |> where([m], m.organization_id == ^org.id)
      |> Repo.update_all(set: [inserted_at: past])

      assert {:error, {:redirect, %{to: @settings}}} = agents = live(ctx.conn, ~p"/agents")
      assert live(ctx.conn, page(ctx.key)) == agents
      assert live(ctx.conn, replay(ctx.key, 1)) == agents
    end
  end

  describe "other verbs" do
    test "a HEAD answers as the GET does, with no body and no event", ctx do
      claim(ctx)
      TelemetryHelpers.attach_telemetry(@opened)
      conn = head(ctx.conn, page(ctx.key))

      assert conn.status == 200
      refute_received {:telemetry_event, @opened, _measurements, _metadata}
    end

    test "a signed-out HEAD is sent to log in", ctx do
      assert build_conn() |> head(page(ctx.key)) |> redirected_to() =~ "/users/log-in"
    end

    test "POST, PUT, PATCH and DELETE have no route", ctx do
      for path <- [page(ctx.key), replay(ctx.key, 1)], verb <- [:post, :put, :patch, :delete] do
        assert Phoenix.Router.route_info(
                 KanbanWeb.Router,
                 verb |> to_string() |> String.upcase(),
                 path,
                 "localhost"
               ) == :error
      end
    end

    test "a POST answers 404", ctx do
      assert ctx.conn |> post(page(ctx.key), %{}) |> response(404)
    end
  end

  describe "telemetry" do
    setup do
      TelemetryHelpers.attach_telemetry(@opened)
      :ok
    end

    test "mounting the page emits panel_opened with view :page", ctx do
      claim(ctx)
      {:ok, _lv, _html} = live(ctx.conn, page(ctx.key))

      assert_receive {:telemetry_event, @opened, %{count: 1}, metadata}
      assert metadata == %{view: :page}
      refute_received {:telemetry_event, @opened, _measurements, _metadata}
    end

    test "mounting the replay emits panel_opened with view :replay", ctx do
      task = past_task(ctx)
      {:ok, _lv, _html} = live(ctx.conn, replay(ctx.key, task.id))

      assert_receive {:telemetry_event, @opened, %{count: 1}, metadata}
      assert metadata == %{view: :replay}
    end

    test "a static render, a page not found and a later reading emit nothing", ctx do
      claim(ctx)
      get(ctx.conn, page(ctx.key))
      live(ctx.conn, page("not-a-key"))
      live(ctx.conn, replay(ctx.key, 0))
      refute_received {:telemetry_event, @opened, _measurements, _metadata}

      {:ok, lv, _html} = live(ctx.conn, page(ctx.key))
      assert_receive {:telemetry_event, @opened, _measurements, _metadata}

      send(lv.pid, {Kanban.Boards, :members_changed, ctx.board.id})
      render(lv)
      refute_received {:telemetry_event, @opened, _measurements, _metadata}
    end

    test "panel_opened catalog entry declares metrics and persist" do
      entry = Enum.find(Kanban.Telemetry.Catalog.events(), &(&1.name == @opened))

      assert %{metadata: [:view], tags: [:view], metrics: [sum: :count], persist: false} = entry
      assert entry.measurements == [:count]
    end
  end
end
