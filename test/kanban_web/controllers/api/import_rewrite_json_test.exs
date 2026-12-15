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
  end
end
