defmodule KanbanWeb.API.Me.DeviceControllerTest do
  # async: false - one test switches the global :plans_enforced application env on.
  use KanbanWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.AppAttestFixtures
  import Kanban.BoardsFixtures
  import Kanban.DevicesFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.PlayIntegrityFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.ApiTokens
  alias Kanban.AuditLog
  alias Kanban.Devices
  alias Kanban.Devices.Device
  alias Kanban.Repo
  alias KanbanWeb.API.Me.DeviceController
  alias KanbanWeb.API.Me.DeviceJSON
  alias KanbanWeb.API.Me.FallbackController

  setup do
    user = user_fixture()
    scope = user_scope_fixture(user)
    {device, issued} = device_with_tokens_fixture(scope, %{name: "Ada's iPhone"})

    %{user: user, scope: scope, device: device, access_token: issued.access_token}
  end

  defp authed(token) do
    build_conn()
    |> put_req_header("accept", "application/json")
    |> put_req_header("authorization", "Bearer " <> token)
  end

  defp list(token), do: token |> authed() |> get(~p"/api/me/devices")
  defp sign_out(token), do: token |> authed() |> delete(~p"/api/me/devices/current")
  defp revoke(token, id), do: token |> authed() |> delete("/api/me/devices/#{id}")
  defp update(token, body), do: token |> authed() |> put(~p"/api/me/devices/current", body)

  defp revoked_events(user_id),
    do: AuditLog.list_events(action: "device_revoked", actor_user_id: user_id)

  describe "GET /api/me/devices" do
    test "lists only the signed-in person's devices", ctx do
      tablet = device_fixture(ctx.scope, %{name: "Ada's iPad", device_class: :tablet})
      revoked = device_fixture(ctx.scope, %{name: "Old phone"})
      {:ok, _} = Devices.revoke_device(ctx.scope, revoked)
      device_fixture(user_scope_fixture(), %{name: "Someone else's phone"})

      data = ctx.access_token |> list() |> json_response(200) |> Map.fetch!("data")

      assert data |> Enum.map(& &1["id"]) |> Enum.sort() == Enum.sort([ctx.device.id, tablet.id])

      current = Enum.find(data, &(&1["id"] == ctx.device.id))
      other = Enum.find(data, &(&1["id"] == tablet.id))

      assert current["current"] == true
      assert other["current"] == false
      assert current["name"] == "Ada's iPhone"
      assert current["platform"] == "ios"
      assert current["time_zone"] == "Europe/London"
      assert current["push_registered"] == false
    end

    test "never renders a token, a hash or the approval key", ctx do
      {:ok, _} =
        Devices.update_current(ctx.scope, ctx.device, %{"push_token" => "fixture-push-token-list"})

      body = ctx.access_token |> list() |> response(200)

      refute body =~ "fixture-push-token-list"
      refute body =~ ctx.device.approval_public_key
      refute body =~ ctx.access_token

      [device] = Jason.decode!(body)["data"]
      assert device["push_registered"] == true

      refute device |> Map.keys() |> Enum.any?(&(&1 =~ ~r/hash|approval|push_token/))
    end

    test "an agent API token is refused", ctx do
      {:ok, {_api_token, agent_token}} =
        ApiTokens.create_api_token(ctx.user, ai_optimized_board_fixture(ctx.user), %{
          name: "Agent"
        })

      for conn <- [list(agent_token), sign_out(agent_token), revoke(agent_token, ctx.device.id)] do
        assert json_response(conn, 401)
      end

      assert is_nil(Repo.get!(Device, ctx.device.id).revoked_at)
    end

    test "is not plan-gated: a free user lists and signs out with plans enforced", ctx do
      enforce_plans()

      assert [%{"id" => id}] = ctx.access_token |> list() |> json_response(200) |> Map.get("data")
      assert id == ctx.device.id
      assert ctx.access_token |> sign_out() |> response(204)
    end
  end

  describe "DELETE /api/me/devices/current" do
    test "DELETE current revokes this device and later calls answer 401", ctx do
      assert ctx.access_token |> sign_out() |> response(204) == ""

      assert %DateTime{} = Repo.get!(Device, ctx.device.id).revoked_at

      assert ctx.access_token |> list() |> json_response(401) == %{
               "error" => "Invalid access token"
             }

      assert [event] = revoked_events(ctx.user.id)
      assert event.metadata["reason"] == "sign_out"
    end

    test "revoking one device leaves the person's other device signed in", ctx do
      {other, other_issued} = device_with_tokens_fixture(ctx.scope, %{name: "Ada's iPad"})

      assert ctx.access_token |> sign_out() |> response(204)

      assert [%{"id" => id, "current" => true}] =
               other_issued.access_token |> list() |> json_response(200) |> Map.get("data")

      assert id == other.id
      assert is_nil(Repo.get!(Device, other.id).revoked_at)
    end
  end

  describe "DELETE /api/me/devices/:id" do
    test "revokes another of the person's devices, which then answers 401", ctx do
      {other, other_issued} = device_with_tokens_fixture(ctx.scope, %{name: "Ada's iPad"})

      assert ctx.access_token |> revoke(other.id) |> response(204)

      assert other_issued.access_token |> list() |> json_response(401)
      assert [%{"id" => id}] = ctx.access_token |> list() |> json_response(200) |> Map.get("data")
      assert id == ctx.device.id

      assert [event] = revoked_events(ctx.user.id)
      assert event.metadata["reason"] == "user"
      assert event.metadata["device_id"] == other.id
    end

    test "cannot revoke another person's device (404)", ctx do
      {theirs, their_issued} = device_with_tokens_fixture(user_scope_fixture())

      assert ctx.access_token |> revoke(theirs.id) |> json_response(404) == %{
               "error" => "Not Found"
             }

      assert is_nil(Repo.get!(Device, theirs.id).revoked_at)
      assert their_issued.access_token |> list() |> json_response(200)
      assert revoked_events(ctx.user.id) == []
    end

    test "an id that is not a device id answers the same 404", ctx do
      missing = ctx.device.id + 1_000_000

      for id <- ["abc", "1.5", "-1", "0", "99999999999999999999", missing] do
        assert ctx.access_token |> revoke(id) |> json_response(404) == %{"error" => "Not Found"},
               "expected 404 for #{inspect(id)}"
      end
    end

    test "revoking an already revoked device answers 204 and records it once", ctx do
      other = device_fixture(ctx.scope, %{name: "Ada's iPad"})

      assert ctx.access_token |> revoke(other.id) |> response(204)
      assert ctx.access_token |> revoke(other.id) |> response(204)

      assert [_one] = revoked_events(ctx.user.id)
    end

    test "writes device_revoked and emits the revoked telemetry", ctx do
      org = organization_fixture()
      organization_member_fixture(org, ctx.user)
      other = device_fixture(ctx.scope, %{name: "Ada's iPad", platform: :android})
      attach_telemetry([:kanban, :device, :revoked])

      assert ctx.access_token |> revoke(other.id) |> response(204)

      assert_receive {:telemetry_event, [:kanban, :device, :revoked], %{count: 1}, metadata}
      assert metadata == %{platform: "android", reason: :user}

      assert [event] = revoked_events(ctx.user.id)
      assert event.actor_user_id == ctx.user.id
      assert event.organization_id == org.id
      assert event.ip == "127.0.0.1"

      assert event.metadata == %{
               "user_id" => ctx.user.id,
               "organization_id" => org.id,
               "device_id" => other.id,
               "device_user_id" => ctx.user.id,
               "reason" => "user",
               "ip" => "127.0.0.1"
             }
    end
  end

  describe "PUT /api/me/devices/current" do
    test "PUT current updates push token, locale, time zone and app version", ctx do
      body = %{
        "push_token" => "fixture-push-token-put",
        "push_environment" => "sandbox",
        "locale" => "fr_FR",
        "time_zone" => "America/New_York",
        "app_version" => "1.1.0 (50)",
        "name" => "Renamed",
        "platform" => "android"
      }

      data = ctx.access_token |> update(body) |> json_response(200) |> Map.fetch!("data")

      assert data["id"] == ctx.device.id
      assert data["current"] == true
      assert data["push_registered"] == true
      assert data["push_environment"] == "sandbox"
      assert data["locale"] == "fr_FR"
      assert data["time_zone"] == "America/New_York"
      assert data["app_version"] == "1.1.0 (50)"
      refute Map.has_key?(data, "push_token")

      stored = Repo.get!(Device, ctx.device.id)
      assert stored.push_token == "fixture-push-token-put"
      assert stored.push_environment == :sandbox
      # Fields the app may not change are ignored.
      assert stored.name == "Ada's iPhone"
      assert stored.platform == :ios

      # An empty push token clears it; a key not sent is left as it is.
      cleared =
        ctx.access_token
        |> update(%{"push_token" => ""})
        |> json_response(200)
        |> Map.fetch!("data")

      assert cleared["push_registered"] == false
      assert cleared["time_zone"] == "America/New_York"
      assert is_nil(Repo.get!(Device, ctx.device.id).push_token)
    end

    # docs/api/me_devices.md says so; an exploratory session found the answer
    # undocumented (W2821).
    test "an empty, blank or null time zone clears it", ctx do
      for blank <- ["", "   ", nil] do
        ctx.access_token |> update(%{"time_zone" => "Europe/London"}) |> json_response(200)

        cleared =
          ctx.access_token
          |> update(%{"time_zone" => blank})
          |> json_response(200)
          |> Map.fetch!("data")

        assert is_nil(cleared["time_zone"]), "#{inspect(blank)} did not clear the zone"
        assert is_nil(Repo.get!(Device, ctx.device.id).time_zone)
      end

      assert ctx.access_token |> update(%{"time_zone" => " Europe/London"}) |> json_response(422)
    end

    test "a push token already on another device moves to this one", ctx do
      old = device_fixture(ctx.scope, %{name: "Same phone, old sign-in"})

      {:ok, _} =
        Devices.update_current(ctx.scope, old, %{"push_token" => "fixture-push-token-move"})

      theirs = device_fixture(user_scope_fixture(), %{name: "Someone else's"})

      assert ctx.access_token
             |> update(%{"push_token" => "fixture-push-token-move"})
             |> json_response(200)

      assert Repo.get!(Device, ctx.device.id).push_token == "fixture-push-token-move"
      assert is_nil(Repo.get!(Device, old.id).push_token)
      assert is_nil(Repo.get!(Device, theirs.id).push_token)
    end

    test "moves a push token another person's device holds to this install", ctx do
      theirs =
        device_fixture(user_scope_fixture(), %{
          name: "Someone else's",
          push_token: "fixture-push-token-theirs"
        })

      assert ctx.access_token
             |> update(%{"push_token" => "fixture-push-token-theirs"})
             |> json_response(200)

      assert Repo.get!(Device, ctx.device.id).push_token == "fixture-push-token-theirs"
      assert is_nil(Repo.get!(Device, theirs.id).push_token)

      assert [%{actor_user_id: user_id}] =
               AuditLog.list_events(action: :device_push_token_moved)

      assert user_id == theirs.user_id
    end

    test "rejects an unknown push_environment or an invalid time zone", ctx do
      assert %{"errors" => %{"push_environment" => [_]}} =
               ctx.access_token
               |> update(%{"push_environment" => "staging"})
               |> json_response(422)

      assert %{"errors" => %{"time_zone" => ["is not a known time zone"]}} =
               ctx.access_token
               |> update(%{"time_zone" => "Mars/Olympus_Mons"})
               |> json_response(422)

      assert %{"errors" => %{"locale" => [_]}} =
               ctx.access_token |> update(%{"locale" => "not a locale"}) |> json_response(422)

      body =
        ctx.access_token
        |> update(%{"push_token" => "fixture-push-token-bad", "time_zone" => "Nope/Nowhere"})
        |> response(422)

      refute body =~ "fixture-push-token-bad"
      refute body =~ "Nope/Nowhere"

      stored = Repo.get!(Device, ctx.device.id)
      assert stored.time_zone == "Europe/London"
      assert is_nil(stored.push_token)
    end
  end

  describe "a device revoked while its own request is in flight (W2748)" do
    setup ctx do
      other = device_fixture(ctx.scope, %{name: "Ada's iPad"})
      %{other: other}
    end

    # Runs the route's pipelines, so the device is authenticated, then
    # revokes it, then runs the action on that same conn.
    defp in_flight(ctx, method, path, action, params) do
      conn =
        ctx.access_token
        |> authed()
        |> bypass_through(KanbanWeb.Router, [:api_json, :device_api])
        |> dispatch(KanbanWeb.Endpoint, method, path)

      assert conn.assigns.current_device.id == ctx.device.id
      {:ok, _revoked} = Devices.revoke_device(ctx.scope, ctx.device)

      conn
      |> Map.put(:params, params)
      |> KanbanWeb.API.Me.DeviceController.call(action)
    end

    test "cannot revoke the person's other device", ctx do
      conn =
        in_flight(ctx, :delete, "/api/me/devices/#{ctx.other.id}", :delete, %{
          "id" => Integer.to_string(ctx.other.id)
        })

      assert json_response(conn, 401) == %{"error" => "Invalid access token"}
      assert is_nil(Repo.get!(Device, ctx.other.id).revoked_at)
      assert length(revoked_events(ctx.user.id)) == 1
    end

    test "gets 401 instead of a device list", ctx do
      conn = in_flight(ctx, :get, "/api/me/devices", :index, %{})
      assert json_response(conn, 401) == %{"error" => "Invalid access token"}
    end

    test "signing out answers 401 and records nothing more", ctx do
      conn = in_flight(ctx, :delete, "/api/me/devices/current", :delete_current, %{})
      assert json_response(conn, 401) == %{"error" => "Invalid access token"}
      assert length(revoked_events(ctx.user.id)) == 1
    end
  end

  describe "the device check (W3449)" do
    setup do
      %{ca: apple_ca_fixture()}
    end

    defp ask(token),
      do: token |> authed() |> post(~p"/api/me/devices/current/attestation_challenge")

    defp challenge(token), do: json_response(ask(token), 201)["data"]["challenge"]

    # Through the endpoint, where only Apple's own root is trusted.
    defp send_statement(token, params) do
      token
      |> authed()
      |> put_req_header("content-type", "application/json")
      |> post(~p"/api/me/devices/current/attestation", Jason.encode!(params))
    end

    # Straight to the action, trusting the fixture's root, as no route can.
    defp attest(ctx, device, params) do
      conn =
        build_conn()
        |> Plug.Conn.assign(:current_scope, ctx.scope)
        |> Plug.Conn.assign(:current_device, device)
        |> Phoenix.Controller.put_format("json")
        |> Phoenix.Controller.put_view(json: DeviceJSON)

      case DeviceController.attest(conn, params, root: ctx.ca.root) do
        %Plug.Conn{} = conn -> conn
        error -> FallbackController.call(conn, error)
      end
    end

    defp shown(token) do
      token
      |> list()
      |> json_response(200)
      |> Map.fetch!("data")
      |> Enum.find(& &1["current"])
      |> Map.take(["attestation_kind", "attestation_checked_at"])
    end

    @unchecked %{"attestation_kind" => nil, "attestation_checked_at" => nil}

    test "gives a challenge that can be answered for five minutes", ctx do
      data = ctx.access_token |> ask() |> json_response(201) |> Map.fetch!("data")

      assert Map.keys(data) == ["challenge", "expires_at"]
      assert {:ok, <<_::binary-32>>} = Base.url_decode64(data["challenge"], padding: false)
      {:ok, expires_at, 0} = DateTime.from_iso8601(data["expires_at"])
      assert_in_delta DateTime.diff(expires_at, DateTime.utc_now()), 300, 5
    end

    test "challenge, attest and the device shows as checked", ctx do
      made = attestation_fixture(ctx.ca, challenge(ctx.access_token))
      assert shown(ctx.access_token) == @unchecked

      data = ctx |> attest(ctx.device, made.params) |> json_response(200) |> Map.fetch!("data")

      assert data["id"] == ctx.device.id
      assert data["current"] == true
      assert data["attestation_kind"] == "app_attest"
      {:ok, checked_at, 0} = DateTime.from_iso8601(data["attestation_checked_at"])
      assert_in_delta DateTime.diff(DateTime.utc_now(), checked_at), 0, 5
      assert shown(ctx.access_token) == Map.take(data, Map.keys(@unchecked))
    end

    test "the key is never rendered", ctx do
      made = attestation_fixture(ctx.ca, challenge(ctx.access_token))
      sent = ctx |> attest(ctx.device, made.params) |> response(200)
      listed = ctx.access_token |> list() |> response(200)

      refute sent <> listed =~ made.params["key_id"]
      refute sent <> listed =~ Base.url_encode64(made.public_key, padding: false)
    end

    test "every refusal is the same answer, and the device stays signed in", ctx do
      made = attestation_fixture(ctx.ca, challenge(ctx.access_token))

      refusal = %{
        "error" => "attestation_refused",
        "message" => "This device could not be checked."
      }

      with_log(fn ->
        # Not Apple's root, then the same challenge again, then no statement.
        assert ctx.access_token |> send_statement(made.params) |> json_response(422) == refusal
        assert ctx.access_token |> send_statement(made.params) |> json_response(422) == refusal
        assert ctx.access_token |> send_statement(%{}) |> json_response(422) == refusal
        assert ctx.access_token |> send_statement(["a"]) |> json_response(422) == refusal
      end)

      assert shown(ctx.access_token) == @unchecked
    end

    test "a refusal is in the device's language", ctx do
      ctx.access_token |> update(%{"locale" => "fr_FR"}) |> json_response(200)

      {body, _log} =
        with_log(fn -> ctx.access_token |> send_statement(%{}) |> json_response(422) end)

      assert body["message"] ==
               Gettext.with_locale(KanbanWeb.Gettext, "fr", fn ->
                 Gettext.gettext(KanbanWeb.Gettext, "This device could not be checked.")
               end)

      refute body["message"] == "This device could not be checked."
    end

    test "two at once keep one key", ctx do
      made =
        for _ <- 1..2, do: attestation_fixture(ctx.ca, challenge(ctx.access_token))

      statuses =
        made
        |> Enum.map(&Task.async(fn -> attest(ctx, ctx.device, &1.params).status end))
        |> Task.await_many()

      assert Enum.sort(statuses) == [200, 409]

      winner = Enum.at(made, Enum.find_index(statuses, &(&1 == 200)))
      stored = Repo.get!(Device, ctx.device.id)
      assert stored.app_attest_key_id == winner.params["key_id"]
    end

    test "the losing one gets a clear answer", ctx do
      [first, second] =
        for _ <- 1..2, do: attestation_fixture(ctx.ca, challenge(ctx.access_token))

      assert ctx |> attest(ctx.device, first.params) |> json_response(200)

      # Read before the first was stored, and through the endpoint afterwards.
      answer = %{
        "error" => "already_attested",
        "message" => "This device was already checked."
      }

      assert ctx |> attest(ctx.device, second.params) |> json_response(409) == answer
      assert ctx.access_token |> send_statement(second.params) |> json_response(409) == answer
    end

    test "revoking the device clears the check", ctx do
      made = attestation_fixture(ctx.ca, challenge(ctx.access_token))
      assert ctx |> attest(ctx.device, made.params) |> json_response(200)
      assert ctx.access_token |> revoke(ctx.device.id) |> response(204)

      stored = Repo.get!(Device, ctx.device.id)
      assert is_nil(stored.attestation_kind)
      assert is_nil(stored.attestation_checked_at)
      assert is_nil(stored.app_attest_key_id)
    end

    test "a device revoked meanwhile is signed out, not marked", ctx do
      made = attestation_fixture(ctx.ca, challenge(ctx.access_token))
      {:ok, _device} = Devices.revoke_device(ctx.scope, ctx.device)

      assert ctx |> attest(ctx.device, made.params) |> json_response(401)
      assert ctx.access_token |> ask() |> json_response(401)
    end

    test "a statement sent as a form counts as missing", ctx do
      made = attestation_fixture(ctx.ca, challenge(ctx.access_token))

      {body, log} =
        with_log(fn ->
          ctx.access_token
          |> authed()
          |> put_req_header("content-type", "application/x-www-form-urlencoded")
          |> post(~p"/api/me/devices/current/attestation", URI.encode_query(made.params))
          |> json_response(422)
        end)

      assert body["error"] == "attestation_refused"
      assert log =~ "App Attest refused: malformed"
    end

    test "a request without a device token is refused", ctx do
      made = attestation_fixture(ctx.ca, "any")

      assert "not-a-token" |> ask() |> json_response(401)
      assert "not-a-token" |> send_statement(made.params) |> json_response(401)
    end

    test "challenges and statements share one limit per device", ctx do
      original = Application.get_env(:kanban, Kanban.RateLimit)
      on_exit(fn -> Application.put_env(:kanban, Kanban.RateLimit, original) end)

      Application.put_env(:kanban, Kanban.RateLimit,
        enabled: true,
        device_attestation: %{scale_ms: 86_400_000, id_limit: 2}
      )

      {_device, other} = device_with_tokens_fixture(ctx.scope)

      assert ctx.access_token |> ask() |> json_response(201)

      with_log(fn -> assert ctx.access_token |> send_statement(%{}) |> json_response(422) end)

      limited = ask(ctx.access_token)
      assert %{"error" => "rate_limited"} = json_response(limited, 429)
      assert [_seconds] = get_resp_header(limited, "retry-after")
      assert ctx.access_token |> send_statement(%{}) |> json_response(429)
      assert other.access_token |> ask() |> json_response(201)
    end
  end

  describe "the check of an Android device (W3450)" do
    setup ctx do
      enable_play_integrity(service_account_fixture())
      {device, issued} = device_with_tokens_fixture(ctx.scope, %{platform: :android})

      %{device: device, access_token: issued.access_token}
    end

    # The answer to an integrity token whose verdict is `change` of a good one.
    defp send_token(token, change \\ & &1) do
      challenge = challenge(token)
      stub_google(verdict: challenge |> verdict_fixture(DateTime.utc_now()) |> change.())
      send_statement(token, %{challenge: challenge, integrity_token: integrity_token()})
    end

    defp translated(locale, text),
      do:
        Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
          Gettext.gettext(KanbanWeb.Gettext, text)
        end)

    test "an Android device shows as checked after a good verdict", ctx do
      assert shown(ctx.access_token) == @unchecked

      data = ctx.access_token |> send_token() |> json_response(200) |> Map.fetch!("data")

      assert data["id"] == ctx.device.id
      assert data["attestation_kind"] == "play_integrity"
      {:ok, checked_at, 0} = DateTime.from_iso8601(data["attestation_checked_at"])
      assert_in_delta DateTime.diff(DateTime.utc_now(), checked_at), 0, 5
      assert shown(ctx.access_token) == Map.take(data, Map.keys(@unchecked))
    end

    test "a second check is a 409", ctx do
      assert ctx.access_token |> send_token() |> json_response(200)

      assert %{"error" => "already_attested"} =
               ctx.access_token |> send_token() |> json_response(409)
    end

    test "a refused verdict is the answer an iPhone gets, and names no reason", ctx do
      failing = &put_in(&1["deviceIntegrity"]["deviceRecognitionVerdict"], [])

      with_log(fn ->
        assert ctx.access_token |> send_token(failing) |> json_response(422) == %{
                 "error" => "attestation_refused",
                 "message" => "This device could not be checked."
               }

        assert ctx.access_token |> send_statement(%{}) |> json_response(422) == %{
                 "error" => "attestation_refused",
                 "message" => "This device could not be checked."
               }
      end)

      assert shown(ctx.access_token) == @unchecked
    end

    test "when Google does not answer, the app is told to try later", ctx do
      challenge = challenge(ctx.access_token)
      stub_google(decode: &Req.Test.transport_error(&1, :timeout))
      sent = %{challenge: challenge, integrity_token: integrity_token()}

      {answer, _log} =
        with_log(fn -> ctx.access_token |> send_statement(sent) |> json_response(503) end)

      assert answer == %{
               "error" => "attestation_unavailable",
               "message" => "This device cannot be checked right now. Please try again later."
             }

      assert shown(ctx.access_token) == @unchecked
    end

    test "the app gets the not available answer", ctx do
      sent = %{challenge: challenge(ctx.access_token), integrity_token: integrity_token()}
      enable_play_integrity(nil)

      answer = %{
        "error" => "attestation_not_enabled",
        "message" => "This server cannot check this device."
      }

      assert ctx.access_token |> ask() |> json_response(422) == answer
      assert ctx.access_token |> send_statement(sent) |> json_response(422) == answer
      assert shown(ctx.access_token) == @unchecked
    end

    test "both answers are in the device's language", ctx do
      ctx.access_token |> update(%{"locale" => "zh_CN"}) |> json_response(200)
      sent = %{challenge: challenge(ctx.access_token), integrity_token: integrity_token()}
      stub_google(token: google_error(500))

      {later, _log} =
        with_log(fn -> ctx.access_token |> send_statement(sent) |> json_response(503) end)

      enable_play_integrity(nil)
      off = ctx.access_token |> ask() |> json_response(422)

      later_text = "This device cannot be checked right now. Please try again later."
      off_text = "This server cannot check this device."

      assert later["message"] == translated("zh", later_text)
      assert off["message"] == translated("zh", off_text)
      refute later["message"] == later_text
      refute off["message"] == off_text
    end

    test "no answer is kept by a cache", ctx do
      enable_play_integrity(nil)

      assert ctx.access_token |> ask() |> get_resp_header("cache-control") == [
               "private, no-store"
             ]
    end

    test "both routes share the one limit an iPhone has", ctx do
      original = Application.get_env(:kanban, Kanban.RateLimit)
      on_exit(fn -> Application.put_env(:kanban, Kanban.RateLimit, original) end)

      Application.put_env(:kanban, Kanban.RateLimit,
        enabled: true,
        device_attestation: %{scale_ms: 86_400_000, id_limit: 2}
      )

      assert ctx.access_token |> send_token() |> json_response(200)
      assert ctx.access_token |> ask() |> json_response(429)
      assert ctx.access_token |> send_statement(%{}) |> json_response(429)
    end

    test "past the person's daily limit the app is told when to try again", ctx do
      original = Application.get_env(:kanban, Kanban.RateLimit)
      on_exit(fn -> Application.put_env(:kanban, Kanban.RateLimit, original) end)

      Application.put_env(:kanban, Kanban.RateLimit,
        enabled: true,
        play_integrity: %{id_limit: 0}
      )

      limited = send_token(ctx.access_token)

      assert %{"error" => "rate_limited"} = json_response(limited, 429)
      assert [seconds] = get_resp_header(limited, "retry-after")
      assert String.to_integer(seconds) in 1..86_401
      assert is_nil(Repo.get!(Device, ctx.device.id).attestation_kind)
    end
  end

  describe "PUT /api/me/devices/current with a NUL byte (W2748)" do
    test "answers 422 on push_token and stores nothing", ctx do
      body = ctx.access_token |> update(%{"push_token" => "tok\u0000en"}) |> json_response(422)

      assert %{"errors" => %{"push_token" => [_ | _]}} = body
      assert is_nil(Repo.get!(Device, ctx.device.id).push_token)
    end
  end
end
