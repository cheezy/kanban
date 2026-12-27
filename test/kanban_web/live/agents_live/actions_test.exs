defmodule KanbanWeb.AgentsLive.ActionsTest do
  @moduledoc """
  Release task from the live agent panel, on `/agents` and on the agent's own
  page (W3304).
  """
  # Not async: the LiveViews read the test's database connection, and a
  # telemetry handler is global.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import Phoenix.LiveViewTest

  alias Kanban.Boards
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias Kanban.TelemetryHelpers
  alias KanbanWeb.AgentKey

  setup :register_and_log_in_user

  @agent "Claude"
  @panel "[data-live-agent-panel]"
  @release "[data-live-panel-release]"
  @dialog "[data-release-dialog]"
  @confirm "[data-release-confirm]"
  @cancel "[data-release-cancel]"
  @no_task "#{@panel} [data-live-panel-no-task]"
  @taken [:kanban, :agents_live, :action_taken]
  @hosts [:wall, :page]
  @not_owner "The task was not released. It may have been deleted, or you are not an owner of its board."
  @not_held "The task was not released. It may have been moved, finished or archived."
  @changed "The task was claimed again or its assignee was changed in the meantime, so it was not released."

  setup %{user: user} do
    %{team: team(user)}
  end

  defp team(owner) do
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    %{owner: owner, board: board, cols: cols}
  end

  # A board someone else owns, with `user` on it under `access`.
  defp shared_team(user, access) do
    theirs = team(user_fixture())
    {:ok, _} = Boards.add_user_to_board(theirs.board, user, access, theirs.owner)
    theirs
  end

  defp claim(team, attrs \\ %{}) do
    task =
      task_fixture(team.cols["Ready"], Map.merge(%{title: "Build the importer"}, attrs))

    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], team.owner, team.board.id, task.identifier, @agent)

    claimed
  end

  defp complete(team, task) do
    Task
    |> where([t], t.id == ^task.id)
    |> Repo.update_all(
      set: [
        column_id: team.cols["Done"].id,
        status: :completed,
        completed_at: DateTime.utc_now(:second),
        completed_by_agent: @agent,
        completed_by_id: team.owner.id
      ]
    )
  end

  # The panel of the team's agent, beside the wall or on its own page.
  defp open(conn, host, team),
    do: open_key(conn, host, AgentKey.encode({@agent, to_string(team.owner.id)}))

  defp open_key(conn, :wall, key) do
    {:ok, view, _html} = live(conn, ~p"/agents")
    open_panel = ~s([data-wall-tile] > [data-wall-open-panel][data-wall-opener="#{key}"])

    # An agent with two tasks has two tiles, and either opens it.
    [id | _] =
      view
      |> render()
      |> LazyHTML.from_document()
      |> LazyHTML.query(open_panel)
      |> LazyHTML.attribute("id")

    view |> element("##{id}") |> render_click()
    view
  end

  defp open_key(conn, :page, key) do
    {:ok, view, _html} = live(conn, ~p"/agents/live/#{key}")
    view
  end

  defp ask(view, task) do
    view |> element("#release-task-button-#{task.id}") |> render_click()
    view
  end

  defp confirm(view) do
    view |> element(@confirm) |> render_click()
    view
  end

  # The reloads the page runs after a broadcast, and on its timer.
  defp settle(view, host) do
    send(view.pid, if(host == :page, do: :refresh, else: :refresh_agents_data))
    send(view.pid, :tick)
    render(view)
    view
  end

  # Polls until `fun` is true, for a reload a page debounces.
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

  defp store(task, fields),
    do: Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: fields)

  # As the task's edit form does it, which keeps the claim and tells no agent page.
  defp assign_to(task, user_id) do
    {:ok, _} = Task |> Repo.get!(task.id) |> Tasks.update_task(%{"assigned_to_id" => user_id})
  end

  defp status(task), do: Repo.get!(Task, task.id).status

  defp column_id(task), do: Repo.get!(Task, task.id).column_id

  test "Agents page in French: the release dialog's close button has a French name",
       %{conn: conn, team: team} do
    task = claim(team)
    view = conn |> put_session(:locale, "fr") |> open(:wall, team) |> ask(task)

    assert has_element?(view, "[data-delayed-modal] #{@dialog}")
    assert has_element?(view, ~s([data-delayed-modal] button[aria-label="Fermer"]))
    refute has_element?(view, ~s([data-delayed-modal] button[aria-label="Close"]))
  end

  describe "the return of the focus (D547)" do
    test "Agents page: the release dialog's closing commands hold one return of focus",
         %{conn: conn, team: team} do
      task = claim(team)

      for host <- @hosts do
        html = conn |> open(host, team) |> ask(task) |> render() |> LazyHTML.from_document()
        modal = LazyHTML.query(html, "[data-delayed-modal]:has(#{@dialog})")

        pops = fn attribute ->
          [commands] = LazyHTML.attribute(modal, attribute)
          commands |> Jason.decode!() |> Enum.count(&match?(["pop_focus", _], &1))
        end

        assert {host, pops.("data-cancel"), pops.("phx-remove")} == {host, 0, 1}
      end
    end

    test "each page has the control that takes the focus after a release",
         %{conn: conn, team: team} do
      claim(team)

      for {host, target} <- [wall: "#wall-side", page: "#agent-live-view"] do
        assert conn |> open(host, team) |> has_element?(target <> "[tabindex='-1']")
      end
    end
  end

  for host <- @hosts do
    describe "release on the #{host} panel" do
      @host host

      test "release: confirming in the dialog releases the task", %{conn: conn, team: team} do
        task = claim(team)
        view = open(conn, @host, team)

        refute has_element?(view, @dialog)
        ask(view, task)

        assert has_element?(view, @dialog, task.identifier)
        assert has_element?(view, @dialog, "Build the importer")
        assert has_element?(view, "#{@dialog} [data-release-agent]", "Agent: #{@agent}")
        # Nothing changes until Confirm.
        assert status(task) == :in_progress

        html = view |> confirm() |> render()

        assert html =~ "Task #{task.identifier} was released."
        assert status(task) == :open
        assert column_id(task) == team.cols["Ready"].id
        refute has_element?(view, @dialog)
        assert has_element?(view, @no_task, "Not working on a task")
        refute has_element?(view, @release)

        # The agent holds no task now, and the reload does not undo the page.
        settle(view, @host)
        assert has_element?(view, @no_task, "Not working on a task")
        refute has_element?(view, "#{@panel} [data-live-panel-task]")
      end

      test "shows an agent with other work as not working", %{conn: conn, team: team} do
        complete(team, claim(team))
        task = claim(team)
        view = open(conn, @host, team)

        view |> ask(task) |> confirm() |> settle(@host)

        assert has_element?(view, @no_task, "Not working on a task")
        assert has_element?(view, "#{@panel} [data-live-panel-last]")
      end

      test "keeps the agent's other task", %{conn: conn, team: team} do
        kept = claim(team)
        task = claim(team)
        view = open(conn, @host, team)

        view |> ask(task) |> confirm() |> settle(@host)

        assert has_element?(view, "[data-live-panel-task=#{kept.identifier}]")
        refute has_element?(view, "[data-live-panel-task=#{task.identifier}]")
        assert status(kept) == :in_progress
      end

      test "AgentsLive releases nothing on Cancel", %{conn: conn, team: team} do
        task = claim(team)
        view = open(conn, @host, team)

        view |> ask(task) |> element(@cancel) |> render_click()

        refute has_element?(view, @dialog)
        assert has_element?(view, "#release-task-button-#{task.id}")
        assert status(task) == :in_progress
      end

      test "AgentsLive release while the agent completes the task shows a refusal flash", %{
        conn: conn,
        team: team
      } do
        task = claim(team)
        view = conn |> open(@host, team) |> ask(task)

        complete(team, task)
        html = view |> confirm() |> render()

        assert html =~ @not_held
        assert status(task) == :completed
        refute has_element?(view, @dialog)
      end

      test "release: success clears an earlier error", %{conn: conn, team: team} do
        task = claim(team)
        view = open(conn, @host, team)
        assert render_click(view, "release_task", %{"id" => "none"}) =~ @not_owner

        html = view |> ask(task) |> confirm() |> render()

        assert html =~ "Task #{task.identifier} was released."
        refute has_element?(view, "#flash-error")
      end

      # Edge case: "An error follows a success".
      test "an error clears an earlier success message", %{conn: conn, team: team} do
        task = claim(team)
        view = conn |> open(@host, team) |> ask(task) |> confirm()
        assert has_element?(view, "#flash-info", "Task #{task.identifier} was released.")

        assert render_click(view, "release_task", %{"id" => "none"}) =~ @not_owner
        refute has_element?(view, "#flash-info")
      end

      # Edge case: "The same error comes twice".
      test "the same error twice shows once", %{conn: conn, team: team} do
        claim(team)
        view = open(conn, @host, team)
        render_click(view, "release_task", %{"id" => "none"})

        html = render_click(view, "release_task", %{"id" => "none"})
        assert [_before, _after] = String.split(html, @not_owner)
      end

      test "a follow takes the message of a release off the page", %{conn: conn, team: team} do
        task = claim(team)
        claim(team)
        view = conn |> open(@host, team) |> ask(task) |> confirm()
        assert has_element?(view, "#flash-info")

        render_click(view, "toggle_follow", %{"follow" => "true"})
        refute has_element?(view, "#flash-info")
      end

      test "the refusal does not say that a task held in Review is not held", %{
        conn: conn,
        team: team
      } do
        task = claim(team)
        view = conn |> open(@host, team) |> ask(task)
        store(task, column_id: team.cols["Review"].id)

        html = view |> confirm() |> render()

        assert html =~ @not_held
        refute html =~ "no longer held"
        assert Repo.get!(Task, task.id).claimed_by_agent == @agent
        assert has_element?(view, "[data-live-panel-task=#{task.identifier}]")
      end

      test "the refusal of a deleted task does not tell an owner that they are none", %{
        conn: conn,
        team: team
      } do
        task = claim(team)
        view = conn |> open(@host, team) |> ask(task)
        Task |> where([t], t.id == ^task.id) |> Repo.delete_all()

        html = view |> confirm() |> render()

        assert html =~ @not_owner
        refute html =~ "Only a board owner"
      end

      test "releases a held task whose status somebody set to Open", %{conn: conn, team: team} do
        task = claim(team)
        store(task, status: :open)

        html = conn |> open(@host, team) |> ask(task) |> confirm() |> render()

        assert html =~ "Task #{task.identifier} was released."
        assert column_id(task) == team.cols["Ready"].id
        assert Repo.get!(Task, task.id).claimed_at == nil
      end

      test "a dialog opened for one claim does not release the next one", %{
        conn: conn,
        team: team
      } do
        task = claim(team)
        view = conn |> open(@host, team) |> ask(task)

        {:ok, _} = Task |> Repo.get!(task.id) |> Tasks.unclaim_task(team.owner, nil)

        {:ok, again, _hook} =
          Tasks.claim_next_task([], team.owner, team.board.id, task.identifier, "Other agent")

        html = view |> confirm() |> render()

        assert html =~ @changed
        assert status(task) == :in_progress
        assert Repo.get!(Task, task.id).claimed_by_agent == "Other agent"
        assert again.id == task.id
        refute has_element?(view, @dialog)
        # The agent no longer holds it, so its panel offers it no more.
        settle(view, @host)
        refute has_element?(view, @release)
      end

      test "Agents page: reassigning while the dialog is open gives the changed message and keeps the task",
           %{conn: conn, team: team} do
        task = claim(team)
        other = user_fixture()
        {:ok, _} = Boards.add_user_to_board(team.board, other, :modify, team.owner)
        view = conn |> open(@host, team) |> ask(task)
        TelemetryHelpers.attach_telemetry(@taken)

        assign_to(task, other.id)
        html = view |> confirm() |> render()

        assert html =~ @changed
        refute has_element?(view, @dialog)
        assert_receive {:telemetry_event, @taken, %{count: 1}, metadata}
        assert metadata == %{action: :release, result: :refused}

        # The earlier holder's panel offers it no more.
        assert has_element?(view, @no_task, "Not working on a task")
        settle(view, @host)
        refute has_element?(view, @release)

        kept = Repo.get!(Task, task.id)
        assert kept.assigned_to_id == other.id
        assert kept.status == :in_progress
        assert kept.column_id == team.cols["Doing"].id
        assert kept.claimed_at == task.claimed_at

        if @host == :wall do
          key = AgentKey.encode({@agent, to_string(other.id)})
          tile = ~s{[data-wall-tile]:has(> [data-wall-opener="#{key}"])}
          assert has_element?(view, tile, task.identifier)
          assert has_element?(view, tile, other.name)
        end
      end

      test "a dialog opened for an assignee does not release a task that has none now", %{
        conn: conn,
        team: team
      } do
        task = claim(team)
        view = conn |> open(@host, team) |> ask(task)

        assign_to(task, nil)

        assert view |> confirm() |> render() =~ @changed
        assert status(task) == :in_progress
        assert column_id(task) == team.cols["Doing"].id
      end

      test "a dialog opened for a task with no assignee releases it", %{conn: conn, team: team} do
        task = claim(team)
        assign_to(task, nil)
        key = AgentKey.encode({@agent, Kanban.Agents.owner_key_for_owner(nil)})
        view = conn |> open_key(@host, key) |> ask(task)

        assert view |> confirm() |> render() =~ "Task #{task.identifier} was released."
        assert status(task) == :open
      end

      test "closes the dialog of an owner who stops owning the board", %{
        conn: conn,
        user: user,
        team: team
      } do
        task = claim(team)
        view = conn |> open(@host, team) |> ask(task)

        BoardUser
        |> where([bu], bu.board_id == ^team.board.id and bu.user_id == ^user.id)
        |> Repo.update_all(set: [access: :modify])

        send(view.pid, {Kanban.Boards, :members_changed, team.board.id})
        render(view)

        refute has_element?(view, @dialog)
      end

      test "keeps the dialog on someone else's access change", %{conn: conn, team: team} do
        task = claim(team)
        view = conn |> open(@host, team) |> ask(task)

        send(view.pid, {Kanban.Boards, :members_changed, team.board.id})
        render(view)

        assert has_element?(view, @dialog, task.identifier)
      end

      test "offers a modify member no release and refuses a forged one", %{
        conn: conn,
        user: user
      } do
        theirs = shared_team(user, :modify)
        task = claim(theirs)
        view = open(conn, @host, theirs)

        assert has_element?(view, "[data-live-panel-task=#{task.identifier}]")
        refute has_element?(view, @release)

        # A forged open is ignored.
        render_click(view, "open_release", %{"id" => task.id})
        refute has_element?(view, @dialog)

        html = render_click(view, "release_task", %{"id" => to_string(task.id)})

        assert html =~ @not_owner
        assert status(task) == :in_progress
        assert has_element?(view, "[data-live-panel-task=#{task.identifier}]")
      end

      test "refuses an owner who lost the access while the dialog was open", %{
        conn: conn,
        user: user,
        team: team
      } do
        task = claim(team)
        view = conn |> open(@host, team) |> ask(task)

        # A board keeps one owner, so the row is changed directly, with no
        # broadcast: the page still believes the viewer owns the board.
        BoardUser
        |> where([bu], bu.board_id == ^team.board.id and bu.user_id == ^user.id)
        |> Repo.update_all(set: [access: :modify])

        html = view |> confirm() |> render()

        assert html =~ @not_owner
        assert status(task) == :in_progress

        # The access change the context would have broadcast takes the button.
        send(view.pid, {Kanban.Boards, :members_changed, team.board.id})
        render(view)
        refute has_element?(view, @release)
      end

      test "release: a missing or wrong id is ignored", %{conn: conn, team: team} do
        task = claim(team)
        view = open(conn, @host, team)

        for params <- [%{}, %{"id" => "abc"}, %{"id" => "99999999999999999999"}, %{"id" => [1]}] do
          render_click(view, "open_release", params)
          refute has_element?(view, @dialog)

          assert render_click(view, "release_task", params) =~
                   @not_owner
        end

        assert status(task) == :in_progress
      end

      test "release: an event with no open dialog is refused", %{conn: conn, team: team} do
        task = claim(team)
        view = open(conn, @host, team)

        assert render_click(view, "release_task", %{"id" => task.id}) =~ @not_owner
        assert status(task) == :in_progress

        # Closing the dialog takes its claim away too.
        view |> ask(task) |> element(@cancel) |> render_click()
        render_click(view, "release_task", %{"id" => task.id})
        assert status(task) == :in_progress
        assert has_element?(view, "[data-live-panel-task=#{task.identifier}]")
      end

      test "release: an event for a task the dialog does not show is refused",
           %{conn: conn, team: team} do
        [shown, other] = [claim(team), claim(team)]
        view = conn |> open(@host, team) |> ask(shown)

        assert render_click(view, "release_task", %{"id" => other.id}) =~ @not_owner
        assert [status(shown), status(other)] == [:in_progress, :in_progress]
      end

      test "release: a second confirm does nothing", %{conn: conn, team: team} do
        task = claim(team)
        view = conn |> open(@host, team) |> ask(task) |> confirm()
        assert status(task) == :open

        # The agent has claimed the task again before the second press arrives.
        {:ok, _claimed, _hook} =
          Tasks.claim_next_task([], team.owner, team.board.id, task.identifier, @agent)

        render_click(view, "release_task", %{"id" => task.id})
        assert status(task) == :in_progress
      end

      test "renders the dialog outside the page's scrolling main", %{conn: conn, team: team} do
        task = claim(team)
        view = conn |> open(@host, team) |> ask(task)

        assert has_element?(view, "#app-shell [data-delayed-modal] #{@dialog}")
        refute has_element?(view, "main [data-delayed-modal]")
      end

      test "action_taken is emitted with action release and result ok", %{conn: conn, team: team} do
        task = claim(team)
        view = open(conn, @host, team)
        TelemetryHelpers.attach_telemetry(@taken)

        view |> ask(task) |> element(@cancel) |> render_click()
        refute_receive {:telemetry_event, @taken, _, _}

        view |> ask(task) |> confirm()

        assert_receive {:telemetry_event, @taken, %{count: 1}, metadata}
        assert metadata == %{action: :release, result: :ok}

        render_click(view, "release_task", %{"id" => task.id})

        assert_receive {:telemetry_event, @taken, %{count: 1}, metadata}
        assert metadata == %{action: :release, result: :refused}
      end
    end
  end

  test "Agents page: an owner releases a blocked task and its tile leaves the wall",
       %{conn: conn, team: team} do
    dependency = task_fixture(team.cols["Backlog"])
    task = claim(team)

    store(task, status: :blocked, dependencies: [dependency.identifier])

    view = open(conn, :wall, team)
    tile = "[data-wall-tile] > [data-wall-open-panel]"
    row = "[data-up-next-task=#{task.identifier}]"
    assert has_element?(view, tile)
    refute has_element?(view, row)

    html = view |> ask(task) |> confirm() |> render()

    assert html =~ "Task #{task.identifier} was released."
    assert status(task) == :blocked
    assert column_id(task) == team.cols["Ready"].id

    settle(view, :wall)
    refute has_element?(view, tile)
    assert has_element?(view, row, dependency.identifier)
  end

  test "Agents page: the ordinary release still works from tile to message",
       %{conn: conn, team: team} do
    task = claim(team)
    view = open(conn, :wall, team)
    tile = "[data-wall-tile] > [data-wall-open-panel]"
    assert has_element?(view, tile)

    view |> ask(task) |> confirm()

    assert has_element?(view, "#flash-info", "Task #{task.identifier} was released.")
    settle(view, :wall)
    refute has_element?(view, tile)
  end

  test "Agents page: a failed release and then a good one shows one message", %{
    conn: conn,
    team: team
  } do
    [first, second] = [claim(team), claim(team)]
    view = conn |> open(:wall, team) |> ask(first)
    complete(team, first)
    assert view |> confirm() |> render() =~ @not_held

    html = view |> ask(second) |> confirm() |> render()

    assert html =~ "Task #{second.identifier} was released."
    refute html =~ @not_held
  end

  test "another open panel and the board page follow a release", %{conn: conn, team: team} do
    task = claim(team)
    watcher = user_fixture()
    {:ok, _} = Boards.add_user_to_board(team.board, watcher, :modify, team.owner)
    theirs = open(log_in_user(build_conn(), watcher), :wall, team)
    {:ok, board_view, _html} = live(conn, ~p"/boards/#{team.board.id}")
    ready = ~s([data-column-id="#{team.cols["Ready"].id}"])

    assert has_element?(theirs, "[data-live-panel-task=#{task.identifier}]")
    refute has_element?(board_view, ready, task.identifier)

    conn |> open(:page, team) |> ask(task) |> confirm()

    assert eventually?(fn ->
             not has_element?(theirs, "[data-live-panel-task=#{task.identifier}]")
           end)

    assert eventually?(fn -> has_element?(board_view, ready, task.identifier) end)
  end

  test "Board page: the goal moves when its task is released from the Agents page",
       %{conn: conn, team: team} do
    goal = task_fixture(team.cols["Ready"], %{title: "Ship the importer", type: :goal})
    task = claim(team, %{parent_id: goal.id})
    {:ok, board_view, _html} = live(conn, ~p"/boards/#{team.board.id}")
    in_column = &"#tasks-#{team.cols[&1].id} #task-#{goal.id}"

    assert has_element?(board_view, in_column.("Doing"))
    refute has_element?(board_view, in_column.("Ready"))

    conn |> open(:wall, team) |> ask(task) |> confirm()

    assert eventually?(fn -> has_element?(board_view, in_column.("Ready")) end)
    refute has_element?(board_view, in_column.("Doing"))
  end

  test "a replay ignores a forged release", %{conn: conn, team: team} do
    task = claim(team)
    key = AgentKey.encode({@agent, to_string(team.owner.id)})
    {:ok, view, _html} = live(conn, ~p"/agents/live/#{key}/tasks/#{task.id}")

    refute has_element?(view, @release)
    render_click(view, "release_task", %{"id" => task.id})

    assert status(task) == :in_progress
  end

  test "the wall with no panel open offers no release", %{conn: conn, team: team} do
    task = claim(team)
    {:ok, view, _html} = live(conn, ~p"/agents")

    refute has_element?(view, @release)
    render_click(view, "open_release", %{"id" => task.id})

    refute has_element?(view, @dialog)
    assert status(task) == :in_progress
  end

  test "the wall refuses a forged release of a task on another owner's board",
       %{conn: conn, user: user} do
    theirs = shared_team(user, :modify)
    task = claim(theirs)
    {:ok, view, _html} = live(conn, ~p"/agents")

    assert render_click(view, "release_task", %{"id" => task.id}) =~
             @not_owner

    assert status(task) == :in_progress
  end

  test "a change of filter drops the panel a release left", %{conn: conn, team: team} do
    task = claim(team)
    view = conn |> open(:wall, team) |> ask(task) |> confirm()

    render_patch(view, ~p"/agents?board_id=#{team.board.id}")

    refute has_element?(view, @panel)
  end
end
