defmodule Kanban.Targets.MonteCarlo do
  @moduledoc """
  Pure Monte Carlo throughput forecasting for delivery targets.

  Sibling of `Kanban.Targets.Estimation`, `Kanban.Targets.Status` and
  `Kanban.Targets.Progress`: no database access, no clock reads and no process
  random state. `now` and the random `:seed` are always injected by the caller, so a
  given input always returns the same forecast.

  ## Why simulate throughput

  `Kanban.Targets.Estimation` multiplies the median lead time by the remaining
  task count, which treats tasks as finishing one after another. When many
  agents work in parallel that is very pessimistic. This module instead samples
  historical *daily throughput* — how many tasks finished on each past day —
  which already reflects however much work ran in parallel, and turns the
  spread of simulated outcomes into a confidence range.

  ## The simulation

  `forecast/4` runs a number of independent trials. Each trial starts at day
  index `0` with `remaining` tasks left and, for each day, draws one daily count
  from `daily_counts` uniformly **with replacement** and subtracts it. The
  trial finishes on the first day index at which nothing is left. A trial that
  is still unfinished after `horizon_days` simulated days (day indices
  `0..horizon_days - 1`) is *beyond the horizon*.

  The finishing day indices are sorted and read at the 50th, 85th and 95th
  percentiles by **nearest rank, rounded up** (`nearest_rank/2`). This is not
  `Kanban.Metrics.Calculations.percentile/2`, which interpolates between
  elements and would yield fractional days; nearest rank always lands on a day
  some trial actually reached, and rounding the rank up means a percentile is
  never earlier than the simulation supports.

  ## Day indices and dates

  Day index `0` is `now`'s own calendar date, read in `now`'s own zone with
  `DateTime.to_date/1`, so work that finishes on the first simulated day
  finishes **today**. Day index `n` is that date plus `n` days. The module
  never asks the clock for today; a viewer far from UTC gets dates on their own
  calendar.

  ## Caps

  Trials and the horizon are capped, which is a denial-of-service control: the
  worst-case work is `trials × horizon_days` simulated days whatever the
  inputs.

    * `:trials` defaults to `1_000` and is clamped to `100..2_000`.
    * `:horizon_days` defaults to `730` and is clamped to `1..730`.

  So no call runs more than 1,460,000 simulated days, and the defaults run at
  most 730,000. When `remaining` exceeds the largest daily count times
  `horizon_days`, no trial could finish inside the horizon even drawing its best
  day every day, so every percentile is beyond it and nothing is simulated.

  Two costs sit outside that step bound, and both are the caller's input
  rather than a multiplier on it. Reading the sample — validating it, scanning
  it and building the sampling tuple — is linear in `length(daily_counts)`. And
  each simulated day is constant-time only for machine-sized integers: a daily
  count larger than a machine word makes every step big-integer arithmetic, so
  its cost grows with that count's size. Daily task counts and remaining task
  counts are never near that size in practice.

  ## Random state

  `:seed` is required. The random state is created with `:rand.seed_s/2` and
  threaded functionally through `:rand.uniform_s/2`; `:rand.seed/2` and
  `:rand.uniform/1` are never called, because they read and write the calling
  process's dictionary.

  ## When there is no forecast

  As in `Kanban.Targets.Estimation`, `nil` means "render nothing", and it must
  propagate untouched — never defaulted to a date:

    * `remaining == 0` — there is nothing left to forecast.
    * An empty sample — there is no history to draw from.
    * An all-zero sample — no trial could ever finish, so this is detected up
      front rather than burning `trials × horizon_days` steps to learn it.

  A single percentile whose trial outcome lies beyond the horizon is likewise
  `nil`, **never the horizon date**, and its key is listed in
  `:beyond_horizon`. When the caps and the nil contract disagree about producing
  a date, the nil contract wins.

  Negative input is a caller bug, not a forecast: a negative `remaining` or a
  negative daily count raises `FunctionClauseError`.
  """

  @default_trials 1_000
  @min_trials 100
  @max_trials 2_000
  @default_horizon_days 730
  @min_horizon_days 1
  @max_horizon_days 730
  @percentiles [p50: 50, p85: 85, p95: 95]

  @typedoc "A percentile key in the forecast."
  @type percentile :: :p50 | :p85 | :p95

  @typedoc """
  A forecast: the completion date at each percentile (`nil` when it lies
  beyond the horizon), the clamped trial count and horizon actually used, and
  the percentiles that fell beyond the horizon, in `p50, p85, p95` order.
  """
  @type t :: %{
          p50: Date.t() | nil,
          p85: Date.t() | nil,
          p95: Date.t() | nil,
          trials: pos_integer(),
          horizon_days: pos_integer(),
          beyond_horizon: [percentile()]
        }

  @typedoc """
  Options for `forecast/4`. `:seed` is required; see `:rand.seed_s/2` for the
  accepted shapes.
  """
  @type option ::
          {:seed, integer() | [integer()] | {integer(), integer(), integer()}}
          | {:trials, integer()}
          | {:horizon_days, integer()}

  @doc """
  Forecasts when `remaining` tasks will finish by simulating daily throughput
  sampled with replacement from `daily_counts`, counted from `now`'s own
  calendar date.

  Returns `nil` when `remaining` is `0`, the sample is empty, or every sampled
  day is `0` — see the moduledoc for why `nil` must never be coerced to a date.
  Raises `KeyError` without `:seed` and `FunctionClauseError` on a negative
  `remaining` or daily count.
  """
  @spec forecast([non_neg_integer()], non_neg_integer(), DateTime.t(), [option()]) :: t() | nil
  def forecast(daily_counts, remaining, %DateTime{} = now, opts)
      when is_list(daily_counts) and is_integer(remaining) and remaining >= 0 and is_list(opts) do
    :ok = validate_counts(daily_counts)
    {state, trials, horizon_days} = settings(opts)

    if forecastable?(daily_counts, remaining) do
      daily_counts
      |> finish_days(remaining, trials, horizon_days, state)
      |> to_forecast(DateTime.to_date(now), trials, horizon_days)
    end
  end

  @doc """
  The value at percentile `p` of an ascending, non-empty list, by nearest rank
  rounded up: the element at 1-based rank `ceil(p / 100 × n)`, never below
  rank 1. Unlike interpolation it always returns an element of the list, and
  never one earlier than the rank supports.
  """
  @spec nearest_rank([integer(), ...], 1..100) :: integer()
  def nearest_rank([_ | _] = sorted, p) when is_integer(p) and p >= 1 and p <= 100 do
    rank = max(div(p * length(sorted) + 99, 100), 1)
    Enum.at(sorted, rank - 1)
  end

  # The seeded random state and the clamped trial count and horizon.
  defp settings(opts) do
    state = :rand.seed_s(:exsss, Keyword.fetch!(opts, :seed))
    trials = opts |> Keyword.get(:trials, @default_trials) |> clamp(@min_trials, @max_trials)

    horizon_days =
      opts
      |> Keyword.get(:horizon_days, @default_horizon_days)
      |> clamp(@min_horizon_days, @max_horizon_days)

    {state, trials, horizon_days}
  end

  defp validate_counts([]), do: :ok

  defp validate_counts([count | rest]) when is_integer(count) and count >= 0,
    do: validate_counts(rest)

  defp clamp(value, min, max) when is_integer(value), do: value |> max(min) |> min(max)

  defp forecastable?(_daily_counts, 0), do: false
  defp forecastable?([], _remaining), do: false
  defp forecastable?(daily_counts, _remaining), do: Enum.any?(daily_counts, &(&1 > 0))

  # Even the best day drawn every day cannot clear `remaining` inside the
  # horizon, so every trial would end beyond it: answer without simulating.
  # This keeps a huge `remaining` from paying big-integer arithmetic on every
  # one of `trials × horizon_days` steps.
  defp finish_days(daily_counts, remaining, trials, horizon_days, state) do
    case remaining > Enum.max(daily_counts) * horizon_days do
      true ->
        [horizon_days]

      false ->
        daily_counts
        |> List.to_tuple()
        |> simulate(remaining, trials, horizon_days, state)
    end
  end

  defp simulate(samples, remaining, trials, horizon_days, state) do
    {finish_days, _state} =
      Enum.map_reduce(1..trials, state, fn _trial, state ->
        simulate_trial(remaining, 0, horizon_days, samples, state)
      end)

    Enum.sort(finish_days)
  end

  # Returns the day index the trial finished on, or `horizon_days` when it is
  # still unfinished after the last simulated day.
  defp simulate_trial(_left, horizon_days, horizon_days, _samples, state),
    do: {horizon_days, state}

  defp simulate_trial(left, day, horizon_days, samples, state) do
    {index, state} = samples |> tuple_size() |> :rand.uniform_s(state)

    case left - elem(samples, index - 1) do
      still_left when still_left > 0 ->
        simulate_trial(still_left, day + 1, horizon_days, samples, state)

      _done ->
        {day, state}
    end
  end

  defp to_forecast(finish_days, today, trials, horizon_days) do
    dates =
      Enum.map(@percentiles, fn {key, p} ->
        {key, finish_date(nearest_rank(finish_days, p), today, horizon_days)}
      end)

    beyond_horizon = for {key, nil} <- dates, do: key

    dates
    |> Map.new()
    |> Map.merge(%{trials: trials, horizon_days: horizon_days, beyond_horizon: beyond_horizon})
  end

  defp finish_date(horizon_days, _today, horizon_days), do: nil
  defp finish_date(day, today, _horizon_days), do: Date.add(today, day)
end
