defmodule Kanban.PinnedHttp do
  @moduledoc """
  Outbound HTTP to a URL someone typed, pinned to the address that was
  checked (W3057). `Kanban.SSO` uses it, and the Jira import client is to use
  it too (docs/plans/IMPORT-FROM-JIRA-DESIGN.md, section 20).

  `Kanban.Webhooks.UrlGuard.check/2` runs with `allow_http: false`, so plain
  `http` is refused in every environment, and a host is refused when **any**
  address it resolves to is private, loopback, link-local or otherwise
  blocked. The request then goes to an address the check approved rather than
  to the host name again: the URL's host is replaced with that address (IPv4
  first), and the original host name goes in the `host` header and in
  `connect_options` for TLS SNI and certificate verification. A DNS change
  between the check and the connection (DNS rebinding) therefore cannot reach
  another address.

  Redirects are never followed: every request runs with `redirect: false`,
  and `request/3` returns a 3xx response as `{:error, {:redirect, status}}`.

  `Kanban.Webhooks.Transport` pins too, but only for its small POST bodies;
  this module carries any method, paged GETs and streamed downloads (`:into`).
  """

  alias Kanban.Webhooks.Transport
  alias Kanban.Webhooks.UrlGuard

  # The Req options a caller may set. Everything else is dropped, because it
  # could reach an address the check did not approve or follow a redirect past
  # redirect: false: :follow_redirects (which Req reads before :redirect),
  # :unix_socket, :finch_request, :finch, :adapter and :plugins among them.
  # :plug stays so tests can stub with Req.Test; it never opens a connection.
  @request_options [
    :method,
    :headers,
    :body,
    :json,
    :form,
    :form_multipart,
    :params,
    :auth,
    :receive_timeout,
    :pool_timeout,
    :retry,
    :retry_delay,
    :retry_log_level,
    :max_retries,
    :decode_body,
    :decode_json,
    :compressed,
    :raw,
    :into,
    :plug
  ]

  # The connect_options a caller may set; the rest (:proxy, :proxy_headers,
  # :hostname) would change where or as whom the connection is made.
  @connect_options [:timeout, :protocols, :transport_opts, :client_settings]

  @typedoc "A function from a host name to `{:ok, [address]}` or `{:error, reason}`."
  @type resolver :: (String.t() -> {:ok, [:inet.ip_address()]} | {:error, term()})

  @doc """
  Checks `url` and returns the Req options that send a request to an address
  the check approved: `url` (the host replaced by the address), a `host`
  header, `connect_options: [hostname: host]` and `redirect: false`.

  Options: `:resolver` (a `t:resolver/0`, defaults to
  `Kanban.Webhooks.UrlGuard.resolve/1`). Returns `{:ok, options}` or
  `{:error, :unsafe_url}`.
  """
  @spec pin(term(), keyword()) :: {:ok, keyword()} | {:error, :unsafe_url}
  def pin(url, opts \\ []) do
    resolver = Keyword.get(opts, :resolver, &UrlGuard.resolve/1)

    case UrlGuard.check(url, allow_http: false, resolver: resolver) do
      {:ok, %{uri: uri, addresses: addresses}} -> {:ok, pinned_options(uri, addresses)}
      {:error, _reason} -> {:error, :unsafe_url}
    end
  end

  @doc """
  Sends a request to `url` through `pin/2` with the Req options in
  `req_options`, combined by `request_options/2`.

  Returns `{:ok, response}` for a non-3xx response, `{:error, {:redirect,
  status}}` for a 3xx one (never followed), `{:error, :unsafe_url}` when the
  check refuses `url` (nothing is sent), or Req's `{:error, exception}`.
  `opts` are passed to `pin/2`.
  """
  @spec request(term(), keyword(), keyword()) ::
          {:ok, Req.Response.t()}
          | {:error, :unsafe_url | {:redirect, 300..399} | Exception.t()}
  def request(url, req_options \\ [], opts \\ []) do
    with {:ok, pinned} <- pin(url, opts) do
      pinned
      |> request_options(req_options)
      |> Req.request()
      |> refuse_redirect()
    end
  end

  defp pinned_options(%URI{} = uri, addresses) do
    address = Enum.find(addresses, &(tuple_size(&1) == 4)) || List.first(addresses)

    [
      url: URI.to_string(%URI{uri | host: address |> :inet.ntoa() |> to_string()}),
      headers: [{"host", Transport.host_header(uri)}],
      connect_options: [hostname: uri.host],
      redirect: false
    ]
  end

  @doc """
  Combines the options from `pin/2` with a caller's Req options. The pinned
  `url`, `host` header, TLS host name and `redirect: false` always win: a
  `:url` or `:redirect` in `req_options` is replaced, and a `host` header is
  dropped. Only an allow-list of `req_options` is kept: the request itself
  (`:method`, `:headers`, `:body`, `:json`, `:form`, `:form_multipart`,
  `:params`, `:auth`), timeouts, retries, body decoding, `:into` for streamed
  downloads, and `:plug` for `Req.Test` stubs. Anything else is dropped,
  because it could send the request somewhere else or follow a redirect past
  `redirect: false`: `:base_url`, `:follow_redirects` (Req's deprecated name,
  which it reads before `:redirect`), `:unix_socket`, `:finch_request`,
  `:finch`, `:adapter` and `:plugins` among them. Of `connect_options`, only
  `:timeout`, `:protocols`, `:transport_opts` and `:client_settings` are kept,
  so a `:proxy` is dropped. Pure, so it can be tested without a network.
  """
  @spec request_options(keyword(), keyword()) :: keyword()
  def request_options(pinned, req_options) do
    headers = pinned[:headers] ++ without_host(Keyword.get(req_options, :headers, []))

    connect_options =
      req_options
      |> Keyword.get(:connect_options, [])
      |> Keyword.take(@connect_options)
      |> Keyword.merge(pinned[:connect_options])

    req_options
    |> Keyword.take(@request_options)
    |> Keyword.merge(pinned)
    |> Keyword.put(:headers, headers)
    |> Keyword.put(:connect_options, connect_options)
  end

  defp without_host(headers) do
    Enum.reject(headers, fn {name, _value} -> String.downcase(to_string(name)) == "host" end)
  end

  defp refuse_redirect({:ok, %Req.Response{status: status}}) when status in 300..399,
    do: {:error, {:redirect, status}}

  defp refuse_redirect(result), do: result
end
