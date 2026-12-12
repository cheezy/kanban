defmodule Kanban.Imports.Sources.JiraCloud.Client do
  @moduledoc """
  REST requests to a Jira Cloud site (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  sections 5.1, 16.3 and 20). Every Jira fetch and download goes through
  here, so its error and rate-limit handling is shared.

  Every request goes through `Kanban.PinnedHttp`: `Kanban.Webhooks.UrlGuard`
  checks the site with `allow_http: false`, the connection is pinned to the
  address the check approved, and redirects are never followed (a 3xx is
  `{:error, {:redirect, status}}`). The site is checked again against the
  single-label `*.atlassian.net` rule (`Kanban.Imports.Connection.normalize_site/1`)
  before anything is sent.

  The connection's email and API token go in HTTP basic auth and nowhere
  else. This module never logs, emits no telemetry, and its errors carry
  only atoms and integers, never a response, a header, a body or an
  exception, so the token cannot reach a log, an Oban error or the import
  report through them.

  It never sleeps: Req's retries are always off, and a `429` returns
  `{:error, {:retry_after, seconds}}` for the worker to snooze on.

  Tests route requests to a `Req.Test` stub with
  `config :kanban, #{inspect(__MODULE__)}, req_options: [...]` and resolve
  hosts with `resolver: {module, function}`; only `config/test.exs` sets
  either.
  """

  alias Kanban.Imports.Connection
  alias Kanban.PinnedHttp
  alias Kanban.Webhooks.UrlGuard

  @typedoc "Why a request failed. Never carries a credential or a response."
  @type error ::
          :token_missing
          | :unsafe_url
          | {:redirect, 300..399}
          | :unauthorized
          | :forbidden
          | :not_found
          | {:retry_after, pos_integer()}
          | {:http_status, non_neg_integer()}
          | :invalid_response
          | {:transport, atom()}

  # Seconds to wait after a 429 with neither Retry-After nor
  # X-RateLimit-Reset (section 16.3), and the longest wait honoured.
  @default_retry_after 60
  @max_retry_after 3600

  @receive_timeout 15_000

  # A REST path on the site: no host, user info, query string or "..".
  @path ~r{\A/rest/[A-Za-z0-9/._-]*\z}

  @doc """
  Sends `GET path` to the connection's site and decodes the JSON body.

  `path` is a REST path such as `"/rest/api/3/myself"`; anything else raises
  `ArgumentError`, because it comes from code, never from input. Query
  values go in `opts[:params]`, never in the path.

  Returns `{:ok, map_or_list}` for a `2xx` with a JSON object or array, or
  `{:error, t:error/0}`: `:token_missing` when the connection has no usable
  email or token (nothing is sent), `:unsafe_url` when the site fails a
  check, `{:redirect, status}`, `:unauthorized` (401), `:forbidden` (403),
  `:not_found` (404), `{:retry_after, seconds}` (429, see `retry_after/2`),
  `{:http_status, status}` for any other status, `:invalid_response` for a
  `2xx` whose body is not a JSON object or array (such as a captive
  portal's HTML), and `{:transport, reason}` when the connection fails.
  """
  @spec get(Connection.t(), String.t(), keyword()) :: {:ok, map() | list()} | {:error, error()}
  def get(%Connection{} = conn, path, opts \\ []) when is_binary(path) do
    request(conn, path, method: :get, params: Keyword.get(opts, :params, []))
  end

  @doc """
  Sends `POST path` with `body` encoded as JSON, and decodes the JSON answer.

  For the Jira calls that only accept a body, `/rest/api/3/search/jql` and
  `/rest/api/3/search/approximate-count` (whose `GET` is `405`). `path` is
  checked as in `get/3`, the same guards apply before anything is sent, and
  the result and errors are those of `get/3`. A `400`, such as Jira refusing
  a JQL query, is `{:http_status, 400}`: Jira's message is in the body,
  which never comes back.
  """
  @spec post(Connection.t(), String.t(), map()) :: {:ok, map() | list()} | {:error, error()}
  def post(%Connection{} = conn, path, body) when is_binary(path) and is_map(body) do
    request(conn, path, method: :post, json: body)
  end

  @doc """
  The seconds to wait after a `429`, from its response headers (lower-case
  names, each with a list of values, as Req gives them).

  `Retry-After` in whole seconds comes first. Without it, the time until
  `X-RateLimit-Reset` (an ISO 8601 UTC time, which Jira sends to the minute,
  as in `2026-12-12T00:49Z`) measured from `now`. Without either, 60
  seconds. The result is at least 1, so a worker never snoozes for zero, and
  at most 3600.
  """
  @spec retry_after(%{optional(String.t()) => [String.t()]}, DateTime.t()) :: pos_integer()
  def retry_after(headers, now \\ DateTime.utc_now()) when is_map(headers) do
    seconds =
      parse_seconds(header(headers, "retry-after")) ||
        seconds_until(header(headers, "x-ratelimit-reset"), now) ||
        @default_retry_after

    seconds |> max(1) |> min(@max_retry_after)
  end

  defp check_path!(path) do
    if !Regex.match?(@path, path) or String.contains?(path, "..") do
      raise ArgumentError, "not a Jira REST path: #{inspect(path)}"
    end
  end

  defp site(%Connection{site_url: site_url}) do
    case Connection.normalize_site(site_url) do
      {:ok, site} -> {:ok, site}
      :error -> {:error, :unsafe_url}
    end
  end

  defp basic_auth(%Connection{email: email, api_token: token})
       when is_binary(email) and email != "" and is_binary(token) and token != "" do
    {:ok, {:basic, email <> ":" <> token}}
  end

  defp basic_auth(%Connection{}), do: {:error, :token_missing}

  defp request(conn, path, forced) do
    check_path!(path)

    with {:ok, site} <- site(conn),
         {:ok, auth} <- basic_auth(conn) do
      site
      |> Kernel.<>(path)
      |> PinnedHttp.request(request_options(auth, forced), resolver: resolver())
      |> handle()
    end
  end

  # The configured options (a Req.Test plug in tests) cannot turn retries or
  # body decoding back on, or replace the method, body or auth: those are put
  # last.
  defp request_options(auth, forced) do
    [
      headers: [{"accept", "application/json"}],
      receive_timeout: @receive_timeout
    ]
    |> Keyword.merge(configured(:req_options, []))
    |> Keyword.merge(forced)
    |> Keyword.merge(auth: auth, retry: false, decode_body: false)
  end

  defp resolver do
    case configured(:resolver, nil) do
      {module, function} -> &apply(module, function, [&1])
      nil -> &UrlGuard.resolve/1
    end
  end

  defp configured(key, default) do
    :kanban
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(key, default)
  end

  defp handle({:ok, %Req.Response{status: status, body: body}}) when status in 200..299,
    do: decode(body)

  defp handle({:ok, %Req.Response{status: 401}}), do: {:error, :unauthorized}
  defp handle({:ok, %Req.Response{status: 403}}), do: {:error, :forbidden}
  defp handle({:ok, %Req.Response{status: 404}}), do: {:error, :not_found}

  defp handle({:ok, %Req.Response{status: 429, headers: headers}}),
    do: {:error, {:retry_after, retry_after(headers)}}

  defp handle({:ok, %Req.Response{status: status}}), do: {:error, {:http_status, status}}
  defp handle({:error, :unsafe_url}), do: {:error, :unsafe_url}
  defp handle({:error, {:redirect, status}}), do: {:error, {:redirect, status}}

  defp handle({:error, %Req.TransportError{reason: reason}}) when is_atom(reason),
    do: {:error, {:transport, reason}}

  defp handle({:error, _exception}), do: {:error, {:transport, :other}}

  defp decode(body) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, decoded} when is_map(decoded) or is_list(decoded) -> {:ok, decoded}
      _other -> {:error, :invalid_response}
    end
  end

  defp decode(_body), do: {:error, :invalid_response}

  defp header(headers, name) do
    headers
    |> Map.get(name, [])
    |> List.first()
  end

  defp parse_seconds(value) when is_binary(value) do
    case value |> String.trim() |> Integer.parse() do
      {seconds, ""} when seconds >= 0 -> seconds
      _other -> nil
    end
  end

  defp parse_seconds(_value), do: nil

  # Jira sends the reset time to the minute ("2026-12-12T00:49Z"), which
  # DateTime.from_iso8601/1 refuses, so ":00" is added before the "Z".
  defp seconds_until(value, now) when is_binary(value) do
    value = String.trim(value)

    [value, String.replace_suffix(value, "Z", ":00Z")]
    |> Enum.find_value(&parse_time/1)
    |> diff_seconds(now)
  end

  defp seconds_until(_value, _now), do: nil

  defp parse_time(value) do
    case DateTime.from_iso8601(value) do
      {:ok, time, _offset} -> time
      {:error, _reason} -> nil
    end
  end

  defp diff_seconds(nil, _now), do: nil
  defp diff_seconds(time, now), do: DateTime.diff(time, now)
end
