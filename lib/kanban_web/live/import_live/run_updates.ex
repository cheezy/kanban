defmodule KanbanWeb.ImportLive.RunUpdates do
  @moduledoc """
  The messages that tell an open import page of a changed run
  (`{:import_run_updated, _}`, `Kanban.Imports.subscribe_run/2`).

  A page that reads the whole run again for each of them falls behind on a large
  run, where one read takes a second or more: several saves in a row, or one of
  its own, whose message it hears too, leave it reading what is already
  superseded and answering no click. So it drops the messages that wait before
  it reads: that read sees every change they told of.
  """

  @doc """
  Drops the waiting messages about the run `id` from the calling page's mailbox.
  Call it before reading the run, never after: a message that comes later tells
  of a change the read may not have seen.
  """
  @spec drop_waiting(integer()) :: :ok
  def drop_waiting(id) when is_integer(id) do
    receive do
      {:import_run_updated, %{id: ^id}} -> drop_waiting(id)
    after
      0 -> :ok
    end
  end
end
