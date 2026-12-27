defmodule Kanban.Imports.RewriteEvents do
  @moduledoc """
  The telemetry of a Jira import rewrite
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 21.1), declared in
  `Kanban.Telemetry.Catalog.ImportEvents`:

    * `[:kanban, :import, :rewrite_drafted]` (`drafted/2`), once for each
      draft an agent submits, with `outcome` `:accepted` or `:refused`;
    * `[:kanban, :import, :rewrite_decided]` (`decided/3`), once for each
      decision a person makes on a rewrite, with `outcome` `:signed_off`,
      `:sent_back`, `:discarded` or `:left_in_jira`.

  Both carry the `source` (`:jira_cloud`), the `run_id`, the `rewrite_id`
  and the `outcome`, and counts as measurements: never a Jira key, a title,
  a note, a reason or any draft text. Each emit is passed to
  `Kanban.Telemetry.AfterCommit.defer/2`, so inside a transaction wrapped in
  `Kanban.Telemetry.AfterCommit.after_commit/1` it waits for the commit and
  a rolled-back change emits nothing.

  The design's `attempt` measurement of a draft is not sent: nothing stored
  counts a rewrite's drafts, because a redraft replaces the draft and its
  coverage.
  """

  alias Kanban.Imports.Review.View
  alias Kanban.Imports.Rewrite
  alias Kanban.Telemetry.AfterCommit

  @source :jira_cloud

  @doc """
  Emits `[:kanban, :import, :rewrite_drafted]` for a draft of `rewrite`,
  given what `Kanban.Imports.RewriteDrafts.submit/3` returned: `:accepted`
  with the draft's counts from its coverage report, or `:refused` with every
  count but `count` at 0. Returns `:ok`.
  """
  @spec drafted(Rewrite.t(), {:ok, map()} | {:error, term()}) :: :ok
  def drafted(%Rewrite{} = rewrite, {:ok, %{report: report, task_count: tasks}}) do
    emit_drafted(rewrite, :accepted, %{
      count: 1,
      tasks: tasks,
      issues: issue_count(report),
      uncovered: length(report.uncovered.keys) + length(report.uncovered.ids),
      warnings: length(report.warnings)
    })
  end

  def drafted(%Rewrite{} = rewrite, {:error, _reason}) do
    emit_drafted(rewrite, :refused, %{count: 1, tasks: 0, issues: 0, uncovered: 0, warnings: 0})
  end

  @doc """
  Emits `[:kanban, :import, :rewrite_decided]` for the decision `outcome`
  on `rewrite`, the row as it was before the decision moved it (with its
  draft and coverage loaded). Measures the draft's tasks, the keys and
  source ids the person marked dropped, the tasks they left out and, when
  the rewrite was drafted, the hours from `drafted_at` to `now`. Returns
  `:ok`.
  """
  @spec decided(
          Rewrite.t(),
          :signed_off | :sent_back | :discarded | :left_in_jira,
          DateTime.t()
        ) :: :ok
  def decided(%Rewrite{} = rewrite, outcome, now \\ DateTime.utc_now())
      when outcome in [:signed_off, :sent_back, :discarded, :left_in_jira] do
    review = View.review(rewrite.coverage)

    measurements =
      %{
        count: 1,
        tasks: draft_task_count(rewrite.draft),
        dropped: length(review["dropped"]),
        left_out: length(review["left_out"])
      }
      |> put_hours_since_draft(rewrite.drafted_at, now)

    metadata = metadata(rewrite, outcome)

    AfterCommit.defer(fn ->
      Kanban.Telemetry.emit([:kanban, :import, :rewrite_decided], measurements, metadata)
    end)
  end

  defp emit_drafted(rewrite, outcome, measurements) do
    metadata = metadata(rewrite, outcome)

    AfterCommit.defer(fn ->
      Kanban.Telemetry.emit([:kanban, :import, :rewrite_drafted], measurements, metadata)
    end)
  end

  defp metadata(%Rewrite{id: id, run_id: run_id}, outcome),
    do: %{source: @source, run_id: run_id, rewrite_id: id, outcome: outcome}

  # Every Jira key the report names: covered, uncovered, held out or dropped.
  defp issue_count(report) do
    (Enum.map(report.covered, & &1.key) ++
       report.uncovered.keys ++
       Enum.map(report.uncovered.ids, & &1.key) ++
       report.held_out ++ Enum.map(report.dropped, & &1.key))
    |> Enum.uniq()
    |> length()
  end

  defp draft_task_count(%{"tasks" => tasks}) when is_list(tasks), do: length(tasks)
  defp draft_task_count(_draft), do: 0

  defp put_hours_since_draft(measurements, %DateTime{} = drafted_at, %DateTime{} = now) do
    hours = DateTime.diff(now, drafted_at, :second) |> max(0) |> Kernel./(3600) |> Float.round(2)
    Map.put(measurements, :hours_since_draft, hours)
  end

  defp put_hours_since_draft(measurements, _drafted_at, _now), do: measurements
end
