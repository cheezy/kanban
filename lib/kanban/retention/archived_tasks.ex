defmodule Kanban.Retention.ArchivedTasks do
  @moduledoc """
  The archived-task step of `Kanban.Retention.PurgeWorker`
  (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §5.2), which documents
  what it deletes and when.

  `run/3` applies every waiting archived task retention change that has come
  due, then purges each Organization's boards with its own plan
  (`Kanban.Organizations.ArchivedTaskCutoffs`) and the boards outside every
  Organization with the site setting. Each Organization is its own step.

  A task on a board under an active legal hold is never deleted. For each
  Organization the step counts, after its deletes, the archived tasks past
  the cutoff it kept because a hold covers their board (`held_count`). When
  a hold placed during the run makes the database refuse a batch (`KLH01`,
  §7.2), that Organization's step ends for the night with what it already
  deleted, a warning is logged, and the other Organizations continue; the
  stop is not a failed step, since the hold did what it is for.

  The deletes run in batches, each its own statement, so a step that fails
  part way has already removed rows. Those rows are still counted: the
  Organization is named in `failed_steps` and its count covers what the
  earlier batches removed.
  """

  alias Kanban.Archives
  alias Kanban.Organizations.ArchivedTaskCutoffs
  alias Kanban.Organizations.ArchivedTaskRetention
  alias Kanban.Retention.Step

  require Logger

  @seconds_per_day 24 * 60 * 60

  @typedoc "Per Organization id: `{tasks_removed, tasks_kept_by_holds}`."
  @type by_organization :: %{pos_integer() => {non_neg_integer(), non_neg_integer()}}

  @doc """
  Runs the step at `now` with the site setting `site_days` (`nil` when
  unset) and returns `{{total, by_organization}, failed_steps}`. `total` is
  `nil` when no board had a period. Emits one
  `[:kanban, :retention, :archived_tasks_purged]` event while any board had
  one.
  """
  @spec run(pos_integer() | nil, DateTime.t(), pos_integer()) ::
          {{non_neg_integer() | nil, by_organization()}, [String.t()]}
  def run(site_days, now, batch_size) do
    # Before any delete, so a change that comes due tonight applies tonight.
    apply_failures = apply_due_changes(now)

    {organization_counts, organization_failures, organization_period} =
      purge_organization_boards(site_days, now, batch_size)

    {outside_count, outside_failures} = purge_outside_boards(site_days, now, batch_size)

    {removed, held} = removed_and_held(organization_counts)

    # A failed Organization step still had a period, so the total is 0, not
    # nil; failed_steps names it.
    total = total_removed([outside_count, organization_period | removed])

    emit_archived_tasks_purged(total, held)

    {{total, organization_counts}, apply_failures ++ organization_failures ++ outside_failures}
  end

  @doc """
  The `archived_task_counts` entries of the `retention_purge` event: one per
  Organization that had archived tasks removed or kept by a hold, ordered by
  id.
  """
  @spec counts(by_organization()) :: [map()]
  def counts(by_organization) do
    for {id, {removed, held}} <- Enum.sort(by_organization), removed > 0 or held > 0 do
      %{organization_id: id, archived_count: removed, held_count: held}
    end
  end

  # Each Organization's removed count, and the tasks holds kept in all.
  defp removed_and_held(organization_counts) do
    counts = Map.values(organization_counts)
    {Enum.map(counts, &elem(&1, 0)), counts |> Enum.map(&elem(&1, 1)) |> Enum.sum()}
  end

  # One event per run, with no Organization id, only when a board had a period.
  defp emit_archived_tasks_purged(nil, _held), do: :ok

  defp emit_archived_tasks_purged(total, held) do
    Kanban.Telemetry.emit(
      [:kanban, :retention, :archived_tasks_purged],
      %{count: 1, tasks: total, held: held},
      %{}
    )
  end

  defp apply_due_changes(now) do
    case Step.run(:archived_task_retention_changes, fn ->
           {:ok, ArchivedTaskRetention.list_due(now)}
         end) do
      {:ok, ids} -> Enum.flat_map(ids, &apply_due_change(&1, now))
      :error -> ["archived_task_retention_changes"]
    end
  end

  defp apply_due_change(organization_id, now) do
    step = {:archived_task_retention_change, organization_id}

    case Step.run(step, fn -> ArchivedTaskRetention.apply_due(organization_id, now) end) do
      {:ok, _applied_or_not_due} ->
        []

      failure ->
        Step.log_refused(step, failure)
        ["archived_task_retention_change:#{organization_id}"]
    end
  end

  defp purge_organization_boards(site_days, now, batch_size) do
    case Step.run(:archived_task_plans, fn ->
           {:ok, ArchivedTaskCutoffs.organization_plans(site_days, now)}
         end) do
      {:ok, plans} ->
        {counts, failures} =
          Enum.reduce(plans, {%{}, []}, &purge_organization_plan(&1, &2, batch_size))

        {counts, failures, plans_period(plans)}

      :error ->
        {%{}, ["archived_tasks:organizations"], nil}
    end
  end

  # A failed step keeps what its earlier batches removed, so the count
  # matches the rows that are gone.
  defp purge_organization_plan({id, groups}, {counts, failures}, batch_size) do
    step = {:archived_tasks, id}
    {removed, purged} = purge_organization(step, id, groups, batch_size)
    {held, counted} = held_count(step, groups)

    failures =
      if :error in [purged, counted], do: failures ++ ["archived_tasks:#{id}"], else: failures

    {Map.put(counts, id, {removed, held}), failures}
  end

  defp purge_organization(step, id, groups, batch_size) do
    case Step.run(step, fn -> purge_groups(groups, batch_size) end) do
      {:ok, removed} ->
        {removed, :ok}

      {:legal_hold, removed} ->
        Logger.warning(
          "retention purge stopped organization_id=#{id}: a legal hold covers a board it was deleting"
        )

        {removed, :ok}

      {:failed, removed, error} ->
        Step.log_failure(step, error)
        {removed, :error}

      :error ->
        {0, :error}
    end
  end

  # Counted after the deletes, so it is what the holds keep tonight.
  defp held_count(step, groups) do
    case Step.run(step, fn -> {:ok, ArchivedTaskCutoffs.held_count(groups)} end) do
      {:ok, held} -> {held, :ok}
      :error -> {0, :error}
    end
  end

  # 0 when any Organization board had a period, so total_removed/1 counts it.
  defp plans_period([]), do: nil
  defp plans_period(_plans), do: 0

  defp purge_outside_boards(nil, _now, _batch_size), do: {nil, []}

  # Boards outside every Organization are never held, so a stop cannot happen
  # here; it would keep what was removed all the same.
  defp purge_outside_boards(days, now, batch_size) do
    case Step.run(:archived_tasks, fn ->
           purge_groups(
             [{cutoff(now, days), ArchivedTaskCutoffs.outside_board_ids()}],
             batch_size
           )
         end) do
      {:failed, removed, error} ->
        Step.log_failure(:archived_tasks, error)
        {removed, ["archived_tasks"]}

      # The site setting is a period, so a failure counts 0, not nil.
      :error ->
        {0, ["archived_tasks"]}

      {_ok_or_stopped, removed} ->
        {removed, []}
    end
  end

  # Stops at the first group a hold refuses or a batch fails on, keeping what
  # was removed.
  defp purge_groups(groups, batch_size) do
    Enum.reduce_while(groups, {:ok, 0}, fn {cutoff, board_ids}, {:ok, total} ->
      cutoff |> Archives.purge_archived_before(batch_size, board_ids) |> add_group(total)
    end)
  end

  defp add_group({count, _batches}, total), do: {:cont, {:ok, total + count}}

  defp add_group({:legal_hold, count, _batches}, total),
    do: {:halt, {:legal_hold, total + count}}

  defp add_group({:error, count, _batches, error}, total),
    do: {:halt, {:failed, total + count, error}}

  defp total_removed(counts) do
    case Enum.reject(counts, &is_nil/1) do
      [] -> nil
      removed -> Enum.sum(removed)
    end
  end

  defp cutoff(now, days), do: DateTime.add(now, -days * @seconds_per_day, :second)
end
