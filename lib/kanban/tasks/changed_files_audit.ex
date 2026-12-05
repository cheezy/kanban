defmodule Kanban.Tasks.ChangedFilesAudit do
  @moduledoc """
  Detects — non-blocking — when a review-bound task lands in the Review column
  with its work having changed files but no `changed_files` diff uploaded: the
  "empty `changed_files` in review" gap (goal G321, task D128).

  This is a DETECT-AND-FLAG safety net, not a hard gate. The completion still
  succeeds; the task still enters Review. What this adds is visibility: a
  `[:kanban, :task, :changed_files_missing]` telemetry event plus a structured
  warning, so a review task that arrived with no file diffs is queryable and
  loud instead of silently blind (the reviewer sees every line as UNKNOWN).

  The check is false-positive-free: it fires only when `actual_files_changed`
  is non-empty (the work genuinely changed files) **and** `changed_files` is
  empty (the diff was lost). A legitimate no-op change — both empty — is never
  flagged, and a task that did upload its diff is never flagged.

  Only a task that still waits for a human review decision is expected to
  carry a diff (`expects_diff?/1`). A task that does not need review, a
  decided review and a completed task have no diff on purpose: the server
  discards or clears it (W2985, W2986, W2990), so none of them is ever
  flagged (W2989). Nor is a task on a board whose Organization refuses code
  diffs (W2991, `Kanban.Organizations.CodeDiffPolicy`): the server stores no
  diff there at all.

  The upstream fix for *why* the diff went missing lives in the plugin hook
  (task D127: target the changed_files upload by the `/complete` URL task id).
  This module is the server-side safety net for when it still slips through.
  """

  import Ecto.Query, warn: false

  alias Kanban.Organizations.CodeDiffPolicy
  alias Kanban.Repo
  alias Kanban.Tasks.ChangedFilesRetention
  alias Kanban.Tasks.Task

  require Logger

  @telemetry_event [:kanban, :task, :changed_files_missing]

  @doc """
  Audits a review-bound task for a missing `changed_files` diff.

  Best-effort and non-blocking: emits a telemetry event and a warning when the
  diff is missing, and always returns the task unchanged so it can be dropped
  into the completion pipeline without altering control flow.
  """
  @spec audit_review_bound_task(Task.t(), integer() | nil) :: Task.t()
  def audit_review_bound_task(%Task{} = task, board_id) do
    if diff_missing?(task) and not CodeDiffPolicy.refuses_code_diffs?(board_id) do
      Kanban.Telemetry.emit(
        @telemetry_event,
        %{count: 1},
        %{task_id: task.id, identifier: task.identifier, board_id: board_id}
      )

      Logger.warning(
        "Review-bound task #{task.identifier} (id #{task.id}) reached Review with " <>
          "changed_files empty but actual_files_changed present — the review will show " <>
          "no file diffs. The changed_files upload was likely lost (G321/D128)."
      )
    end

    task
  end

  @doc """
  Whether a task's diff is missing: the task is expected to carry one
  (`expects_diff?/1`), it recorded changed files (`actual_files_changed` is
  non-empty) but it has no `changed_files` diff.

  Returns `false` for a genuine no-op change (both empty), for a task that
  did upload its diff, and for a task whose diff is absent on purpose.
  """
  @spec diff_missing?(Task.t()) :: boolean()
  def diff_missing?(%Task{} = task) do
    expects_diff?(task) and files_changed?(task.actual_files_changed) and
      empty_changed_files?(task.changed_files)
  end

  @doc """
  Whether a task is expected to carry a `changed_files` diff: it needs review,
  has no review decision yet (`review_status` is `nil` or `:pending`) and is
  not `:completed`.

  A task that does not need review (including one whose `needs_review` was
  turned off while it sat in Review), a decided review and a completed task
  hold no diff by policy, so a missing diff there is never a lost upload.
  Uses only the task's own fields, so it never needs the column loaded.
  """
  @spec expects_diff?(Task.t()) :: boolean()
  def expects_diff?(%Task{needs_review: true, review_status: review_status, status: status})
      when review_status in [nil, :pending],
      do: status != :completed

  def expects_diff?(%Task{}), do: false

  @doc """
  Scans every task currently in a Review column (its name matched as
  `Kanban.Columns.named?/2` matches it, case and surrounding whitespace
  ignored) for a missing `changed_files` diff and alerts on each hit.

  Unlike `audit_review_bound_task/2` — which fires only at the instant a task
  transitions into Review — this is a standing sweep over all rows already in
  the Review column, so a gap that slipped through (e.g. D110/D114, where the
  diff upload was lost before the safety net existed) is still surfaced after
  the fact. Each diff-missing task re-emits the same
  `[:kanban, :task, :changed_files_missing]` telemetry event and warning via
  `audit_review_bound_task/2` — no second alerting path.

  Only tasks still awaiting a review decision are scanned
  (`Kanban.Tasks.ChangedFilesRetention.servable_query/0`): a task that does
  not need review, a decided review and a completed task have no diff on
  purpose (W2989). A task on a board whose Organization refuses code diffs is
  skipped, and so is one whose diff that policy deleted before it was turned
  off again (W2991, `CodeDiffPolicy.removed_by_policy?/2`).

  Returns the list of diff-missing review tasks (each with `:column`
  preloaded), so a caller (a Mix task, a scheduled job) can report them.
  """
  @spec scan_missing_diffs() :: [Task.t()]
  def scan_missing_diffs do
    ChangedFilesRetention.servable_query()
    |> where([column: c], c.board_id not in subquery(CodeDiffPolicy.refusing_board_ids_query()))
    |> where([t], t.id not in subquery(CodeDiffPolicy.removed_by_policy_task_ids_query()))
    |> preload([column: c], column: c)
    |> Repo.all()
    |> Enum.filter(&diff_missing?/1)
    |> Enum.map(fn task -> audit_review_bound_task(task, task.column.board_id) end)
  end

  defp files_changed?(actual_files_changed) when is_binary(actual_files_changed),
    do: String.trim(actual_files_changed) != ""

  defp files_changed?(_), do: false

  defp empty_changed_files?(nil), do: true
  defp empty_changed_files?([]), do: true
  defp empty_changed_files?(list) when is_list(list), do: false
  defp empty_changed_files?(_), do: false
end
