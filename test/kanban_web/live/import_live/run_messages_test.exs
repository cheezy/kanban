defmodule KanbanWeb.ImportLive.RunMessagesTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.Run
  alias KanbanWeb.ImportLive.RunMessages

  @codes ~w(staging_limit unauthorized forbidden invalid_query connection_missing not_allowed
            rate_limited workspace_archived import_failed)

  test "status_label/1 names every status a run can have, each differently" do
    labels = Enum.map(Run.statuses(), &RunMessages.status_label/1)

    assert Enum.uniq(labels) == labels
    assert RunMessages.status_label(:undone) == "Undone"
  end

  test "error_message/1 says why for each code, and something for an unknown one" do
    messages = Enum.map(@codes, &RunMessages.error_message/1)
    unknown = RunMessages.error_message("something_else")

    assert Enum.uniq(messages) == messages
    refute unknown in messages
    assert RunMessages.error_message(nil) == unknown

    assert RunMessages.error_message("token_missing") ==
             RunMessages.error_message("unauthorized")
  end

  test "a run is cancelled before Import and undone after it" do
    allowed = fn check -> Enum.filter(Run.statuses(), &check.(%{status: &1})) end

    cancellable = allowed.(&RunMessages.cancellable?/1)

    assert Enum.sort(cancellable) == [:draft, :fetched, :fetching]
    assert allowed.(&RunMessages.undoable?/1) == [:imported]
  end

  test "the two refusals of a dialog left behind differ" do
    assert RunMessages.undo_too_late() == "This import can no longer be undone."
    assert RunMessages.leave_too_late() == "This rewrite can no longer be left in Jira."
  end
end
