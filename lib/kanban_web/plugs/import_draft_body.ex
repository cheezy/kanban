defmodule KanbanWeb.Plugs.ImportDraftBody do
  @moduledoc """
  Caps the body of `POST /api/import_rewrites/:id/draft` before it is parsed
  (W3087, `docs/plans/IMPORT-FROM-JIRA-DESIGN.md` section 16.6), so a draft
  over the 2 MiB cap is never read in full or decoded.

  `KanbanWeb.Plugs.Parsers` parses that one route with `parser_opts/1`: JSON
  only, `length: max_bytes/0`, and `read_body/2` as the JSON parser's
  `:body_reader`. The reader reads at most `max_bytes/0` bytes:

    * a body that fits is returned as read, and its lowercase hex SHA-256 is
      put in the conn (`sha256/1`), so the stored draft hash is the hash of
      the bytes the agent sent;
    * a body over the cap is not read further. The reader returns an empty
      body, which the JSON parser turns into `%{}`, and flags the conn
      (`too_large?/1`). Nothing is raised, so the request goes on to the
      router and the rewrite API's checks run first:
      `KanbanWeb.API.ImportRewriteController` answers `413 draft_too_large`
      only to a token that may use the rewrite, and every other token still
      gets the uniform `404`.

  A body with another content type is passed through unread (`pass:
  ["*/*"]`), so its body params are empty and the draft is refused as
  invalid. A malformed JSON body still raises the `400` every `/api` path
  gets.

  `max_bytes/0` is a literal rather than a call to
  `Kanban.Imports.Rewrite.Draft.max_bytes/0`: the parser options are built
  when the endpoint compiles, and a call would make the endpoint recompile
  with the draft validator. A test keeps the two equal.
  """

  @max_bytes 2 * 1024 * 1024

  @too_large :kanban_draft_too_large
  @sha256 :kanban_draft_sha256

  @doc """
  The most bytes a draft body may take: 2 MiB.

      iex> KanbanWeb.Plugs.ImportDraftBody.max_bytes()
      2_097_152
  """
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: @max_bytes

  @doc """
  The `Plug.Parsers` options for the draft route, from the endpoint's
  options `opts`: JSON only, capped at `max_bytes/0`, read through
  `read_body/2`.
  """
  @spec parser_opts(keyword()) :: keyword()
  def parser_opts(opts) when is_list(opts) do
    Keyword.merge(opts,
      parsers: [:json],
      length: @max_bytes,
      body_reader: {__MODULE__, :read_body, []}
    )
  end

  @doc """
  Whether `conn` is a draft submission: a `POST` to
  `/api/import_rewrites/:id/draft`. The path segments are decoded as the
  router decodes them (`KanbanWeb.PathScope`), so a percent-encoded path is
  capped too.
  """
  @spec draft_request?(Plug.Conn.t()) :: boolean()
  def draft_request?(%Plug.Conn{method: "POST", path_info: path_info}),
    do: draft_path?(Enum.map(path_info, &URI.decode/1))

  def draft_request?(%Plug.Conn{}), do: false

  defp draft_path?(["api", "import_rewrites", _id, "draft"]), do: true
  defp draft_path?(_segments), do: false

  @doc """
  The JSON parser's body reader for the draft route. Returns the body when
  it fits in `opts[:length]`, with its SHA-256 put in the conn; otherwise an
  empty body and the conn flagged as too large, without reading the rest.
  """
  @spec read_body(Plug.Conn.t(), keyword()) ::
          {:ok, binary(), Plug.Conn.t()} | {:error, term()}
  def read_body(conn, opts) do
    case Plug.Conn.read_body(conn, opts) do
      {:ok, body, conn} ->
        {:ok, body, Plug.Conn.put_private(conn, @sha256, sha256_hex(body))}

      {:more, _partial, conn} ->
        {:ok, "", Plug.Conn.put_private(conn, @too_large, true)}

      {:error, _reason} = error ->
        error
    end
  end

  @doc "Whether the draft body was over `max_bytes/0` and was not read."
  @spec too_large?(Plug.Conn.t()) :: boolean()
  def too_large?(%Plug.Conn{private: private}), do: Map.get(private, @too_large, false)

  @doc """
  The lowercase hex SHA-256 of the draft body as received, or `nil` when no
  body was read (another content type, or a body over the cap).
  """
  @spec sha256(Plug.Conn.t()) :: String.t() | nil
  def sha256(%Plug.Conn{private: private}), do: Map.get(private, @sha256)

  defp sha256_hex(body), do: :sha256 |> :crypto.hash(body) |> Base.encode16(case: :lower)
end
