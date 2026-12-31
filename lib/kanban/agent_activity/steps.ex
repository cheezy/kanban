defmodule Kanban.AgentActivity.Steps do
  @moduledoc """
  Pure: turns one claim's activity events into the ordered step tracker and the
  current step (Live Agent View design, sections 7.3 and 13.1).

  Nothing here queries the database. Callers pass the events and the claim
  time; events are `Kanban.AgentActivity.ActivityEvent` structs or plain maps
  with `:step`, `:state` and `:occurred_at`, and optionally `:attempt`,
  `:duration_ms`, `:reason`, `:reason_code` and `:failed_command`.

  Rules:

    * Only events at or after `claimed_at` count, so a reclaimed task does not
      show the previous claim's steps. `tasks.claimed_at` has second
      precision; a caller holding the claim's microsecond time should pass it.
    * A hook step shows its latest attempt, so an `after_doing` retry replaces
      the failed attempt before it, whether or not the agent numbers its
      attempts (`Kanban.AgentActivity.Steps.HookRuns`).
    * Within an attempt a finished, failed or skipped event decides the
      status whatever order the events arrived in.
    * Any other step that starts again after its last end and after everything the
      later steps reported, such as a second review once `after_doing` failed, is
      `:current` from that start while no later step runs and the task is not
      completed. Otherwise it shows its first start and its last end.
    * Implementation is inferred unless reported: it starts when the planner
      finishes or is skipped (or, with the planner not reached, when the
      explorer does), and ends when any later step starts, which is the
      reviewer or `after_doing` in a normal run.
    * The review gate is inferred the same way from `before_review` and ends
      when `after_review` starts. It and `after_review` are omitted unless the
      task needs review or either has an event.
    * Once a later step has been reached, an earlier step still in its first run is
      shown as done; at most one step is `:current`.

  Rounds: a task sent back from Review to Doing keeps its claim and starts a new
  round of work at its `returned_to_doing_at`, which callers pass as the option
  `returned_at` (`Kanban.AgentActivity.Steps.Rounds`).

    * Each round is read by the rules above from its own events alone, so only
      the latest round can have a `:current` step, and none has until the agent
      reports something in it.
    * A step the latest round has not reached keeps its result from the rounds
      before it, and a step still running when the task came back is done.

  Hook outcomes (design sections 10.1 and 11.3):

    * The latest hook outcome is the newest event of the latest round from one of
      `ActivityEvent.hook_steps/0`, a `started` event included, so a retry
      that has started replaces the failure before it. Events of one report
      can share an instant; then the later hook wins, then the later attempt,
      then a terminal event over its own start.
    * A task is Failed when that outcome failed or timed out: nothing newer
      has started. Outcomes of an earlier claim or round never count.

  Hook list (design section 7.4): `hooks/3` keeps every attempt of every hook
  of the claim, in every round, as its own row, where the tracker shows only the
  latest.
  """

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.Steps.HookRuns
  alias Kanban.AgentActivity.Steps.Rounds
  alias Kanban.AgentActivity.Steps.Step

  @terminal %{"finished" => :done, "failed" => :failed, "skipped" => :skipped}
  @instant_steps ~w(claim complete)
  @review_steps ~w(review_gate after_review)

  @doc """
  Builds the ordered steps for the claim that started at `claimed_at`.

  Options: `needs_review` (default `false`) keeps the review gate and
  `after_review` even before either has an event. `ended` (default `false`)
  is for a claim that is over: no step is `:current`, and one still reported
  as running is shown as done. `returned_at` is when the task last went back
  from Review to Doing, which starts a new round when it is in the claim.
  Returns an empty list when `claimed_at` is nil.
  """
  @spec build([map()], DateTime.t() | nil, keyword()) :: [Step.t()]
  def build(events, claimed_at, opts \\ [])

  def build(_events, nil, _opts), do: []

  def build(events, %DateTime{} = claimed_at, opts) do
    {earlier, latest} = Rounds.split(events, claimed_at, opts[:returned_at])
    latest_steps = round_steps(latest, Keyword.get(opts, :ended, false))

    earlier
    |> Enum.map(&round_steps(&1, true))
    |> with_latest(latest_steps)
    |> mark_claim(claimed_at)
    |> omit_review(Enum.concat([latest | earlier]), Keyword.get(opts, :needs_review, false))
  end

  # The rounds' steps as one list, the newest result of each step kept.
  defp with_latest(earlier, latest) do
    Enum.reduce(earlier ++ [latest], fn steps, before ->
      Enum.zip_with(steps, before, &latest_or_earlier/2)
    end)
  end

  # The steps of one round, from its own events.
  defp round_steps(events, ended) do
    grouped = Enum.group_by(events, &Map.get(&1, :step))
    again = if !ended, do: running_again(grouped)

    ActivityEvent.steps()
    |> Enum.map(&resolve(&1, Map.get(grouped, &1, [])))
    |> infer("implementation", ["planner", "explorer"], grouped)
    |> infer("review_gate", ["before_review"], grouped)
    |> put_running_again(again)
    |> settle(ended, again)
  end

  # The step the agent went back to and has not ended, as `{name, start}`, or nil:
  # started again after its own last end and after everything later steps reported,
  # with none of them still running. A completed round has none.
  defp running_again(grouped) when is_map_key(grouped, "complete"), do: nil

  defp running_again(grouped) do
    Enum.find_value(ActivityEvent.steps(), fn name ->
      start = started_again(name, Map.get(grouped, name, []))
      if start && not passed?(start, later_events(name, grouped)), do: {name, start}
    end)
  end

  defp passed?(start, later) do
    Enum.any?(later, fn {name, events} ->
      not DateTime.after?(start.occurred_at, latest(events).occurred_at) or
        started_again(name, events) != nil or resolve(name, events).status == :running
    end)
  end

  defp later_events(name, grouped) do
    later = Enum.drop(ActivityEvent.steps(), step_index(name) + 1)
    for step <- later, events = grouped[step], do: {step, events}
  end

  defp put_running_again(steps, nil), do: steps

  defp put_running_again(steps, {name, start}),
    do: update_step(steps, name, fn _ended -> step_from(name, start, nil, nil) end)

  # A step the latest round only implies, with no start, says less than the
  # result an earlier round has for it.
  defp latest_or_earlier(%Step{status: :pending}, earlier), do: earlier

  defp latest_or_earlier(%Step{inferred: true, started_at: nil}, %Step{status: status} = earlier)
       when status != :pending,
       do: earlier

  defp latest_or_earlier(latest, _earlier), do: latest

  @doc """
  The current step and when it started, or nil when no step is running.
  """
  @spec current([map()], DateTime.t() | nil, keyword()) :: {String.t(), DateTime.t() | nil} | nil
  def current(events, claimed_at, opts \\ []) do
    events
    |> build(claimed_at, opts)
    |> Enum.find(&(&1.status == :current))
    |> case do
      nil -> nil
      %Step{name: name, started_at: started_at} -> {name, started_at}
    end
  end

  @typedoc """
  The newest hook event of a claim. `attempt` is nil for an outcome stored
  from a `*_result` payload; `failed_command` is the stored, already redacted
  text; `timed_out` is true for a failure with reason code `timed_out`.
  """
  @type hook_outcome :: %{
          hook: String.t(),
          attempt: pos_integer() | nil,
          state: String.t(),
          duration_ms: non_neg_integer() | nil,
          failed_command: String.t() | nil,
          timed_out: boolean()
        }

  @doc """
  The newest hook outcome of the claim that started at `claimed_at`, or nil
  when the claim has no hook event or `claimed_at` is nil. Never carries the
  event's `reason`. Of one hook it is the last run's, as `hooks/3` lists them.

  With `build/3`'s option `returned_at` only the latest round counts: a task sent
  back to Doing has no outcome until a hook runs again.
  """
  @spec latest_hook_outcome([map()], DateTime.t() | nil, keyword()) :: hook_outcome() | nil
  def latest_hook_outcome(events, claimed_at, opts \\ [])

  def latest_hook_outcome(_events, nil, _opts), do: nil

  def latest_hook_outcome(events, %DateTime{} = claimed_at, opts) do
    {_earlier, latest} = Rounds.split(events, claimed_at, opts[:returned_at])

    latest
    |> Enum.filter(&(Map.get(&1, :step) in ActivityEvent.hook_steps()))
    |> case do
      [] -> nil
      hook_events -> hook_events |> newest_run_event() |> hook_outcome()
    end
  end

  @typedoc """
  One attempt of one hook. `state` is its newest state (`started` until it
  ends); `running` is true only while the tracker's current step is this
  hook and this is its latest attempt, so an attempt that never reported its
  end is not shown as running for ever.
  """
  @type hook_run :: %{
          hook: String.t(),
          attempt: pos_integer() | nil,
          state: String.t(),
          running: boolean(),
          started_at: DateTime.t() | nil,
          ended_at: DateTime.t() | nil,
          duration_ms: non_neg_integer() | nil,
          failed_command: String.t() | nil,
          timed_out: boolean()
        }

  @doc """
  Every hook attempt of the claim that started at `claimed_at`, oldest first:
  the claim's hook runs, where `build/3` shows only each hook's latest
  attempt. Takes `build/3`'s options.

  `Kanban.AgentActivity.Steps.HookRuns` says which events are one attempt,
  including those with no attempt number. Returns an empty list when
  `claimed_at` is nil. Never carries an event's `reason`; `failed_command` is
  the stored, already redacted text.
  """
  @spec hooks([map()], DateTime.t() | nil, keyword()) :: [hook_run()]
  def hooks(events, claimed_at, opts \\ [])

  def hooks(_events, nil, _opts), do: []

  def hooks(events, %DateTime{} = claimed_at, opts) do
    current = current_name(events, claimed_at, opts)
    {earlier, latest} = Rounds.split(events, claimed_at, opts[:returned_at])

    earlier
    |> Enum.flat_map(&round_hooks(&1, nil))
    |> Enum.concat(round_hooks(latest, current))
    |> oldest_first()
  end

  defp oldest_first(runs),
    do: runs |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1))

  # Grouped by round, since an agent can count its attempts from 1 again.
  defp round_hooks(events, current) do
    grouped = Enum.group_by(events, &Map.get(&1, :step))
    Enum.flat_map(ActivityEvent.hook_steps(), &hook_runs(&1, Map.get(grouped, &1, []), current))
  end

  defp current_name(events, claimed_at, opts) do
    with {name, _started_at} <- current(events, claimed_at, opts), do: name
  end

  # A hook's runs with the time each is listed at; the sort in hooks/3 is
  # stable, so runs that share an instant keep the order of the hooks, then of
  # the attempts.
  defp hook_runs(hook, events, current) do
    runs = HookRuns.group(events)
    latest = List.last(runs)

    Enum.map(runs, &{&1.order, hook_run(hook, &1, hook == current and &1 == latest)})
  end

  defp hook_run(hook, %{start: start, terminal: terminal} = run, current?) do
    (terminal || start)
    |> hook_outcome()
    |> Map.merge(%{
      hook: hook,
      attempt: run.attempt,
      running: is_nil(terminal) and current?,
      started_at: start && start.occurred_at,
      ended_at: terminal && terminal.occurred_at
    })
    |> with_measured_duration()
  end

  defp with_measured_duration(%{duration_ms: nil} = run),
    do: %{run | duration_ms: diff_ms(run.started_at, run.ended_at)}

  defp with_measured_duration(run), do: run

  # Events of one report can share an instant, so ties go to the later hook.
  defp newest_run_event(hook_events) do
    hook_events
    |> Enum.group_by(& &1.step)
    |> Enum.map(fn {_hook, events} -> last_run_event(events) end)
    |> Enum.max_by(&outcome_order/1)
  end

  defp last_run_event(events) do
    run = events |> HookRuns.group() |> List.last()
    run.terminal || run.start
  end

  defp outcome_order(event) do
    {DateTime.to_unix(event.occurred_at, :microsecond),
     Enum.find_index(ActivityEvent.hook_steps(), &(&1 == event.step))}
  end

  defp hook_outcome(event) do
    %{
      hook: event.step,
      attempt: Map.get(event, :attempt),
      state: event.state,
      duration_ms: Map.get(event, :duration_ms),
      failed_command: Map.get(event, :failed_command),
      timed_out: Map.get(event, :reason_code) == "timed_out"
    }
  end

  # One step from its own events: a hook's latest run, or any other step's
  # earliest start and latest terminal event.
  defp resolve(name, []), do: %Step{name: name, status: :pending}

  defp resolve(name, events) do
    if name in ActivityEvent.hook_steps() do
      %{start: start, terminal: terminal, attempt: attempt} =
        events |> HookRuns.group() |> List.last()

      step_from(name, start, terminal, attempt)
    else
      start = events |> Enum.filter(&started?/1) |> earliest()
      step_from(name, start, last_end(events), nil)
    end
  end

  # The first start after the step's last end, or nil. An instant step never runs
  # and a hook's runs are its attempts, so a second start of either is no new run.
  defp started_again(name, events) do
    ended = last_end(events)

    if ended && name not in (@instant_steps ++ ActivityEvent.hook_steps()) do
      events
      |> Enum.filter(&(started?(&1) and DateTime.after?(&1.occurred_at, ended.occurred_at)))
      |> earliest()
    end
  end

  defp last_end(events), do: events |> Enum.filter(&terminal?/1) |> latest()

  defp started?(event), do: Map.get(event, :state) == "started"

  defp terminal?(event), do: Map.has_key?(@terminal, Map.get(event, :state))

  defp step_from(name, start, nil, attempt) do
    started_at = start && start.occurred_at
    status = if name in @instant_steps, do: :done, else: :running
    %Step{name: name, status: status, started_at: started_at, attempt: attempt}
  end

  defp step_from(name, start, terminal, attempt) do
    started_at = (start && start.occurred_at) || terminal.occurred_at

    %Step{
      name: name,
      status: Map.fetch!(@terminal, terminal.state),
      started_at: started_at,
      ended_at: terminal.occurred_at,
      duration_ms: Map.get(terminal, :duration_ms) || diff_ms(started_at, terminal.occurred_at),
      attempt: attempt,
      reason: Map.get(terminal, :reason),
      reason_code: Map.get(terminal, :reason_code)
    }
  end

  # The claim itself is the start of the tracker, reported or not.
  defp mark_claim(steps, claimed_at) do
    update_step(steps, "claim", fn
      %Step{status: :pending} = step ->
        %{step | status: :done, started_at: claimed_at, ended_at: claimed_at}

      step ->
        step
    end)
  end

  # Infers a step nobody reported: it starts when the first reached source
  # ends and ends when any later step has an event.
  defp infer(steps, name, sources, grouped) do
    case Map.has_key?(grouped, name) do
      true -> steps
      false -> update_step(steps, name, &inferred_step(&1, steps, sources, grouped))
    end
  end

  defp inferred_step(step, steps, sources, grouped) do
    started_at = inferred_start(steps, sources)
    ended_at = later_start(step_index(step.name), grouped)
    status = inferred_status(started_at, ended_at)

    %{
      step
      | status: status,
        started_at: started_at,
        ended_at: ended_at,
        duration_ms: diff_ms(started_at, ended_at),
        inferred: status != :pending
    }
  end

  defp inferred_status(_started_at, %DateTime{}), do: :done
  defp inferred_status(%DateTime{}, nil), do: :running
  defp inferred_status(nil, nil), do: :pending

  # The first source that was reached decides: a done or skipped source
  # starts the step, any other reached source does not.
  defp inferred_start(steps, sources) do
    sources
    |> Enum.map(&find_step(steps, &1))
    |> Enum.find(&(&1.status != :pending))
    |> start_from()
  end

  defp find_step(steps, name), do: Enum.find(steps, &(&1.name == name))

  defp start_from(%Step{status: status, ended_at: ended_at}) when status in [:done, :skipped],
    do: ended_at

  defp start_from(_not_reached_or_running), do: nil

  defp later_start(index, grouped) do
    ActivityEvent.steps()
    |> Enum.drop(index + 1)
    |> Enum.flat_map(&Map.get(grouped, &1, []))
    |> earliest()
    |> case do
      nil -> nil
      event -> event.occurred_at
    end
  end

  defp omit_review(steps, _events, true), do: steps

  defp omit_review(steps, events, _needs_review) do
    case Enum.any?(events, &(Map.get(&1, :step) in @review_steps)) do
      true -> steps
      false -> Enum.reject(steps, &(&1.name in @review_steps))
    end
  end

  # The step running again, or else the furthest reached, is the only one that can be
  # current: a running step before it is done, and the implementation inferred after
  # it has not begun. After the claim, or the round, has ended, none can.
  defp settle(steps, ended, again) do
    current = if !ended, do: current_index(steps, again)
    Enum.with_index(steps, &settle_step(&1, &2, current))
  end

  defp settle_step(%Step{status: :running} = step, current, current),
    do: %{step | status: :current}

  defp settle_step(%Step{status: :running, name: name}, index, current) when index > current,
    do: %Step{name: name, status: :pending}

  defp settle_step(%Step{status: :running} = step, _index, _current), do: %{step | status: :done}
  defp settle_step(step, _index, _current), do: step

  defp current_index(_steps, {name, _start}), do: step_index(name)
  defp current_index(steps, nil), do: steps |> Enum.map(& &1.status) |> last_reached_index()

  defp last_reached_index(statuses) do
    statuses
    |> Enum.with_index()
    |> Enum.reject(fn {status, _index} -> status == :pending end)
    |> List.last()
    |> case do
      nil -> nil
      {_status, index} -> index
    end
  end

  defp update_step(steps, name, fun) do
    Enum.map(steps, fn
      %Step{name: ^name} = step -> fun.(step)
      step -> step
    end)
  end

  defp step_index(name), do: Enum.find_index(ActivityEvent.steps(), &(&1 == name))

  defp earliest([]), do: nil
  defp earliest(events), do: Enum.min_by(events, & &1.occurred_at, DateTime)

  defp latest([]), do: nil
  defp latest(events), do: Enum.max_by(events, & &1.occurred_at, DateTime)

  defp diff_ms(%DateTime{} = from, %DateTime{} = to),
    do: max(DateTime.diff(to, from, :millisecond), 0)

  defp diff_ms(_from, _to), do: nil
end
