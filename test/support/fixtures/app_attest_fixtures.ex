defmodule Kanban.AppAttestFixtures do
  @moduledoc """
  Stands in for Apple in tests of `Kanban.Devices.AppAttest`: a certificate
  authority of our own (`apple_ca_fixture/1`), a device key with the statement
  Apple would make about it (`attestation_fixture/3`) and signatures made with that
  key (`assertion_fixture/3`). Each can be wrong in one chosen way, so a test
  breaks one of Apple's rules and keeps the others.

  `apple_example/0` is the example Apple publishes.
  """

  @app_id "TEST123456.com.stride.test"
  @nonce_oid {1, 2, 840, 113_635, 100, 8, 2}
  @production "appattest" <> <<0::56>>
  @development "appattestdevelop"

  # Apple's example, as published: an object of 5,906 bytes, in base64.
  # https://developer.apple.com/documentation/devicecheck/attestation-object-validation-guide
  @external_resource Path.join(__DIR__, "app_attest/apple_example.txt")
  @apple_example __DIR__
                 |> Path.join("app_attest/apple_example.txt")
                 |> File.read!()
                 |> String.replace("\n", "")

  @doc """
  Apple's published example and what it is checked against.

  It differs from what an app sends in three ways. It was made over the challenge
  itself, not its SHA-256, so the hash is the text here. It is of the category 1,
  part of the system. And its certificates were in date for three days in April
  2026, so it is checked at a moment in those days.
  """
  def apple_example do
    %{
      attestation: @apple_example,
      expected: %{
        key_id: Base.decode64!("zgSY9YSD+7TaDXssY6WlOPVS1K3Lmk+pFhlcSWE+ZV0="),
        client_data_hash: "example_server_challenge",
        app_id: "1234567890.com.example.myapp",
        environments: [:production],
        categories: [1],
        root: Kanban.Devices.AppAttest.RootCertificate.der(),
        now: ~U[2026-04-21 12:00:00Z]
      }
    }
  end

  @doc "The app id of `config/test.exs`, the one a fixture statement is for."
  def app_id, do: @app_id

  @doc """
  A root certificate and the intermediate it signed, in date from the day before
  `:now` to the day after. `:intermediate` replaces the intermediate's options.
  """
  def apple_ca_fixture(opts \\ []) do
    validity = validity(Keyword.get(opts, :now, DateTime.utc_now()))
    root_key = X509.PrivateKey.new_ec(:secp384r1)
    key = X509.PrivateKey.new_ec(:secp384r1)

    root =
      X509.Certificate.self_signed(root_key, "/CN=Test App Attestation Root CA",
        template: :root_ca,
        validity: Keyword.get(opts, :root_validity, validity)
      )

    intermediate =
      key
      |> X509.PublicKey.derive()
      |> X509.Certificate.new(
        "/CN=Test App Attestation CA 1",
        root,
        root_key,
        Keyword.merge([template: :ca, validity: validity], Keyword.get(opts, :intermediate, []))
      )

    %{
      root: X509.Certificate.to_der(root),
      intermediate: intermediate,
      intermediate_key: key,
      validity: validity
    }
  end

  @doc """
  A device key and Apple's statement about it, answering `challenge`, from the
  authority `ca`. Returns the `:key_id` and `:attestation` the app would send, the
  `:params` of the request, and the `:private_key` for `assertion_fixture/3`.

  Every part is right unless `opts` replaces it: `:app_id`, `:environment`,
  `:aaguid`, `:counter`, `:credential_id`, `:nonce`, `:key_id`, `:key`, `:curve`,
  `:leaf_validity`, `:leaf_extensions`, `:extensions` (the map after the key, or
  nil for none), `:certificates` (a function of the usual two) and `:object` (a
  function of the finished map).
  """
  def attestation_fixture(ca, challenge, opts \\ []) do
    private_key = opts[:key] || new_key(opts)
    {{:ECPoint, point}, _curve} = X509.PublicKey.derive(private_key)
    key_id = Keyword.get(opts, :key_id, sha256(point))
    auth_data = auth_data(point, key_id, opts)

    attestation =
      ca |> certificates(private_key, auth_data, challenge, opts) |> statement(auth_data, opts)

    %{
      key_id: key_id,
      public_key: point,
      private_key: private_key,
      attestation: attestation,
      params: %{
        "challenge" => challenge,
        "key_id" => Base.encode64(key_id),
        "attestation" => attestation
      }
    }
  end

  defp new_key(opts), do: opts |> Keyword.get(:curve, :secp256r1) |> X509.PrivateKey.new_ec()

  # The device's certificate, which holds the nonce, and the one that signed it.
  defp certificates(ca, private_key, auth_data, challenge, opts) do
    nonce = Keyword.get(opts, :nonce, sha256(auth_data <> sha256(challenge)))

    leaf =
      private_key
      |> X509.PublicKey.derive()
      |> X509.Certificate.new("/CN=Test device key", ca.intermediate, ca.intermediate_key,
        template: :server,
        validity: Keyword.get(opts, :leaf_validity, ca.validity),
        extensions: Keyword.get(opts, :leaf_extensions, nonce: nonce_extension(nonce))
      )

    [leaf, ca.intermediate]
    |> Enum.map(&X509.Certificate.to_der/1)
    |> then(Keyword.get(opts, :certificates, & &1))
  end

  defp statement(certificates, auth_data, opts) do
    encode_object(
      %{
        "fmt" => "apple-appattest",
        "attStmt" => %{"x5c" => Enum.map(certificates, &bytes/1), "receipt" => bytes("receipt")},
        "authData" => bytes(auth_data)
      },
      opts
    )
  end

  # The object as the app sends it, once a test has changed it as it likes.
  defp encode_object(object, opts) do
    object
    |> then(Keyword.get(opts, :object, & &1))
    |> encode_cbor()
  end

  @doc "`value` as CBOR in base64, as the app sends it."
  def encode_cbor(value), do: value |> CBOR.encode() |> Base.encode64()

  @doc """
  What the app sends with a later request: the signature `private_key` makes over
  `client_data` with `:counter` (1 by default). `opts` can also replace `:app_id`,
  `:extensions`, `:signature` and `:object`, as `attestation_fixture/3`'s do.
  """
  def assertion_fixture(private_key, client_data, opts \\ []) do
    counter = Keyword.get(opts, :counter, 1)
    auth_data = app_id_hash(opts) <> <<0x40, counter::32>> <> extensions(opts)
    nonce = sha256(auth_data <> sha256(client_data))
    signature = Keyword.get(opts, :signature, :public_key.sign(nonce, :sha256, private_key))

    encode_object(
      %{"signature" => bytes(signature), "authenticatorData" => bytes(auth_data)},
      opts
    )
  end

  @doc "The text an app signs: a JSON object holding the challenge."
  def client_data(challenge), do: Jason.encode!(%{challenge: challenge, action: "test"})

  @doc "The values iOS 27 adds, for a build of `category` and `version`."
  def build_extensions(category, version \\ "42") do
    %{
      "apple_validation_category_01" => bytes(<<category::little-32>>),
      "apple_bundle_version_01" => version
    }
  end

  @doc "`value` as a CBOR byte string rather than text."
  def bytes(value), do: %CBOR.Tag{tag: :bytes, value: value}

  @doc "The certificate extension Apple puts the nonce in."
  def nonce_extension(nonce),
    do: {:Extension, @nonce_oid, false, <<0x30, 0x24, 0xA1, 0x22, 0x04, 0x20>> <> nonce}

  @doc "A certificate's validity: a day each side of `now`, or from `from` to `until`."
  def validity(%DateTime{} = now),
    do: validity(DateTime.add(now, -1, :day), DateTime.add(now, 1, :day))

  def validity(%DateTime{} = from, %DateTime{} = until),
    do: X509.Certificate.Validity.new(from, until)

  defp auth_data(point, key_id, opts) do
    counter = Keyword.get(opts, :counter, 0)
    aaguid = Keyword.get(opts, :aaguid, aaguid(opts[:environment]))
    credential_id = Keyword.get(opts, :credential_id, key_id)
    key = point |> cose_key() |> CBOR.encode()

    app_id_hash(opts) <>
      <<0x40, counter::32>> <>
      aaguid <>
      <<byte_size(credential_id)::16>> <> credential_id <> key <> extensions(opts)
  end

  defp aaguid(:development), do: @development
  defp aaguid(_production), do: @production

  defp cose_key(<<4, x::binary-32, y::binary-32>>),
    do: %{1 => 2, 3 => -7, -1 => 1, -2 => bytes(x), -3 => bytes(y)}

  # A point of another curve: only the certificate chain ever sees it.
  defp cose_key(<<_point::binary>>), do: %{1 => 2}

  defp app_id_hash(opts), do: opts |> Keyword.get(:app_id, @app_id) |> sha256()

  defp extensions(opts) do
    case Keyword.get(opts, :extensions) do
      nil -> ""
      raw when is_binary(raw) -> raw
      extensions -> CBOR.encode(extensions)
    end
  end

  defp sha256(data), do: :crypto.hash(:sha256, data)
end
