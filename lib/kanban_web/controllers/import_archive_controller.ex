defmodule KanbanWeb.ImportArchiveController do
  @moduledoc """
  **Download all Jira data** of an import run: streams the run's archive
  (`Kanban.Imports.Archive`,
  `docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 4).

  `Kanban.Imports.Archive.fetch_for_download/2` decides on every request who
  may have it: it reads the signed-in user again and requires an org-admin
  who may import into the run's workspace. The run id in the URL is only a
  hint, and having started the import gives nobody a right to it.

  Every refusal is the same 404: a member, an outsider, another workspace's
  run, a run without an archive, a stored file that is missing, or a
  malformed id. So the answer never says whether a run exists.

  The file is opened before anything is sent, then the download is audited
  (`import_archive_downloaded`), then the bytes go out in chunks
  (`KanbanWeb.AttachmentStream`). A `HEAD` gets the same headers and no body,
  and is not audited.
  """

  use KanbanWeb, :controller

  alias Kanban.Imports.Archive
  alias KanbanWeb.AttachmentStream
  alias KanbanWeb.IdParams
  alias KanbanWeb.Plugs.HeadRequest

  def download(conn, %{"id" => id}) do
    case open(conn.assigns.current_scope, id, HeadRequest.head?(conn)) do
      {:ok, archive, body} ->
        AttachmentStream.send_attachment(conn, archive, :attachment, body)

      _refused ->
        not_found(conn)
    end
  end

  defp open(scope, id, head?) do
    with {:ok, run_id} <- IdParams.parse(id),
         {:ok, access} <- Archive.fetch_for_download(scope, run_id),
         {:ok, body} <- AttachmentStream.open(access.archive, head?) do
      :ok = audit(access, head?)
      {:ok, access.archive, body}
    end
  end

  # A HEAD hands over no data, so it is not a download.
  defp audit(_access, true), do: :ok
  defp audit(access, false), do: Archive.record_downloaded(access)

  defp not_found(conn) do
    conn
    |> put_status(:not_found)
    |> put_view(html: KanbanWeb.ErrorHTML)
    |> render(:"404")
  end
end
