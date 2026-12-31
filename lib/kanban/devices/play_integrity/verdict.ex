defmodule Kanban.Devices.PlayIntegrity.Verdict do
  @moduledoc """
  Reads the verdict Google gave about an Android app and its device: the
  `tokenPayloadExternal` object of Play Integrity's answer
  (https://developer.android.com/google/play/integrity/verdicts).

  `check/2` does no I/O. It returns `:ok` when every one of these holds, and
  otherwise the first that does not, which is the reason that is logged:

    * `:test_response`: it is Google's own judgement, not an answer set for a
      tester in the Play Console;
    * `:app`: Google Play knows this version of the app (`PLAY_RECOGNIZED`);
    * `:package`: the app that asked, and the app that was judged, is ours;
    * `:certificate`: it names at least one signing certificate, and every one it
      names is ours;
    * `:device`: the device passes Google's check (`MEETS_DEVICE_INTEGRITY`);
    * `:challenge`: the nonce is the challenge this server gave;
    * `:no_time`, `:too_old` and `:in_future`: it was asked for at most
      5 minutes ago, as long as a challenge lives, and no more than a
      minute ahead of this server's clock.

  A part that is missing, or has another shape than Google documents, does not
  hold. A part this module does not name, such as the licensing verdict, is not
  read: Google adds parts over time, and a tester's app is not licensed.
  """

  @max_age_ms 300_000
  @max_ahead_ms 60_000

  @typedoc """
  What the verdict must say: the package, the raw SHA-256 fingerprints of its
  certificates, the challenge's text and the moment of the check.
  """
  @type expected :: %{
          package: String.t(),
          fingerprints: [binary()],
          challenge: String.t(),
          now: DateTime.t()
        }

  @type refusal ::
          :test_response
          | :app
          | :package
          | :certificate
          | :device
          | :challenge
          | :no_time
          | :too_old
          | :in_future

  @doc "Whether `payload` is a good verdict for `expected`."
  @spec check(map(), expected()) :: :ok | {:error, refusal()}
  def check(payload, expected) when is_map(payload) do
    request = part(payload, "requestDetails")

    with :ok <- holds(own_judgement?(payload), :test_response),
         :ok <- our_app(part(payload, "appIntegrity"), request, expected),
         :ok <- payload |> part("deviceIntegrity") |> sound_device?() |> holds(:device) do
      our_request(request, expected)
    end
  end

  defp our_app(app, request, expected) do
    with :ok <- holds(app["appRecognitionVerdict"] == "PLAY_RECOGNIZED", :app),
         :ok <- holds(our_package?(request, app, expected.package), :package) do
      holds(our_certificates?(app, expected.fingerprints), :certificate)
    end
  end

  defp our_request(request, expected) do
    with :ok <- holds(same_bytes?(request["nonce"], expected.challenge), :challenge) do
      fresh(request["timestampMillis"], expected.now)
    end
  end

  defp part(payload, key) do
    case payload do
      %{^key => part} when is_map(part) -> part
      _missing -> %{}
    end
  end

  defp holds(true, _reason), do: :ok
  defp holds(false, reason), do: {:error, reason}

  # Google leaves a false value out, so the part may be missing or empty.
  defp own_judgement?(%{"testingDetails" => details}) when is_map(details),
    do: Map.get(details, "isTestingResponse", false) == false

  defp own_judgement?(payload), do: not is_map_key(payload, "testingDetails")

  defp our_package?(request, app, package),
    do: request["requestPackageName"] == package and app["packageName"] == package

  defp our_certificates?(%{"certificateSha256Digest" => [_ | _] = digests}, fingerprints),
    do: Enum.all?(digests, &(decode(&1) in fingerprints))

  defp our_certificates?(_app, _fingerprints), do: false

  defp sound_device?(%{"deviceRecognitionVerdict" => labels}) when is_list(labels),
    do: "MEETS_DEVICE_INTEGRITY" in labels

  defp sound_device?(_device), do: false

  # Base64 can spell the same bytes with padding or without.
  defp same_bytes?(nonce, challenge) do
    bytes = decode(nonce)
    is_binary(bytes) and bytes == decode(challenge)
  end

  defp decode(text) when is_binary(text) do
    case Base.url_decode64(text, padding: false) do
      {:ok, bytes} -> bytes
      :error -> nil
    end
  end

  defp decode(_other), do: nil

  # Google sends a 64-bit number as text.
  defp fresh(text, now) when is_binary(text) do
    case Integer.parse(text) do
      {asked_at, ""} -> in_time(DateTime.to_unix(now, :millisecond) - asked_at)
      _not_a_number -> {:error, :no_time}
    end
  end

  defp fresh(_missing, _now), do: {:error, :no_time}

  defp in_time(age_ms) when age_ms > @max_age_ms, do: {:error, :too_old}
  defp in_time(age_ms) when age_ms < -@max_ahead_ms, do: {:error, :in_future}
  defp in_time(_age_ms), do: :ok
end
