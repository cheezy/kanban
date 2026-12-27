defmodule KanbanWeb.ImportLive.RunUpdatesTest do
  use ExUnit.Case, async: true

  alias KanbanWeb.ImportLive.RunUpdates

  test "drop_waiting/1 drops every waiting message about the run, and no other" do
    for id <- [7, 8, 7], do: send(self(), {:import_run_updated, %{id: id, status: :fetched}})
    send(self(), {:import_rewrite_updated, %{id: 7}})

    assert RunUpdates.drop_waiting(7) == :ok

    refute_received {:import_run_updated, %{id: 7}}
    assert_received {:import_run_updated, %{id: 8}}
    assert_received {:import_rewrite_updated, %{id: 7}}
  end

  test "drop_waiting/1 does not wait when there is none" do
    assert RunUpdates.drop_waiting(7) == :ok
  end
end
