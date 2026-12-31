defmodule Kanban.Devices.AttestationChallengesTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.DevicesFixtures

  alias Kanban.Devices.AttestationChallenges
  alias Kanban.Devices.Nonce
  alias Kanban.Devices.Nonces

  @now ~U[2026-12-31 12:00:00Z]

  setup do
    scope = user_scope_fixture()
    %{device: device_fixture(scope), other: device_fixture(scope)}
  end

  defp later(seconds), do: DateTime.add(@now, seconds, :second)

  describe "issue/2" do
    test "gives 32 random bytes for five minutes, and stores only their hash", ctx do
      %{challenge: challenge, expires_at: expires_at} =
        AttestationChallenges.issue(ctx.device, @now)

      assert {:ok, <<_::binary-32>>} = Base.url_decode64(challenge, padding: false)
      assert expires_at == ~U[2026-12-31 12:05:00Z]
      assert AttestationChallenges.ttl_seconds() == 300

      row = Repo.one!(Nonce)
      assert row.kind == :attestation_challenge
      assert row.device_id == ctx.device.id
      assert row.expires_at == expires_at
      assert is_nil(row.used_at)
      refute row.key_hash =~ challenge
    end

    test "gives another challenge each time", ctx do
      first = AttestationChallenges.issue(ctx.device, @now).challenge
      second = AttestationChallenges.issue(ctx.device, @now).challenge

      refute first == second
      assert AttestationChallenges.use_up(ctx.device, first, @now) == :ok
      assert AttestationChallenges.use_up(ctx.device, second, @now) == :ok
    end
  end

  describe "use_up/3" do
    setup ctx do
      %{challenge: AttestationChallenges.issue(ctx.device, @now).challenge}
    end

    test "a used challenge is refused", ctx do
      assert AttestationChallenges.use_up(ctx.device, ctx.challenge, later(1)) == :ok
      assert Repo.one!(Nonce).used_at == later(1)

      assert AttestationChallenges.use_up(ctx.device, ctx.challenge, later(2)) ==
               {:error, :challenge_used}

      # The first use is the one on record.
      assert Repo.one!(Nonce).used_at == later(1)
    end

    test "a used challenge is still called used after it expired", ctx do
      :ok = AttestationChallenges.use_up(ctx.device, ctx.challenge, @now)

      assert AttestationChallenges.use_up(ctx.device, ctx.challenge, later(301)) ==
               {:error, :challenge_used}
    end

    test "an expired challenge is refused", ctx do
      assert AttestationChallenges.use_up(ctx.device, ctx.challenge, later(301)) ==
               {:error, :challenge_expired}

      assert is_nil(Repo.one!(Nonce).used_at)
    end

    test "a challenge is refused at exactly its expiry", ctx do
      assert AttestationChallenges.use_up(ctx.device, ctx.challenge, later(300)) ==
               {:error, :challenge_expired}
    end

    test "a challenge is taken in its last second", ctx do
      assert AttestationChallenges.use_up(ctx.device, ctx.challenge, later(299)) == :ok
    end

    test "another device's challenge is unknown, and stays usable by its own", ctx do
      assert AttestationChallenges.use_up(ctx.other, ctx.challenge, @now) ==
               {:error, :challenge_unknown}

      assert AttestationChallenges.use_up(ctx.device, ctx.challenge, @now) == :ok
    end

    test "text the server never gave is unknown", ctx do
      assert AttestationChallenges.use_up(ctx.device, "", @now) == {:error, :challenge_unknown}

      assert AttestationChallenges.use_up(ctx.device, "guess", @now) ==
               {:error, :challenge_unknown}

      assert AttestationChallenges.use_up(ctx.device, <<0xFF, 0>>, @now) ==
               {:error, :challenge_unknown}
    end

    test "a socket token of the same device is not a challenge", ctx do
      :ok = Nonces.use_socket_token(ctx.device, "socket-token-id", @now)

      assert AttestationChallenges.use_up(ctx.device, "socket-token-id", @now) ==
               {:error, :challenge_unknown}
    end
  end

  test "the sweep deletes an expired challenge and keeps one still open", ctx do
    AttestationChallenges.issue(ctx.device, @now)
    open = AttestationChallenges.issue(ctx.device, later(60)).challenge

    assert 300 |> later() |> Nonces.sweep_expired() == 1
    assert AttestationChallenges.use_up(ctx.device, open, later(300)) == :ok
  end
end
