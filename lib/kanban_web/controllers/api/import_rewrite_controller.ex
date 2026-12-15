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
  board token before the reach check.

  A served bundle writes the `import_bundle_fetched` audit row and emits
  `[:kanban, :api, :import_bundle_fetched]`; a `HEAD` gets the same status
  and headers and writes and emits nothing.
  """

  use KanbanWeb, :controller

  alias Kanban.Imports.RewriteApi
  alias Kanban.Imports.RewriteDrafts
  alias KanbanWeb.API.ImportRewriteJSON
  alias KanbanWeb.API.TaskErrors
  alias KanbanWeb.IdParams
  alias KanbanWeb.Plugs.HeadRequest
  alias KanbanWeb.Plugs.ImportDraftBody

  def show(conn, params) do
    case RewriteApi.fetch(conn.assigns.api_token, rewrite_id(params), :status) do
      {:ok, access} ->
        conn
        |> put_resp_header("cache-control", "private, no-store")
        |> render(:show, access: access)

      {:error, reason} ->
        render_refusal(conn, reason)
    end
  end

  def draft(conn, params) do
    case accept_draft(conn, rewrite_id(params)) do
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
    case RewriteApi.fetch(conn.assigns.api_token, rewrite_id(params), :bundle) do
      {:ok, access} ->
        record_fetch(conn, access)
        send_bundle(conn, access.rewrite)

      {:error, reason} ->
        render_refusal(conn, reason)
    end
  end

  defp rewrite_id(params) do
    case IdParams.parse(params["id"]) do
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

  defp render_refusal(conn, reason) do
    {status, body} = ImportRewriteJSON.error(reason)

    conn
    |> put_status(status)
    |> json(body)
  end
end
