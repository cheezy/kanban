defmodule Kanban.Devices.AppAttest.Verifier do
  @moduledoc """
  Checks what Apple's App Attest sends, step by step as Apple's "Validating apps
  that connect to your server" asks. It only computes: it reads no database,
  setting or clock, writes no log, and everything it trusts is an argument.

  ## An attestation

  `attestation/2` checks the statement a device sends once, for the key it made.
  Each step has its own refusal:

  | Apple's step | Refused as |
  | --- | --- |
  | The statement is small enough to read | `:too_large` |
  | It is one CBOR object in the `apple-appattest` format | `:malformed` |
  | 1. The certificates chain to Apple's root and are in date | `:chain` |
  | 2-4. The certificate holds the hash of the data and the challenge | `:nonce` |
  | 5. The certificate's key is the key the device named | `:key_id` |
  | 6. The statement is for this app | `:app_id` |
  | 7. The counter is 0 | `:counter` |
  | 8. The environment is one the server takes | `:environment` |
  | 9. The credential id is the key id | `:credential_id` |
  | 10. The app came from where such a build comes from | `:distribution` |
  | 11. The app's version is named | `:bundle_version` |

  Steps 10 and 11 read values Apple added in iOS 27. An older iPhone or iPad
  sends neither, so a statement with none of them passes, and one that has them
  must have both. The server keeps no list of the versions the app shipped, so
  step 11 only checks that the version is a short piece of text.

  Two of Apple's steps are left out on purpose. The access control list in the
  certificate is for Mac apps, and Stride has none. The receipt is for asking
  Apple later how many keys a device made, which Stride does not do, so it is
  neither read nor kept.

  ## An assertion

  `assertion/3` checks the signature a device sends with a later request:
  `:too_large`, `:malformed`, `:signature`, `:app_id`, `:distribution` and
  `:bundle_version`. It returns the counter the device signed with. Whether that
  counter rose is decided where the last one is kept (`Kanban.Devices.AppAttest`),
  and so is whether the challenge was ours.

  ## Hostile input

  Anyone signed in can send anything here. The size is checked before anything
  is decoded, and whatever still goes wrong inside the decoders or Erlang's
  certificate code is `:malformed`. What went wrong is dropped, not logged,
  because it can quote the input.
  """

  require Record

  Record.defrecordp(
    :certificate,
    :OTPCertificate,
    Record.extract(:OTPCertificate, from_lib: "public_key/include/public_key.hrl")
  )

  Record.defrecordp(
    :tbs_certificate,
    :OTPTBSCertificate,
    Record.extract(:OTPTBSCertificate, from_lib: "public_key/include/public_key.hrl")
  )

  Record.defrecordp(
    :extension,
    :Extension,
    Record.extract(:Extension, from_lib: "public_key/include/public_key.hrl")
  )

  Record.defrecordp(
    :validity,
    :Validity,
    Record.extract(:Validity, from_lib: "public_key/include/public_key.hrl")
  )

  # Apple's own example is 5,906 bytes. Base64 needs 4 characters for 3 bytes.
  @max_bytes 16_384
  @max_encoded 4 * div(@max_bytes + 2, 3)

  @nonce_oid {1, 2, 840, 113_635, 100, 8, 2}
  # The DER of that extension up to its 32 bytes: a sequence holding a tagged
  # octet string.
  @nonce_prefix <<0x30, 0x24, 0xA1, 0x22, 0x04, 0x20>>
  @p256 {:namedCurve, {1, 2, 840, 10_045, 3, 1, 7}}

  # The 16 bytes that name each environment.
  @environments %{
    ("appattest" <> <<0::56>>) => :production,
    "appattestdevelop" => :development
  }

  # Where a build came from, as Apple numbers it: 2 is TestFlight, 3 a
  # developer's machine and 4 the App Store. Every other one is refused.
  @categories %{production: [2, 4], development: [3]}

  @category_keys ["apple_validation_category_01", "validationCategory"]
  @version_keys ["apple_bundle_version_01", "bundleVersion"]
  @max_version_bytes 64

  @type environment :: :production | :development

  @type attestation_refusal ::
          :too_large
          | :malformed
          | :chain
          | :nonce
          | :key_id
          | :app_id
          | :counter
          | :environment
          | :credential_id
          | :distribution
          | :bundle_version

  @type assertion_refusal ::
          :too_large | :malformed | :signature | :app_id | :distribution | :bundle_version

  @typedoc """
  What an attestation is checked against: the SHA-256 of the key the device
  named, the hash of the challenge it answered, the app's id, the environments
  taken, Apple's root certificate in DER, and the moment the certificates must be
  in date. `:categories` replaces the numbers of step 10 in a test.
  """
  @type expected :: %{
          required(:key_id) => <<_::256>>,
          required(:client_data_hash) => binary(),
          required(:app_id) => String.t(),
          required(:environments) => [environment()],
          required(:root) => binary(),
          required(:now) => DateTime.t(),
          optional(:categories) => [non_neg_integer()]
        }

  @doc """
  Checks `encoded`, an attestation in base64, against `expected`. Returns the
  device's public key, the P-256 point as 65 bytes, and the environment.
  """
  @spec attestation(String.t(), expected()) ::
          {:ok, %{public_key: <<_::520>>, environment: environment()}}
          | {:error, attestation_refusal()}
  def attestation(encoded, expected) when is_binary(encoded) do
    guarded(fn ->
      with {:ok, sent} <- read_attestation(encoded), do: check_attestation(sent, expected)
    end)
  end

  defp check_attestation(sent, expected) do
    with {:ok, public_key} <- certified_key(sent, expected),
         {:ok, environment} <- named_app(sent, expected),
         :ok <- build(sent.extensions, categories(environment, expected)) do
      {:ok, %{public_key: public_key, environment: environment}}
    end
  end

  # Steps 1 to 5: the certificate is Apple's, and is for this statement, this
  # challenge and the key the device named.
  defp certified_key(%{certificates: certificates, auth_data: auth_data}, expected) do
    nonce = sha256(auth_data <> expected.client_data_hash)

    with {:ok, leaf, public_key} <- chain(certificates, expected),
         :ok <- check(nonce(leaf) == nonce, :nonce),
         :ok <- check(sha256(public_key) == expected.key_id, :key_id) do
      {:ok, public_key}
    end
  end

  # Steps 6 to 9: what the device's own data says about the app and the key.
  defp named_app(sent, expected) do
    with :ok <- check(sent.app_id_hash == sha256(expected.app_id), :app_id),
         :ok <- check(sent.counter == 0, :counter),
         {:ok, environment} <- environment(sent.aaguid, expected.environments),
         :ok <- check(sent.credential_id == expected.key_id, :credential_id) do
      {:ok, environment}
    end
  end

  @doc """
  Checks `encoded`, an assertion in base64, against the exact `client_data` the
  device signed, the `public_key` its attestation returned, the app's id and the
  environment it attested in. Returns the counter it signed with.
  """
  @spec assertion(String.t(), binary(), %{
          required(:public_key) => <<_::520>>,
          required(:app_id) => String.t(),
          required(:environment) => environment()
        }) :: {:ok, non_neg_integer()} | {:error, assertion_refusal()}
  def assertion(encoded, client_data, expected)
      when is_binary(encoded) and is_binary(client_data) do
    guarded(fn ->
      with {:ok, sent} <- read_assertion(encoded),
           do: check_assertion(sent, client_data, expected)
    end)
  end

  defp check_assertion(sent, client_data, expected) do
    with :ok <- check(verified?(sent, client_data, expected.public_key), :signature),
         :ok <- check(sent.app_id_hash == sha256(expected.app_id), :app_id),
         :ok <- build(sent.extensions, categories(expected.environment, expected)) do
      {:ok, sent.counter}
    end
  end

  # Deliberately catches everything: the input is hostile, and an exception
  # raised on it can quote it.
  defp guarded(check) do
    check.()
  catch
    _kind, _reason -> {:error, :malformed}
  end

  defp check(true, _reason), do: :ok
  defp check(false, reason), do: {:error, reason}

  defp decode(encoded) when byte_size(encoded) > @max_encoded, do: {:error, :too_large}

  defp decode(encoded) do
    with {:ok, bytes} <- Base.decode64(encoded),
         {:ok, object, ""} <- CBOR.decode(bytes) do
      {:ok, object}
    else
      _invalid -> {:error, :malformed}
    end
  end

  defp read_attestation(encoded) do
    with {:ok, object} <- decode(encoded), do: statement(object)
  end

  defp statement(%{
         "fmt" => "apple-appattest",
         "attStmt" => %{"x5c" => certificates},
         "authData" => auth_data
       })
       when is_list(certificates) do
    auth_data = bytes!(auth_data)
    certificates = Enum.map(certificates, &bytes!/1)

    with {:ok, data} <- key_data(auth_data),
         do: {:ok, Map.merge(data, %{certificates: certificates, auth_data: auth_data})}
  end

  defp statement(_object), do: {:error, :malformed}

  defp read_assertion(encoded) do
    with {:ok, object} <- decode(encoded), do: signed(object)
  end

  defp signed(%{"signature" => signature, "authenticatorData" => auth_data}) do
    signature = bytes!(signature)
    auth_data = bytes!(auth_data)

    with {:ok, data} <- signed_data(auth_data),
         do: {:ok, Map.merge(data, %{signature: signature, auth_data: auth_data})}
  end

  defp signed(_object), do: {:error, :malformed}

  # Anything but a byte string has no clause, and `guarded/1` refuses it.
  defp bytes!(%CBOR.Tag{tag: :bytes, value: value}) when is_binary(value), do: value

  # An attestation's data names the key: its id, then the key itself, which the
  # certificate already gives us, and then the extensions.
  defp key_data(
         <<app_id_hash::binary-32, _flags, counter::32, aaguid::binary-16, length::16,
           credential_id::binary-size(length), rest::binary>>
       ) do
    with {:ok, %{}, rest} <- CBOR.decode(rest),
         {:ok, extensions} <- extensions(rest) do
      {:ok,
       %{
         app_id_hash: app_id_hash,
         counter: counter,
         aaguid: aaguid,
         credential_id: credential_id,
         extensions: extensions
       }}
    else
      _invalid -> {:error, :malformed}
    end
  end

  defp key_data(_too_short), do: {:error, :malformed}

  # An assertion's data has the extensions right after the counter.
  defp signed_data(<<app_id_hash::binary-32, _flags, counter::32, rest::binary>>) do
    with {:ok, extensions} <- extensions(rest),
         do: {:ok, %{app_id_hash: app_id_hash, counter: counter, extensions: extensions}}
  end

  defp signed_data(_too_short), do: {:error, :malformed}

  # Apple's example has extensions while the flag that announces them is unset,
  # so what is there decides, not the flag.
  defp extensions(""), do: {:ok, nil}

  defp extensions(rest) do
    case CBOR.decode(rest) do
      {:ok, extensions, ""} when is_map(extensions) and not is_struct(extensions) ->
        {:ok, extensions}

      _invalid ->
        {:error, :malformed}
    end
  end

  # Apple sends exactly the device's certificate and the one that signed it. Our
  # own date check decides whether they are in date at `now`, so the clock
  # Erlang reads inside the path validation is not listened to.
  defp chain([leaf, intermediate], %{root: root, now: now}) do
    path = Enum.map([root, intermediate, leaf], &:public_key.pkix_decode_cert(&1, :otp))

    if Enum.all?(path, &in_date?(&1, now)),
      do: device_certificate(path),
      else: {:error, :chain}
  end

  defp chain(_other_length, _expected), do: {:error, :chain}

  # The last certificate of a path that holds, and its key: a P-256 point.
  defp device_certificate([root | path]) do
    case :public_key.pkix_path_validation(root, path, verify_fun: {&verify/3, nil}) do
      {:ok, {{_algorithm, {:ECPoint, <<4, _point::binary-64>> = public_key}, @p256}, _policies}} ->
        {:ok, List.last(path), public_key}

      _invalid ->
        {:error, :chain}
    end
  end

  defp verify(_certificate, {:bad_cert, :cert_expired}, state), do: {:valid, state}
  defp verify(_certificate, {:bad_cert, reason}, _state), do: {:fail, reason}
  defp verify(_certificate, {:extension, _extension}, state), do: {:unknown, state}
  defp verify(_certificate, _valid, state), do: {:valid, state}

  defp in_date?(certificate, now) do
    validity(notBefore: from, notAfter: until) =
      certificate |> tbs() |> tbs_certificate(:validity)

    DateTime.compare(now, date_time(from)) != :lt and
      DateTime.compare(now, date_time(until)) != :gt
  end

  defp tbs(certificate), do: certificate(certificate, :tbsCertificate)

  # RFC 5280: a two-digit year from 50 is in the 1900s.
  defp date_time({:utcTime, [y1, y2 | rest]}) do
    century = if [y1, y2] >= ~c"50", do: ~c"19", else: ~c"20"
    date_time({:generalTime, century ++ [y1, y2 | rest]})
  end

  defp date_time({:generalTime, time}) do
    <<year::binary-4, month::binary-2, day::binary-2, hour::binary-2, minute::binary-2,
      second::binary-2, "Z">> = List.to_string(time)

    {:ok, at, 0} =
      DateTime.from_iso8601("#{year}-#{month}-#{day}T#{hour}:#{minute}:#{second}Z")

    at
  end

  # The nonce the certificate holds, or nil.
  defp nonce(leaf) do
    leaf
    |> tbs()
    |> tbs_certificate(:extensions)
    |> Enum.find_value(fn
      extension(extnID: @nonce_oid, extnValue: @nonce_prefix <> <<nonce::binary-32>>) -> nonce
      _other -> nil
    end)
  end

  defp environment(aaguid, accepted) do
    environment = Map.get(@environments, aaguid)
    if environment in accepted, do: {:ok, environment}, else: {:error, :environment}
  end

  defp categories(_environment, %{categories: categories}), do: categories
  defp categories(environment, _expected), do: @categories[environment]

  # Steps 10 and 11.
  defp build(nil, _categories), do: :ok

  defp build(extensions, categories) do
    with :ok <- check(category(first(extensions, @category_keys)) in categories, :distribution),
         do: check(version?(first(extensions, @version_keys)), :bundle_version)
  end

  defp first(extensions, keys), do: Enum.find_value(keys, &Map.get(extensions, &1))

  # Apple sends the number as four bytes, the lowest first.
  defp category(%CBOR.Tag{tag: :bytes, value: <<category::little-32>>}), do: category
  defp category(_other), do: nil

  defp version?(version),
    do: is_binary(version) and version != "" and byte_size(version) <= @max_version_bytes

  defp verified?(%{auth_data: auth_data, signature: signature}, client_data, public_key) do
    nonce = sha256(auth_data <> sha256(client_data))
    :crypto.verify(:ecdsa, :sha256, nonce, signature, [public_key, :secp256r1])
  end

  defp sha256(data), do: :crypto.hash(:sha256, data)
end
