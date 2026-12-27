defmodule KanbanWeb.API.ImportRewriteJSONTest do
  use ExUnit.Case, async: true

  alias Kanban.Boards.Board
  alias Kanban.Imports.Rewrite
  alias Kanban.Tasks.Task
  alias KanbanWeb.API.ImportRewriteJSON

  describe "rewrite/1" do
    test "renders the status, hash, board, goal and send-back note" do
      rewrite = %Rewrite{
        id: 7,
        status: :drafted,
        bundle_sha256: "abc123",
        board: %Board{id: 3, name: "Payments"},
        goal: %Task{id: 11, identifier: "G9"},
        send_back_note: "Split it"
      }

      assert ImportRewriteJSON.rewrite(rewrite) == %{
               id: 7,
               status: :drafted,
               bundle_sha256: "abc123",
               board: %{id: 3, name: "Payments"},
               goal: %{id: 11, identifier: "G9"},
               send_back_note: "Split it"
             }
    end

    test "a rewrite with no goal renders goal nil" do
      rewrite = %Rewrite{id: 7, status: :pending, board: %Board{id: 3, name: "P"}, goal: nil}
      assert ImportRewriteJSON.rewrite(rewrite).goal == nil
    end
  end

  describe "error/1" do
    test "every unreachable rewrite gets one 404 body" do
      assert ImportRewriteJSON.error(:not_found) == {:not_found, %{error: "Rewrite not found"}}
    end

    test "the plan gate is a 403 with a stable code and feature" do
      assert {:forbidden, %{error: "plan_required", feature: "imports", message: message}} =
               ImportRewriteJSON.error({:plan_required, :imports})

      assert is_binary(message)
    end

    test "not_ready and rewrite_closed are 409s with their codes" do
      assert {:conflict, %{error: "not_ready"}} = ImportRewriteJSON.error(:not_ready)
      assert {:conflict, %{error: "rewrite_closed"}} = ImportRewriteJSON.error(:rewrite_closed)
    end

    test "the draft refusals carry their documented status and reason" do
      assert {:conflict, %{error: "run_not_imported", message: _}} =
               ImportRewriteJSON.error(:run_not_imported)

      assert {:conflict, %{error: "stale_bundle", message: _}} =
               ImportRewriteJSON.error(:stale_bundle)

      assert {:conflict, %{error: "stale_note", message: _}} =
               ImportRewriteJSON.error(:stale_note)

      assert {:request_entity_too_large,
              %{error: "draft_too_large", max_bytes: 2_097_152, max_tasks: 200}} =
               ImportRewriteJSON.error(:draft_too_large)
    end

    test "invalid_draft is a 422 listing each error's index, field and message only" do
      errors = [
        %{index: 2, field: "goals[0].tasks[2].title", message: "can't be blank", extra: "x"},
        %{index: nil, field: "drafted_with", message: "can't be blank"}
      ]

      assert {:unprocessable_entity, %{error: "invalid_draft", message: _, errors: rendered}} =
               ImportRewriteJSON.error({:invalid_draft, errors})

      assert rendered == [
               %{index: 2, field: "goals[0].tasks[2].title", message: "can't be blank"},
               %{index: nil, field: "drafted_with", message: "can't be blank"}
             ]
    end
  end

  describe "draft/1" do
    test "renders the drafted rewrite with its draft hash, task count and coverage" do
      now = DateTime.utc_now(:second)

      rewrite = %Rewrite{
        id: 7,
        status: :drafted,
        bundle_sha256: "abc123",
        draft_sha256: "def456",
        drafted_at: now,
        board: %Board{id: 3, name: "Payments"},
        goal: nil
      }

      report = %{uncovered: %{keys: [], ids: []}}

      assert %{data: data} =
               ImportRewriteJSON.draft(%{
                 result: %{rewrite: rewrite, report: report, complete: true, task_count: 4}
               })

      assert data.status == :drafted
      assert data.board == %{id: 3, name: "Payments"}
      assert data.draft_sha256 == "def456"
      assert data.drafted_at == now
      assert data.task_count == 4
      assert data.coverage == report
      assert data.coverage_complete == true
    end
  end
end
