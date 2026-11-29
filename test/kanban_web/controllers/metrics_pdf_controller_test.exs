defmodule KanbanWeb.MetricsPdfControllerTest do
  use KanbanWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Tasks
  alias KanbanWeb.LocalTime
  alias KanbanWeb.MetricsPdfController

  setup do
    user = user_fixture()
    conn = log_in_user(build_conn(), user)
    %{conn: conn, user: user}
  end

  # The start and stop metadata of the next export span, without the span
  # context.
  defp export_span_metadata do
    assert_receive {:telemetry_event, [:kanban, :export, :start], _, start}
    assert_receive {:telemetry_event, [:kanban, :export, :stop], %{duration: _}, stop}
    {Map.delete(start, :telemetry_span_context), Map.delete(stop, :telemetry_span_context)}
  end

  describe "export/2 - access control" do
    test "exports PDF for regular (non-AI-optimized) board", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      Tasks.update_task(task, %{completed_at: DateTime.utc_now()})

      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end

    test "redirects when user does not have access to board", %{conn: conn} do
      other_user = user_fixture()
      board = ai_optimized_board_fixture(other_user)

      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export")
      assert json_response(conn, 404)["error"] == "Board not found"
    end

    test "returns 404 for an unknown metric without touching the filename builder (W1432)", %{
      conn: conn,
      user: user
    } do
      board = board_fixture(user)

      conn = get(conn, ~p"/boards/#{board}/metrics/bogus/export")

      assert json_response(conn, 404)["error"] == "Unknown metric"
    end
  end

  describe "export/2 - throughput metric" do
    setup %{user: user} do
      board = ai_optimized_board_fixture(user)
      column = column_fixture(board)
      %{board: board, column: column}
    end

    test "exports throughput PDF with default parameters", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column)
      complete_task(task)

      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "attachment"
      assert disposition =~ ".pdf"
      assert disposition =~ "throughput"
      assert byte_size(conn.resp_body) > 0
    end

    test "exports throughput PDF with time range filter", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column)
      complete_task(task)

      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export?time_range=last_7_days")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "last_7_days"
    end

    test "exports throughput PDF with agent filter", %{conn: conn, board: board, column: column} do
      task = task_fixture(column)
      complete_task(task, %{completed_by_agent: "Claude Sonnet 4.5"})

      conn =
        get(conn, ~p"/boards/#{board}/metrics/throughput/export?agent_name=Claude+Sonnet+4.5")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end

    test "exports throughput PDF with exclude weekends", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column)
      complete_task(task)

      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export?exclude_weekends=true")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end

    test "exports throughput PDF with all filters combined", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column)
      complete_task(task, %{completed_by_agent: "Claude Sonnet 4.5"})

      conn =
        get(
          conn,
          ~p"/boards/#{board}/metrics/throughput/export?time_range=last_7_days&agent_name=Claude+Sonnet+4.5&exclude_weekends=true"
        )

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end

    test "exports throughput PDF with empty data", %{conn: conn, board: board} do
      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end
  end

  describe "export/2 - cycle-time metric" do
    setup %{user: user} do
      board = ai_optimized_board_fixture(user)
      column = column_fixture(board)
      %{board: board, column: column}
    end

    test "exports cycle-time PDF with default parameters", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column)
      complete_task(task)

      conn = get(conn, ~p"/boards/#{board}/metrics/cycle-time/export")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "cycle_time"
    end

    test "exports cycle-time PDF with time range filter", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column)
      complete_task(task)

      conn = get(conn, ~p"/boards/#{board}/metrics/cycle-time/export?time_range=last_90_days")

      assert conn.status == 200
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "last_90_days"
    end

    test "exports cycle-time PDF with agent filter", %{conn: conn, board: board, column: column} do
      task = task_fixture(column)
      complete_task(task, %{completed_by_agent: "GPT-4"})

      conn = get(conn, ~p"/boards/#{board}/metrics/cycle-time/export?agent_name=GPT-4")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end

    test "exports cycle-time PDF with empty data", %{conn: conn, board: board} do
      conn = get(conn, ~p"/boards/#{board}/metrics/cycle-time/export")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end
  end

  describe "export/2 - lead-time metric" do
    setup %{user: user} do
      board = ai_optimized_board_fixture(user)
      column = column_fixture(board)
      %{board: board, column: column}
    end

    test "exports lead-time PDF with default parameters", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column)
      complete_task(task)

      conn = get(conn, ~p"/boards/#{board}/metrics/lead-time/export")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "lead_time"
    end

    test "exports lead-time PDF with filters", %{conn: conn, board: board, column: column} do
      task = task_fixture(column)
      complete_task(task)

      conn =
        get(
          conn,
          ~p"/boards/#{board}/metrics/lead-time/export?time_range=all_time&exclude_weekends=false"
        )

      assert conn.status == 200
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "all_time"
    end
  end

  describe "export/2 - wait-time metric" do
    setup %{user: user} do
      board = ai_optimized_board_fixture(user)
      column = column_fixture(board)
      %{board: board, column: column}
    end

    test "exports wait-time PDF with default parameters", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column)
      add_review_wait(task)

      conn = get(conn, ~p"/boards/#{board}/metrics/wait-time/export")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "wait_time"
    end

    test "exports wait-time PDF with filters", %{conn: conn, board: board, column: column} do
      task = task_fixture(column)
      add_review_wait(task)

      conn = get(conn, ~p"/boards/#{board}/metrics/wait-time/export?time_range=today")

      assert conn.status == 200
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "today"
    end
  end

  describe "export/2 - unknown metric" do
    test "rejects an unknown metric with 404 (W1432)", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)

      conn = get(conn, ~p"/boards/#{board}/metrics/unknown-metric/export")

      assert json_response(conn, 404)["error"] == "Unknown metric"
    end
  end

  describe "export/2 - filename generation" do
    test "generates filename with board name, metric, time range, and date", %{
      conn: conn,
      user: user
    } do
      board = ai_optimized_board_fixture(user, %{name: "Test Board 123"})
      column = column_fixture(board)
      task = task_fixture(column)
      complete_task(task)

      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export?time_range=last_7_days")

      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "Test_Board_123"
      assert disposition =~ "throughput"
      assert disposition =~ "last_7_days"
      assert disposition =~ Date.to_string(Date.utc_today())
    end

    test "sanitizes special characters in board name", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user, %{name: "My@Board#With$Special%Chars"})
      column = column_fixture(board)
      task = task_fixture(column)
      complete_task(task)

      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export")

      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "My_Board_With_Special_Chars"
      refute disposition =~ "@"
      refute disposition =~ "#"
      refute disposition =~ "$"
    end
  end

  describe "export/2 - parameter parsing" do
    test "handles invalid time range", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)

      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export?time_range=invalid_range")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end

    test "handles empty agent name", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)

      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export?agent_name=")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end

    test "handles invalid exclude weekends value", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)

      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export?exclude_weekends=maybe")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end

    # D484: a nested agent_name is not a name, so the export runs with no
    # agent filter instead of raising before it starts.
    test "a request with agent_name[a]=1 exports with no agent filter",
         %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)

      conn = get(conn, "/boards/#{board.id}/metrics/throughput/export?agent_name[a]=1")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end
  end

  describe "export/2 - data aggregation" do
    setup %{user: user} do
      board = ai_optimized_board_fixture(user)
      column = column_fixture(board)
      %{board: board, column: column}
    end

    test "includes summary statistics in throughput export", %{
      conn: conn,
      board: board,
      column: column
    } do
      task1 = task_fixture(column)
      task2 = task_fixture(column)
      task3 = task_fixture(column)

      complete_task(task1, %{completed_at: DateTime.add(DateTime.utc_now(), -2, :day)})
      complete_task(task2, %{completed_at: DateTime.add(DateTime.utc_now(), -1, :day)})
      complete_task(task3, %{completed_at: DateTime.utc_now()})

      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export")

      assert conn.status == 200
      assert byte_size(conn.resp_body) > 0
    end

    test "filters by agent in throughput export", %{conn: conn, board: board, column: column} do
      task1 = task_fixture(column)
      task2 = task_fixture(column)

      complete_task(task1, %{completed_by_agent: "Agent 1"})
      complete_task(task2, %{completed_by_agent: "Agent 2"})

      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export?agent_name=Agent+1")

      assert conn.status == 200
      assert byte_size(conn.resp_body) > 0
    end
  end

  describe "export/2 - regular board metrics" do
    setup %{user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      %{board: board, column: column}
    end

    test "exports throughput PDF for regular board", %{conn: conn, board: board, column: column} do
      task = task_fixture(column)
      Tasks.update_task(task, %{completed_at: DateTime.utc_now()})

      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "throughput"
    end

    test "exports cycle-time PDF for regular board with task history", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column)
      create_move_history(task, column)

      Tasks.update_task(task, %{completed_at: DateTime.utc_now()})

      conn = get(conn, ~p"/boards/#{board}/metrics/cycle-time/export")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end

    test "exports lead-time PDF for regular board", %{conn: conn, board: board, column: column} do
      task = task_fixture(column)
      Tasks.update_task(task, %{completed_at: DateTime.utc_now()})

      conn = get(conn, ~p"/boards/#{board}/metrics/lead-time/export")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end

    test "exports wait-time PDF for regular board with task history", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column)
      create_move_history(task, column)

      conn = get(conn, ~p"/boards/#{board}/metrics/wait-time/export")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end

    test "exports throughput PDF for regular board with empty data", %{
      conn: conn,
      board: board
    } do
      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end

    test "exports cycle-time PDF for regular board with empty data", %{
      conn: conn,
      board: board
    } do
      conn = get(conn, ~p"/boards/#{board}/metrics/cycle-time/export")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end

    test "exports wait-time PDF for regular board with empty data", %{
      conn: conn,
      board: board
    } do
      conn = get(conn, ~p"/boards/#{board}/metrics/wait-time/export")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end
  end

  defp create_move_history(task, column) do
    inserted_at =
      DateTime.utc_now()
      |> DateTime.add(-24, :hour)
      |> DateTime.to_naive()
      |> NaiveDateTime.truncate(:second)

    Kanban.Repo.insert!(%Kanban.Tasks.TaskHistory{
      task_id: task.id,
      type: :move,
      from_column: column.name,
      to_column: "In Progress",
      inserted_at: inserted_at
    })
  end

  defp complete_task(task, attrs \\ %{}) do
    claimed_at = DateTime.add(DateTime.utc_now(), -24, :hour)
    completed_at = DateTime.utc_now()

    attrs =
      Map.merge(
        %{
          claimed_at: claimed_at,
          completed_at: completed_at
        },
        attrs
      )

    Tasks.update_task(task, attrs)
  end

  defp add_review_wait(task, attrs \\ %{}) do
    completed_at = DateTime.add(DateTime.utc_now(), -24, :hour)
    reviewed_at = DateTime.utc_now()

    attrs =
      Map.merge(
        %{
          completed_at: completed_at,
          reviewed_at: reviewed_at,
          needs_review: true
        },
        attrs
      )

    # Review wait runs from review_requested_at, which update_task doesn't cast;
    # it defaults to the completion time so callers that move completed_at keep
    # the wait they expect.
    {requested_at, attrs} = Map.pop(attrs, :review_requested_at, attrs.completed_at)

    with {:ok, task} <- Tasks.update_task(task, attrs) do
      task
      |> Ecto.Changeset.change(review_requested_at: DateTime.truncate(requested_at, :second))
      |> Kanban.Repo.update()
    end
  end

  describe "export/2 - throughput with goals" do
    setup %{user: user} do
      board = ai_optimized_board_fixture(user)
      column = column_fixture(board)
      %{board: board, column: column}
    end

    test "includes completed goals in throughput export", %{
      conn: conn,
      board: board,
      column: column
    } do
      goal = task_fixture(column, %{type: :goal, title: "Big Feature Goal"})
      complete_task(goal, %{completed_by_agent: "Claude Sonnet 4.5"})

      task = task_fixture(column)
      complete_task(task)

      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end
  end

  describe "export/2 - throughput with grouped tasks" do
    setup %{user: user} do
      board = ai_optimized_board_fixture(user)
      column = column_fixture(board)
      %{board: board, column: column}
    end

    test "groups multiple tasks completed on the same day", %{
      conn: conn,
      board: board,
      column: column
    } do
      now = DateTime.utc_now()

      task1 = task_fixture(column)
      task2 = task_fixture(column)
      task3 = task_fixture(column)

      complete_task(task1, %{completed_at: now, completed_by_agent: "Agent A"})

      complete_task(task2, %{
        completed_at: DateTime.add(now, -1, :hour),
        completed_by_agent: "Agent B"
      })

      complete_task(task3, %{completed_at: DateTime.add(now, -25, :hour)})

      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export")

      assert conn.status == 200
      assert byte_size(conn.resp_body) > 0
    end

    test "includes tasks without claimed_at in export", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column)
      # Complete without claimed_at
      Tasks.update_task(task, %{completed_at: DateTime.utc_now()})

      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end
  end

  describe "export/2 - additional time ranges" do
    setup %{user: user} do
      board = ai_optimized_board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)
      complete_task(task)
      %{board: board, column: column}
    end

    test "exports cycle-time PDF with today time range", %{conn: conn, board: board} do
      conn = get(conn, ~p"/boards/#{board}/metrics/cycle-time/export?time_range=today")

      assert conn.status == 200
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "today"
    end

    test "exports cycle-time PDF with exclude_weekends", %{conn: conn, board: board} do
      conn = get(conn, ~p"/boards/#{board}/metrics/cycle-time/export?exclude_weekends=true")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end

    test "exports lead-time PDF with agent filter", %{conn: conn, board: board, column: column} do
      task = task_fixture(column)
      complete_task(task, %{completed_by_agent: "Claude Opus 4.6"})

      conn = get(conn, ~p"/boards/#{board}/metrics/lead-time/export?agent_name=Claude+Opus+4.6")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end

    test "exports lead-time PDF with today time range", %{conn: conn, board: board} do
      conn = get(conn, ~p"/boards/#{board}/metrics/lead-time/export?time_range=today")

      assert conn.status == 200
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "today"
    end

    test "exports wait-time PDF with agent filter", %{conn: conn, board: board, column: column} do
      task = task_fixture(column)
      add_review_wait(task, %{completed_by_agent: "Agent X"})

      conn = get(conn, ~p"/boards/#{board}/metrics/wait-time/export?agent_name=Agent+X")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end

    test "exports wait-time PDF with empty data", %{conn: conn, board: board} do
      conn = get(conn, ~p"/boards/#{board}/metrics/wait-time/export")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end

    test "exports throughput PDF with today time range", %{conn: conn, board: board} do
      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export?time_range=today")

      assert conn.status == 200
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "today"
    end

    test "exports throughput PDF with all_time time range", %{conn: conn, board: board} do
      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export?time_range=all_time")

      assert conn.status == 200
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "all_time"
    end

    test "exports cycle-time PDF with all_time time range", %{conn: conn, board: board} do
      conn = get(conn, ~p"/boards/#{board}/metrics/cycle-time/export?time_range=all_time")

      assert conn.status == 200
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "all_time"
    end
  end

  describe "export/2 - filename generation for all metrics" do
    setup %{user: user} do
      board = ai_optimized_board_fixture(user, %{name: "My Project"})
      column = column_fixture(board)
      task = task_fixture(column)
      complete_task(task)
      add_review_wait(task)
      %{board: board}
    end

    test "generates correct filename for cycle-time", %{conn: conn, board: board} do
      conn = get(conn, ~p"/boards/#{board}/metrics/cycle-time/export?time_range=last_7_days")

      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "My_Project"
      assert disposition =~ "cycle_time"
      assert disposition =~ "last_7_days"
      assert disposition =~ Date.to_string(Date.utc_today())
    end

    test "generates correct filename for lead-time", %{conn: conn, board: board} do
      conn = get(conn, ~p"/boards/#{board}/metrics/lead-time/export?time_range=last_90_days")

      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "My_Project"
      assert disposition =~ "lead_time"
      assert disposition =~ "last_90_days"
    end

    test "generates correct filename for wait-time", %{conn: conn, board: board} do
      conn = get(conn, ~p"/boards/#{board}/metrics/wait-time/export?time_range=today")

      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "My_Project"
      assert disposition =~ "wait_time"
      assert disposition =~ "today"
    end
  end

  describe "export/2 - unknown metric handling" do
    test "rejects an unknown metric with 404 instead of a fallback PDF (W1432)", %{
      conn: conn,
      user: user
    } do
      board = ai_optimized_board_fixture(user)

      conn = get(conn, ~p"/boards/#{board}/metrics/unknown-metric-type/export")

      assert json_response(conn, 404)["error"] == "Unknown metric"
    end

    test "never reaches the filename builder for an unknown metric (W1432)", %{
      conn: conn,
      user: user
    } do
      board = ai_optimized_board_fixture(user)

      conn = get(conn, ~p"/boards/#{board}/metrics/custom-metric/export")

      # 404 before any content-disposition header is built, so the unvalidated
      # metric can never be interpolated into the filename.
      assert json_response(conn, 404)["error"] == "Unknown metric"
      assert get_resp_header(conn, "content-disposition") == []
    end
  end

  describe "export/2 - Excel format (AI-optimized board)" do
    setup %{user: user} do
      board = ai_optimized_board_fixture(user)
      column = column_fixture(board)
      %{board: board, column: column}
    end

    test "excel export emits the export span", %{conn: conn, board: board} do
      attach_telemetry([[:kanban, :export, :start], [:kanban, :export, :stop]])

      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export?format=excel")
      assert conn.status == 200

      # Only the kind and format: never the board, its name or the metric filters.
      assert export_span_metadata() ==
               {%{kind: :metrics_pdf, format: :xlsx}, %{kind: :metrics_pdf, format: :xlsx}}
    end

    test "an unknown metric emits no export span", %{conn: conn, board: board} do
      attach_telemetry([:kanban, :export, :start])

      get(conn, ~p"/boards/#{board}/metrics/unknown-metric/export")

      refute_received {:telemetry_event, [:kanban, :export, :start], _, _}
    end

    test "exports throughput as Excel when format=excel", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column)
      complete_task(task)

      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export?format=excel")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")

      assert content_type =~
               "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"

      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ ".xlsx"
      assert disposition =~ "throughput"
      assert byte_size(conn.resp_body) > 0
    end

    test "exports cycle-time as Excel when format=excel", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column)
      complete_task(task)

      conn = get(conn, ~p"/boards/#{board}/metrics/cycle-time/export?format=excel")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")

      assert content_type =~
               "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"

      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ ".xlsx"
      assert disposition =~ "cycle_time"
    end

    test "exports lead-time as Excel when format=excel", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column)
      complete_task(task)

      conn = get(conn, ~p"/boards/#{board}/metrics/lead-time/export?format=excel")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")

      assert content_type =~
               "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"

      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ ".xlsx"
      assert disposition =~ "lead_time"
    end

    test "exports wait-time as Excel when format=excel", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column)
      add_review_wait(task)

      conn = get(conn, ~p"/boards/#{board}/metrics/wait-time/export?format=excel")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")

      assert content_type =~
               "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"

      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ ".xlsx"
      assert disposition =~ "wait_time"
    end

    test "defaults to PDF when no format specified", %{conn: conn, board: board, column: column} do
      task = task_fixture(column)
      complete_task(task)

      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ ".pdf"
    end

    test "defaults to PDF when format is invalid", %{conn: conn, board: board, column: column} do
      task = task_fixture(column)
      complete_task(task)

      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export?format=csv")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/pdf"
    end

    test "Excel export respects filter params", %{conn: conn, board: board, column: column} do
      task = task_fixture(column)
      complete_task(task, %{completed_by_agent: "Claude Sonnet 4.5"})

      conn =
        get(
          conn,
          ~p"/boards/#{board}/metrics/throughput/export?format=excel&time_range=last_7_days&agent_name=Claude+Sonnet+4.5&exclude_weekends=true"
        )

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")

      assert content_type =~
               "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"

      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "last_7_days"
    end

    test "Excel export with empty data", %{conn: conn, board: board} do
      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export?format=excel")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")

      assert content_type =~
               "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
    end
  end

  describe "export/2 - Excel format (regular board)" do
    setup %{user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      %{board: board, column: column}
    end

    test "exports throughput as Excel for regular board", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column)
      Tasks.update_task(task, %{completed_at: DateTime.utc_now()})

      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export?format=excel")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")

      assert content_type =~
               "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"

      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ ".xlsx"
    end

    test "exports cycle-time as Excel for regular board with TaskHistory", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column)
      create_move_history(task, column)
      Tasks.update_task(task, %{completed_at: DateTime.utc_now()})

      conn = get(conn, ~p"/boards/#{board}/metrics/cycle-time/export?format=excel")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")

      assert content_type =~
               "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
    end

    test "exports lead-time as Excel for regular board", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column)
      Tasks.update_task(task, %{completed_at: DateTime.utc_now()})

      conn = get(conn, ~p"/boards/#{board}/metrics/lead-time/export?format=excel")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")

      assert content_type =~
               "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
    end

    test "exports wait-time as Excel for regular board", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column)
      create_move_history(task, column)

      conn = get(conn, ~p"/boards/#{board}/metrics/wait-time/export?format=excel")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")

      assert content_type =~
               "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
    end

    test "exports Excel for regular board with empty data", %{conn: conn, board: board} do
      conn = get(conn, ~p"/boards/#{board}/metrics/throughput/export?format=excel")

      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")

      assert content_type =~
               "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
    end
  end

  describe "handle_pdf_error/4 flash leak fix" do
    test "pdf_error_flash_message/0 is a generic, no-internals string" do
      message = KanbanWeb.MetricsPdfController.pdf_error_flash_message()

      assert is_binary(message)
      assert message =~ "Failed to generate the export"
      # No tuple-printing, no Elixir-atom syntax, no module-name syntax.
      refute message =~ "{"
      refute message =~ ":"
      refute message =~ "inspect"
    end

    test "handle_pdf_error/4 logs the raw reason but flashes only the generic message" do
      starting_conn =
        :get
        |> Phoenix.ConnTest.build_conn("/some-path")
        |> Plug.Test.init_test_session(%{})
        |> Phoenix.Controller.fetch_flash()

      {response_conn, log} =
        with_log(fn ->
          KanbanWeb.MetricsPdfController.handle_pdf_error(
            starting_conn,
            42,
            "throughput",
            {:chromic_pdf_crashed, :worker_unavailable, "/tmp/pdf-stash/abc"}
          )
        end)

      # Raw reason in operator log...
      assert log =~ "chromic_pdf_crashed"
      assert log =~ "/tmp/pdf-stash/abc"

      # ...but the flash carries only the generic localized message.
      flash = Phoenix.Flash.get(response_conn.assigns.flash, :error)
      assert flash == KanbanWeb.MetricsPdfController.pdf_error_flash_message()
      refute flash =~ "chromic_pdf_crashed"
      refute flash =~ "/tmp/pdf-stash"

      # Marks the conn as a redirect.
      assert response_conn.status == 302
    end
  end

  describe "export/2 - requester's timezone and language (W2734)" do
    setup %{user: user} do
      board = ai_optimized_board_fixture(user)
      column = column_fixture(board)
      %{board: board, column: column}
    end

    @pdf_opts [time_range: :last_7_days, exclude_weekends: false]

    # 23:30 UTC two days ago: 08:30 the NEXT day in Asia/Tokyo (UTC+9, no DST),
    # so a UTC rendering and a local one differ in both the time and the day.
    defp late_utc_completion(column) do
      completed_at = Date.utc_today() |> Date.add(-2) |> DateTime.new!(~T[23:30:00], "Etc/UTC")
      task = task_fixture(column)

      {:ok, task} =
        Tasks.update_task(task, %{
          claimed_at: DateTime.add(completed_at, -3600, :second),
          completed_at: completed_at
        })

      {task, completed_at}
    end

    defp local_day_string(zone), do: zone |> Kanban.Timezone.local_today() |> Date.to_string()

    defp xlsx_entry(xlsx, path) do
      {:ok, handle} = :zip.zip_open(xlsx, [:memory])
      {:ok, {_path, xml}} = :zip.zip_get(path, handle)
      :zip.zip_close(handle)
      to_string(xml)
    end

    test "renders local localised dates", %{board: board, column: column} do
      {_task, completed_at} = late_utc_completion(column)
      zone = "Asia/Tokyo"
      local_day = Kanban.Timezone.local_date(completed_at, zone)

      Gettext.with_locale(KanbanWeb.Gettext, "de", fn ->
        html = MetricsPdfController.pdf_html(board, "cycle-time", @pdf_opts ++ [timezone: zone])

        assert html =~ LocalTime.format(completed_at, :datetime, zone)
        refute html =~ LocalTime.format(completed_at, :datetime, "Etc/UTC")
        # The day heading is the local day the local timestamp falls on.
        assert html =~ LocalTime.format(local_day, :short_date, "Etc/UTC")
        assert html =~ "Zeiten in Asia/Tokyo"
      end)
    end

    test "names the file by the local day", %{
      conn: conn,
      user: user,
      column: column,
      board: board
    } do
      late_utc_completion(column)

      # Kiritimati (UTC+14) and Midway (UTC-11) are 25 hours apart, so their
      # local dates always differ, whenever this runs.
      ahead =
        conn
        |> put_session(:timezone, "Pacific/Kiritimati")
        |> get(~p"/boards/#{board}/metrics/throughput/export?format=excel")

      behind =
        build_conn()
        |> log_in_user(user)
        |> put_session(:timezone, "Pacific/Midway")
        |> get(~p"/boards/#{board}/metrics/throughput/export?format=excel")

      assert [ahead_disposition] = get_resp_header(ahead, "content-disposition")
      assert [behind_disposition] = get_resp_header(behind, "content-disposition")

      assert ahead_disposition =~ local_day_string("Pacific/Kiritimati")
      assert behind_disposition =~ local_day_string("Pacific/Midway")
      refute ahead_disposition == behind_disposition
    end

    test "falls back to UTC for an invalid zone", %{conn: conn, board: board, column: column} do
      late_utc_completion(column)

      conn =
        get(
          conn,
          ~p"/boards/#{board}/metrics/throughput/export?format=excel&timezone=Not%2FAZone"
        )

      assert conn.status == 200
      assert xlsx_entry(conn.resp_body, ~c"xl/sharedStrings.xml") =~ "Times shown in Etc/UTC"
      refute xlsx_entry(conn.resp_body, ~c"xl/sharedStrings.xml") =~ "Not/AZone"
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ Date.to_string(Date.utc_today())

      html =
        MetricsPdfController.pdf_html(board, "throughput", @pdf_opts ++ [timezone: "Not/AZone"])

      assert html =~ "Times shown in Etc/UTC"
    end

    test "prints the zone header with no rows", %{conn: conn, board: board} do
      for metric <- ["throughput", "cycle-time", "lead-time", "wait-time"] do
        html =
          MetricsPdfController.pdf_html(board, metric, @pdf_opts ++ [timezone: "America/Toronto"])

        assert html =~ "Times shown in America/Toronto"
      end

      conn =
        conn
        |> put_session(:timezone, "America/Toronto")
        |> get(~p"/boards/#{board}/metrics/wait-time/export?format=excel")

      assert xlsx_entry(conn.resp_body, ~c"xl/sharedStrings.xml") =~
               "Times shown in America/Toronto"
    end

    test "uses the session timezone", %{conn: conn, board: board, column: column} do
      late_utc_completion(column)

      # The stride_tz cookie reaches the controller through the Timezone plug,
      # and wins over the timezone param; the locale comes from the session
      # through the Locale plug. Both are asserted end to end on the response.
      tokyo_date = fn ->
        Gettext.with_locale(KanbanWeb.Gettext, "de", fn ->
          LocalTime.format(DateTime.utc_now(), :date, "Asia/Tokyo")
        end)
      end

      before = tokyo_date.()

      conn =
        conn
        |> put_session(:locale, "de")
        |> put_req_cookie("stride_tz", "Asia%2FTokyo")
        |> get(
          ~p"/boards/#{board}/metrics/throughput/export?format=excel&timezone=Pacific/Midway"
        )

      later = tokyo_date.()

      assert conn.status == 200
      strings = xlsx_entry(conn.resp_body, ~c"xl/sharedStrings.xml")
      assert strings =~ "Zeiten in Asia/Tokyo"
      refute strings =~ "Pacific/Midway"
      # The Generated row is the German local date in Tokyo (re-read after the
      # request so a Tokyo midnight between the two cannot flake the test).
      assert strings =~ before or strings =~ later
      assert before =~ ~r/^\d{1,2}\. \p{L}+ \d{4}$/u
    end

    test "writes Excel dates as date cells", %{conn: conn, board: board, column: column} do
      {_task, completed_at} = late_utc_completion(column)

      conn =
        conn
        |> put_session(:timezone, "Asia/Tokyo")
        |> get(~p"/boards/#{board}/metrics/throughput/export?format=excel")

      local =
        completed_at
        |> DateTime.shift_zone!("Asia/Tokyo")
        |> DateTime.to_naive()
        |> NaiveDateTime.to_erl()

      {:excelts, serial} = Elixlsx.Util.to_excel_datetime(local)

      assert xlsx_entry(conn.resp_body, ~c"xl/worksheets/sheet1.xml") =~ "<v>#{serial}</v>"
      assert xlsx_entry(conn.resp_body, ~c"xl/styles.xml") =~ "yyyy-mm-dd h:mm:ss"

      strings = xlsx_entry(conn.resp_body, ~c"xl/sharedStrings.xml")
      refute strings =~ Calendar.strftime(completed_at, "%b %d, %Y")
      refute strings =~ LocalTime.format(completed_at, :datetime, "Asia/Tokyo")
    end
  end

  describe "export/2 - HEAD (D472)" do
    setup %{user: user} do
      board = ai_optimized_board_fixture(user)
      column = column_fixture(board)
      %{board: board, column: column}
    end

    @export_events [[:kanban, :export, :start], [:kanban, :export, :stop]]

    test "GET still emits the export span in both formats", %{
      conn: conn,
      board: board,
      column: column
    } do
      column |> task_fixture() |> complete_task()
      attach_telemetry(@export_events)

      for {query, format} <- [{"", :pdf}, {"?format=excel", :xlsx}] do
        got = get(conn, "/boards/#{board.id}/metrics/throughput/export#{query}")

        assert got.status == 200
        assert byte_size(got.resp_body) > 0

        assert export_span_metadata() ==
                 {%{kind: :metrics_pdf, format: format}, %{kind: :metrics_pdf, format: format}}
      end

      # Each GET consumed exactly one start/stop pair: nothing is left over.
      refute_received {:telemetry_event, [:kanban, :export, :start], _, _}
      refute_received {:telemetry_event, [:kanban, :export, :stop], _, _}
    end

    test "HEAD emits no export span and its headers match GET", %{
      conn: conn,
      board: board,
      column: column
    } do
      column |> task_fixture() |> complete_task()

      paths =
        for query <- ["", "?format=excel", "?format=excel&time_range=last_7_days"],
            do: "/boards/#{board.id}/metrics/throughput/export#{query}"

      # Every GET runs before the handler is attached, so any export event
      # received below came from a HEAD.
      gets = Map.new(paths, &{&1, get(conn, &1)})
      attach_telemetry(@export_events)

      for path <- paths do
        got = Map.fetch!(gets, path)
        headed = head(conn, path)

        assert got.status == 200
        assert headed.status == got.status
        assert headed.resp_body == ""

        for header <- ["content-type", "content-disposition"] do
          assert [_value] = get_resp_header(headed, header)
          assert get_resp_header(headed, header) == get_resp_header(got, header)
        end
      end

      refute_received {:telemetry_event, [:kanban, :export, :start], _, _}
      refute_received {:telemetry_event, [:kanban, :export, :stop], _, _}
    end

    test "HEAD on an empty board behaves like GET with no span", %{conn: conn, board: board} do
      path = ~p"/boards/#{board}/metrics/cycle-time/export?format=excel"
      got = get(conn, path)

      attach_telemetry(@export_events)
      headed = head(conn, path)

      assert headed.status == 200
      assert headed.resp_body == ""

      assert get_resp_header(headed, "content-disposition") ==
               get_resp_header(got, "content-disposition")

      refute_received {:telemetry_event, [:kanban, :export, :start], _, _}
    end

    test "HEAD with an invalid metric matches GET", %{conn: conn, board: board} do
      path = ~p"/boards/#{board}/metrics/bogus/export"
      got = get(conn, path)

      attach_telemetry(@export_events)
      headed = head(conn, path)

      assert headed.status == 404
      assert headed.status == got.status
      assert json_response(got, 404)["error"] == "Unknown metric"
      assert get_resp_header(headed, "content-disposition") == []
      refute_received {:telemetry_event, [:kanban, :export, :start], _, _}
    end

    test "HEAD on a board the user cannot see gets the same 404 as GET", %{conn: conn} do
      board = ai_optimized_board_fixture(user_fixture())
      path = ~p"/boards/#{board}/metrics/throughput/export?format=excel"
      got = get(conn, path)

      attach_telemetry(@export_events)
      headed = head(conn, path)

      assert json_response(got, 404)["error"] == "Board not found"
      assert headed.status == 404
      assert get_resp_header(headed, "content-disposition") == []
      assert get_resp_header(headed, "content-type") == get_resp_header(got, "content-type")
      refute_received {:telemetry_event, [:kanban, :export, :start], _, _}
    end
  end

  describe "export/2 - a failed build still ends the export span" do
    # Stubs for the controller's export seams (:export_pdf_printer and
    # :metrics_excel_export): each forces {:error, reason} from the build.
    defmodule FailingPdfPrinter do
      def print_to_pdf(_content, _opts), do: {:error, :forced_pdf_failure}
    end

    defmodule FailingExcelExport do
      def generate(_board, _metric, _opts, _data), do: {:error, :forced_excel_failure}
    end

    @span_events [
      [:kanban, :export, :start],
      [:kanban, :export, :stop],
      [:kanban, :export, :exception]
    ]

    setup %{user: user} do
      board = ai_optimized_board_fixture(user)
      column_fixture(board)
      %{board: board}
    end

    for {query, format, key, stub, reason} <- [
          {"", :pdf, :export_pdf_printer, FailingPdfPrinter, "forced_pdf_failure"},
          {"?format=excel", :xlsx, :metrics_excel_export, FailingExcelExport,
           "forced_excel_failure"}
        ] do
      @query query
      @format format
      @key key
      @stub stub
      @reason reason

      test "a forced #{format} failure redirects with the error flash and ends the span with :stop",
           %{conn: conn, board: board} do
        override_export_seam(@key, @stub)
        attach_telemetry(@span_events)

        {conn, log} =
          with_log(fn -> get(conn, "/boards/#{board.id}/metrics/throughput/export#{@query}") end)

        assert redirected_to(conn) ==
                 "/boards/#{board.id}/metrics/throughput?" <>
                   URI.encode_query(%{
                     "time_range" => "last_30_days",
                     "agent_name" => "",
                     "exclude_weekends" => "false"
                   })

        flash = Phoenix.Flash.get(conn.assigns.flash, :error)
        assert flash == MetricsPdfController.pdf_error_flash_message()
        refute flash =~ @reason

        # The raw reason still reaches the operator log, and only there.
        assert log =~ @reason

        # One start and one stop, carrying only the kind and format.
        assert export_span_metadata() ==
                 {%{kind: :metrics_pdf, format: @format}, %{kind: :metrics_pdf, format: @format}}

        refute_received {:telemetry_event, [:kanban, :export, :stop], _, _}
        refute_received {:telemetry_event, [:kanban, :export, :exception], _, _}
      end
    end
  end

  describe "export/2 - the failed export redirect (D484)" do
    # The redirect is built from the export's parsed options, never from the
    # raw request, so it carries only an allowed time range, the agent name
    # the export used and true or false.
    defmodule RedirectFailingPdfPrinter do
      def print_to_pdf(_content, _opts), do: {:error, :forced_pdf_failure}
    end

    defmodule RedirectFailingExcelExport do
      def generate(_board, _metric, _opts, _data), do: {:error, :forced_excel_failure}
    end

    setup %{user: user} do
      board = ai_optimized_board_fixture(user)
      column_fixture(board)
      %{board: board}
    end

    for {format, key, stub} <- [
          {:pdf, :export_pdf_printer, RedirectFailingPdfPrinter},
          {:xlsx, :metrics_excel_export, RedirectFailingExcelExport}
        ] do
      @format format
      @key key
      @stub stub

      test "#{format}: a forced failure keeps valid filters", %{conn: conn, board: board} do
        override_export_seam(@key, @stub)

        conn =
          failed_export(conn, board, @format,
            time_range: "last_7_days",
            agent_name: "Claude Opus",
            exclude_weekends: "true"
          )

        assert redirected_to(conn) ==
                 "/boards/#{board.id}/metrics/throughput?" <>
                   URI.encode_query(%{
                     "time_range" => "last_7_days",
                     "agent_name" => "Claude Opus",
                     "exclude_weekends" => "true"
                   })

        assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
                 MetricsPdfController.pdf_error_flash_message()
      end

      test "#{format}: an unknown time range is not copied", %{conn: conn, board: board} do
        override_export_seam(@key, @stub)
        long_value = String.duplicate("x", 2_000)

        conn =
          failed_export(conn, board, @format,
            time_range: long_value,
            exclude_weekends: "maybe"
          )

        assert redirect_query(conn) == %{
                 "time_range" => "last_30_days",
                 "agent_name" => "",
                 "exclude_weekends" => "false"
               }

        refute redirected_to(conn) =~ long_value
      end

      test "#{format}: a nested filter does not raise", %{conn: conn, board: board} do
        override_export_seam(@key, @stub)

        for query <- [
              "time_range[a]=1",
              "exclude_weekends[a]=1",
              "agent_name[a]=1",
              "time_range[]=today",
              "time_range[a]=1&exclude_weekends[b]=2&agent_name[]=x"
            ] do
          conn = failed_export_raw(conn, board, @format, query)

          assert redirect_query(conn) == %{
                   "time_range" => "last_30_days",
                   "agent_name" => "",
                   "exclude_weekends" => "false"
                 },
                 "redirect for #{query}"

          assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
                   MetricsPdfController.pdf_error_flash_message()
        end
      end

      test "#{format}: a forced failure with no filters", %{conn: conn, board: board} do
        override_export_seam(@key, @stub)

        conn = failed_export(conn, board, @format, [])

        assert redirect_query(conn) == %{
                 "time_range" => "last_30_days",
                 "agent_name" => "",
                 "exclude_weekends" => "false"
               }
      end

      test "#{format}: an agent name with spaces, & and = round-trips encoded",
           %{conn: conn, board: board} do
        override_export_seam(@key, @stub)
        name = "Claude & Co = best agent"

        conn = failed_export(conn, board, @format, agent_name: name)

        assert redirect_query(conn)["agent_name"] == name
        refute redirected_to(conn) =~ "& Co"
      end

      test "#{format}: the redirect keeps the query keys", %{conn: conn, board: board} do
        override_export_seam(@key, @stub)

        conn = failed_export(conn, board, @format, time_range: "today", agent_name: "A")
        uri = conn |> redirected_to() |> URI.parse()

        assert uri.path == "/boards/#{board.id}/metrics/throughput"
        assert uri.host == nil

        assert uri.query |> URI.decode_query() |> Map.keys() |> Enum.sort() ==
                 ["agent_name", "exclude_weekends", "time_range"]
      end
    end

    test "both formats redirect with the same parsed filters", %{conn: conn, board: board} do
      override_export_seam(:export_pdf_printer, RedirectFailingPdfPrinter)
      override_export_seam(:metrics_excel_export, RedirectFailingExcelExport)
      filters = [time_range: "last_90_days", agent_name: "Claude", exclude_weekends: "true"]

      pdf = failed_export(conn, board, :pdf, filters)
      xlsx = failed_export(conn, board, :xlsx, filters)

      assert redirect_query(pdf) == %{
               "time_range" => "last_90_days",
               "agent_name" => "Claude",
               "exclude_weekends" => "true"
             }

      assert redirect_query(pdf) == redirect_query(xlsx)
    end

    test "handle_pdf_error with no options redirects with the defaults" do
      conn =
        :get
        |> Phoenix.ConnTest.build_conn("/some-path?time_range[a]=1&agent_name=raw")
        |> Plug.Test.init_test_session(%{})
        |> Phoenix.Controller.fetch_flash()

      {conn, _log} =
        with_log(fn -> MetricsPdfController.handle_pdf_error(conn, 42, "throughput", :boom) end)

      assert redirected_to(conn) ==
               "/boards/42/metrics/throughput?" <>
                 URI.encode_query(%{
                   "time_range" => "last_30_days",
                   "agent_name" => "",
                   "exclude_weekends" => "false"
                 })
    end

    test "an unknown metric keeps its own redirect" do
      conn =
        :get
        |> Phoenix.ConnTest.build_conn("/some-path")
        |> Plug.Test.init_test_session(%{})
        |> Phoenix.Controller.fetch_flash()

      {conn, _log} =
        with_log(fn ->
          MetricsPdfController.handle_pdf_error(conn, 42, "velocity", :boom, time_range: :today)
        end)

      assert redirected_to(conn) == "/boards/42/metrics"
    end
  end

  describe "export/2 - a raised PDF build failure (D475)" do
    # ChromicPDF never returns {:error, _}: a failed print raises, or exits
    # when a Chrome process dies mid-call. Each stub fails the way it does.
    defmodule RaisingPdfPrinter do
      def print_to_pdf(_content, _opts) do
        raise ChromicPDF.Browser.ExecutionError, "forced_pdf_raise"
      end
    end

    defmodule ChromeErrorPdfPrinter do
      def print_to_pdf(_content, _opts) do
        raise ChromicPDF.ChromeError, error: "forced_chrome_error", opts: []
      end
    end

    defmodule ConnectionLostPdfPrinter do
      def print_to_pdf(_content, _opts) do
        raise ChromicPDF.Connection.ConnectionLostError, "forced_connection_lost"
      end
    end

    defmodule ExitingPdfPrinter do
      def print_to_pdf(_content, _opts), do: exit(:forced_pdf_exit)
    end

    # ChromicPDF raises a ChromeError with the options of the print, the report
    # HTML among them, and an exit from the print call holds the protocol, with
    # the HTML in its state. Each sends the HTML to the test process too.
    defmodule HtmlChromeErrorPdfPrinter do
      def print_to_pdf({:html, html}, opts) do
        send(self(), {:printed_html, html})
        raise ChromicPDF.ChromeError, error: "forced_chrome_error", opts: [{:html, html} | opts]
      end
    end

    defmodule ProtocolExitPdfPrinter do
      def print_to_pdf({:html, html}, _opts) do
        send(self(), {:printed_html, html})
        protocol = ChromicPDF.PrintToPDF.new("session", source_type: :html, html: html)

        request = {:run_protocol, protocol, make_ref()}

        exit({:forced_exit, {GenServer, :call, [self(), request, 5_000]}})
      end
    end

    defmodule MessagelessPdfPrinter do
      def print_to_pdf(_content, _opts), do: raise(ChromicPDF.Browser.ExecutionError)
    end

    defmodule BuggyPdfPrinter do
      def print_to_pdf(_content, _opts), do: raise("forced_bug")
    end

    @span_events [
      [:kanban, :export, :start],
      [:kanban, :export, :stop],
      [:kanban, :export, :exception]
    ]

    setup %{user: user} do
      board = ai_optimized_board_fixture(user)
      column_fixture(board)
      %{board: board}
    end

    for {stub, reason} <- [
          {RaisingPdfPrinter, "forced_pdf_raise"},
          {ChromeErrorPdfPrinter, "forced_chrome_error"},
          {ConnectionLostPdfPrinter, "forced_connection_lost"},
          {ExitingPdfPrinter, "forced_pdf_exit"}
        ] do
      @stub stub
      @reason reason

      test "redirects when the PDF build raises: #{inspect(stub)}", %{conn: conn, board: board} do
        override_export_seam(:export_pdf_printer, @stub)

        {conn, log} =
          with_log(fn -> get(conn, "/boards/#{board.id}/metrics/throughput/export") end)

        assert redirected_to(conn) =~ "/boards/#{board.id}/metrics/throughput?"

        assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
                 MetricsPdfController.pdf_error_flash_message()

        assert log =~ "PDF/export generation failed"
        assert log =~ @reason
      end

      test "does not leak the raised reason: #{inspect(stub)}", %{conn: conn, board: board} do
        override_export_seam(:export_pdf_printer, @stub)

        {conn, _log} =
          with_log(fn -> get(conn, "/boards/#{board.id}/metrics/throughput/export") end)

        refute Phoenix.Flash.get(conn.assigns.flash, :error) =~ @reason
        refute conn.resp_body =~ @reason
        refute conn.resp_body =~ "ChromicPDF"
      end

      test "a raised build failure ends the export span with :stop: #{inspect(stub)}",
           %{conn: conn, board: board} do
        override_export_seam(:export_pdf_printer, @stub)
        attach_telemetry(@span_events)

        with_log(fn -> get(conn, "/boards/#{board.id}/metrics/throughput/export") end)

        assert export_span_metadata() ==
                 {%{kind: :metrics_pdf, format: :pdf}, %{kind: :metrics_pdf, format: :pdf}}

        refute_received {:telemetry_event, [:kanban, :export, :stop], _, _}
        refute_received {:telemetry_event, [:kanban, :export, :exception], _, _}
      end
    end

    for {name, stub, logged} <- [
          {"a ChromeError", HtmlChromeErrorPdfPrinter, "forced_chrome_error"},
          {"an exit holding the protocol", ProtocolExitPdfPrinter, "ChromicPDF.Protocol"}
        ] do
      @stub stub
      @logged logged

      test "logs #{name} without the report HTML", %{conn: conn, user: user} do
        board = ai_optimized_board_fixture(user, %{name: "Marker Board"})
        column_fixture(board)
        override_export_seam(:export_pdf_printer, @stub)
        attach_telemetry(@span_events)

        {conn, log} =
          with_log(fn -> get(conn, "/boards/#{board.id}/metrics/throughput/export") end)

        assert_received {:printed_html, html}
        assert html =~ "Marker Board"

        assert log =~ "PDF/export generation failed"
        assert log =~ @logged
        refute log =~ "Marker Board"
        refute log =~ "DOCTYPE"

        assert redirected_to(conn) =~ "/boards/#{board.id}/metrics/throughput?"

        assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
                 MetricsPdfController.pdf_error_flash_message()

        refute conn.resp_body =~ "Marker Board"

        assert export_span_metadata() ==
                 {%{kind: :metrics_pdf, format: :pdf}, %{kind: :metrics_pdf, format: :pdf}}
      end
    end

    test "shows the export-failed flash in the session's locale when the build raises",
         %{conn: conn, board: board} do
      override_export_seam(:export_pdf_printer, RaisingPdfPrinter)

      {conn, _log} =
        with_log(fn ->
          conn
          |> put_session(:locale, "de")
          |> get("/boards/#{board.id}/metrics/throughput/export")
        end)

      german =
        Gettext.with_locale(
          KanbanWeb.Gettext,
          "de",
          &MetricsPdfController.pdf_error_flash_message/0
        )

      assert german !=
               Gettext.with_locale(
                 KanbanWeb.Gettext,
                 "en",
                 &MetricsPdfController.pdf_error_flash_message/0
               )

      assert Phoenix.Flash.get(conn.assigns.flash, :error) == german
    end

    test "handles a raised build failure with no message", %{conn: conn, board: board} do
      override_export_seam(:export_pdf_printer, MessagelessPdfPrinter)

      {conn, log} =
        with_log(fn -> get(conn, "/boards/#{board.id}/metrics/throughput/export") end)

      assert redirected_to(conn) =~ "/boards/#{board.id}/metrics/throughput?"

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               MetricsPdfController.pdf_error_flash_message()

      assert log =~ "PDF/export generation failed"
      assert log =~ "ChromicPDF.Browser.ExecutionError"
    end

    test "an exception that is not a failed print still surfaces", %{conn: conn, board: board} do
      override_export_seam(:export_pdf_printer, BuggyPdfPrinter)
      attach_telemetry(@span_events)

      assert_raise RuntimeError, "forced_bug", fn ->
        get(conn, "/boards/#{board.id}/metrics/throughput/export")
      end

      assert_receive {:telemetry_event, [:kanban, :export, :exception], _, _}
      refute_received {:telemetry_event, [:kanban, :export, :stop], _, _}
    end
  end

  describe "export seams" do
    test "default to the real PDF printer and Excel generator" do
      assert Application.fetch_env(:kanban, :export_pdf_printer) == :error
      assert Application.fetch_env(:kanban, :metrics_excel_export) == :error

      assert MetricsPdfController.pdf_printer() == ChromicPDF
      assert MetricsPdfController.excel_exporter() == KanbanWeb.MetricsExcelExport
    end

    test "are set by no config file, so dev and prod get the real modules" do
      for file <- File.cwd!() |> Path.join("config/*.exs") |> Path.wildcard(),
          key <- ["export_pdf_printer", "metrics_excel_export"] do
        refute File.read!(file) =~ key, "#{Path.basename(file)} sets :#{key}"
      end
    end
  end

  # GETs the throughput export for `format` with `filters` (a keyword list,
  # encoded as the query) and returns the conn, with the failure log captured.
  defp failed_export(conn, board, format, filters) do
    query = filters |> Map.new(fn {k, v} -> {Atom.to_string(k), v} end) |> URI.encode_query()
    failed_export_raw(conn, board, format, query)
  end

  # As failed_export/4, with a raw query string, so nested shapes such as
  # time_range[a]=1 reach Plug.Parsers unencoded.
  defp failed_export_raw(conn, board, format, query) do
    query = if format == :xlsx, do: Enum.join(["format=excel", query], "&"), else: query

    {conn, _log} =
      with_log(fn -> get(conn, "/boards/#{board.id}/metrics/throughput/export?#{query}") end)

    conn
  end

  defp redirect_query(conn) do
    conn |> redirected_to() |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()
  end

  # Puts `stub` under the export seam `key` for this test only, then restores
  # the previous value, or removes the key, when the test exits.
  defp override_export_seam(key, stub) do
    original = Application.fetch_env(:kanban, key)
    Application.put_env(:kanban, key, stub)

    on_exit(fn ->
      case original do
        {:ok, value} -> Application.put_env(:kanban, key, value)
        :error -> Application.delete_env(:kanban, key)
      end
    end)
  end
end
