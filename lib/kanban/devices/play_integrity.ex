defmodule Kanban.Devices.PlayIntegrity do
  @moduledoc """
  Google's Play Integrity: how an Android phone or tablet proves that the real
  Stride app, installed from Google Play, is running on a sound device.

  The app asks for a challenge (`challenge/3`), asks Google Play for an integrity
  token with the challenge as its nonce, which Google calls a classic request, and
  sends both (`attest/4`). `Kanban.Devices.PlayIntegrity.Google` has Google decode
  the token, `Kanban.Devices.PlayIntegrity.Verdict` reads the answer, and the
  device is then marked as checked in the columns Apple's check uses
  (`Kanban.Devices.Attestation`).

  A check that fails, or is never sent, changes nothing for the person: signing in
  does not read the result, and approving reads it only to raise a phone's limit
  above Stride's own (`Kanban.Reviews.MobileLimits`).

  ## Settings

  The check needs a Google service account, and the app's package name and
  certificate fingerprints:

      config :kanban, Kanban.Devices.PlayIntegrity,
        service_account: %{...decoded service-account JSON...}

      config :kanban, :app_links, android_package: "...", android_cert_fingerprints: [...]

  config/runtime.exs reads the account from `PLAY_INTEGRITY_SERVICE_ACCOUNT_JSON`,
  in production only, and the other two as the app's links do. The account is one
  of its own, because all it may do is decode integrity tokens
  (docs/android-release.md). Without any of the three the check is off: both
  functions answer `{:error, :attestation_not_enabled}`, and nothing else changes.

  ## Refusals

  A refused check logs one line with its reason, such as `Play Integrity refused:
  device`, and never the token, Google's answer, the challenge or who sent it. The
  caller is told only that it was refused. The reasons are the verdict's and:

    * `:malformed`: a value is missing or is not text of the right shape;
    * `:challenge_unknown`, `:challenge_used` and `:challenge_expired`: the first
      token sent with a challenge uses it up, whatever Google answers;
    * `:token_rejected`: Google cannot decode the token.

  When Google does not answer, or answers with an error, the device stays as it
  was. The log has `Play Integrity unavailable:` and what failed, and the caller
  gets `{:error, :attestation_unavailable}`: try later, with a new challenge and a
  new token. The challenge is used up before Google is asked, so that one
  challenge never has two tokens decoded.

  Google decodes a fixed number of tokens a day for the whole app, so each person
  has a daily limit (`Kanban.RateLimit`, `:play_integrity`). Past it the answer is
  `{:error, {:rate_limited, retry_after_ms}}`, and Google is not asked.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Devices.Attestation
  alias Kanban.Devices.AttestationChallenges
  alias Kanban.Devices.Device
  alias Kanban.Devices.PlayIntegrity.Google
  alias Kanban.Devices.PlayIntegrity.Verdict
  alias Kanban.RateLimit

  require Logger

  @typedoc "The account, the package and its certificates' raw SHA-256 fingerprints."
  @type config :: %{service_account: map(), package: String.t(), fingerprints: [binary()]}

  @type attest_error ::
          :attestation_refused
          | :attestation_unavailable
          | :attestation_not_enabled
          | :already_attested
          | :revoked
          | :not_found
          | {:rate_limited, non_neg_integer()}

  # What the caller is told as it is; every other reason is a refusal.
  @told [:attestation_not_enabled, :already_attested, :revoked]

  @doc """
  The settings of the check, or `{:error, :attestation_not_enabled}` when one of
  them is missing.
  """
  @spec config() :: {:ok, config()} | {:error, :attestation_not_enabled}
  def config do
    with %{} = service_account <- setting(__MODULE__, :service_account),
         package when is_binary(package) <- setting(:app_links, :android_package),
         [_ | _] = texts <- setting(:app_links, :android_cert_fingerprints) do
      {:ok, %{service_account: service_account, package: package, fingerprints: bytes(texts)}}
    else
      _missing -> {:error, :attestation_not_enabled}
    end
  end

  defp setting(group, key), do: :kanban |> Application.get_env(group, []) |> Keyword.get(key)

  # "AA:BB:...", as config/runtime.exs checked them.
  defp bytes(fingerprints) do
    Enum.map(fingerprints, fn text ->
      text |> String.replace(":", "") |> Base.decode16!(case: :mixed)
    end)
  end

  @doc """
  Gives the scope user's `device` a new challenge. It is for one answer, by this
  device, within five minutes (`Kanban.Devices.AttestationChallenges`). With the
  check off there is none, so the app does not ask Google Play for a token that
  nothing would read.
  """
  @spec challenge(Scope.t(), Device.t(), DateTime.t()) ::
          {:ok, AttestationChallenges.issued()} | {:error, :attestation_not_enabled | :not_found}
  def challenge(scope, device, now \\ DateTime.utc_now())

  def challenge(%Scope{user: %User{id: user_id}}, %Device{user_id: user_id} = device, now) do
    with {:ok, _config} <- config() do
      {:ok, AttestationChallenges.issue(device, now)}
    end
  end

  def challenge(%Scope{}, %Device{}, _now), do: {:error, :not_found}

  @doc """
  Checks the integrity token in `params` for the scope user's `device`, and marks
  the device as checked when Google's verdict holds.

  `params` has the strings `"challenge"`, as `challenge/3` returned it, and
  `"integrity_token"`, as Google Play returned it for that challenge. `opts` can
  replace the moment (`:now`); only tests pass it.

  A device proves itself once: afterwards the answer is
  `{:error, :already_attested}`, also when two tokens arrive at the same moment. A
  device revoked meanwhile is `{:error, :revoked}`, and another user's is
  `{:error, :not_found}`.
  """
  @spec attest(Scope.t(), Device.t(), map(), keyword()) ::
          {:ok, Device.t()} | {:error, attest_error()}
  def attest(scope, device, params, opts \\ [])

  def attest(%Scope{user: %User{id: user_id}}, %Device{user_id: user_id} = device, params, opts) do
    now = Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)

    device |> prove(params, now) |> answer()
  end

  def attest(%Scope{}, %Device{}, _params, _opts), do: {:error, :not_found}

  defp prove(device, params, now) do
    with {:ok, config} <- config(),
         :ok <- Attestation.unchecked(device),
         {:ok, sent} <- read(params),
         :ok <- AttestationChallenges.use_up(device, sent.challenge, now),
         :ok <- RateLimit.check(:play_integrity, identity: "user:#{device.user_id}"),
         :ok <- ask_google(sent, config, now) do
      Attestation.keep(device, :play_integrity, :production, [], now)
    end
  end

  defp ask_google(sent, config, now) do
    with {:ok, payload} <- Google.decode(sent.token, config) do
      Verdict.check(payload, expected(config, sent, now))
    end
  end

  # An integrity token is base64url in parts joined by dots. Anything else is not
  # sent to Google and leaves the challenge unused.
  defp read(%{"challenge" => challenge, "integrity_token" => token})
       when is_binary(challenge) and is_binary(token) do
    if token =~ ~r/\A[A-Za-z0-9_=.-]+\z/,
      do: {:ok, %{challenge: challenge, token: token}},
      else: {:error, :malformed}
  end

  defp read(_params), do: {:error, :malformed}

  defp expected(config, sent, now) do
    %{
      package: config.package,
      fingerprints: config.fingerprints,
      challenge: sent.challenge,
      now: now
    }
  end

  # A reason goes to the log and no further, and is always one of this code's own
  # words or a status, never something Google or the app sent.
  defp answer({:ok, %Device{}} = passed), do: passed
  defp answer({:error, reason} = told) when reason in @told, do: told
  defp answer({:error, {:rate_limited, _retry_after_ms}} = told), do: told

  defp answer({:error, {:unavailable, reason}}) do
    Logger.warning("Play Integrity unavailable: #{reason}")
    {:error, :attestation_unavailable}
  end

  defp answer({:error, reason}) when is_atom(reason) do
    Logger.warning("Play Integrity refused: #{reason}")
    {:error, :attestation_refused}
  end
end
