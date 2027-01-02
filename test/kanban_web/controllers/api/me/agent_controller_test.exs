defmodule KanbanWeb.API.Me.AgentControllerTest do
  @moduledoc """
  Tests for `GET /api/me/agents` and `GET /api/me/goals/:id/after_goal`
  (`KanbanWeb.API.Me.AgentController`), W2761.
  """
  # async: false - some tests switch the global :plans_enforced application env on.
  use KanbanWeb.ConnCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.AgentSessionsFixtures
  import Kanban.BoardsFixtures
  import Kanban.DevicesFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.TasksFixtures
  import Kanban.WorkspacesFixtures
  import Phoenix.LiveViewTest, only: [live: 2, render: 1]

  alias Kanban.ApiTokens
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks

  @not_found %{"error" => "Not Found"}

  # Every key of the answer, of an agent and of one of its current tasks.
  @data_keys ~w(agents goals idle_hours signal_minutes)
  @agent_keys ~w(between_tasks current_task current_tasks dormant idle_until last_7d
                 last_active_at live_reporting name owner signal status stuck today via)
  @held_keys ~w(board_id claimed_at column failed_hook id identifier last_signal_at signal
                step step_started_at title via waiting)

  setup do
    user = user_fixture()
    scope = user_scope_fixture(user)
    {_phone, phone} = device_with_tokens_fixture(scope, %{device_class: :phone})
    board = ai_optimized_board_fixture(user)

    %{user: user, scope: scope, board: board, cols: columns(board), phone: phone.access_token}
  end

  defp columns(board), do: board |> Columns.list_columns() |> Map.new(&{&1.name, &1})

  defp authed(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)

  defp api_get(token, path), do: token |> authed() |> get(path)

  defp agent_task(column, attrs),
    do: task_fixture(column, Map.merge(%{created_by_agent: "Claude"}, attrs))

  defp complete!(task) do
    {:ok, task} =
      Tasks.update_task(task, %{"status" => "completed", "completed_at" => DateTime.utc_now()})

    task
  end

  # Claimed two hours ago: a Doing task this old would make its agent stuck.
  defp stale!(task) do
    at = :second |> DateTime.utc_now() |> DateTime.add(-2, :hour)
    task |> Ecto.Changeset.change(claimed_at: at) |> Repo.update!()
  end

  defp backdate_updated_at!(task) do
    at =
      NaiveDateTime.utc_now() |> NaiveDateTime.add(-1, :hour) |> NaiveDateTime.truncate(:second)

    task |> Ecto.Changeset.change(updated_at: at) |> Repo.update!()
  end

  defp archive!(task) do
    task |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second)) |> Repo.update!()
  end

  defp attempted_goal!(column, attempt) do
    goal =
      column
      |> task_fixture(%{type: :goal})
      |> Ecto.Changeset.change(%{after_goal_status: :pending})
      |> Repo.update!()

    {:ok, goal} = Tasks.report_after_goal(goal, attempt)
    goal
  end

  defp failed_goal!(column) do
    attempted_goal!(column, %{
      "exit_code" => 1,
      "output" => "boom: SECRET_TOKEN=abc123 at /home/ci/app",
      "duration_ms" => 4000,
      "reported_at" => "2026-11-18T10:00:00Z"
    })
  end

  defp into_org_workspace!(user, board) do
    organization = organization_fixture()
    organization_member_fixture(organization, user)
    workspace = org_workspace_fixture(organization)
    workspace_member_fixture(workspace, user)
    board |> Ecto.Changeset.change(workspace_id: workspace.id) |> Repo.update!()
    workspace
  end

  describe "GET /api/me/agents" do
    test "returns the roster and goal progress", ctx do
      goal = task_fixture(ctx.cols["Backlog"], %{type: :goal})
      agent_task(ctx.cols["Doing"], %{parent_id: goal.id, title: "Implement it"})
      task_fixture(ctx.cols["Ready"], %{parent_id: goal.id})
      agent_task(ctx.cols["Done"], %{created_by_agent: "Codex"}) |> complete!()

      assert %{"data" => %{"agents" => agents, "goals" => [entry]}} =
               ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      by_name = Map.new(agents, &{&1["name"], &1})

      assert %{
               "status" => "working",
               "stuck" => false,
               "dormant" => false,
               "current_task" => %{"title" => "Implement it"},
               "owner" => nil
             } = by_name["Claude"]

      assert %{"status" => "idle", "current_task" => finished, "today" => 1} = by_name["Codex"]
      assert finished == %{"identifier" => "Finished today", "title" => "1"}
      assert {:ok, _at, 0} = DateTime.from_iso8601(by_name["Codex"]["last_active_at"])

      assert entry == %{
               "id" => goal.id,
               "identifier" => goal.identifier,
               "title" => goal.title,
               "status" => "open",
               "board_id" => ctx.board.id,
               "counts" => %{
                 "total" => 2,
                 "completed" => 0,
                 "doing" => 1,
                 "review" => 0,
                 "blocked" => 0
               },
               "hook_failed" => false
             }
    end

    # The goal joins `goals` with `hook_failed` true, and nothing else in the answer
    # changes (D553).
    test "GET /api/me/agents adds only the goal once its after-goal step failed", ctx do
      agent_task(ctx.cols["Doing"], %{title: "Implement it"})
      goal = task_fixture(ctx.cols["Done"], %{type: :goal})
      goal = goal |> Ecto.Changeset.change(after_goal_status: :pending) |> Repo.update!()
      agent_task(ctx.cols["Done"], %{parent_id: goal.id}) |> complete!()
      before = ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      {:ok, _goal} = Tasks.report_after_goal(goal, %{"exit_code" => 1})
      assert [%{id: failed}] = Kanban.Agents.failed_goals(ctx.scope)
      assert failed == goal.id

      body = ctx.phone |> api_get("/api/me/agents") |> json_response(200)
      assert %{"goals" => [%{"id" => ^failed} = listed]} = body["data"]
      assert put_in(body, ["data", "goals"], []) == before
      assert before["data"] |> Map.keys() |> Enum.sort() == @data_keys
      assert %{"agents" => [%{"status" => "working", "current_tasks" => [_one]}]} = before["data"]

      # The keys the installed apps decode, no more and no fewer.
      assert listed |> Map.keys() |> Enum.sort() ==
               ~w(board_id counts hook_failed id identifier status title)
    end

    test "API and web page: the same failed goals on both", ctx do
      second = ctx.user |> ai_optimized_board_fixture() |> columns()
      foreign = user_fixture() |> ai_optimized_board_fixture() |> columns()

      with_agent = failed_goal!(ctx.cols["Doing"])
      agent_task(ctx.cols["Doing"], %{parent_id: with_agent.id})
      # The edit form's Completed does not close the step, so the page keeps it.
      set_completed = failed_goal!(ctx.cols["Doing"]) |> complete!()
      failed = [with_agent, set_completed, failed_goal!(second["Doing"])]

      failed_goal!(foreign["Doing"])
      failed_goal!(ctx.cols["Doing"]) |> archive!()
      attempted_goal!(ctx.cols["Doing"], %{"exit_code" => 0})
      held = task_fixture(ctx.cols["Doing"], %{type: :goal})
      agent_task(ctx.cols["Doing"], %{parent_id: held.id})

      {:ok, view, _html} = build_conn() |> log_in_user(ctx.user) |> live(~p"/agents")

      on_page =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[id^=wall-goal-][data-wall-goal]")
        |> LazyHTML.attribute("id")

      goals =
        api_get(ctx.phone, "/api/me/agents") |> json_response(200) |> get_in(["data", "goals"])

      in_api = for %{"hook_failed" => true, "id" => id} <- goals, do: "wall-goal-#{id}"

      assert Enum.sort(on_page) == failed |> Enum.map(&"wall-goal-#{&1.id}") |> Enum.sort()
      assert Enum.sort(in_api) == Enum.sort(on_page)
      assert [%{"id" => id}] = Enum.reject(goals, & &1["hook_failed"])
      assert id == held.id
    end

    # The web page folds this agent (W3358). The apps get it with the time its
    # 24 hours ran out, and fold it themselves (W3365).
    test "GET /api/me/agents still lists an idle agent last active 3 days ago", ctx do
      at = :second |> DateTime.utc_now() |> DateTime.add(-3, :day)

      ctx.cols["Done"]
      |> agent_task(%{created_by_agent: "Codex"})
      |> Ecto.Changeset.change(status: :completed, claimed_at: at, completed_at: at)
      |> Repo.update!()

      assert %{"data" => %{"agents" => [agent]}} =
               ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      assert %{"name" => "Codex", "status" => "idle", "dormant" => false} = agent
      assert {:ok, ^at, 0} = DateTime.from_iso8601(agent["last_active_at"])
      assert agent["idle_until"] == at |> DateTime.add(24, :hour) |> DateTime.to_iso8601()
    end

    # Edge case: a task waiting in Review for days.
    test "GET /api/me/agents has no idle_until for a task in Review for days", ctx do
      at = :second |> DateTime.utc_now() |> DateTime.add(-5, :day)

      ctx.cols["Review"]
      |> task_fixture()
      |> claim_task_fixture("Claude", ctx.user, %{claimed_at: at, last_signal_at: at})

      assert %{"data" => %{"agents" => [agent]}} =
               ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      assert %{"status" => "waiting", "idle_until" => nil} = agent
    end

    # Edge case: a limit other than 24 hours in config.
    test "GET /api/me/agents sends the configured limit and counts idle_until with it", ctx do
      original = Application.get_env(:kanban, Kanban.Agents)
      on_exit(fn -> Application.put_env(:kanban, Kanban.Agents, original) end)

      at = DateTime.utc_now(:second)

      ctx.cols["Done"]
      |> agent_task(%{created_by_agent: "Codex"})
      |> Ecto.Changeset.change(status: :completed, completed_at: at)
      |> Repo.update!()

      for hours <- [2, 48] do
        Application.put_env(:kanban, Kanban.Agents, Keyword.put(original, :idle_hours, hours))

        assert %{"data" => %{"agents" => [agent], "idle_hours" => ^hours}} =
                 ctx.phone |> api_get("/api/me/agents") |> json_response(200)

        assert agent["idle_until"] == at |> DateTime.add(hours, :hour) |> DateTime.to_iso8601()
      end
    end

    test "GET /api/me/agents matches MeAgentsResponse and keeps every existing key and agent",
         ctx do
      ctx.cols["Doing"] |> task_fixture() |> claim_task_fixture("Works", ctx.user)
      ctx.cols["Review"] |> task_fixture() |> claim_task_fixture("Waits", ctx.user)

      for {name, days} <- [{"Recent", 0}, {"Older", 2}, {"Oldest", 13}] do
        at = :second |> DateTime.utc_now() |> DateTime.add(-days, :day)

        ctx.cols["Done"]
        |> agent_task(%{created_by_agent: name})
        |> Ecto.Changeset.change(status: :completed, claimed_at: at, completed_at: at)
        |> Repo.update!()
      end

      body = ctx.phone |> api_get("/api/me/agents") |> json_response(200)
      spec = KanbanWeb.API.OpenApiSpec.path() |> File.read!() |> Jason.decode!()
      ref = %{"$ref" => "#/components/schemas/MeAgentsResponse"}

      assert KanbanWeb.OpenApiSchemaValidator.validate(body, ref, spec, strict: true) == :ok

      agents = Map.new(body["data"]["agents"], &{&1["name"], &1})
      assert agents |> Map.keys() |> Enum.sort() == ~w(Older Oldest Recent Waits Works)

      # The keys an app installed before idle_until reads.
      for {_name, agent} <- agents do
        assert ~w(between_tasks current_task current_tasks dormant last_7d last_active_at
                  name owner status stuck today via) -- Map.keys(agent) == []
      end

      assert body["data"] |> Map.keys() |> Enum.sort() == @data_keys

      assert for({name, %{"idle_until" => at}} <- agents, at, do: name) |> Enum.sort() ==
               ~w(Older Oldest Recent)
    end

    test "GET /api/me/agents roster rolls subagents up", ctx do
      stale = :second |> DateTime.utc_now() |> DateTime.add(-15, :day)

      {:ok, _} =
        ctx.cols["Ready"]
        |> agent_task(%{created_by_agent: "Ghost"})
        |> Tasks.update_task(%{claimed_at: stale, status: :in_progress})

      goal = task_fixture(ctx.cols["Backlog"], %{type: :goal})

      agent_task(ctx.cols["Doing"], %{
        created_by_agent: "Claude (stride:task-runner)",
        parent_id: goal.id
      })

      agent_task(ctx.cols["Done"], %{}) |> complete!()

      assert %{"data" => %{"agents" => agents, "goals" => [entry]}} =
               ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      # The subagent has no entry of its own: its Doing task makes its
      # parent working, and the parent's via names it. Dormant Ghost is out.
      assert [%{"name" => "Claude", "status" => "working", "via" => ["stride:task-runner"]}] =
               agents

      assert Enum.all?(agents, &(&1["dormant"] == false))
      assert entry["id"] == goal.id
    end

    test "GET /api/me/agents returns current_tasks and via", ctx do
      doing =
        ctx.cols["Doing"]
        |> task_fixture(%{title: "Build it"})
        |> claim_task_fixture("Claude (stride:task-runner)", ctx.user)

      review =
        ctx.cols["Review"]
        |> task_fixture(%{title: "Check it"})
        |> claim_task_fixture("Claude", ctx.user)

      assert %{"data" => %{"agents" => [agent]}} =
               ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      assert %{"name" => "Claude", "via" => ["stride:task-runner"]} = agent
      # current_task stays for the apps that read one task.
      assert agent["current_task"] == %{"identifier" => doing.identifier, "title" => "Build it"}

      assert [
               %{"identifier" => doing_id, "column" => "doing", "title" => "Build it"} = first,
               %{"identifier" => review_id, "column" => "review", "title" => "Check it"} = second
             ] = agent["current_tasks"]

      assert {doing_id, review_id} == {doing.identifier, review.identifier}

      for {item, task} <- [{first, doing}, {second, review}] do
        assert Map.keys(item) |> Enum.sort() == @held_keys
        # What the app opens the task with (W3459).
        assert {item["id"], item["board_id"]} == {task.id, ctx.board.id}
        assert {:ok, at, 0} = DateTime.from_iso8601(item["claimed_at"])
        assert at == task.claimed_at
      end
    end

    test "GET /api/me/agents sends the step a report names, with the same keys", ctx do
      task = task_fixture(ctx.cols["Ready"], %{title: "Build it"})
      {:ok, claimed, _hook} = Tasks.claim_next_task([], ctx.user, ctx.board.id, task.identifier)

      before = ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      held = Tasks.get_task!(claimed.id) |> Repo.preload(:column, force: true)

      params = %{
        "claim_id" => claimed.claim_id,
        "events" => [
          %{"step" => "explorer", "state" => "finished"},
          %{"step" => "planner", "state" => "started"}
        ]
      }

      assert {:ok, _} = Kanban.AgentActivity.record_events(ctx.scope, held, params)
      assert Repo.aggregate(Kanban.AgentActivity.ActivityEvent, :count) == 2

      after_events = ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      assert %{"data" => %{"agents" => [agent]}} = after_events
      assert [item] = agent["current_tasks"]
      assert Map.keys(item) |> Enum.sort() == @held_keys
      assert %{"title" => "Build it", "step" => "planner"} = item
      assert {:ok, _at, 0} = DateTime.from_iso8601(item["step_started_at"])
      assert agent["live_reporting"]

      assert agent["current_task"] ==
               %{"identifier" => task.identifier, "title" => "Planning · Build it"}

      [before_agent] = before["data"]["agents"]
      assert [%{"step" => nil, "step_started_at" => nil}] = before_agent["current_tasks"]
      assert Map.keys(agent) |> Enum.sort() == Map.keys(before_agent) |> Enum.sort()
      assert Map.keys(after_events["data"]) == Map.keys(before["data"])
    end

    test "GET /api/me/agents sends a second reviewer run as the current step", ctx do
      task = task_fixture(ctx.cols["Ready"], %{title: "Build it"})
      {:ok, claimed, _hook} = Tasks.claim_next_task([], ctx.user, ctx.board.id, task.identifier)
      held = Tasks.get_task!(claimed.id) |> Repo.preload(:column, force: true)

      sent_step = fn state ->
        params = %{
          "claim_id" => claimed.claim_id,
          "events" => [%{"step" => "reviewer", "state" => state}]
        }

        assert {:ok, _} = Kanban.AgentActivity.record_events(ctx.scope, held, params)

        assert %{"data" => %{"agents" => [%{"current_tasks" => [item]}]}} =
                 ctx.phone |> api_get("/api/me/agents") |> json_response(200)

        {item["step"], item["step_started_at"]}
      end

      assert {"reviewer", first_start} = sent_step.("started")
      assert sent_step.("finished") == {nil, nil}
      assert {"reviewer", second_start} = sent_step.("started")
      assert second_start > first_start
    end

    # The page shows such an agent as Waiting for you (W3376). The apps in the stores
    # know no such state: they read its status, which stays working, and the text.
    test "GET /api/me/agents sends an agent that waits for its user as waiting_for_you", ctx do
      now = DateTime.utc_now()
      claimed_at = now |> DateTime.add(-3, :hour) |> DateTime.truncate(:second)

      waiting =
        ctx.cols["Doing"]
        |> task_fixture(%{title: "Asks its user"})
        |> claim_task_fixture("Claude", ctx.user, %{
          claimed_at: claimed_at,
          claim_expires_at: DateTime.add(claimed_at, 4, :hour),
          last_signal_at: DateTime.add(now, -2, :hour)
        })

      get = fn -> ctx.phone |> api_get("/api/me/agents") |> json_response(200) end
      assert %{"data" => %{"agents" => [silent]}} = get.()

      waiting
      |> Ecto.Changeset.change(
        user_wait_kind: :permission,
        user_wait_started_at: DateTime.add(now, -2, :hour)
      )
      |> Repo.update!()

      # The page has the wait, and the answer has it as text for this old app only (W3413).
      assert [%{signal: :waiting_for_you}] = Kanban.Agents.list_agents(scope: ctx.scope)
      assert %{"data" => %{"agents" => [agent]}} = body = get.()

      assert silent["stuck"] == true
      assert silent["current_task"]["title"] == "Silent · Asks its user"
      assert agent["current_task"]["title"] == "Needs your permission · Asks its user"

      changed = ~w(current_task current_tasks signal)
      assert Map.drop(agent, changed) == Map.drop(%{silent | "stuck" => false}, changed)
      assert {silent["signal"], agent["signal"]} == {"silent", "waiting_for_you"}

      assert agent["status"] == "working"
      assert [task] = agent["current_tasks"]
      assert task |> Map.keys() |> Enum.sort() == @held_keys

      assert %{"signal" => "waiting_for_you", "waiting" => %{"kind" => "permission"} = wait} =
               task

      assert {:ok, _at, 0} = DateTime.from_iso8601(wait["started_at"])

      spec = "priv/openapi/stride-api.json" |> File.read!() |> Jason.decode!()
      assert_schema(spec, agent, "MeAgent")
      refute inspect(body) =~ "user_wait"
    end

    # Version 1.0 has no other way to show the state. 1.1.0 draws it from the fields.
    test "a 1.0 device still gets the text in current_task, and the rest is the same", ctx do
      now = DateTime.utc_now()

      ctx.cols["Doing"]
      |> task_fixture(%{title: "Build it"})
      |> claim_task_fixture("Claude", ctx.user, %{
        claimed_at: now |> DateTime.add(-3, :hour) |> DateTime.truncate(:second),
        last_signal_at: DateTime.add(now, -45, :minute)
      })

      [old, new] =
        for version <- ["1.0.0", "1.1.0"] do
          {_device, tokens} = device_with_tokens_fixture(ctx.scope, %{app_version: version})
          tokens.access_token |> api_get("/api/me/agents") |> json_response(200)
        end

      assert %{"data" => %{"agents" => [%{"current_task" => old_task, "signal" => "silent"}]}} =
               old

      assert %{"data" => %{"agents" => [%{"current_task" => new_task}]}} = new

      assert {old_task["title"], new_task["title"]} == {"Silent · Build it", "Build it"}

      title = ["data", "agents", Access.at(0), "current_task", "title"]
      assert put_in(old, title, "Build it") == new
    end

    # The completion of every plugin carries its hooks' results, and the last one gives
    # the claim a step.
    test "a completed task of an older plugin waits in Review with no step", ctx do
      task =
        ctx.cols["Review"]
        |> task_fixture(%{needs_review: true})
        |> claim_task_fixture("Claude", ctx.user)

      result = %{"exit_code" => 0, "output" => "ok", "duration_ms" => 1500}
      Kanban.AgentActivity.record_result_outcome(task, "before_review", result)
      assert Repo.aggregate(Kanban.AgentActivity.ActivityEvent, :count) == 1

      assert %{"data" => %{"agents" => [agent]}} =
               ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      assert %{"signal" => nil, "live_reporting" => false, "stuck" => false} = agent

      assert [%{"step" => nil, "step_started_at" => nil, "failed_hook" => nil}] =
               agent["current_tasks"]
    end

    test "an idle agent has empty current_tasks and via", ctx do
      agent_task(ctx.cols["Done"], %{}) |> complete!()

      assert %{"data" => %{"agents" => [agent]}} =
               ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      assert %{"status" => "idle", "current_tasks" => [], "via" => []} = agent
    end

    test "an archived review task is never shown", ctx do
      ctx.cols["Review"]
      |> task_fixture(%{title: "Put away", needs_review: true})
      |> claim_task_fixture("Claude", ctx.user)
      |> archive!()

      assert %{"data" => %{"agents" => agents}} =
               body = ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      refute inspect(body) =~ "Put away"
      assert Enum.all?(agents, &(&1["status"] == "idle"))
    end

    test "a waiting task is shown and one its reviewer sent back only without it", ctx do
      review = fn title, attrs ->
        ctx.cols["Review"]
        |> task_fixture(%{title: title, needs_review: true})
        |> claim_task_fixture("Claude", ctx.user, attrs)
      end

      shown = fn ->
        body = ctx.phone |> api_get("/api/me/agents") |> json_response(200)
        assert %{"data" => %{"agents" => [%{"status" => "waiting"} = agent]}} = body
        agent["current_task"]["title"]
      end

      now = DateTime.utc_now(:second)
      review.("Sent back", %{review_status: :changes_requested})
      assert shown.() == "Changes requested · Sent back"

      review.("Newer", %{review_requested_at: DateTime.add(now, -1, :hour)})
      review.("Older", %{review_requested_at: DateTime.add(now, -2, :hour)})
      assert shown.() == "Waiting for review · Older · +1 more"
    end

    test "GET /api/me/agents reports stuck false for a long task with recent heartbeats", ctx do
      claimed_at = :second |> DateTime.utc_now() |> DateTime.add(-3, :hour)
      signal = DateTime.add(DateTime.utc_now(), -1, :minute)

      ctx.cols["Doing"]
      |> task_fixture(%{title: "Long run"})
      |> claim_task_fixture("Claude", ctx.user, %{claimed_at: claimed_at, last_signal_at: signal})

      assert %{"data" => %{"agents" => [agent]}} =
               ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      assert %{"name" => "Claude", "status" => "working", "stuck" => false} = agent
    end

    test "GET /api/me/agents reports stuck after 30 minutes without a heartbeat", ctx do
      claimed_at = :second |> DateTime.utc_now() |> DateTime.add(-3, :hour)
      signal = DateTime.add(DateTime.utc_now(), -45, :minute)

      ctx.cols["Doing"]
      |> task_fixture(%{title: "Gone quiet"})
      |> claim_task_fixture("Claude", ctx.user, %{claimed_at: claimed_at, last_signal_at: signal})

      assert %{"data" => %{"agents" => [agent]}} =
               ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      assert %{"name" => "Claude", "status" => "working", "stuck" => true} = agent
    end

    test "an archived task left in Doing makes its agent neither working nor stuck", ctx do
      ctx.cols["Doing"] |> agent_task(%{title: "Archived"}) |> stale!() |> archive!()

      assert %{"data" => %{"agents" => [agent], "goals" => []}} =
               ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      assert %{
               "name" => "Claude",
               "status" => "idle",
               "stuck" => false,
               "current_task" => nil
             } = agent
    end

    test "an agent with an archived stuck task is working on its live task", ctx do
      live = agent_task(ctx.cols["Doing"], %{title: "Live"})
      ctx.cols["Doing"] |> agent_task(%{title: "Archived"}) |> stale!() |> archive!()
      # Older than the archived task, so the archived one is read first.
      backdate_updated_at!(live)

      assert %{"data" => %{"agents" => [agent]}} =
               ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      assert %{
               "status" => "working",
               "stuck" => false,
               "current_task" => %{"title" => "Live"}
             } = agent
    end

    test "an archived completed task still counts toward the completed counts", ctx do
      ctx.cols["Done"] |> agent_task(%{}) |> complete!() |> archive!()

      assert %{"data" => %{"agents" => [agent]}} =
               ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      assert %{"status" => "idle", "today" => 1, "last_7d" => 1} = agent
      assert is_binary(agent["last_active_at"])
      assert {:ok, _at, 0} = DateTime.from_iso8601(agent["last_active_at"])
    end

    test "an agent's owner is named without an email", ctx do
      ctx.cols["Doing"] |> task_fixture(%{created_by_agent: "Claude", created_by_id: ctx.user.id})

      assert %{"data" => %{"agents" => [%{"owner" => owner}]}} =
               ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      assert owner == %{"id" => ctx.user.id, "name" => ctx.user.name}
    end

    test "goal counts exclude the goal itself", ctx do
      goal = task_fixture(ctx.cols["Backlog"], %{type: :goal})
      agent_task(ctx.cols["Doing"], %{parent_id: goal.id})
      agent_task(ctx.cols["Review"], %{parent_id: goal.id})
      task_fixture(ctx.cols["Done"], %{parent_id: goal.id}) |> complete!()

      # The goal tree counts the goal as one of its own tasks.
      assert Kanban.Tasks.Goals.get_task_tree(goal.id, ctx.board.id).counts.total == 4

      assert %{"data" => %{"goals" => [%{"counts" => counts}]}} =
               ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      assert counts == %{
               "total" => 3,
               "completed" => 1,
               "doing" => 1,
               "review" => 1,
               "blocked" => 0
             }
    end

    test "a goal whose last after_goal attempt failed is flagged", ctx do
      goal = failed_goal!(ctx.cols["Backlog"])
      agent_task(ctx.cols["Doing"], %{parent_id: goal.id})

      body = ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      assert %{"data" => %{"goals" => [%{"hook_failed" => true}]}} = body
      refute Jason.encode!(body) =~ "boom"
    end

    test "an agent on two boards is one agent, and an unseen board adds nothing", ctx do
      second = ai_optimized_board_fixture(ctx.user)
      agent_task(ctx.cols["Doing"], %{})
      agent_task(columns(second)["Review"], %{})

      stranger = user_fixture()
      foreign = ai_optimized_board_fixture(stranger)
      foreign_goal = task_fixture(columns(foreign)["Backlog"], %{type: :goal})

      agent_task(columns(foreign)["Doing"], %{
        created_by_agent: "Gemini",
        parent_id: foreign_goal.id
      })

      assert %{"data" => %{"agents" => [%{"name" => "Claude"}], "goals" => []}} =
               ctx.phone |> api_get("/api/me/agents") |> json_response(200)
    end

    test "a free person is served while plans are enforced, the app being open to all", ctx do
      enforce_plans()
      conn = api_get(ctx.phone, "/api/me/agents")

      assert json_response(conn, 200)
      assert get_resp_header(conn, "cache-control") == ["private, no-store"]
    end

    test "boards outside the plan are listed too", ctx do
      enforce_plans()
      org_board = ai_optimized_board_fixture(ctx.user)
      into_org_workspace!(ctx.user, org_board)
      agent_task(columns(org_board)["Doing"], %{})
      agent_task(ctx.cols["Doing"], %{created_by_agent: "Codex"})

      assert %{"data" => %{"agents" => agents}} =
               ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      assert agents |> Enum.map(& &1["name"]) |> Enum.sort() == ["Claude", "Codex"]
    end

    test "counts today's work in the device's time zone", ctx do
      at = :second |> DateTime.utc_now() |> DateTime.add(-12, :hour)

      {:ok, _task} =
        ctx.cols["Done"]
        |> agent_task(%{})
        |> Tasks.update_task(%{"status" => "completed", "completed_at" => at})

      # Twelve hours ago is "today" in exactly one of two zones twelve hours apart.
      {today_zone, other_zone} =
        if Kanban.Timezone.local_date(at, "Etc/UTC") == Kanban.Timezone.local_today("Etc/UTC"),
          do: {"Etc/UTC", "Etc/GMT-12"},
          else: {"Etc/GMT-12", "Etc/UTC"}

      for {zone, today} <- [{today_zone, 1}, {other_zone, 0}] do
        {_device, issued} =
          device_with_tokens_fixture(ctx.scope, %{device_class: :phone, time_zone: zone})

        assert %{"data" => %{"agents" => [%{"today" => ^today}]}} =
                 issued.access_token |> api_get("/api/me/agents") |> json_response(200)
      end
    end

    test "GET /api/me/agents returns between_tasks for an agent with a live session", ctx do
      token = session_token_fixture(ctx.user, ctx.board)
      now = DateTime.utc_now()
      older_key = session_key()
      newer_key = session_key()

      live_session_fixture(token, %{agent_name: "Claude", session_key: older_key},
        now: DateTime.add(now, -2, :minute)
      )

      live_session_fixture(
        token,
        %{agent_name: "Claude", activity: "after_review", session_key: newer_key},
        now: now
      )

      conn = api_get(ctx.phone, "/api/me/agents")
      body = response(conn, 200)

      # The session key never leaves the server (design section 13.4).
      refute body =~ older_key
      refute body =~ newer_key
      refute body =~ "session_key"

      assert %{"data" => %{"agents" => [agent]}} = Jason.decode!(body)

      # Two sessions between tasks: newest first; status stays in its enum.
      # This old app is told that the agent works (W3414).
      assert %{"name" => "Claude", "status" => "working", "current_tasks" => []} = agent

      assert agent["current_task"] ==
               %{"identifier" => "Between tasks", "title" => "Running after_review"}

      # The working count is the same for every version: one for each session.
      assert %{"data" => %{"summary" => %{"agents_working" => 2}}} =
               ctx.phone |> api_get("/api/me/decisions") |> json_response(200)

      assert [
               %{"activity" => "after_review", "last_signal_at" => newer_at} = newer,
               %{"activity" => nil, "last_signal_at" => older_at} = older
             ] = agent["between_tasks"]

      for item <- [newer, older],
          do: assert(Map.keys(item) |> Enum.sort() == ~w(activity last_signal_at))

      assert {:ok, newer_dt, 0} = DateTime.from_iso8601(newer_at)
      assert {:ok, older_dt, 0} = DateTime.from_iso8601(older_at)
      assert DateTime.compare(newer_dt, older_dt) == :gt
    end

    test "GET /api/me/agents does not ask a member to answer another person's agent", ctx do
      owner = user_fixture()
      shared = ai_optimized_board_fixture(owner)
      {:ok, _member} = Boards.add_user_to_board(shared, ctx.user, :read_only, owner)

      shared
      |> columns()
      |> Map.fetch!("Doing")
      |> task_fixture(%{title: "Ask first"})
      |> claim_task_fixture("Claude", owner, %{
        user_wait_kind: :permission,
        user_wait_started_at: DateTime.utc_now()
      })

      assert %{"data" => %{"agents" => [agent]}} =
               ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      assert agent["owner"]["id"] == owner.id
      assert agent["current_task"]["title"] == "Needs permission · Ask first"

      # The wait itself is the same for both: its kind and its start.
      {_device, owners} = device_with_tokens_fixture(user_scope_fixture(owner))

      assert %{"data" => %{"agents" => [seen_by_owner]}} =
               owners.access_token |> api_get("/api/me/agents") |> json_response(200)

      assert agent["current_tasks"] == seen_by_owner["current_tasks"]
      assert [%{"waiting" => %{"kind" => "permission"} = waiting}] = agent["current_tasks"]
      assert waiting |> Map.keys() |> Enum.sort() == ~w(kind started_at)
    end

    test "GET /api/me/agents sends nothing of an agent on a board the person cannot read", ctx do
      owner = user_fixture()

      owner
      |> ai_optimized_board_fixture()
      |> columns()
      |> Map.fetch!("Doing")
      |> task_fixture(%{title: "Not theirs"})
      |> claim_task_fixture("Hidden", owner, %{
        user_wait_kind: :question,
        user_wait_started_at: DateTime.utc_now()
      })

      ctx.cols["Doing"] |> task_fixture() |> claim_task_fixture("Seen", ctx.user)

      assert %{"data" => %{"agents" => [%{"name" => "Seen", "signal" => nil}]}} =
               body = ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      refute inspect(body) =~ ~r/Not theirs|question/
    end

    test "GET /api/me/agents keeps every existing key", ctx do
      agent_task(ctx.cols["Done"], %{}) |> complete!()

      assert %{"data" => %{"agents" => [agent]}} =
               ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      assert agent |> Map.keys() |> Enum.sort() == @agent_keys
      assert agent["between_tasks"] == []
    end

    test "GET /api/me/agents sends a failed hook by its name, never its command", ctx do
      task =
        ctx.cols["Doing"]
        |> task_fixture(%{title: "Hook failed"})
        |> claim_task_fixture("Claude", ctx.user, %{
          last_signal_at: DateTime.add(DateTime.utc_now(), 5, :second)
        })

      Kanban.AgentActivityFixtures.activity_event_fixture(task, %{
        step: "after_doing",
        state: "failed",
        source: "live",
        attempt: 1,
        reason: nil,
        reason_code: nil,
        failed_command: "mix test",
        occurred_at: DateTime.add(task.claimed_at, 5, :second)
      })

      body = ctx.phone |> api_get("/api/me/agents") |> response(200)
      refute body =~ "last_hook_outcome"
      refute body =~ "failed_command"
      refute body =~ "mix test"

      assert %{"data" => %{"agents" => [agent]}} = Jason.decode!(body)
      assert agent["current_task"]["title"] == "after_doing failed · Hook failed"

      assert agent |> Map.keys() |> Enum.sort() == @agent_keys
      assert agent["signal"] == "failed"

      assert [%{"failed_hook" => "after_doing", "signal" => "failed"} = entry] =
               agent["current_tasks"]

      assert entry |> Map.keys() |> Enum.sort() == @held_keys
    end

    # W3362: the Agents page lost its Roster; the apps' list is built apart from it.
    test "GET /api/me/agents returns this body for one claim of an older plugin", ctx do
      goal = task_fixture(ctx.cols["Backlog"], %{type: :goal, title: "Ship it"})

      doing =
        ctx.cols["Doing"]
        |> task_fixture(%{title: "Build it", parent_id: goal.id})
        |> claim_task_fixture("Claude (stride:task-runner)", ctx.user)

      entry = %{
        "id" => doing.id,
        "board_id" => ctx.board.id,
        "identifier" => doing.identifier,
        "title" => "Build it",
        "column" => "doing",
        "claimed_at" => DateTime.to_iso8601(doing.claimed_at),
        "via" => "stride:task-runner",
        "step" => nil,
        "step_started_at" => nil,
        "signal" => nil,
        "last_signal_at" => nil,
        "failed_hook" => nil,
        "waiting" => nil
      }

      # What the clock and the goal's own status decide is read back, not pinned.
      assert %{"data" => %{"agents" => [agent], "goals" => [%{"status" => status}]}} =
               body = ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      assert {:ok, _at, 0} = DateTime.from_iso8601(agent["last_active_at"])

      assert body == %{
               "data" => %{
                 "agents" => [
                   %{
                     "name" => "Claude",
                     "owner" => %{"id" => ctx.user.id, "name" => ctx.user.name},
                     "status" => "working",
                     "stuck" => false,
                     "signal" => nil,
                     "live_reporting" => false,
                     "dormant" => false,
                     "today" => 0,
                     "last_7d" => 0,
                     "via" => ["stride:task-runner"],
                     "last_active_at" => agent["last_active_at"],
                     "idle_until" => nil,
                     "current_task" => Map.take(entry, ~w(identifier title)),
                     "current_tasks" => [entry],
                     "between_tasks" => []
                   }
                 ],
                 "goals" => [
                   %{
                     "id" => goal.id,
                     "identifier" => goal.identifier,
                     "title" => "Ship it",
                     "status" => status,
                     "board_id" => ctx.board.id,
                     "counts" => %{
                       "total" => 1,
                       "completed" => 0,
                       "doing" => 1,
                       "review" => 0,
                       "blocked" => 0
                     },
                     "hook_failed" => false
                   }
                 ],
                 "idle_hours" => 24,
                 "signal_minutes" => %{"quiet" => 2, "silent" => 30}
               }
             }
    end

    test "is sent private, no-store", ctx do
      conn = api_get(ctx.phone, "/api/me/agents")

      assert json_response(conn, 200) == %{
               "data" => %{
                 "agents" => [],
                 "goals" => [],
                 "idle_hours" => 24,
                 "signal_minutes" => %{"quiet" => 2, "silent" => 30}
               }
             }

      assert get_resp_header(conn, "cache-control") == ["private, no-store"]
    end

    test "refuses an agent API token and no token", ctx do
      {:ok, {_token, agent_token}} =
        ApiTokens.create_api_token(ctx.user, ctx.board, %{name: "Agent"})

      assert agent_token |> api_get("/api/me/agents") |> json_response(401)
      assert build_conn() |> get("/api/me/agents") |> json_response(401)
    end
  end

  describe "GET /api/me/goals/:id/after_goal" do
    test "after_goal returns exit code and duration", ctx do
      goal = failed_goal!(ctx.cols["Backlog"])
      conn = api_get(ctx.phone, "/api/me/goals/#{goal.id}/after_goal")

      assert json_response(conn, 200) == %{
               "data" => %{
                 "goal_id" => goal.id,
                 "identifier" => goal.identifier,
                 "status" => "pending",
                 "exit_code" => 1,
                 "duration_ms" => 4000,
                 "reported_at" => "2026-11-18T10:00:00Z",
                 "failed" => true
               }
             }

      assert get_resp_header(conn, "cache-control") == ["private, no-store"]
    end

    test "an archived goal's after_goal answers 404", ctx do
      goal = failed_goal!(ctx.cols["Backlog"])
      goal |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second)) |> Repo.update!()

      assert ctx.phone
             |> api_get("/api/me/goals/#{goal.id}/after_goal")
             |> json_response(404) == %{"error" => "Not Found"}
    end

    test "after_goal output only when the web shows it", ctx do
      goal = failed_goal!(ctx.cols["Backlog"])
      assert goal.after_goal_result["output"] =~ "boom"

      body = ctx.phone |> api_get("/api/me/goals/#{goal.id}/after_goal") |> json_response(200)

      # No web goal page shows the output (decision 9), so the app never gets it.
      refute Map.has_key?(body["data"], "output")
      refute Jason.encode!(body) =~ "boom"
      refute Jason.encode!(body) =~ "SECRET_TOKEN"
    end

    test "a succeeded attempt has not failed", ctx do
      goal =
        attempted_goal!(ctx.cols["Done"], %{
          "exit_code" => 0,
          "output" => "ok",
          "duration_ms" => 1200,
          "reported_at" => "2026-11-18T11:00:00Z"
        })

      assert %{"data" => %{"status" => "succeeded", "exit_code" => 0, "failed" => false}} =
               ctx.phone |> api_get("/api/me/goals/#{goal.id}/after_goal") |> json_response(200)
    end

    test "a goal with no after_goal attempt returns null fields", ctx do
      goal = task_fixture(ctx.cols["Backlog"], %{type: :goal})

      assert ctx.phone |> api_get("/api/me/goals/#{goal.id}/after_goal") |> json_response(200) ==
               %{
                 "data" => %{
                   "goal_id" => goal.id,
                   "identifier" => goal.identifier,
                   "status" => nil,
                   "exit_code" => nil,
                   "duration_ms" => nil,
                   "reported_at" => nil,
                   "failed" => false
                 }
               }
    end

    test "a read-only member may read it", ctx do
      goal = failed_goal!(ctx.cols["Backlog"])
      reader = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, reader, :read_only, ctx.user)
      {_device, device} = device_with_tokens_fixture(user_scope_fixture(reader))

      assert %{"data" => %{"failed" => true}} =
               device.access_token
               |> api_get("/api/me/goals/#{goal.id}/after_goal")
               |> json_response(200)
    end

    test "a goal on an unseen board answers 404", ctx do
      stranger = user_fixture()
      foreign = ai_optimized_board_fixture(stranger)
      foreign_goal = failed_goal!(columns(foreign)["Backlog"])
      work = task_fixture(ctx.cols["Ready"])

      for path <- [
            "/api/me/goals/#{foreign_goal.id}/after_goal",
            "/api/me/goals/#{work.id}/after_goal",
            "/api/me/goals/#{foreign_goal.id + 1_000_000}/after_goal",
            "/api/me/goals/abc/after_goal",
            "/api/me/goals/0/after_goal",
            "/api/me/goals/99999999999999999999/after_goal"
          ] do
        conn = api_get(ctx.phone, path)
        assert json_response(conn, 404) == @not_found, path
        assert get_resp_header(conn, "cache-control") == ["private, no-store"]
      end
    end

    test "serves a goal on a free board while plans are enforced, the app being open to all",
         ctx do
      enforce_plans()
      goal = failed_goal!(ctx.cols["Backlog"])

      assert %{"data" => %{"failed" => true}} =
               ctx.phone |> api_get("/api/me/goals/#{goal.id}/after_goal") |> json_response(200)

      stranger = user_fixture()
      foreign_goal = failed_goal!(columns(ai_optimized_board_fixture(stranger))["Backlog"])

      assert ctx.phone
             |> api_get("/api/me/goals/#{foreign_goal.id}/after_goal")
             |> json_response(404) == @not_found
    end
  end

  describe "contract" do
    test "matches the documented schemas", ctx do
      goal = failed_goal!(ctx.cols["Backlog"])

      ctx.cols["Doing"]
      |> task_fixture(%{
        created_by_agent: "Claude",
        created_by_id: ctx.user.id,
        parent_id: goal.id
      })

      # A claimed task, so current_tasks carries a claimed_at string as well
      # as the null of the unclaimed Doing task above.
      ctx.cols["Review"] |> task_fixture() |> claim_task_fixture("Claude", ctx.user)

      agent_task(ctx.cols["Done"], %{created_by_agent: "Codex"}) |> complete!()

      # A session between tasks, so between_tasks carries an item with a
      # null activity.
      ctx.user
      |> session_token_fixture(ctx.board)
      |> live_session_fixture(%{agent_name: "Gemini"})

      spec = KanbanWeb.API.OpenApiSpec.path() |> File.read!() |> Jason.decode!()

      overview = ctx.phone |> api_get("/api/me/agents") |> json_response(200)
      assert_schema(spec, overview, "MeAgentsResponse")
      assert_schema(spec, overview["data"], "MeAgents")
      assert_schema(spec, overview["data"]["signal_minutes"], "MeAgentSignalMinutes")
      assert length(overview["data"]["agents"]) == 3

      for agent <- overview["data"]["agents"] do
        assert_schema(spec, agent, "MeAgent")
        if agent["owner"], do: assert_schema(spec, agent["owner"], "MeAgentOwner")

        if agent["current_task"],
          do: assert_schema(spec, agent["current_task"], "MeAgentCurrentTask")

        for held <- agent["current_tasks"], do: assert_schema(spec, held, "MeAgentHeldTask")
        for item <- agent["between_tasks"], do: assert_schema(spec, item, "MeAgentBetweenTask")
      end

      assert [%{"activity" => nil}] =
               Enum.find(overview["data"]["agents"], &(&1["name"] == "Gemini"))["between_tasks"]

      assert [%{"claimed_at" => nil}, %{"claimed_at" => claimed_at}] =
               Enum.find(overview["data"]["agents"], &(&1["name"] == "Claude"))["current_tasks"]

      assert is_binary(claimed_at)

      assert [entry] = overview["data"]["goals"]
      assert_schema(spec, entry, "MeAgentGoal")
      assert_schema(spec, entry["counts"], "MeAgentGoalCounts")

      for id <- [goal.id, task_fixture(ctx.cols["Backlog"], %{type: :goal}).id] do
        attempt = ctx.phone |> api_get("/api/me/goals/#{id}/after_goal") |> json_response(200)
        assert_schema(spec, attempt, "MeAfterGoalResponse")
        assert_schema(spec, attempt["data"], "MeAfterGoalAttempt")
      end
    end
  end

  defp assert_schema(spec, value, schema) do
    properties = get_in(spec, ["components", "schemas", schema, "properties"])

    assert value |> Map.keys() |> MapSet.new() == properties |> Map.keys() |> MapSet.new(),
           "#{schema} does not match the rendered keys"

    for {key, rendered} <- value do
      assert type_allowed?(rendered, properties[key]),
             "#{schema}.#{key} is #{inspect(rendered)}, not #{inspect(properties[key])}"
    end
  end

  # A property with a $ref is checked by its own schema; anyOf allows any branch.
  defp type_allowed?(_value, %{"$ref" => _}), do: true

  defp type_allowed?(value, %{"anyOf" => branches}),
    do: Enum.any?(branches, &type_allowed?(value, &1))

  defp type_allowed?(value, %{"type" => types} = property) do
    types |> List.wrap() |> Enum.any?(&json_type?(value, &1)) and
      (not Map.has_key?(property, "enum") or value in property["enum"])
  end

  defp json_type?(nil, "null"), do: true
  defp json_type?(value, "string"), do: is_binary(value)
  defp json_type?(value, "integer"), do: is_integer(value)
  defp json_type?(value, "boolean"), do: is_boolean(value)
  defp json_type?(value, "array"), do: is_list(value)
  defp json_type?(value, "object"), do: is_map(value)
  defp json_type?(_value, _type), do: false

  describe "GET /api/me/agents stuck beside the signal (W3295, W3440)" do
    defp heartbeating!(ctx, name, signal_minutes) do
      ctx.cols["Doing"]
      |> task_fixture()
      |> claim_task_fixture(name, ctx.user, %{
        claimed_at: :second |> DateTime.utc_now() |> DateTime.add(-3, :hour),
        last_signal_at: DateTime.add(DateTime.utc_now(), -signal_minutes, :minute)
      })
    end

    defp no_heartbeat!(ctx, name, minutes) do
      ctx.cols["Doing"]
      |> task_fixture()
      |> claim_task_fixture(name, ctx.user, %{
        claimed_at: :second |> DateTime.utc_now() |> DateTime.add(-minutes, :minute),
        last_signal_at: nil
      })
    end

    defp agents_json(ctx) do
      assert %{"data" => %{"agents" => agents}} =
               ctx.phone |> api_get("/api/me/agents") |> json_response(200)

      agents
    end

    test "GET /api/me/agents keeps the stuck key and its values unchanged", ctx do
      heartbeating!(ctx, "Live late", 45)
      heartbeating!(ctx, "Live early", 25)
      heartbeating!(ctx, "Live fresh", 1)
      no_heartbeat!(ctx, "Legacy late", 90)
      no_heartbeat!(ctx, "Legacy early", 45)

      assert ctx |> agents_json() |> Map.new(&{&1["name"], &1["stuck"]}) ==
               %{
                 "Live late" => true,
                 "Live early" => false,
                 "Live fresh" => false,
                 "Legacy late" => true,
                 "Legacy early" => false
               }
    end

    test "keeps stuck for a legacy claim beside a live one under one name", ctx do
      no_heartbeat!(ctx, "Legacy and active", 90)
      heartbeating!(ctx, "Legacy and active", 1)
      no_heartbeat!(ctx, "Legacy and silent", 20)
      heartbeating!(ctx, "Legacy and silent", 45)
      no_heartbeat!(ctx, "Legacy and quiet", 20)
      heartbeating!(ctx, "Legacy and quiet", 10)

      assert ctx |> agents_json() |> Map.new(&{&1["name"], &1["stuck"]}) ==
               %{
                 "Legacy and active" => true,
                 "Legacy and silent" => true,
                 "Legacy and quiet" => false
               }
    end

    test "sends the signal of the agent and of its task, null for a legacy claim", ctx do
      heartbeating!(ctx, "Live late", 45)
      heartbeating!(ctx, "Live fresh", 1)
      no_heartbeat!(ctx, "Legacy late", 90)

      signals =
        for %{"current_tasks" => [entry]} = agent <- agents_json(ctx), into: %{} do
          {agent["name"], {agent["signal"], entry["signal"], agent["live_reporting"]}}
        end

      assert signals == %{
               "Live late" => {"silent", "silent", true},
               "Live fresh" => {"active", "active", true},
               "Legacy late" => {nil, nil, false}
             }
    end

    test "a silent agent has every key and no other", ctx do
      heartbeating!(ctx, "Silent", 45)

      assert [agent] = agents_json(ctx)
      assert agent |> Map.keys() |> Enum.sort() == @agent_keys
    end
  end
end
