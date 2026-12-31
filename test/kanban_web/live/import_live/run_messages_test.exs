defmodule KanbanWeb.ImportLive.RunMessagesTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.Run
  alias KanbanWeb.ImportLive.RunMessages

  @codes ~w(staging_limit unauthorized forbidden invalid_query connection_missing not_allowed
            rate_limited workspace_archived import_failed archive_failed)

  test "status_label/1 names every status a run can have, each differently" do
    labels = Enum.map(Run.statuses(), &RunMessages.status_label/1)

    assert Enum.uniq(labels) == labels
    assert RunMessages.status_label(:undone) == "Undone"
  end

  test "a fetching run that waits for another fetch is queued, and says why" do
    queued = %{status: :fetching, progress: %{"phase" => "queued"}}

    assert RunMessages.state_label(queued) == "Queued"
    assert RunMessages.queued_message(queued) =~ "Only one import at a time fetches from Jira"

    # Any other run is named by its status and waits for nothing.
    for status <- Run.statuses() do
      run = %{status: status, progress: %{"phase" => "issues"}}

      assert RunMessages.state_label(run) == RunMessages.status_label(status)
      assert RunMessages.queued_message(run) == nil
    end
  end

  test "the queued texts are translated in every locale but English" do
    queued = %{status: :fetching, progress: %{"phase" => "queued"}}
    texts = fn -> {RunMessages.state_label(queued), RunMessages.queued_message(queued)} end
    {label, message} = texts.()

    for locale <- Gettext.known_locales(KanbanWeb.Gettext) -- ["en"] do
      {translated, why} = Gettext.with_locale(KanbanWeb.Gettext, locale, texts)
      assert translated != label
      assert why != message
    end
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

  test "undo_refusal/1 says when and why, for an imported run only" do
    refusal = %{"reason" => "legal_hold", "at" => "2026-12-31T10:05:00Z"}
    run = %{status: :imported, progress: %{"undo_refused" => refusal}}

    message = RunMessages.undo_refusal(run)

    assert message =~ KanbanWeb.LocalTime.format(~U[2026-12-31 10:05:00Z], :datetime)
    assert message =~ "under a legal hold"
    assert message =~ "Nothing was cancelled or deleted."
    assert RunMessages.undo_refusal(%{run | status: :undone}) == nil
    assert RunMessages.undo_refusal(%{run | progress: %{}}) == nil
  end

  test "the two refusals of a dialog left behind differ" do
    assert RunMessages.undo_too_late() == "This import can no longer be undone."
    assert RunMessages.leave_too_late() == "This rewrite can no longer be left in Jira."
  end

  test "bundle_kept?/2 is true only for a rebuild that came out as it was" do
    row = fn status, sha256, needed? ->
      %{id: 1, status: status, bundle_sha256: sha256, rebuild_needed: needed?}
    end

    building = [row.(:preparing, "b1", false)]

    assert RunMessages.bundle_kept?(building, [row.(:pending, "b1", true)])
    # Built to the same bytes, built to others, and still being built.
    refute RunMessages.bundle_kept?(building, [row.(:pending, "b1", false)])
    refute RunMessages.bundle_kept?(building, [row.(:pending, "b2", true)])
    refute RunMessages.bundle_kept?(building, building)
    # It was not being built, it is another rewrite, or it had no bundle.
    refute RunMessages.bundle_kept?([row.(:pending, "b1", true)], [row.(:pending, "b1", true)])
    refute RunMessages.bundle_kept?(building, [%{row.(:pending, "b1", true) | id: 2}])
    refute RunMessages.bundle_kept?([row.(:preparing, nil, false)], [row.(:pending, nil, true)])
    refute RunMessages.bundle_kept?([], [row.(:pending, "b1", true)])

    assert RunMessages.bundle_kept() =~ "The bundle could not be built again"
  end

  test "a bundle being built is a wait, and a rewrite that is gone is said to be" do
    assert RunMessages.leave_waits() =~ "Try again when it is ready."
    assert RunMessages.rewrite_gone() =~ "This rewrite no longer exists."
  end
end
