defmodule KanbanWeb.API.TaskParamFilterTest do
  @moduledoc """
  Unit tests for the extracted mass-assignment param filter (W1443). Pins the
  forbidden-field stripping, the fail-closed column-change detection, and the
  exact monitored audit log message strings.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias KanbanWeb.API.TaskParamFilter

  describe "filter_forbidden_update_fields/1" do
    test "strips forbidden fields and reports them, keeping allowed fields" do
      params = %{
        "title" => "New title",
        "status" => "done",
        "column_id" => "5",
        "identifier" => "W1"
      }

      {safe, rejected} = TaskParamFilter.filter_forbidden_update_fields(params)

      assert safe == %{"title" => "New title"}
      assert "status" in rejected
      assert "column_id" in rejected
      assert "identifier" in rejected
      refute "title" in rejected
    end

    test "reports no rejections when only allowed fields are present" do
      {safe, rejected} =
        TaskParamFilter.filter_forbidden_update_fields(%{"title" => "x", "description" => "y"})

      assert safe == %{"title" => "x", "description" => "y"}
      assert rejected == []
    end

    test "strips completion_notes alongside completion_summary (D188)" do
      params = %{
        "title" => "x",
        "completion_summary" => "summary",
        "completion_notes" => "notes"
      }

      {safe, rejected} = TaskParamFilter.filter_forbidden_update_fields(params)

      assert safe == %{"title" => "x"}
      assert "completion_notes" in rejected
      assert "completion_summary" in rejected
    end

    test "drops claimed_by_agent and last_signal_at on update (W3167)" do
      params = %{
        "title" => "x",
        "claimed_by_agent" => "ai_agent:impostor",
        "last_signal_at" => "2026-12-11T10:00:00Z"
      }

      {safe, rejected} = TaskParamFilter.filter_forbidden_update_fields(params)

      assert safe == %{"title" => "x"}
      assert "claimed_by_agent" in rejected
      assert "last_signal_at" in rejected
    end
  end

  describe "filter_forbidden_create_fields/1" do
    test "strips create-forbidden fields but keeps column_id" do
      params = %{"title" => "x", "status" => "done", "column_id" => "5", "position" => 3}
      {safe, rejected} = TaskParamFilter.filter_forbidden_create_fields(params)

      assert safe["title"] == "x"
      assert safe["column_id"] == "5"
      refute Map.has_key?(safe, "status")
      assert "status" in rejected
      assert "position" in rejected
    end

    test "passes a non-map through unchanged with no rejections" do
      assert TaskParamFilter.filter_forbidden_create_fields("not a map") == {"not a map", []}
    end

    test "forbidden_api_create_fields/0 is the list the create filter strips" do
      # Every schema field is offered, so what the filter strips is derived from
      # the filter itself, not from the accessor under test.
      params =
        Kanban.Tasks.Task.__schema__(:fields)
        |> Map.new(&{Atom.to_string(&1), "x"})

      {_safe, rejected} = TaskParamFilter.filter_forbidden_create_fields(params)

      assert "claimed_by_agent" in TaskParamFilter.forbidden_api_create_fields()
      assert Enum.sort(rejected) == Enum.sort(TaskParamFilter.forbidden_api_create_fields())
    end

    test "drops claimed_by_agent and last_signal_at on create (W3167)" do
      params = %{
        "title" => "x",
        "claimed_by_agent" => "ai_agent:impostor",
        "last_signal_at" => "2026-12-11T10:00:00Z"
      }

      {safe, rejected} = TaskParamFilter.filter_forbidden_create_fields(params)

      assert safe == %{"title" => "x"}
      assert "claimed_by_agent" in rejected
      assert "last_signal_at" in rejected
    end

    test "strips completion_notes alongside completion_summary (D188)" do
      params = %{
        "title" => "x",
        "completion_summary" => "summary",
        "completion_notes" => "notes"
      }

      {safe, rejected} = TaskParamFilter.filter_forbidden_create_fields(params)

      refute Map.has_key?(safe, "completion_notes")
      assert "completion_notes" in rejected
      assert "completion_summary" in rejected
    end

    test "strips a client-supplied parent_id (D153)" do
      params = %{"title" => "x", "parent_id" => 42}
      {safe, rejected} = TaskParamFilter.filter_forbidden_create_fields(params)

      refute Map.has_key?(safe, "parent_id")
      assert "parent_id" in rejected
    end

    test "keeps parent_goal while stripping parent_id (W3311)" do
      params = %{"title" => "x", "parent_goal" => "G1", "parent_id" => 42}
      {safe, rejected} = TaskParamFilter.filter_forbidden_create_fields(params)

      # TaskCreation resolves parent_goal on the token's board; a client's own
      # parent_id is still stripped and reported.
      assert safe == %{"title" => "x", "parent_goal" => "G1"}
      assert rejected == ["parent_id"]
    end
  end

  describe "parent_goal and parent_id (W3311)" do
    test "parent_goal allowed on create, refused on update" do
      params = %{"title" => "x", "parent_goal" => "G1"}

      assert TaskParamFilter.filter_forbidden_create_fields(params) == {params, []}

      assert TaskParamFilter.filter_forbidden_update_fields(params) ==
               {%{"title" => "x"}, ["parent_goal"]}
    end

    test "a null parent_goal is refused on update too" do
      assert TaskParamFilter.filter_forbidden_update_fields(%{"parent_goal" => nil}) ==
               {%{}, ["parent_goal"]}
    end

    test "parent_id is refused on create and on update" do
      params = %{"parent_id" => 42}

      assert TaskParamFilter.filter_forbidden_create_fields(params) == {%{}, ["parent_id"]}
      assert TaskParamFilter.filter_forbidden_update_fields(params) == {%{}, ["parent_id"]}
    end

    test "the update refusal names the endpoint that does take parent_goal" do
      assert TaskParamFilter.forbidden_update_message("parent_goal") =~
               "it is only accepted by POST /api/tasks, when a task is created"
    end
  end

  describe "filter_child_tasks/1" do
    test "filters each child and deduplicates rejected field names across children" do
      children = [
        %{"title" => "a", "status" => "done"},
        %{"title" => "b", "status" => "open", "position" => 2}
      ]

      {safe, rejected} = TaskParamFilter.filter_child_tasks(children)

      assert safe == [%{"title" => "a"}, %{"title" => "b"}]
      assert Enum.sort(rejected) == ["position", "status"]
    end

    test "passes a non-list through unchanged" do
      assert TaskParamFilter.filter_child_tasks(nil) == {nil, []}
    end

    test "strips parent_id from child tasks (D153)" do
      children = [%{"title" => "a", "parent_id" => 7}]
      {safe, rejected} = TaskParamFilter.filter_child_tasks(children)

      assert safe == [%{"title" => "a"}]
      assert "parent_id" in rejected
    end
  end

  describe "created_by_id on create (D591)" do
    setup do
      prev = Logger.level()
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: prev) end)
    end

    test "task_param_filter: created_by_id is rejected and logged for a child task" do
      children = [%{"title" => "a", "created_by_id" => 987_654}, %{"title" => "b"}]

      assert {[%{"title" => "a"}, %{"title" => "b"}], ["created_by_id"] = rejected} =
               TaskParamFilter.filter_child_tasks(children)

      log =
        capture_log([metadata: [:rejected_fields]], fn ->
          TaskParamFilter.log_create_mass_assignment([], rejected, 7)
        end)

      assert log =~ "API mass-assignment attempt rejected on create"
      assert log =~ "rejected_fields=created_by_id"
      refute log =~ "987654"
    end

    test "the update log line names its rejected fields too" do
      log =
        capture_log([metadata: [:rejected_fields]], fn ->
          TaskParamFilter.log_update_mass_assignment(42, ["status", "created_by_id"], 7)
        end)

      assert log =~ "rejected_fields=status,created_by_id"
    end

    test "a null created_by_id is rejected too" do
      assert TaskParamFilter.filter_child_tasks([%{"created_by_id" => nil}]) ==
               {[%{}], ["created_by_id"]}
    end

    test "created_by_agent stays allowed" do
      child = %{"title" => "a", "created_by_agent" => "Agent B"}
      assert TaskParamFilter.filter_child_tasks([child]) == {[child], []}
    end
  end

  describe "column_change_attempted?/2" do
    test "true when the requested column differs from the task's column" do
      assert TaskParamFilter.column_change_attempted?(%{"column_id" => "5"}, %{column_id: 3})
    end

    test "false when the requested column matches" do
      refute TaskParamFilter.column_change_attempted?(%{"column_id" => "3"}, %{column_id: 3})
    end

    test "true (fail closed) when the column_id is unparseable" do
      assert TaskParamFilter.column_change_attempted?(%{"column_id" => "abc"}, %{column_id: 3})
    end

    test "false when no column_id is present" do
      refute TaskParamFilter.column_change_attempted?(%{"title" => "x"}, %{column_id: 3})
    end
  end

  describe "actor_user_id/1" do
    test "returns the authenticated user's id" do
      conn = Plug.Conn.assign(%Plug.Conn{}, :current_user, %{id: 7})
      assert TaskParamFilter.actor_user_id(conn) == 7
    end

    test "returns nil when no user is assigned" do
      assert TaskParamFilter.actor_user_id(%Plug.Conn{}) == nil

      conn = Plug.Conn.assign(%Plug.Conn{}, :current_user, nil)
      assert TaskParamFilter.actor_user_id(conn) == nil
    end
  end

  describe "audit logging (monitored message strings)" do
    setup do
      prev = Logger.level()
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: prev) end)
      :ok
    end

    test "log_update_mass_assignment logs the exact rejection message when fields were rejected" do
      log =
        capture_log(fn ->
          TaskParamFilter.log_update_mass_assignment(42, ["status", "identifier"], 7)
        end)

      assert log =~ "API mass-assignment attempt rejected"
    end

    test "log_update_mass_assignment is a no-op when nothing was rejected" do
      log =
        capture_log(fn -> assert TaskParamFilter.log_update_mass_assignment(42, [], 7) == :ok end)

      refute log =~ "mass-assignment"
    end

    test "log_create_mass_assignment logs the exact create rejection message" do
      log =
        capture_log(fn ->
          TaskParamFilter.log_create_mass_assignment(["status"], ["position"], 7)
        end)

      assert log =~ "API mass-assignment attempt rejected on create"
    end

    test "log_create_mass_assignment is a no-op when nothing was rejected" do
      log =
        capture_log(fn -> assert TaskParamFilter.log_create_mass_assignment([], [], 7) == :ok end)

      refute log =~ "mass-assignment"
    end
  end
end
