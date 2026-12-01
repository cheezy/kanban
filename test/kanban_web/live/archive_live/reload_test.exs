defmodule KanbanWeb.ArchiveLive.ReloadTest do
  @moduledoc """
  Unit tests for `KanbanWeb.ArchiveLive.Reload`: which task broadcasts reload
  the Archive view, and how a burst is coalesced into one reload.
  """
  # Changes the :archive_reload_debounce_ms application env.
  use ExUnit.Case, async: false

  alias KanbanWeb.ArchiveLive.Reload

  doctest Reload, import: true

  @archived_at ~U[2026-01-01 00:00:00Z]

  defp row(id, parent_id \\ nil, duplicate_of_id \\ nil),
    do: %{id: id, parent_id: parent_id, duplicate_of_id: duplicate_of_id}

  describe "relevant?/2" do
    test "an archived task is relevant even when it is not listed yet" do
      assert Reload.relevant?([], %{id: 9, archived_at: @archived_at})
    end

    test "a listed row, its goal or its duplicate is relevant once unarchived or deleted" do
      rows = [row(1, 10, 20)]

      assert Reload.relevant?(rows, %{id: 1, archived_at: nil})
      assert Reload.relevant?(rows, %{id: 10, archived_at: nil})
      assert Reload.relevant?(rows, %{id: 20, archived_at: nil})
    end

    test "a live task the page does not show is not relevant" do
      refute Reload.relevant?([row(1, 10, 20)], %{id: 99, archived_at: nil})
      refute Reload.relevant?([], %{id: 99, archived_at: nil})
    end

    test "a payload with no id is not relevant" do
      refute Reload.relevant?([row(1)], %{id: nil, archived_at: nil})
      refute Reload.relevant?([row(1)], :not_a_task)
    end
  end

  describe "relevant?/3" do
    @archived ~U[2026-01-01 00:00:00Z]

    test "a deleted task matters only when the page lists or names it" do
      listed = [%{id: 1, parent_id: 7, duplicate_of_id: nil}]

      refute Reload.relevant?([], %{id: 1, archived_at: @archived}, :task_deleted)
      assert Reload.relevant?(listed, %{id: 1, archived_at: @archived}, :task_deleted)
      assert Reload.relevant?(listed, %{id: 7, archived_at: nil}, :task_deleted)
      refute Reload.relevant?(listed, %{id: nil, archived_at: @archived}, :task_deleted)
    end

    test "any other event follows relevant?/2" do
      assert Reload.relevant?([], %{id: 1, archived_at: @archived}, :task_updated)
      refute Reload.relevant?([], %{id: 1, archived_at: nil}, :task_updated)
    end
  end

  describe "plan/1" do
    setup do
      previous = Application.get_env(:kanban, :archive_reload_debounce_ms)
      on_exit(fn -> Application.put_env(:kanban, :archive_reload_debounce_ms, previous) end)
    end

    test "a pending timer absorbs the change" do
      assert Reload.plan(make_ref()) == :pending
    end

    test "a zero debounce reloads now" do
      Application.put_env(:kanban, :archive_reload_debounce_ms, 0)
      assert Reload.plan(nil) == :now
    end

    test "a positive debounce schedules one :reload_archive message" do
      Application.put_env(:kanban, :archive_reload_debounce_ms, 10)

      assert {:later, timer} = Reload.plan(nil)
      assert is_reference(timer)
      assert_receive :reload_archive, 500
      refute_receive :reload_archive, 50
    end

    test "the debounce defaults to 500 ms when unset" do
      Application.delete_env(:kanban, :archive_reload_debounce_ms)
      assert Reload.debounce_ms() == 500
    end
  end
end
