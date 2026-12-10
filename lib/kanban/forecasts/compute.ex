defmodule Kanban.Forecasts.Compute do
  @moduledoc """
  The pure half of `Kanban.Forecasts`: the sample window, summing the rollup's
  per-board daily counts, the simulation seed, and turning a
  `Kanban.Targets.MonteCarlo` result into the attributes of a stored forecast
  row, plus the validation both forecast schemas share.

  No database access and no clock reads: `now` is always injected.

  ## Outcomes

  Every stored row says why its dates are what they are:

    * `"forecast"` — every percentile has a date.
    * `"beyond_horizon"` — at least one percentile fell beyond the simulation
      horizon; its date is `nil`, any percentile inside it keeps its date.
    * `"nothing_remaining"` — every member goal is complete, or no child task
      is left (the `Kanban.Targets.Progress.pace/1` gate); all dates `nil`.
    * `"no_throughput"` — work remains but the sample window holds no
      completed task on any of the boards; all dates `nil`.
  """

  import Ecto.Changeset

  alias Kanban.Targets.MonteCarlo

  @sample_days 90
  @outcomes ~w(forecast nothing_remaining no_throughput beyond_horizon)
  @fields [
    :p50_date,
    :p85_date,
    :p95_date,
    :remaining,
    :sample_days,
    :trials,
    :outcome,
    :computed_at
  ]
  @required_fields [:remaining, :sample_days, :outcome, :computed_at]

  @typedoc "The stored outcome of a forecast."
  @type outcome :: String.t()

  @doc "The number of complete UTC days the throughput sample covers."
  @spec sample_days() :: pos_integer()
  def sample_days, do: @sample_days

  @doc "Every outcome a stored forecast can carry."
  @spec outcomes() :: [outcome()]
  def outcomes, do: @outcomes

  @doc "The forecast fields both schemas cast, without the parent id."
  @spec fields() :: [atom()]
  def fields, do: @fields

  @doc "The forecast fields both schemas require, without the parent id."
  @spec required_fields() :: [atom()]
  def required_fields, do: @required_fields

  @doc """
  The validation both forecast schemas share: a known outcome and
  non-negative counts.
  """
  @spec validate_forecast(Ecto.Changeset.t()) :: Ecto.Changeset.t()
  def validate_forecast(changeset) do
    changeset
    |> validate_inclusion(:outcome, @outcomes)
    |> validate_number(:remaining, greater_than_or_equal_to: 0)
    |> validate_number(:sample_days, greater_than_or_equal_to: 0)
    |> validate_number(:trials, greater_than: 0)
    |> check_constraint(:outcome, name: :outcome_must_be_known)
  end

  @doc """
  The sample window `{from, to}`: the #{@sample_days} complete UTC days ending
  yesterday. Today's partial day is excluded. `now` is shifted to UTC first,
  because the rollup's days are UTC days.
  """
  @spec window(DateTime.t()) :: {Date.t(), Date.t()}
  def window(%DateTime{} = now) do
    today = utc_today(now)

    {Date.add(today, -@sample_days), Date.add(today, -1)}
  end

  @doc """
  Sums `Kanban.Metrics.Throughput.daily_counts_by_board/3` output across
  boards, day by day: element `n` is the total completed on day `n` of the
  window over every board. Never concatenates the lists, which would sample
  one board's day at a time and understate a multi-board throughput.
  """
  @spec sum_daily(%{pos_integer() => [non_neg_integer()]}) :: [non_neg_integer()]
  def sum_daily(counts_by_board) when map_size(counts_by_board) == 0, do: []

  def sum_daily(counts_by_board) do
    counts_by_board
    |> Map.values()
    |> Enum.zip_with(&Enum.sum/1)
  end

  @doc """
  The simulation seed for `kind` (`:target` or `:program`) and `id` on `now`'s
  UTC day, so repeated recomputes in one day give the same forecast. Not a
  secret, and never to be used for anything security-relevant.
  """
  @spec seed(:target | :program, pos_integer(), DateTime.t()) :: non_neg_integer()
  def seed(kind, id, %DateTime{} = now) when kind in [:target, :program] do
    :erlang.phash2({kind, id, Date.to_iso8601(utc_today(now))})
  end

  @doc """
  The stored attributes for one forecast. `remaining` is the paced remaining
  count, `nil` when there is nothing to forecast; `daily` the summed window
  sample.
  """
  @spec attrs(pos_integer() | nil, [non_neg_integer()], DateTime.t(), term()) :: map()
  def attrs(nil, _daily, now, _seed) do
    now |> base(0) |> Map.merge(empty("nothing_remaining"))
  end

  def attrs(remaining, daily, now, seed) when is_integer(remaining) and remaining > 0 do
    daily
    |> MonteCarlo.forecast(remaining, now, seed: seed)
    |> from_forecast()
    |> Map.merge(base(now, remaining))
  end

  @doc """
  Like `attrs/4`, but each trial starts on its entry of `start_days`, the
  per-trial latest finish of the target's predecessors from
  `Kanban.Forecasts.Chain`. `nil` start days (no predecessor) give exactly
  `attrs/4`, and nothing remaining is `"nothing_remaining"` whatever the
  starts.
  """
  @spec attrs(
          pos_integer() | nil,
          [non_neg_integer()],
          DateTime.t(),
          term(),
          [MonteCarlo.start_day()] | nil
        ) :: map()
  def attrs(remaining, daily, now, seed, nil), do: attrs(remaining, daily, now, seed)
  def attrs(nil, daily, now, seed, _start_days), do: attrs(nil, daily, now, seed)

  def attrs(remaining, daily, now, seed, start_days)
      when is_integer(remaining) and remaining > 0 and is_list(start_days) do
    daily
    |> MonteCarlo.forecast_from_start_days(remaining, now, start_days, seed: seed)
    |> from_forecast()
    |> Map.merge(base(now, remaining))
  end

  @doc """
  A program's stored attributes on its critical path: each trial finishes on
  the later of the pooled finish (`daily` and `remaining`, with `seed`) and
  `chain_finish_days`, the per-trial latest chained finish of the members
  that wait on an incomplete predecessor (`Kanban.Forecasts.ProgramChain`).
  `nil` chain finish days (no member waits) give exactly `attrs/4`, as do
  nothing remaining and a pool with no throughput.
  """
  @spec program_attrs(
          pos_integer() | nil,
          [non_neg_integer()],
          DateTime.t(),
          term(),
          [MonteCarlo.finish_day()] | nil
        ) :: map()
  def program_attrs(remaining, daily, now, seed, nil), do: attrs(remaining, daily, now, seed)
  def program_attrs(nil, daily, now, seed, _chain), do: attrs(nil, daily, now, seed)

  def program_attrs(remaining, daily, now, seed, chain_finish_days)
      when is_integer(remaining) and remaining > 0 and is_list(chain_finish_days) do
    case MonteCarlo.finish_days(daily, remaining, seed: seed) do
      nil -> attrs(remaining, daily, now, seed)
      pooled -> critical_path_attrs(pooled, chain_finish_days, remaining, now)
    end
  end

  # Erlang term order puts atoms after numbers, so max picks :beyond.
  defp critical_path_attrs(pooled, chain_finish_days, remaining, now) do
    [pooled, chain_finish_days]
    |> Enum.zip_with(&Enum.max/1)
    |> MonteCarlo.forecast_from_finish_days(now, [])
    |> from_forecast()
    |> Map.merge(base(now, remaining))
  end

  defp from_forecast(nil), do: empty("no_throughput")

  defp from_forecast(%{} = forecast) do
    %{
      p50_date: forecast.p50,
      p85_date: forecast.p85,
      p95_date: forecast.p95,
      trials: forecast.trials,
      outcome: outcome(forecast.beyond_horizon)
    }
  end

  defp outcome([]), do: "forecast"
  defp outcome([_ | _]), do: "beyond_horizon"

  defp empty(outcome),
    do: %{p50_date: nil, p85_date: nil, p95_date: nil, trials: nil, outcome: outcome}

  defp base(now, remaining),
    do: %{remaining: remaining, sample_days: @sample_days, computed_at: now}

  defp utc_today(now), do: now |> DateTime.shift_zone!("Etc/UTC") |> DateTime.to_date()
end
