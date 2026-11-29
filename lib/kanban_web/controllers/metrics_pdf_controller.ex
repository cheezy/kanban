defmodule KanbanWeb.MetricsPdfController do
  use KanbanWeb, :controller

  alias Kanban.Boards
  alias Kanban.Metrics
  alias Kanban.Metrics.TaskQueries
  alias KanbanWeb.ExportPdf
  alias KanbanWeb.MetricsExcelExport
  alias KanbanWeb.MetricsLive.Helpers
  alias KanbanWeb.Plugs.HeadRequest
  alias KanbanWeb.Timezone

  require Logger

  @metric_templates %{
    "throughput" => :throughput,
    "cycle-time" => :cycle_time,
    "lead-time" => :lead_time,
    "wait-time" => :wait_time
  }

  @valid_metrics Map.keys(@metric_templates)

  # Reject an unknown metric up front so an unvalidated value never reaches
  # generate_filename/4 (where it is interpolated into the content-disposition
  # header) or the metric template lookups (W1432). @valid_metrics is the same
  # allow-list get_redirect_path/3 and render_metric_html/2 already use.
  def export(conn, %{"metric" => metric}) when metric not in @valid_metrics do
    conn
    |> put_status(:not_found)
    |> json(%{error: "Unknown metric"})
  end

  def export(conn, %{"id" => board_id, "metric" => metric} = params) do
    user = conn.assigns.current_scope.user

    case Boards.get_board(board_id, user) do
      {:ok, board} ->
        answer_export(conn, board, metric, params, HeadRequest.head?(conn))

      {:error, :not_found} ->
        conn
        |> put_status(:not_found)
        |> json(%{error: "Board not found"})
    end
  end

  # A HEAD (KanbanWeb.Plugs.HeadRequest) is authorized exactly as a GET — the
  # metric allow-list and the board lookup above both run first — and gets the
  # same status and headers, but no body and no span: the server drops the
  # body, so it is not an export. No header needs the built file (there is no
  # content-length), so the PDF or workbook is never built for a HEAD.
  defp answer_export(conn, board, metric, params, true) do
    opts = build_metric_options(conn, params)

    conn
    |> put_export_headers(board, metric, opts, export_format(params))
    |> send_resp(200, "")
  end

  # Timed as the [:kanban, :export] span. Only the export kind and file format
  # are reported: never the board, its name or the metric filters.
  defp answer_export(conn, board, metric, params, false) do
    format = export_format(params)

    Kanban.Telemetry.span([:kanban, :export], %{kind: :metrics_pdf, format: format}, fn ->
      conn = dispatch_export_format(conn, board, metric, format, params)
      {conn, %{kind: :metrics_pdf, format: format}}
    end)
  end

  defp export_format(%{"format" => "excel"}), do: :xlsx
  defp export_format(_params), do: :pdf

  defp dispatch_export_format(conn, board, metric, :xlsx, params) do
    generate_and_send_excel(conn, board, metric, params)
  end

  defp dispatch_export_format(conn, board, metric, :pdf, params) do
    generate_and_send_pdf(conn, board, metric, params)
  end

  defp generate_and_send_pdf(conn, board, metric, params) do
    opts = build_metric_options(conn, params)
    html_content = pdf_html(board, metric, opts)

    # ExportPdf turns a raised Chrome failure into {:error, reason}, so a real
    # failure redirects with the flash, and ends the span with :stop, exactly
    # as a stubbed {:error, reason} does.
    case ExportPdf.print(pdf_printer(), html_content) do
      {:ok, pdf_base64} ->
        pdf_binary = Base.decode64!(pdf_base64)
        send_pdf_response(conn, board, metric, opts, pdf_binary)

      {:error, reason} ->
        handle_pdf_error(conn, board.id, metric, reason, opts)
    end
  end

  # Testability seams, in the style of the :metrics_module seam in
  # KanbanWeb.MetricsLive.Dashboard: a test puts a stub module under the key to
  # force {:error, reason} from the build, so the failed-build branch, and the
  # :stop that ends its export span, can be exercised. The module comes only
  # from application config, never from the request, and no config file sets
  # either key, so dev and prod always get the real modules. Exposed for
  # testing.
  @doc false
  def pdf_printer, do: Application.get_env(:kanban, :export_pdf_printer, ChromicPDF)

  @doc false
  def excel_exporter,
    do: Application.get_env(:kanban, :metrics_excel_export, MetricsExcelExport)

  # The HTML the PDF is printed from, for `opts` as build_metric_options/2
  # returns them. Exposed for testing, so a test can assert on the rendered
  # dates without driving the headless renderer.
  @doc false
  def pdf_html(board, metric, opts) do
    {:ok, agents} = Metrics.get_agents(board.id)
    data = load_metric_data(metric, board.id, opts)

    assigns = build_assigns(board, metric, opts, agents, data)
    render_metric_html(metric, assigns)
  end

  defp generate_and_send_excel(conn, board, metric, params) do
    opts = build_metric_options(conn, params)
    data = load_metric_data(metric, board.id, opts)

    # Unlike the PDF print, nothing here is rescued: the workbook is built in
    # this process from data already loaded, so a raise is a bug (such as an
    # unsupported cell type), not a transient failure, and must still surface.
    case excel_exporter().generate(board, metric, opts, data) do
      {:ok, excel_binary} ->
        conn
        |> put_export_headers(board, metric, opts, :xlsx)
        |> send_resp(200, excel_binary)

      {:error, reason} ->
        handle_pdf_error(conn, board.id, metric, reason, opts)
    end
  end

  # The zone is the session's (refreshed from the stride_tz cookie by
  # KanbanWeb.Plugs.Timezone), then a `timezone` param, then UTC — validated
  # either way, so only a known zone reaches the queries and formatters.
  defp build_metric_options(conn, params) do
    time_range = Helpers.parse_time_range(params["time_range"])
    agent_name = Helpers.parse_agent_name(params["agent_name"])
    exclude_weekends = Helpers.parse_exclude_weekends(params["exclude_weekends"])
    timezone = conn |> get_session(:timezone) |> Timezone.request_timezone(params)

    opts = [
      time_range: time_range,
      exclude_weekends: exclude_weekends,
      timezone: timezone
    ]

    if agent_name do
      Keyword.put(opts, :agent_name, agent_name)
    else
      opts
    end
  end

  defp build_assigns(board, metric, opts, agents, data) do
    %{
      board: board,
      metric: metric,
      time_range: opts[:time_range],
      agent_name: opts[:agent_name],
      exclude_weekends: opts[:exclude_weekends],
      agents: agents,
      data: data,
      timezone: opts[:timezone],
      generated_at: DateTime.utc_now()
    }
  end

  defp send_pdf_response(conn, board, metric, opts, pdf_binary) do
    conn
    |> put_export_headers(board, metric, opts, :pdf)
    |> send_resp(200, pdf_binary)
  end

  # The content type and content-disposition a GET sends with the file, shared
  # with the HEAD branch so the two cannot drift apart.
  defp put_export_headers(conn, board, metric, opts, :pdf) do
    filename = generate_filename(board, metric, opts)

    conn
    |> put_resp_content_type("application/pdf")
    |> put_resp_header("content-disposition", "attachment; filename=\"#{filename}\"")
  end

  defp put_export_headers(conn, board, metric, opts, :xlsx) do
    filename = generate_filename(board, metric, opts, ".xlsx")

    conn
    |> put_resp_content_type("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
    |> put_resp_header("content-disposition", "attachment; filename=\"#{filename}\"")
  end

  # Log the raw reason for operators (ChromicPDF port output, internal
  # tuples, paths, etc.) but show the user a generic localized message —
  # never interpolate inspect/1 into a response body or flash. `opts` are
  # the export's options as build_metric_options/2 parsed them, so the
  # redirect carries only values the export already accepted (D484); with
  # none, it carries the defaults. Exposed for testing.
  @doc false
  def handle_pdf_error(conn, board_id, metric, reason, opts \\ []) do
    Logger.error(
      "PDF/export generation failed (board_id=#{board_id}, metric=#{inspect(metric)}, reason=#{inspect(reason)})"
    )

    conn
    |> put_flash(:error, pdf_error_flash_message())
    |> redirect(to: get_redirect_path(board_id, metric, opts))
  end

  @doc false
  def pdf_error_flash_message do
    gettext("Failed to generate the export. Please try again or contact support.")
  end

  defp load_metric_data("throughput", board_id, opts) do
    {:ok, throughput} = Metrics.get_throughput(board_id, opts)
    stats = calculate_throughput_stats(throughput)
    tasks = TaskQueries.get_throughput_tasks(board_id, opts)
    grouped_tasks = group_tasks_by_field(tasks, :completed_at, opts[:timezone])
    goals = TaskQueries.get_completed_goals(board_id, opts)

    %{
      throughput: throughput,
      summary_stats: stats,
      tasks: tasks,
      grouped_tasks: grouped_tasks,
      completed_goals: goals
    }
  end

  defp load_metric_data("cycle-time", board_id, opts) do
    {:ok, stats} = Metrics.get_cycle_time_stats(board_id, opts)
    tasks = TaskQueries.get_cycle_time_tasks(board_id, opts)
    grouped_tasks = Helpers.group_tasks_by_completion_date(tasks, opts[:timezone])

    daily_cycle_times =
      Helpers.calculate_daily_times(tasks, :cycle_time_seconds, opts[:timezone])

    %{
      summary_stats: stats,
      tasks: tasks,
      grouped_tasks: grouped_tasks,
      daily_cycle_times: daily_cycle_times
    }
  end

  defp load_metric_data("lead-time", board_id, opts) do
    {:ok, stats} = Metrics.get_lead_time_stats(board_id, opts)
    tasks = TaskQueries.get_lead_time_tasks(board_id, opts)
    grouped_tasks = Helpers.group_tasks_by_completion_date(tasks, opts[:timezone])
    daily_lead_times = Helpers.calculate_daily_times(tasks, :lead_time_seconds, opts[:timezone])

    %{
      summary_stats: stats,
      tasks: tasks,
      grouped_tasks: grouped_tasks,
      daily_lead_times: daily_lead_times
    }
  end

  defp load_metric_data("wait-time", board_id, opts) do
    {:ok, stats} = Metrics.get_wait_time_stats(board_id, opts)
    review_tasks = TaskQueries.get_review_wait_tasks(board_id, opts)
    backlog_tasks = TaskQueries.get_backlog_wait_tasks(board_id, opts)
    grouped_review_tasks = group_tasks_by_field(review_tasks, :reviewed_at, opts[:timezone])
    grouped_backlog_tasks = group_tasks_by_field(backlog_tasks, :claimed_at, opts[:timezone])

    %{
      review_wait_stats: stats.review_wait,
      backlog_wait_stats: stats.backlog_wait,
      grouped_review_tasks: grouped_review_tasks,
      grouped_backlog_tasks: grouped_backlog_tasks
    }
  end

  defp load_metric_data(_metric, _board_id, _opts), do: %{}

  defp render_metric_html(metric, assigns) do
    case Map.get(@metric_templates, metric) do
      nil ->
        "<html><body><h1>Unknown metric</h1></body></html>"

      template_fn ->
        apply(KanbanWeb.MetricsPdfHTML, template_fn, [assigns])
        |> Phoenix.HTML.Safe.to_iodata()
        |> IO.iodata_to_binary()
    end
  end

  # Named by the requester's local day, as the workspace export already is.
  defp generate_filename(board, metric, opts, extension \\ ".pdf") do
    board_name = String.replace(board.name, ~r/[^a-zA-Z0-9_-]/, "_")
    date_str = opts[:timezone] |> Kanban.Timezone.local_today() |> Date.to_string()
    metric_name = String.replace(metric, "-", "_")
    time_range_str = Atom.to_string(opts[:time_range])

    "#{board_name}_#{metric_name}_#{time_range_str}_#{date_str}#{extension}"
  end

  # Built from the parsed options, never the request: time_range is one of
  # the parser's five atoms, exclude_weekends a boolean, and agent_name the
  # free-text filter the export used, URL-encoded by URI.encode_query/1.
  defp get_redirect_path(board_id, metric, opts) when metric in @valid_metrics do
    time_range = opts |> Keyword.get(:time_range, :last_30_days) |> Atom.to_string()
    agent_name = Keyword.get(opts, :agent_name) || ""
    exclude_weekends = opts |> Keyword.get(:exclude_weekends, false) |> to_string()

    "/boards/#{board_id}/metrics/#{metric}?" <>
      URI.encode_query(%{
        "time_range" => time_range,
        "agent_name" => agent_name,
        "exclude_weekends" => exclude_weekends
      })
  end

  defp get_redirect_path(board_id, _metric, _opts) do
    ~p"/boards/#{board_id}/metrics"
  end

  defp calculate_throughput_stats([_ | _] = throughput) do
    total = Enum.reduce(throughput, 0, fn day, acc -> acc + day.count end)
    days_count = length(throughput)
    avg_per_day = if days_count > 0, do: total / days_count, else: 0.0

    peak = Enum.max_by(throughput, & &1.count, fn -> %{date: nil, count: 0} end)

    %{
      total: total,
      avg_per_day: Float.round(avg_per_day, 1),
      peak_day: peak.date,
      peak_count: peak.count
    }
  end

  defp calculate_throughput_stats(_),
    do: %{total: 0, avg_per_day: 0.0, peak_day: nil, peak_count: 0}

  # Day headings are the requester's local days, matching the local
  # timestamps printed under them.
  defp group_tasks_by_field(tasks, field, timezone) do
    tasks
    |> Enum.group_by(fn task -> task |> Map.get(field) |> to_date(timezone) end)
    |> Enum.sort_by(fn {date, _tasks} -> date end, {:desc, Date})
    |> Enum.map(fn {date, day_tasks} ->
      {date, Enum.sort_by(day_tasks, &Map.get(&1, field), :desc)}
    end)
  end

  defp to_date(%DateTime{} = dt, timezone), do: Kanban.Timezone.local_date(dt, timezone)

  defp to_date(%NaiveDateTime{} = ndt, timezone),
    do: ndt |> DateTime.from_naive!("Etc/UTC") |> Kanban.Timezone.local_date(timezone)
end
