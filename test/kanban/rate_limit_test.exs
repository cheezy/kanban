defmodule Kanban.RateLimitTest do
  # async: false because the limiter is toggled on globally here; the broad
  # suite runs with it disabled (config/test.exs).
  use ExUnit.Case, async: false

  import Kanban.TelemetryHelpers

  alias Kanban.RateLimit

  setup do
    original = Application.get_env(:kanban, Kanban.RateLimit)
    # Enable with the module defaults (no surface overrides) so the thresholds
    # asserted below match @default_limits.
    Application.put_env(:kanban, Kanban.RateLimit, enabled: true)
    on_exit(fn -> Application.put_env(:kanban, Kanban.RateLimit, original) end)
    :ok
  end

  # Each test uses a unique IP/identity so the shared ETS bucket store does not
  # bleed state between tests (the limiter is started once for the whole app).
  defp unique_ip, do: {10, :rand.uniform(255), :rand.uniform(255), :rand.uniform(255)}
  defp unique_email, do: "u#{System.unique_integer([:positive])}@example.com"

  describe "check/2 (per-submission surfaces)" do
    test "allows submissions up to the IP+identity limit, then denies" do
      ip = unique_ip()
      email = unique_email()
      # :reset default id_limit is 3
      assert :ok = RateLimit.check(:reset, ip: ip, identity: email)
      assert :ok = RateLimit.check(:reset, ip: ip, identity: email)
      assert :ok = RateLimit.check(:reset, ip: ip, identity: email)
      assert {:error, {:rate_limited, retry}} = RateLimit.check(:reset, ip: ip, identity: email)
      assert is_integer(retry) and retry > 0
    end

    test "different identities on the same IP are limited independently (up to the IP ceiling)" do
      ip = unique_ip()
      # Two different emails each get their own id-limit of 3; the IP ceiling
      # (15) is high enough not to interfere here.
      for _ <- 1..3, do: assert(:ok = RateLimit.check(:reset, ip: ip, identity: unique_email()))
      # A brand-new identity on that IP is still allowed.
      assert :ok = RateLimit.check(:reset, ip: ip, identity: unique_email())
    end

    test "the IP-only ceiling denies once exceeded even for fresh identities" do
      ip = unique_ip()
      # :reset ip_limit is 15. Spend the ceiling across many identities (each
      # under its own id_limit of 3).
      for _ <- 1..15, do: RateLimit.check(:reset, ip: ip, identity: unique_email())

      assert {:error, {:rate_limited, _}} =
               RateLimit.check(:reset, ip: ip, identity: unique_email())
    end
  end

  describe ":sso surface" do
    test "limits single sign-on requests per IP" do
      ip = unique_ip()
      for _ <- 1..60, do: assert(:ok = RateLimit.check(:sso, ip: ip))
      assert {:error, {:rate_limited, _}} = RateLimit.check(:sso, ip: ip)
      assert :ok = RateLimit.check(:sso, ip: unique_ip())
    end
  end

  describe ":scim surface (W2247)" do
    test "a token's failures are limited on its own key first" do
      ip = unique_ip()
      for _ <- 1..10, do: RateLimit.record_failure(:scim, ip: ip, identity: "token:aaaa")

      assert {:error, {:rate_limited, _}} = RateLimit.peek(:scim, ip: ip, identity: "token:aaaa")
      # Another tenant behind the same egress IP is not locked out.
      assert :ok = RateLimit.peek(:scim, ip: ip, identity: "token:bbbb")
    end

    test "the IP ceiling bounds guessing across many tokens" do
      ip = unique_ip()

      for n <- 1..100,
          do: RateLimit.record_failure(:scim, ip: ip, identity: "token:#{n}")

      assert {:error, {:rate_limited, _}} = RateLimit.peek(:scim, ip: ip, identity: "token:new")
    end

    test "uses the documented defaults" do
      assert RateLimit.__limits__(:scim) == %{scale_ms: 60_000, id_limit: 10, ip_limit: 100}
    end
  end

  describe "peek/2 + record_failure/2 (login / api_token)" do
    test "peek does not consume the budget" do
      ip = unique_ip()
      email = unique_email()
      # Peeking many times never denies on its own.
      for _ <- 1..50, do: assert(:ok = RateLimit.peek(:login, ip: ip, identity: email))
    end

    test "recorded failures eventually cause peek to deny" do
      ip = unique_ip()
      email = unique_email()
      # login id_limit is 10; record failures until the budget is spent.
      for _ <- 1..11, do: RateLimit.record_failure(:login, ip: ip, identity: email)
      assert {:error, {:rate_limited, _}} = RateLimit.peek(:login, ip: ip, identity: email)
    end

    test "a fresh IP/identity is not blocked" do
      assert :ok = RateLimit.peek(:login, ip: unique_ip(), identity: unique_email())
    end
  end

  describe "api_token (IP-only, no identity)" do
    test "denies after the IP failure budget is exceeded" do
      ip = unique_ip()
      # api_token ip_limit is 20.
      for _ <- 1..21, do: RateLimit.record_failure(:api_token, ip: ip)
      assert {:error, {:rate_limited, _}} = RateLimit.peek(:api_token, ip: ip)
    end

    test "separate IPs have independent budgets" do
      for _ <- 1..21, do: RateLimit.record_failure(:api_token, ip: unique_ip())
      assert :ok = RateLimit.peek(:api_token, ip: unique_ip())
    end
  end

  describe "input normalization" do
    test "identity is case- and whitespace-insensitive" do
      ip = unique_ip()
      RateLimit.check(:reset, ip: ip, identity: "Foo@Example.com")
      RateLimit.check(:reset, ip: ip, identity: "  foo@example.com ")
      RateLimit.check(:reset, ip: ip, identity: "FOO@EXAMPLE.COM")
      # Three submissions to the SAME normalized identity exhaust id_limit (3).
      assert {:error, {:rate_limited, _}} =
               RateLimit.check(:reset, ip: ip, identity: "foo@example.com")
    end

    test "accepts a string IP as well as a tuple" do
      assert :ok = RateLimit.check(:issue, ip: "203.0.113.7", identity: unique_email())
    end

    test "a nil/blank identity falls back to the IP-only ceiling without crashing" do
      assert :ok = RateLimit.check(:issue, ip: unique_ip(), identity: nil)
      assert :ok = RateLimit.check(:issue, ip: unique_ip(), identity: "   ")
    end
  end

  describe ":two_factor surface (identity-only)" do
    test "limits per identity with no IP ceiling" do
      user_a = "user:#{System.unique_integer([:positive])}"
      user_b = "user:#{System.unique_integer([:positive])}"

      # default id_limit is 10 failures in the window
      for _ <- 1..10, do: RateLimit.record_failure(:two_factor, identity: user_a)

      assert {:error, {:rate_limited, _}} = RateLimit.peek(:two_factor, identity: user_a)
      # another user (same absent IP) is unaffected: there is no shared IP bucket
      assert :ok = RateLimit.peek(:two_factor, identity: user_b)
    end

    test "allows up to the limit before denying" do
      user = "user:#{System.unique_integer([:positive])}"

      for _ <- 1..9, do: RateLimit.record_failure(:two_factor, identity: user)

      assert :ok = RateLimit.peek(:two_factor, identity: user)
    end
  end

  describe ":invite surface (identity-only, W2219)" do
    test "allows 20 invitations per inviter per hour, then refuses; another inviter is unaffected" do
      inviter = "user:#{System.unique_integer([:positive])}"
      other = "user:#{System.unique_integer([:positive])}"

      for _ <- 1..20, do: assert(:ok = RateLimit.check(:invite, identity: inviter))

      assert {:error, {:rate_limited, _}} = RateLimit.check(:invite, identity: inviter)
      assert :ok = RateLimit.check(:invite, identity: other)
      assert %{scale_ms: 3_600_000, id_limit: 20} = RateLimit.__limits__(:invite)
    end

    test "has no IP ceiling: inviters behind one IP do not block each other" do
      ip = unique_ip()

      for _ <- 1..25 do
        assert :ok =
                 RateLimit.check(:invite,
                   ip: ip,
                   identity: "user:#{System.unique_integer([:positive])}"
                 )
      end
    end
  end

  describe ":api_denied_audit surface (identity-only)" do
    test "allows one audit row per token and gate per 5 minutes; another key is unaffected" do
      key = "token:#{System.unique_integer([:positive])}:api_board_read"
      other = "token:#{System.unique_integer([:positive])}:api_board_read"

      assert :ok = RateLimit.check(:api_denied_audit, identity: key)
      assert {:error, {:rate_limited, _}} = RateLimit.check(:api_denied_audit, identity: key)
      assert :ok = RateLimit.check(:api_denied_audit, identity: other)
      assert RateLimit.__limits__(:api_denied_audit) == %{scale_ms: 300_000, id_limit: 1}
    end
  end

  describe "OAuth token endpoint surfaces" do
    test ":oauth_token and :oauth_revoke are IP-only and :oauth_device is identity-only" do
      assert RateLimit.__limits__(:oauth_token) == %{scale_ms: 60_000, ip_limit: 60}
      assert RateLimit.__limits__(:oauth_revoke) == %{scale_ms: 60_000, ip_limit: 30}
      assert RateLimit.__limits__(:oauth_device) == %{scale_ms: 60_000, id_limit: 10}
    end

    test ":release_signup is IP-only, 10 signups an hour" do
      assert RateLimit.__limits__(:release_signup) == %{scale_ms: 3_600_000, ip_limit: 10}
    end

    test ":agent_session is identity-only, 60 session signals a minute per token" do
      assert RateLimit.__limits__(:agent_session) == %{scale_ms: 60_000, id_limit: 60}
    end

    test ":review_approval is identity-only, 20 requests a minute per device" do
      assert RateLimit.__limits__(:review_approval) == %{scale_ms: 60_000, id_limit: 20}
    end

    test ":attachment_upload is identity-only, 20 photos a minute per device" do
      assert RateLimit.__limits__(:attachment_upload) == %{scale_ms: 60_000, id_limit: 20}
    end

    test ":device_attestation is identity-only, 10 device checks a minute per device" do
      assert RateLimit.__limits__(:device_attestation) == %{scale_ms: 60_000, id_limit: 10}

      device = "device:#{System.unique_integer([:positive])}"
      results = for _ <- 1..11, do: RateLimit.check(:device_attestation, identity: device)

      assert Enum.count(results, &(&1 == :ok)) == 10
      assert {:error, {:rate_limited, _}} = List.last(results)
    end

    test ":oauth_device counts one device across addresses; another device is unaffected" do
      device = "device:#{System.unique_integer([:positive])}"
      other = "device:#{System.unique_integer([:positive])}"

      for _ <- 1..10, do: assert(:ok = RateLimit.check(:oauth_device, identity: device))

      assert {:error, {:rate_limited, _}} = RateLimit.check(:oauth_device, identity: device)
      assert :ok = RateLimit.check(:oauth_device, identity: other)
    end
  end

  describe ":attachment_download surface (identity-only)" do
    test ":attachment_download surface limits per token identity" do
      token = "token:#{System.unique_integer([:positive])}"
      other = "token:#{System.unique_integer([:positive])}"
      attach_telemetry([:kanban, :rate_limit, :denied])

      assert RateLimit.__limits__(:attachment_download) == %{scale_ms: 60_000, id_limit: 60}

      # Called with the token identity and no IP, as KanbanWeb.API.AttachmentActions
      # does, so one token has one bucket wherever its requests come from.
      for _ <- 1..60, do: assert(:ok = RateLimit.check(:attachment_download, identity: token))

      assert {:error, {:rate_limited, retry}} =
               RateLimit.check(:attachment_download, identity: token)

      assert is_integer(retry) and retry > 0 and retry <= 60_000

      assert_received {:telemetry_event, [:kanban, :rate_limit, :denied], %{count: 1},
                       %{surface: :attachment_download}}

      assert :ok = RateLimit.check(:attachment_download, identity: other)
    end
  end

  describe ":import_rewrite surface (identity-only)" do
    test ":import_rewrite surface limits per token identity" do
      token = "token:#{System.unique_integer([:positive])}"
      other = "token:#{System.unique_integer([:positive])}"
      attach_telemetry([:kanban, :rate_limit, :denied])

      assert RateLimit.__limits__(:import_rewrite) == %{scale_ms: 60_000, id_limit: 60}

      # Called with the token identity and no IP, as Kanban.Imports.RewriteApi does.
      for _ <- 1..60, do: assert(:ok = RateLimit.check(:import_rewrite, identity: token))

      assert {:error, {:rate_limited, retry}} = RateLimit.check(:import_rewrite, identity: token)
      assert is_integer(retry) and retry > 0 and retry <= 60_000

      assert_received {:telemetry_event, [:kanban, :rate_limit, :denied], %{count: 1},
                       %{surface: :import_rewrite}}

      assert :ok = RateLimit.check(:import_rewrite, identity: other)
    end
  end

  describe ":org_audit_export surface (identity-only)" do
    test "allows 10 exports per user per hour, then refuses; another user is unaffected" do
      user = "user:#{System.unique_integer([:positive])}"
      other = "user:#{System.unique_integer([:positive])}"

      for _ <- 1..10, do: assert(:ok = RateLimit.check(:org_audit_export, identity: user))

      assert {:error, {:rate_limited, _}} = RateLimit.check(:org_audit_export, identity: user)
      assert :ok = RateLimit.check(:org_audit_export, identity: other)
      assert %{scale_ms: 3_600_000, id_limit: 10} = RateLimit.__limits__(:org_audit_export)
    end

    test "org_audit_export limit holds per user" do
      user = "user:#{System.unique_integer([:positive])}"

      # 25 parallel checks against a limit of 10: the count is taken atomically,
      # so exactly 10 are allowed however the calls interleave.
      results =
        1..25
        |> Task.async_stream(fn _ -> RateLimit.check(:org_audit_export, identity: user) end,
          max_concurrency: 25
        )
        |> Enum.map(fn {:ok, result} -> result end)

      assert Enum.count(results, &(&1 == :ok)) == 10
      assert Enum.count(results, &match?({:error, {:rate_limited, _}}, &1)) == 15
    end
  end

  describe ":audit_stream_test surface (identity-only)" do
    test "allows 10 test events per Organization per hour, then refuses; another is unaffected" do
      organization = "organization:#{System.unique_integer([:positive])}"
      other = "organization:#{System.unique_integer([:positive])}"
      attach_telemetry([:kanban, :rate_limit, :denied])

      assert RateLimit.__limits__(:audit_stream_test) == %{scale_ms: 3_600_000, id_limit: 10}

      for _ <- 1..10,
          do: assert(:ok = RateLimit.check(:audit_stream_test, identity: organization))

      assert {:error, {:rate_limited, retry}} =
               RateLimit.check(:audit_stream_test, identity: organization)

      assert is_integer(retry) and retry > 0 and retry <= 3_600_000

      assert_received {:telemetry_event, [:kanban, :rate_limit, :denied], %{count: 1},
                       %{surface: :audit_stream_test}}

      assert :ok = RateLimit.check(:audit_stream_test, identity: other)
    end
  end

  describe ":two_factor_challenge surface (IP-only)" do
    test "denies one IP after 30 failures spread across different users" do
      ip = unique_ip()

      for _ <- 1..30 do
        RateLimit.record_failure(:two_factor_challenge,
          ip: ip,
          identity: "user:#{System.unique_integer([:positive])}"
        )
      end

      assert {:error, {:rate_limited, _}} = RateLimit.peek(:two_factor_challenge, ip: ip)

      assert {:error, {:rate_limited, _}} =
               RateLimit.peek(:two_factor_challenge, ip: ip, identity: "user:fresh")
    end

    test "allows up to the limit, and another IP is unaffected" do
      ip = unique_ip()

      for _ <- 1..29, do: RateLimit.record_failure(:two_factor_challenge, ip: ip)

      assert :ok = RateLimit.peek(:two_factor_challenge, ip: ip)

      RateLimit.record_failure(:two_factor_challenge, ip: ip)

      assert {:error, {:rate_limited, _}} = RateLimit.peek(:two_factor_challenge, ip: ip)
      assert :ok = RateLimit.peek(:two_factor_challenge, ip: unique_ip())
    end
  end

  describe ":two_factor_daily surface (identity-only)" do
    test "denies a user after 30 failures in the day, from any IP" do
      user = "user:#{System.unique_integer([:positive])}"

      for _ <- 1..29, do: RateLimit.record_failure(:two_factor_daily, identity: user)
      assert :ok = RateLimit.peek(:two_factor_daily, identity: user)

      RateLimit.record_failure(:two_factor_daily, identity: user)

      assert {:error, {:rate_limited, retry_after_ms}} =
               RateLimit.peek(:two_factor_daily, identity: user)

      assert retry_after_ms > 300_000
      assert :ok = RateLimit.peek(:two_factor_daily, identity: "user:other")
    end
  end

  describe ":play_integrity surface (identity-only)" do
    test "allows 20 tokens a day for each user" do
      user = "user:#{System.unique_integer([:positive])}"
      other = "user:#{System.unique_integer([:positive])}"

      denied =
        Enum.reject(1..20, fn _ -> RateLimit.check(:play_integrity, identity: user) == :ok end)

      assert denied == []
      assert {:error, {:rate_limited, _}} = RateLimit.check(:play_integrity, identity: user)
      assert :ok = RateLimit.check(:play_integrity, identity: other)
    end
  end

  describe "telemetry" do
    @denied [:kanban, :rate_limit, :denied]

    test "denied emits rate_limit.denied" do
      ip = unique_ip()
      email = unique_email()
      attach_telemetry(@denied)

      for _ <- 1..3, do: assert(:ok = RateLimit.check(:reset, ip: ip, identity: email))
      refute_received {:telemetry_event, @denied, _, _}

      assert {:error, {:rate_limited, _}} = RateLimit.check(:reset, ip: ip, identity: email)

      assert_receive {:telemetry_event, @denied, %{count: 1}, metadata}
      # The surface only: never the key, the IP address or the email.
      assert metadata == %{surface: :reset}
    end

    test "an allowed check emits nothing" do
      attach_telemetry(@denied)

      assert :ok = RateLimit.check(:issue, ip: unique_ip(), identity: unique_email())
      assert :ok = RateLimit.peek(:login, ip: unique_ip(), identity: unique_email())

      refute_received {:telemetry_event, @denied, _, _}
    end

    test "a denied peek on an IP-keyed surface emits only the surface" do
      ip = unique_ip()
      attach_telemetry(@denied)

      # record_failure/2 discards its verdict, so it never reports a denial.
      for _ <- 1..21, do: RateLimit.record_failure(:api_token, ip: ip)
      refute_received {:telemetry_event, @denied, _, _}

      assert {:error, {:rate_limited, _}} = RateLimit.peek(:api_token, ip: ip)

      assert_receive {:telemetry_event, @denied, %{count: 1}, metadata}
      assert metadata == %{surface: :api_token}
    end
  end
end
