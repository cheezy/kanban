defmodule KanbanWeb.API.Me.ProgramControllerTest do
  @moduledoc """
  Tests for `GET /api/me/programs` and `GET /api/me/programs/:id`
  (`KanbanWeb.API.Me.ProgramController`), W2941.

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
  import Kanban.ProgramsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.ApiTokens
  alias Kanban.Columns
  alias Kanban.Devices.Device
  alias Kanban.Programs
  alias Kanban.Programs.AppPrograms
  alias Kanban.Programs.Program
  alias Kanban.Repo
  alias Kanban.Tasks

  @plan_required %{
    "error" => "plan_required",
    "feature" => "mobile_app",
    "message" => "The Stride app is available to boards in an Organization."
  }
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

  defp join!(target, program),
    do: target |> Ecto.Changeset.change(program_id: program.id) |> Repo.update!()

  # A program with one member target and one goal on `column`.
  defp program_with_goal!(owner, column, attrs \\ %{}) do
    program = program_fixture(owner, attrs)
    target = delivery_target_fixture(owner)
    join!(target, program)
    goal_on_target(column, target)
    {program, target}
  end

  # A program with one member target with a lead-time history behind it, so
  # with no stored forecast the program and its target have a lead-time
  # estimate a few days out (W2984).
  defp program_with_history!(ctx) do
    program = program_fixture(ctx.user, %{target_date: Date.add(today(), 300)})
    target = delivery_target_fixture(ctx.user, %{target_date: Date.add(today(), 300)})
    join!(target, program)
    lead_time_history_goal_fixture(target, ctx.cols["Doing"], ctx.cols["Done"])
    {program, target}
  end

  # The list row's, the detail's and the detail's member-target row's dates.
  defp estimates(token, program) do
    %{"data" => %{"programs" => [row]}} =
      token |> api_get("/api/me/programs") |> json_response(200)

    %{"data" => %{"program" => detail, "targets" => [target_row]}} =
      token |> api_get("/api/me/programs/#{program.id}") |> json_response(200)

    {row["estimated_completion_date"], detail["estimated_completion_date"],
     target_row["estimated_completion_date"]}
  end

  defp backdate_program!(%Program{id: id}, days) do
    at = DateTime.utc_now() |> DateTime.add(-days * 86_400)
    from(p in Program, where: p.id == ^id) |> Repo.update_all(set: [inserted_at: at])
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

  describe "GET /api/me/programs" do
    test "index returns the caller's visible programs", ctx do
      mine = program_fixture(ctx.user, %{name: "Mine", target_date: Date.add(today(), 300)})
      first = delivery_target_fixture(ctx.user)
      second = delivery_target_fixture(ctx.user)
      join!(first, mine)
      join!(second, mine)
      goal = goal_on_target(ctx.cols["Doing"], first)
      completed_child!(ctx.cols["Done"], goal)
      task_fixture(ctx.cols["Doing"], %{parent_id: goal.id})
      goal_on_target(ctx.cols["Backlog"], second)

      # Someone else's program with a member goal on a board the person sees.
      {theirs, _target} =
        program_with_goal!(user_fixture(), ctx.cols["Backlog"], %{
          name: "Theirs",
          target_date: Date.add(today(), 360)
        })

      {archived, _target} = program_with_goal!(ctx.user, ctx.cols["Backlog"])
      archived |> Ecto.Changeset.change(archived_at: DateTime.utc_now()) |> Repo.update!()

      assert %{"data" => %{"programs" => [row, other]}} =
               ctx.phone |> api_get("/api/me/programs") |> json_response(200)

      assert row == %{
               "id" => mine.id,
               "name" => "Mine",
               "status" => row["status"],
               "target_date" => Date.to_iso8601(mine.target_date),
               "estimated_completion_date" => row["estimated_completion_date"],
               "target_count" => 2,
               "completed" => 1,
               "total" => 2,
               "archived_at" => nil,
               "owner" => true
             }

      assert row["status"] in @statuses

      assert %{"id" => id, "target_count" => 1, "completed" => 0, "total" => 0, "owner" => false} =
               other

      assert id == theirs.id
    end

    test "a program's status is the web's, as an enum", ctx do
      {program, target} =
        program_with_goal!(ctx.user, ctx.cols["Doing"], %{target_date: Date.add(today(), -5)})

      [goal] = Kanban.Targets.list_member_goals(ctx.scope, target)
      task_fixture(ctx.cols["Doing"], %{parent_id: goal.id})
      backdate_program!(program, 30)

      assert %{"data" => %{"programs" => [%{"status" => "missed"}]}} =
               ctx.phone |> api_get("/api/me/programs") |> json_response(200)

      [web] = Programs.list_programs_with_status(ctx.scope)
      assert web.status == :missed
    end

    test "an empty list is an empty programs array", ctx do
      # A program with no member target the person can see is not listed.
      program_fixture(ctx.user)

      assert ctx.phone |> api_get("/api/me/programs") |> json_response(200) ==
               %{"data" => %{"programs" => []}}
    end

    test "a device with no time zone uses UTC", ctx do
      # A zone that is on another calendar day than UTC right now, so the
      # same program is missed in one and still due in the other.
      {target_date, far_zone} =
        if DateTime.utc_now().hour >= 12,
          do: {today(), "Etc/GMT-14"},
          else: {Date.add(today(), -1), "Etc/GMT+12"}

      {program, target} =
        program_with_goal!(ctx.user, ctx.cols["Doing"], %{target_date: target_date})

      backdate_program!(program, 30)
      [goal] = Kanban.Targets.list_member_goals(ctx.scope, target)
      task_fixture(ctx.cols["Doing"], %{parent_id: goal.id})

      set_time_zone!(ctx.device, nil)

      assert %{"data" => %{"programs" => [%{"status" => status}]}} =
               ctx.phone |> api_get("/api/me/programs") |> json_response(200)

      [utc] = AppPrograms.list(ctx.scope, timezone: "Etc/UTC")
      [far] = AppPrograms.list(ctx.scope, timezone: far_zone)

      assert status == Atom.to_string(utc.status)
      assert utc.status != far.status

      # The device's own zone is used once it has one.
      set_time_zone!(ctx.device, far_zone)

      assert %{"data" => %{"programs" => [%{"status" => far_status}]}} =
               ctx.phone |> api_get("/api/me/programs") |> json_response(200)

      assert far_status == Atom.to_string(far.status)
    end

    test "member targets on boards outside the plan are left out", ctx do
      enforce_plans()
      org_board = ai_optimized_board_fixture(ctx.user)
      into_org_workspace!(ctx.user, org_board)
      org_cols = columns(org_board)

      split = program_fixture(ctx.user, %{name: "Split"})
      paid = delivery_target_fixture(ctx.user, %{target_date: Date.add(today(), 10)})
      free = delivery_target_fixture(ctx.user, %{target_date: Date.add(today(), 20)})
      join!(paid, split)
      join!(free, split)
      paid_goal = goal_on_target(org_cols["Doing"], paid)
      free_goal = goal_on_target(ctx.cols["Doing"], free)
      task_fixture(org_cols["Doing"], %{parent_id: paid_goal.id})
      task_fixture(ctx.cols["Doing"], %{parent_id: free_goal.id})

      {_free_only, _target} = program_with_goal!(ctx.user, ctx.cols["Doing"])

      assert %{"data" => %{"programs" => [row]}} =
               ctx.phone |> api_get("/api/me/programs") |> json_response(200)

      # The target count leaves the free board out; the task counts stay the web's.
      assert %{"name" => "Split", "target_count" => 1, "completed" => 0, "total" => 2} = row

      assert %{
               "data" => %{
                 "program" => %{"target_count" => 1, "total" => 2},
                 "targets" => [%{"id" => target_id, "goal_count" => 1}]
               }
             } = ctx.phone |> api_get("/api/me/programs/#{split.id}") |> json_response(200)

      assert target_id == paid.id
    end

    test "is sent private, no-store", ctx do
      conn = api_get(ctx.phone, "/api/me/programs")

      assert conn.status == 200
      assert get_resp_header(conn, "cache-control") == ["private, no-store"]
    end

    test "refuses an agent API token and no token", ctx do
      {:ok, {_api_token, agent_token}} =
        ApiTokens.create_api_token(ctx.user, ctx.board, %{"name" => "Agent"})

      for path <- ["/api/me/programs", "/api/me/programs/1"] do
        assert agent_token |> api_get(path) |> json_response(401)
        assert build_conn() |> get(path) |> json_response(401)
      end
    end

    test "other verbs are not routed" do
      for verb <- ~w(POST PATCH PUT DELETE), path <- ["/api/me/programs", "/api/me/programs/1"] do
        assert Phoenix.Router.route_info(KanbanWeb.Router, verb, path, "www.example.com") ==
                 :error
      end
    end
  end

  describe "GET /api/me/programs/:id" do
    test "program detail for the owner has its member-target rows", ctx do
      program = program_fixture(ctx.user, %{name: "Launch"})
      mine = delivery_target_fixture(ctx.user, %{target_date: Date.add(today(), 100)})
      theirs = delivery_target_fixture(user_fixture(), %{target_date: Date.add(today(), 200)})
      join!(mine, program)
      join!(theirs, program)
      goal = goal_on_target(ctx.cols["Doing"], mine)
      completed_child!(ctx.cols["Done"], goal)
      goal_on_target(ctx.cols["Backlog"], theirs)

      assert %{"data" => %{"program" => row, "targets" => [first, second]}} =
               ctx.phone |> api_get("/api/me/programs/#{program.id}") |> json_response(200)

      assert %{
               "name" => "Launch",
               "target_count" => 2,
               "completed" => 1,
               "total" => 1,
               "owner" => true
             } = row

      assert row["id"] == program.id

      assert %{"id" => mine_id, "goal_count" => 1, "completed" => 1, "owner" => true} = first
      assert %{"id" => theirs_id, "goal_count" => 1, "owner" => false} = second
      assert {mine_id, theirs_id} == {mine.id, theirs.id}
      assert first["status"] in @statuses
    end

    test "show returns 404 for a program the caller does not own", ctx do
      other = user_fixture()
      {theirs, _target} = program_with_goal!(other, ctx.cols["Backlog"])

      # Listed, since its member goal is on a board the person sees, but not theirs to open.
      assert %{"data" => %{"programs" => [%{"owner" => false}]}} =
               ctx.phone |> api_get("/api/me/programs") |> json_response(200)

      assert ctx.phone |> api_get("/api/me/programs/#{theirs.id}") |> json_response(404) ==
               @not_found

      mine = program_fixture(ctx.user)
      ctx.phone |> api_get("/api/me/programs/#{mine.id}") |> json_response(200)

      # Ownership moves away: the detail turns 404.
      from(p in Program, where: p.id == ^mine.id) |> Repo.update_all(set: [owner_id: other.id])

      assert ctx.phone |> api_get("/api/me/programs/#{mine.id}") |> json_response(404) ==
               @not_found

      for id <- ["0", "abc", "99999999999999999999"] do
        assert ctx.phone |> api_get("/api/me/programs/#{id}") |> json_response(404) == @not_found
      end
    end

    test "an archived program the person owns is answered", ctx do
      {program, _target} = program_with_goal!(ctx.user, ctx.cols["Doing"])
      archived_at = DateTime.utc_now()
      program |> Ecto.Changeset.change(archived_at: archived_at) |> Repo.update!()

      assert %{
               "data" => %{
                 "program" => %{"target_count" => 1, "archived_at" => stamp},
                 "targets" => [%{"archived_at" => nil}]
               }
             } =
               ctx.phone |> api_get("/api/me/programs/#{program.id}") |> json_response(200)

      assert {:ok, ^archived_at, 0} = DateTime.from_iso8601(stamp)
    end

    test "is sent private, no-store", ctx do
      program = program_fixture(ctx.user)
      conn = api_get(ctx.phone, "/api/me/programs/#{program.id}")

      assert conn.status == 200
      assert get_resp_header(conn, "cache-control") == ["private, no-store"]

      conn = api_get(ctx.phone, "/api/me/programs/0")
      assert conn.status == 404
      assert get_resp_header(conn, "cache-control") == ["private, no-store"]
    end
  end

  describe "plans" do
    test "both routes refuse without the plan", ctx do
      enforce_plans()
      program = program_fixture(ctx.user)

      for path <- ["/api/me/programs", "/api/me/programs/#{program.id}", "/api/me/programs/0"] do
        assert ctx.phone |> api_get(path) |> json_response(403) == @plan_required
      end
    end
  end

  describe "telemetry" do
    test "a 200 emits [:kanban, :status, :viewed] with surface :programs or :program", ctx do
      attach_telemetry([[:kanban, :status, :viewed]])
      program = program_fixture(ctx.user)

      ctx.phone |> api_get("/api/me/programs") |> json_response(200)

      assert_receive {:telemetry_event, [:kanban, :status, :viewed], %{count: 1},
                      %{surface: :programs, via: :ios} = metadata}

      assert Map.keys(metadata) |> Enum.sort() == [:surface, :via]

      ctx.phone |> api_get("/api/me/programs/#{program.id}") |> json_response(200)

      assert_receive {:telemetry_event, [:kanban, :status, :viewed], %{count: 1},
                      %{surface: :program, via: :ios}}

      # A refused read emits nothing.
      theirs = program_fixture(user_fixture())
      ctx.phone |> api_get("/api/me/programs/#{theirs.id}") |> json_response(404)
      ctx.phone |> api_get("/api/me/programs/abc") |> json_response(404)

      refute_receive {:telemetry_event, [:kanban, :status, :viewed], _, _}
    end
  end

  describe "contract" do
    test "matches the documented schemas", ctx do
      {program, _target} = program_with_goal!(ctx.user, ctx.cols["Doing"])

      spec = KanbanWeb.API.OpenApiSpec.path() |> File.read!() |> Jason.decode!()

      list = ctx.phone |> api_get("/api/me/programs") |> json_response(200)
      assert_schema(spec, list, "MeProgramListResponse")
      assert_schema(spec, list["data"], "MeProgramList")
      assert [row] = list["data"]["programs"]
      assert_schema(spec, row, "MeProgram")

      detail = ctx.phone |> api_get("/api/me/programs/#{program.id}") |> json_response(200)
      assert_schema(spec, detail, "MeProgramDetailResponse")
      assert_schema(spec, detail["data"], "MeProgramDetail")
      assert_schema(spec, detail["data"]["program"], "MeProgram")
      assert [target_row] = detail["data"]["targets"]

      assert_schema(spec, target_row, "MeTarget",
        without: ["can_open", "depends_on", "hidden_dependency_count"]
      )
    end

    test "docs/api/me_programs.md shows exactly the rendered keys", ctx do
      {program, _target} = program_with_goal!(ctx.user, ctx.cols["Doing"])
      list = ctx.phone |> api_get("/api/me/programs") |> json_response(200)
      detail = ctx.phone |> api_get("/api/me/programs/#{program.id}") |> json_response(200)

      assert [list_example, detail_example] = doc_examples("docs/api/me_programs.md")

      assert key_shape(list_example) == key_shape(list)
      assert key_shape(detail_example) == key_shape(detail)
    end
  end

  # The doc's multi-line JSON examples, in order.
  defp doc_examples(path) do
    ~r/```json\n(.+?)\n```/s
    |> Regex.scan(File.read!(path), capture: :all_but_first)
    |> Enum.map(fn [body] -> Jason.decode!(body) end)
  end

  # Every key path in a decoded JSON value; a list contributes its first item's.
  defp key_shape(map) when is_map(map) do
    map |> Enum.map(fn {key, value} -> {key, key_shape(value)} end) |> Map.new()
  end

  defp key_shape([first | _]), do: [key_shape(first)]
  defp key_shape(_value), do: :leaf

  # `without` names optional keys the value leaves out: a member-target row has
  # no `can_open`, which only the target reads carry (W2975).
  defp assert_schema(spec, value, schema, opts \\ []) do
    properties =
      spec
      |> get_in(["components", "schemas", schema, "properties"])
      |> Map.drop(Keyword.get(opts, :without, []))

    assert value |> Map.keys() |> MapSet.new() == properties |> Map.keys() |> MapSet.new(),
           "#{schema} does not match the rendered keys"

    for {key, rendered} <- value do
      assert type_allowed?(rendered, properties[key]),
             "#{schema}.#{key} is #{inspect(rendered)}, not #{inspect(properties[key])}"
    end
  end

  # A property with a $ref is checked by its own schema.
  defp type_allowed?(_value, %{"$ref" => _}), do: true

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
    test "programs carry the stored forecast estimate", ctx do
      {program, target} = program_with_history!(ctx)
      p50 = Date.add(today(), 150)
      target_p50 = Date.add(today(), 120)
      program_forecast_fixture(program, p50)
      target_forecast_fixture(target, target_p50)

      assert estimates(ctx.phone, program) ==
               {Date.to_iso8601(p50), Date.to_iso8601(p50), Date.to_iso8601(target_p50)}
    end

    test "a program with no stored forecast returns the lead-time estimate", ctx do
      {program, _target} = program_with_history!(ctx)

      assert {estimate, estimate, target_estimate} = estimates(ctx.phone, program)

      for value <- [estimate, target_estimate] do
        date = Date.from_iso8601!(value)
        assert Date.compare(date, today()) != :lt
        assert Date.compare(date, Date.add(today(), 5)) != :gt
      end

      # A stale stored row (p50 before yesterday, UTC) falls back as well.
      program_forecast_fixture(program, Date.add(today(), -10))
      assert estimates(ctx.phone, program) == {estimate, estimate, target_estimate}
    end
  end
end
