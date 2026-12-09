defmodule KanbanWeb.ArchiveLive.FlashesTest do
  use ExUnit.Case, async: true

  alias KanbanWeb.ArchiveLive.Flashes

  defp socket, do: %Phoenix.LiveView.Socket{assigns: %{__changed__: %{}, flash: %{}}}

  defp error(action, reason),
    do:
      socket()
      |> Flashes.refusal(action, reason)
      |> Map.fetch!(:assigns)
      |> get_in([:flash, "error"])

  test "names the missing permission for each action" do
    assert error(:unarchive, :not_authorized) ==
             "You do not have permission to unarchive tasks on this board"

    assert error(:delete, :not_authorized) ==
             "You do not have permission to delete tasks on this board"
  end

  test "a delete refused by a legal hold gets the hold refusal, naming no hold" do
    assert error(:delete, :legal_hold) == KanbanWeb.HoldNotice.refusal_message()
  end

  test "any other reason gets the generic failure" do
    assert error(:unarchive, :not_found) == "Failed to unarchive task"
    assert error(:delete, %Ecto.Changeset{}) == "Failed to delete task"
  end
end
