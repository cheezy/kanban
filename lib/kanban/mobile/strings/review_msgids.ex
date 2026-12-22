defmodule Kanban.Mobile.Strings.ReviewMsgids do
  @moduledoc """
  Lists the `mobile` strings of the Review tab, its review screen and the
  flagged-file screen, for `Kanban.Mobile.Strings.Msgids`. It is split out so
  each list stays under the project's module size (W2802). Add a string here,
  in the list for its screen, then run `MIX_ENV=test mix gettext.extract
  --merge` and translate it in every locale.
  """
  use Gettext, backend: KanbanWeb.Gettext

  @doc """
  The English text of the Review tab's strings: its queue, the review screen
  and the flagged-file screen, in that order.
  """
  @spec msgids() :: [String.t() | {String.t(), String.t()}]
  def msgids do
    Enum.concat([
      review_queue_msgids(),
      review_queue_row_msgids(),
      review_section_msgids(),
      review_check_msgids(),
      review_file_msgids(),
      review_state_msgids(),
      review_approve_msgids(),
      review_changes_msgids(),
      diff_screen_msgids(),
      diff_label_msgids(),
      review_workspace_msgids()
    ])
  end

  # The Review tab's queue: its states, the size of each change and the label
  # on a change too large to approve on a phone (W2795).
  defp review_queue_msgids do
    [
      dpgettext_noop("mobile", "review_queue_loading", "Loading the review queue"),
      dpgettext_noop("mobile", "review_queue_empty", "No reviews are waiting for you."),
      dpgettext_noop("mobile", "review_queue_large", "Large change"),
      dpgettext_noop("mobile", "review_queue_too_large_phone", "Too large to approve on a phone"),
      dpngettext_noop("mobile", "review_queue_files", "%{count} file", "%{count} files")
    ]
  end

  # The queue's verdict pills: the testing section's pill name on the phone card
  # (AndroidReviewQueue), and on the tablet row (AndroidTabletReview) the
  # sections' short names, the one pill of a review that passed them all, its
  # reading, the note on a large change and the reading of a long wait.
  defp review_queue_row_msgids do
    [
      dpgettext_noop("mobile", "verdict_section_pill_testing_strategy", "Tests"),
      dpgettext_noop("mobile", "verdict_section_short_acceptance_criteria", "Acc"),
      dpgettext_noop("mobile", "verdict_section_short_testing_strategy", "Tst"),
      dpgettext_noop("mobile", "verdict_section_short_patterns", "Pat"),
      dpgettext_noop("mobile", "verdict_section_short_security_considerations", "Sec"),
      dpgettext_noop("mobile", "verdict_section_short_pitfalls", "Pit"),
      dpngettext_noop("mobile", "review_queue_all_passed", "All %{count}", "All %{count}"),
      dpngettext_noop(
        "mobile",
        "review_queue_all_passed_reading",
        "%{count} section passed",
        "All %{count} sections passed"
      ),
      dpgettext_noop("mobile", "review_queue_approve_here", "Approve here, not on a phone"),
      dpgettext_noop("mobile", "decision_age_long", "%{age}, a long wait")
    ]
  end

  # The review screen's header, its summary and its verdicts, in the order of
  # design section 6.4 (W2796).
  defp review_section_msgids do
    [
      dpgettext_noop("mobile", "review_loading", "Loading the review"),
      dpgettext_noop("mobile", "review_holds_up", "holds up %{identifiers}"),
      dpgettext_noop("mobile", "review_parts", "%{first} · %{second}"),
      dpgettext_noop("mobile", "review_summary", "What the agent says it did"),
      dpgettext_noop("mobile", "review_verdicts", "Reviewer verdicts"),
      dpngettext_noop(
        "mobile",
        "review_passed",
        "%{passed} of %{count} passed",
        "%{passed} of %{count} passed"
      ),
      dpgettext_noop("mobile", "review_criteria_count", "%{met}/%{count}"),
      dpgettext_noop("mobile", "review_tile_label", "%{section} %{criteria}"),
      dpngettext_noop(
        "mobile",
        "review_criteria_met",
        "%{met} of %{count} criterion met",
        "%{met} of %{count} criteria met"
      ),
      dpgettext_noop("mobile", "review_checks", "Tests and checks")
    ]
  end

  # "Tests and checks": the pitfalls pill's verdict and each check's result,
  # split from the sections for credo's ABC size (W2796).
  defp review_check_msgids do
    [
      dpgettext_noop("mobile", "review_verdict_passed", "Passed"),
      dpgettext_noop("mobile", "review_verdict_failed", "Failed"),
      dpgettext_noop("mobile", "review_verdict_not_assessed", "Not assessed"),
      dpgettext_noop("mobile", "review_project_checks", "Project checks"),
      dpgettext_noop("mobile", "review_all_passed", "All passed"),
      dpngettext_noop("mobile", "review_not_met", "%{count} not met", "%{count} not met"),
      dpgettext_noop("mobile", "review_security", "Security review"),
      dpgettext_noop("mobile", "review_no_findings", "No findings"),
      dpngettext_noop("mobile", "review_findings", "%{count} finding", "%{count} findings"),
      dpngettext_noop(
        "mobile",
        "review_findings_critical",
        "%{count} critical",
        "%{count} critical"
      ),
      dpngettext_noop(
        "mobile",
        "review_findings_important",
        "%{count} important",
        "%{count} important"
      ),
      dpngettext_noop("mobile", "review_findings_minor", "%{count} minor", "%{count} minor"),
      dpgettext_noop("mobile", "review_exploratory", "Exploratory testing"),
      dpgettext_noop("mobile", "review_see_notes_on_web", "See notes on the web")
    ]
  end

  # The changed files and what VoiceOver reads for each (W2796).
  defp review_file_msgids do
    [
      dpngettext_noop("mobile", "review_files", "Files · %{count}", "Files · %{count}"),
      dpgettext_noop("mobile", "review_flagged_first", "Flagged first"),
      dpgettext_noop("mobile", "review_flagged", "flagged"),
      dpgettext_noop("mobile", "review_file_in", "%{name} in %{folder}"),
      dpngettext_noop(
        "mobile",
        "review_lines_added",
        "%{count} line added",
        "%{count} lines added"
      ),
      dpngettext_noop(
        "mobile",
        "review_lines_removed",
        "%{count} line removed",
        "%{count} lines removed"
      )
    ]
  end

  # The review screen's bottom bar, and what the screen says when it cannot
  # be decided here: a large
  # change, a review decided or resubmitted since it loaded (an HTTP 409), or
  # one that no longer waits on the person (W2796).
  defp review_state_msgids do
    [
      dpgettext_noop("mobile", "review_request_changes", "Request changes"),
      dpgettext_noop("mobile", "review_approve", "Approve"),
      dpgettext_noop("mobile", "review_approve_elsewhere", "Approve on tablet or web"),
      dpgettext_noop(
        "mobile",
        "review_large_hint",
        "Approve it on a tablet or on the web. You can still request changes here."
      ),
      # The large-change notice's counts and the web button's hint (W2801).
      dpgettext_noop("mobile", "review_large_size", "%{files} and %{lines}"),
      dpngettext_noop(
        "mobile",
        "review_large_lines",
        "%{count} changed line",
        "%{count} changed lines"
      ),
      dpgettext_noop("mobile", "review_approve_elsewhere_hint", "Opens this review on the web"),
      dpgettext_noop("mobile", "review_unavailable", "This review is no longer waiting for you."),
      dpgettext_noop("mobile", "review_already_decided", "Already decided"),
      dpgettext_noop("mobile", "review_decided_approved", "%{name} approved this."),
      dpgettext_noop("mobile", "review_decided_changes", "%{name} requested changes."),
      dpgettext_noop("mobile", "review_decided_other", "%{name} decided this review."),
      dpgettext_noop("mobile", "review_decided_someone", "Someone else decided this review."),
      dpgettext_noop("mobile", "review_resubmitted", "Resubmitted"),
      dpgettext_noop(
        "mobile",
        "review_resubmitted_hint",
        "The agent sent a new version. Reload to review it."
      ),
      dpgettext_noop("mobile", "review_reload", "Reload")
    ]
  end

  # Approving a review: Face ID's reason, the Approved state with Next, and
  # what the screen says when the server refuses the signed approval (W2799).
  defp review_approve_msgids do
    [
      dpgettext_noop("mobile", "review_approve_reason", "Approve %{identifier}"),
      dpgettext_noop("mobile", "review_approved", "Approved."),
      dpgettext_noop(
        "mobile",
        "review_approved_can_start",
        "Approved. %{identifiers} can start."
      ),
      dpgettext_noop("mobile", "review_next", "Next"),
      dpgettext_noop(
        "mobile",
        "review_approve_expired",
        "The approval took too long to reach Stride. Approve again."
      ),
      dpgettext_noop(
        "mobile",
        "review_approve_refused",
        "Stride did not accept this device's approval. Sign out and sign in again to approve."
      ),
      # The Android app's approval prompt and what it says when an approval
      # could not go through (W2842).
      dpngettext_noop(
        "mobile",
        "review_approve_prompt_description",
        "Moves it to Done and lets %{count} waiting task start.",
        "Moves it to Done and lets %{count} waiting tasks start."
      ),
      dpgettext_noop("mobile", "review_approve_prompt_done", "Moves it to Done."),
      dpgettext_noop("mobile", "review_approve_cancel", "Cancel"),
      dpgettext_noop(
        "mobile",
        "review_approve_rate_limited",
        "Too many approvals at once. Wait a moment, then approve again."
      ),
      dpgettext_noop(
        "mobile",
        "review_approve_locked_out",
        "Too many attempts. Unlock this device, then approve again."
      )
    ]
  end

  # Requesting changes: the sheet's field, dictation hint, chips and
  # footnote, the Changes requested toast, and why a request did not go
  # through (W2800).
  defp review_changes_msgids do
    [
      dpgettext_noop("mobile", "review_changes_field", "What needs to change"),
      dpgettext_noop(
        "mobile",
        "review_changes_dictate",
        "Dictate with the keyboard's microphone"
      ),
      dpgettext_noop("mobile", "review_changes_add_finding", "Add the %{section} finding"),
      dpgettext_noop(
        "mobile",
        "review_changes_sent",
        "Changes requested. %{identifier} is waiting for %{agent} to pick up the changes."
      ),
      dpgettext_noop(
        "mobile",
        "review_changes_sent_no_agent",
        "Changes requested. %{identifier} is waiting for the agent to pick up the changes."
      ),
      dpgettext_noop(
        "mobile",
        "review_changes_footnote",
        "%{agent} gets this note. The task stays in Review until the changes are picked up."
      ),
      dpgettext_noop(
        "mobile",
        "review_changes_footnote_no_agent",
        "The agent gets this note. The task stays in Review until the changes are picked up."
      ),
      dpgettext_noop(
        "mobile",
        "review_changes_too_long",
        "A note can be up to 10,000 characters."
      ),
      dpgettext_noop(
        "mobile",
        "review_changes_refused",
        "Stride did not accept this note. Remove any unusual characters and send it again."
      )
    ]
  end

  # The flagged-file screen: its header, footer and buttons, and what it says
  # of a capped, empty or removed diff (W2797).
  defp diff_screen_msgids do
    [
      dpgettext_noop("mobile", "diff_position", "%{position} of %{count}"),
      dpgettext_noop("mobile", "diff_region", "Diff of %{name}"),
      dpgettext_noop("mobile", "diff_back_to_verdicts", "Back to verdicts"),
      dpgettext_noop("mobile", "diff_next_file", "Next file"),
      dpgettext_noop("mobile", "diff_previous_file", "Previous file"),
      dpgettext_noop(
        "mobile",
        "diff_footer",
        "Highlighted on the server. Long lines wrap. Notes on a single line come later; for now, put them in Request changes."
      ),
      dpgettext_noop("mobile", "diff_capped", "Only the first 500 lines of this diff are shown."),
      dpgettext_noop("mobile", "diff_empty", "No diff to show. It may be a binary file."),
      dpgettext_noop("mobile", "diff_file_gone", "This file is no longer in the review."),
      dpgettext_noop("mobile", "diff_loading", "Loading the file")
    ]
  end

  # The file's language and who wrote each inline note (W2797).
  defp diff_label_msgids do
    [
      dpgettext_noop("mobile", "diff_language_elixir", "Elixir"),
      dpgettext_noop("mobile", "diff_language_heex", "HEEx"),
      dpgettext_noop("mobile", "diff_language_erlang", "Erlang"),
      dpgettext_noop("mobile", "diff_language_plain", "Plain text"),
      dpgettext_noop("mobile", "diff_note_testing", "Testing reviewer"),
      dpgettext_noop("mobile", "diff_note_patterns", "Patterns reviewer"),
      dpgettext_noop("mobile", "diff_note_pitfalls", "Pitfalls reviewer"),
      dpgettext_noop("mobile", "diff_note_security", "Security reviewer"),
      dpgettext_noop("mobile", "diff_note_reviewer", "Reviewer"),
      dpgettext_noop("mobile", "diff_note", "%{reviewer}: %{note}")
    ]
  end

  # The tablets' review workspace: its empty detail, each acceptance
  # criterion's status and the note under Approve (W2817).
  defp review_workspace_msgids do
    [
      dpgettext_noop(
        "mobile",
        "review_workspace_pick",
        "Pick a review to see its spec beside its diff."
      ),
      dpgettext_noop("mobile", "review_criterion_met", "Met"),
      dpgettext_noop("mobile", "review_criterion_not_met", "Not met"),
      dpgettext_noop(
        "mobile",
        "review_approve_biometric",
        "Approve still asks for Face ID or Touch ID."
      ),
      # Android's own wording; the iOS app shows the one above (W2860).
      dpgettext_noop(
        "mobile",
        "review_approve_biometric_android",
        "Approve still asks for a fingerprint or face check"
      ),
      dpgettext_noop("mobile", "review_shortcut_next", "Next review"),
      dpgettext_noop("mobile", "review_shortcut_previous", "Previous review"),
      dpgettext_noop("mobile", "review_shortcut_next_previous", "Next and previous review"),
      # The Android workspace's footer, in the board's own words (W2861).
      dpgettext_noop("mobile", "review_footer_next_previous", "next and previous task"),
      dpgettext_noop("mobile", "review_footer_next_file", "next file"),
      dpgettext_noop("mobile", "review_footer_approve", "approve"),
      dpgettext_noop("mobile", "review_footer_request_changes", "request changes")
    ]
  end
end
