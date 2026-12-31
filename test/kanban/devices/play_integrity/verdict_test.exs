defmodule Kanban.Devices.PlayIntegrity.VerdictTest do
  use ExUnit.Case, async: true

  import Kanban.PlayIntegrityFixtures

  alias Kanban.Devices.PlayIntegrity.Verdict

  @now ~U[2026-12-31 12:00:00.000Z]
  @challenge Base.url_encode64(<<7::256>>, padding: false)

  setup do
    expected = %{
      package: "com.stride.test",
      fingerprints: [certificate_fingerprint()],
      challenge: @challenge,
      now: @now
    }

    %{expected: expected, verdict: verdict_fixture(@challenge, @now)}
  end

  # The answer once `value` stands at `path` of a good verdict.
  defp with_value(ctx, path, value),
    do: ctx.verdict |> put_in(path, value) |> Verdict.check(ctx.expected)

  defp without(ctx, path) do
    {_value, verdict} = pop_in(ctx.verdict, path)
    Verdict.check(verdict, ctx.expected)
  end

  # The answer for a verdict asked for `ms` before the check.
  defp aged(ctx, ms) do
    asked_at = DateTime.to_unix(@now, :millisecond) - ms
    with_value(ctx, ["requestDetails", "timestampMillis"], Integer.to_string(asked_at))
  end

  defp digest(bytes), do: Base.url_encode64(bytes, padding: false)

  test "a good verdict holds", ctx do
    assert Verdict.check(ctx.verdict, ctx.expected) == :ok
  end

  test "parts Google may add, and an unlicensed tester's app, are not read", ctx do
    assert with_value(ctx, ["newDetails"], %{"any" => "thing"}) == :ok
    assert with_value(ctx, ["accountDetails", "appLicensingVerdict"], "UNLICENSED") == :ok
    assert without(ctx, ["accountDetails"]) == :ok
  end

  describe "the app" do
    test "must be one Google Play knows", ctx do
      path = ["appIntegrity", "appRecognitionVerdict"]

      assert with_value(ctx, path, "UNRECOGNIZED_VERSION") == {:error, :app}
      assert with_value(ctx, path, "UNEVALUATED") == {:error, :app}
      assert with_value(ctx, path, ["PLAY_RECOGNIZED"]) == {:error, :app}
      assert without(ctx, path) == {:error, :app}
    end

    test "must be ours, and so must the one that asked", ctx do
      other = "com.stride.test.other"

      assert with_value(ctx, ["appIntegrity", "packageName"], other) == {:error, :package}

      assert with_value(ctx, ["requestDetails", "requestPackageName"], other) ==
               {:error, :package}

      assert without(ctx, ["appIntegrity", "packageName"]) == {:error, :package}
      assert without(ctx, ["requestDetails", "requestPackageName"]) == {:error, :package}
    end

    test "must be signed with our certificate", ctx do
      path = ["appIntegrity", "certificateSha256Digest"]
      ours = digest(certificate_fingerprint())

      assert with_value(ctx, path, [digest(<<0::256>>)]) == {:error, :certificate}
      assert with_value(ctx, path, []) == {:error, :certificate}
      assert with_value(ctx, path, ours) == {:error, :certificate}
      assert with_value(ctx, path, [nil]) == {:error, :certificate}
      assert with_value(ctx, path, ["not base64!"]) == {:error, :certificate}
      assert without(ctx, path) == {:error, :certificate}
    end

    test "one foreign certificate beside ours is refused", ctx do
      digests = [digest(certificate_fingerprint()), digest(<<0::256>>)]

      assert with_value(ctx, ["appIntegrity", "certificateSha256Digest"], digests) ==
               {:error, :certificate}
    end

    test "each of our certificates counts, with base64 padding or without", ctx do
      second = <<1::256>>
      ctx = put_in(ctx.expected.fingerprints, [certificate_fingerprint(), second])
      path = ["appIntegrity", "certificateSha256Digest"]

      assert with_value(ctx, path, [digest(second)]) == :ok
      assert with_value(ctx, path, [digest(second), digest(certificate_fingerprint())]) == :ok
      assert with_value(ctx, path, [Base.url_encode64(second)]) == :ok
    end
  end

  describe "the device" do
    @labels ["deviceIntegrity", "deviceRecognitionVerdict"]

    test "must pass Google's check", ctx do
      assert with_value(ctx, @labels, []) == {:error, :device}
      assert with_value(ctx, @labels, ["MEETS_BASIC_INTEGRITY"]) == {:error, :device}
      assert with_value(ctx, @labels, ["MEETS_VIRTUAL_INTEGRITY"]) == {:error, :device}
    end

    test "may have more labels than the one that counts", ctx do
      labels = ["MEETS_BASIC_INTEGRITY", "MEETS_DEVICE_INTEGRITY", "MEETS_STRONG_INTEGRITY"]

      assert with_value(ctx, @labels, labels) == :ok
    end

    test "without a verdict, or with one of another shape, is refused", ctx do
      assert without(ctx, @labels) == {:error, :device}
      assert without(ctx, ["deviceIntegrity"]) == {:error, :device}
      assert with_value(ctx, @labels, "MEETS_DEVICE_INTEGRITY") == {:error, :device}
      assert with_value(ctx, @labels, nil) == {:error, :device}
    end
  end

  describe "the challenge" do
    @nonce ["requestDetails", "nonce"]

    test "must be the one this server gave", ctx do
      assert with_value(ctx, @nonce, digest(<<8::256>>)) == {:error, :challenge}
      assert with_value(ctx, @nonce, "") == {:error, :challenge}
      assert with_value(ctx, @nonce, "not base64!") == {:error, :challenge}
      assert with_value(ctx, @nonce, 7) == {:error, :challenge}
    end

    test "is the same with base64 padding", ctx do
      assert with_value(ctx, @nonce, Base.url_encode64(<<7::256>>)) == :ok
    end

    test "is not taken from a standard request's hash", ctx do
      {_nonce, verdict} = pop_in(ctx.verdict, @nonce)
      verdict = put_in(verdict, ["requestDetails", "requestHash"], @challenge)

      assert Verdict.check(verdict, ctx.expected) == {:error, :challenge}
    end

    test "that is not base64 matches nothing, not even no nonce", ctx do
      ctx = put_in(ctx.expected.challenge, "not base64!")

      assert without(ctx, @nonce) == {:error, :challenge}
      assert with_value(ctx, @nonce, "not base64!") == {:error, :challenge}
    end
  end

  describe "the time" do
    @asked_at ["requestDetails", "timestampMillis"]

    test "may be 5 minutes ago, and not a millisecond more", ctx do
      assert aged(ctx, 0) == :ok
      assert aged(ctx, 299_999) == :ok
      assert aged(ctx, 300_000) == :ok
      assert aged(ctx, 300_001) == {:error, :too_old}
      assert aged(ctx, 301_000) == {:error, :too_old}
    end

    test "may be a minute ahead of this server's clock, and not a millisecond more", ctx do
      assert aged(ctx, -60_000) == :ok
      assert aged(ctx, -60_001) == {:error, :in_future}
    end

    test "is as long as a challenge lives", ctx do
      ttl = Kanban.Devices.AttestationChallenges.ttl_seconds() * 1000

      assert aged(ctx, ttl) == :ok
      assert aged(ctx, ttl + 1) == {:error, :too_old}
    end

    test "must be there, as a whole number in text", ctx do
      assert without(ctx, @asked_at) == {:error, :no_time}
      assert with_value(ctx, @asked_at, "") == {:error, :no_time}
      assert with_value(ctx, @asked_at, "yesterday") == {:error, :no_time}
      assert with_value(ctx, @asked_at, "1798718400000ms") == {:error, :no_time}
      assert with_value(ctx, @asked_at, nil) == {:error, :no_time}
    end
  end

  describe "an answer set for a tester in the Play Console" do
    test "is refused", ctx do
      assert with_value(ctx, ["testingDetails"], %{"isTestingResponse" => true}) ==
               {:error, :test_response}

      assert with_value(ctx, ["testingDetails"], %{"isTestingResponse" => "false"}) ==
               {:error, :test_response}

      assert with_value(ctx, ["testingDetails"], "false") == {:error, :test_response}
    end

    test "is not what a false or empty part says", ctx do
      assert with_value(ctx, ["testingDetails"], %{"isTestingResponse" => false}) == :ok
      assert with_value(ctx, ["testingDetails"], %{}) == :ok
    end
  end

  describe "missing parts" do
    test "an empty verdict is refused", ctx do
      assert Verdict.check(%{}, ctx.expected) == {:error, :app}
    end

    test "each part that is missing is refused", ctx do
      assert without(ctx, ["appIntegrity"]) == {:error, :app}
      assert without(ctx, ["requestDetails"]) == {:error, :package}
      assert without(ctx, ["deviceIntegrity"]) == {:error, :device}
    end

    test "a part of another shape counts as missing", ctx do
      assert with_value(ctx, ["appIntegrity"], nil) == {:error, :app}
      assert with_value(ctx, ["appIntegrity"], "PLAY_RECOGNIZED") == {:error, :app}
      assert with_value(ctx, ["requestDetails"], [@challenge]) == {:error, :package}
      assert with_value(ctx, ["deviceIntegrity"], ["MEETS_DEVICE_INTEGRITY"]) == {:error, :device}
    end
  end
end
