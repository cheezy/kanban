defmodule Kanban.Agents.LatestActivity do
  @moduledoc """
  The wall's Latest activity list (Live Agent View design, section 8): what the
  viewer's agents did last, newest first, at most `limit/0` entries.

  Pure: `merge/2` builds the list from what the page has already read, and
  `add/3` puts one broadcast event into it. Neither queries.

  ## Two sources

    * **Stored step and hook events**, the rows of
      `Kanban.AgentActivity.list_latest/2`. A skipped step is not listed.
    * **Task moments**, from the loaded tasks' own times: a claim
      (`claimed_at`), a move to Review (`review_requested_at`) and a completion
      (`completed_at`). An agent that does not report live has these, and the
      hook outcomes stored from its `*_result` payloads.

  A claim and a completion always come from the task, never from a step event
  (`moment_steps/0`), so each appears once whether or not the agent also
  reported it. For a task that needs review, submitting it is the move to
  Review and its approval is the completion. A task that needs no review
  passes through Review as it completes, and shows only the completion.

  ## Who an entry names

  The agent the work counts under, a subagent under its parent
  (`Kanban.Agents.Rollup`). An event names the agent that sent it, else the
  task's claimer, else "Unknown", as `Kanban.Tasks.AgentName` stores a missing
  name. A move to Review names the agent whose task it is, even when a person
  dragged the card: a drag records no one. A move to Review from before the
  current claim names only the agent recorded as the completer, never the
  claimer. A moment of a task no agent claimed or completed is not listed.

  ## Order

  Newest first. At equal times a completion comes first, then a move to Review,
  then an event, then a claim, and the higher id first within a kind, so the
  order is the same on every refresh.

  A task's own times hold whole seconds and an event's microseconds, and an
  outcome in a completion's payload is stored after the completion. So an event
  that ran before its task's completion or move to Review can have the later
  time. It sorts as if at that moment, below it, and keeps its own time
  (`position/2`). A claim sorts by the microsecond the claim history has for it,
  and a move to Review never above the completion that ended it, as
  `Kanban.Tasks.ReviewStamp` can stamp it a second ahead. Which events ran before:

    * The steps up to `after_doing`, when their time is in the moment's second.
    * `after_doing` and `before_review` from a payload, at any later time in the
      same round of work: the request that completed the task reported them. A
      live `before_review` keeps its time, as Claude Code runs it after the
      completion.
    * A live `after_doing`, at any later time in the same round, for a completion:
      an agent's clock can be ahead. For a move to Review it has to be in the same
      second. The next round's comes later too, and an open page does not know
      that changes were requested until it reads the tasks again.

  `after_review` and `after_goal` run after the completion and keep their times.
  """

  alias Kanban.AgentActivity.ActivityPayload
  alias Kanban.AgentActivity.LatestEvents
  alias Kanban.AgentActivity.Steps.Rounds
  alias Kanban.Agents
  alias Kanban.Agents.Claims
  alias Kanban.Agents.Rollup
  alias Kanban.Tasks.AgentName

  @limit 10
  # Enough for a full list when up to @limit of the events read sort lower.
  @read_limit 2 * @limit
  @moment_steps ~w(claim complete)
  @outcome_states ~w(finished failed)
  @steps_before ~w(before_doing explorer planner implementation reviewer after_doing)
  @reported_with_completion ~w(after_doing before_review)
  # A time after every listed event's, however far ahead an agent's clock is.
  @after_all ~U[9999-12-31 23:59:59.999999Z]
  @ranks %{complete: 0, review: 1, event: 2, claim: 3}

  @type kind :: :claim | :event | :review | :complete

  @typedoc """
  One entry. `id` is unique in the list: the kind with the event's or the
  task's id. The task is the goal for an `after_goal` outcome. The last seven
  fields are the event's, nil for a task moment.
  """
  @type entry :: %{
          id: {kind(), integer()},
          kind: kind(),
          at: DateTime.t(),
          name: String.t(),
          owner_key: String.t(),
          task_id: integer(),
          identifier: String.t(),
          title: String.t(),
          step: String.t() | nil,
          state: String.t() | nil,
          attempt: integer() | nil,
          duration_ms: integer() | nil,
          reason_code: String.t() | nil,
          failed_command: String.t() | nil,
          source: String.t() | nil
        }

  @doc "The most entries the list holds."
  @spec limit() :: pos_integer()
  def limit, do: @limit

  @doc """
  The most events to read for the list. It is more than `limit/0`, as an event
  can sort below its stored time and make room for an older one.
  """
  @spec read_limit() :: pos_integer()
  def read_limit, do: @read_limit

  @doc "The steps shown from the task's own times, so never from an event."
  @spec moment_steps() :: [String.t()]
  def moment_steps, do: @moment_steps

  @doc """
  The list for `rows`, from `Kanban.AgentActivity.list_latest/2`, and the
  loaded `tasks` in the shape of `Kanban.Agents.fetch_tasks/1`
  (`Kanban.Agents.LiveRoster`'s `roster_tasks`).
  """
  @spec merge([LatestEvents.row()], [map()]) :: [entry()]
  def merge(rows, tasks) do
    events = for row <- rows, listed?(row), do: event_entry(row)

    newest(events ++ Enum.flat_map(tasks, &moments/1), tasks)
  end

  @doc """
  `entries` with a broadcast event (`Kanban.AgentActivity.ActivityPayload`) in
  its place, whatever order events arrive in. An event already listed, or one
  `merge/2` would not list, changes nothing.

  A hook run has one outcome, as the store keeps it
  (`Kanban.AgentActivity.ResultOutcomes`): a live outcome replaces the one from
  a `*_result` payload in the same round of work, and such an outcome is not added
  beside a live one. The store accepts an outcome only for the current round, so
  only the listed one's time is checked: the event's own is the agent's clock.
  `tasks` are the loaded tasks, read for the round (the claim and the last return
  from Review to Doing, `Kanban.AgentActivity.Steps.Rounds`) and for the order; for a
  task not among them
  every listed outcome counts as the current round's, and each event sorts by its
  own time.
  """
  @spec add([entry()], ActivityPayload.t(), [map()]) :: [entry()]
  def add(entries, payload, tasks) do
    entry = event_entry(payload)

    if listed?(payload) and not Enum.any?(entries, &(&1.id == entry.id)),
      do: put(entries, entry, tasks),
      else: entries
  end

  defp put(entries, entry, tasks) do
    round = round_now(entries, entry, tasks)
    replaced = for listed <- round, replaces?(entry, listed), do: listed.id

    if Enum.any?(round, &replaces?(&1, entry)),
      do: entries,
      else: newest([entry | Enum.reject(entries, &(&1.id in replaced))], tasks)
  end

  defp listed?(%{state: "skipped"}), do: false
  defp listed?(%{step: step}), do: step not in @moment_steps

  # Whether `live` is the live outcome of the hook run that `result` reports
  # from a payload.
  defp replaces?(
         %{source: "live", state: state, task_id: task_id, step: step},
         %{source: "result_payload", task_id: task_id, step: step}
       )
       when state in @outcome_states,
       do: true

  defp replaces?(_live, _result), do: false

  # The listed steps of the round that `entry`, the last event stored, is in.
  defp round_now(entries, %{task_id: task_id, step: step}, tasks) do
    task = Enum.find(tasks, %{claimed_at: nil, returned_to_doing_at: nil}, &(&1.id == task_id))

    steps =
      for %{task_id: ^task_id, step: listed} = entry <- entries,
          listed != nil,
          do: Map.put(entry, :occurred_at, entry.at)

    Rounds.beside(
      steps,
      %{step: step, occurred_at: @after_all},
      task.claimed_at,
      task.returned_to_doing_at
    )
  end

  defp newest(entries, tasks) do
    by_id = Map.new(tasks, &{&1.id, &1})

    entries |> Enum.sort_by(&position(&1, by_id[&1.task_id])) |> Enum.take(@limit)
  end

  # One key per entry, from the entry and its own task alone, so the order does
  # not depend on what else is listed or on the order of arrival.
  defp position(%{id: {kind, id}, at: at} = entry, task) do
    {descending(sort_time(entry, task)), Map.fetch!(@ranks, kind), descending(at), -id}
  end

  defp descending(at), do: -DateTime.to_unix(at, :microsecond)

  defp sort_time(%{at: at}, nil), do: at

  defp sort_time(%{kind: :event} = entry, task),
    do: Enum.min([entry.at | moments_after(entry, task)], DateTime)

  # At its own second when the task was also finished in it: that moment has no
  # finer time to come after.
  defp sort_time(%{kind: :claim, at: at}, %{claim_recorded_at: %DateTime{} = recorded} = task) do
    if same_second?(recorded, at) and
         not Enum.any?([review_at(task), task.completed_at], &same_second?(&1, at)),
       do: recorded,
       else: at
  end

  defp sort_time(%{kind: :review, at: at}, %{completed_at: %DateTime{} = completed_at}),
    do: Enum.min([at, completed_at], DateTime)

  defp sort_time(%{at: at}, _task), do: at

  defp same_second?(nil, _at), do: false
  defp same_second?(time, at), do: DateTime.diff(time, at, :microsecond) in 0..999_999

  defp moments_after(entry, task) do
    for {_kind, at} = moment <- [review: review_at(task), complete: task.completed_at],
        at != nil,
        ran_before?(entry, moment, task),
        do: at
  end

  defp ran_before?(%{source: "result_payload", step: step, at: at}, {_kind, moment}, task)
       when step in @reported_with_completion,
       do: not started_again?(task, moment, at)

  defp ran_before?(%{step: "after_doing", at: at}, {:complete, moment}, task),
    do: not started_again?(task, moment, at)

  defp ran_before?(%{step: step, at: at}, {_kind, moment}, _task) when step in @steps_before,
    do: DateTime.before?(at, DateTime.add(moment, 1, :second))

  defp ran_before?(_entry, _moment, _task), do: false

  # Whether a new round of work, by a later claim or a request for changes,
  # started between `moment` and `at`, in a later second than `moment`'s.
  defp started_again?(task, moment, at) do
    Enum.any?([task.claimed_at, task.returned_to_doing_at], fn start ->
      start != nil and DateTime.diff(start, moment, :microsecond) >= 1_000_000 and
        not DateTime.before?(at, start)
    end)
  end

  defp event_entry(event) do
    {name, owner_key} = sender(event)

    %{
      id: {:event, event.id},
      kind: :event,
      at: event.occurred_at,
      name: name,
      owner_key: owner_key,
      task_id: event.task_id,
      identifier: event.identifier,
      title: event.title,
      step: event.step,
      state: event.state,
      attempt: event.attempt,
      duration_ms: event.duration_ms,
      reason_code: event.reason_code,
      failed_command: event.failed_command,
      source: event.source
    }
  end

  # The event's own name and owner come before the task's, so an old event is
  # not credited to a later claimer. A payload's `name` is the task's claimer
  # instead, so it is not read here.
  defp sender(event) do
    owner_id = event.owner_id || event.assigned_to_id

    Rollup.rolled_identity({
      AgentName.sanitize(event.agent_name || event.claimed_by_agent),
      Agents.owner_key_for_owner(owner_id && %{id: owner_id})
    })
  end

  defp moments(task) do
    claimer = Claims.recorded_claimer(task)
    completer = Claims.completer(task)

    [
      moment(:claim, task, task.claimed_at, claimer || completer),
      moment(:review, task, review_at(task), completer || submitter(task, claimer)),
      moment(:complete, task, task.completed_at, completer || claimer)
    ]
    |> Enum.reject(&is_nil/1)
  end

  # A task reopened after it was completed keeps the time it last went to Review
  # but no completer (`Kanban.Tasks.Reopening`). Whoever claimed it since did not
  # submit it then.
  defp submitter(%{claimed_at: %DateTime{} = claimed_at} = task, claimer) do
    submitted_at = review_at(task)
    if submitted_at && DateTime.before?(submitted_at, claimed_at), do: nil, else: claimer
  end

  defp submitter(_task, claimer), do: claimer

  # Completing a task that needs no review stamps both times.
  defp review_at(%{needs_review: true} = task), do: task.review_requested_at
  defp review_at(%{completed_at: nil} = task), do: task.review_requested_at
  defp review_at(_completed), do: nil

  defp moment(_kind, _task, nil, _identity), do: nil
  defp moment(_kind, _task, _at, nil), do: nil

  defp moment(kind, task, at, identity) do
    {name, owner_key} = Rollup.rolled_identity(identity)

    %{
      id: {kind, task.id},
      kind: kind,
      at: at,
      name: name,
      owner_key: owner_key,
      task_id: task.id,
      identifier: task.identifier,
      title: task.title,
      step: nil,
      state: nil,
      attempt: nil,
      duration_ms: nil,
      reason_code: nil,
      failed_command: nil,
      source: nil
    }
  end
end
