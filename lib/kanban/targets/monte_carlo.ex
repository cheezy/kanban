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

  ## Start days and per-trial finish days

  A dependent target cannot start until its predecessors finish, so
  `forecast_from_start_days/5` runs trial `i` from day index
  `Enum.at(start_days, i)` rather than day `0`, and `finish_days/3` returns each
  trial's finish day, in trial order, to feed in as those start days.
  `finish_days_from_start_days/4` does the same for a predecessor that itself
  waits on predecessors, so a chain of any depth can be walked. Chaining
  a predecessor's finish day into the dependent inside each trial makes the
  dependent's p85 and p95 carry the predecessor's spread.

  Each trial's run is still simulated from day `0` and then shifted by its
  start, so a trial makes the same draws however late it starts: every start
  `0` reproduces `forecast/4` exactly, and starting a trial 30 days later lands
  it exactly 30 days later. The horizon stays measured from `now`, not from the
  start, so a start of `:beyond`, or a start plus run that reaches
  `horizon_days`, puts that trial beyond the horizon. Give the predecessor and
  the dependent the same `:trials` and `:horizon_days`, and different seeds, or
  their draws repeat each other.

  ## Caps

  Trials and the horizon are capped, which is a denial-of-service control: the
  worst-case work is `trials × horizon_days` simulated days whatever the
  inputs.

    * `:trials` defaults to `1_000` and is clamped to `100..2_000`.
    * `:horizon_days` defaults to `730` and is clamped to `1..730`.

  These bounds hold for `forecast/4`, `forecast_from_start_days/5`,
  `finish_days/3` and `finish_days_from_start_days/4` alike: a start day
  shifts a trial but never adds steps.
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

  `forecast_from_start_days/5` follows the same rules, except that with
  `remaining == 0` and some trial starting after day `0` the work still waits
  for its start, so each trial finishes on its start day — unless the sample
  is empty, which is always `nil`. `finish_days/3` returns `nil` for an empty
  sample, and for an all-zero sample with work remaining; otherwise it returns
  a list of zeros when `remaining == 0`.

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

  @typedoc "A trial's start day index, or `:beyond` when it can never start inside the horizon."
  @type start_day :: non_neg_integer() | :beyond

  @typedoc "A trial's finish day index, or `:beyond` when it is unfinished at the horizon."
  @type finish_day :: non_neg_integer() | :beyond

  @typedoc """
  Options for `forecast/4`, `forecast_from_start_days/5` and `finish_days/3`.
  `:seed` is required; see `:rand.seed_s/2` for the accepted shapes.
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

  This is `forecast_from_start_days/5` with every trial starting on day `0`.
  """
  @spec forecast([non_neg_integer()], non_neg_integer(), DateTime.t(), [option()]) :: t() | nil
  def forecast(daily_counts, remaining, %DateTime{} = now, opts)
      when is_list(daily_counts) and is_integer(remaining) and remaining >= 0 and is_list(opts) do
    :ok = validate_counts(daily_counts)
    {_state, trials, _horizon_days} = settings = settings(opts)

    forecast_from(daily_counts, remaining, now, List.duplicate(0, trials), settings)
  end

  @doc """
  Like `forecast/4`, but trial `i` starts on day index `Enum.at(start_days, i)`
  instead of day `0` — see "Start days and per-trial finish days" in the
  moduledoc.

  `start_days` must hold exactly one entry per trial, after `:trials` is
  clamped; each entry is a non-negative day index or `:beyond`. Returns `nil`
  for an empty sample, for an all-zero sample with work remaining, and — as
  `forecast/4` does — when nothing remains and every trial starts on day `0`.
  When nothing remains but some trial starts later, each trial finishes on its
  start day. Raises `ArgumentError` when the length of `start_days` differs
  from the clamped trial count, `FunctionClauseError` on a negative or
  non-integer start day other than `:beyond`, and as `forecast/4` otherwise.
  """
  @spec forecast_from_start_days(
          [non_neg_integer()],
          non_neg_integer(),
          DateTime.t(),
          [start_day()],
          [option()]
        ) :: t() | nil
  def forecast_from_start_days(daily_counts, remaining, %DateTime{} = now, start_days, opts)
      when is_list(daily_counts) and is_integer(remaining) and remaining >= 0 and
             is_list(start_days) and is_list(opts) do
    :ok = validate_counts(daily_counts)
    {_state, trials, _horizon_days} = settings = settings(opts)
    :ok = validate_starts(start_days)
    :ok = validate_start_count(start_days, trials)

    forecast_from(daily_counts, remaining, now, start_days, settings)
  end

  @doc """
  The finish day of every trial, in trial order: the day index on which the
  trial's `remaining` tasks finish when it starts on day `0`, or `:beyond` when
  it is still unfinished at the horizon.

  The list holds exactly one entry per trial, after `:trials` is clamped, and a
  given `:seed` always gives the same list. Pass it, with the same `:trials`, as
  a dependent target's `start_days` to `forecast_from_start_days/5`. Returns
  `nil` for an empty sample, and for an all-zero sample with work remaining;
  otherwise a list of zeros when `remaining` is `0`. Raises as `forecast/4`
  does.
  """
  @spec finish_days([non_neg_integer()], non_neg_integer(), [option()]) :: [finish_day()] | nil
  def finish_days(daily_counts, remaining, opts)
      when is_list(daily_counts) and is_integer(remaining) and remaining >= 0 and is_list(opts) do
    :ok = validate_counts(daily_counts)
    {state, trials, horizon_days} = settings(opts)

    per_trial_finish_days(daily_counts, remaining, trials, horizon_days, state)
  end

  @doc """
  Like `finish_days/3`, but trial `i` starts on day index
  `Enum.at(start_days, i)`, so a predecessor that itself waits on its own
  predecessors can feed its finish days to a dependent in turn.

  Each trial's run is simulated from day `0` and shifted by its start, exactly
  as `forecast_from_start_days/5` does, so every start `0` gives
  `finish_days/3`'s list. A start of `:beyond`, or a start plus run that
  reaches the horizon, gives `:beyond`. Returns `nil` in the same cases as
  `finish_days/3`, and raises as `forecast_from_start_days/5` does on a bad
  `start_days`.
  """
  @spec finish_days_from_start_days(
          [non_neg_integer()],
          non_neg_integer(),
          [start_day()],
          [option()]
        ) :: [finish_day()] | nil
  def finish_days_from_start_days(daily_counts, remaining, start_days, opts)
      when is_list(daily_counts) and is_integer(remaining) and remaining >= 0 and
             is_list(start_days) and is_list(opts) do
    :ok = validate_counts(daily_counts)
    {state, trials, horizon_days} = settings(opts)
    :ok = validate_starts(start_days)
    :ok = validate_start_count(start_days, trials)

    daily_counts
    |> per_trial_finish_days(remaining, trials, horizon_days, state)
    |> shift_finish_days(start_days, horizon_days)
  end

  @doc """
  The forecast of per-trial `finish_days` already simulated, such as the
  per-trial latest of several `finish_days/3` lists: each `:beyond` counts as
  beyond the horizon, and a given `finish_days/3` list gives exactly the
  `forecast/4` its seed gives. Needs no `:seed`. Raises `ArgumentError` when
  the list does not hold one entry per clamped trial, and
  `FunctionClauseError` on a negative or non-integer day other than `:beyond`.
  """
  @spec forecast_from_finish_days([finish_day(), ...], DateTime.t(), [option()]) :: t()
  def forecast_from_finish_days([_ | _] = finish_days, %DateTime{} = now, opts)
      when is_list(opts) do
    trials = trials(opts)
    horizon_days = horizon_days(opts)
    :ok = validate_starts(finish_days)
    :ok = validate_start_count(finish_days, trials)

    finish_days
    |> Enum.map(&offset(&1, 0, horizon_days))
    |> Enum.sort()
    |> to_forecast(DateTime.to_date(now), trials, horizon_days)
  end

  defp shift_finish_days(nil, _start_days, _horizon_days), do: nil

  defp shift_finish_days(runs, start_days, horizon_days) do
    Enum.zip_with(runs, start_days, fn run, start ->
      start |> offset(run_offset(run, horizon_days), horizon_days) |> finish_day(horizon_days)
    end)
  end

  @doc """
  The number of trials a call with `opts` runs: `:trials`, or the default,
  clamped. A start-day list must hold exactly this many entries.
  """
  @spec trials([option()]) :: pos_integer()
  def trials(opts) when is_list(opts),
    do: opts |> Keyword.get(:trials, @default_trials) |> clamp(@min_trials, @max_trials)

  @doc """
  The value at percentile `p` of an ascending, non-empty list, by nearest rank
  rounded up: the element at 1-based rank `ceil(p / 100 × n)`, never below
  rank 1. Unlike interpolation it always returns an element of the list, and
  never one earlier than the rank supports. A list of finish or start days
  sorts `:beyond` after every day index, as Erlang term order puts atoms after
  numbers.
  """
  @spec nearest_rank([integer() | :beyond, ...], 1..100) :: integer() | :beyond
  def nearest_rank([_ | _] = sorted, p) when is_integer(p) and p >= 1 and p <= 100 do
    rank = max(div(p * length(sorted) + 99, 100), 1)
    Enum.at(sorted, rank - 1)
  end

  # The seeded random state and the clamped trial count and horizon.
  defp settings(opts) do
    state = :rand.seed_s(:exsss, Keyword.fetch!(opts, :seed))
    {state, trials(opts), horizon_days(opts)}
  end

  defp horizon_days(opts),
    do:
      opts
      |> Keyword.get(:horizon_days, @default_horizon_days)
      |> clamp(@min_horizon_days, @max_horizon_days)

  defp validate_counts([]), do: :ok

  defp validate_counts([count | rest]) when is_integer(count) and count >= 0,
    do: validate_counts(rest)

  defp clamp(value, min, max) when is_integer(value), do: value |> max(min) |> min(max)

  defp validate_starts([]), do: :ok
  defp validate_starts([:beyond | rest]), do: validate_starts(rest)

  defp validate_starts([start | rest]) when is_integer(start) and start >= 0,
    do: validate_starts(rest)

  defp validate_start_count(start_days, trials) do
    case length(start_days) do
      ^trials ->
        :ok

      count ->
        raise ArgumentError,
              "start_days has #{count} entries but the forecast runs #{trials} trials; " <>
                "pass exactly one start day per trial"
    end
  end

  defp forecast_from(
         daily_counts,
         remaining,
         now,
         start_days,
         {_state, trials, horizon_days} = settings
       ) do
    case trial_offsets(daily_counts, remaining, start_days, settings) do
      nil ->
        nil

      offsets ->
        offsets
        |> Enum.sort()
        |> to_forecast(DateTime.to_date(now), trials, horizon_days)
    end
  end

  # One finish day index per trial, with `horizon_days` standing for beyond the
  # horizon, or `nil` when there is no forecast. With nothing remaining no
  # history is needed: every trial finishes on its start day.
  defp trial_offsets([], _remaining, _start_days, _settings), do: nil

  defp trial_offsets(_daily_counts, 0, start_days, {_state, _trials, horizon_days}) do
    case Enum.all?(start_days, &(&1 == 0)) do
      true -> nil
      false -> Enum.map(start_days, &offset(&1, 0, horizon_days))
    end
  end

  defp trial_offsets(daily_counts, remaining, start_days, {state, trials, horizon_days}) do
    if Enum.any?(daily_counts, &(&1 > 0)) do
      daily_counts
      |> run_days(remaining, trials, horizon_days, state)
      |> Enum.zip_with(start_days, fn run, start -> offset(start, run, horizon_days) end)
    end
  end

  # A trial's run is simulated from day 0 whatever its start, so it makes the
  # same draws however late it starts; the start only shifts where it lands.
  # Anything at or past the horizon is the `horizon_days` sentinel.
  defp offset(:beyond, _run, horizon_days), do: horizon_days
  defp offset(_start, horizon_days, horizon_days), do: horizon_days
  defp offset(start, run, horizon_days), do: min(start + run, horizon_days)

  defp per_trial_finish_days([], _remaining, _trials, _horizon_days, _state), do: nil

  defp per_trial_finish_days(_daily_counts, 0, trials, _horizon_days, _state),
    do: List.duplicate(0, trials)

  defp per_trial_finish_days(daily_counts, remaining, trials, horizon_days, state) do
    if Enum.any?(daily_counts, &(&1 > 0)) do
      daily_counts
      |> run_days(remaining, trials, horizon_days, state)
      |> Enum.map(&finish_day(&1, horizon_days))
    end
  end

  defp run_offset(:beyond, horizon_days), do: horizon_days
  defp run_offset(day, _horizon_days), do: day

  defp finish_day(horizon_days, horizon_days), do: :beyond
  defp finish_day(day, _horizon_days), do: day

  # Each trial's run in trial order, with `horizon_days` for a trial still
  # unfinished at the horizon. Even the best day drawn every day cannot clear
  # `remaining` inside the horizon, so every trial would end beyond it: answer
  # without simulating. This keeps a huge `remaining` from paying big-integer
  # arithmetic on every one of `trials × horizon_days` steps.
  defp run_days(daily_counts, remaining, trials, horizon_days, state) do
    case remaining > Enum.max(daily_counts) * horizon_days do
      true ->
        List.duplicate(horizon_days, trials)

      false ->
        daily_counts
        |> List.to_tuple()
        |> simulate(remaining, trials, horizon_days, state)
    end
  end

  defp simulate(samples, remaining, trials, horizon_days, state) do
    {run_days, _state} =
      Enum.map_reduce(1..trials, state, fn _trial, state ->
        simulate_trial(remaining, 0, horizon_days, samples, state)
      end)

    run_days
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
