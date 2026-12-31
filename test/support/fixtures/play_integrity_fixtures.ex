defmodule Kanban.PlayIntegrityFixtures do
  @moduledoc """
  Google's side of a Play Integrity check (`Kanban.Devices.PlayIntegrity`) for
  tests: a service account with a key made in the test, a good verdict, and a
  `Req.Test` stub that answers both of the check's requests. Nothing here reaches
  Google, and no value is a real one.

  A test changes a good verdict with `put_in/3` to say what is wrong with it.
  """

  alias Kanban.Devices.PlayIntegrity

  @doc "The access token the stubbed Google gives."
  def google_access_token, do: "example-access-token"

  @doc "An integrity token of the right shape. Only the stub knows what is in it."
  def integrity_token, do: "example-header.example_payload-1.example-signature"

  @doc "A service account's key file, decoded, with a new RSA key."
  def service_account_fixture do
    key = :public_key.generate_key({:rsa, 2048, 65_537})
    der = :public_key.der_encode(:PrivateKeyInfo, key)

    %{
      "type" => "service_account",
      "client_email" => "integrity@example.test",
      "private_key" => :public_key.pem_encode([{:PrivateKeyInfo, der, :not_encrypted}])
    }
  end

  @doc """
  Turns the check on with `service_account` until the test ends. The setting is
  global, so the test must not be async.
  """
  def enable_play_integrity(service_account),
    do: change_play_integrity(&Keyword.put(&1, :service_account, service_account))

  @doc "Changes the check's own setting with `fun` until the test ends."
  def change_play_integrity(fun), do: put_setting(PlayIntegrity, fun)

  @doc "Changes the app links setting with `fun` until the test ends."
  def change_app_links(fun), do: put_setting(:app_links, fun)

  defp put_setting(key, fun) do
    original = Application.fetch_env!(:kanban, key)
    Application.put_env(:kanban, key, fun.(original))
    ExUnit.Callbacks.on_exit(fn -> Application.put_env(:kanban, key, original) end)
  end

  @doc "The raw SHA-256 fingerprint of the certificate in config/test.exs."
  def certificate_fingerprint do
    [text] = Application.fetch_env!(:kanban, :app_links)[:android_cert_fingerprints]
    text |> String.replace(":", "") |> Base.decode16!()
  end

  @doc "A verdict that holds for `challenge`, asked for at `at`."
  def verdict_fixture(challenge, at) do
    package = Application.fetch_env!(:kanban, :app_links)[:android_package]

    %{
      "requestDetails" => %{
        "requestPackageName" => package,
        "nonce" => challenge,
        "timestampMillis" => at |> DateTime.to_unix(:millisecond) |> Integer.to_string()
      },
      "appIntegrity" => %{
        "appRecognitionVerdict" => "PLAY_RECOGNIZED",
        "packageName" => package,
        "certificateSha256Digest" => [
          Base.url_encode64(certificate_fingerprint(), padding: false)
        ],
        "versionCode" => "42"
      },
      "deviceIntegrity" => %{"deviceRecognitionVerdict" => ["MEETS_DEVICE_INTEGRITY"]},
      "accountDetails" => %{"appLicensingVerdict" => "UNEVALUATED"}
    }
  end

  @doc """
  Answers the check's two requests. `:token` and `:decode` are functions of the
  `conn`; without one, that request succeeds, and a decode answers `:verdict`.

  Each request also sends the test `{:google, :token | :decode, conn}`, so what was
  asked, and how often, is checked in the test and not in the stub.
  """
  def stub_google(answers) do
    test = self()
    token = Keyword.get(answers, :token, &give_access_token/1)
    verdict = Keyword.get(answers, :verdict, %{})
    decode = Keyword.get(answers, :decode, &Req.Test.json(&1, %{tokenPayloadExternal: verdict}))

    Req.Test.stub(PlayIntegrity, fn conn ->
      {request, answer} =
        case conn.host do
          "www.googleapis.com" -> {:token, token}
          "playintegrity.googleapis.com" -> {:decode, decode}
        end

      send(test, {:google, request, conn})
      answer.(conn)
    end)
  end

  defp give_access_token(conn) do
    Req.Test.json(conn, %{
      access_token: google_access_token(),
      expires_in: 3599,
      token_type: "Bearer"
    })
  end

  @doc "An error answer as Google sends one, whose text must reach no log."
  def google_error(status) do
    fn conn ->
      conn
      |> Plug.Conn.put_status(status)
      |> Req.Test.json(%{error: %{code: status, message: "secret-google-text"}})
    end
  end
end
