defmodule KanbanWeb.AgentsLive.ReviewRoundsTest do
  @moduledoc """
  A task a review sends back to Doing, on the open agent pages (D529): the claim
  goes on, and the step shown is the new round's. The requests are an agent's own,
  through the API, and the pages stay open from the first round on.
  """
  # Not async: the LiveViews read the test's database connection.
  use KanbanWeb.ConnCase, async: false

  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import KanbanWeb.AgentsLiveHelpers, only: [show_events: 1]
  import Phoenix.LiveViewTest

  alias Kanban.ApiTokens
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Reviews
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim
  alias KanbanWeb.AgentKey

  @moduletag capture_log: true

  @agent "Claude Opus 5.6"
  @panel "#wall-side > [data-wall-panel]"

  setup :register_and_log_in_user

  setup %{conn: conn, user: user} do
    board = ai_optimized_board_fixture(user)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    {:ok, {_token, plain}} = ApiTokens.create_api_token(user, board, %{"name" => "Agent"})

    api =
      build_conn()
      |> put_req_header("accept", "application/json")
      |> put_req_header("authorization", "Bearer " <> plain)

    task = task_fixture(cols["Ready"], %{needs_review: true})
    body = %{"identifier" => task.identifier, "before_doing_result" => result()}

    claimed =
      api
      |> post(~p"/api/tasks/claim", Map.put(body, "agent_name", @agent))
      |> json_response(200)

    # A signal of the claim's own second does not count as live reporting.
    hour_ago = :second |> DateTime.utc_now() |> DateTime.add(-1, :hour)
    Task |> Repo.get!(task.id) |> Ecto.Changeset.change(claimed_at: hour_ago) |> Repo.update!()

    ctx = %{api: api, task: task, claim_id: claimed["claim_id"]}
    report(ctx, [{"explorer", "started"}, {"explorer", "finished"}, {"reviewer", "finished"}])

    Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{board.id}")
    {:ok, wall, _html} = live(conn, ~p"/agents")
    wall |> element("#{tile(task)} > [data-wall-open-panel]") |> render_click()
    {:ok, page, _html} = live(conn, ~p"/agents/live/#{AgentKey.encode({@agent, "#{user.id}"})}")

    Map.merge(ctx, %{wall: wall, page: page, cols: cols})
  end

  defp result, do: %{"exit_code" => 0, "output" => "ok", "duration_ms" => 1500}

  defp report(ctx, events) do
    events = for {step, state} <- events, do: %{"step" => step, "state" => state}
    body = %{"claim_id" => ctx.claim_id, "agent_name" => @agent, "events" => events}
    ctx.api |> post(~p"/api/tasks/#{ctx.task.id}/activity", body) |> json_response(202)
  end

  # The completion runs `after_doing` before its request and `before_review` after.
  defp submit(ctx) do
    report(ctx, [{"after_doing", "started"}, {"after_doing", "finished"}])
    complete(ctx, %{})
    report(ctx, [{"complete", "finished"}, {"before_review", "finished"}])
  end

  defp complete(ctx, extra) do
    body = %{
      "completion_summary" => "Done",
      "actual_complexity" => "small",
      "actual_files_changed" => "1",
      "time_spent_minutes" => 5,
      "after_doing_result" => result(),
      "before_review_result" => result()
    }

    body = Map.merge(body, extra)
    ctx.api |> patch(~p"/api/tasks/#{ctx.task.id}/complete", body) |> json_response(200)
  end

  # A person asks for changes, and the agent takes the task back to Doing.
  defp request_changes(ctx) do
    task = Task |> Repo.get!(ctx.task.id) |> Repo.preload(:column)
    {:ok, _} = Reviews.request_changes_review(ctx.scope, task, review_notes: "Rename it")
    follow(ctx)

    body = %{"after_review_result" => result()}
    ctx.api |> patch(~p"/api/tasks/#{ctx.task.id}/mark_reviewed", body) |> json_response(200)
    follow(ctx)
  end

  # The pages must have been told of the change. The reading they then schedule runs
  # now instead of after the debounce.
  defp follow(%{wall: wall, page: page}) do
    assert_received {:agent_event, _payload}
    flush_agent_events()

    for {view, message} <- [{wall, :refresh_agents_data}, {page, :refresh}] do
      send(view.pid, message)
      render(view)
    end
  end

  defp flush_agent_events do
    receive do
      {:agent_event, _payload} -> flush_agent_events()
    after
      0 -> :ok
    end
  end

  defp tile(task), do: "#wall-tile-#{task.id}"

  defp attributes(html, selector, name),
    do: html |> LazyHTML.from_document() |> LazyHTML.query(selector) |> LazyHTML.attribute(name)

  # The step each surface marks as running: the tile's chip, which says "none" for
  # no step and always in Review, the panel beside the wall and the agent's own page.
  defp shown(ctx) do
    [wall, page] = Enum.map([ctx.wall, ctx.page], &show_events/1)
    running = "[data-step-tracker] > li[aria-current=step]"

    [
      attributes(wall, "#{tile(ctx.task)} [data-agent-step-chip]", "data-step"),
      attributes(wall, "#{@panel} #{running}", "data-step"),
      attributes(page, "#agent-live-view #{running}", "data-step")
    ]
  end

  # The hook runs of the panel and of the page, as `hook state`.
  defp hooks(ctx) do
    for {view, root} <- [{ctx.wall, @panel}, {ctx.page, "#agent-live-view"}] do
      html = show_events(view)
      rows = "#{root} [data-hook-run]"

      states = attributes(html, rows, "data-state")

      html
      |> attributes(rows, "data-hook-run")
      |> Enum.zip_with(states, &"#{&1} #{&2}")
    end
  end

  @first_hooks ["before_doing passed", "after_doing passed", "before_review passed"]

  test "API: complete, request changes, return and report steps; the wall, the panel and the agent's page agree with the events",
       ctx do
    submit(ctx)
    follow(ctx)
    assert shown(ctx) == [["none"], ["review_gate"], ["review_gate"]]

    request_changes(ctx)
    assert shown(ctx) == [["none"], [], []]
    assert hooks(ctx) == [@first_hooks, @first_hooks]

    report(ctx, [{"explorer", "started"}])
    assert shown(ctx) == [["explorer"], ["explorer"], ["explorer"]]

    report(ctx, [{"explorer", "finished"}, {"reviewer", "started"}])
    assert shown(ctx) == [["reviewer"], ["reviewer"], ["reviewer"]]

    report(ctx, [{"reviewer", "finished"}, {"after_doing", "started"}])
    assert shown(ctx) == [["after_doing"], ["after_doing"], ["after_doing"]]
    running = @first_hooks ++ ["after_doing running"]
    assert hooks(ctx) == [running, running]

    # The same claim all along.
    assert TaskClaim.latest_id(ctx.task.id) == ctx.claim_id

    # What the open pages worked out from the events is what a new read gives.
    before = {shown(ctx), hooks(ctx)}
    send(ctx.wall.pid, :refresh_agents_data)
    send(ctx.page.pid, :refresh)
    assert {shown(ctx), hooks(ctx)} == before
  end

  test "a move by hand from Review to Doing starts a round on the open pages too", ctx do
    submit(ctx)
    follow(ctx)

    {:ok, _} = Task |> Repo.get!(ctx.task.id) |> Tasks.move_task(ctx.cols["Doing"], 0)
    follow(ctx)
    assert shown(ctx) == [["none"], [], []]
    assert hooks(ctx) == [@first_hooks, @first_hooks]

    report(ctx, [{"after_doing", "started"}])
    assert shown(ctx) == [["after_doing"], ["after_doing"], ["after_doing"]]
  end

  # The completion's payload has the hook's outcome first; the agent's own report of
  # the run can still be on its way when the task goes back.
  test "a before_review that ends after the return does not hide the new round's steps", ctx do
    submit(ctx)
    report(ctx, [{"before_review", "started"}])
    follow(ctx)
    {:ok, _} = Task |> Repo.get!(ctx.task.id) |> Tasks.move_task(ctx.cols["Doing"], 0)
    follow(ctx)

    report(ctx, [{"before_review", "failed"}])
    assert shown(ctx) == [["none"], [], []]
    assert has_element?(ctx.wall, "#{tile(ctx.task)}[data-signal=active]")
    assert hooks(ctx) == List.duplicate(@first_hooks ++ ["before_review failed"], 2)

    report(ctx, [{"explorer", "started"}])
    assert shown(ctx) == [["explorer"], ["explorer"], ["explorer"]]
  end

  test "submitted again with no live reports, the tile and the panel show that submission", ctx do
    report(ctx, [{"reviewer", "started"}, {"reviewer", "failed"}])
    submit(ctx)
    follow(ctx)
    request_changes(ctx)

    steps = [
      %{
        "name" => "explorer",
        "dispatched" => false,
        "reason_code" => "decision_matrix_skip",
        "reason" => "Small"
      },
      %{"name" => "reviewer", "dispatched" => true, "duration_ms" => 9000}
    ]

    complete(ctx, %{"workflow_steps" => steps})
    follow(ctx)

    for {segment, status} <- [{"explore", "skipped"}, {"review", "done"}, {"complete", "done"}] do
      strip = "#{tile(ctx.task)} [data-variant=strip]"
      assert has_element?(ctx.wall, "#{strip} [data-step=#{segment}][data-status=#{status}]")
    end

    for {view, root} <- [{ctx.wall, @panel}, {ctx.page, "#agent-live-view"}] do
      assert has_element?(view, "#{root} [data-step=explorer][data-status=skipped]")
      assert has_element?(view, "#{root} [data-step=reviewer][data-status=done]")
    end
  end

  test "a third round starts with no step, and keeps the hooks of the two before it", ctx do
    submit(ctx)
    follow(ctx)
    request_changes(ctx)
    submit(ctx)
    follow(ctx)
    assert shown(ctx) == [["none"], ["review_gate"], ["review_gate"]]

    request_changes(ctx)
    assert shown(ctx) == [["none"], [], []]
    two_rounds = @first_hooks ++ tl(@first_hooks)
    assert hooks(ctx) == [two_rounds, two_rounds]

    report(ctx, [{"after_doing", "started"}])
    assert shown(ctx) == [["after_doing"], ["after_doing"], ["after_doing"]]
  end
end
