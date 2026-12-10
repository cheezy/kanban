defmodule Kanban.Targets.ForecastEstimates do
  @moduledoc """
  The stored-forecast source of the target and program estimate (W2982).

  The estimate is the stored Monte Carlo forecast's 50th-percentile date
  (`p50_date`) from `Kanban.Forecasts`. The median lead-time projection
  `Kanban.Targets.Progress` computes from the bounded 90-day sample is only the
  fallback for a subject with no stored row, a row with no p50 date, or a stale
  row. The p85 and p95 dates are still computed and stored, but they do not
  drive the estimate.

  ## Stale rows

  Rows are computed on UTC days and refreshed at least hourly, so staleness is
  judged on `now`'s UTC date, never the viewer's own date: a viewer ahead of
  UTC would otherwise drop a row computed earlier the same UTC day. A p50 date
  before yesterday (UTC) is stale (its row missed a whole day of recomputes)
  and falls back. A p50 date of yesterday (UTC) is the last row before the next
  recompute; it is kept and read as today (UTC), because open work cannot
  finish in the past and that is the earliest date the recompute can store.
  Falling back for that hour instead would let the first sweep after midnight
  notify a lead-time slip that the recompute an hour later takes back.

  A `"beyond_horizon"` row whose p50 fell past the simulation horizon stores a
  `nil` p50 date, so it shows the lead-time estimate too, never an empty
  estimate (user decision 2026-12-02). A `"beyond_horizon"` row where only the
  p85 or p95 fell past the horizon still has its p50 date, and that date is the
  estimate.

  ## One value for the badge and the date

  The stored date returned here replaces the lead-time estimate before
  `Kanban.Targets.Status.derive/4` runs, so the at-risk badge and the displayed
  `:estimated_completion_date` are the same value (D123), exactly as they are
  for a lead-time estimate.

  ## Queries and scope

  `for_targets/2` and `for_programs/2` each issue at most one query for a whole
  batch, and none when nothing in the batch is estimable. The ids come from
  subjects the caller's scope already let it see, plus, in a batch with
  dependencies, predecessors read unscoped whose dates only pace a dependent's
  estimate and are never shown (W3161). The stored rows are
  whole-subject dates with no task, goal or board detail, so every viewer who
  can see a target or program and has remaining work in view gets the same
  forecast date without any further access rule. A viewer whose visible goals
  have nothing remaining reads that subject as having no estimate, exactly as
  with the lead-time estimate: `stored/3` never looks it up.
  """

  alias Kanban.Forecasts
  alias Kanban.Targets.Progress

  @typedoc "Stored estimate dates keyed by target or program id."
  @type estimates :: %{pos_integer() => Date.t()}

  @doc """
  The stored p50 dates of the estimable targets in `paced` that are not stale,
  in one query.
  """
  @spec for_targets([Progress.paced()], DateTime.t()) :: estimates()
  def for_targets(paced, now), do: stored(paced, now, &Forecasts.list_target_forecasts/1)

  @doc """
  The stored p50 dates of the estimable programs in `paced` that are not stale,
  in one query.
  """
  @spec for_programs([Progress.paced()], DateTime.t()) :: estimates()
  def for_programs(paced, now), do: stored(paced, now, &Forecasts.list_program_forecasts/1)

  @doc """
  The stored p50 dates of the subjects in `paced` that still have work to
  pace, read through `list_rows` (one call, given the distinct ids) and keyed by
  subject id.

  A subject with nothing remaining is not looked up, so it keeps its `nil`
  estimate. A subject with no row, a row whose
  `p50_date` is `nil`, or a row whose `p50_date` is before yesterday on `now`'s
  UTC date is absent from the result, which is what sends it to the lead-time
  fallback. A `p50_date` of yesterday (UTC) is returned as today (UTC); see
  "Stale rows" above. An empty id list never calls `list_rows`.
  """
  @spec stored(
          [Progress.paced()],
          DateTime.t(),
          ([pos_integer()] -> %{pos_integer() => map()})
        ) :: estimates()
  def stored(paced, %DateTime{} = now, list_rows) when is_function(list_rows, 1) do
    paced
    |> Enum.flat_map(fn
      {_subject, _progress, _goals, nil} -> []
      {subject, _progress, _goals, _remaining} -> [subject.id]
    end)
    |> Enum.uniq()
    |> fetch(list_rows, utc_today(now))
  end

  @doc """
  The tuples in `paced` with no stored estimate — the ones whose estimate still
  comes from the lead-time sample. With no stored estimates, `paced` is
  returned unchanged, so the lead-time sample query covers every subject.
  """
  @spec unresolved([Progress.paced()], estimates()) :: [Progress.paced()]
  def unresolved(paced, estimates) when map_size(estimates) == 0, do: paced

  def unresolved(paced, estimates) do
    Enum.reject(paced, fn {subject, _progress, _goals, _remaining} ->
      Map.has_key?(estimates, subject.id)
    end)
  end

  defp fetch([], _list_rows, _today), do: %{}

  defp fetch(ids, list_rows, today) do
    yesterday = Date.add(today, -1)

    for {id, %{p50_date: %Date{} = date}} <- list_rows.(ids),
        Date.compare(date, yesterday) != :lt,
        into: %{},
        do: {id, Enum.max([date, today], Date)}
  end

  defp utc_today(now), do: now |> DateTime.shift_zone!("Etc/UTC") |> DateTime.to_date()
end
