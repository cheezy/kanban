defmodule KanbanWeb.API.ImportRewriteController do
  @moduledoc """
  The rewrite API an agent running a Jira import rewrite calls
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 16.6, W3084):

    * `GET /api/import_rewrites/:id` returns the rewrite's status, the
      bundle's SHA-256, the destination board, the goal of a split epic and
      any note from Send back.
    * `GET /api/import_rewrites/:id/bundle` returns the stored bundle bytes
      exactly as they were hashed, as `application/json`, with the SHA-256 in
      an `x-stride-bundle-sha256` header. The bytes are sent as stored, never
      decoded and re-encoded, so the client can hash the body it received.

    * `GET /api/import_rewrites/:id/files/:file_id` (W3193) streams one source
      file the bundle lists, the path its `download_url` names: the bundle's
      checks, then `Kanban.Imports.RewriteApi.get_file/2`. The stored object
      is opened before any header is sent (`KanbanWeb.AttachmentStream`), so a
      missing blob is a `404` and a storage failure a `503`. The headers are
      `KanbanWeb.AttachmentResponse`'s: `nosniff`, a sandboxing CSP and
      `Content-Disposition: inline` only for the raster image types it allows,
      `attachment` for every other type. Any `Accept` header is served
      (`KanbanWeb.Plugs.AttachmentDownloadAccept`).

    * `POST /api/import_rewrites/:id/draft` (W3087) takes a draft of the
      rewrite: the same checks, then that the run is `imported`, then the
      size cap (`KanbanWeb.Plugs.ImportDraftBody` flags a body over 2 MiB
      without reading it, and it is refused only here, after the token's
      checks), then `Kanban.Imports.RewriteDrafts.submit/3`. An accepted
      draft moves the rewrite to `drafted`, returns the coverage report,
      writes the `import_draft_submitted` audit row and emits
      `[:kanban, :api, :import_draft_submitted]`. The draft is read from
      `body_params`, never from `params`, which also carries the path's
      `id`.

  The routes are board-optional (`KanbanWeb.Plugs.BoardSelectorOptional`):
  the destination board comes from the rewrite, so a workspace token sends
  no `X-Stride-Board` header. The checks, and why their order never lets a
  `403` confirm that a rewrite exists, are `Kanban.Imports.RewriteApi`'s. No
  `KanbanWeb.API.BoardReadAccess` plug runs here: it would answer `403` for a
  board token before the reach check. Imports are Organization-only, so a
  rewrite in a personal workspace is a `404` for every token, its own board's
  included, whether or not plans are enforced.

  A served bundle writes the `import_bundle_fetched` audit row and emits
  `[:kanban, :api, :import_bundle_fetched]`, and a served file
  `import_rewrite_file_downloaded` in both; a `HEAD` gets the same status
  and headers and writes and emits nothing.
  """

  use KanbanWeb, :controller

  alias Kanban.Imports.RewriteApi
  alias Kanban.Imports.RewriteDrafts
  alias KanbanWeb.API.ImportRewriteJSON
  alias KanbanWeb.API.TaskErrors
  alias KanbanWeb.AttachmentResponse
  alias KanbanWeb.AttachmentStream
  alias KanbanWeb.IdParams
  alias KanbanWeb.Plugs.HeadRequest
  alias KanbanWeb.Plugs.ImportDraftBody

  def show(conn, params) do
    case RewriteApi.fetch(conn.assigns.api_token, id_param(params, "id"), :status) do
      {:ok, access} ->
        conn
        |> put_resp_header("cache-control", "private, no-store")
        |> render(:show, access: access)

      {:error, reason} ->
        render_refusal(conn, reason)
    end
  end

  def draft(conn, params) do
    case accept_draft(conn, id_param(params, "id")) do
      {:ok, access, result} ->
        emit_draft_submitted(conn, access)

        conn
        |> put_resp_header("cache-control", "private, no-store")
        |> render(:draft, result: result)

      {:error, reason} ->
        render_refusal(conn, reason)
    end
  end

  defp accept_draft(conn, rewrite_id) do
    with {:ok, access} <- RewriteApi.fetch(conn.assigns.api_token, rewrite_id, :draft),
         :ok <- check_body_size(conn),
         {:ok, result} <- submit_draft(conn, access) do
      {:ok, access, result}
    end
  end

  defp submit_draft(conn, access) do
    RewriteDrafts.submit(access, body_params(conn), draft_sha256: ImportDraftBody.sha256(conn))
  end

  def bundle(conn, params) do
    case RewriteApi.fetch(conn.assigns.api_token, id_param(params, "id"), :bundle) do
      {:ok, access} ->
        record_fetch(conn, access)
        send_bundle(conn, access.rewrite)

      {:error, reason} ->
        render_refusal(conn, reason)
    end
  end

  def file(conn, params) do
    case open_file(conn, params) do
      {:ok, access, file, body} ->
        record_download(conn, access, file, body)
        AttachmentStream.send_attachment(conn, file, disposition(file), body)

      {:error, reason} ->
        render_refusal(conn, reason)
    end
  end

  defp open_file(conn, params) do
    with {:ok, access} <-
           RewriteApi.fetch(conn.assigns.api_token, id_param(params, "id"), :bundle),
         {:ok, file} <- RewriteApi.get_file(access, id_param(params, "file_id")),
         {:ok, body} <- open_blob(file, conn) do
      {:ok, access, file, body}
    end
  end

  # A missing blob is the file's 404, not RewriteApi's :not_found, which is
  # the rewrite's.
  defp open_blob(file, conn) do
    case AttachmentStream.open(file, HeadRequest.head?(conn)) do
      {:ok, body} -> {:ok, body}
      {:error, :not_found} -> {:error, :file_not_found}
      {:error, :storage_unavailable} -> {:error, :attachment_storage_unavailable}
    end
  end

  defp disposition(file) do
    if AttachmentResponse.inline_image?(file.content_type), do: :inline, else: :attachment
  end

  # nil for an id that is not a positive bigint: it names nothing.
  defp id_param(params, key) do
    case IdParams.parse(params[key]) do
      {:ok, id} -> id
      :error -> nil
    end
  end

  defp send_bundle(conn, rewrite) do
    conn
    |> put_resp_content_type("application/json")
    |> put_resp_header("x-stride-bundle-sha256", rewrite.bundle_sha256)
    |> put_resp_header("cache-control", "private, no-store")
    |> put_resp_header("x-content-type-options", "nosniff")
    |> send_resp(200, rewrite.bundle_json)
  end

  defp record_fetch(conn, access) do
    if HeadRequest.head?(conn) do
      :ok
    else
      :ok = RewriteApi.record_bundle_fetched(access)

      Kanban.Telemetry.emit([:kanban, :api, :import_bundle_fetched], %{count: 1}, %{
        rewrite_id: access.rewrite.id,
        api_token_id: access.token_id,
        board_id: access.board.id,
        user_id: access.user.id,
        path: conn.request_path,
        method: conn.method
      })
    end
  end

  # Once the stored file is open and its bytes are about to be sent.
  defp record_download(_conn, _access, _file, :head), do: :ok

  defp record_download(conn, access, file, _chunks) do
    :ok = RewriteApi.record_file_downloaded(access, file)

    Kanban.Telemetry.emit([:kanban, :api, :import_rewrite_file_downloaded], %{count: 1}, %{
      rewrite_id: access.rewrite.id,
      file_id: file.id,
      api_token_id: access.token_id,
      board_id: access.board.id,
      user_id: access.user.id,
      path: conn.request_path,
      method: conn.method
    })
  end

  # The body parser flagged a body over the cap and did not read it
  # (KanbanWeb.Plugs.ImportDraftBody); it is refused only now, after the
  # token's checks.
  defp check_body_size(conn) do
    if ImportDraftBody.too_large?(conn), do: {:error, :draft_too_large}, else: :ok
  end

  # A body of another content type is passed through the parser unread, so
  # its params are unfetched: it is an empty draft, refused as invalid.
  defp body_params(%Plug.Conn{body_params: %Plug.Conn.Unfetched{}}), do: %{}
  defp body_params(%Plug.Conn{body_params: params}), do: params

  defp emit_draft_submitted(conn, access) do
    Kanban.Telemetry.emit([:kanban, :api, :import_draft_submitted], %{count: 1}, %{
      rewrite_id: access.rewrite.id,
      api_token_id: access.token_id,
      board_id: access.board.id,
      user_id: access.user.id,
      path: conn.request_path,
      method: conn.method
    })
  end

  defp render_refusal(conn, {:rate_limited, _retry_after_ms} = reason),
    do: TaskErrors.render_error(conn, reason)

  defp render_refusal(conn, :attachment_storage_unavailable = reason),
    do: TaskErrors.render_error(conn, reason)

  defp render_refusal(conn, reason) do
    {status, body} = ImportRewriteJSON.error(reason)

    conn
    |> put_status(status)
    |> json(body)
  end
end
