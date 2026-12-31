defmodule Kanban.Devices.AppAttestTest do
  # async: false - some tests change the global :app_links setting.
  use Kanban.DataCase, async: false

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.AppAttestFixtures
  import Kanban.DevicesFixtures
  import Kanban.RowLockHelpers

  alias Kanban.Devices
  alias Kanban.Devices.AppAttest
  alias Kanban.Devices.AttestationChallenges
  alias Kanban.Devices.Device

  @now ~U[2026-12-31 12:00:00Z]

  setup_all do
    %{ca: apple_ca_fixture(now: @now)}
  end

  setup %{ca: ca} do
    scope = user_scope_fixture()

    %{scope: scope, device: device_fixture(scope), opts: [root: ca.root, now: @now]}
  end

  defp later(seconds), do: DateTime.add(@now, seconds, :second)
  defp stored(device), do: Repo.get!(Device, device.id)

  defp new_challenge(ctx, device \\ nil) do
    {:ok, %{challenge: challenge}} =
      AppAttest.challenge(ctx.scope, device || ctx.device, @now)

    challenge
  end

  # A right statement for this device, wrong only in what `opts` says.
  defp statement(ctx, opts \\ []), do: attestation_fixture(ctx.ca, new_challenge(ctx), opts)

  # The answer and the one line logged for it.
  defp logged(fun) do
    {result, log} = with_log([level: :warning], fun)
    {result, Regex.scan(~r/App Attest refused: \w+/, log) |> List.flatten(), log}
  end

  defp refused(reason),
    do: {{:error, :attestation_refused}, ["App Attest refused: #{reason}"]}

  # Sends `params` and returns the answer with the reasons logged.
  defp send_params(ctx, params, opts \\ nil) do
    {result, reasons, _log} =
      logged(fn -> AppAttest.attest(ctx.scope, ctx.device, params, opts || ctx.opts) end)

    {result, reasons}
  end

  defp put_app_links(links) do
    original = Application.fetch_env!(:kanban, :app_links)
    Application.put_env(:kanban, :app_links, links)
    on_exit(fn -> Application.put_env(:kanban, :app_links, original) end)
  end

  describe "attest/4" do
    test "a genuine statement marks the device, with the time and the kind of check", ctx do
      made = statement(ctx)

      assert {:ok, device} = AppAttest.attest(ctx.scope, ctx.device, made.params, ctx.opts)

      assert device.attestation_kind == :app_attest
      assert device.attestation_checked_at == @now
      assert device.attestation_environment == :production
      assert device.app_attest_counter == 0
      assert device.app_attest_key_id == Base.encode64(made.key_id)
      assert device.app_attest_public_key == Base.url_encode64(made.public_key, padding: false)
      assert ctx.device |> stored() |> Devices.attested?()
    end

    test "nothing of the statement but the key is stored", ctx do
      made = statement(ctx)
      {:ok, _device} = AppAttest.attest(ctx.scope, ctx.device, made.params, ctx.opts)

      # As the database holds them: inspecting a struct would hide a redacted field.
      %{rows: [[device_row]]} =
        Repo.query!("SELECT d::text FROM user_devices d WHERE id = $1", [ctx.device.id])

      %{rows: [[nonce_row]]} = Repo.query!("SELECT n::text FROM device_nonces n")

      assert device_row =~ made.params["key_id"]
      refute device_row =~ made.attestation
      assert nonce_row =~ "attestation_challenge"
      refute nonce_row =~ made.params["challenge"]
    end

    test "each wrong part is refused for its own reason, with one answer", ctx do
      wrong = fn opts -> send_params(ctx, statement(ctx, opts).params) end

      assert wrong.(app_id: "TEST123456.com.stride.other") == refused(:app_id)
      assert wrong.(certificates: &Enum.reverse/1) == refused(:chain)
      assert wrong.(nonce: <<0::256>>) == refused(:nonce)
      assert wrong.(environment: :development) == refused(:environment)
      assert wrong.(key_id: <<0::256>>) == refused(:key_id)
      assert wrong.(credential_id: <<0::256>>) == refused(:credential_id)
      assert wrong.(counter: 1) == refused(:counter)
      assert wrong.(extensions: build_extensions(5)) == refused(:distribution)
      assert wrong.(extensions: build_extensions(4, "")) == refused(:bundle_version)
      assert wrong.(object: fn _object -> [] end) == refused(:malformed)

      assert is_nil(stored(ctx.device).attestation_kind)
    end

    test "a chain to another root is refused", ctx do
      assert send_params(ctx, statement(ctx).params,
               root: apple_ca_fixture(now: @now).root,
               now: @now
             ) ==
               refused(:chain)
    end

    test "without a root of its own, only Apple's is taken", ctx do
      assert send_params(ctx, statement(ctx).params, now: @now) == refused(:chain)
    end

    test "a development attestation passes where the server takes development", ctx do
      opts = Keyword.put(ctx.opts, :environments, [:production, :development])
      made = statement(ctx, environment: :development)

      assert {:ok, device} = AppAttest.attest(ctx.scope, ctx.device, made.params, opts)
      assert device.attestation_environment == :development
      # This server takes production only, so the mark does not count here.
      refute Devices.attested?(device)
    end

    test "the log names the reason and nothing that was sent", ctx do
      made = statement(ctx, counter: 1)

      {_result, _reasons, log} =
        logged(fn -> AppAttest.attest(ctx.scope, ctx.device, made.params, ctx.opts) end)

      assert log =~ "App Attest refused: counter"
      refute log =~ made.attestation
      refute log =~ made.params["challenge"]
      refute log =~ made.params["key_id"]
      refute log =~ "#{ctx.device.id}"
    end

    test "another person's device is not found", ctx do
      made = statement(ctx)

      assert AppAttest.attest(user_scope_fixture(), ctx.device, made.params, ctx.opts) ==
               {:error, :not_found}

      assert AppAttest.challenge(user_scope_fixture(), ctx.device) == {:error, :not_found}
      assert is_nil(stored(ctx.device).attestation_kind)
    end

    test "an Android device is refused", ctx do
      android = device_fixture(ctx.scope, %{platform: :android, client_id: "stride-android"})
      made = attestation_fixture(ctx.ca, new_challenge(ctx, android))

      assert send_params(%{ctx | device: android}, made.params) == refused(:wrong_platform)
    end

    test "a server without its app ids refuses every check and does not crash", ctx do
      made = statement(ctx)

      put_app_links([])
      assert send_params(ctx, made.params) == refused(:not_configured)
      put_app_links(ios_team_id: "TEST123456")
      assert send_params(ctx, made.params) == refused(:not_configured)
      put_app_links(ios_team_id: "", ios_bundle_id: "com.stride.test")
      assert send_params(ctx, made.params) == refused(:not_configured)
    end

    test "the app ids are the ones the app's links use", ctx do
      put_app_links(ios_team_id: "OTHER23456", ios_bundle_id: "com.stride.moved")

      assert send_params(ctx, statement(ctx).params) == refused(:app_id)

      made = statement(ctx, app_id: "OTHER23456.com.stride.moved")
      assert {:ok, _device} = AppAttest.attest(ctx.scope, ctx.device, made.params, ctx.opts)
    end
  end

  describe "attest/4 with a challenge that is no good" do
    test "a challenge used twice is refused, also after the first answer failed", ctx do
      made = statement(ctx)
      wrong = %{made.params | "attestation" => "%%%"}

      assert send_params(ctx, wrong) == refused(:malformed)
      assert send_params(ctx, made.params) == refused(:challenge_used)
      assert is_nil(stored(ctx.device).attestation_kind)
    end

    test "a challenge that marked this device cannot be sent for it again", ctx do
      made = statement(ctx)
      {:ok, _device} = AppAttest.attest(ctx.scope, ctx.device, made.params, ctx.opts)

      # The device as it was read before it was marked.
      assert send_params(ctx, made.params) == refused(:challenge_used)
    end

    test "a challenge is refused once its five minutes are over", ctx do
      made = statement(ctx)

      assert send_params(ctx, made.params, root: ctx.ca.root, now: later(300)) ==
               refused(:challenge_expired)
    end

    test "a challenge given to another device of the same person is refused", ctx do
      other = device_fixture(ctx.scope)
      made = attestation_fixture(ctx.ca, new_challenge(ctx, other))

      assert send_params(ctx, made.params) == refused(:challenge_unknown)
    end

    test "a challenge the app made up is refused", ctx do
      made = attestation_fixture(ctx.ca, "made up")

      assert send_params(ctx, made.params) == refused(:challenge_unknown)
    end

    test "a statement over another open challenge is refused", ctx do
      made = statement(ctx)
      swapped = %{made.params | "challenge" => new_challenge(ctx)}

      assert send_params(ctx, swapped) == refused(:nonce)
    end
  end

  describe "attest/4 with broken or huge input" do
    test "missing fields and fields that are not text are refused", ctx do
      params = statement(ctx).params

      assert send_params(ctx, %{}) == refused(:malformed)
      assert send_params(ctx, Map.delete(params, "challenge")) == refused(:malformed)
      assert send_params(ctx, %{params | "key_id" => nil}) == refused(:malformed)
      assert send_params(ctx, %{params | "attestation" => %{"a" => 1}}) == refused(:malformed)
      assert send_params(ctx, %{params | "challenge" => ["a"]}) == refused(:malformed)
    end

    test "a key id that is not 32 bytes of base64 is refused", ctx do
      params = statement(ctx).params

      assert send_params(ctx, %{params | "key_id" => ""}) == refused(:malformed)
      assert send_params(ctx, %{params | "key_id" => "%%%"}) == refused(:malformed)

      assert send_params(ctx, %{params | "key_id" => Base.encode64(<<0::248>>)}) ==
               refused(:malformed)

      # The challenge was never looked at, so it is still good.
      assert {:ok, _device} = AppAttest.attest(ctx.scope, ctx.device, params, ctx.opts)
    end

    test "a huge statement is refused for its size", ctx do
      params = %{statement(ctx).params | "attestation" => String.duplicate("A", 100_000)}

      assert send_params(ctx, params) == refused(:too_large)
    end

    test "bytes that are not text are refused without a crash", ctx do
      params = statement(ctx).params

      assert send_params(ctx, %{params | "challenge" => <<0xFF, 0x00>>}) ==
               refused(:challenge_unknown)

      assert send_params(ctx, %{params | "attestation" => <<0xFF, 0x00>>}) == refused(:malformed)
    end
  end

  describe "two attestations for one device" do
    test "the second of two read at the same moment keeps the first key", ctx do
      first = statement(ctx)
      second = statement(ctx)

      # Both hold the device as it was before either was stored.
      assert {:ok, _device} = AppAttest.attest(ctx.scope, ctx.device, first.params, ctx.opts)

      assert AppAttest.attest(ctx.scope, ctx.device, second.params, ctx.opts) ==
               {:error, :already_attested}

      assert stored(ctx.device).app_attest_key_id == Base.encode64(first.key_id)
    end

    test "of two sent together exactly one is kept", ctx do
      made = [statement(ctx), statement(ctx)]

      results =
        made
        |> Enum.map(
          &Task.async(fn -> AppAttest.attest(ctx.scope, ctx.device, &1.params, ctx.opts) end)
        )
        |> Task.await_many()

      assert [{:ok, %Device{} = kept}] = Enum.filter(results, &match?({:ok, _device}, &1))
      assert {:error, :already_attested} in results
      assert stored(ctx.device).app_attest_key_id == kept.app_attest_key_id
    end

    test "the device's row is locked before it is marked", ctx do
      made = statement(ctx)

      {{:ok, _device}, locks} =
        row_locks(fn -> AppAttest.attest(ctx.scope, ctx.device, made.params, ctx.opts) end)

      assert locks == [{"user_devices", "FOR UPDATE", [ctx.device.id]}]
    end

    test "a device already checked keeps its key, its time and a new challenge", ctx do
      first = statement(ctx)
      {:ok, device} = AppAttest.attest(ctx.scope, ctx.device, first.params, ctx.opts)
      second = statement(ctx)

      assert AppAttest.attest(ctx.scope, device, second.params,
               root: ctx.ca.root,
               now: later(60)
             ) == {:error, :already_attested}

      assert stored(ctx.device).attestation_checked_at == @now

      assert AttestationChallenges.use_up(device, second.params["challenge"], @now) == :ok
    end

    test "one key cannot mark two devices", ctx do
      other = device_fixture(ctx.scope)
      made = statement(ctx)

      again =
        attestation_fixture(ctx.ca, new_challenge(ctx, other), key: made.private_key)

      {:ok, _device} = AppAttest.attest(ctx.scope, ctx.device, made.params, ctx.opts)

      assert send_params(%{ctx | device: other}, again.params) == refused(:key_in_use)
      assert is_nil(stored(other).attestation_kind)
    end

    test "a device revoked while its statement was on the way is not marked", ctx do
      made = statement(ctx)
      {:ok, _device} = Devices.revoke_device(ctx.scope, ctx.device)

      assert AppAttest.attest(ctx.scope, ctx.device, made.params, ctx.opts) == {:error, :revoked}
      assert is_nil(stored(ctx.device).attestation_kind)
    end
  end

  describe "a device that never attests" do
    test "a device that never attests keeps an empty result and works as today", ctx do
      {device, issued} = device_with_tokens_fixture(ctx.scope)

      refute Devices.attested?(device)
      assert {:ok, found} = Devices.fetch_by_access_token(issued.access_token)
      assert found.id == device.id
      assert {:ok, _pair} = Devices.rotate_refresh_token(issued.refresh_token)
      assert is_nil(stored(device).attestation_kind)
      assert is_nil(stored(device).attestation_checked_at)
      assert is_nil(stored(device).app_attest_key_id)
    end

    test "a refused check leaves the device signed in", ctx do
      {device, issued} = device_with_tokens_fixture(ctx.scope)

      assert send_params(%{ctx | device: device}, %{}) == refused(:malformed)
      assert {:ok, _device} = Devices.fetch_by_access_token(issued.access_token)
      assert {:ok, _pair} = Devices.rotate_refresh_token(issued.refresh_token)
    end
  end

  describe "revoking" do
    test "clears the check and frees the key for the phone's next sign-in", ctx do
      made = statement(ctx)
      {:ok, device} = AppAttest.attest(ctx.scope, ctx.device, made.params, ctx.opts)
      {:ok, _revoked} = Devices.revoke_device(ctx.scope, device)

      row = stored(ctx.device)
      assert is_nil(row.attestation_kind)
      assert is_nil(row.attestation_checked_at)
      assert is_nil(row.attestation_environment)
      assert is_nil(row.app_attest_key_id)
      assert is_nil(row.app_attest_public_key)
      assert is_nil(row.app_attest_counter)
    end
  end

  describe "check_assertion/4" do
    setup ctx do
      made = statement(ctx)
      {:ok, device} = AppAttest.attest(ctx.scope, ctx.device, made.params, ctx.opts)
      %{device: device, key: made.private_key}
    end

    # Signs a new challenge with `counter`, and sends it for `device`.
    defp sign_and_check(ctx, counter, opts \\ []) do
      data = client_data(new_challenge(ctx))
      signed = assertion_fixture(ctx.key, data, Keyword.put(opts, :counter, counter))

      check(Keyword.get(opts, :device, ctx.device), signed, data)
    end

    defp check(device, signed, data, now \\ @now) do
      {result, reasons, _log} =
        logged(fn -> AppAttest.check_assertion(device, signed, data, now: now) end)

      {result, reasons}
    end

    defp assertion_refused(reason),
      do: {{:error, :assertion_refused}, ["App Attest refused: #{reason}"]}

    test "an assertion with a rising counter passes", ctx do
      assert {{:ok, %Device{app_attest_counter: 1}}, []} = sign_and_check(ctx, 1)
      assert {{:ok, %Device{app_attest_counter: 2}}, []} = sign_and_check(ctx, 2)
      # Apple's counter may skip numbers.
      assert {{:ok, %Device{app_attest_counter: 40}}, []} = sign_and_check(ctx, 40)
      assert stored(ctx.device).app_attest_counter == 40
    end

    test "an equal counter is refused", ctx do
      assert {{:ok, _device}, []} = sign_and_check(ctx, 5)
      assert sign_and_check(ctx, 5) == assertion_refused(:counter)
      assert stored(ctx.device).app_attest_counter == 5
    end

    test "a lower counter is refused and the stored one stays", ctx do
      assert {{:ok, _device}, []} = sign_and_check(ctx, 5)
      assert sign_and_check(ctx, 4) == assertion_refused(:counter)
      assert sign_and_check(ctx, 0) == assertion_refused(:counter)
      assert stored(ctx.device).app_attest_counter == 5
      assert {{:ok, _device}, []} = sign_and_check(ctx, 6)
    end

    test "the first counter must be above the 0 of the attestation", ctx do
      assert sign_and_check(ctx, 0) == assertion_refused(:counter)
      assert {{:ok, _device}, []} = sign_and_check(ctx, 1)
    end

    test "the highest counter passes once and nothing passes after it", ctx do
      highest = 0xFFFFFFFF

      assert {{:ok, _device}, []} = sign_and_check(ctx, highest)
      assert sign_and_check(ctx, highest) == assertion_refused(:counter)
      assert sign_and_check(ctx, 1) == assertion_refused(:counter)
      assert stored(ctx.device).app_attest_counter == highest
    end

    test "the counter in the database decides, not the one read earlier", ctx do
      stale = ctx.device
      assert {{:ok, _device}, []} = sign_and_check(ctx, 9)

      assert stale.app_attest_counter == 0
      assert sign_and_check(ctx, 3, device: stale) == assertion_refused(:counter)
      assert stored(ctx.device).app_attest_counter == 9
    end

    test "one signature sent twice passes once", ctx do
      data = client_data(new_challenge(ctx))
      signed = assertion_fixture(ctx.key, data)

      assert {{:ok, _device}, []} = check(ctx.device, signed, data)
      assert check(ctx.device, signed, data) == assertion_refused(:challenge_used)
    end

    test "a challenge that expired, or was never given, is refused", ctx do
      data = client_data(new_challenge(ctx))
      signed = assertion_fixture(ctx.key, data)
      invented = client_data("made up")

      assert check(ctx.device, signed, data, later(300)) == assertion_refused(:challenge_expired)

      assert check(ctx.device, assertion_fixture(ctx.key, invented), invented) ==
               assertion_refused(:challenge_unknown)

      assert stored(ctx.device).app_attest_counter == 0
    end

    test "a signature by another key, or for another app, is refused", ctx do
      other = X509.PrivateKey.new_ec(:secp256r1)

      assert sign_and_check(%{ctx | key: other}, 1) == assertion_refused(:signature)

      assert sign_and_check(ctx, 1, app_id: "TEST123456.com.other") ==
               assertion_refused(:app_id)

      assert stored(ctx.device).app_attest_counter == 0
    end

    test "a developer's build is refused for a production key", ctx do
      assert sign_and_check(ctx, 1, extensions: build_extensions(3)) ==
               assertion_refused(:distribution)

      assert sign_and_check(ctx, 1, extensions: build_extensions(4, "")) ==
               assertion_refused(:bundle_version)
    end

    test "a device that never proved itself is refused", ctx do
      assert sign_and_check(ctx, 1, device: device_fixture(ctx.scope)) ==
               assertion_refused(:not_attested)
    end

    test "a device revoked meanwhile is refused", ctx do
      {:ok, _revoked} = Devices.revoke_device(ctx.scope, ctx.device)

      assert sign_and_check(ctx, 1) == assertion_refused(:not_attested)
      assert is_nil(stored(ctx.device).app_attest_counter)
    end

    test "broken or huge input is refused without a crash", ctx do
      data = client_data(new_challenge(ctx))

      assert check(ctx.device, nil, data) == assertion_refused(:malformed)
      assert check(ctx.device, "AAAA", nil) == assertion_refused(:malformed)
      assert check(ctx.device, "AAAA", "not json") == assertion_refused(:malformed)
      assert check(ctx.device, "AAAA", "[1]") == assertion_refused(:malformed)
      assert check(ctx.device, "AAAA", ~s({"challenge":1})) == assertion_refused(:malformed)

      assert check(ctx.device, String.duplicate("A", 100_000), data) ==
               assertion_refused(:too_large)
    end
  end
end
