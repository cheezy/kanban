defmodule Kanban.Devices.PlayIntegrity.Google do
  @moduledoc """
  Asks Google to decode a Play Integrity token
  (https://developer.android.com/google/play/integrity/classic). Only Google can
  read one: the app gets the token, and never what is in it.

  Each check makes two requests: one for an access token of the service account,
  with the `playintegrity` scope and no other, and one to
  `playintegrity.googleapis.com`. Checks are rare, one per sign-in, so the access
  token is not kept.

  Neither request is repeated or redirected. Google can clear the verdicts of a
  token that is decoded twice, so a second try could turn a good answer into a
  refusal. After 9 seconds the two are stopped, whatever they wait for, because
  the app stops waiting after 10.

  An answer other than a payload is one of two:

    * `{:error, :token_rejected}`: Google says the token itself is not one it can
      decode (a 400);
    * `{:error, {:unavailable, reason}}`: anything else, so it says nothing about
      the device. `reason` is text for the log: `access_token` with the status, or
      without one when the account's key cannot be used; `decode_status` with the
      status, where 401, 403 and 404 mean the account or the Play Console is not
      set up; `unreachable`; or `unreadable`, also for an answer without a
      payload.

  Nothing Google sent leaves this module but the payload. Its error texts, and
  exceptions that could hold them or the key, are dropped here.
  """

  @scope "https://www.googleapis.com/auth/playintegrity"
  @base_url "https://playintegrity.googleapis.com/v1/"

  # Forced after the configured options, so no setting can turn them off. The
  # body stays text: a decoding error would carry it.
  @fixed_options [
    retry: false,
    redirect: false,
    decode_body: false,
    receive_timeout: 2_500,
    request_timeout: 4_500,
    connect_options: [timeout: 2_000]
  ]

  # The options above bound each wait of a request, not their sum: connecting,
  # and waiting for a free connection, come on top of request_timeout.
  @deadline 9_000

  @typedoc "The service account's key file as a map, and the app's package name."
  @type config :: %{
          :service_account => map(),
          :package => String.t(),
          optional(atom()) => term()
        }

  @type failure :: :token_rejected | {:unavailable, String.t()}

  @doc "What `integrity_token` says about the app `config.package`, as Google decodes it."
  @spec decode(String.t(), config()) :: {:ok, map()} | {:error, failure()}
  def decode(integrity_token, config) when is_binary(integrity_token) do
    # Not linked, so a crash in there, such as Finch's pool ending, is an outage
    # and not the end of the caller.
    task =
      Task.Supervisor.async_nolink(Kanban.TaskSupervisor, fn -> ask(integrity_token, config) end)

    case Task.yield(task, setting(:deadline, @deadline)) || Task.shutdown(task, :brutal_kill) do
      {:ok, answer} -> answer
      _too_late_or_crashed -> unavailable("unreachable")
    end
  end

  defp ask(integrity_token, config) do
    with {:ok, access_token} <- access_token(config.service_account) do
      # The package comes from the server's settings, never from the request.
      [
        method: :post,
        url: @base_url <> config.package <> ":decodeIntegrityToken",
        auth: {:bearer, access_token},
        json: %{integrityToken: integrity_token}
      ]
      |> request()
      |> payload()
    end
  end

  # Goth raises for a key it cannot sign with and for an answer without the
  # fields it reads, and both exceptions can hold a secret.
  defp access_token(service_account) do
    [
      source: {:service_account, service_account, scopes: [@scope]},
      http_client: {&token_request/1, []}
    ]
    |> Goth.Token.fetch()
    |> case do
      {:ok, %{token: token}} when is_binary(token) -> {:ok, token}
      {:error, {:unavailable, _reason}} = error -> error
      _unreadable -> unavailable("access_token")
    end
  rescue
    _exception -> unavailable("access_token")
  end

  # Goth puts the body of any other status in an exception's text, so it gets
  # only a 200.
  defp token_request(options) do
    case request(options) do
      {:ok, %Req.Response{status: 200} = response} -> {:ok, response}
      {:ok, %Req.Response{status: status}} -> unavailable("access_token_status_#{status}")
      {:error, _exception} -> unavailable("unreachable")
    end
  end

  # Finch raises when no connection comes free in time.
  defp request(options) do
    :req_options
    |> setting([])
    |> Keyword.merge(options)
    |> Keyword.merge(@fixed_options)
    |> Req.request()
  rescue
    exception in RuntimeError -> {:error, exception}
  end

  defp setting(key, default) do
    :kanban
    |> Application.get_env(Kanban.Devices.PlayIntegrity, [])
    |> Keyword.get(key, default)
  end

  defp payload({:ok, %Req.Response{status: 200, body: body}}) do
    case JSON.decode(body) do
      {:ok, %{"tokenPayloadExternal" => payload}} when is_map(payload) -> {:ok, payload}
      _no_payload -> unavailable("unreadable")
    end
  end

  defp payload({:ok, %Req.Response{status: 400}}), do: {:error, :token_rejected}

  defp payload({:ok, %Req.Response{status: status}}),
    do: unavailable("decode_status_#{status}")

  defp payload({:error, _exception}), do: unavailable("unreachable")

  defp unavailable(reason), do: {:error, {:unavailable, reason}}
end
