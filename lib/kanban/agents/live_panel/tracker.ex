defmodule Kanban.Agents.LivePanel.Tracker do
  @moduledoc """
  Pure: the step tracker, hooks list and activity log of one claim of one
  task, for `Kanban.Agents.LivePanel.Cards`.

  The claim is a window `{from, until}`: `from` is when it was claimed, nil
  when nobody recorded a claim, and `until` is when the task was next claimed,
  nil for its latest claim. Only events inside the window count, so a task
  claimed twice never mixes the two.

  `Kanban.AgentActivity.Steps` builds the tracker and the hooks list from the
  events. The task's `workflow_steps`, which the agent submits when it
  completes the task, then fill the steps no event reported (design section
  19): every step for an agent on a plugin that sends no events, or whose
  events the 30-day retention has removed. A step an event reported always
  wins, unless the task was sent back and submitted again since: the last
  submission then says more than an event of an earlier round. `source` says
  which of the two the tracker rests on.

  `workflow_steps` belong to the claim the task was completed in, so they are
  used only when the task was submitted inside the window, and never while the
  task is back in Doing for changes.

  A return from Review to Doing inside the window starts a new round of the same
  claim (`Kanban.AgentActivity.Steps`): the step shown as running is that round's,
  and the earlier rounds' results, hook runs and events stay listed.
  """

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.ActivityPayload
  alias Kanban.AgentActivity.HeldClaim
  alias Kanban.AgentActivity.Redactor
  alias Kanban.AgentActivity.Steps
  alias Kanban.AgentActivity.Steps.Rounds
  alias Kanban.AgentActivity.Steps.Step
  alias Kanban.Agents

  # The names agents submit in `workflow_steps` (`Kanban.Tasks.WorkflowSteps`
  # and the capitalised names of older plugins) to the tracker's own. Any
  # other name is left out.
  @entry_steps %{
    "explorer" => "explorer",
    "planner" => "planner",
    "implementation" => "implementation",
    "reviewer" => "reviewer",
    "after_doing" => "after_doing",
    "before_review" => "before_review",
    "Explore" => "explorer",
    "Plan" => "planner",
    "Implement" => "implementation",
    "Review" => "reviewer"
  }

  # An agent cannot time a hook that runs outside its own request, and reports
  # 0 for it: that is "not measured", not "instant".
  @unmeasured_at_zero ~w(after_doing before_review)
  @review_steps ~w(review_gate after_review)
  # The steps the task's own columns record.
  @column_steps ~w(complete review_gate)

  @type window :: {DateTime.t() | nil, DateTime.t() | nil}

  @type t :: %{
          steps: [Step.t()],
          hooks: [Steps.hook_run()],
          log: [ActivityEvent.t() | ActivityPayload.t()],
          source: :events | :workflow_steps
        }

  @doc """
  Builds the tracker, hooks list and log of one claim.

  `task` is the roster's projected task with its `workflow_steps`; `events`
  are the task's stored events, of any claim. `ended` says the claim is over,
  so no step is `:current` and no hook is running. With no claim time the
  hooks and the log are empty, and so is the tracker unless the task was
  completed with `workflow_steps`.
  """
  @spec build(map(), [ActivityEvent.t() | ActivityPayload.t()], window(), boolean()) :: t()
  def build(task, events, {from, _until} = window, ended) do
    returned_at = returned_at(task, window)
    opts = [needs_review: task.needs_review == true, ended: ended, returned_at: returned_at]
    log = events |> Enum.filter(&in_claim?(&1, window)) |> sort_events()
    claim = claim(task, window, ended, log)
    steps = log |> Steps.build(from, opts) |> complete_steps(task, claim)

    %{
      steps: steps,
      hooks: log |> Steps.hooks(from, opts) |> match_steps(steps),
      log: log,
      source: source(log, claim.entries)
    }
  end

  @doc """
  When `task` last went back from Review to Doing inside `window`, or nil. The task
  keeps only its last return, which can belong to another claim.
  """
  @spec returned_at(map(), window()) :: DateTime.t() | nil
  def returned_at(task, window) do
    at = Map.get(task, :returned_to_doing_at)
    if at != nil and in_window?(at, window), do: at
  end

  # What the task's own columns say of the claim: whether the task was submitted
  # in it, the entries submitted then, whether its review is still awaited, and
  # when it was submitted again after a return, the time of that round's first event.
  defp claim(task, {from, _until} = window, ended, log) do
    submitted = submitted_in?(task, window)
    returned_at = returned_at(task, window)

    %{
      submitted: submitted,
      entries: if(submitted, do: entries(task.workflow_steps), else: %{}),
      gate_open: not ended and Agents.in_review?(task),
      resubmitted_from:
        if(resubmitted?(task.review_requested_at, returned_at),
          do: first_event_at(log, from, returned_at)
        )
    }
  end

  # The stamp is stored to the second, so one of the return's own second is after it.
  defp resubmitted?(%DateTime{} = submitted_at, %DateTime{} = returned_at),
    do: not DateTime.before?(submitted_at, DateTime.truncate(returned_at, :second))

  defp resubmitted?(_submitted_at, _returned_at), do: false

  # When the latest round's first event was; with none, a time after every event.
  defp first_event_at(log, from, returned_at) do
    case Rounds.split(log, from, returned_at) do
      {_earlier, [first | _]} -> first.occurred_at
      {_earlier, []} -> ~U[9999-12-31 23:59:59.999999Z]
    end
  end

  # The task's own columns can close a step no event ended, so a hook runs only
  # while its step does.
  defp match_steps(runs, steps) do
    current = for %{status: :current, name: name} <- steps, do: name
    Enum.map(runs, &%{&1 | running: &1.running and &1.hook in current})
  end

  defp sort_events(events),
    do: Enum.sort_by(events, &{DateTime.to_unix(&1.occurred_at, :microsecond), &1.id})

  defp source(log, entries) do
    if map_size(entries) > 0 and not Enum.any?(log, &live?/1), do: :workflow_steps, else: :events
  end

  @doc "Whether an event was reported live, rather than stored from a `*_result` payload."
  @spec live?(map()) :: boolean()
  def live?(event), do: Map.get(event, :source) == "live"

  defp in_claim?(event, {from, until}),
    do: HeldClaim.since?(event, from) and before?(event.occurred_at, until)

  defp in_window?(_at, {nil, _until}), do: false
  defp in_window?(at, {from, until}), do: not DateTime.before?(at, from) and before?(at, until)

  defp before?(_at, nil), do: true
  defp before?(at, until), do: DateTime.before?(at, until)

  # Whether the task was submitted (sent to Review, or completed) inside the
  # window. A task back in Doing under the claim it was submitted in is being
  # changed, so what it submitted no longer describes it.
  defp submitted_in?(task, {_from, until} = window) do
    submissions = Enum.reject([task.review_requested_at, task.completed_at], &is_nil/1)

    cond do
      is_nil(until) and Agents.doing?(task) -> false
      submissions == [] -> is_nil(until) and task.status == :completed
      true -> Enum.any?(submissions, &submission_in?(&1, window))
    end
  end

  # The task's own times are stored to the second, the claim's to the
  # microsecond, so a submission in the claim's own second is inside it.
  defp submission_in?(at, {from, until}),
    do:
      (is_nil(from) or not DateTime.before?(at, DateTime.truncate(from, :second))) and
        before?(at, until)

  # The submitted entries by step name; the last entry of a name wins, as the
  # last run of a step does.
  defp entries(entries) when is_list(entries) do
    for %{"name" => name} = entry <- entries, step = @entry_steps[name], into: %{} do
      {step, entry_fields(step, entry)}
    end
  end

  defp entries(_none), do: %{}

  # The reason was stored as the agent wrote it, unlike an event's, which is
  # redacted before it is stored, so it goes through the same redaction here.
  defp entry_fields(step, entry) do
    %{
      status: entry_status(entry),
      duration_ms: entry_duration(step, entry["duration_ms"]),
      reason: entry_reason(entry["reason"]),
      reason_code: binary_or_nil(entry["reason_code"])
    }
  end

  defp entry_status(%{"skipped" => true}), do: :skipped
  defp entry_status(%{"dispatched" => false}), do: :skipped
  defp entry_status(%{"status" => "failed"}), do: :failed
  defp entry_status(%{"exit_code" => code}) when is_integer(code) and code != 0, do: :failed
  defp entry_status(_entry), do: :done

  defp entry_duration(step, 0) when step in @unmeasured_at_zero, do: nil
  defp entry_duration(_step, ms) when is_integer(ms) and ms >= 0, do: ms
  defp entry_duration(_step, _other), do: nil

  defp entry_reason(reason) when is_binary(reason), do: reason |> Redactor.redact() |> elem(0)
  defp entry_reason(_reason), do: nil

  defp binary_or_nil(value) when is_binary(value), do: value
  defp binary_or_nil(_value), do: nil

  # A claim nobody recorded has no steps of its own: the submitted entries
  # fill an empty tracker, and without them there is nothing to show.
  defp fill_steps([], entries, _task) when map_size(entries) == 0, do: []
  defp fill_steps([], entries, task), do: task |> unreached_steps() |> fill_steps(entries, task)

  defp fill_steps(steps, entries, _task),
    do: Enum.map(steps, &fill(&1, Map.get(entries, &1.name)))

  defp complete_steps(steps, task, claim) do
    steps
    |> Enum.map(&renew(&1, claim))
    |> fill_steps(claim.entries, task)
    |> Enum.map(&close(&1, task, claim))
    |> settle(steps)
  end

  # A step last reached in an earlier round says nothing of the submission since,
  # where that submission names the step or the task's own columns record it.
  defp renew(step, %{resubmitted_from: nil}), do: step

  defp renew(step, %{resubmitted_from: from, entries: entries}) do
    resubmitted = step.name in @column_steps or is_map_key(entries, step.name)
    at = step.ended_at || step.started_at

    if resubmitted and at != nil and DateTime.before?(at, from),
      do: %Step{name: step.name, status: :pending},
      else: step
  end

  defp unreached_steps(task) do
    for name <- ActivityEvent.steps(),
        name not in @review_steps or task.needs_review == true,
        do: %Step{name: name, status: :pending}
  end

  # An entry fills a step no event reported. A step inferred from its
  # neighbours takes the entry only when its own duration is not known.
  defp fill(step, nil), do: step
  defp fill(%Step{status: :pending} = step, entry), do: struct!(step, entry)

  defp fill(%Step{inferred: true, duration_ms: nil} = step, entry),
    do: struct!(step, Map.put(entry, :inferred, false))

  defp fill(step, _entry), do: step

  # The two steps the task's own columns record: when it was submitted, and
  # when its review was recorded.
  defp close(%Step{name: "complete", status: :pending} = step, task, %{submitted: true}) do
    at = task.review_requested_at || task.completed_at
    %{step | status: :done, started_at: at, ended_at: at}
  end

  defp close(%Step{name: "review_gate", ended_at: nil} = step, task, %{submitted: true} = claim),
    do: close_gate(step, task, claim.gate_open)

  defp close(step, _task, _claim), do: step

  defp close_gate(%Step{status: :pending} = step, task, true),
    do: %{step | status: :current, started_at: task.review_requested_at}

  defp close_gate(step, %{status: :completed, reviewed_at: %DateTime{} = reviewed_at} = task, _),
    do: %{
      step
      | status: :done,
        started_at: step.started_at || task.review_requested_at,
        ended_at: reviewed_at
    }

  defp close_gate(step, _task, _gate_open), do: step

  # Filling a later step leaves an earlier one that never reported its end
  # behind. Steps has already settled the ones it was given (`reported`), where a
  # later step can be done from an earlier round.
  defp settle(steps, reported) do
    filled = for step <- steps, step.status != :pending, step not in reported, do: step.name

    steps
    |> Enum.reverse()
    |> Enum.map_reduce(false, fn step, passed ->
      {leave_behind(step, passed), passed or step.name in filled}
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  defp leave_behind(%Step{status: :current} = step, true), do: %{step | status: :done}
  defp leave_behind(step, _passed), do: step
end
