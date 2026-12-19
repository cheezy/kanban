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
      the failed attempt before it.
    * Within an attempt a finished, failed or skipped event decides the
      status whatever order the events arrived in.
    * Implementation is inferred unless reported: it starts when the planner
      finishes or is skipped (or, with the planner not reached, when the
      explorer does), and ends when any later step starts, which is the
      reviewer or `after_doing` in a normal run.
    * The review gate is inferred the same way from `before_review` and ends
      when `after_review` starts. It and `after_review` are omitted unless the
      task needs review or either has an event.
    * Once a later step has been reached, an earlier step still reported as
      running is shown as done; at most one step is `:current`.

  Hook outcomes (design sections 10.1 and 11.3):

    * The latest hook outcome is the newest event of the claim from one of
      `ActivityEvent.hook_steps/0`, a `started` event included, so a retry
      that has started replaces the failure before it. Events of one report
      can share an instant; then the later hook wins, then the later attempt,
      then a terminal event over its own start.
    * A task is Failed when that outcome failed or timed out: nothing newer
      has started. Outcomes of an earlier claim never count.

  Hook list (design section 7.4): `hooks/3` keeps every attempt of every hook
  of the claim as its own row, where the tracker shows only the latest.
  """

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.Steps.Step

  @terminal %{"finished" => :done, "failed" => :failed, "skipped" => :skipped}
  @instant_steps ~w(claim complete)
  @start_rank %{"started" => 0}
  @review_steps ~w(review_gate after_review)

  @doc """
  Builds the ordered steps for the claim that started at `claimed_at`.

  Options: `needs_review` (default `false`) keeps the review gate and
  `after_review` even before either has an event. `ended` (default `false`)
  is for a claim that is over: no step is `:current`, and one still reported
  as running is shown as done. Returns an empty list when `claimed_at` is nil.
  """
  @spec build([map()], DateTime.t() | nil, keyword()) :: [Step.t()]
  def build(events, claimed_at, opts \\ [])

  def build(_events, nil, _opts), do: []

  def build(events, %DateTime{} = claimed_at, opts) do
    grouped = group_claim_events(events, claimed_at)

    ActivityEvent.steps()
    |> Enum.map(&resolve(&1, Map.get(grouped, &1, [])))
    |> mark_claim(claimed_at)
    |> infer("implementation", ["planner", "explorer"], grouped)
    |> infer("review_gate", ["before_review"], grouped)
    |> omit_review(grouped, Keyword.get(opts, :needs_review, false))
    |> settle(Keyword.get(opts, :ended, false))
  end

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
  event's `reason`.
  """
  @spec latest_hook_outcome([map()], DateTime.t() | nil) :: hook_outcome() | nil
  def latest_hook_outcome(_events, nil), do: nil

  def latest_hook_outcome(events, %DateTime{} = claimed_at) do
    events
    |> Enum.filter(
      &(in_claim?(&1, claimed_at) and Map.get(&1, :step) in ActivityEvent.hook_steps())
    )
    |> case do
      [] -> nil
      hook_events -> hook_events |> Enum.max_by(&outcome_order/1) |> hook_outcome()
    end
  end

  @doc """
  True when `outcome` (from `latest_hook_outcome/2`) failed or timed out, so
  no newer attempt of any hook has started.
  """
  @spec failed?(hook_outcome() | nil) :: boolean()
  def failed?(%{state: "failed"}), do: true
  def failed?(_outcome), do: false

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

  An outcome with no attempt number, stored from a `*_result` payload, ends
  its hook's newest attempt still open, and is a row of its own when there is
  none. Returns an empty list when `claimed_at` is nil. Never carries an
  event's `reason`; `failed_command` is the stored, already redacted text.
  """
  @spec hooks([map()], DateTime.t() | nil, keyword()) :: [hook_run()]
  def hooks(events, claimed_at, opts \\ [])

  def hooks(_events, nil, _opts), do: []

  def hooks(events, %DateTime{} = claimed_at, opts) do
    current = current_name(events, claimed_at, opts)
    grouped = group_claim_events(events, claimed_at)

    ActivityEvent.hook_steps()
    |> Enum.flat_map(&hook_runs(&1, Map.get(grouped, &1, []), current))
    |> Enum.sort_by(&run_order/1)
  end

  defp current_name(events, claimed_at, opts) do
    with {name, _started_at} <- current(events, claimed_at, opts), do: name
  end

  defp run_order(%{started_at: started_at, ended_at: ended_at}),
    do: DateTime.to_unix(started_at || ended_at, :microsecond)

  # A hook's runs in attempt order; the sort in hooks/3 is stable, so runs
  # that share an instant keep the order of the hooks, then of the attempts.
  defp hook_runs(_hook, [], _current), do: []

  defp hook_runs(hook, events, current) do
    runs =
      events
      |> Enum.group_by(&attempt_of/1)
      |> close_open_run()
      |> Enum.sort_by(&elem(&1, 0))

    {latest, _events} = List.last(runs)

    Enum.map(runs, fn {attempt, run_events} ->
      hook_run(hook, attempt, run_events, hook == current and attempt == latest)
    end)
  end

  # The unnumbered outcome ends the newest numbered attempt with no end.
  defp close_open_run(%{0 => unnumbered} = by_attempt) do
    case newest_open_attempt(by_attempt) do
      nil -> by_attempt
      attempt -> by_attempt |> Map.delete(0) |> Map.update!(attempt, &(&1 ++ unnumbered))
    end
  end

  defp close_open_run(by_attempt), do: by_attempt

  defp newest_open_attempt(by_attempt) do
    open = for {attempt, events} <- by_attempt, attempt > 0, open_run?(events), do: attempt
    Enum.max(open, fn -> nil end)
  end

  defp open_run?(events), do: not Enum.any?(events, &terminal?/1)

  defp hook_run(hook, attempt, events, current?) do
    start = events |> Enum.filter(&started?/1) |> earliest()
    terminal = events |> Enum.filter(&terminal?/1) |> latest()

    (terminal || start)
    |> hook_outcome()
    |> Map.merge(%{
      hook: hook,
      attempt: reported_attempt(attempt),
      running: is_nil(terminal) and current?,
      started_at: start && start.occurred_at,
      ended_at: terminal && terminal.occurred_at
    })
    |> with_measured_duration()
  end

  defp with_measured_duration(%{duration_ms: nil} = run),
    do: %{run | duration_ms: diff_ms(run.started_at, run.ended_at)}

  defp with_measured_duration(run), do: run

  # Events of one report can share an instant, so ties go to the later hook,
  # then the later attempt, then a terminal event over its own start.
  defp outcome_order(event) do
    {DateTime.to_unix(event.occurred_at, :microsecond),
     Enum.find_index(ActivityEvent.hook_steps(), &(&1 == event.step)), attempt_of(event),
     Map.get(@start_rank, Map.get(event, :state), 1)}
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

  defp group_claim_events(events, claimed_at) do
    events
    |> Enum.filter(&in_claim?(&1, claimed_at))
    |> Enum.group_by(&Map.get(&1, :step))
  end

  defp in_claim?(event, claimed_at) do
    case Map.get(event, :occurred_at) do
      %DateTime{} = at -> DateTime.compare(at, claimed_at) != :lt
      _other -> false
    end
  end

  # One step from its own events: the latest attempt, its earliest start and
  # its latest terminal event.
  defp resolve(name, []), do: %Step{name: name, status: :pending}

  defp resolve(name, events) do
    attempt = latest_attempt(events)
    events = Enum.filter(events, &(attempt_of(&1) == attempt))
    start = events |> Enum.filter(&started?/1) |> earliest()
    terminal = events |> Enum.filter(&terminal?/1) |> latest()

    step_from(name, start, terminal, reported_attempt(attempt))
  end

  defp latest_attempt(events), do: events |> Enum.map(&attempt_of/1) |> Enum.max()

  defp attempt_of(event), do: Map.get(event, :attempt) || 0

  defp reported_attempt(0), do: nil
  defp reported_attempt(attempt), do: attempt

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

  defp omit_review(steps, _grouped, true), do: steps

  defp omit_review(steps, grouped, _needs_review) do
    case Enum.any?(@review_steps, &Map.has_key?(grouped, &1)) do
      true -> steps
      false -> Enum.reject(steps, &(&1.name in @review_steps))
    end
  end

  # The furthest reached step is the only one that can be current; a running
  # step before it has been left behind and is shown as done.
  # After the claim has ended, none can.
  defp settle(steps, ended) do
    furthest = if !ended, do: steps |> Enum.map(& &1.status) |> last_reached_index()

    steps
    |> Enum.with_index()
    |> Enum.map(fn
      {%Step{status: :running} = step, ^furthest} -> %{step | status: :current}
      {%Step{status: :running} = step, _index} -> %{step | status: :done}
      {step, _index} -> step
    end)
  end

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
