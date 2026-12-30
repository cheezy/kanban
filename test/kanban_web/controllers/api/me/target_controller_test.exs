defmodule KanbanWeb.API.Me.TargetControllerTest do
  @moduledoc """
  Tests for `GET /api/me/targets` and `GET /api/me/targets/:id`
  (`KanbanWeb.API.Me.TargetController`), W2763. W2975 opened the detail to a
  target's read-only viewers and added `can_open` to every row.

  A controller test cannot inject `now`, so every date here is relative to
  today in UTC and chosen far enough from a status boundary that the time of
  day cannot change the answer.
  """
  # async: false - some tests switch the global :plans_enforced application env on.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query, only: [from: 2]
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.DevicesFixtures
  import Kanban.ForecastsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.ApiTokens
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Devices.Device
  alias Kanban.Repo
  alias Kanban.Targets.AppTargets
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Tasks

  @not_found %{"error" => "Not Found"}
  @statuses ~w(on_track at_risk missed complete)

  setup do
    user = user_fixture()
    scope = user_scope_fixture(user)
    {device, phone} = device_with_tokens_fixture(scope, %{device_class: :phone})
    board = ai_optimized_board_fixture(user)

    %{
      user: user,
      scope: scope,
      device: device,
      board: board,
      cols: columns(board),
      phone: phone.access_token
    }
  end

  defp columns(board), do: board |> Columns.list_columns() |> Map.new(&{&1.name, &1})

  defp authed(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)

  defp api_get(token, path), do: token |> authed() |> get(path)

  defp today, do: Date.utc_today()

  # A column on a new board `owner` owns, shared read-only with `viewer`.
  defp shared_column(owner, viewer) do
    board = ai_optimized_board_fixture(owner)
    {:ok, _} = Boards.add_user_to_board(board, viewer, :read_only, owner)
    columns(board)["Backlog"]
  end

  # A column on a new board `owner` owns and nobody else can reach.
  defp unshared_column(owner),
    do: owner |> ai_optimized_board_fixture() |> columns() |> Map.fetch!("Backlog")

  defp goal_on_target(column, target) do
    goal = task_fixture(column, %{type: :goal})
    {:ok, goal} = Tasks.update_task(goal, %{target_id: target.id})
    goal
  end

  defp completed_child!(column, goal) do
    column
    |> task_fixture(%{parent_id: goal.id})
    |> Ecto.Changeset.change(status: :completed, completed_at: DateTime.utc_now(:second))
    |> Repo.update!()
  end

  # Created long before its date, with no work done, so it is at risk.
  defp backdate_target!(%DeliveryTarget{id: id}, days) do
    at = NaiveDateTime.utc_now(:second) |> NaiveDateTime.add(-days * 86_400)
    from(t in DeliveryTarget, where: t.id == ^id) |> Repo.update_all(set: [inserted_at: at])
  end

  defp stuck_agent_task!(column, goal) do
    claimed_at = DateTime.utc_now(:second) |> DateTime.add(-90 * 60)

    {:ok, task} =
      column
      |> task_fixture(%{parent_id: goal.id})
      |> Tasks.update_task(%{
        status: :in_progress,
        created_by_agent: "Stalled",
        claimed_at: claimed_at
      })

    task
  end

  # A target with a lead-time history behind it, so with no stored forecast it
  # has a lead-time estimate a few days out (W2984).
  defp target_with_history!(ctx, attrs) do
    target = delivery_target_fixture(ctx.user, attrs)
    lead_time_history_goal_fixture(target, ctx.cols["Doing"], ctx.cols["Done"])
    target
  end

  defp estimates(token, target) do
    %{"data" => %{"targets" => [row]}} = token |> api_get("/api/me/targets") |> json_response(200)

    %{"data" => %{"target" => detail}} =
      token |> api_get("/api/me/targets/#{target.id}") |> json_response(200)

    {row["estimated_completion_date"], detail["estimated_completion_date"]}
  end

  defp at_risk_target!(ctx) do
    target = delivery_target_fixture(ctx.user, %{target_date: Date.add(today(), 20)})
    backdate_target!(target, 80)
    target
  end

  defp into_org_workspace!(user, board) do
    organization = organization_fixture()
    organization_member_fixture(organization, user)
    workspace = org_workspace_fixture(organization)
    workspace_member_fixture(workspace, user)
    board |> Ecto.Changeset.change(workspace_id: workspace.id) |> Repo.update!()
    workspace
  end

  defp set_time_zone!(%Device{id: id}, zone) do
    from(d in Device, where: d.id == ^id) |> Repo.update_all(set: [time_zone: zone])
  end

  describe "GET /api/me/targets" do
    test "lists non-archived targets with counts and owner", ctx do
      mine =
        delivery_target_fixture(ctx.user, %{name: "Mine", target_date: Date.add(today(), 300)})

      goal = goal_on_target(ctx.cols["Doing"], mine)
      other_goal = goal_on_target(ctx.cols["Doing"], mine)
      completed_child!(ctx.cols["Done"], goal)
      task_fixture(ctx.cols["Doing"], %{parent_id: goal.id})
      task_fixture(ctx.cols["Backlog"], %{parent_id: other_goal.id})

      # Someone else's target with a goal on a board the person sees.
      theirs =
        delivery_target_fixture(user_fixture(), %{
          name: "Theirs",
          target_date: Date.add(today(), 360)
        })

      goal_on_target(ctx.cols["Backlog"], theirs)

      archived = delivery_target_fixture(ctx.user, %{name: "Archived"})
      goal_on_target(ctx.cols["Backlog"], archived)
      archived |> Ecto.Changeset.change(archived_at: DateTime.utc_now()) |> Repo.update!()

      assert %{"data" => %{"targets" => [first, second]}} =
               ctx.phone |> api_get("/api/me/targets") |> json_response(200)

      assert first == %{
               "id" => mine.id,
               "name" => "Mine",
               "status" => first["status"],
               "target_date" => Date.to_iso8601(mine.target_date),
               "estimated_completion_date" => first["estimated_completion_date"],
               "goal_count" => 2,
               "completed" => 1,
               "total" => 3,
               "archived_at" => nil,
               "owner" => true,
               "can_open" => true,
               "depends_on" => [],
               "hidden_dependency_count" => 0
             }

      assert first["status"] in @statuses

      # Its only member goal is on a board the person reaches, so they may open it.
      assert %{
               "id" => id,
               "goal_count" => 1,
               "completed" => 0,
               "total" => 0,
               "owner" => false,
               "can_open" => true
             } = second

      assert id == theirs.id
    end

    test "rows carry can_open", ctx do
      owner = user_fixture()
      mine = delivery_target_fixture(ctx.user, %{target_date: Date.add(today(), 100)})
      goal_on_target(ctx.cols["Doing"], mine)

      viewed = delivery_target_fixture(owner, %{target_date: Date.add(today(), 200)})
      goal_on_target(shared_column(owner, ctx.user), viewed)

      partial = delivery_target_fixture(owner, %{target_date: Date.add(today(), 300)})
      goal_on_target(ctx.cols["Backlog"], partial)
      goal_on_target(unshared_column(owner), partial)

      assert %{"data" => %{"targets" => rows}} =
               ctx.phone |> api_get("/api/me/targets") |> json_response(200)

      assert Map.new(rows, &{&1["id"], {&1["owner"], &1["can_open"]}}) == %{
               mine.id => {true, true},
               viewed.id => {false, true},
               partial.id => {false, false}
             }
    end

    test "a target's status is the web's, as an enum", ctx do
      target = delivery_target_fixture(ctx.user, %{target_date: Date.add(today(), -5)})
      goal = goal_on_target(ctx.cols["Doing"], target)
      task_fixture(ctx.cols["Doing"], %{parent_id: goal.id})

      assert %{"data" => %{"targets" => [%{"status" => "missed"}]}} =
               ctx.phone |> api_get("/api/me/targets") |> json_response(200)

      [web] = Kanban.Targets.list_targets_with_status(ctx.scope)
      assert web.status == :missed
    end

    test "a target with no member goals the person can see is not listed", ctx do
      delivery_target_fixture(ctx.user)

      assert ctx.phone |> api_get("/api/me/targets") |> json_response(200) ==
               %{"data" => %{"targets" => []}}
    end

    test "a device with no time zone uses UTC", ctx do
      # A zone that is on another calendar day than UTC right now, so the
      # same target is missed in one and still due in the other.
      {target_date, far_zone} =
        if DateTime.utc_now().hour >= 12,
          do: {today(), "Etc/GMT-14"},
          else: {Date.add(today(), -1), "Etc/GMT+12"}

      target = delivery_target_fixture(ctx.user, %{target_date: target_date})
      backdate_target!(target, 30)
      goal = goal_on_target(ctx.cols["Doing"], target)
      task_fixture(ctx.cols["Doing"], %{parent_id: goal.id})

      set_time_zone!(ctx.device, nil)

      assert %{"data" => %{"targets" => [%{"status" => status}]}} =
               ctx.phone |> api_get("/api/me/targets") |> json_response(200)

      [utc] = AppTargets.list(ctx.scope, timezone: "Etc/UTC")
      [far] = AppTargets.list(ctx.scope, timezone: far_zone)

      assert status == Atom.to_string(utc.status)
      assert utc.status != far.status

      # The device's own zone is used once it has one.
      set_time_zone!(ctx.device, far_zone)

      assert %{"data" => %{"targets" => [%{"status" => far_status}]}} =
               ctx.phone |> api_get("/api/me/targets") |> json_response(200)

      assert far_status == Atom.to_string(far.status)
    end

    test "a free person is served while plans are enforced, the app being open to all", ctx do
      enforce_plans()

      assert ctx.phone |> api_get("/api/me/targets") |> json_response(200)
    end

    test "goals on boards outside the plan are counted too", ctx do
      enforce_plans()
      org_board = ai_optimized_board_fixture(ctx.user)
      into_org_workspace!(ctx.user, org_board)
      org_cols = columns(org_board)

      split = delivery_target_fixture(ctx.user, %{name: "Split"})
      org_goal = goal_on_target(org_cols["Doing"], split)
      free_goal = goal_on_target(ctx.cols["Doing"], split)
      task_fixture(org_cols["Doing"], %{parent_id: org_goal.id})
      task_fixture(ctx.cols["Doing"], %{parent_id: free_goal.id})

      free_only = delivery_target_fixture(ctx.user, %{name: "Free only"})
      goal_on_target(ctx.cols["Doing"], free_only)

      assert %{"data" => %{"targets" => targets}} =
               ctx.phone |> api_get("/api/me/targets") |> json_response(200)

      # The free board's goals count as the paid one's do.
      assert targets |> Enum.map(& &1["name"]) |> Enum.sort() == ["Free only", "Split"]
      row = Enum.find(targets, &(&1["name"] == "Split"))
      assert %{"goal_count" => 2, "completed" => 0, "total" => 2} = row

      assert %{"data" => %{"goals" => goals, "target" => %{"goal_count" => 2}}} =
               ctx.phone |> api_get("/api/me/targets/#{split.id}") |> json_response(200)

      assert goals |> Enum.map(& &1["id"]) |> Enum.sort() ==
               Enum.sort([org_goal.id, free_goal.id])
    end

    test "is sent private, no-store", ctx do
      conn = api_get(ctx.phone, "/api/me/targets")

      assert conn.status == 200
      assert get_resp_header(conn, "cache-control") == ["private, no-store"]
    end

    test "refuses an agent API token and no token", ctx do
      {:ok, {_api_token, agent_token}} =
        ApiTokens.create_api_token(ctx.user, ctx.board, %{"name" => "Agent"})

      for path <- ["/api/me/targets", "/api/me/targets/1"] do
        assert agent_token |> api_get(path) |> json_response(401)
        assert build_conn() |> get(path) |> json_response(401)
      end
    end
  end

  describe "GET /api/me/targets/:id" do
    test "target detail for the owner has structured risk when at risk", ctx do
      target = at_risk_target!(ctx)
      goal = goal_on_target(ctx.cols["Doing"], target)
      stuck_agent_task!(ctx.cols["Doing"], goal)
      healthy = goal_on_target(ctx.cols["Backlog"], target)

      assert %{"data" => data} =
               ctx.phone |> api_get("/api/me/targets/#{target.id}") |> json_response(200)

      assert %{
               "target" => %{
                 "id" => id,
                 "status" => "at_risk",
                 "owner" => true,
                 "goal_count" => 2,
                 "completed" => 0,
                 "total" => 1
               },
               "goals" => goals,
               "risk" => %{"slipped" => nil, "stalled" => [stalled]}
             } = data

      assert id == target.id
      assert goals |> Enum.map(& &1["id"]) |> Enum.sort() == Enum.sort([goal.id, healthy.id])

      assert stalled == %{
               "id" => goal.id,
               "identifier" => goal.identifier,
               "title" => goal.title,
               "agents" => [%{"name" => "Stalled", "reasons" => ["stuck"]}]
             }
    end

    test "answers 200 to a read-only viewer", ctx do
      owner = user_fixture()
      target = delivery_target_fixture(owner, %{name: "Shared"})
      shared_goal = goal_on_target(shared_column(owner, ctx.user), target)
      own_board_goal = goal_on_target(ctx.cols["Backlog"], target)

      assert %{"data" => %{"target" => row, "goals" => goals}} =
               ctx.phone |> api_get("/api/me/targets/#{target.id}") |> json_response(200)

      assert %{"name" => "Shared", "owner" => false, "can_open" => true, "goal_count" => 2} =
               row

      assert goals |> Enum.map(& &1["id"]) |> Enum.sort() ==
               Enum.sort([shared_goal.id, own_board_goal.id])

      # Ownership moves away: the former owner still reaches every member goal,
      # so the detail stays open, read-only.
      mine = delivery_target_fixture(ctx.user)
      goal_on_target(ctx.cols["Backlog"], mine)

      from(t in DeliveryTarget, where: t.id == ^mine.id)
      |> Repo.update_all(set: [owner_id: owner.id])

      assert %{"data" => %{"target" => %{"owner" => false, "can_open" => true}}} =
               ctx.phone |> api_get("/api/me/targets/#{mine.id}") |> json_response(200)
    end

    test "answers 404, never 403, without every member goal's board", ctx do
      owner = user_fixture()

      partial = delivery_target_fixture(owner)
      goal_on_target(shared_column(owner, ctx.user), partial)
      goal_on_target(unshared_column(owner), partial)

      # An archived member goal on a board the person lacks still counts.
      archived = delivery_target_fixture(owner)
      goal_on_target(ctx.cols["Backlog"], archived)
      {:ok, _} = owner |> unshared_column() |> goal_on_target(archived) |> Tasks.archive_task()

      no_goals = delivery_target_fixture(owner)

      for target <- [partial, archived, no_goals] do
        assert ctx.phone |> api_get("/api/me/targets/#{target.id}") |> json_response(404) ==
                 @not_found
      end

      for id <- ["0", "abc", "99999999999999999999"] do
        assert ctx.phone |> api_get("/api/me/targets/#{id}") |> json_response(404) == @not_found
      end
    end

    test "a viewer without the plan is served, the app being open to every plan", ctx do
      owner = user_fixture()
      target = delivery_target_fixture(owner)
      goal_on_target(shared_column(owner, ctx.user), target)
      enforce_plans()

      assert ctx.phone |> api_get("/api/me/targets/#{target.id}") |> json_response(200)
    end

    test "an on-track target has no risk", ctx do
      target = delivery_target_fixture(ctx.user, %{target_date: Date.add(today(), 365)})
      goal = goal_on_target(ctx.cols["Doing"], target)
      stuck_agent_task!(ctx.cols["Doing"], goal)

      assert %{"data" => %{"target" => %{"status" => "on_track"}, "risk" => nil}} =
               ctx.phone |> api_get("/api/me/targets/#{target.id}") |> json_response(200)
    end

    test "a missed target has no risk", ctx do
      target = delivery_target_fixture(ctx.user, %{target_date: Date.add(today(), -5)})
      goal = goal_on_target(ctx.cols["Doing"], target)
      stuck_agent_task!(ctx.cols["Doing"], goal)

      assert %{"data" => %{"target" => %{"status" => "missed"}, "risk" => nil}} =
               ctx.phone |> api_get("/api/me/targets/#{target.id}") |> json_response(200)
    end

    test "an owned target with no member goals answers with no goals and no risk", ctx do
      target = delivery_target_fixture(ctx.user)

      assert %{
               "data" => %{
                 "target" => %{"goal_count" => 0, "completed" => 0, "total" => 0},
                 "goals" => [],
                 "risk" => nil
               }
             } = ctx.phone |> api_get("/api/me/targets/#{target.id}") |> json_response(200)
    end

    test "a live target carries a null archived_at and an archived one its time", ctx do
      target = delivery_target_fixture(ctx.user)
      path = "/api/me/targets/#{target.id}"

      assert %{"data" => %{"target" => %{"archived_at" => nil}}} =
               ctx.phone |> api_get(path) |> json_response(200)

      archived_at = DateTime.utc_now()
      target |> Ecto.Changeset.change(archived_at: archived_at) |> Repo.update!()

      assert %{"data" => %{"target" => %{"archived_at" => stamp, "owner" => true}}} =
               ctx.phone |> api_get(path) |> json_response(200)

      assert {:ok, ^archived_at, 0} = DateTime.from_iso8601(stamp)
    end

    test "a free person is served the target, and a missing one is 404", ctx do
      enforce_plans()
      target = delivery_target_fixture(ctx.user)

      assert ctx.phone |> api_get("/api/me/targets/#{target.id}") |> json_response(200)
      assert ctx.phone |> api_get("/api/me/targets/0") |> json_response(404) == @not_found
    end

    test "is sent private, no-store", ctx do
      target = delivery_target_fixture(ctx.user)
      conn = api_get(ctx.phone, "/api/me/targets/#{target.id}")

      assert conn.status == 200
      assert get_resp_header(conn, "cache-control") == ["private, no-store"]

      conn = api_get(ctx.phone, "/api/me/targets/0")
      assert conn.status == 404
      assert get_resp_header(conn, "cache-control") == ["private, no-store"]
    end
  end

  describe "telemetry" do
    test "emits status viewed with surface and via", ctx do
      attach_telemetry([[:kanban, :status, :viewed]])
      target = delivery_target_fixture(ctx.user)

      ctx.phone |> api_get("/api/me/targets") |> json_response(200)

      assert_receive {:telemetry_event, [:kanban, :status, :viewed], %{count: 1},
                      %{surface: :targets, via: :ios} = metadata}

      assert Map.keys(metadata) |> Enum.sort() == [:surface, :via]

      ctx.phone |> api_get("/api/me/targets/#{target.id}") |> json_response(200)

      assert_receive {:telemetry_event, [:kanban, :status, :viewed], %{count: 1},
                      %{surface: :target, via: :ios}}

      # A refused read emits nothing.
      theirs = delivery_target_fixture(user_fixture())
      ctx.phone |> api_get("/api/me/targets/#{theirs.id}") |> json_response(404)
      ctx.phone |> api_get("/api/me/targets/abc") |> json_response(404)

      refute_receive {:telemetry_event, [:kanban, :status, :viewed], _, _}
    end
  end

  describe "contract" do
    test "matches the documented schemas", ctx do
      target = at_risk_target!(ctx)
      goal = goal_on_target(ctx.cols["Doing"], target)
      stuck_agent_task!(ctx.cols["Doing"], goal)

      spec = KanbanWeb.API.OpenApiSpec.path() |> File.read!() |> Jason.decode!()

      list = ctx.phone |> api_get("/api/me/targets") |> json_response(200)
      assert_schema(spec, list, "MeTargetListResponse")
      assert_schema(spec, list["data"], "MeTargetList")
      assert [row] = list["data"]["targets"]
      assert_schema(spec, row, "MeTarget")

      detail = ctx.phone |> api_get("/api/me/targets/#{target.id}") |> json_response(200)
      assert_schema(spec, detail, "MeTargetDetailResponse")
      assert_schema(spec, detail["data"], "MeTargetDetail")
      assert_schema(spec, detail["data"]["target"], "MeTarget")

      for goal_row <- detail["data"]["goals"] do
        assert_schema(spec, goal_row, "MeGoal")
        assert_schema(spec, goal_row["board"], "MeGoalBoard")
        assert_schema(spec, goal_row["counts"], "MeAgentGoalCounts")
      end

      risk = detail["data"]["risk"]
      assert_schema(spec, risk, "MeTargetRisk")
      assert [stalled] = risk["stalled"]
      assert_schema(spec, stalled, "MeTargetStalledGoal")

      for agent <- stalled["agents"] do
        assert_schema(spec, agent, "MeTargetStalledAgent")
        assert agent["reasons"] |> Enum.all?(&(&1 in ~w(stuck dormant)))
      end
    end

    test "docs/api/me_targets.md examples show exactly the schema keys" do
      spec = KanbanWeb.API.OpenApiSpec.path() |> File.read!() |> Jason.decode!()

      assert [%{"data" => %{"targets" => [row | _]}}, %{"data" => detail}] =
               doc_examples("docs/api/me_targets.md")

      examples = [
        {row, "MeTarget"},
        {hd(row["depends_on"]), "MeTargetDependency"},
        {detail["target"], "MeTarget"},
        {detail["risk"], "MeTargetRisk"},
        {detail["risk"]["waiting_on"], "MeTargetWaitingOn"}
      ]

      mismatched =
        Enum.reject(examples, fn {example, schema} ->
          schema_keys =
            spec |> get_in(["components", "schemas", schema, "properties"]) |> Map.keys()

          MapSet.new(Map.keys(example)) == MapSet.new(schema_keys)
        end)

      assert mismatched == []
    end
  end

  # The doc's multi-line JSON examples, in order.
  defp doc_examples(path) do
    ~r/```json\n(.+?)\n```/s
    |> Regex.scan(File.read!(path), capture: :all_but_first)
    |> Enum.map(fn [body] -> Jason.decode!(body) end)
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

  describe "estimated_completion_date (W2984)" do
    test "targets carry the stored forecast estimate", ctx do
      target = target_with_history!(ctx, %{target_date: Date.add(today(), 300)})
      p50 = Date.add(today(), 150)
      target_forecast_fixture(target, p50)

      assert estimates(ctx.phone, target) == {Date.to_iso8601(p50), Date.to_iso8601(p50)}
    end

    test "a target with no stored forecast returns the lead-time estimate", ctx do
      target = target_with_history!(ctx, %{target_date: Date.add(today(), 300)})

      assert {estimate, estimate} = estimates(ctx.phone, target)
      assert %Date{} = date = Date.from_iso8601!(estimate)
      assert Date.compare(date, today()) != :lt
      assert Date.compare(date, Date.add(today(), 5)) != :gt

      # A stale stored row (p50 before yesterday, UTC) falls back to the same
      # lead-time estimate rather than showing its old date.
      target_forecast_fixture(target, Date.add(today(), -10))
      assert estimates(ctx.phone, target) == {estimate, estimate}
    end

    test "a target with no throughput yet has a null estimate", ctx do
      target = delivery_target_fixture(ctx.user, %{target_date: Date.add(today(), 300)})
      goal = goal_on_target(ctx.cols["Doing"], target)
      task_fixture(ctx.cols["Doing"], %{parent_id: goal.id})

      assert estimates(ctx.phone, target) == {nil, nil}
    end

    test "the slipped risk reason names the same date as estimated_completion_date", ctx do
      target = target_with_history!(ctx, %{target_date: Date.add(today(), 20)})
      backdate_target!(target, 80)
      p50 = Date.add(today(), 40)
      target_forecast_fixture(target, p50)

      assert %{"data" => %{"target" => row, "risk" => %{"slipped" => slipped}}} =
               ctx.phone |> api_get("/api/me/targets/#{target.id}") |> json_response(200)

      assert row["status"] == "at_risk"
      assert row["estimated_completion_date"] == Date.to_iso8601(p50)
      assert slipped["estimate"] == row["estimated_completion_date"]
      assert slipped["target_date"] == Date.to_iso8601(target.target_date)
    end
  end

  describe "dependencies (W3165)" do
    # An at-risk target with a stalled goal, so its detail has a risk, waiting
    # on `predecessor`, which has work left so the estimate waits on it.
    defp waiting_target!(ctx, predecessor, predecessor_column) do
      target = at_risk_target!(ctx)
      goal = goal_on_target(ctx.cols["Doing"], target)
      stuck_agent_task!(ctx.cols["Doing"], goal)

      pred_goal = goal_on_target(predecessor_column, predecessor)
      task_fixture(predecessor_column, %{parent_id: pred_goal.id})
      target_dependency_fixture(target, predecessor)
      target
    end

    defp list_row(token, target) do
      %{"data" => %{"targets" => rows}} =
        token |> api_get("/api/me/targets") |> json_response(200)

      Enum.find(rows, &(&1["id"] == target.id))
    end

    defp detail(token, target) do
      %{"data" => data} = token |> api_get("/api/me/targets/#{target.id}") |> json_response(200)
      data
    end

    test "GET /api/me/targets returns depends_on and waiting_on for a user with no flag gates",
         ctx do
      predecessor =
        delivery_target_fixture(ctx.user, %{name: "Platform", target_date: Date.add(today(), 10)})

      target = waiting_target!(ctx, predecessor, ctx.cols["Backlog"])

      row = list_row(ctx.phone, target)

      assert %{
               "depends_on" => [
                 %{
                   "id" => id,
                   "name" => "Platform",
                   "status" => status,
                   "estimated_completion_date" => estimate
                 }
               ],
               "hidden_dependency_count" => 0
             } = row

      assert id == predecessor.id
      assert status in @statuses

      # A predecessor that is also a row shows the values of its own row.
      own = list_row(ctx.phone, predecessor)
      assert status == own["status"]
      assert estimate == own["estimated_completion_date"]
      assert %{"depends_on" => [], "hidden_dependency_count" => 0} = own

      assert %{
               "target" => %{"depends_on" => [%{"id" => ^id}], "hidden_dependency_count" => 0},
               "risk" => %{"waiting_on" => %{"target_id" => ^id, "name" => "Platform"}}
             } = detail(ctx.phone, target)
    end

    test "A predecessor the viewer cannot see stays hidden on the target page and in the API",
         ctx do
      other = user_fixture()
      predecessor = delivery_target_fixture(other, %{name: "Secret predecessor"})
      target = waiting_target!(ctx, predecessor, unshared_column(other))

      list = ctx.phone |> api_get("/api/me/targets")
      show = ctx.phone |> api_get("/api/me/targets/#{target.id}")
      page = build_conn() |> log_in_user(ctx.user) |> get(~p"/targets/#{target}")

      for body <- [list.resp_body, show.resp_body, html_response(page, 200)] do
        refute body =~ "Secret predecessor"
      end

      assert page.resp_body =~ "data-hidden-predecessors"

      assert %{"depends_on" => [], "hidden_dependency_count" => 1} = list_row(ctx.phone, target)

      assert %{"target" => %{"depends_on" => [], "hidden_dependency_count" => 1}} =
               detail(ctx.phone, target)
    end

    test "losing access to the predecessor's board hides it on the next call", ctx do
      other = user_fixture()
      predecessor = delivery_target_fixture(other, %{name: "Shared predecessor"})
      board = ai_optimized_board_fixture(other)
      {:ok, _} = Boards.add_user_to_board(board, ctx.user, :read_only, other)
      target = waiting_target!(ctx, predecessor, columns(board)["Backlog"])

      assert %{"depends_on" => [%{"name" => "Shared predecessor"}]} =
               list_row(ctx.phone, target)

      {:ok, _} = Boards.remove_user_from_board(board, ctx.user, other)

      assert %{"depends_on" => [], "hidden_dependency_count" => 1} = list_row(ctx.phone, target)
      refute (ctx.phone |> api_get("/api/me/targets/#{target.id}")).resp_body =~ "Shared"
    end

    test "GET /api/me/targets/:id returns risk.waiting_on", ctx do
      predecessor = delivery_target_fixture(ctx.user, %{name: "Platform"})
      target = waiting_target!(ctx, predecessor, ctx.cols["Backlog"])

      assert %{"risk" => %{"waiting_on" => waiting_on}} = detail(ctx.phone, target)
      assert %{"target_id" => id, "name" => "Platform", "estimate" => _} = waiting_on
      assert id == predecessor.id
    end

    test "waiting_on has null id and name for an invisible predecessor", ctx do
      other = user_fixture()
      predecessor = delivery_target_fixture(other, %{name: "Secret predecessor"})
      target = waiting_target!(ctx, predecessor, unshared_column(other))

      assert %{"risk" => %{"waiting_on" => waiting_on}} = detail(ctx.phone, target)
      assert %{"target_id" => nil, "name" => nil} = waiting_on
      assert Map.has_key?(waiting_on, "estimate")
    end

    test "a target that waits on nothing has the fields empty", ctx do
      target = at_risk_target!(ctx)
      stuck_agent_task!(ctx.cols["Doing"], goal_on_target(ctx.cols["Doing"], target))

      assert %{"depends_on" => [], "hidden_dependency_count" => 0} = list_row(ctx.phone, target)

      assert %{
               "target" => %{"depends_on" => [], "hidden_dependency_count" => 0},
               "risk" => %{"waiting_on" => nil}
             } = detail(ctx.phone, target)
    end

    test "responses validate against the OpenAPI schema", ctx do
      predecessor = delivery_target_fixture(ctx.user, %{name: "Platform"})
      target = waiting_target!(ctx, predecessor, ctx.cols["Backlog"])
      spec = KanbanWeb.API.OpenApiSpec.path() |> File.read!() |> Jason.decode!()

      row = list_row(ctx.phone, target)
      assert_schema(spec, row, "MeTarget")
      assert [dependency] = row["depends_on"]
      assert_schema(spec, dependency, "MeTargetDependency")

      data = detail(ctx.phone, target)
      assert_schema(spec, data["target"], "MeTarget")
      assert_schema(spec, data["risk"], "MeTargetRisk")
      assert_schema(spec, data["risk"]["waiting_on"], "MeTargetWaitingOn")
    end

    test "the target endpoints stay read-only", ctx do
      target = delivery_target_fixture(ctx.user)

      # No write route: every other verb is unrouted and answers 404.
      for method <- [:post, :patch, :put, :delete] do
        conn =
          ctx.phone |> authed() |> dispatch(@endpoint, method, "/api/me/targets/#{target.id}")

        assert conn.status == 404
      end

      assert Repo.get!(DeliveryTarget, target.id).updated_at == target.updated_at
    end
  end
end
