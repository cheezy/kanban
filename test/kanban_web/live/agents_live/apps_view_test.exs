defmodule KanbanWeb.AgentsLive.AppsViewTest do
  @moduledoc """
  Tests for `KanbanWeb.AgentsLive.AppsView` (W3175): the apps' view of one
  agent for the `/agents` live panel, built by the functions
  `GET /api/me/agents` and the decisions summary use.
  """
  # async: false - some tests switch the global :plans_enforced application env on.
  use KanbanWeb.ConnCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.DevicesFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.TasksFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.AgentActivity
  alias Kanban.Agents
  alias Kanban.Columns
  alias Kanban.Decisions
  alias Kanban.Devices
  alias Kanban.Devices.Device
  alias Kanban.Repo
  alias Kanban.Tasks
  alias KanbanWeb.AgentsLive.AppsView
  alias KanbanWeb.API.Me.AgentJSON

  setup do
    user = user_fixture()
    scope = user_scope_fixture(user)
    board = ai_optimized_board_fixture(user)

    %{user: user, scope: scope, board: board, cols: columns(board)}
  end

  defp columns(board), do: board |> Columns.list_columns() |> Map.new(&{&1.name, &1})

  defp agent_task(column, attrs),
    do: task_fixture(column, Map.merge(%{created_by_agent: "Claude"}, attrs))

  defp completed_by!(column, name, owner) do
    {:ok, task} =
      column
      |> task_fixture()
      |> Tasks.update_task(%{
        completed_by_agent: name,
        completed_by_id: owner.id,
        completed_at: DateTime.utc_now(:second),
        status: :completed
      })

    task
  end

  defp into_org_workspace!(user, board) do
    organization = organization_fixture()
    organization_member_fixture(organization, user)
    workspace = org_workspace_fixture(organization)
    workspace_member_fixture(workspace, user)
    board |> Ecto.Changeset.change(workspace_id: workspace.id) |> Repo.update!()
  end

  @agent "Claude"

  # The viewer's own agent on the implementation step of "Build it".
  defp implementing!(ctx) do
    task = task_fixture(ctx.cols["Ready"], %{title: "Build it"})

    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], ctx.user, ctx.board.id, task.identifier, @agent)

    claimed = Repo.preload(claimed, :column)
    event = %{"step" => "implementation", "state" => "started"}
    params = %{"claim_id" => claimed.claim_id, "agent_name" => @agent, "events" => [event]}
    {:ok, _} = AgentActivity.record_events(ctx.scope, claimed, params)
  end

  defp seen(scope, user, opts \\ []) do
    assert {:ok, view} = AppsView.load(scope, {@agent, Integer.to_string(user.id)}, opts)
    %{title: view.entry.current_task.title, app: view.app}
  end

  defp today(ctx, opts) do
    assert {:ok, view} =
             AppsView.load(ctx.scope, {@agent, Integer.to_string(ctx.user.id)}, opts)

    view.entry.today
  end

  # The zone where the clock now reads `hour`. "Etc/GMT+5" is five hours behind UTC.
  defp zone_at(hour) do
    case Integer.mod(DateTime.utc_now().hour - hour, 24) do
      behind when behind <= 12 -> "Etc/GMT+#{behind}"
      behind -> "Etc/GMT-#{24 - behind}"
    end
  end

  defp app_agent(scope, name, owner_key) do
    %{agents: agents} = Agents.list_agents_for_app(scope)
    Enum.find(agents, &(&1.name == name and &1.owner_key == owner_key))
  end

  # JSON with every object's keys sorted, so two encodings of one value compare
  # byte for byte whatever order their maps' keys came in.
  defp canonical_json(value), do: value |> Jason.encode!() |> Jason.decode!() |> Jason.encode!()

  describe "load/3" do
    test "AppsView returns the AgentJSON entry for an agent the apps list", ctx do
      agent_task(ctx.cols["Doing"], %{title: "Build it"})

      reader = %{locale: "en", user_id: ctx.user.id}
      expected = ctx.scope |> app_agent("Claude", "none") |> AgentJSON.agent(reader)

      assert {:ok, %{entry: entry, agents_working: 1}} =
               AppsView.load(ctx.scope, {"Claude", "none"})

      assert entry == expected
      assert %{name: "Claude", status: :working, owner: nil} = entry
    end

    test "AppsView matches by owner as well as name", ctx do
      alice = user_fixture()
      bob = user_fixture()
      completed_by!(ctx.cols["Done"], "Claude", alice)
      completed_by!(ctx.cols["Done"], "Claude", bob)

      alice_key = Integer.to_string(alice.id)
      bob_key = Integer.to_string(bob.id)

      assert {:ok, %{entry: %{owner: %{id: alice_id}}}} =
               AppsView.load(ctx.scope, {"Claude", alice_key})

      assert {:ok, %{entry: %{owner: %{id: bob_id}}}} =
               AppsView.load(ctx.scope, {"Claude", bob_key})

      assert alice_id == alice.id
      assert bob_id == bob.id

      # The name alone never matches: no owner, or another person's id, is no entry.
      assert AppsView.load(ctx.scope, {"Claude", "none"}) == :no_entry

      assert AppsView.load(ctx.scope, {"Claude", Integer.to_string(ctx.user.id)}) ==
               :no_entry
    end

    test "AppsView loads for a free person while plans are enforced, the app being open to all",
         ctx do
      agent_task(ctx.cols["Doing"], %{})
      enforce_plans()

      assert {:ok, %{entry: %{name: "Claude"}}} = AppsView.load(ctx.scope, {"Claude", "none"})
    end

    test "the plan changing while the section is open does not lock it", ctx do
      agent_task(ctx.cols["Doing"], %{})

      assert {:ok, _view} = AppsView.load(ctx.scope, {"Claude", "none"})

      enforce_plans()

      assert {:ok, _view} = AppsView.load(ctx.scope, {"Claude", "none"})
    end

    test "a scope with no person gets no entry, as the API's empty roster" do
      assert AppsView.load(nil, {"Claude", "none"}) == :no_entry
    end

    test "AppsView returns no_entry for a dormant agent", ctx do
      stale = :second |> DateTime.utc_now() |> DateTime.add(-15, :day)

      {:ok, _ghost} =
        ctx.cols["Ready"]
        |> agent_task(%{created_by_agent: "Ghost"})
        |> Tasks.update_task(%{claimed_at: stale, status: :in_progress})

      assert AppsView.load(ctx.scope, {"Ghost", "none"}) == :no_entry
    end

    test "an agent only on boards the plan does not unlock still gets an entry", ctx do
      enforce_plans()
      org_board = ai_optimized_board_fixture(ctx.user)
      into_org_workspace!(ctx.user, org_board)
      agent_task(columns(org_board)["Doing"], %{})
      agent_task(ctx.cols["Doing"], %{created_by_agent: "Codex"})

      assert {:ok, %{entry: %{name: "Claude"}}} = AppsView.load(ctx.scope, {"Claude", "none"})
      assert {:ok, %{entry: %{name: "Codex"}}} = AppsView.load(ctx.scope, {"Codex", "none"})
    end

    test "an agent the viewer cannot see gets no_entry", ctx do
      other = user_fixture()
      foreign = ai_optimized_board_fixture(other)
      agent_task(columns(foreign)["Doing"], %{created_by_agent: "Gemini"})

      assert AppsView.load(ctx.scope, {"Gemini", "none"}) == :no_entry
    end

    test "AppsView agents_working equals the decisions summary", ctx do
      agent_task(ctx.cols["Doing"], %{})
      agent_task(ctx.cols["Doing"], %{created_by_agent: "Codex"})
      agent_task(ctx.cols["Done"], %{created_by_agent: "Gemini"})

      %{summary: %{agents_working: summary_count}} =
        Decisions.build_with_summary(ctx.scope,
          source: :api,
          device: %Device{device_class: :phone}
        )

      assert {:ok, %{agents_working: ^summary_count}} =
               AppsView.load(ctx.scope, {"Claude", "none"})

      assert summary_count == 2
    end
  end

  describe "load/3 by the viewer's device (W3416)" do
    setup ctx do
      implementing!(ctx)
      :ok
    end

    test "the section shows the text a 1.0.0 device gets", ctx do
      device_fixture(ctx.scope, %{app_version: "1.0.0 (42)"})

      assert seen(ctx.scope, ctx.user) ==
               %{title: "Implementing · Build it", app: {:device, "1.0.0 (42)"}}
    end

    test "a viewer whose device is on the configured version sees the plain title", ctx do
      device_fixture(ctx.scope, %{app_version: "1.1.0"})

      assert seen(ctx.scope, ctx.user) == %{title: "Build it", app: {:device, "1.1.0"}}
    end

    test "a viewer with no device sees what the released app gets", ctx do
      assert seen(ctx.scope, ctx.user) ==
               %{title: "Implementing · Build it", app: {:released, "1.0.0"}}
    end

    test "a viewer with no device gets the released app's text in the page's language", ctx do
      german = fn -> seen(ctx.scope, ctx.user) end

      assert %{title: "Implementiert · Build it"} =
               Gettext.with_locale(KanbanWeb.Gettext, "de", german)
    end

    test "a revoked device is not used", ctx do
      device = device_fixture(ctx.scope, %{app_version: "1.1.0"})
      {:ok, _} = Devices.revoke_device(ctx.scope, device)

      assert seen(ctx.scope, ctx.user) ==
               %{title: "Implementing · Build it", app: {:released, "1.0.0"}}
    end

    test "of two devices the most recently used one counts", ctx do
      now = DateTime.utc_now(:second)
      old = device_fixture(ctx.scope, %{app_version: "1.0.0"}, DateTime.add(now, -60))
      new = device_fixture(ctx.scope, %{app_version: "1.1.0"}, DateTime.add(now, -30))

      Devices.touch_last_seen(old, DateTime.add(now, -20))
      assert %{app: {:device, "1.0.0"}} = seen(ctx.scope, ctx.user)

      Devices.touch_last_seen(new, DateTime.add(now, -10))
      assert %{app: {:device, "1.1.0"}} = seen(ctx.scope, ctx.user)
    end

    test "the text is in the device's language, not the page's", ctx do
      device_fixture(ctx.scope, %{app_version: "1.0.0", locale: "de-AT"})

      assert %{title: "Implementiert · Build it"} = seen(ctx.scope, ctx.user)
    end

    test "a device that reported no version gets the plain title and says so", ctx do
      device_fixture(ctx.scope, %{app_version: nil})

      assert seen(ctx.scope, ctx.user) == %{title: "Build it", app: {:device, nil}}
    end

    # The task was finished two hours ago: yesterday where it is just past midnight, and
    # today where it is about noon.
    test "today is counted in the device's time zone, and in the page's with no device", ctx do
      two_hours_ago = :second |> DateTime.utc_now() |> DateTime.add(-2, :hour)

      ctx.cols["Done"]
      |> completed_by!(@agent, ctx.user)
      |> Ecto.Changeset.change(completed_at: two_hours_ago)
      |> Repo.update!()

      in_noon_zone = today(ctx, timezone: zone_at(12))
      assert today(ctx, timezone: zone_at(0)) == in_noon_zone - 1

      device_fixture(ctx.scope, %{time_zone: zone_at(0)})
      assert today(ctx, timezone: zone_at(12)) == in_noon_zone - 1
    end

    test "nothing else of the device is in the result", ctx do
      device_fixture(ctx.scope, %{name: "Ada's iPhone", push_token: "push-secret"})
      identity = {@agent, Integer.to_string(ctx.user.id)}

      assert {:ok, view} = AppsView.load(ctx.scope, identity)
      assert view |> Map.keys() |> Enum.sort() == [:agents_working, :app, :entry]
      refute inspect(view) =~ "Ada's iPhone"
      refute inspect(view) =~ "push-secret"
    end

    for version <- ["1.0.0", "1.1.0"] do
      test "the panel's entry equals GET /api/me/agents for the same person and device on #{version}",
           ctx do
        {_device, %{access_token: token}} =
          device_with_tokens_fixture(ctx.scope, %{app_version: unquote(version), locale: "de"})

        completed_by!(ctx.cols["Done"], @agent, ctx.user)
        identity = {@agent, Integer.to_string(ctx.user.id)}
        assert {:ok, %{entry: entry}} = AppsView.load(ctx.scope, identity)

        body =
          build_conn()
          |> put_req_header("authorization", "Bearer " <> token)
          |> get("/api/me/agents")
          |> response(200)

        %{"data" => %{"agents" => api_agents}} = Jason.decode!(body)

        api_entry =
          Enum.find(api_agents, &(&1["name"] == @agent and &1["owner"]["id"] == ctx.user.id))

        assert api_entry
        assert canonical_json(entry) == canonical_json(api_entry)
      end
    end
  end

  describe "section/0" do
    test "names the panel section the view is loaded for" do
      assert AppsView.section() == "apps"
    end
  end

  describe "Decisions.agents_working/1" do
    test "counts the app's working agents for a person", ctx do
      agent_task(ctx.cols["Doing"], %{})

      assert Decisions.agents_working(ctx.scope) == Agents.working_count_for_app(ctx.scope)
      assert Decisions.agents_working(ctx.scope) == 1
    end

    test "is 0 for a scope with no person" do
      assert Decisions.agents_working(nil) == 0
    end
  end

  describe "AppAgents.check_plan/2" do
    test "is :ok while plans are not enforced", ctx do
      assert Kanban.Agents.AppAgents.check_plan(ctx.scope, surface: :live_view) == :ok
    end

    test "is :ok for a free person while plans are enforced, the app being open to all", ctx do
      enforce_plans()

      assert Kanban.Agents.AppAgents.check_plan(ctx.scope, surface: :live_view) == :ok
    end
  end
end
