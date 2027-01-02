defmodule KanbanWeb.API.OpenApiContractTest do
  @moduledoc """
  Keeps `priv/openapi/stride-api.json` honest (W2225).

  The router is the source of truth: every `/api` route and verb, and every
  route behind the `:oauth` pipeline (`POST /oauth/token` and
  `POST /oauth/revoke`, W2746), must be documented, nothing may be documented
  that is not routed, every route behind the authenticated `:api` pipeline
  must require `bearerAuth` while `:api_public` and `:oauth` routes declare
  none, every route behind the `:device_api` pipeline (`/api/me/*`, W2747)
  must require exactly `deviceAuth` and nothing else, and the schemas must
  carry exactly the keys `KanbanWeb.API.TaskJSON` and
  `KanbanWeb.API.Me.MeJSON` render. The browser-scoped `/oauth/authorize` page is not part of the API.

  When this test fails after you added a route, add the operation to the spec
  — see docs/api/get_openapi_json.md, "Adding a new /api route".
  """
  use KanbanWeb.ConnCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.User
  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.Report
  alias Kanban.AgentActivity.UserWait
  alias Kanban.ApiTokens
  alias Kanban.Devices.AttestationChallenges
  alias Kanban.Devices.Device
  alias Kanban.Devices.Nonces
  alias Kanban.Push.GoalProgressFollower
  alias Kanban.Reviews.ApprovalChallenge
  alias Kanban.Reviews.DiffHighlighter
  alias Kanban.Reviews.MobileLimits
  alias Kanban.Reviews.MobileReview
  alias Kanban.Tasks.Task
  alias KanbanWeb.API.Agent.EndpointDocs
  alias KanbanWeb.API.Me
  alias KanbanWeb.API.Me.AgentJSON
  alias KanbanWeb.API.Me.BoardJSON
  alias KanbanWeb.API.Me.DecisionJSON
  alias KanbanWeb.API.Me.DeviceJSON
  alias KanbanWeb.API.Me.FallbackController
  alias KanbanWeb.API.Me.GoalJSON
  alias KanbanWeb.API.Me.Idempotent
  alias KanbanWeb.API.Me.MeJSON
  alias KanbanWeb.API.Me.NotificationSettingsController
  alias KanbanWeb.API.Me.NotificationSettingsJSON
  alias KanbanWeb.API.Me.ProgramJSON
  alias KanbanWeb.API.Me.ReviewJSON
  alias KanbanWeb.API.Me.TargetJSON
  alias KanbanWeb.API.OpenApiSpec
  alias KanbanWeb.API.TaskErrors
  alias KanbanWeb.API.TaskJSON
  alias KanbanWeb.Plugs.AttestationBody

  @http_methods ~w(get put post delete patch head options trace)
  @spec_file "priv/openapi/stride-api.json"

  # Keys a schema lists but does not require. MeTarget's can_open (W2975) is on
  # every row of both target reads, but a program's member-target rows leave it out;
  # likewise depends_on and hidden_dependency_count (W3165). Every agent has idle_until
  # and the body idle_hours (W3365), but a roster an older app saved has neither. The
  # same goes for the live fields of an agent and of its current tasks (W3440).
  # A task's attachments and who added one (W3445) are in every answer, but a
  # task an older app saved has neither, and app version 1.0 knows neither.
  # Which check a device passed, and when (W3449), are in every answer too, but
  # app version 1.0 knows neither.
  # Nor does it know the tablet limits of GET /api/me and a review's device_limits
  # (W3451), which every answer has too.
  @optional_keys %{
    "MeLimits" => ["tablet_max_files", "tablet_max_lines"],
    "ReviewDetail" => ["device_limits"],
    "UserDevice" => ["attestation_kind", "attestation_checked_at"],
    "MeTaskDetail" => ["attachments"],
    "ReviewTask" => ["attachments"],
    "MeTaskAttachment" => ["uploaded_by_name"],
    "MeTarget" => ["can_open", "depends_on", "hidden_dependency_count"],
    "MeAgent" => ["idle_until", "live_reporting", "signal"],
    "MeAgents" => ["idle_hours", "signal_minutes"],
    "MeAgentHeldTask" => [
      "board_id",
      "failed_hook",
      "id",
      "last_signal_at",
      "signal",
      "step",
      "step_started_at",
      "via",
      "waiting"
    ]
  }

  # W2231: routed only so that they can answer 405 Method Not Allowed.
  @method_not_allowed_only [{"get", "/api/mcp"}, {"delete", "/api/mcp"}]

  setup_all do
    raw = File.read!(OpenApiSpec.path())
    %{raw: raw, spec: Jason.decode!(raw)}
  end

  # Every /api route, plus the routes behind the :oauth pipeline (W2746).
  defp api_routes do
    for %{path: path, verb: verb} <- KanbanWeb.Router.__routes__(), spec_route?(verb, path) do
      {verb, path}
    end
  end

  defp spec_route?(_verb, "/api" <> _path), do: true

  defp spec_route?(verb, "/oauth/" <> _ = path),
    do: route_pipelines(Atom.to_string(verb), path) |> List.wrap() |> Enum.member?(:oauth)

  defp spec_route?(_verb, _path), do: false

  defp oauth_path?(path), do: String.starts_with?(path, "/oauth/")

  defp expected_400(path) do
    if oauth_path?(path),
      do: %{"$ref" => "#/components/responses/OAuthError"},
      else: %{"$ref" => "#/components/responses/BadRequest"}
  end

  defp to_spec_path(router_path), do: String.replace(router_path, ~r/:(\w+)/, "{\\1}")

  defp spec_operations(spec) do
    for {path, item} <- spec["paths"], {method, op} <- item, method in @http_methods do
      {method, path, op}
    end
  end

  defp resolve(spec, %{"$ref" => "#/" <> pointer}) do
    pointer
    |> String.split("/")
    |> Enum.map(&(&1 |> String.replace("~1", "/") |> String.replace("~0", "~")))
    |> Enum.reduce_while(spec, fn
      key, %{} = node when is_map_key(node, key) -> {:cont, Map.fetch!(node, key)}
      _key, _node -> {:halt, :unresolved}
    end)
  end

  defp resolve(_spec, node), do: node

  defp collect_refs(%{} = node) do
    own = if is_binary(node["$ref"]), do: [node["$ref"]], else: []
    own ++ (node |> Map.values() |> Enum.flat_map(&collect_refs/1))
  end

  defp collect_refs(list) when is_list(list), do: Enum.flat_map(list, &collect_refs/1)
  defp collect_refs(_), do: []

  defp operation_parameters(spec, path, op) do
    path_level = get_in(spec, ["paths", path, "parameters"]) || []
    Enum.map(path_level ++ (op["parameters"] || []), &resolve(spec, &1))
  end

  defp schema_keys(spec, name) do
    spec |> get_in(["components", "schemas", name, "properties"]) |> Map.keys() |> MapSet.new()
  end

  defp required_keys(spec, name) do
    optional = @optional_keys |> Map.get(name, []) |> MapSet.new()

    spec
    |> schema_keys(name)
    |> MapSet.difference(optional)
  end

  defp success_code?(code), do: code =~ ~r/^2(\d\d|XX)$/

  defp ecto_enum(field), do: Task |> Ecto.Enum.values(field) |> Enum.map(&Atom.to_string/1)

  defp json_type(value) when is_binary(value), do: "string"
  defp json_type(value) when is_map(value), do: "object"
  defp json_type(value) when is_list(value), do: "array"
  defp json_type(_value), do: "other"

  defp rendered_keys(map), do: map |> Map.keys() |> Enum.map(&to_string/1) |> MapSet.new()

  describe "document header" do
    test "declares OpenAPI 3.1.x", %{spec: spec} do
      assert spec["openapi"] =~ ~r/^3\.1\.\d+$/
    end

    test "declares a bearerAuth http security scheme", %{spec: spec} do
      assert %{"type" => "http", "scheme" => "bearer"} =
               get_in(spec, ["components", "securitySchemes", "bearerAuth"])
    end

    test "declares a deviceAuth http security scheme", %{spec: spec} do
      assert %{"type" => "http", "scheme" => "bearer", "description" => description} =
               get_in(spec, ["components", "securitySchemes", "deviceAuth"])

      assert description =~ "/api/me/*"
    end
  end

  describe "router contract" do
    test "every /api router route and verb is documented", %{spec: spec} do
      documented = MapSet.new(for {method, path, _} <- spec_operations(spec), do: {method, path})

      missing =
        for {verb, router_path} <- api_routes(),
            spec_path = to_spec_path(router_path),
            not MapSet.member?(documented, {Atom.to_string(verb), spec_path}) do
          "#{verb |> Atom.to_string() |> String.upcase()} #{spec_path} " <>
            "(router: #{router_path}) is missing from #{@spec_file}"
        end

      assert missing == [],
             "Undocumented /api routes — add an operation for each " <>
               "(see docs/api/get_openapi_json.md):\n" <> Enum.join(missing, "\n")
    end

    test "every documented operation is routed", %{spec: spec} do
      routed =
        MapSet.new(
          for {verb, path} <- api_routes(), do: {Atom.to_string(verb), to_spec_path(path)}
        )

      extra =
        for {method, path, _} <- spec_operations(spec),
            not MapSet.member?(routed, {method, path}) do
          "#{String.upcase(method)} #{path}"
        end

      assert extra == [], "Documented but not routed:\n" <> Enum.join(extra, "\n")
    end

    # :device_api routes need exactly deviceAuth, :api routes bearerAuth, and
    # :api_public and :oauth routes declare none.
    test "each route's security scheme matches its pipeline", %{spec: spec} do
      routes = api_routes()

      failures =
        for {verb, router_path} <- routes,
            failure = security_failure(spec, verb, router_path),
            do: failure

      assert failures == [], Enum.join(failures, "\n")

      # Every pipeline kind is checked, so none of them passes by being absent.
      kinds =
        MapSet.new(routes, fn {verb, path} ->
          case route_pipelines(Atom.to_string(verb), path) do
            :unresolved -> :unresolved
            pipes -> pipeline_kind(pipes)
          end
        end)

      for kind <- [:device_api, :api, :api_public, :oauth] do
        assert kind in kinds, "no route is behind the #{inspect(kind)} pipeline"
      end

      for path <- ["/oauth/token", "/oauth/revoke"] do
        assert {:post, path} in routes, "POST #{path} is not checked"
        assert get_in(spec, ["paths", path, "post", "security"]) == []
      end
    end

    test "every /api/me route requires deviceAuth and every agent route bearerAuth", %{
      spec: spec
    } do
      routes =
        for {verb, path} <- api_routes(),
            do: {verb, path, route_pipelines(Atom.to_string(verb), path)}

      me_routes = for {verb, "/api/me" <> _ = path, pipes} <- routes, do: {verb, path, pipes}

      assert me_routes != [], "expected at least one /api/me route"

      for {verb, path, pipes} <- me_routes do
        assert :device_api in pipes and :api not in pipes,
               "#{verb} #{path} must be behind :device_api, never :api"

        op = get_in(spec, ["paths", to_spec_path(path), Atom.to_string(verb)])
        assert op["security"] == [%{"deviceAuth" => []}]
      end

      for {verb, path, pipes} <- routes, is_list(pipes), :api in pipes do
        refute String.starts_with?(path, "/api/me"), "#{verb} #{path} is under :api"
        op = get_in(spec, ["paths", to_spec_path(path), Atom.to_string(verb)])
        effective = Map.get(op, "security", spec["security"])

        assert %{"bearerAuth" => []} in effective
        refute Enum.any?(effective, &Map.has_key?(&1, "deviceAuth"))
      end

      # The check above fails each way a spec could go wrong.
      device_op = %{"security" => [%{"deviceAuth" => []}]}
      assert check_security([:api_json, :device_api], device_op, spec["security"], "x") == nil

      for bad <- [
            %{},
            %{"security" => [%{"bearerAuth" => []}]},
            %{"security" => [%{"deviceAuth" => []}, %{"bearerAuth" => []}]}
          ] do
        assert check_security([:api_json, :device_api], bad, spec["security"], "x")
      end

      assert check_security([:api_json, :api], device_op, spec["security"], "x")

      assert check_security(
               [:api_json, :api],
               %{"security" => [%{"bearerAuth" => []}, %{"deviceAuth" => []}]},
               spec["security"],
               "x"
             )

      for alternative <- [%{}, %{"basicAuth" => []}] do
        op = %{"security" => [%{"bearerAuth" => []}, alternative]}
        assert check_security([:api_json, :api], op, spec["security"], "x")
        assert check_security([:api_json, :api], %{}, [%{"bearerAuth" => []}, alternative], "x")
      end
    end
  end

  defp security_failure(spec, verb, router_path) do
    method = Atom.to_string(verb)
    spec_path = to_spec_path(router_path)
    op = get_in(spec, ["paths", spec_path, method]) || %{}
    label = "#{String.upcase(method)} #{spec_path}"

    check_security(route_pipelines(method, router_path), op, spec["security"], label)
  end

  # Router-derived classification: route_info/4 exposes the pipe_through list
  # that __routes__/0 does not. The route must resolve to itself, so a
  # shadowing literal route can never be classified by its neighbour.
  defp route_pipelines(method, router_path) do
    concrete = String.replace(router_path, ~r/:\w+/, "1")

    case Phoenix.Router.route_info(KanbanWeb.Router, String.upcase(method), concrete, "localhost") do
      %{route: ^router_path, pipe_through: pipes} -> pipes
      _ -> :unresolved
    end
  end

  defp check_security(:unresolved, _op, _default, label),
    do: "#{label} did not resolve to itself via route_info"

  defp check_security(pipes, op, default_security, label) do
    case pipeline_kind(pipes) do
      :device_api ->
        device_security_failure(op, label)

      :api ->
        agent_security_failure(Map.get(op, "security", default_security) || [], label)

      :api_public ->
        unless op["security"] == [], do: "#{label} is public but does not declare security: []"

      :oauth ->
        unless op["security"] == [],
          do: "#{label} takes no bearer token but does not declare security: []"

      :unknown ->
        "classify pipeline #{inspect(pipes)} for #{label} in the contract test"
    end
  end

  # Checked in this order, so a route is classified by the first pipeline it
  # pipes through that the contract knows.
  defp pipeline_kind(pipes),
    do: Enum.find([:device_api, :api, :api_public, :oauth], :unknown, &(&1 in pipes))

  # W2747: exactly deviceAuth. Inheriting the bearerAuth default, or listing
  # bearerAuth as an alternative, would tell a client an agent token works here.
  defp device_security_failure(op, label) do
    unless op["security"] == [%{"deviceAuth" => []}],
      do: "#{label} is a person-API route but does not require exactly deviceAuth"
  end

  # Every alternative must be bearerAuth alone: an anonymous `{}`, another
  # scheme or deviceAuth beside it would tell a client that something other
  # than an agent token works here.
  defp agent_security_failure(effective, label) do
    cond do
      %{"bearerAuth" => []} not in effective ->
        "#{label} is authenticated but does not require bearerAuth"

      Enum.any?(effective, &Map.has_key?(&1, "deviceAuth")) ->
        "#{label} is an agent route but accepts deviceAuth"

      Enum.any?(effective, &(&1 != %{"bearerAuth" => []})) ->
        "#{label} is authenticated but accepts an alternative to bearerAuth"

      true ->
        nil
    end
  end

  describe "document integrity" do
    test "every $ref resolves to a defined component", %{spec: spec} do
      unresolved =
        spec
        |> collect_refs()
        |> Enum.uniq()
        |> Enum.reject(fn ref ->
          String.starts_with?(ref, "#/") and resolve(spec, %{"$ref" => ref}) != :unresolved
        end)

      assert unresolved == [], "Unresolved $refs:\n" <> Enum.join(unresolved, "\n")
    end

    test "operationIds are unique", %{spec: spec} do
      ids = for {_, _, op} <- spec_operations(spec), do: op["operationId"]

      refute nil in ids, "every operation needs an operationId"
      assert ids -- Enum.uniq(ids) == []
    end

    test "every operation has at least one 2xx response", %{spec: spec} do
      without_2xx =
        for {method, path, op} <- spec_operations(spec),
            {method, path} not in @method_not_allowed_only,
            not (op |> Map.get("responses", %{}) |> Map.keys() |> Enum.any?(&success_code?/1)) do
          "#{String.upcase(method)} #{path}"
        end

      assert without_2xx == []
    end

    # W3087: the Jira import rewrite operations document every status their
    # refusals use, since the plugin acts on each refusal by its status and
    # reason; the draft adds the size cap and the invalid draft.
    test "OpenAPI spec test covers the operation of every rewrite route", %{spec: spec} do
      read = ~w(200 401 403 404 406 409 429)

      for {method, path, codes} <- [
            {"get", "/api/import_rewrites/{id}", read},
            {"get", "/api/import_rewrites/{id}/bundle", read},
            {"get", "/api/import_rewrites/{id}/files/{file_id}", read ++ ["503"]},
            {"post", "/api/import_rewrites/{id}/draft", read ++ ~w(413 422)}
          ] do
        responses = get_in(spec, ["paths", path, method, "responses"])
        assert is_map(responses), "#{method} #{path} is not documented"
        assert codes -- Map.keys(responses) == [], "#{method} #{path} misses a status"
      end

      draft = get_in(spec, ["paths", "/api/import_rewrites/{id}/draft", "post"])

      assert draft["requestBody"]["content"]["application/json"]["schema"]["$ref"] ==
               "#/components/schemas/ImportRewriteDraftRequest"

      for reason <- ~w(rewrite_closed not_ready run_not_imported stale_bundle stale_note) do
        assert draft["responses"]["409"]["description"] =~ reason
      end

      request = get_in(spec, ["components", "schemas", "ImportRewriteDraftRequest"])
      assert request["properties"]["send_back_note_sha256"]["type"] == ["string", "null"]
      refute "send_back_note_sha256" in request["required"]
    end

    # A token whose creator was removed as an org-admin, or whose workspace
    # was archived, is revoked, so it never reaches the 404 its text names;
    # import_rewrite_files_test.exs proves the 401.
    test "every rewrite route's 404 text says a revoked token gets 401", %{spec: spec} do
      described =
        for {path, operations} <- spec["paths"],
            String.starts_with?(path, "/api/import_rewrites/"),
            {verb, %{"responses" => %{"404" => response}}} <- operations,
            do: {verb, path, response["description"]}

      assert length(described) == 4

      for {verb, path, description} <- described do
        assert description =~
                 "Removing the creator as an org-admin or archiving the workspace revokes " <>
                   "the token, which then gets 401 instead.",
               "#{verb} #{path}"
      end
    end

    # The draft response schema lists exactly the keys the controller renders.
    test "ImportRewriteDraft carries exactly the keys ImportRewriteJSON.draft/1 renders", %{
      spec: spec
    } do
      rewrite = %Kanban.Imports.Rewrite{
        id: 1,
        status: :drafted,
        board: %Kanban.Boards.Board{id: 2, name: "B"},
        goal: nil
      }

      %{data: data} =
        KanbanWeb.API.ImportRewriteJSON.draft(%{
          result: %{rewrite: rewrite, report: %{}, complete: false, task_count: 0}
        })

      assert rendered_keys(data) == schema_keys(spec, "ImportRewriteDraft")

      required =
        spec
        |> get_in(["components", "schemas", "ImportRewriteDraft", "required"])
        |> MapSet.new()

      assert rendered_keys(data) == required
    end

    # W2231: GET and DELETE /api/mcp are routed only to answer 405 (no SSE
    # stream, no session), so they are the one documented exception to the
    # 2xx rule above — and must document exactly that.
    test "the 405-only MCP operations document a 405 and no 2xx", %{spec: spec} do
      for {method, path} <- @method_not_allowed_only do
        responses = get_in(spec, ["paths", path, method, "responses"])

        assert Map.has_key?(responses, "405"), "#{method} #{path} must document its 405"
        refute responses |> Map.keys() |> Enum.any?(&success_code?/1)
      end
    end

    # D351: every /api route sits behind `plug :accepts, ["json"]`, so every
    # operation can return 406 and must say so through the shared component.
    test "every operation documents a 406 response", %{spec: spec} do
      expected = %{"$ref" => "#/components/responses/NotAcceptable"}

      missing =
        for {method, path, op} <- spec_operations(spec),
            get_in(op, ["responses", "406"]) != expected do
          "#{String.upcase(method)} #{path}"
        end

      assert missing == [],
             "Operations without a 406 $ref to NotAcceptable:\n" <> Enum.join(missing, "\n")

      assert %{"content" => %{"application/json" => %{"schema" => schema}}} =
               resolve(spec, expected)

      assert schema == %{"$ref" => "#/components/schemas/Error"}
    end

    test "the NotAcceptable example matches what ErrorJSON renders for a 406", %{spec: spec} do
      example =
        get_in(spec, ~w(components responses NotAcceptable content application/json example))

      conn = Phoenix.ConnTest.build_conn(:get, "/api/openapi.json")

      rendered =
        "406.json"
        |> KanbanWeb.ErrorJSON.render(%{conn: conn})
        |> Jason.encode!()
        |> Jason.decode!()

      assert example == rendered
    end

    # D353: a malformed query string or body is rejected by Plug.Parsers before
    # routing, so every operation can return 400 and must say so through the
    # shared component: BadRequest for /api, the RFC 6749 OAuthError for the
    # /oauth token endpoints (W2746).
    test "every operation documents a 400 response", %{spec: spec} do
      missing =
        for {method, path, op} <- spec_operations(spec),
            get_in(op, ["responses", "400"]) != expected_400(path) do
          "#{String.upcase(method)} #{path}"
        end

      assert missing == [],
             "Operations without a 400 $ref to BadRequest (OAuthError on /oauth):\n" <>
               Enum.join(missing, "\n")
    end

    test "the OAuthError example matches what ErrorJSON renders for an /oauth 400", %{
      spec: spec
    } do
      example = get_in(spec, ~w(components responses OAuthError content application/json example))

      conn = Phoenix.ConnTest.build_conn(:post, "/oauth/token")

      rendered =
        "400.json"
        |> KanbanWeb.ErrorJSON.render(%{conn: conn})
        |> Jason.encode!()
        |> Jason.decode!()

      assert example == rendered
    end

    test "the /oauth operations are documented, public and rate limited", %{spec: spec} do
      for path <- ["/oauth/token", "/oauth/revoke"] do
        op = get_in(spec, ["paths", path, "post"])

        assert op["security"] == []

        assert op["responses"]["429"] == %{
                 "$ref" => "#/components/responses/OAuthTooManyRequests"
               }
      end

      refute get_in(spec, ["paths", "/oauth/authorize"])
    end

    test "the BadRequest example matches what ErrorJSON renders for an /api 400", %{spec: spec} do
      example = get_in(spec, ~w(components responses BadRequest content application/json example))

      conn = Phoenix.ConnTest.build_conn(:get, "/api/openapi.json")

      rendered =
        "400.json"
        |> KanbanWeb.ErrorJSON.render(%{conn: conn})
        |> Jason.encode!()
        |> Jason.decode!()

      assert example == rendered
    end

    test "every path template variable has a required path parameter", %{spec: spec} do
      missing =
        for {method, path, op} <- spec_operations(spec),
            [_, name] <- Regex.scan(~r/\{(\w+)\}/, path),
            params = operation_parameters(spec, path, op),
            not Enum.any?(
              params,
              &match?(%{"name" => ^name, "in" => "path", "required" => true}, &1)
            ) do
          "#{String.upcase(method)} #{path} is missing path parameter #{name}"
        end

      assert missing == []
    end

    test "GET /api/tasks documents every pagination and filter parameter", %{spec: spec} do
      op = get_in(spec, ["paths", "/api/tasks", "get"])

      names =
        spec |> operation_parameters("/api/tasks", op) |> Enum.map(& &1["name"]) |> MapSet.new()

      expected =
        ~w(limit cursor status type priority assigned_to_id parent updated_since column_id
           response_view label)

      missing = expected |> MapSet.new() |> MapSet.difference(names) |> MapSet.to_list()

      assert missing == [], "GET /api/tasks is missing parameters: #{inspect(missing)}"
    end

    # D352: an unrecognised task type is a 422 on both create operations, and
    # the spec says which values are accepted.
    test "createTask and batchCreateGoals declare a 422 response for an invalid type", %{
      spec: spec
    } do
      ops = for {_, _, op} <- spec_operations(spec), into: %{}, do: {op["operationId"], op}

      for id <- ~w(createTask batchCreateGoals) do
        op = Map.fetch!(ops, id)
        response = resolve(spec, op["responses"]["422"] || %{})

        assert is_map(response) and is_binary(response["description"]),
               "#{id} must declare a 422 response"

        assert get_in(response, ["content", "application/json", "schema"]),
               "#{id}'s 422 must declare a JSON schema"

        for value <- ecto_enum(:type) do
          assert op["description"] =~ "`#{value}`",
                 "#{id}'s description must list the accepted type #{value}"
        end
      end
    end

    test "createTask's invalid-type 422 example matches what TaskJSON.error/1 renders", %{
      spec: spec
    } do
      example =
        get_in(spec, [
          "paths",
          "/api/tasks",
          "post",
          "responses",
          "422",
          "content",
          "application/json",
          "examples",
          "invalidType",
          "value"
        ])

      rendered =
        %Task{}
        |> Task.api_create_changeset(%{"title" => "t", "position" => 0, "type" => "bug"})
        |> then(&TaskJSON.error(%{changeset: &1}))
        |> Jason.encode!()
        |> Jason.decode!()

      assert example["errors"] == rendered["errors"]
    end
  end

  describe "parent_goal on createTask (W3311)" do
    test "the parentGoalNotOnBoard 422 example is what an unknown goal gets", %{spec: spec} do
      example =
        get_in(spec, ~w(paths /api/tasks post responses 422 content application/json examples
          parentGoalNotOnBoard value))

      {:error, changeset} = Kanban.Tasks.ParentGoal.resolve("G999", 0)

      assert example ==
               %{changeset: changeset} |> TaskJSON.error() |> Jason.encode!() |> Jason.decode!()
    end

    test "createTask describes parent_goal and no longer calls it ignored", %{spec: spec} do
      description = get_in(spec, ["paths", "/api/tasks", "post", "description"])

      assert description =~ "`task.parent_goal` adds a new `work` or `defect` task"
      refute description =~ "cannot attach a task to an existing goal"
    end

    test "the create request schema lists parent_goal as an optional string (W3312)", %{
      spec: spec
    } do
      ref =
        get_in(spec, ~w(paths /api/tasks post requestBody content application/json schema $ref))

      assert "#/components/schemas/" <> name = ref
      task = get_in(spec, ["components", "schemas", name, "properties", "task"])
      parent_goal = get_in(task, ["properties", "parent_goal"])

      assert parent_goal["type"] == ["string", "null"]
      refute "parent_goal" in Map.get(task, "required", [])

      # The schema is shared with PATCH and PUT, which refuse both fields.
      assert parent_goal["description"] =~ "Create only"
      assert parent_goal["description"] =~ "only on the token's board"

      assert parent_goal["description"] =~
               "An update that names `parent_goal` or `parent_id` returns 422"
    end
  end

  describe "WIP limit 422 example (D356)" do
    test "createTask's WIP 422 example matches what TaskErrors renders", %{spec: spec} do
      example =
        get_in(spec, [
          "paths",
          "/api/tasks",
          "post",
          "responses",
          "422",
          "content",
          "application/json",
          "examples",
          "wipLimitReached",
          "value"
        ])

      rendered =
        Plug.Test.conn(:get, "/")
        |> TaskErrors.handle_task_error({:error, :wip_limit_reached})

      assert rendered.status == 422
      assert example == Jason.decode!(rendered.resp_body)
    end

    test "createTask documents the WIP rejection and batch says it is not WIP-checked",
         %{spec: spec} do
      create = get_in(spec, ~w(paths /api/tasks post))
      batch = get_in(spec, ~w(paths /api/tasks/batch post))

      assert create["description"] =~ "WIP limit"
      assert create["responses"]["422"]["description"] =~ "WIP limit"
      assert batch["description"] =~ "does not check column WIP limits"
    end
  end

  describe "nested-goal 422 examples (D354)" do
    test "spec does not allow goal as a child type", %{spec: spec} do
      [summary, narrowing] =
        get_in(spec, ~w(components schemas GoalCreated properties child_tasks items allOf))

      assert summary == %{"$ref" => "#/components/schemas/TaskSummary"}
      assert narrowing["properties"]["type"]["enum"] == ["work", "defect"]

      for path <- ["/api/tasks", "/api/tasks/batch"] do
        description = get_in(spec, ["paths", path, "post", "description"])

        assert description =~ "a goal cannot contain another goal", path
        refute description =~ "child task `type` must be exactly `work`, `defect` or `goal`", path
      end
    end

    test "both creation operations show the message the server returns for a child goal",
         %{spec: spec} do
      message = Kanban.Tasks.Task.HierarchyValidations.nested_goal_message()

      for {path, errors_key} <- [{"/api/tasks", "errors"}, {"/api/tasks/batch", "details"}] do
        example =
          get_in(spec, [
            "paths",
            path,
            "post",
            "responses",
            "422",
            "content",
            "application/json",
            "examples",
            "nestedGoal",
            "value"
          ])

        assert example[errors_key] == %{"type" => [message]}, "#{path} nestedGoal example"
      end
    end
  end

  describe "GET /api/tasks/next exclude (W3322)" do
    test "the spec lists exclude as an optional string query parameter", %{spec: spec} do
      op = get_in(spec, ["paths", "/api/tasks/next", "get"])

      exclude =
        spec
        |> operation_parameters("/api/tasks/next", op)
        |> Enum.find(&(&1["name"] == "exclude"))

      assert %{"in" => "query", "required" => false, "schema" => %{"type" => "string"}} = exclude
      assert exclude["description"] =~ "50"
      assert op["responses"]["422"]["description"] =~ "exclude"
    end

    test "the onboarding endpoint docs name exclude" do
      next =
        EndpointDocs.endpoints()
        |> Map.fetch!(:discovery)
        |> Enum.find(&(&1.path == "/api/tasks/next"))

      assert next.description =~ "exclude=W19,W21"
    end

    test "the get_tasks_next guide documents exclude" do
      guide = "priv/docs/api/get_tasks_next.md" |> Path.expand(File.cwd!()) |> File.read!()

      assert guide =~ "| `exclude` |"
      assert guide =~ "\n## Excluding tasks\n"
    end
  end

  describe "public document hygiene" do
    test "contains no token-shaped strings or internal hostnames", %{raw: raw} do
      refute raw =~ ~r/stride_[A-Za-z0-9]/
      refute raw =~ "localhost"
      refute raw =~ "127.0.0.1"
      refute raw =~ "fly.dev"
      refute raw =~ ".internal"
    end

    test "servers are relative", %{spec: spec} do
      assert Enum.map(spec["servers"], & &1["url"]) == ["/"]
    end
  end

  describe "schema parity with TaskJSON" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      %{task: task_fixture(column)}
    end

    test "Task lists exactly the keys of the full task render", %{spec: spec, task: task} do
      rendered = TaskJSON.show(%{task: task, attachments: []}).data
      assert rendered_keys(rendered) == schema_keys(spec, "Task")
    end

    test "TaskAttachment lists exactly the keys of TaskAttachmentJSON.attachment/1 (W2516)", %{
      spec: spec,
      task: task
    } do
      attachment = %Kanban.Attachments.TaskAttachment{
        id: 1,
        task_id: task.id,
        inserted_at: ~N[2026-11-01 12:00:00]
      }

      assert rendered_keys(KanbanWeb.API.TaskAttachmentJSON.attachment(attachment)) ==
               schema_keys(spec, "TaskAttachment")

      assert spec["components"]["schemas"]["TaskAttachment"]["required"] |> MapSet.new() ==
               schema_keys(spec, "TaskAttachment")

      task_schema = spec["components"]["schemas"]["Task"]

      assert task_schema["properties"]["attachments"]["items"] ==
               %{"$ref" => "#/components/schemas/TaskAttachment"}

      refute "attachments" in task_schema["required"]
    end

    test "TaskLabel matches the rendered label shape and the label colours (W2239)", %{
      spec: spec
    } do
      schema = spec["components"]["schemas"]["TaskLabel"]
      assert schema["properties"] |> Map.keys() |> Enum.sort() == ["color", "name"]

      assert schema["properties"]["color"]["enum"] ==
               Enum.map(Kanban.Labels.Label.colors(), &Atom.to_string/1)

      assert spec["components"]["schemas"]["Task"]["properties"]["labels"]["items"] ==
               %{"$ref" => "#/components/schemas/TaskLabel"}
    end

    test "TaskSummary lists exactly the keys of render_task_summary/1", %{spec: spec, task: task} do
      assert rendered_keys(TaskJSON.render_task_summary(task)) == schema_keys(spec, "TaskSummary")
    end

    test "TaskAck lists exactly the keys of the ack view", %{spec: spec, task: task} do
      assert rendered_keys(TaskJSON.ack(%{task: task}).data) == schema_keys(spec, "TaskAck")
    end

    test "GoalSummary lists exactly the keys of render_goal_with_children/1", %{
      spec: spec,
      task: task
    } do
      rendered = KanbanWeb.API.TaskController.render_goal_with_children(task)
      assert rendered_keys(rendered) == schema_keys(spec, "GoalSummary")
    end

    test "PageMeta lists exactly the keys of a real paginated index meta", %{
      conn: conn,
      spec: spec
    } do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)

      {:ok, {_token, plain_token}} =
        ApiTokens.create_api_token(user, board, %{"name" => "OpenAPI contract"})

      body =
        conn
        |> put_req_header("accept", "application/json")
        |> put_req_header("authorization", "Bearer " <> plain_token)
        |> get(~p"/api/tasks?limit=1")
        |> json_response(200)

      assert rendered_keys(body["meta"]) == schema_keys(spec, "PageMeta")
    end

    test "OpenAPI contract test accepts the claim response with claim_id (W3169)", %{
      conn: conn,
      spec: spec
    } do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      ready = board |> Kanban.Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))
      task = task_fixture(ready)

      {:ok, {_token, plain_token}} =
        ApiTokens.create_api_token(user, board, %{"name" => "OpenAPI contract"})

      body =
        conn
        |> put_req_header("accept", "application/json")
        |> put_req_header("authorization", "Bearer " <> plain_token)
        |> post(~p"/api/tasks/claim", %{
          "identifier" => task.identifier,
          "before_doing_result" => %{"exit_code" => 0, "output" => "ok", "duration_ms" => 1}
        })
        |> json_response(200)

      schema = %{"$ref" => "#/components/schemas/ClaimResponse"}
      assert KanbanWeb.OpenApiSchemaValidator.validate(body, schema, spec) == :ok
      assert is_integer(body["claim_id"])
      assert "claim_id" in spec["components"]["schemas"]["ClaimResponse"]["required"]
      assert rendered_keys(body) |> MapSet.subset?(schema_keys(spec, "ClaimResponse"))
    end

    test "OpenAPI contract test accepts the activity request and response", %{
      conn: conn,
      spec: spec
    } do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      ready = board |> Kanban.Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))
      task = task_fixture(ready)

      {:ok, {_token, plain_token}} =
        ApiTokens.create_api_token(user, board, %{"name" => "OpenAPI contract"})

      authed =
        conn
        |> put_req_header("accept", "application/json")
        |> put_req_header("authorization", "Bearer " <> plain_token)

      claim_id =
        authed
        |> post(~p"/api/tasks/claim", %{
          "identifier" => task.identifier,
          "before_doing_result" => %{"exit_code" => 0, "output" => "ok", "duration_ms" => 1}
        })
        |> json_response(200)
        |> Map.fetch!("claim_id")

      request = %{
        "claim_id" => claim_id,
        "agent_name" => "Contract agent",
        "events" => [%{"step" => "heartbeat"}],
        "client" => %{"plugin" => "stride", "version" => "1.94.0"}
      }

      ref = &%{"$ref" => "#/components/schemas/" <> &1}

      assert KanbanWeb.OpenApiSchemaValidator.validate(
               request,
               ref.("AgentActivityRequest"),
               spec
             ) ==
               :ok

      accepted = authed |> post(~p"/api/tasks/#{task.id}/activity", request) |> json_response(202)

      assert KanbanWeb.OpenApiSchemaValidator.validate(
               accepted,
               ref.("AgentActivityResponse"),
               spec
             ) == :ok

      invalid =
        authed
        |> post(~p"/api/tasks/#{task.id}/activity", %{request | "events" => []})
        |> json_response(422)

      assert KanbanWeb.OpenApiSchemaValidator.validate(
               invalid,
               ref.("AgentActivityInvalidEvent"),
               spec
             ) == :ok

      conflict =
        authed
        |> post(~p"/api/tasks/#{task.id}/activity", %{request | "claim_id" => nil})
        |> json_response(409)

      assert KanbanWeb.OpenApiSchemaValidator.validate(conflict, ref.("Error"), spec) == :ok
    end

    test "The OpenAPI request schema accepts the documented step example", %{
      conn: conn,
      spec: spec
    } do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      ready = board |> Kanban.Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))
      task = task_fixture(ready)

      {:ok, {_token, plain_token}} =
        ApiTokens.create_api_token(user, board, %{"name" => "OpenAPI step contract"})

      authed =
        conn
        |> put_req_header("accept", "application/json")
        |> put_req_header("authorization", "Bearer " <> plain_token)

      claim_id =
        authed
        |> post(~p"/api/tasks/claim", %{
          "identifier" => task.identifier,
          "before_doing_result" => %{"exit_code" => 0, "output" => "ok", "duration_ms" => 1}
        })
        |> json_response(200)
        |> Map.fetch!("claim_id")

      # The page's second JSON example is the step-event body.
      [_heartbeat, example | _] =
        Regex.scan(~r/```json\n(.*?)```/s, File.read!("docs/api/post_tasks_id_activity.md"),
          capture: :all_but_first
        )
        |> Enum.map(fn [json] -> Jason.decode!(json) end)

      # The example's at is fixed, so it is stored as clock skew; that is accepted.
      request = %{example | "claim_id" => claim_id}
      ref = &%{"$ref" => "#/components/schemas/" <> &1}

      assert KanbanWeb.OpenApiSchemaValidator.validate(
               request,
               ref.("AgentActivityRequest"),
               spec
             ) ==
               :ok

      assert %{"accepted" => 3} =
               authed |> post(~p"/api/tasks/#{task.id}/activity", request) |> json_response(202)

      # The page's third JSON example is the hook outcome body.
      [_heartbeat, _steps, hook_example | _] =
        Regex.scan(~r/```json\n(.*?)```/s, File.read!("docs/api/post_tasks_id_activity.md"),
          capture: :all_but_first
        )
        |> Enum.map(fn [json] -> Jason.decode!(json) end)

      hook_request = %{hook_example | "claim_id" => claim_id}

      assert KanbanWeb.OpenApiSchemaValidator.validate(
               hook_request,
               ref.("AgentActivityRequest"),
               spec
             ) == :ok

      assert %{"accepted" => 2} =
               authed
               |> post(~p"/api/tasks/#{task.id}/activity", hook_request)
               |> json_response(202)
    end

    # A user_wait on POST /api/tasks/:id/activity (W3374).
    test "the endpoint's response and the OpenAPI contract match", %{conn: conn, spec: spec} do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      ready = board |> Kanban.Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))
      task = task_fixture(ready)

      {:ok, {_token, plain_token}} =
        ApiTokens.create_api_token(user, board, %{"name" => "OpenAPI wait contract"})

      authed =
        conn
        |> put_req_header("accept", "application/json")
        |> put_req_header("authorization", "Bearer " <> plain_token)

      claim_id =
        authed
        |> post(~p"/api/tasks/claim", %{
          "identifier" => task.identifier,
          "before_doing_result" => %{"exit_code" => 0, "output" => "ok", "duration_ms" => 1}
        })
        |> json_response(200)
        |> Map.fetch!("claim_id")

      valid? = fn body, schema ->
        ref = %{"$ref" => "#/components/schemas/" <> schema}
        KanbanWeb.OpenApiSchemaValidator.validate(body, ref, spec) == :ok
      end

      # The page's fourth JSON example starts a wait.
      example =
        ~r/```json\n(.*?)```/s
        |> Regex.scan(File.read!("docs/api/post_tasks_id_activity.md"), capture: :all_but_first)
        |> Enum.at(3)
        |> hd()
        |> Jason.decode!()

      start = %{example | "claim_id" => claim_id}
      finish = %{start | "events" => [%{"step" => "user_wait", "state" => "finished"}]}

      for body <- [start, finish] do
        assert valid?.(body, "AgentActivityRequest")
        accepted = authed |> post(~p"/api/tasks/#{task.id}/activity", body) |> json_response(202)
        assert valid?.(accepted, "AgentActivityResponse")
      end

      unknown = put_in(start, ["events", Access.at(0), "kind"], "coffee")
      refute valid?.(unknown, "AgentActivityRequest")
      refused = authed |> post(~p"/api/tasks/#{task.id}/activity", unknown) |> json_response(422)
      assert valid?.(refused, "AgentActivityInvalidEvent")
    end

    test "OpenAPI contract test covers attempt, failed_command and timed_out", %{spec: spec} do
      ref = &%{"$ref" => "#/components/schemas/" <> &1}
      props = get_in(spec, ["components", "schemas", "AgentActivityEvent", "properties"])

      assert props["attempt"]["type"] == ["integer", "null"]
      assert props["attempt"]["minimum"] == 1
      assert props["failed_command"]["type"] == ["string", "null"]
      assert props["failed_command"]["maxLength"] == 200
      assert "timed_out" in props["reason_code"]["enum"]

      for hook <- ActivityEvent.hook_steps(), do: assert(hook in props["step"]["enum"])

      timed_out = %{
        "claim_id" => 1,
        "events" => [
          %{
            "step" => "before_review",
            "state" => "failed",
            "attempt" => 1,
            "duration_ms" => 600_000,
            "reason_code" => "timed_out",
            "failed_command" => "mix test"
          }
        ]
      }

      assert KanbanWeb.OpenApiSchemaValidator.validate(
               timed_out,
               ref.("AgentActivityRequest"),
               spec
             ) ==
               :ok

      for bad <- [
            %{"attempt" => 0},
            %{"attempt" => "1"},
            %{"failed_command" => String.duplicate("m", 201)},
            %{"reason_code" => "because"}
          ] do
        event = Map.merge(%{"step" => "after_doing", "state" => "failed"}, bad)

        assert KanbanWeb.OpenApiSchemaValidator.validate(
                 %{"claim_id" => 1, "events" => [event]},
                 ref.("AgentActivityRequest"),
                 spec
               ) != :ok,
               "#{inspect(Map.keys(bad))} passed the schema"
      end
    end

    test "The API page, README, OpenAPI file and EndpointDocs agree on the accepted steps", %{
      spec: spec
    } do
      props = get_in(spec, ["components", "schemas", "AgentActivityEvent", "properties"])

      assert Enum.sort(props["step"]["enum"]) ==
               Enum.sort(Report.unstored_steps() ++ Report.accepted_steps())

      assert Enum.sort(props["kind"]["enum"]) == Enum.sort([nil | UserWait.kinds()])

      assert Enum.sort(props["state"]["enum"]) == Enum.sort([nil | ActivityEvent.states()])

      assert Enum.sort(props["reason_code"]["enum"]) ==
               Enum.sort([nil | Report.reason_codes()])

      page = File.read!("docs/api/post_tasks_id_activity.md")
      readme = File.read!("docs/api/README.md")

      endpoint =
        EndpointDocs.endpoints()
        |> inspect(limit: :infinity, printable_limit: :infinity)

      for step <- ["user_wait" | UserWait.kinds()] ++ Report.accepted_steps(),
          doc <- [page, readme, endpoint] do
        assert doc =~ step, "#{step} is missing from a doc"
      end

      for state <- ActivityEvent.states(), doc <- [page, endpoint] do
        assert doc =~ state, "#{state} is missing from a doc"
      end

      for code <- Report.reason_codes() do
        assert page =~ code, "#{code} is missing from the API page"
      end

      for doc <- [page, readme, endpoint], do: assert(doc =~ "422")
    end

    test "The OpenAPI file documents POST /api/agent_sessions/signal and its responses", %{
      conn: conn,
      spec: spec
    } do
      operation = get_in(spec, ["paths", "/api/agent_sessions/signal", "post"])

      assert operation["operationId"] == "signalAgentSession"

      assert operation["responses"] |> Map.keys() |> Enum.sort() ==
               ~w(202 400 401 403 406 422 429)

      user = user_fixture()
      board = ai_optimized_board_fixture(user)

      {:ok, {_token, plain_token}} =
        ApiTokens.create_api_token(user, board, %{"name" => "OpenAPI contract"})

      authed =
        conn
        |> put_req_header("accept", "application/json")
        |> put_req_header("authorization", "Bearer " <> plain_token)

      request = %{
        "session_key" => :sha256 |> :crypto.hash("contract") |> Base.encode16(case: :lower),
        "agent_name" => "Contract agent",
        "activity" => "after_goal",
        "client" => %{"plugin" => "stride", "version" => "1.95.0"}
      }

      ref = &%{"$ref" => "#/components/schemas/" <> &1}
      validate = &KanbanWeb.OpenApiSchemaValidator.validate(&1, ref.(&2), spec)

      assert validate.(request, "AgentSessionSignalRequest") == :ok

      assert validate.(%{"session_key" => request["session_key"]}, "AgentSessionSignalRequest") ==
               :ok

      assert validate.(%{request | "session_key" => "RAW"}, "AgentSessionSignalRequest") != :ok
      assert validate.(%{request | "activity" => "retro"}, "AgentSessionSignalRequest") != :ok

      accepted = authed |> post(~p"/api/agent_sessions/signal", request) |> json_response(202)
      assert validate.(accepted, "AgentSessionSignalResponse") == :ok

      invalid =
        authed
        |> post(~p"/api/agent_sessions/signal", %{request | "session_key" => "raw"})
        |> json_response(422)

      assert validate.(invalid, "AgentSessionSignalInvalid") == :ok
    end

    test "the claim docs' success example and ClaimResponse agree (W3169)", %{spec: spec} do
      [_before, success] =
        "docs/api/post_tasks_claim.md"
        |> File.read!()
        |> String.split("### Success (200 OK)", parts: 2)

      [_, example] = Regex.run(~r/```json\n(.*?)\n```/s, success)
      keys = example |> Jason.decode!() |> rendered_keys()
      required = spec["components"]["schemas"]["ClaimResponse"]["required"] |> MapSet.new()

      assert "claim_id" in keys
      assert MapSet.subset?(required, keys)
      assert MapSet.subset?(keys, schema_keys(spec, "ClaimResponse"))
    end

    test "TaskComment lists exactly the keys of TaskCommentJSON.comment/1", %{
      spec: spec,
      task: task
    } do
      comment = %Kanban.Tasks.TaskComment{id: 1, task_id: task.id, content: "x"}

      assert rendered_keys(KanbanWeb.API.TaskCommentJSON.comment(comment)) ==
               schema_keys(spec, "TaskComment")
    end

    test "Board lists exactly the keys of BoardJSON.board/1", %{spec: spec} do
      board = %Kanban.Boards.Board{id: 1, name: "Board", description: nil, workspace_id: nil}

      assert rendered_keys(KanbanWeb.API.BoardJSON.board(board)) == schema_keys(spec, "Board")
    end

    test "BoardList lists exactly the keys of BoardJSON.index/1", %{spec: spec} do
      rendered = KanbanWeb.API.BoardJSON.index(%{boards: [], token_scope: "board"})

      assert rendered_keys(rendered) == schema_keys(spec, "BoardList")
    end

    test "TaskCommentListMeta lists exactly the keys of a real comment list meta", %{
      conn: conn,
      spec: spec
    } do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      task = board |> column_fixture() |> task_fixture()

      {:ok, {_token, plain_token}} =
        ApiTokens.create_api_token(user, board, %{"name" => "OpenAPI contract"})

      body =
        conn
        |> put_req_header("accept", "application/json")
        |> put_req_header("authorization", "Bearer " <> plain_token)
        |> get(~p"/api/tasks/#{task.id}/comments")
        |> json_response(200)

      assert rendered_keys(body["meta"]) == schema_keys(spec, "TaskCommentListMeta")
    end

    test "stride_add_comment takes the POST /api/tasks/{id}/comments body, plus id", %{
      spec: spec
    } do
      body =
        get_in(spec, [
          "paths",
          "/api/tasks/{id}/comments",
          "post",
          "requestBody",
          "content",
          "application/json",
          "schema"
        ])

      tool = KanbanWeb.MCP.ToolSchemas.fetch("stride_add_comment")["inputSchema"]
      tool_props = Map.delete(tool["properties"], "id")

      assert Map.keys(tool_props) |> Enum.sort() == Map.keys(body["properties"]) |> Enum.sort()

      for {name, prop} <- body["properties"] do
        assert Map.take(tool_props[name], ["type", "minLength", "maxLength"]) ==
                 Map.take(prop, ["type", "minLength", "maxLength"]),
               "#{name} drifted between the MCP inputSchema and the OpenAPI request body"
      end

      assert tool["required"] -- ["id"] == body["required"]
    end

    test "every task enum matches the Ecto schema", %{spec: spec} do
      schemas = get_in(spec, ["components", "schemas"])
      parameters = get_in(spec, ["components", "parameters"])

      sites = [
        {schemas["Task"]["properties"], [:status, :type, :priority, :complexity]},
        {schemas["TaskSummary"]["properties"], [:status, :type, :priority, :complexity]},
        {schemas["TaskAck"]["properties"], [:status, :priority, :complexity]},
        {schemas["GoalSummary"]["properties"], [:status, :type, :priority, :complexity]},
        {%{
           "status" => parameters["Status"]["schema"],
           "type" => parameters["Type"]["schema"],
           "priority" => parameters["Priority"]["schema"]
         }, [:status, :type, :priority]}
      ]

      drifted =
        for {props, fields} <- sites,
            field <- fields,
            props[Atom.to_string(field)]["enum"] != ecto_enum(field),
            do: field

      assert drifted == [], "enums drifted from Kanban.Tasks.Task: #{inspect(drifted)}"
    end

    test "ValidationError accepts the body TaskJSON.error/1 renders for an invalid embed", %{
      spec: spec
    } do
      changeset =
        Task.changeset(%Task{}, %{
          "title" => "",
          "key_files" => [%{"note" => "missing file_path and position"}]
        })

      body =
        changeset |> then(&TaskJSON.error(%{changeset: &1})) |> Jason.encode!() |> Jason.decode!()

      item_schemas =
        get_in(
          spec,
          ~w(components schemas ValidationError properties errors additionalProperties items anyOf)
        )

      allowed = MapSet.new(item_schemas, & &1["type"])

      assert is_list(body["errors"]["key_files"]), "expected an embed failure in the fixture"

      wrong =
        for {field, values} <- body["errors"],
            value <- values,
            json_type(value) not in allowed,
            do: {field, json_type(value)}

      assert wrong == [], "ValidationError.errors items do not allow: #{inspect(wrong)}"
    end
  end

  describe "schema parity with MeJSON (W2747)" do
    setup do
      user = user_fixture()
      organization = Kanban.OrganizationsFixtures.organization_fixture()
      Kanban.OrganizationsFixtures.organization_member_fixture(organization, user)
      membership = Kanban.Organizations.get_membership(user)
      workspace = Kanban.WorkspacesFixtures.org_workspace_fixture(organization)

      device =
        user
        |> user_scope_fixture()
        |> Kanban.DevicesFixtures.device_fixture()

      %{
        rendered:
          MeJSON.show(%{
            user: user,
            membership: membership,
            workspaces: [workspace],
            app_unlocked: true,
            min_versions: Kanban.Devices.AppPolicy.min_versions(),
            limits: Kanban.Devices.AppPolicy.approval_limits(organization.id, device),
            device: Kanban.Devices.touch_last_seen(device)
          }).data
      }
    end

    test "Me and its parts list exactly the keys MeJSON renders", %{spec: spec, rendered: me} do
      assert rendered_keys(me) == schema_keys(spec, "Me")
      assert rendered_keys(me.user) == schema_keys(spec, "MeUser")
      assert rendered_keys(me.organization) == schema_keys(spec, "MeOrganization")
      assert rendered_keys(hd(me.workspaces)) == schema_keys(spec, "MeWorkspace")
      assert rendered_keys(me.limits) == schema_keys(spec, "MeLimits")
      assert rendered_keys(me.min_app_versions.ios) == schema_keys(spec, "MeMinVersion")
      assert rendered_keys(me.device) == schema_keys(spec, "MeDevice")

      for name <- ~w(Me MeUser MeOrganization MeWorkspace MeLimits MeMinVersion MeDevice) do
        assert spec["components"]["schemas"][name]["required"] |> MapSet.new() ==
                 required_keys(spec, name),
               "#{name} must require every key it lists but the optional ones"
      end
    end

    test "MeLimits still requires the two phone keys version 1.0 decodes", %{spec: spec} do
      assert spec["components"]["schemas"]["MeLimits"]["required"] ==
               ["phone_max_files", "phone_max_lines"]
    end

    test "the AppUpdateRequired example matches what AppVersion renders", %{spec: spec} do
      example =
        get_in(spec, ~w(components responses AppUpdateRequired content application/json example))

      conn =
        Phoenix.ConnTest.build_conn(:get, "/api/me")
        |> Plug.Conn.put_req_header("x-stride-app", "ios/0.0.1 (1)")
        |> KanbanWeb.Plugs.AppVersion.call([])

      assert conn.status == 426
      assert Jason.decode!(conn.resp_body) == example
    end
  end

  describe "schema parity with DeviceJSON (W2748)" do
    setup do
      device =
        user_fixture()
        |> user_scope_fixture()
        |> Kanban.DevicesFixtures.device_fixture(%{push_token: "fixture-push-token-spec"})

      %{device: device}
    end

    test "UserDevice lists exactly the keys DeviceJSON renders, and requires all but the check",
         %{
           spec: spec,
           device: device
         } do
      %{data: [listed]} = DeviceJSON.index(%{devices: [device], current_id: device.id})
      %{data: shown} = DeviceJSON.show(%{device: device, current_id: device.id})

      assert rendered_keys(listed) == schema_keys(spec, "UserDevice")
      assert rendered_keys(shown) == schema_keys(spec, "UserDevice")

      assert spec["components"]["schemas"]["UserDevice"]["required"] |> MapSet.new() ==
               required_keys(spec, "UserDevice")

      # Everything MeDevice has, the device list has too.
      user_device_keys = schema_keys(spec, "UserDevice")

      assert spec |> schema_keys("MeDevice") |> MapSet.subset?(user_device_keys)
      refute Enum.any?(user_device_keys, &(&1 =~ ~r/hash|approval|push_token/))
    end

    test "UserDeviceUpdate documents exactly the fields the controller takes", %{spec: spec} do
      assert schema_keys(spec, "UserDeviceUpdate") ==
               MapSet.new(~w(push_token push_environment locale time_zone app_version))
    end

    test "the push_environment enums match the Ecto schema", %{spec: spec} do
      values =
        Kanban.Devices.Device |> Ecto.Enum.values(:push_environment) |> Enum.map(&to_string/1)

      documented =
        get_in(spec, ~w(components schemas UserDevice properties push_environment enum))

      assert Enum.reject(documented, &is_nil/1) == values
    end

    test "the device routes document their 404 and 422 bodies", %{spec: spec} do
      revoke = get_in(spec, ["paths", "/api/me/devices/{id}", "delete", "responses"])
      update = get_in(spec, ["paths", "/api/me/devices/current", "put", "responses"])

      assert get_in(revoke, ~w(404 content application/json example)) == %{"error" => "Not Found"}

      assert get_in(update, ~w(422 content application/json schema)) == %{
               "$ref" => "#/components/schemas/ValidationError"
             }
    end
  end

  describe "the device check (W3449)" do
    @attest_path "/api/me/devices/current/attestation"

    defp attest_responses(spec), do: get_in(spec, ["paths", @attest_path, "post", "responses"])

    defp attest_example(spec, status),
      do: get_in(attest_responses(spec), [status, "content", "application/json", "example"])

    test "the challenge schemas list exactly the keys DeviceJSON renders, and require them all",
         %{spec: spec} do
      issued = %{
        challenge: "EXAMPLE0challenge0value0for0documentation00",
        expires_at: ~U[2026-12-31 09:20:00Z]
      }

      body = DeviceJSON.attestation_challenge(%{issued: issued})
      schemas = spec["components"]["schemas"]

      created =
        get_in(spec, ["paths", @attest_path <> "_challenge", "post", "responses", "201"])

      assert rendered_keys(body) == schema_keys(spec, "DeviceAttestationChallengeResponse")
      assert rendered_keys(body.data) == schema_keys(spec, "DeviceAttestationChallenge")

      assert MapSet.new(schemas["DeviceAttestationChallenge"]["required"]) ==
               schema_keys(spec, "DeviceAttestationChallenge")

      assert get_in(created, ~w(content application/json example)) ==
               body |> Jason.encode!() |> Jason.decode!()
    end

    test "the challenge example has the length of a real challenge", %{spec: spec} do
      created =
        get_in(spec, ["paths", @attest_path <> "_challenge", "post", "responses", "201"])

      device = user_fixture() |> user_scope_fixture() |> Kanban.DevicesFixtures.device_fixture()
      issued = AttestationChallenges.issue(device, ~U[2026-12-31 09:15:00Z])
      example = get_in(created, ~w(content application/json example data challenge))

      assert String.length(example) == String.length(issued.challenge)
    end

    test "the challenge is required, and the rest is each platform's own", %{spec: spec} do
      assert spec["components"]["schemas"]["DeviceAttestationRequest"]["required"] ==
               ~w(challenge)

      assert schema_keys(spec, "DeviceAttestationRequest") ==
               MapSet.new(~w(challenge key_id attestation integrity_token))
    end

    test "the key id's limit is the length of a key id in base64", %{spec: spec} do
      properties = spec["components"]["schemas"]["DeviceAttestationRequest"]["properties"]
      key_id = 32 |> :crypto.strong_rand_bytes() |> Base.encode64()

      assert properties["key_id"]["maxLength"] == String.length(key_id)
    end

    test "attestation_kind lists the kinds a device can hold", %{spec: spec} do
      documented =
        get_in(spec, ~w(components schemas UserDevice properties attestation_kind enum))

      assert documented == Ecto.Enum.dump_values(Device, :attestation_kind) ++ [nil]
    end

    test "the refusals' examples are what the person API answers", %{spec: spec} do
      unprocessable = attest_responses(spec)["422"]["content"]["application/json"]["examples"]

      assert render_refusal(:attestation_refused) ==
               {422, unprocessable["attestationRefused"]["value"]}

      assert render_refusal(:attestation_not_enabled) ==
               {422, unprocessable["attestationNotEnabled"]["value"]}

      assert render_refusal(:already_attested) == {409, attest_example(spec, "409")}
      assert render_refusal(:attestation_unavailable) == {503, attest_example(spec, "503")}
    end

    test "the challenge route documents a server without Google's settings", %{spec: spec} do
      example =
        get_in(
          spec,
          ["paths", @attest_path <> "_challenge", "post", "responses", "422"] ++
            ~w(content application/json example)
        )

      assert render_refusal(:attestation_not_enabled) == {422, example}
    end

    test "a body over the limit has the documented size and answer", %{spec: spec} do
      conn = Phoenix.ConnTest.build_conn(:post, @attest_path)
      body = "413.json" |> KanbanWeb.ErrorJSON.render(%{conn: conn}) |> Jason.encode!()

      assert Jason.decode!(body) == attest_example(spec, "413")

      assert attest_responses(spec)["413"]["description"] =~
               "#{div(AttestationBody.max_bytes(), 1024)} KiB"
    end

    defp render_refusal(reason) do
      conn = FallbackController.call(Phoenix.ConnTest.build_conn(), {:error, reason})
      {conn.status, Jason.decode!(conn.resp_body)}
    end
  end

  describe "schema parity with ReviewJSON.file_diff/1 (W2753)" do
    setup do
      task = %Task{
        id: 1,
        changed_files: [%{"path" => "lib/a.ex", "diff" => "@@ -1 +1 @@\n+def a, do: 1"}],
        reviewer_result: %{
          "issues" => [%{"severity" => "minor", "file" => "lib/a.ex", "line" => 1}]
        }
      }

      highlight = fn _task_id, _index, diff, path -> DiffHighlighter.lines(diff, path) end
      {:ok, file} = MobileReview.file(task, 0, highlight)

      %{body: ReviewJSON.file_diff(%{file: file})}
    end

    test "ReviewFileDiff and its parts list exactly the keys ReviewJSON renders, and require them all",
         %{spec: spec, body: body} do
      line = Enum.find(body.data.lines, &(&1.kind == "add"))

      pairs = [
        {body, "ReviewFileDiffResponse"},
        {body.data, "ReviewFileDiff"},
        {line, "ReviewDiffLine"},
        {hd(line.spans), "ReviewDiffSpan"},
        {hd(body.data.notes), "ReviewFileNote"}
      ]

      for {rendered, name} <- pairs do
        assert rendered_keys(rendered) == schema_keys(spec, name), "#{name} keys differ"

        assert spec["components"]["schemas"][name]["required"] |> MapSet.new() ==
                 schema_keys(spec, name),
               "#{name} must require every key it lists"
      end
    end

    test "the kinds, classes and languages are the documented enums", %{spec: spec} do
      schemas = spec["components"]["schemas"]

      assert schemas["ReviewDiffLine"]["properties"]["kind"]["enum"] == ~w(add del ctx hunk)

      assert schemas["ReviewDiffSpan"]["properties"]["class"]["enum"] ==
               Enum.map(DiffHighlighter.classes(), &Atom.to_string/1)

      assert schemas["ReviewFileDiff"]["properties"]["language"]["enum"] ==
               ~w(elixir heex erlang plain)
    end
  end

  describe "schema parity with ReviewJSON (W2751)" do
    setup do
      user = user_fixture()
      column = user |> board_fixture() |> column_fixture(%{name: "Review"})
      goal = task_fixture(column, %{title: "The goal"})

      task =
        column
        |> task_fixture()
        |> Kanban.Repo.preload([:parent, column: :board])
        |> Map.merge(%{
          parent: goal,
          acceptance_criteria: "One",
          security_considerations: ["Scope"],
          changed_files: [%{"path" => "lib/a.ex", "diff" => "+a", "diff_url" => nil}],
          reviewer_result: %{
            "patterns" => %{"status" => "passed"},
            "issues" => [%{"category" => "pattern", "severity" => "minor", "file" => "lib/a.ex"}],
            "acceptance_criteria" => [%{"criterion" => "One", "status" => "met"}],
            "behaviour_test_matrix" => %{
              "rows" => [%{"category" => "Happy path", "behaviour" => "Works"}]
            }
          }
        })

      dependent = %Task{id: 2, identifier: "W2", title: "Waits", status: :open}

      review = MobileReview.build(task, [dependent], MobileLimits.resolve(nil, :phone, false))

      %{data: ReviewJSON.show(%{review: review, attachments: [task_attachment()]}).data}
    end

    test "ReviewDetail and its parts list exactly the keys ReviewJSON renders, and require all but the optional ones",
         %{spec: spec, data: data} do
      pairs = [
        {data, "ReviewDetail"},
        {data.task, "ReviewTask"},
        {hd(data.task.attachments), "MeTaskAttachment"},
        {data.task.board, "ReviewBoard"},
        {data.task.goal, "ReviewGoal"},
        {hd(data.verdicts), "ReviewVerdict"},
        {hd(data.acceptance_criteria), "ReviewAcceptanceCriterion"},
        {hd(data.security_considerations), "ReviewSecurityConsideration"},
        {data.security_findings, "ReviewSeverityCounts"},
        {data.project_checks, "ReviewProjectChecks"},
        {data.exploratory, "ReviewExploratory"},
        {hd(data.behaviour_matrix), "ReviewBehaviourRow"},
        {hd(data.files), "ReviewFile"},
        {data.size, "ReviewSize"},
        {data.device_limits, "DeviceLimits"},
        {hd(data.holds_up), "ReviewHeldTask"}
      ]

      for {rendered, name} <- pairs do
        assert rendered_keys(rendered) == schema_keys(spec, name), "#{name} keys differ"

        assert spec["components"]["schemas"][name]["required"] |> MapSet.new() ==
                 required_keys(spec, name),
               "#{name} must require every key it lists but the optional ones"
      end

      assert spec["components"]["schemas"]["PlanRequired"]["required"] |> MapSet.new() ==
               schema_keys(spec, "PlanRequired")
    end

    test "the verdict sections and flag reasons are the documented enums", %{spec: spec} do
      schemas = spec["components"]["schemas"]

      assert schemas["ReviewVerdict"]["properties"]["section"]["enum"] ==
               ~w(acceptance_criteria testing_strategy patterns pitfalls security_considerations)

      assert schemas["ReviewFile"]["properties"]["flag_reason"]["enum"] == [
               "issue",
               "security",
               nil
             ]

      assert schemas["ReviewDetail"]["properties"]["approvable_here_reason"]["enum"] ==
               ["too_large_for_phone", nil]
    end

    test "the 403 example matches what the person-API fallback renders", %{spec: spec} do
      example =
        get_in(spec, [
          "paths",
          "/api/me/reviews/{task_id}",
          "get",
          "responses",
          "403",
          "content",
          "application/json",
          "example"
        ])

      conn =
        FallbackController.call(
          Phoenix.ConnTest.build_conn(),
          {:error, {:plan_required, :mobile_app}}
        )

      assert conn.status == 403
      assert Jason.decode!(conn.resp_body) == example
    end
  end

  describe "schema parity with the approval endpoints (W2754)" do
    defp example(spec, path, status, name \\ nil) do
      content =
        get_in(spec, ["paths", path, "post", "responses", status, "content", "application/json"])

      if name, do: content["examples"][name]["value"], else: content["example"]
    end

    defp fallback_body(error) do
      conn = FallbackController.call(Phoenix.ConnTest.build_conn(), {:error, error})
      {conn.status, Jason.decode!(conn.resp_body)}
    end

    @challenge_path "/api/me/reviews/{task_id}/approval_challenge"
    @approve_path "/api/me/reviews/{task_id}/approve"
    @request_changes_path "/api/me/reviews/{task_id}/request_changes"

    test "the rendered bodies list exactly the documented keys, and require them all",
         %{spec: spec} do
      task = %Task{
        id: 4812,
        identifier: "W2701",
        review_status: :approved,
        review_requested_at: ~U[2026-11-18 09:30:00Z],
        reviewed_at: ~U[2026-11-18 09:39:02Z],
        reviewed_by: %User{name: "Sam Rivera"}
      }

      challenge = %ApprovalChallenge{
        nonce: "sdan_EXAMPLE0nonce0value0only0for0documentation0",
        expires_at: ~U[2026-11-18 09:42:00Z],
        review_requested_at: ~U[2026-11-18 09:30:00Z]
      }

      %{data: challenge_data} = ReviewJSON.challenge(%{challenge: challenge, task: task})
      %{data: approved_data} = ReviewJSON.approved(%{task: task})

      %{data: changes_data} =
        ReviewJSON.changes_requested(%{task: %{task | review_status: :changes_requested}})

      for {rendered, name} <- [
            {challenge_data, "ApprovalChallenge"},
            {approved_data, "ApprovedReview"},
            {changes_data, "ChangesRequestedReview"},
            {ReviewJSON.review_state(task), "ReviewState"}
          ] do
        assert rendered_keys(rendered) == schema_keys(spec, name), "#{name} keys differ"

        assert spec["components"]["schemas"][name]["required"] |> MapSet.new() ==
                 schema_keys(spec, name),
               "#{name} must require every key it lists"
      end

      assert challenge_data |> Jason.encode!() |> Jason.decode!() ==
               example(spec, @challenge_path, "201")["data"]

      # The documented nonce has the shape the server issues and accepts.
      assert ApprovalChallenge.valid_nonce?(challenge.nonce)
    end

    test "the challenge requires a review_fingerprint of the shape the detail returns",
         %{spec: spec} do
      schemas = spec["components"]["schemas"]
      request = schemas["ApprovalChallengeRequest"]
      body = spec["paths"][@challenge_path]["post"]["requestBody"]

      assert request["required"] == ["review_fingerprint"]
      assert body["required"] == true

      pattern = request["properties"]["review_fingerprint"]["pattern"]
      assert schemas["ReviewDetail"]["properties"]["review_fingerprint"]["pattern"] == pattern

      example = body["content"]["application/json"]["example"]["review_fingerprint"]
      assert ApprovalChallenge.valid_fingerprint?(example)
      assert pattern |> Regex.compile!() |> Regex.match?(example)

      issued = ApprovalChallenge.review_fingerprint(%Task{title: "A task"})
      assert pattern |> Regex.compile!() |> Regex.match?(issued)
      refute pattern |> Regex.compile!() |> Regex.match?(String.upcase(issued))
    end

    test "the 403, 409 and 422 examples match what the person-API fallback renders",
         %{spec: spec} do
      decided = %Task{
        id: 4812,
        identifier: "W2701",
        review_status: :approved,
        review_requested_at: ~U[2026-11-18 09:30:00Z],
        reviewed_at: ~U[2026-11-18 09:39:02Z],
        reviewed_by: %User{name: "Sam Rivera"}
      }

      resubmitted = %Task{
        id: 4812,
        identifier: "W2701",
        review_status: nil,
        review_requested_at: ~U[2026-11-18 10:00:00Z],
        reviewed_by: nil
      }

      edited = %Task{
        id: 4812,
        identifier: "W2701",
        review_status: nil,
        review_requested_at: ~U[2026-11-18 09:30:00Z],
        reviewed_by: nil
      }

      size = %{files: 14, changed_lines: 652, truncated: false}

      # Only the challenge checks what the review screen was rendered with.
      assert fallback_body({:conflict, :edited, edited}) ==
               {409, example(spec, @challenge_path, "409", "edited")}

      for path <- [@challenge_path, @approve_path, @request_changes_path] do
        assert fallback_body({:plan_required, :mobile_app}) == {403, example(spec, path, "403")}

        assert fallback_body({:conflict, :already_decided, decided}) ==
                 {409, example(spec, path, "409", "already_decided")}

        assert fallback_body({:conflict, :resubmitted, resubmitted}) ==
                 {409, example(spec, path, "409", "resubmitted")}
      end

      too_large = {:too_large_for_phone, size, MobileLimits.resolve(nil, :phone, false)}
      assert fallback_body(too_large) == {422, example(spec, @challenge_path, "422")}

      assert fallback_body(too_large) ==
               {422, example(spec, @approve_path, "422", "too_large_for_phone")}

      assert fallback_body({:signature_rejected, :expired}) ==
               {422, example(spec, @approve_path, "422", "signature_rejected")}

      assert fallback_body(:invalid_column) ==
               {422, example(spec, @approve_path, "422", "approval_failed")}

      assert fallback_body(:review_notes_required) ==
               {422, example(spec, @request_changes_path, "422")}

      assert {400, %{"error" => "Bad Request", "message" => message}} =
               fallback_body(
                 {:bad_request,
                  "review_requested_at is required: the ISO 8601 extended-format timestamp the challenge returned, such as 2026-11-18T09:30:00Z, or null or an empty string for a task that has none."}
               )

      assert get_in(spec, ["paths", @approve_path, "post", "description"]) =~ message
    end

    test "approve and request_changes document the Idempotency-Key header (W2755)",
         %{spec: spec} do
      header = spec["components"]["parameters"]["IdempotencyKey"]

      assert header["name"] == "Idempotency-Key"
      assert header["in"] == "header"
      assert header["required"] == false
      assert header["description"] =~ Idempotent.bad_key_message()
      assert header["description"] =~ "24 hours"
      assert Nonces.valid_key?(header["example"])

      for path <- [@approve_path, @request_changes_path] do
        assert %{"$ref" => "#/components/parameters/IdempotencyKey"} in get_in(spec, [
                 "paths",
                 path,
                 "post",
                 "parameters"
               ])
      end

      request = spec["components"]["schemas"]["RequestReviewChangesRequest"]
      assert request["required"] == ["review_requested_at", "notes"]

      assert example(spec, @request_changes_path, "200")["data"]["review_status"] ==
               "changes_requested"
    end

    test "the capture documents an optional Idempotency-Key header (W3443)", %{spec: spec} do
      parameters = spec["components"]["parameters"]
      header = parameters["CaptureIdempotencyKey"]

      assert Map.take(header, ["name", "in", "required", "schema"]) ==
               Map.take(parameters["IdempotencyKey"], ["name", "in", "required", "schema"])

      assert header["required"] == false
      assert Nonces.valid_key?(header["example"])

      for fragment <- [
            Idempotent.bad_key_message(),
            "24 hours",
            "idempotency_key_reused"
          ] do
        assert header["description"] =~ fragment
      end

      operation = get_in(spec, ["paths", "/api/me/tasks", "post"])

      assert %{"$ref" => "#/components/parameters/CaptureIdempotencyKey"} in operation[
               "parameters"
             ]

      assert operation["description"] =~ "Idempotency-Key"
    end

    test "the approve description documents the canonical signing string", %{spec: spec} do
      description = get_in(spec, ["paths", @approve_path, "post", "description"])

      for fragment <- ["stride-approval-v1", "line feed", "DER", "P-256", "SHA-256", "`approve`"] do
        assert description =~ fragment
      end

      assert spec["components"]["schemas"]["SignatureRejected"]["properties"]["reason"]["enum"] ==
               ~w(missing invalid expired reused)
    end
  end

  describe "schema parity with DecisionJSON (W2758)" do
    setup do
      now = ~U[2026-11-19 12:00:00Z]
      board = %{id: 1, name: "Board"}
      task_summary = %{identifier: "W1", title: "T", priority: :high, agent: "A", board: board}

      base = %{
        since: now,
        task_id: 9,
        board_id: 1,
        summary: task_summary,
        actions: [:open_on_web],
        web_url: "https://example.test/boards/1/tasks/9",
        holds_up: 0,
        held_identifiers: []
      }

      details = %{
        review: %{
          verdicts: [%{section: :patterns, status: "passed"}],
          first_failed_note: nil,
          size: %{
            files: 2,
            files_unknown: false,
            changed_lines: 40,
            truncated: false,
            large_change: false
          }
        },
        released: %{reason: "Blocked", notification_id: 3},
        claim_expired: %{claimed_at: now, expired_at: now},
        hook_failed: %{exit_code: 1, duration_ms: 20},
        ready_empty: %{idle_agents: 1, backlog_count: 2}
      }

      items =
        for {kind, kind_details} <- details do
          Map.merge(base, %{id: "#{kind}:task:9", kind: kind, details: kind_details})
        end

      decisions = %{items: items, summary: %{waiting: 5, held_up: 0, agents_working: 1}}

      %{
        data: DecisionJSON.index(%{decisions: decisions}).data,
        queue: ReviewJSON.index(%{items: items}).data
      }
    end

    test "DecisionList and its parts list exactly the keys DecisionJSON renders, and require them all",
         %{spec: spec, data: data, queue: queue} do
      by_kind = Map.new(data.items, &{&1.kind, &1})
      item = by_kind["review"]

      pairs = [
        {data, "DecisionList"},
        {data.summary, "DecisionSummary"},
        {item, "DecisionItem"},
        {item.summary, "DecisionTaskSummary"},
        {item.summary.board, "DecisionBoard"},
        {hd(item.details.verdicts), "DecisionVerdict"},
        {item.details, "DecisionReviewDetails"},
        {item.details.size, "ReviewSize"},
        {by_kind["released"].details, "DecisionReleasedDetails"},
        {by_kind["claim_expired"].details, "DecisionClaimExpiredDetails"},
        {by_kind["hook_failed"].details, "DecisionHookFailedDetails"},
        {by_kind["ready_empty"].details, "DecisionReadyEmptyDetails"}
      ]

      for {rendered, name} <- pairs do
        assert rendered_keys(rendered) == schema_keys(spec, name), "#{name} keys differ"

        assert spec["components"]["schemas"][name]["required"] |> MapSet.new() ==
                 schema_keys(spec, name),
               "#{name} must require every key it lists"
      end

      assert queue == data.items
      assert schema_keys(spec, "DecisionListResponse") == MapSet.new(["data"])
      assert schema_keys(spec, "ReviewQueueResponse") == MapSet.new(["data"])
    end

    test "the kinds, actions, sections and priorities are the documented enums", %{spec: spec} do
      schemas = spec["components"]["schemas"]

      assert schemas["DecisionItem"]["properties"]["kind"]["enum"] ==
               ~w(review released claim_expired hook_failed ready_empty)

      assert schemas["DecisionItem"]["properties"]["actions"]["items"]["enum"] ==
               ~w(open_review approve request_changes open_on_web reply move_to_backlog view_attempt open_backlog)

      assert schemas["DecisionVerdict"]["properties"]["section"]["enum"] ==
               ~w(acceptance_criteria testing_strategy patterns security_considerations)

      assert schemas["DecisionTaskSummary"]["properties"]["priority"]["enum"] ==
               ecto_enum(:priority) ++ [nil]
    end

    test "both 403 examples match what the person-API fallback renders", %{spec: spec} do
      conn =
        FallbackController.call(
          Phoenix.ConnTest.build_conn(),
          {:error, {:plan_required, :mobile_app}}
        )

      for path <- ["/api/me/decisions", "/api/me/reviews"] do
        example =
          get_in(spec, ["paths", path, "get", "responses", "403", "content", "application/json"])

        assert Jason.decode!(conn.resp_body) == example["example"]
        assert example["schema"] == %{"$ref" => "#/components/schemas/PlanRequired"}
      end
    end
  end

  describe "schema parity with BoardJSON (W2759)" do
    setup do
      label = %Kanban.Labels.Label{id: 7, name: "mobile", color: :blue}

      task = %Task{
        id: 9,
        identifier: "W1",
        title: "T",
        type: :work,
        priority: :high,
        status: :open,
        needs_review: false,
        position: 0,
        parent_id: 5,
        labels: [label],
        acceptance_criteria: "a\nb",
        key_files: [],
        security_considerations: ["s"]
      }

      entry = %{
        board: %Kanban.Boards.Board{id: 1, name: "Board"},
        access: :owner,
        group: :workspace,
        workspace: %Kanban.Workspaces.Workspace{id: 3, name: "W", slug: "w"},
        counts: %{backlog: 1, ready: 0, doing: 0, review: 0, done: 0},
        idle_agents: 1
      }

      goal = %{id: 5, identifier: "G1", title: "G", done: 0, total: 1}
      page = %{tasks: [task], goals: [goal], total: 1, page: 1, per_page: 100, next_page: nil}
      column = %Kanban.Columns.Column{id: 81, name: "Backlog"}

      %{
        list: BoardJSON.index(%{boards: [entry]}),
        column: BoardJSON.column(%{board_id: 1, column: column, page: page}),
        promoted: BoardJSON.promoted(%{result: %{promoted: [task], already_ready: [5]}})
      }
    end

    test "the board schemas list exactly the keys BoardJSON renders, and require them all",
         %{spec: spec, list: list, column: column, promoted: promoted} do
      board = hd(list.data)
      card = hd(column.data.tasks)

      pairs = [
        {list, "MeBoardListResponse"},
        {board, "MeBoard"},
        {board.counts, "MeBoardCounts"},
        {column, "MeColumnPageResponse"},
        {column.data, "MeColumnPage"},
        {column.data.column, "MeColumnRef"},
        {card, "MeTaskCard"},
        {card.label, "MeCardLabel"},
        {hd(column.data.goals), "MeColumnGoal"},
        {promoted, "MePromoteResponse"},
        {promoted.data, "MePromoteResult"}
      ]

      for {rendered, name} <- pairs do
        assert rendered_keys(rendered) == schema_keys(spec, name), "#{name} keys differ"

        assert spec["components"]["schemas"][name]["required"] |> MapSet.new() ==
                 schema_keys(spec, name),
               "#{name} must require every key it lists"
      end

      # W3032: either list may be sent alone, so neither is required; the
      # 1-to-100 rule across both is checked by KanbanWeb.API.Me.PromoteParams.
      assert schema_keys(spec, "MePromoteRequest") ==
               MapSet.new(["task_ids", "goal_ids", "needs_review"])

      refute Map.has_key?(spec["components"]["schemas"]["MePromoteRequest"], "required")

      for list <- ["task_ids", "goal_ids"] do
        assert spec["components"]["schemas"]["MePromoteRequest"]["properties"][list]["maxItems"] ==
                 Kanban.Tasks.Promote.max_tasks()
      end
    end

    test "the enums are the values the app can receive", %{spec: spec} do
      schemas = spec["components"]["schemas"]

      assert schemas["MeTaskCard"]["properties"]["priority"]["enum"] == ecto_enum(:priority)
      assert schemas["MeTaskCard"]["properties"]["status"]["enum"] == ecto_enum(:status)
      assert schemas["MeTaskCard"]["properties"]["type"]["enum"] == ecto_enum(:type) -- ["goal"]

      assert schemas["MeCardLabel"]["properties"]["color"]["enum"] ==
               Kanban.Labels.Label |> Ecto.Enum.values(:color) |> Enum.map(&Atom.to_string/1)

      assert schemas["MeBoard"]["properties"]["access"]["enum"] ==
               ~w(owner modify read_only)

      assert Kanban.Boards.BoardUser |> Ecto.Enum.values(:access) |> Enum.sort() ==
               Enum.sort([:owner, :modify, :read_only])

      assert schemas["MeBoard"]["properties"]["group"]["enum"] == ~w(workspace personal shared)
    end

    test "the refusal examples match what the person-API fallback renders", %{spec: spec} do
      promote = get_in(spec, ["paths", "/api/me/boards/{id}/promote", "post", "responses"])

      rendered = fn error ->
        Phoenix.ConnTest.build_conn() |> FallbackController.call(error) |> Map.get(:resp_body)
      end

      examples = [
        {["403", "forbidden"], {:error, :forbidden}},
        {["403", "planRequired"], {:error, {:plan_required, :mobile_app}}},
        {["422", "emptyTaskIds"], {:error, :empty_selection}},
        {["422", "notPromotable"], {:error, {:not_promotable, [4813]}}},
        {["422", "wipLimitReached"], {:error, :wip_limit_reached}},
        {["422", "noReadyColumn"], {:error, :no_ready_column}}
      ]

      for {[status, name], error} <- examples do
        example =
          get_in(promote, [status, "content", "application/json", "examples", name, "value"])

        assert error |> rendered.() |> Jason.decode!() == example, "#{status} #{name} differs"
      end

      conflict = get_in(promote, ["409", "content", "application/json", "example"])
      assert {:error, :conflict} |> rendered.() |> Jason.decode!() == conflict

      for path <- ["/api/me/boards", "/api/me/boards/{id}/columns/{name}"] do
        example =
          get_in(spec, ["paths", path, "get", "responses", "403", "content", "application/json"])

        plan_required = {:error, {:plan_required, :mobile_app}}
        assert plan_required |> rendered.() |> Jason.decode!() == example["example"]
      end
    end
  end

  describe "schema parity with Me.TaskJSON (W2760)" do
    setup do
      column = %Kanban.Columns.Column{id: 81, name: "Ready", board_id: 1}

      task = %Task{
        id: 9,
        identifier: "W1",
        title: "T",
        type: :work,
        priority: :high,
        status: :open,
        needs_review: false,
        position: 0,
        labels: [],
        column: column,
        description: "d",
        acceptance_criteria: "a\nb",
        key_files: [%Kanban.Schemas.Task.KeyFile{file_path: "lib/a.ex", note: "n", position: 0}],
        security_considerations: ["s"],
        created_via: :mobile,
        archived_at: nil
      }

      comment = %Kanban.Tasks.TaskComment{
        id: 3,
        task_id: 9,
        content: "c",
        author: nil,
        author_agent_name: nil,
        mentioned_user_ids: [],
        inserted_at: ~U[2026-11-20 09:00:00Z],
        updated_at: ~U[2026-11-20 09:00:00Z]
      }

      %{
        show:
          Me.TaskJSON.show(%{
            task: task,
            comments: [comment],
            has_more: true,
            attachments: [task_attachment()]
          }),
        comment: Me.TaskJSON.comment(%{comment: comment}),
        moved: Me.TaskJSON.moved(%{result: %{task: task, moved: true}})
      }
    end

    test "the task schemas list exactly the keys Me.TaskJSON renders, and require all but the optional ones",
         %{spec: spec, show: show, comment: comment, moved: moved} do
      pairs = [
        {show, "MeTaskDetailResponse"},
        {show.data, "MeTaskDetail"},
        {show.data.column, "MeColumnRef"},
        {hd(show.data.key_files), "MeKeyFile"},
        {hd(show.data.comments), "TaskComment"},
        {hd(show.data.attachments), "MeTaskAttachment"},
        {comment, "TaskCommentEnvelope"},
        {moved, "MeMoveToBacklogResponse"},
        {moved.data, "MeMoveToBacklogResult"},
        {moved.data.task, "MeTaskCard"}
      ]

      for {rendered, name} <- pairs do
        assert rendered_keys(rendered) == schema_keys(spec, name), "#{name} keys differ"

        assert spec["components"]["schemas"][name]["required"] |> MapSet.new() ==
                 required_keys(spec, name),
               "#{name} must require every key it lists but the optional ones"
      end

      assert schema_keys(spec, "MeCommentRequest") == MapSet.new(["content"])

      assert schema_keys(spec, "MeCaptureRequest") ==
               MapSet.new(["board_id", "type", "title", "description"])

      assert spec["components"]["schemas"]["MeCaptureRequest"]["required"] ==
               ["board_id", "type", "title"]
    end

    test "the enums are the values the app can receive", %{spec: spec} do
      schemas = spec["components"]["schemas"]
      detail = schemas["MeTaskDetail"]["properties"]

      assert detail["priority"]["enum"] == ecto_enum(:priority)
      assert detail["status"]["enum"] == ecto_enum(:status)
      assert detail["type"]["enum"] == ecto_enum(:type)
      assert detail["created_via"]["enum"] == ecto_enum(:created_via) ++ [nil]

      assert schemas["MeCaptureRequest"]["properties"]["type"]["enum"] ==
               ecto_enum(:type) -- ["goal"]

      assert schemas["MeTaskRefusal"]["properties"]["error"]["enum"] ==
               ~w(not_movable no_backlog_column wip_limit_reached move_failed)
    end

    test "the refusal examples match what the person-API fallback renders", %{spec: spec} do
      rendered = fn error ->
        Phoenix.ConnTest.build_conn() |> FallbackController.call(error) |> Map.get(:resp_body)
      end

      example = fn path, method, status, name ->
        content = ["paths", path, method, "responses", status, "content", "application/json"]

        case name do
          nil -> get_in(spec, content ++ ["example"])
          name -> get_in(spec, content ++ ["examples", name, "value"])
        end
      end

      move = "/api/me/tasks/{id}/move_to_backlog"
      capture = "/api/me/tasks"
      blank = {%{}, %{t: :string}} |> Ecto.Changeset.cast(%{}, [:t])

      examples = [
        {{move, "post", "403", "forbidden"}, {:error, :forbidden}},
        {{move, "post", "403", "planRequired"}, {:error, {:plan_required, :mobile_app}}},
        {{move, "post", "409", nil}, {:error, :conflict}},
        {{move, "post", "422", "notMovable"}, {:error, :not_movable}},
        {{move, "post", "422", "noBacklogColumn"}, {:error, :no_backlog_column}},
        {{move, "post", "422", "wipLimitReached"}, {:error, :backlog_wip_limit_reached}},
        {{move, "post", "422", "moveFailed"}, {:error, :move_failed}},
        {{capture, "post", "403", "forbidden"}, {:error, :forbidden}},
        {{capture, "post", "409", nil}, {:error, :idempotency_key_reused}},
        {{capture, "post", "422", "noBacklogColumn"}, {:error, :no_backlog_column}},
        {{capture, "post", "422", "wipLimitReached"}, {:error, :backlog_wip_limit_reached}},
        {{capture, "post", "422", "goalRefused"},
         {:error,
          {:in_device_locale,
           Ecto.Changeset.add_error(blank, :type, "is invalid", validation: :inclusion)}}},
        {{capture, "post", "422", "blankTitle"},
         {:error, {:in_device_locale, Ecto.Changeset.add_error(blank, :title, "can't be blank")}}},
        {{"/api/me/tasks/{id}", "get", "403", nil}, {:error, {:plan_required, :mobile_app}}},
        {{"/api/me/tasks/{id}", "get", "404", nil}, {:error, :not_found}},
        {{"/api/me/tasks/{id}/comments", "post", "403", nil},
         {:error, {:plan_required, :mobile_app}}},
        {{"/api/me/tasks/{id}/comments", "post", "422", nil},
         {:error,
          {:in_device_locale,
           Ecto.Changeset.add_error(blank, :content, "can't be blank", validation: :required)}}}
      ]

      for {{path, method, status, name} = where, error} <- examples do
        assert error |> rendered.() |> Jason.decode!() == example.(path, method, status, name),
               "#{inspect(where)} differs"
      end
    end
  end

  describe "the photo upload (W3444)" do
    @photo_path "/api/me/tasks/{id}/attachments"

    test "the attachment schemas list exactly the keys Me.AttachmentJSON renders, and require all but the optional one",
         %{spec: spec} do
      created = Me.AttachmentJSON.create(%{attachment: task_attachment()})
      schemas = spec["components"]["schemas"]

      for {rendered, name} <- [
            {created, "MeTaskAttachmentResponse"},
            {created.data, "MeTaskAttachment"}
          ] do
        assert rendered_keys(rendered) == schema_keys(spec, name)
        assert MapSet.new(schemas[name]["required"]) == required_keys(spec, name)
      end
    end

    test "it takes one required binary file as multipart, and nothing as JSON", %{spec: spec} do
      body = get_in(spec, ["paths", @photo_path, "post", "requestBody"])

      assert body["required"]
      assert %{"multipart/form-data" => %{"schema" => schema}} = body["content"]
      assert map_size(body["content"]) == 1
      assert schema["required"] == ["file"]
      assert %{"file" => %{"type" => "string", "format" => "binary"}} = schema["properties"]
    end

    test "every refusal's example is what the fallback answers, with its status", %{spec: spec} do
      for {status, name, error} <- photo_refusals() do
        conn = FallbackController.call(Phoenix.ConnTest.build_conn(), {:error, error})

        assert Integer.to_string(conn.status) == status
        assert Jason.decode!(conn.resp_body) == photo_example(spec, status, name)
      end
    end

    test "every code a refusal about the file has is in the schema, and no other", %{spec: spec} do
      codes =
        for {status, _name, {:attachment, reason}} <- photo_refusals(),
            status not in ["403", "409"] do
          {_status, %{error: code}} = Me.AttachmentRefusal.answer(reason)
          code
        end

      invalid_name = Ecto.Changeset.change({%{}, %{}})
      {_status, %{error: invalid_file}} = Me.AttachmentRefusal.answer(invalid_name)
      {_status, %{error: unreadable}} = Me.AttachmentRefusal.answer(:unreadable)

      assert Enum.sort([invalid_file, unreadable | codes]) ==
               Enum.sort(
                 spec["components"]["schemas"]["MeAttachmentRefusal"]["properties"]["error"][
                   "enum"
                 ]
               )
    end

    test "it documents an optional Idempotency-Key and its limits", %{spec: spec} do
      parameters = spec["components"]["parameters"]
      header = parameters["AttachmentIdempotencyKey"]
      operation = get_in(spec, ["paths", @photo_path, "post"])

      assert Map.take(header, ["name", "in", "required", "schema"]) ==
               Map.take(parameters["IdempotencyKey"], ["name", "in", "required", "schema"])

      assert Nonces.valid_key?(header["example"])
      assert header["description"] =~ Idempotent.bad_key_message()
      assert header["description"] =~ "24 hours"

      assert %{"$ref" => "#/components/parameters/AttachmentIdempotencyKey"} in operation[
               "parameters"
             ]

      {_status, %{error: cut_off}} = Me.AttachmentRefusal.answer(:incomplete)
      assert operation["description"] =~ "400 #{cut_off}"
      assert operation["description"] =~ "26,214,400 bytes"
      assert Kanban.Attachments.Limits.max_file_bytes() == 26_214_400

      %{id_limit: uploads} = Kanban.RateLimit.__limits__(:attachment_upload)
      assert operation["responses"]["429"]["description"] =~ "more than #{uploads} photo uploads"
    end

    # The status, the example's name when the status has several, and the error.
    defp photo_refusals do
      [
        {"403", "forbidden", {:attachment, :unauthorized}},
        {"403", "attachmentsPlanRequired", {:attachment, {:plan_required, :attachments}}},
        {"403", "planRequired", {:plan_required, :mobile_app}},
        {"404", nil, :not_found},
        {"409", nil, {:attachment, :idempotency_key_reused}},
        {"413", nil, {:attachment, :too_large}},
        {"415", nil, {:attachment, :not_multipart}},
        {"422", "fileMissing", {:attachment, :file_missing}},
        {"422", "oneFileOnly", {:attachment, :one_file_only}},
        {"422", "empty", {:attachment, :empty}},
        {"422", "typeNotAllowed", {:attachment, :type_not_allowed}},
        {"422", "typeMismatch", {:attachment, :type_mismatch}},
        {"422", "tooManyFiles", {:attachment, :too_many_files}},
        {"422", "quotaExceeded", {:attachment, {:quota_exceeded, 0}}},
        {"503", nil, {:attachment, :storage_unavailable}}
      ]
    end

    defp photo_example(spec, status, name) do
      content =
        get_in(
          spec,
          ["paths", @photo_path, "post", "responses", status, "content", "application/json"]
        )

      if name, do: content["examples"][name]["value"], else: content["example"]
    end
  end

  describe "the app's attachments (W3445)" do
    @download_path "/api/me/tasks/{id}/attachments/{attachment_id}"

    test "every new field is optional, so version 1.0 of the apps keeps decoding", %{spec: spec} do
      schemas = spec["components"]["schemas"]

      for {name, key} <- [
            {"MeTaskDetail", "attachments"},
            {"ReviewTask", "attachments"},
            {"MeTaskAttachment", "uploaded_by_name"}
          ] do
        assert is_map_key(schemas[name]["properties"], key)
        refute key in schemas[name]["required"]
      end

      # Both lists hold the object an upload is answered with.
      item = %{"$ref" => "#/components/schemas/MeTaskAttachment"}
      assert schemas["MeTaskDetail"]["properties"]["attachments"]["items"] == item
      assert schemas["ReviewTask"]["properties"]["attachments"]["items"] == item
    end

    test "the download has the agents' headers and body", %{spec: spec} do
      download = get_in(spec, ["paths", @download_path, "get"])
      agents = get_in(spec, ["paths", "/api/tasks/{id}/attachments/{attachment_id}", "get"])

      assert download["security"] == [%{"deviceAuth" => []}]
      assert download["responses"]["200"] == agents["responses"]["200"]
      assert map_size(download["responses"]["200"]["content"]) == 1
    end

    test "every refusal's example is what the fallback answers, with its status", %{spec: spec} do
      for {status, name, error} <- [
            {"403", "attachmentsPlanRequired", {:attachment, {:plan_required, :attachments}}},
            {"403", "planRequired", {:plan_required, :mobile_app}},
            {"404", nil, :not_found},
            {"503", nil, {:attachment, :storage_unavailable}}
          ] do
        conn = FallbackController.call(Phoenix.ConnTest.build_conn(), {:error, error})

        content =
          get_in(
            spec,
            ["paths", @download_path, "get", "responses", status, "content", "application/json"]
          )

        example = if name, do: content["examples"][name]["value"], else: content["example"]

        assert Integer.to_string(conn.status) == status
        assert Jason.decode!(conn.resp_body) == example
      end
    end

    test "the documented limit is the one the route has", %{spec: spec} do
      %{id_limit: downloads} = Kanban.RateLimit.__limits__(:attachment_download)

      assert get_in(spec, ["paths", @download_path, "get", "responses", "429", "description"]) =~
               "more than #{downloads} attachment downloads"
    end
  end

  # A task's file, with who added it loaded, as the app's answers render it.
  defp task_attachment do
    %Kanban.Attachments.TaskAttachment{
      id: 731,
      task_id: 9,
      filename: "photo.jpg",
      content_type: "image/jpeg",
      byte_size: 3,
      sha256: String.duplicate("a", 64),
      uploaded_by: nil,
      inserted_at: ~N[2026-12-30 14:05:09]
    }
  end

  describe "schema parity with AgentJSON (W2761)" do
    setup do
      agent = %Kanban.Agents.Agent{
        name: "Claude",
        owner_key: "12",
        owner: %{id: 12, name: "Sam", email: "sam@example.test"},
        status: :working,
        stuck: false,
        dormant: false,
        last_active_at: ~N[2026-11-20 09:00:00],
        current_task: %{identifier: "W1", title: "T"},
        current_tasks: [
          %{
            identifier: "W1",
            title: "T",
            column: :doing,
            claimed_at: ~U[2026-11-20 09:00:00Z],
            user_wait: %{kind: :permission, started_at: ~U[2026-11-20 09:04:00Z]}
          }
        ],
        between_tasks: [%{activity: "after_goal", last_signal_at: ~U[2026-11-20 09:05:00Z]}],
        today: 1,
        last_7d: 2,
        via: ["stride:task-runner"]
      }

      goal = %Task{
        id: 4,
        identifier: "G1",
        title: "G",
        type: :goal,
        status: :in_progress,
        after_goal_status: :pending,
        after_goal_result: %{"exit_code" => 1, "output" => "o", "duration_ms" => 5}
      }

      entry = %{
        goal: goal,
        board_id: 1,
        counts: %{total: 2, completed: 1, doing: 1, review: 0, blocked: 0},
        hook_failed: true
      }

      %{
        overview: %{agents: [agent], goals: [entry]},
        index: AgentJSON.index(%{overview: %{agents: [agent], goals: [entry]}, device: nil}),
        after_goal: AgentJSON.after_goal(%{goal: goal})
      }
    end

    test "the agent schemas list exactly the keys AgentJSON renders, and require all but the optional",
         %{spec: spec, index: index, after_goal: after_goal} do
      [agent] = index.data.agents
      [goal] = index.data.goals

      pairs = [
        {index, "MeAgentsResponse"},
        {index.data, "MeAgents"},
        {agent, "MeAgent"},
        {agent.owner, "MeAgentOwner"},
        {agent.current_task, "MeAgentCurrentTask"},
        {index.data.signal_minutes, "MeAgentSignalMinutes"},
        {hd(agent.current_tasks), "MeAgentHeldTask"},
        {hd(agent.current_tasks).waiting, "MeAgentWait"},
        {hd(agent.between_tasks), "MeAgentBetweenTask"},
        {goal, "MeAgentGoal"},
        {goal.counts, "MeAgentGoalCounts"},
        {after_goal, "MeAfterGoalResponse"},
        {after_goal.data, "MeAfterGoalAttempt"}
      ]

      for {rendered, name} <- pairs do
        assert rendered_keys(rendered) == schema_keys(spec, name), "#{name} keys differ"

        assert spec["components"]["schemas"][name]["required"] |> MapSet.new() ==
                 required_keys(spec, name),
               "#{name} must require every key it lists but its @optional_keys"
      end

      refute Map.has_key?(after_goal.data, :output)
      refute Map.has_key?(agent.owner, :email)
    end

    test "a roster saved before the optional keys still matches the contract (W3365, W3440)",
         %{spec: spec, index: index} do
      ref = %{"$ref" => "#/components/schemas/MeAgentsResponse"}
      body = index |> Jason.encode!() |> Jason.decode!()
      agents = ["data", "agents", Access.all()]

      saved =
        body
        |> update_in(["data"], &Map.drop(&1, @optional_keys["MeAgents"]))
        |> update_in(agents, &Map.drop(&1, @optional_keys["MeAgent"]))
        |> update_in(
          agents ++ ["current_tasks", Access.all()],
          &Map.drop(&1, @optional_keys["MeAgentHeldTask"])
        )

      assert %{"data" => %{"agents" => [%{"current_tasks" => [held]} = agent]} = data} = saved
      assert data |> Map.keys() |> Enum.sort() == ~w(agents goals)
      refute Enum.any?(~w(idle_until live_reporting signal), &Map.has_key?(agent, &1))
      assert held |> Map.keys() |> Enum.sort() == ~w(claimed_at column identifier title)

      for value <- [body, saved] do
        assert KanbanWeb.OpenApiSchemaValidator.validate(value, ref, spec, strict: true) == :ok
      end
    end

    test "the answer matches the schema with and without live data, in each signal state (W3440)",
         %{spec: spec, overview: overview} do
      [%{current_tasks: [task]} = agent] = overview.agents
      at = ~U[2026-11-20 09:04:00Z]

      live = %{
        via: "stride:task-runner",
        step: "implementation",
        step_started_at: at,
        last_signal_at: at,
        user_wait: nil
      }

      agents = [
        {:active, %{}},
        {:quiet, %{column: :review, step: "review_gate"}},
        {:silent, %{}},
        {:failed, %{failed: true, last_hook_outcome: %{hook: "after_doing", state: "failed"}}},
        {:waiting_for_you,
         %{last_signal_at: nil, user_wait: %{kind: :question, started_at: nil}}},
        {nil, %{step: nil, step_started_at: nil, last_signal_at: nil}}
      ]

      overview = %{
        overview
        | agents:
            for {signal, fields} <- agents do
              held = task |> Map.merge(live) |> Map.merge(fields) |> Map.put(:signal, signal)
              %{agent | signal: signal, current_tasks: [held]}
            end
      }

      json =
        %{overview: overview, device: nil}
        |> AgentJSON.index()
        |> Jason.encode!()
        |> Jason.decode!()

      ref = %{"$ref" => "#/components/schemas/MeAgentsResponse"}
      assert KanbanWeb.OpenApiSchemaValidator.validate(json, ref, spec, strict: true) == :ok

      # The list of states is whole: each one is in an agent above.
      schemas = spec["components"]["schemas"]
      states = Enum.map(json["data"]["agents"], & &1["signal"])
      assert schemas["MeAgent"]["properties"]["signal"]["enum"] == states
      assert schemas["MeAgentHeldTask"]["properties"]["signal"]["enum"] == states
    end

    test "the response matches the OpenAPI contract for an old and a new version",
         %{spec: spec, overview: overview} do
      [agent] = overview.agents
      [task] = agent.current_tasks
      live = Map.merge(task, %{id: 1, step: "planner", live_reporting: true})
      overview = %{overview | agents: [%{agent | current_tasks: [live]}]}

      for {version, title} <- [{"1.0.0", "Planning · T"}, {"1.1.0", "T"}] do
        device = %{platform: :android, app_version: version, locale: "en", user_id: 7}
        body = AgentJSON.index(%{overview: overview, device: device})

        json = body |> Jason.encode!() |> Jason.decode!()
        ref = %{"$ref" => "#/components/schemas/MeAgentsResponse"}

        assert [%{current_task: %{title: ^title}}] = body.data.agents
        assert KanbanWeb.OpenApiSchemaValidator.validate(json, ref, spec) == :ok
      end
    end

    test "the rows of agents with no task in Doing match the contract too",
         %{spec: spec, overview: overview} do
      [%{current_tasks: [task]} = agent] = overview.agents
      idle = %{agent | status: :idle, current_task: nil, current_tasks: [], between_tasks: []}
      session = %{activity: "after_review", last_signal_at: DateTime.utc_now()}
      waiting = Map.merge(task, %{id: 1, column: :review})

      agents = [
        %{idle | status: :waiting, current_tasks: [waiting]},
        %{idle | between_tasks: [session]},
        %{idle | today: 3},
        %{idle | today: 0}
      ]

      for version <- ["1.0.0", "1.1.0"] do
        device = %{platform: :ios, app_version: version, locale: "en", user_id: 7}
        body = AgentJSON.index(%{overview: %{overview | agents: agents}, device: device})
        json = body |> Jason.encode!() |> Jason.decode!()
        ref = %{"$ref" => "#/components/schemas/MeAgentsResponse"}

        texts = Enum.reject(body.data.agents, &is_nil(&1.current_task))
        assert length(texts) == if(version == "1.0.0", do: 3, else: 0)
        assert KanbanWeb.OpenApiSchemaValidator.validate(json, ref, spec) == :ok
      end
    end

    test "the enums are the values the app can receive", %{spec: spec} do
      schemas = spec["components"]["schemas"]

      assert schemas["MeAgent"]["properties"]["status"]["enum"] == ~w(working waiting idle)
      assert schemas["MeAgentHeldTask"]["properties"]["column"]["enum"] == ~w(doing review)
      assert schemas["MeAgentWait"]["properties"]["kind"]["enum"] == UserWait.kinds()
      assert schemas["MeAgentGoal"]["properties"]["status"]["enum"] == ecto_enum(:status)

      assert schemas["MeAfterGoalAttempt"]["properties"]["status"]["enum"] ==
               ecto_enum(:after_goal_status) ++ [nil]
    end

    test "the refusal examples match what the person-API fallback renders", %{spec: spec} do
      rendered = fn error ->
        Phoenix.ConnTest.build_conn() |> FallbackController.call(error) |> Map.get(:resp_body)
      end

      example = fn path, status ->
        get_in(spec, [
          "paths",
          path,
          "get",
          "responses",
          status,
          "content",
          "application/json",
          "example"
        ])
      end

      examples = [
        {{"/api/me/agents", "403"}, {:error, {:plan_required, :mobile_app}}},
        {{"/api/me/goals/{id}/after_goal", "403"}, {:error, {:plan_required, :mobile_app}}},
        {{"/api/me/goals/{id}/after_goal", "404"}, {:error, :not_found}}
      ]

      for {{path, status} = where, error} <- examples do
        assert error |> rendered.() |> Jason.decode!() == example.(path, status),
               "#{inspect(where)} differs"
      end
    end
  end

  describe "schema parity with GoalJSON (W2762)" do
    setup do
      goal = %Task{id: 4, identifier: "G1", title: "G", type: :goal, status: :in_progress}

      entry = %{
        goal: goal,
        board: %{id: 1, name: "Board"},
        target: %Kanban.Targets.DeliveryTarget{id: 3, name: "Launch"},
        counts: %{total: 2, completed: 1, doing: 1, review: 0, blocked: 0},
        waiting_on_you: 1,
        hook_failed: false
      }

      task = %Task{
        id: 5,
        identifier: "W1",
        title: "T",
        type: :work,
        status: :in_progress,
        needs_review: false
      }

      task_entry = %{
        task: task,
        agent: "Claude",
        reviewable: false,
        in_column_since: ~U[2026-11-20 09:00:00Z]
      }

      result = %{
        goals: [entry],
        filter: :open,
        filters: %{open: 1, done: 0, no_target: 0},
        page: 1,
        per_page: 100,
        total: 1,
        next_page: nil
      }

      detail = %{
        goal: entry,
        agents: ["Claude"],
        archived_done: 0,
        groups: [%{status: :doing, tasks: [task_entry]}]
      }

      %{index: GoalJSON.index(%{result: result}), show: GoalJSON.show(%{detail: detail})}
    end

    test "the goal schemas list exactly the keys GoalJSON renders, and require them all",
         %{spec: spec, index: index, show: show} do
      [goal] = index.data.goals
      [group] = show.data.groups
      [task] = group.tasks

      pairs = [
        {index, "MeGoalListResponse"},
        {index.data, "MeGoalList"},
        {index.data.filters, "MeGoalFilterCounts"},
        {goal, "MeGoal"},
        {goal.board, "MeGoalBoard"},
        {goal.target, "MeGoalTarget"},
        {goal.counts, "MeAgentGoalCounts"},
        {show, "MeGoalDetailResponse"},
        {show.data, "MeGoalDetail"},
        {group, "MeGoalTaskGroup"},
        {task, "MeGoalTask"}
      ]

      for {rendered, name} <- pairs do
        assert rendered_keys(rendered) == schema_keys(spec, name), "#{name} keys differ"

        assert spec["components"]["schemas"][name]["required"] |> MapSet.new() ==
                 schema_keys(spec, name),
               "#{name} must require every key it lists"
      end
    end

    test "the enums are the values the app can receive", %{spec: spec} do
      schemas = spec["components"]["schemas"]
      filters = ~w(open done no_target)

      assert schemas["MeGoal"]["properties"]["status"]["enum"] == ecto_enum(:status)
      assert schemas["MeGoalTask"]["properties"]["status"]["enum"] == ecto_enum(:status)
      assert schemas["MeGoalTask"]["properties"]["type"]["enum"] == ecto_enum(:type)

      assert schemas["MeGoalTaskGroup"]["properties"]["status"]["enum"] ==
               ~w(backlog ready doing review done)

      assert schemas["MeGoalList"]["properties"]["filter"]["enum"] == filters

      assert get_in(spec, ["paths", "/api/me/goals", "get", "parameters"])
             |> Enum.find(&(&1["name"] == "filter"))
             |> get_in(["schema", "enum"]) == filters

      for filter <- filters, do: assert({:ok, _} = Kanban.Tasks.parse_goal_filter(filter))
    end

    test "the refusal examples match what the person-API fallback renders", %{spec: spec} do
      rendered = fn error ->
        Phoenix.ConnTest.build_conn() |> FallbackController.call(error) |> Map.get(:resp_body)
      end

      example = fn path, status ->
        get_in(spec, [
          "paths",
          path,
          "get",
          "responses",
          status,
          "content",
          "application/json",
          "example"
        ])
      end

      examples = [
        {{"/api/me/goals", "403"}, {:error, {:plan_required, :mobile_app}}},
        {{"/api/me/goals", "422"}, Kanban.Tasks.parse_goal_filter("bogus")},
        {{"/api/me/goals/{id}", "403"}, {:error, {:plan_required, :mobile_app}}},
        {{"/api/me/goals/{id}", "404"}, {:error, :not_found}}
      ]

      for {{path, status} = where, error} <- examples do
        assert error |> rendered.() |> Jason.decode!() == example.(path, status),
               "#{inspect(where)} differs"
      end
    end
  end

  describe "following a goal's progress (W3446)" do
    @follow_path "/api/me/goals/{id}/follow"

    defp follow_content(spec, method, status) do
      get_in(spec, [
        "paths",
        @follow_path,
        method,
        "responses",
        status,
        "content",
        "application/json"
      ])
    end

    test "the follow schemas list exactly the keys GoalJSON renders, and require them all",
         %{spec: spec} do
      follower = %GoalProgressFollower{
        goal_id: 4790,
        started_at: ~U[2026-12-31 09:15:00Z],
        activity_token: "never rendered",
        environment: :production
      }

      body = GoalJSON.follow(%{follower: follower})
      required = spec["components"]["schemas"]["MeGoalFollow"]["required"]

      assert rendered_keys(body) == schema_keys(spec, "MeGoalFollowResponse")
      assert rendered_keys(body.data) == schema_keys(spec, "MeGoalFollow")
      assert MapSet.new(required) == schema_keys(spec, "MeGoalFollow")

      assert body |> Jason.encode!() |> Jason.decode!() ==
               follow_content(spec, "post", "200")["example"]
    end

    test "the fields, the enums and the token's limit are the ones the server takes",
         %{spec: spec} do
      schemas = spec["components"]["schemas"]
      follow = schemas["MeGoalFollowRequest"]["properties"]
      replace = schemas["MeGoalFollowTokenRequest"]["properties"]
      environments = GoalProgressFollower |> Ecto.Enum.dump_values(:environment)

      changeset =
        GoalProgressFollower.activity_changeset(%GoalProgressFollower{}, %{
          activity_token: String.duplicate("a", 4097)
        })

      {_message, opts} = changeset.errors[:activity_token]

      assert Map.keys(follow) == ["activity_token", "environment"]
      assert Map.keys(replace) == ["activity_token", "environment"]
      assert follow["environment"]["enum"] == environments ++ [nil]
      assert replace["environment"]["enum"] == environments
      assert follow["activity_token"]["maxLength"] == opts[:count]
      assert replace["activity_token"]["maxLength"] == opts[:count]

      assert schemas["MeGoalFollowRefusal"]["properties"]["error"]["enum"] ==
               ~w(too_many_followed_goals goal_finished)
    end

    test "the refusal examples match what the person-API fallback renders", %{spec: spec} do
      {403, plan} = fallback_body({:plan_required, :mobile_app})
      {404, not_found} = fallback_body(:not_found)
      refusals = follow_content(spec, "post", "422")["examples"]

      follower = %GoalProgressFollower{}
      no_fields = GoalProgressFollower.activity_changeset(follower, %{})
      no_token = GoalProgressFollower.activity_changeset(follower, %{environment: "sandbox"})

      assert fallback_body(:too_many_followed_goals) ==
               {422, refusals["tooManyFollowedGoals"]["value"]}

      assert fallback_body(:goal_finished) == {422, refusals["goalFinished"]["value"]}

      assert fallback_body({:in_device_locale, no_fields}) ==
               {422, refusals["missingToken"]["value"]}

      assert fallback_body({:in_device_locale, no_token}) ==
               {422, follow_content(spec, "put", "422")["example"]}

      assert follow_content(spec, "post", "403")["example"] == plan
      assert follow_content(spec, "put", "403")["example"] == plan
      assert follow_content(spec, "delete", "403")["example"] == plan
      assert follow_content(spec, "post", "404")["example"] == not_found
      assert follow_content(spec, "put", "404")["example"] == not_found
      assert follow_content(spec, "delete", "404")["example"] == not_found
    end
  end

  describe "schema parity with TargetJSON (W2763)" do
    setup do
      target = %Kanban.Targets.DeliveryTarget{id: 3, name: "Launch", target_date: ~D[2026-12-15]}
      predecessor = %Kanban.Targets.DeliveryTarget{id: 2, name: "Platform"}
      goal = %Task{id: 4, identifier: "G1", title: "G", type: :goal, status: :in_progress}

      row = %{
        target: target,
        status: :at_risk,
        estimated_completion_date: ~D[2026-12-19],
        goal_count: 1,
        completed: 6,
        total: 20,
        owner: true,
        can_open: true,
        depends_on: [
          %{target: predecessor, status: :on_track, estimated_completion_date: ~D[2026-12-18]}
        ],
        hidden_dependency_count: 1
      }

      goal_entry = %{
        goal: goal,
        board: %{id: 1, name: "Board"},
        target: target,
        counts: %{total: 2, completed: 1, doing: 1, review: 0, blocked: 0},
        waiting_on_you: 0,
        hook_failed: false
      }

      risk = %{
        slipped: %{estimate: ~D[2026-12-19], target_date: ~D[2026-12-15]},
        stalled: [%{goal: goal, agents: [%{name: "Claude", reasons: [:stuck, :dormant]}]}],
        waiting_on: %{target_id: 2, name: "Platform", estimate: ~D[2026-12-18]}
      }

      detail = %{target: row, goals: [goal_entry], risk: risk}

      %{
        row: row,
        index: TargetJSON.index(%{targets: [row]}),
        show: TargetJSON.show(%{detail: detail})
      }
    end

    test "the target schemas list exactly the keys TargetJSON renders, and require them all",
         %{spec: spec, index: index, show: show} do
      [row] = index.data.targets
      risk = show.data.risk
      [stalled] = risk.stalled
      [agent] = stalled.agents
      [dependency] = row.depends_on

      pairs = [
        {index, "MeTargetListResponse"},
        {index.data, "MeTargetList"},
        {row, "MeTarget"},
        {show, "MeTargetDetailResponse"},
        {show.data, "MeTargetDetail"},
        {show.data.target, "MeTarget"},
        {risk, "MeTargetRisk"},
        {risk.slipped, "MeTargetSlip"},
        {risk.waiting_on, "MeTargetWaitingOn"},
        {dependency, "MeTargetDependency"},
        {stalled, "MeTargetStalledGoal"},
        {agent, "MeTargetStalledAgent"}
      ]

      for {rendered, name} <- pairs do
        assert rendered_keys(rendered) == schema_keys(spec, name), "#{name} keys differ"

        assert spec["components"]["schemas"][name]["required"] |> MapSet.new() ==
                 required_keys(spec, name),
               "#{name} must require every key it lists but its optional ones"
      end

      assert TargetJSON.risk(nil) == nil
    end

    test "target rows carry can_open as the contract says",
         %{spec: spec, row: row, index: index, show: show} do
      schema = spec["components"]["schemas"]["MeTarget"]

      assert schema["properties"]["can_open"]["type"] == "boolean"
      refute "can_open" in schema["required"]

      assert [%{can_open: true}] = index.data.targets
      assert %{can_open: true} = show.data.target
      assert %{can_open: false} = TargetJSON.target(%{row | can_open: false})

      # A program's member-target row has none, and renders without the key.
      refute row |> Map.delete(:can_open) |> TargetJSON.target() |> Map.has_key?(:can_open)
    end

    test "target JSON includes depends_on and hidden_dependency_count",
         %{spec: spec, row: row, index: index, show: show} do
      schema = spec["components"]["schemas"]["MeTarget"]

      assert schema["properties"]["depends_on"]["items"]["$ref"] ==
               "#/components/schemas/MeTargetDependency"

      assert schema["properties"]["hidden_dependency_count"]["type"] == "integer"
      refute "depends_on" in schema["required"]
      refute "hidden_dependency_count" in schema["required"]

      expected = [
        %{id: 2, name: "Platform", status: :on_track, estimated_completion_date: ~D[2026-12-18]}
      ]

      assert [%{depends_on: ^expected, hidden_dependency_count: 1}] = index.data.targets
      assert %{depends_on: ^expected, hidden_dependency_count: 1} = show.data.target

      # A program's member-target row has neither, and renders without them.
      member = row |> Map.drop([:depends_on, :hidden_dependency_count]) |> TargetJSON.target()
      refute Map.has_key?(member, :depends_on)
      refute Map.has_key?(member, :hidden_dependency_count)
    end

    test "risk always carries waiting_on, null when nothing waits",
         %{spec: spec, show: show} do
      schemas = spec["components"]["schemas"]

      assert "waiting_on" in schemas["MeTargetRisk"]["required"]

      assert schemas["MeTargetDependency"]["properties"]["status"]["enum"] ==
               schemas["MeTarget"]["properties"]["status"]["enum"]

      assert %{target_id: 2, name: "Platform", estimate: ~D[2026-12-18]} =
               show.data.risk.waiting_on

      hidden = %{target_id: nil, name: nil, estimate: nil}
      risk = %{slipped: nil, stalled: [], waiting_on: hidden}
      assert TargetJSON.risk(risk).waiting_on == hidden
      assert TargetJSON.risk(%{risk | waiting_on: nil}).waiting_on == nil
      assert risk |> Map.delete(:waiting_on) |> TargetJSON.risk() |> Map.get(:waiting_on) == nil
    end

    test "the enums are the values the app can receive", %{spec: spec} do
      schemas = spec["components"]["schemas"]

      # Kanban.Targets.Status.status/0: every value the derivation can return.
      assert schemas["MeTarget"]["properties"]["status"]["enum"] ==
               ~w(on_track at_risk missed complete)

      assert get_in(schemas, ["MeTargetStalledAgent", "properties", "reasons", "items", "enum"]) ==
               ~w(stuck dormant)
    end

    test "the refusal examples match what the person-API fallback renders", %{spec: spec} do
      rendered = fn error ->
        Phoenix.ConnTest.build_conn() |> FallbackController.call(error) |> Map.get(:resp_body)
      end

      example = fn path, status ->
        get_in(spec, [
          "paths",
          path,
          "get",
          "responses",
          status,
          "content",
          "application/json",
          "example"
        ])
      end

      examples = [
        {{"/api/me/targets", "403"}, {:error, {:plan_required, :mobile_app}}},
        {{"/api/me/targets/{id}", "403"}, {:error, {:plan_required, :mobile_app}}},
        {{"/api/me/targets/{id}", "404"}, {:error, :not_found}}
      ]

      for {{path, status} = where, error} <- examples do
        assert error |> rendered.() |> Jason.decode!() == example.(path, status),
               "#{inspect(where)} differs"
      end
    end
  end

  describe "schema parity with ProgramJSON (W2941)" do
    setup do
      program = %Kanban.Programs.Program{id: 7, name: "Mobile 1.0", target_date: ~D[2027-01-31]}
      target = %Kanban.Targets.DeliveryTarget{id: 3, name: "Launch", target_date: ~D[2026-12-15]}

      row = %{
        program: program,
        status: :at_risk,
        estimated_completion_date: ~D[2027-02-06],
        target_count: 1,
        completed: 9,
        total: 31,
        owner: true
      }

      target_row = %{
        target: target,
        status: :on_track,
        estimated_completion_date: nil,
        goal_count: 2,
        completed: 3,
        total: 11,
        owner: false
      }

      detail = %{program: row, targets: [target_row]}

      %{index: ProgramJSON.index(%{programs: [row]}), show: ProgramJSON.show(%{detail: detail})}
    end

    test "the program schemas list exactly the keys ProgramJSON renders, and require them all",
         %{spec: spec, index: index, show: show} do
      [row] = index.data.programs
      [target_row] = show.data.targets

      pairs = [
        {index, "MeProgramListResponse"},
        {index.data, "MeProgramList"},
        {row, "MeProgram"},
        {show, "MeProgramDetailResponse"},
        {show.data, "MeProgramDetail"},
        {show.data.program, "MeProgram"},
        {target_row, "MeTarget"}
      ]

      # A member-target row renders exactly MeTarget's required keys: no can_open.
      for {rendered, name} <- pairs do
        assert rendered_keys(rendered) == required_keys(spec, name), "#{name} keys differ"

        assert spec["components"]["schemas"][name]["required"] |> MapSet.new() ==
                 required_keys(spec, name),
               "#{name} must require every key it lists but its optional ones"
      end
    end

    test "the status enum is the values the app can receive", %{spec: spec} do
      assert spec["components"]["schemas"]["MeProgram"]["properties"]["status"]["enum"] ==
               ~w(on_track at_risk missed complete)
    end

    test "the refusal examples match what the person-API fallback renders", %{spec: spec} do
      rendered = fn error ->
        Phoenix.ConnTest.build_conn() |> FallbackController.call(error) |> Map.get(:resp_body)
      end

      example = fn path, status ->
        get_in(spec, [
          "paths",
          path,
          "get",
          "responses",
          status,
          "content",
          "application/json",
          "example"
        ])
      end

      examples = [
        {{"/api/me/programs", "403"}, {:error, {:plan_required, :mobile_app}}},
        {{"/api/me/programs/{id}", "403"}, {:error, {:plan_required, :mobile_app}}},
        {{"/api/me/programs/{id}", "404"}, {:error, :not_found}}
      ]

      for {{path, status} = where, error} <- examples do
        assert error |> rendered.() |> Jason.decode!() == example.(path, status),
               "#{inspect(where)} differs"
      end
    end
  end

  describe "schema parity with NotificationSettingsJSON (W2767)" do
    setup do
      settings = %{
        mode: :decisions,
        switches: Map.new(Kanban.Notifications.PushSettings.push_events(), &{&1, false}),
        quiet_hours_enabled: true,
        quiet_start: ~T[22:00:00],
        quiet_end: ~T[07:00:00],
        time_zone: "Europe/London"
      }

      %{rendered: NotificationSettingsJSON.show(%{settings: settings})}
    end

    test "NotificationSettings and PushSwitches list exactly the rendered keys, and require all but two switches",
         %{spec: spec, rendered: rendered} do
      for {value, name} <- [
            {rendered, "NotificationSettingsResponse"},
            {rendered.data, "NotificationSettings"},
            {rendered.data.switches, "PushSwitches"}
          ] do
        assert rendered_keys(value) == schema_keys(spec, name), "#{name} keys differ"

        # The 1.0 apps would refuse an answer without a key they require, so the
        # switches they do not know are not required.
        optional = if name == "PushSwitches", do: ~w(agent_hook_failed agent_silent), else: []

        assert spec["components"]["schemas"][name]["required"] |> MapSet.new() ==
                 spec |> schema_keys(name) |> MapSet.difference(MapSet.new(optional)),
               "#{name} must require every key it lists but #{inspect(optional)}"
      end

      assert schema_keys(spec, "PushSwitches") ==
               MapSet.new(Kanban.Notifications.PushSettings.push_events(), &Atom.to_string/1)
    end

    test "NotificationSettingsUpdate documents exactly the fields the controller takes", %{
      spec: spec
    } do
      assert schema_keys(spec, "NotificationSettingsUpdate") ==
               MapSet.new(NotificationSettingsController.update_params())
    end

    test "the mode enums match the schema", %{spec: spec} do
      modes = Enum.map(Kanban.Notifications.PushSettings.modes(), &Atom.to_string/1)
      schemas = spec["components"]["schemas"]

      assert schemas["NotificationSettings"]["properties"]["mode"]["enum"] == modes
      assert schemas["NotificationSettingsUpdate"]["properties"]["mode"]["enum"] == modes
    end

    test "both 403 examples match what the person-API fallback renders, and PUT documents 422",
         %{spec: spec} do
      conn =
        FallbackController.call(
          Phoenix.ConnTest.build_conn(),
          {:error, {:plan_required, :mobile_app}}
        )

      operations = get_in(spec, ["paths", "/api/me/notification_settings"])

      for verb <- ["get", "put"] do
        example = get_in(operations, [verb, "responses", "403", "content", "application/json"])
        assert Jason.decode!(conn.resp_body) == example["example"]
      end

      assert get_in(operations, ~w(put responses 422 content application/json schema)) == %{
               "$ref" => "#/components/schemas/ValidationError"
             }
    end
  end

  describe "the developer guidebook" do
    test "the API page, EndpointDocs and OpenAPI entry all describe 202, 403, 422 and 429" do
      page = File.read!("docs/api/post_agent_sessions_signal.md")

      endpoint =
        EndpointDocs.endpoints()
        |> Enum.flat_map(fn {_group, entries} -> entries end)
        |> Enum.find(&(&1.method == "POST" and &1.path == "/api/agent_sessions/signal"))

      responses =
        "priv/openapi/stride-api.json"
        |> File.read!()
        |> Jason.decode!()
        |> get_in(["paths", "/api/agent_sessions/signal", "post", "responses"])

      for code <- ~w(202 403 422 429) do
        assert page =~ "(#{code})", "the API page has no #{code} section"
        assert endpoint.description =~ code, "EndpointDocs does not name #{code}"
        assert Map.has_key?(responses, code), "the OpenAPI entry has no #{code} response"
      end
    end
  end
end
