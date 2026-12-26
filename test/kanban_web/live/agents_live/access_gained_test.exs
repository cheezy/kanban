defmodule KanbanWeb.AgentsLive.AccessGainedTest do
  @moduledoc """
  What the open Agents pages do when the viewer gains access (D533): the wall with an
  agent's panel open, and the agent's own page.

  The viewer is a member with modify access on a board of an Organization, who may not
  release its tasks. As the Organization's admin they own the board without gaining one.
  """
  # Not async: the LiveViews read the test's database connection, and a telemetry
  # handler is global.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.WorkspacesFixtures, only: [join_board_organization: 2]
  import Phoenix.LiveViewTest

  alias Kanban.Boards
  alias Kanban.Boards.AccessSignal
  alias Kanban.Columns
  alias Kanban.Organizations
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias KanbanWeb.AgentKey
  alias KanbanWeb.TaskLive.CommentThreadComponent

  setup :register_and_log_in_user

  @agent "Claude"
  @hosts [wall: "wall", page: "agent page"]
  @release "[data-live-panel-release]"
  @dialog "[data-release-dialog]"
  @confirm "[data-release-confirm]"
  @not_owner "The task was not released. It may have been deleted, or you are not an owner of its board."

  setup %{user: user} do
    organization = organization_fixture()
    owner = user_fixture()
    # The Organization keeps an admin when the viewer stops being one.
    organization_member_fixture(organization, owner, :org_admin)

    team = team(owner)
    move_board_to_organization(team.board, organization)
    share(team, join_board_organization(team.board, user), :modify)

    %{organization: organization, team: team, task: claim(team), admin: admin_fixture()}
  end

  defp team(owner) do
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    %{owner: owner, board: board, cols: cols}
  end

  defp share(team, user, access),
    do: {:ok, _} = Boards.add_user_to_board(team.board, user, access, team.owner)

  defp claim(team) do
    task = task_fixture(team.cols["Ready"], %{title: "Build the importer"})

    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], team.owner, team.board.id, task.identifier, @agent)

    claimed
  end

  defp promote(ctx),
    do: {:ok, _} = Organizations.appoint_org_admin(ctx.admin, ctx.organization, ctx.user)

  defp demote(ctx),
    do: {:ok, _} = Organizations.remove_org_admin(ctx.admin, ctx.organization, ctx.user)

  # The viewer's role changed with no broadcast, so the page still believes the old one.
  defp demote_unheard(%{user: user}) do
    {1, _} =
      OrganizationMember
      |> where([m], m.user_id == ^user.id)
      |> Repo.update_all(set: [role: :member])
  end

  defp open(ctx, :wall) do
    {:ok, view, _html} = live(ctx.conn, ~p"/agents")
    view |> element("#wall-tile-#{ctx.task.id} > [data-wall-open-panel]") |> render_click()
    view
  end

  defp open(ctx, :page) do
    key = AgentKey.encode({@agent, to_string(ctx.team.owner.id)})
    {:ok, view, _html} = live(ctx.conn, ~p"/agents/live/#{key}")
    view
  end

  defp button(task), do: "#release-task-button-#{task.id}"
  defp card(task), do: "[data-live-panel-task]:has(#comment-task-button-#{task.id})"

  defp ask(view, task) do
    view |> element(button(task)) |> render_click()
    view
  end

  defp assigns(view), do: :sys.get_state(view.pid).socket.assigns
  defp status(task), do: Repo.get!(Task, task.id).status

  # Waits until the reload the page has scheduled for itself has run.
  defp settle(view, attempts \\ 100) do
    cond do
      not assigns(view).refresh_scheduled? ->
        view

      attempts == 0 ->
        flunk("the page's own refresh never ran")

      true ->
        Process.sleep(20)
        settle(view, attempts - 1)
    end
  end

  # The sources of the queries the page itself runs while it handles what `fun` sends it.
  defp page_reads(view, fun) do
    pid = view.pid
    test = self()
    ref = make_ref()
    id = "d533-#{System.unique_integer([:positive])}"

    handler = fn _event, _measurements, metadata, _config ->
      if self() == pid, do: send(test, {ref, metadata.source})
    end

    :telemetry.attach(id, [:kanban, :repo, :query], handler, nil)

    try do
      fun.()
      render(view)
    after
      :telemetry.detach(id)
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

  for {host, name} <- @hosts do
    describe "#{name}:" do
      @host host

      test "promotion to organization admin shows the button", ctx do
        view = open(ctx, @host)
        assert has_element?(view, card(ctx.task))
        refute has_element?(view, @release)

        promote(ctx)

        assert has_element?(view, button(ctx.task))
        # The button works, and stays through the reload the wall schedules.
        view |> settle() |> ask(ctx.task)
        assert view |> element(@confirm) |> render_click() =~ "was released."
        assert status(ctx.task) == :open
      end

      test "demotion removes the button", ctx do
        # The agent also works on a board outside the Organization, so its panel stays.
        outside = team(ctx.team.owner)
        share(outside, ctx.user, :modify)
        kept = claim(outside)
        view = open(ctx, @host)
        promote(ctx)
        assert has_element?(view, button(ctx.task))
        refute has_element?(view, button(kept))

        demote(ctx)

        refute has_element?(view, @release)
        settle(view)
        refute has_element?(view, @release)
        assert has_element?(view, card(kept))
        refute has_element?(view, card(ctx.task))
      end

      test "a message with no change of rights reads no tasks", ctx do
        view = open(ctx, @host)

        reads =
          page_reads(view, fn -> AccessSignal.member_added(ctx.user.id, ctx.team.board.id) end)

        # It did read the viewer's boards, and nothing of what the page shows.
        assert "boards" in reads
        refute "tasks" in reads
        refute assigns(view).refresh_scheduled?
        refute has_element?(view, @release)
      end

      test "a message that names a board the viewer cannot see changes nothing", ctx do
        hidden = team(user_fixture())
        claim(hidden)
        view = open(ctx, @host)

        reads =
          page_reads(view, fn -> AccessSignal.member_added(ctx.user.id, hidden.board.id) end)

        refute "tasks" in reads
        refute assigns(view).refresh_scheduled?
        refute has_element?(view, @release)
      end

      test "a gained board's work of the agent appears, with one reload for two messages", ctx do
        gained = team(ctx.team.owner)
        task = claim(gained)
        view = open(ctx, @host)
        refute has_element?(view, card(task))

        reads =
          page_reads(view, fn ->
            share(gained, ctx.user, :modify)
            AccessSignal.member_added(ctx.user.id, gained.board.id)
          end)

        # The reload comes after both, once.
        refute "tasks" in reads
        assert assigns(view).refresh_scheduled?
        settle(view)
        assert has_element?(view, card(task))
        assert has_element?(view, card(ctx.task))
      end

      test "the release dialog closes when the right is lost while it is open", ctx do
        # Keeps the agent's page open after the loss.
        outside = team(ctx.team.owner)
        share(outside, ctx.user, :modify)
        claim(outside)
        view = open(ctx, @host)
        promote(ctx)
        ask(view, ctx.task)
        assert has_element?(view, @dialog, ctx.task.identifier)

        demote(ctx)

        refute has_element?(view, @dialog)
        assert render_click(view, "release_task", %{"id" => ctx.task.id}) =~ @not_owner
        assert status(ctx.task) == :in_progress
      end

      test "a release confirmed after demotion is refused", ctx do
        view = open(ctx, @host)
        promote(ctx)
        ask(view, ctx.task)

        demote_unheard(ctx)
        assert has_element?(view, @dialog)

        assert view |> element(@confirm) |> render_click() =~ @not_owner
        assert status(ctx.task) == :in_progress
      end

      test "a promotion keeps the open comment dialog and its draft", ctx do
        view = open(ctx, @host)
        view |> element("#comment-task-button-#{ctx.task.id}") |> render_click()
        composer = "##{CommentThreadComponent.dom_id(:agent_panel, ctx.task.id)}-composer"

        view
        |> element(composer)
        |> render_change(%{"task_comment" => %{"content" => "Half a thought"}})

        promote(ctx)
        settle(view)

        assert has_element?(view, composer, "Half a thought")
        assert has_element?(view, button(ctx.task))
      end
    end
  end

  test "agent page: a promotion reads no tasks, since the panel holds no right", ctx do
    view = open(ctx, :page)

    reads = page_reads(view, fn -> promote(ctx) end)

    assert "boards" in reads
    refute "tasks" in reads
    refute assigns(view).refresh_scheduled?
    assert has_element?(view, button(ctx.task))
  end

  test "agent page: a gain keeps the page of an agent with no work left", ctx do
    view = open(ctx, :page)
    {:ok, _} = Tasks.archive_task(ctx.task)
    settle(view)
    refute has_element?(view, card(ctx.task))

    share(team(ctx.team.owner), ctx.user, :modify)
    settle(view)

    assert has_element?(view, "[data-agent-live-view=show]")
    assert has_element?(view, "[data-live-panel-no-task]")
  end

  test "a replay offers no action, so it does not listen for a gain", ctx do
    key = AgentKey.encode({@agent, to_string(ctx.team.owner.id)})
    {:ok, replay, _html} = live(ctx.conn, ~p"/agents/live/#{key}/tasks/#{ctx.task.id}")
    page = open(ctx, :page)
    topic = AccessSignal.topic(ctx.user)

    assert topic in Registry.keys(Kanban.PubSub, page.pid)
    refute topic in Registry.keys(Kanban.PubSub, replay.pid)

    promote(ctx)
    refute has_element?(replay, @release)
  end

  test "Promotion through the organization page updates a page open in another session", ctx do
    wall = open(ctx, :wall)
    page = open(ctx, :page)
    admin_conn = log_in_user(build_conn(), ctx.admin)
    {:ok, organization, _html} = live(admin_conn, ~p"/admin/organizations/#{ctx.organization}")
    refute has_element?(wall, @release)
    refute has_element?(page, @release)

    organization
    |> form("#appoint-org-admin-form", appoint: %{email: ctx.user.email})
    |> render_submit()

    assert has_element?(wall, button(ctx.task))
    assert has_element?(page, button(ctx.task))

    organization |> element("#remove-org-admin-#{ctx.user.id}") |> render_click()

    # The removal takes the board too, and with it the agent's page.
    refute has_element?(wall, @release)
    assert_redirect(page, ~p"/agents")
  end
end
