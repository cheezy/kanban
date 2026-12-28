defmodule KanbanWeb.ImportReportController do
  @moduledoc """
  **Download as JSON** and **Download as CSV** of an import's report
  (`Kanban.Imports.Report`, `docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section
  21.3).

  `Kanban.Imports.Report.fetch_for_download/2` decides on every request who may
  have it: it reads the signed-in user again and requires an org-admin who may
  import into the run's workspace. The run id in the URL is only a hint.

  Every refusal is the same 404 as `KanbanWeb.ImportArchiveController`'s: a
  member, an outsider, another workspace's run, a run with no report, or a
  malformed id. So the answer never says whether a run exists.

  The file is built first, then the download is audited
  (`import_report_downloaded`), then it is sent. A `HEAD` gets the same headers,
  builds nothing and is not audited.
  """

  use KanbanWeb, :controller

  alias Kanban.Imports.Report
  alias KanbanWeb.IdParams
  alias KanbanWeb.Plugs.HeadRequest

  @content_types %{json: "application/json", csv: "text/csv"}

  # Named so as not to clash with Phoenix.Controller.json/2.
  def download_json(conn, %{"id" => id}), do: download(conn, id, :json)
  def download_csv(conn, %{"id" => id}), do: download(conn, id, :csv)

  defp download(conn, id, format) do
    with {:ok, run_id} <- IdParams.parse(id),
         {:ok, access} <- Report.fetch_for_download(conn.assigns.current_scope, run_id) do
      conn
      |> put_resp_header("cache-control", "private, no-store")
      |> send_download({:binary, body(access, format, HeadRequest.head?(conn))},
        filename: "stride-jira-import-report-#{run_id}.#{format}",
        content_type: @content_types[format],
        charset: "utf-8"
      )
    else
      _refused -> not_found(conn)
    end
  end

  # A HEAD hands over no data, so it is not a download.
  defp body(_access, _format, true), do: ""

  defp body(access, format, false) do
    body = Report.download(access, format)
    :ok = Report.record_downloaded(access, format)
    body
  end

  defp not_found(conn) do
    conn
    |> put_status(:not_found)
    |> put_view(html: KanbanWeb.ErrorHTML)
    |> render(:"404")
  end
end
