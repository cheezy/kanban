defmodule KanbanWeb.Plugs.AttachmentUploadBody do
  @moduledoc """
  The body of `POST /api/me/tasks/:id/attachments` (W3444): one file in a
  `multipart/form-data` body, up to `Kanban.Attachments.Limits.max_file_bytes/0`
  (25 MB by default), where every other route keeps the endpoint's limits.

  ## Read after the checks, not before

  `Plug.Parsers` runs in the endpoint, before the router, so it would read the
  whole file before anyone knew who sent it. `KanbanWeb.Plugs.Parsers`
  therefore parses this one route with `parser_opts/1`, which reads no body,
  and `defer/1` marks the conn. The router's `:device_api` pipeline then
  authenticates the device, `KanbanWeb.API.Me.AttachmentController` checks the
  person's right to change the task, and only then calls `read/1`.

  `read/1` hands the body to Plug's own multipart parser. It writes the file
  to a `Plug.Upload` temporary file in chunks of 64 KB, so no more than that
  is held in memory, and stops as soon as the file is over the limit. The
  limit counts the file's bytes alone: the multipart headers and any other
  field have their own 64 KB, so a file of exactly the limit fits. The caller
  must delete the file it is given (`Plug.Upload.delete/1`). One the parser
  gave up on is deleted when the request's process ends.

  Neither the upload nor its name is put in `conn.params`, which an error
  report would store.

  ## A body that was not read

  A refusal is sent with some or all of the body unread. Closing the
  connection then can reset it before the client has read the answer, so
  before any response on this route `defer/1` first reads and drops what is
  left, up to the size of one allowed upload, and closes the connection. This
  covers the pipeline's own refusals too: an app whose access token expired
  must be able to read the `401`. A client that sent `Expect: 100-continue`
  and was refused before its body was read has sent nothing to drop, so it is
  answered at once.
  """

  alias Kanban.Attachments.Limits
  alias Plug.Conn
  alias Plug.Parsers.MULTIPART

  @state :kanban_attachment_upload_body
  @field "file"
  @chunk_bytes 64_000
  @other_bytes 64_000
  @max_parts 10
  @read_timeout_ms 15_000
  @drain_timeout_ms 5_000
  @drain_total_ms 30_000

  @type refusal ::
          :too_large
          | :file_missing
          | :one_file_only
          | :incomplete
          | :not_multipart
          | :storage_unavailable

  @doc """
  Whether `conn` is an upload: a `POST` to `/api/me/tasks/:id/attachments`.
  The path segments are decoded as the router decodes them, so a
  percent-encoded path is an upload too, and no other path is.
  """
  @spec upload_request?(Conn.t()) :: boolean()
  def upload_request?(%Conn{method: "POST", path_info: path_info}),
    do: upload_path?(Enum.map(path_info, &URI.decode/1))

  def upload_request?(%Conn{}), do: false

  defp upload_path?(["api", "me", "tasks", _id, "attachments"]), do: true
  defp upload_path?(_segments), do: false

  @doc """
  The `Plug.Parsers` options for the upload route, from the endpoint's
  options `opts`: the query string is parsed and the body is left unread.
  """
  @spec parser_opts(keyword()) :: keyword()
  def parser_opts(opts) when is_list(opts), do: Keyword.merge(opts, parsers: [], pass: ["*/*"])

  @doc "Marks the body as unread, and drains it before any response is sent."
  @spec defer(Conn.t()) :: Conn.t()
  def defer(%Conn{} = conn) do
    conn
    |> Conn.put_private(@state, :unread)
    |> Conn.register_before_send(&settle/1)
  end

  @doc """
  Reads the body of a deferred upload and returns its one file. Every result
  carries the conn, which the caller must answer with: the conn it had before
  no longer knows how much of the body was read.

    * `{:ok, upload, conn}` — the one file, in the part named `file`. The
      caller deletes it.
    * `{:error, :not_multipart, conn}` — another content type, one without a
      boundary, or none.
    * `{:error, :too_large, conn}` — a file over the limit, or more than 64 KB
      of anything else.
    * `{:error, :file_missing, conn}` — no part named `file` with a file name.
    * `{:error, :one_file_only, conn}` — more than one file.
    * `{:error, :incomplete, conn}` — a body that ended early, came too slowly
      or is not valid multipart.
    * `{:error, :storage_unavailable, conn}` — no temporary file could be made.
  """
  @spec read(Conn.t()) :: {:ok, Plug.Upload.t(), Conn.t()} | {:error, refusal(), Conn.t()}
  def read(%Conn{private: %{@state => :unread}} = conn) do
    if multipart?(conn), do: read_parts(conn), else: {:error, :not_multipart, conn}
  end

  # Without a boundary Plug's parser finds no parts and leaves the body unread.
  defp multipart?(conn) do
    with [content_type | _rest] <- Conn.get_req_header(conn, "content-type"),
         {:ok, "multipart", "form-data", %{"boundary" => _}} <-
           Conn.Utils.content_type(content_type) do
      true
    else
      _other -> false
    end
  end

  # What the parser raises can quote the body, so it is never logged. The conn
  # it was reading with is lost, and with it how much of the body is left.
  defp read_parts(conn) do
    case MULTIPART.parse(conn, "multipart", "form-data", %{}, multipart_opts()) do
      {:ok, files, conn} ->
        files |> one_file() |> with_conn(Conn.put_private(conn, @state, :read))

      {:error, :too_large, conn} ->
        {:error, :too_large, Conn.put_private(conn, @state, :started)}
    end
  rescue
    Plug.UploadError ->
      {:error, :storage_unavailable, lost(conn)}

    [Plug.Parsers.ParseError, Plug.Parsers.BadEncodingError] ->
      {:error, :incomplete, lost(conn)}
  end

  # Built on each request: the file limit is runtime configuration.
  defp multipart_opts do
    MULTIPART.init(
      length: @other_bytes,
      file_length: Limits.max_file_bytes(),
      read_length: @chunk_bytes,
      read_timeout: @read_timeout_ms,
      max_params: @max_parts,
      multipart_to_params: __MODULE__.Files
    )
  end

  defp one_file([{@field, upload}]), do: {:ok, upload}
  defp one_file([]), do: {:error, :file_missing}
  defp one_file([_elsewhere] = files), do: refuse_files(files, :file_missing)
  defp one_file(files), do: refuse_files(files, :one_file_only)

  defp refuse_files(files, reason) do
    Enum.each(files, fn {_name, upload} -> Plug.Upload.delete(upload) end)
    {:error, reason}
  end

  defp with_conn({:ok, upload}, conn), do: {:ok, upload, conn}
  defp with_conn({:error, reason}, conn), do: {:error, reason, conn}

  defp lost(conn), do: Conn.put_private(conn, @state, :lost)

  # Plug sends with the adapter state it had before this callback, so what is
  # drained here is only safe to forget because the connection is closed.
  defp settle(%Conn{private: %{@state => :read}} = conn), do: conn
  defp settle(%Conn{private: %{@state => :lost}} = conn), do: close(conn)

  defp settle(%Conn{private: %{@state => :unread}} = conn) do
    if waits_for_permission?(conn), do: close(conn), else: drain_and_close(conn)
  end

  defp settle(%Conn{private: %{@state => :started}} = conn), do: drain_and_close(conn)

  # The server gives the permission, a `100 Continue`, at the first read of the
  # body, so draining would ask such a client for the file it was just refused.
  defp waits_for_permission?(conn) do
    conn
    |> Conn.get_req_header("expect")
    |> Enum.any?(&(String.downcase(&1, :ascii) == "100-continue"))
  end

  defp drain_and_close(conn) do
    drain(conn, Limits.max_file_bytes(), System.monotonic_time(:millisecond) + @drain_total_ms)
    close(conn)
  end

  defp close(conn), do: Conn.put_resp_header(conn, "connection", "close")

  # A client that went away, or sends too slowly, ends the drain. The answer is
  # still sent.
  defp drain(conn, left, deadline) do
    if left > 0 and System.monotonic_time(:millisecond) < deadline do
      conn |> read_chunk() |> drain_rest(left, deadline)
    end
  end

  defp drain_rest({:more, dropped, conn}, left, deadline),
    do: drain(conn, left - byte_size(dropped), deadline)

  defp drain_rest(_done_or_failed, _left, _deadline), do: :ok

  defp read_chunk(conn) do
    Conn.read_body(conn,
      length: @chunk_bytes,
      read_length: @chunk_bytes,
      read_timeout: @drain_timeout_ms
    )
  rescue
    [Bandit.HTTPError, Bandit.TransportError] -> :gone
  end

  defmodule Files do
    @moduledoc false
    # The multipart parser's decoder: it keeps the files, by part name, in the
    # order they came, and drops every other field.

    def decode_init(_opts), do: []
    def decode_each({name, _headers, %Plug.Upload{} = file}, files), do: [{name, file} | files]
    def decode_each(_field, files), do: files
    def decode_done(files), do: Enum.reverse(files)
  end
end
