defmodule KanbanWeb.AgentsLive.AppsViewTest do
  @moduledoc """
  Tests for `KanbanWeb.AgentsLive.AppsView` (W3175): the apps' view of one
  agent for the `/agents` detail panel, built by the functions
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

  alias Kanban.Agents
  alias Kanban.Columns
  alias Kanban.Decisions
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

      expected = ctx.scope |> app_agent("Claude", "none") |> AgentJSON.agent()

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
        Decisions.build_with_summary(ctx.scope, source: :api, device_class: :phone)

      assert {:ok, %{agents_working: ^summary_count}} =
               AppsView.load(ctx.scope, {"Claude", "none"})

      assert summary_count == 2
    end

    test "AppsView entry equals the GET /api/me/agents entry for the same user", ctx do
      {_device, %{access_token: token}} =
        device_with_tokens_fixture(ctx.scope, %{device_class: :phone})

      ctx.cols["Doing"]
      |> task_fixture(%{title: "Build it"})
      |> claim_task_fixture("Claude (stride:task-runner)", ctx.user)

      completed_by!(ctx.cols["Done"], "Claude", ctx.user)

      owner_key = Integer.to_string(ctx.user.id)

      assert {:ok, %{entry: entry}} = AppsView.load(ctx.scope, {"Claude", owner_key})

      body =
        build_conn()
        |> put_req_header("authorization", "Bearer " <> token)
        |> get("/api/me/agents")
        |> response(200)

      %{"data" => %{"agents" => api_agents}} = Jason.decode!(body)

      api_entry =
        Enum.find(api_agents, &(&1["name"] == "Claude" and &1["owner"]["id"] == ctx.user.id))

      assert api_entry
      assert entry |> Jason.encode!() |> Jason.decode!() == api_entry
      # Byte for byte after JSON encoding, with the keys in one order.
      assert canonical_json(entry) == canonical_json(api_entry)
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
