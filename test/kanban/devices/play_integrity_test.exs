defmodule Kanban.Devices.PlayIntegrityTest do
  # async: false - the tests change the global service account and :app_links settings.
  use Kanban.DataCase, async: false

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.DevicesFixtures
  import Kanban.PlayIntegrityFixtures

  alias Kanban.Devices
  alias Kanban.Devices.AttestationChallenges
  alias Kanban.Devices.Device
  alias Kanban.Devices.PlayIntegrity

  @now ~U[2026-12-31 12:00:00Z]

  setup_all do
    %{service_account: service_account_fixture()}
  end

  setup %{service_account: service_account} do
    enable_play_integrity(service_account)
    scope = user_scope_fixture()

    %{scope: scope, device: android(scope)}
  end

  defp android(scope), do: device_fixture(scope, %{platform: :android, name: "Ada's Pixel"})
  defp stored(device), do: Repo.get!(Device, device.id)
  defp later(seconds), do: DateTime.add(@now, seconds, :second)

  defp new_challenge(ctx, device \\ nil) do
    {:ok, %{challenge: challenge}} =
      PlayIntegrity.challenge(ctx.scope, device || ctx.device, @now)

    challenge
  end

  defp params(challenge), do: %{"challenge" => challenge, "integrity_token" => integrity_token()}

  defp attest(ctx, params, now \\ @now) do
    {result, log} =
      with_log([level: :warning], fn ->
        PlayIntegrity.attest(ctx.scope, ctx.device, params, now: now)
      end)

    {result, log |> then(&Regex.scan(~r/Play Integrity \w+: \w+/, &1)) |> List.flatten()}
  end

  # One whole check, whose verdict `change` makes wrong.
  defp check(ctx, change \\ & &1) do
    challenge = new_challenge(ctx)
    stub_google(verdict: challenge |> verdict_fixture(@now) |> change.())
    attest(ctx, params(challenge))
  end

  # One whole check that Google answers as `answers` say.
  defp check_answered(ctx, answers) do
    challenge = new_challenge(ctx)
    stub_google(Keyword.put_new(answers, :verdict, verdict_fixture(challenge, @now)))
    attest(ctx, params(challenge))
  end

  defp refused(reason),
    do: {{:error, :attestation_refused}, ["Play Integrity refused: #{reason}"]}

  defp unavailable(reason),
    do: {{:error, :attestation_unavailable}, ["Play Integrity unavailable: #{reason}"]}

  describe "a good verdict" do
    test "a good verdict passes", ctx do
      assert {{:ok, device}, []} = check(ctx)

      assert device.attestation_kind == :play_integrity
      assert device.attestation_checked_at == @now
      assert device.attestation_environment == :production
      assert ctx.device |> stored() |> Devices.attested?()
    end

    test "sets none of Apple's columns", ctx do
      {{:ok, _device}, []} = check(ctx)

      assert %Device{
               app_attest_key_id: nil,
               app_attest_public_key: nil,
               app_attest_counter: nil
             } = stored(ctx.device)
    end

    test "a verdict at the limit passes", ctx do
      challenge = new_challenge(ctx)
      stub_google(verdict: verdict_fixture(challenge, later(-300)))

      assert {{:ok, %Device{attestation_kind: :play_integrity}}, []} =
               attest(ctx, params(challenge))
    end

    test "nothing of what was sent is stored", ctx do
      {{:ok, _device}, []} = check(ctx)

      %{rows: [[device_row]]} =
        Repo.query!("SELECT d::text FROM user_devices d WHERE id = $1", [ctx.device.id])

      assert device_row =~ "play_integrity"
      refute device_row =~ integrity_token()
    end
  end

  describe "a verdict that does not hold" do
    test "another package or certificate is refused", ctx do
      other = Base.url_encode64(<<0::256>>, padding: false)

      assert check(ctx, &put_in(&1["appIntegrity"]["packageName"], "com.other")) ==
               refused(:package)

      assert check(ctx, &put_in(&1["requestDetails"]["requestPackageName"], "com.other")) ==
               refused(:package)

      assert check(ctx, &put_in(&1["appIntegrity"]["certificateSha256Digest"], [other])) ==
               refused(:certificate)

      assert is_nil(stored(ctx.device).attestation_kind)
    end

    test "a changed app is refused", ctx do
      change = &put_in(&1["appIntegrity"]["appRecognitionVerdict"], "UNRECOGNIZED_VERSION")

      assert check(ctx, change) == refused(:app)
    end

    test "a failing device is refused", ctx do
      assert check(ctx, &put_in(&1["deviceIntegrity"]["deviceRecognitionVerdict"], [])) ==
               refused(:device)

      basic = ["MEETS_BASIC_INTEGRITY"]

      assert check(ctx, &put_in(&1["deviceIntegrity"]["deviceRecognitionVerdict"], basic)) ==
               refused(:device)

      assert is_nil(stored(ctx.device).attestation_kind)
    end

    test "a verdict without device data is refused", ctx do
      assert check(ctx, &Map.delete(&1, "deviceIntegrity")) == refused(:device)
      assert check(ctx, &Map.put(&1, "deviceIntegrity", %{})) == refused(:device)
    end

    test "a verdict for another challenge is refused", ctx do
      other = new_challenge(ctx)

      assert check(ctx, &put_in(&1["requestDetails"]["nonce"], other)) == refused(:challenge)
      assert is_nil(stored(ctx.device).attestation_kind)
    end

    test "a verdict one second older is refused", ctx do
      challenge = new_challenge(ctx)
      stub_google(verdict: verdict_fixture(challenge, later(-301)))

      assert attest(ctx, params(challenge)) == refused(:too_old)
    end

    test "a verdict from the future is refused", ctx do
      challenge = new_challenge(ctx)
      stub_google(verdict: verdict_fixture(challenge, later(61)))

      assert attest(ctx, params(challenge)) == refused(:in_future)
    end

    test "an answer set for a tester in the Play Console is refused", ctx do
      change = &Map.put(&1, "testingDetails", %{"isTestingResponse" => true})

      assert check(ctx, change) == refused(:test_response)
    end

    test "an empty verdict is refused without a crash", ctx do
      assert check(ctx, fn _verdict -> %{} end) == refused(:app)
      assert is_nil(stored(ctx.device).attestation_kind)
    end

    test "a token Google cannot decode is refused", ctx do
      assert check_answered(ctx, decode: google_error(400)) == refused(:token_rejected)
    end
  end

  describe "when Google cannot be reached" do
    test "an outage leaves the device unchanged", ctx do
      before = stored(ctx.device)
      down = &Req.Test.transport_error(&1, :econnrefused)

      assert check_answered(ctx, token: down) == unavailable("unreachable")
      assert check_answered(ctx, decode: down) == unavailable("unreachable")
      assert stored(ctx.device) == before
    end

    test "a request without an answer in time is an outage", ctx do
      silent = &Req.Test.transport_error(&1, :timeout)

      assert check_answered(ctx, token: silent) == unavailable("unreachable")
      assert check_answered(ctx, decode: silent) == unavailable("unreachable")
    end

    test "an error answer to the decoding is an outage, and the log names its status", ctx do
      assert check_answered(ctx, decode: google_error(401)) == unavailable("decode_status_401")
      assert check_answered(ctx, decode: google_error(403)) == unavailable("decode_status_403")
      assert check_answered(ctx, decode: google_error(429)) == unavailable("decode_status_429")
      assert check_answered(ctx, decode: google_error(500)) == unavailable("decode_status_500")
      assert is_nil(stored(ctx.device).attestation_kind)
    end

    test "an error answer about the account is an outage, also a 400", ctx do
      assert check_answered(ctx, token: google_error(400)) ==
               unavailable("access_token_status_400")

      assert check_answered(ctx, token: google_error(503)) ==
               unavailable("access_token_status_503")
    end

    test "an answer that is not what Google documents is an outage", ctx do
      assert check_answered(ctx, decode: &Req.Test.html(&1, "<h1>Bad gateway</h1>")) ==
               unavailable("unreadable")

      assert check_answered(ctx, decode: &Req.Test.json(&1, ["a"])) == unavailable("unreadable")
      assert check_answered(ctx, token: &Req.Test.json(&1, %{})) == unavailable("access_token")
      assert check_answered(ctx, token: &Req.Test.text(&1, "ok")) == unavailable("access_token")
    end

    test "an answer without a verdict is an outage, not a refusal", ctx do
      answer = fn body -> check_answered(ctx, decode: &Req.Test.json(&1, body)) end

      assert answer.(%{}) == unavailable("unreadable")
      assert answer.(%{"tokenPayloadExternal" => nil}) == unavailable("unreadable")
      assert answer.(%{"tokenPayloadExternal" => "text"}) == unavailable("unreadable")
      assert is_nil(stored(ctx.device).attestation_kind)
    end

    test "a Google that never answers is given up at the deadline", ctx do
      change_play_integrity(&Keyword.put(&1, :deadline, 200))
      test = self()

      never = fn conn ->
        send(test, {:waiting, self()})
        receive(do: (:never_sent -> conn))
      end

      assert check_answered(ctx, token: never) == unavailable("unreachable")
      assert_received {:waiting, token_request}
      refute Process.alive?(token_request)

      assert check_answered(ctx, decode: never) == unavailable("unreachable")
      assert is_nil(stored(ctx.device).attestation_kind)
    end

    test "no free connection to Google is an outage", ctx do
      full = fn _conn -> raise "Finch was unable to provide a connection within the timeout" end

      assert check_answered(ctx, token: full) == unavailable("unreachable")
      assert check_answered(ctx, decode: full) == unavailable("unreachable")
    end

    test "a crash while Google is asked is an outage and leaves the caller alive", ctx do
      crash = fn _conn -> exit(:pool_ended) end

      assert check_answered(ctx, token: crash) == unavailable("unreachable")
      assert check_answered(ctx, decode: crash) == unavailable("unreachable")
      assert is_nil(stored(ctx.device).attestation_kind)
    end

    test "an account whose key cannot be used is an outage", ctx do
      enable_play_integrity(%{ctx.service_account | "private_key" => "not a key"})

      assert check(ctx) == unavailable("access_token")
    end

    test "a redirect is not followed", ctx do
      moved = fn conn ->
        conn
        |> Plug.Conn.put_resp_header("location", "https://www.googleapis.com/elsewhere")
        |> Plug.Conn.send_resp(302, "")
      end

      assert check_answered(ctx, decode: moved) == unavailable("decode_status_302")
      assert_received {:google, :token, _conn}
      assert_received {:google, :decode, _conn}
      refute_received {:google, _step, _conn}
    end

    test "the app is told to try later", ctx do
      challenge = new_challenge(ctx)
      stub_google(decode: google_error(503))

      assert attest(ctx, params(challenge)) == unavailable("decode_status_503")

      # The challenge is spent, so the next try needs a new one, and then passes.
      stub_google(verdict: verdict_fixture(challenge, @now))
      assert attest(ctx, params(challenge)) == refused(:challenge_used)
      assert {{:ok, _device}, []} = check(ctx)
    end

    test "nothing is asked twice", ctx do
      check_answered(ctx, decode: google_error(503))

      assert_received {:google, :token, _conn}
      assert_received {:google, :decode, _conn}
      refute_received {:google, _step, _conn}
    end
  end

  describe "the daily limit of one person" do
    setup do
      original = Application.get_env(:kanban, Kanban.RateLimit)
      on_exit(fn -> Application.put_env(:kanban, Kanban.RateLimit, original) end)

      Application.put_env(:kanban, Kanban.RateLimit,
        enabled: true,
        play_integrity: %{id_limit: 2}
      )
    end

    test "past it Google is not asked, whichever device asks", ctx do
      check_answered(ctx, decode: google_error(400))
      check_answered(%{ctx | device: android(ctx.scope)}, decode: google_error(400))
      assert_received {:google, :decode, _conn}
      assert_received {:google, :decode, _conn}

      assert {{:error, {:rate_limited, retry_after_ms}}, []} = check(ctx)
      assert retry_after_ms > 60_000
      refute_received {:google, :decode, _conn}
      assert is_nil(stored(ctx.device).attestation_kind)
    end

    test "another person's devices are still checked", ctx do
      check_answered(ctx, decode: google_error(400))
      check_answered(ctx, decode: google_error(400))
      scope = user_scope_fixture()

      assert {{:ok, _device}, []} = check(%{ctx | scope: scope, device: android(scope)})
    end

    test "what never reaches Google does not count", ctx do
      malformed = %{"challenge" => "x", "integrity_token" => "not a token"}

      assert attest(ctx, malformed) == refused(:malformed)
      assert attest(ctx, params("unknown")) == refused(:challenge_unknown)
      assert attest(ctx, params("unknown")) == refused(:challenge_unknown)
      assert {{:ok, _device}, []} = check(ctx)
    end
  end

  describe "without the settings" do
    defp off(ctx) do
      stub_google([])

      answers = {
        PlayIntegrity.challenge(ctx.scope, ctx.device, @now),
        attest(ctx, params(ctx.challenge))
      }

      refute_received {:google, _step, _conn}
      answers
    end

    setup ctx do
      %{challenge: new_challenge(ctx)}
    end

    @off {{:error, :attestation_not_enabled}, {{:error, :attestation_not_enabled}, []}}

    test "with no setting the check is off", ctx do
      enable_play_integrity(nil)

      assert off(ctx) == @off
      assert is_nil(stored(ctx.device).attestation_kind)
    end

    test "without the app's package or certificates it is off too", ctx do
      change_app_links(&Keyword.delete(&1, :android_package))
      assert off(ctx) == @off

      change_app_links(&Keyword.put(&1, :android_package, "com.stride.test"))
      change_app_links(&Keyword.delete(&1, :android_cert_fingerprints))
      assert off(ctx) == @off

      change_app_links(&Keyword.put(&1, :android_cert_fingerprints, []))
      assert off(ctx) == @off
    end

    test "a challenge is not spent while it is off", ctx do
      enable_play_integrity(nil)
      off(ctx)
      enable_play_integrity(ctx.service_account)
      stub_google(verdict: verdict_fixture(ctx.challenge, @now))

      assert {{:ok, _device}, []} = attest(ctx, params(ctx.challenge))
    end

    test "the settings are read as raw fingerprints", ctx do
      assert PlayIntegrity.config() ==
               {:ok,
                %{
                  service_account: ctx.service_account,
                  package: "com.stride.test",
                  fingerprints: [certificate_fingerprint()]
                }}
    end
  end

  describe "what Google is asked" do
    test "an access token for decoding integrity tokens and nothing else", ctx do
      check(ctx)

      assert_received {:google, :token, conn}
      %{fields: claims} = JOSE.JWT.peek_payload(conn.body_params["assertion"])
      assert claims["iss"] == "integrity@example.test"
      assert claims["scope"] == "https://www.googleapis.com/auth/playintegrity"
    end

    test "to decode the token for the app in the settings", ctx do
      challenge = new_challenge(ctx)
      stub_google(verdict: verdict_fixture(challenge, @now))
      attest(ctx, challenge |> params() |> Map.put("package_name", "com.other"))

      assert_received {:google, :decode, conn}
      assert conn.method == "POST"
      assert conn.request_path == "/v1/com.stride.test:decodeIntegrityToken"
      assert conn.body_params == %{"integrityToken" => integrity_token()}
      assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer example-access-token"]
    end

    test "nothing for a request that cannot pass", ctx do
      stub_google([])
      other = new_challenge(ctx, android(ctx.scope))
      expired = new_challenge(ctx)

      assert attest(ctx, params("unknown")) == refused(:challenge_unknown)
      assert attest(ctx, params(other)) == refused(:challenge_unknown)
      assert attest(ctx, params(expired), later(300)) == refused(:challenge_expired)
      refute_received {:google, _step, _conn}
    end

    test "nothing for a value of the wrong shape, and the challenge stays usable", ctx do
      challenge = new_challenge(ctx)
      stub_google(verdict: verdict_fixture(challenge, @now))
      send_token = &attest(ctx, %{"challenge" => challenge, "integrity_token" => &1})

      assert attest(ctx, %{}) == refused(:malformed)
      assert attest(ctx, %{"challenge" => challenge}) == refused(:malformed)
      assert attest(ctx, %{"integrity_token" => integrity_token()}) == refused(:malformed)
      assert attest(ctx, %{params(challenge) | "challenge" => 1}) == refused(:malformed)
      assert send_token.("") == refused(:malformed)
      assert send_token.("two words") == refused(:malformed)
      assert send_token.("line\n") == refused(:malformed)
      assert send_token.(%{"a" => 1}) == refused(:malformed)
      refute_received {:google, _step, _conn}

      assert {{:ok, _device}, []} = attest(ctx, params(challenge))
    end
  end

  describe "one check per device" do
    test "a checked device is not checked again", ctx do
      challenge = new_challenge(ctx)
      {{:ok, device}, []} = check(ctx)
      stub_google([])
      flush_google()

      assert attest(%{ctx | device: device}, params(challenge)) ==
               {{:error, :already_attested}, []}

      refute_received {:google, _step, _conn}
    end

    test "a device checked meanwhile keeps its first check", ctx do
      {{:ok, _device}, []} = check(ctx)

      # ctx.device was read before the first check was stored.
      assert check(ctx) == {{:error, :already_attested}, []}
      assert stored(ctx.device).attestation_checked_at == @now
    end

    test "a device revoked while Google is asked is not marked", ctx do
      challenge = new_challenge(ctx)

      revoke_and_answer = fn conn ->
        {:ok, _revoked} = Devices.revoke_device(ctx.scope, ctx.device)
        Req.Test.json(conn, %{tokenPayloadExternal: verdict_fixture(challenge, @now)})
      end

      stub_google(decode: revoke_and_answer)

      assert attest(ctx, params(challenge)) == {{:error, :revoked}, []}
      assert is_nil(stored(ctx.device).attestation_kind)
    end

    test "revoking the device clears its check", ctx do
      {{:ok, device}, []} = check(ctx)
      {:ok, _revoked} = Devices.revoke_device(ctx.scope, device)

      refute ctx.device |> stored() |> Devices.attested?()
    end

    defp flush_google do
      receive do
        {:google, _step, _conn} -> flush_google()
      after
        0 -> :ok
      end
    end
  end

  test "another person's device is not found, whatever the settings", ctx do
    other = %{ctx | scope: user_scope_fixture()}
    asked = fn -> PlayIntegrity.challenge(other.scope, ctx.device, @now) end

    assert asked.() == {:error, :not_found}
    assert attest(other, params("any")) == {{:error, :not_found}, []}
    enable_play_integrity(nil)
    assert asked.() == {:error, :not_found}
    assert attest(other, params("any")) == {{:error, :not_found}, []}
  end

  test "the log names the reason and nothing that was sent or answered", ctx do
    challenge = new_challenge(ctx)
    [_begin, key_line | _rest] = String.split(ctx.service_account["private_key"], "\n")

    log_of = fn answers ->
      stub_google(answers)

      capture_log(fn ->
        PlayIntegrity.attest(ctx.scope, ctx.device, params(new_challenge(ctx)), now: @now)
      end)
    end

    logs =
      log_of.(verdict: verdict_fixture(challenge, @now)) <>
        log_of.(decode: google_error(403)) <> log_of.(token: google_error(400))

    assert logs =~ "Play Integrity refused: challenge"
    assert logs =~ "Play Integrity unavailable: decode_status_403"
    assert logs =~ "Play Integrity unavailable: access_token_status_400"
    refute logs =~ integrity_token()
    refute logs =~ challenge
    refute logs =~ google_access_token()
    refute logs =~ "secret-google-text"
    refute logs =~ "MEETS_DEVICE_INTEGRITY"
    refute logs =~ key_line
  end

  describe "Kanban.Devices" do
    test "sends an Android device to Google's check", ctx do
      {:ok, %{challenge: challenge}} = Devices.attestation_challenge(ctx.scope, ctx.device)
      stub_google(verdict: verdict_fixture(challenge, DateTime.utc_now()))

      assert {:ok, %Device{attestation_kind: :play_integrity}} =
               Devices.attest(ctx.scope, ctx.device, params(challenge))
    end

    test "sends an iPhone to Apple's, which does not need Google's settings", ctx do
      enable_play_integrity(nil)
      stub_google([])
      iphone = device_fixture(ctx.scope, %{platform: :ios})

      assert {:ok, %{challenge: challenge}} = Devices.attestation_challenge(ctx.scope, iphone)

      {result, log} =
        with_log(fn -> Devices.attest(ctx.scope, iphone, params(challenge)) end)

      assert result == {:error, :attestation_refused}
      assert log =~ "App Attest refused: malformed"
      refute_received {:google, _step, _conn}
    end
  end

  test "a challenge lasts as long as it does for an iPhone", ctx do
    {:ok, issued} = PlayIntegrity.challenge(ctx.scope, ctx.device, @now)

    assert issued.expires_at == later(AttestationChallenges.ttl_seconds())
  end
end
