defmodule Kanban.Devices.AppAttest do
  @moduledoc """
  Apple's App Attest: how an iPhone or iPad proves that the real Stride app is
  running on a real Apple device.

  The app asks for a challenge (`challenge/3`), makes a key the device never lets
  out, and sends Apple's statement about that key with the challenge
  (`attest/4`). `Kanban.Devices.AppAttest.Verifier` checks the statement as Apple
  asks, and the device is then marked as checked (`Kanban.Devices.Attestation`),
  with the key and a counter that starts at 0. A later request can carry a
  signature made with that key over a new challenge (`check_assertion/4`), whose
  counter must have risen.

  A check that fails, or is never sent, changes nothing for the person: signing in
  and approving do not read the result.

  ## What it trusts

    * The app id is the team id and bundle id of the `:app_links` setting, which
      the app's own links already use (docs/universal-links.md). Without them
      every check is refused.
    * The environment must be one of `Attestation.accepted_environments/0`.
    * Apple's root certificate is in the source
      (`Kanban.Devices.AppAttest.RootCertificate`).

  `opts` can replace the moment (`:now`) and, for `attest/4`, the root (`:root`)
  and the environments (`:environments`). Only tests pass them: no route,
  setting or environment variable reaches them.

  ## Refusals

  A refused check logs one line with its reason, such as `App Attest refused:
  counter`, and never the statement, the key, the challenge or who sent it. The
  caller is told only that it was refused, so nobody can learn from the answer
  which step to work on. The reasons are the verifier's and:

    * `:malformed`: a value is missing or is not text of the right shape;
    * `:wrong_platform`: the device is not an iPhone or iPad;
    * `:not_configured`: the app id is not set;
    * `:challenge_unknown`, `:challenge_used` and `:challenge_expired`: the
      first statement checked with a challenge uses it up, right or wrong;
    * `:key_in_use`: another device already proved itself with this key;
    * `:not_attested`: a signature from a device that never passed a check, or
      was revoked since.
  """

  import Ecto.Query, warn: false

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Devices.AppAttest.RootCertificate
  alias Kanban.Devices.AppAttest.Verifier
  alias Kanban.Devices.Attestation
  alias Kanban.Devices.AttestationChallenges
  alias Kanban.Devices.Device
  alias Kanban.Repo

  require Logger

  @type attest_error :: :attestation_refused | :already_attested | :revoked | :not_found

  @doc """
  Gives the scope user's `device` a new challenge. It is for one answer, by this
  device, within five minutes (`Kanban.Devices.AttestationChallenges`).
  """
  @spec challenge(Scope.t(), Device.t(), DateTime.t()) ::
          {:ok, AttestationChallenges.issued()} | {:error, :not_found}
  def challenge(scope, device, now \\ DateTime.utc_now())

  def challenge(%Scope{user: %User{id: user_id}}, %Device{user_id: user_id} = device, now),
    do: {:ok, AttestationChallenges.issue(device, now)}

  def challenge(%Scope{}, %Device{}, _now), do: {:error, :not_found}

  @doc """
  Checks the attestation in `params` for the scope user's `device`, and marks the
  device as checked when it holds.

  `params` has the strings `"challenge"`, as `challenge/3` returned it, `"key_id"`,
  the key's name as Apple's `generateKey` returned it, and `"attestation"`, the
  statement `attestKey` returned, in base64. The hash given to `attestKey` is the
  SHA-256 of the challenge's text.

  A device proves itself once: afterwards the answer is
  `{:error, :already_attested}` and the first key stays, also when two statements
  arrive at the same moment. A device revoked meanwhile is `{:error, :revoked}`,
  and another user's is `{:error, :not_found}`.
  """
  @spec attest(Scope.t(), Device.t(), map(), keyword()) ::
          {:ok, Device.t()} | {:error, attest_error()}
  def attest(scope, device, params, opts \\ [])

  def attest(%Scope{user: %User{id: user_id}}, %Device{user_id: user_id} = device, params, opts) do
    now = Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)

    device
    |> prove(params, now, opts)
    |> answer(:attestation_refused)
  end

  def attest(%Scope{}, %Device{}, _params, _opts), do: {:error, :not_found}

  defp prove(device, params, now, opts) do
    with :ok <- not_attested_yet(device),
         {:ok, sent} <- read(params) do
      check_statement(device, sent, now, opts)
    end
  end

  defp check_statement(device, sent, now, opts) do
    with {:ok, expected} <- expected(device, sent, now, opts),
         :ok <- AttestationChallenges.use_up(device, sent.challenge, now),
         {:ok, proof} <- Verifier.attestation(sent.attestation, expected) do
      keep(device, expected, proof)
    end
  end

  @doc """
  Checks the signature `assertion`, in base64, that `device` made over
  `client_data`, with the key it proved itself with. `client_data` is the text the
  app signed, a JSON object whose `"challenge"` is a new challenge; whatever else
  is in it is the caller's to read once this returns `{:ok, device}`.

  The counter is raised in one conditional update, so of two requests with the
  same signature, or an older one sent again, only the first is taken. A lower or
  equal counter is refused and the kept one stays.

  Nothing calls this yet: it is for the requests that will ask for a signature.
  """
  @spec check_assertion(Device.t(), term(), term(), keyword()) ::
          {:ok, Device.t()} | {:error, :assertion_refused}
  def check_assertion(%Device{} = device, assertion, client_data, opts \\ []) do
    now = Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)

    device
    |> prove_again(assertion, client_data, now)
    |> answer(:assertion_refused)
  end

  defp prove_again(device, assertion, client_data, now) do
    with {:ok, kept} <- kept(device),
         {:ok, challenge} <- signed_challenge(assertion, client_data),
         :ok <- AttestationChallenges.use_up(device, challenge, now),
         {:ok, counter} <- Verifier.assertion(assertion, client_data, kept) do
      raise_counter(device, counter)
    end
  end

  defp not_attested_yet(%Device{attestation_kind: nil}), do: :ok
  defp not_attested_yet(%Device{}), do: {:error, :already_attested}

  # Base64 can spell one key id in two ways, so the bytes are what counts.
  defp read(%{"challenge" => challenge, "key_id" => key_id, "attestation" => attestation})
       when is_binary(challenge) and is_binary(key_id) and is_binary(attestation) do
    case Base.decode64(key_id) do
      {:ok, <<_::binary-32>> = key_id} ->
        {:ok, %{challenge: challenge, key_id: key_id, attestation: attestation}}

      _invalid ->
        {:error, :malformed}
    end
  end

  defp read(_params), do: {:error, :malformed}

  defp app_id(%Device{platform: :ios}) do
    links = Application.get_env(:kanban, :app_links, [])

    with {:ok, team_id} <- configured(links[:ios_team_id]),
         {:ok, bundle_id} <- configured(links[:ios_bundle_id]) do
      {:ok, team_id <> "." <> bundle_id}
    end
  end

  defp app_id(%Device{}), do: {:error, :wrong_platform}

  defp configured(id) when is_binary(id) and id != "", do: {:ok, id}
  defp configured(_unset), do: {:error, :not_configured}

  defp expected(device, sent, now, opts) do
    with {:ok, app_id} <- app_id(device) do
      {:ok,
       %{
         key_id: sent.key_id,
         client_data_hash: :crypto.hash(:sha256, sent.challenge),
         app_id: app_id,
         environments:
           Keyword.get_lazy(opts, :environments, &Attestation.accepted_environments/0),
         root: Keyword.get_lazy(opts, :root, &RootCertificate.der/0),
         now: now
       }}
    end
  end

  # The row is locked, so of two proofs of one device the second finds the first.
  defp keep(%Device{id: id}, %{key_id: key_id, now: now}, proof) do
    Repo.transact(fn ->
      from(d in Device, where: d.id == ^id, lock: "FOR UPDATE")
      |> Repo.one()
      |> mark(key_id, proof, now)
    end)
  end

  defp mark(nil, _key_id, _proof, _now), do: {:error, :revoked}
  defp mark(%Device{revoked_at: %DateTime{}}, _key_id, _proof, _now), do: {:error, :revoked}

  defp mark(%Device{} = device, key_id, proof, now) do
    with :ok <- not_attested_yet(device) do
      own_fields = [
        app_attest_key_id: Base.encode64(key_id),
        app_attest_public_key: Base.url_encode64(proof.public_key, padding: false),
        app_attest_counter: 0
      ]

      device
      |> Attestation.passed_changeset(:app_attest, proof.environment, own_fields, now)
      |> Repo.update()
    end
  end

  # What the device proved the first time, for its later signatures.
  defp kept(%Device{attestation_kind: :app_attest} = device) do
    with {:ok, app_id} <- app_id(device),
         {:ok, public_key} <- Base.url_decode64(device.app_attest_public_key, padding: false) do
      {:ok,
       %{public_key: public_key, app_id: app_id, environment: device.attestation_environment}}
    end
  end

  defp kept(%Device{}), do: {:error, :not_attested}

  defp signed_challenge(assertion, client_data)
       when is_binary(assertion) and is_binary(client_data) do
    case Jason.decode(client_data) do
      {:ok, %{"challenge" => challenge}} when is_binary(challenge) -> {:ok, challenge}
      _invalid -> {:error, :malformed}
    end
  end

  defp signed_challenge(_assertion, _client_data), do: {:error, :malformed}

  # A device revoked meanwhile has no key any more, so its row is not found.
  defp raise_counter(%Device{id: id, app_attest_key_id: key_id} = device, counter) do
    query = from(d in Device, where: d.id == ^id and d.app_attest_key_id == ^key_id)

    query
    |> where([d], d.app_attest_counter < ^counter)
    |> Repo.update_all(set: [app_attest_counter: counter])
    |> case do
      {1, _rows} -> {:ok, %{device | app_attest_counter: counter}}
      {0, _rows} -> {:error, if(Repo.exists?(query), do: :counter, else: :not_attested)}
    end
  end

  # What the caller is told: a refusal's reason goes to the log and no further.
  defp answer({:ok, %Device{}} = passed, _refused), do: passed

  defp answer({:error, reason}, :attestation_refused)
       when reason in [:already_attested, :revoked],
       do: {:error, reason}

  defp answer({:error, %Ecto.Changeset{}}, refused), do: refuse(:key_in_use, refused)
  defp answer({:error, reason}, refused), do: refuse(reason, refused)

  defp refuse(reason, refused) do
    Logger.warning("App Attest refused: #{reason}")
    {:error, refused}
  end
end
