defmodule Kanban.Agents.LivePanel.Cards do
  @moduledoc """
  The task cards of `Kanban.Agents.LivePanel`: the panel's current tasks and
  the replay of a past one are built here, so both have the same shape.

  Every read is one query for all the cards, however many there are, and goes
  through the viewer's scope. A task that can no longer be read gets no card.
  A goal the viewer cannot see leaves both the goal and its target out, even
  though the task itself is visible.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.ActivityPayload
  alias Kanban.AgentActivity.Liveness
  alias Kanban.AgentActivity.Steps
  alias Kanban.Agents
  alias Kanban.Agents.LivePanel.Queries
  alias Kanban.Agents.LivePanel.Tracker
  alias Kanban.Agents.Rollup
  alias Kanban.Targets
  alias Kanban.Targets.Statuses

  @typedoc """
  One card to build: the roster's projected `task`, the claim to show as a
  `Tracker.window/0`, whether that claim has `ended`, and the `actor` that
  holds or held it, which may be a subagent's name. `waiting_since`,
  `failed` and `user_wait` are the roster's own for a current task; a replay
  leaves them out: `failed` then comes from its events, and it waits for no one.
  """
  @type entry :: %{
          required(:task) => map(),
          required(:window) => Tracker.window(),
          required(:ended) => boolean(),
          required(:actor) => String.t() | nil,
          optional(:fields) => map()
        }

  @type card :: %{
          task: %{
            id: integer(),
            board_id: integer(),
            identifier: String.t(),
            title: String.t(),
            column: String.t(),
            status: atom(),
            complexity: atom() | nil,
            key_file_count: non_neg_integer(),
            needs_review: boolean(),
            assigned_to_id: integer() | nil,
            claimed_at: DateTime.t() | nil,
            claim_expires_at: DateTime.t() | nil,
            completed_at: DateTime.t() | nil
          },
          goal: Queries.goal() | nil,
          target: %{id: integer(), name: String.t(), status: atom()} | nil,
          via: String.t() | nil,
          steps: [Steps.Step.t()],
          hooks: [Steps.hook_run()],
          log: [ActivityEvent.t() | ActivityPayload.t()],
          source: :events | :workflow_steps,
          live_reporting: boolean(),
          waiting_since: DateTime.t() | nil,
          failed: boolean(),
          user_wait: map() | nil
        }

  @typedoc "What `read/3` read: the tasks' details by task id and their goals by goal id."
  @type reads :: %{details: %{integer() => map()}, goals: %{integer() => map()}}

  @doc """
  What the cards of `tasks` show beyond the roster's own projection: their
  details and their goals with targets. `now`, in the viewer's time zone,
  dates the target statuses. No query runs for an empty list.
  """
  @spec read(Scope.t(), [map()], DateTime.t()) :: reads()
  def read(_scope, [], _now), do: %{details: %{}, goals: %{}}

  def read(%Scope{} = scope, tasks, now) do
    %{
      details: Queries.details(scope, Enum.map(tasks, & &1.id)),
      goals: scope |> Queries.goals(goal_ids(tasks)) |> with_targets(scope, now)
    }
  end

  @doc """
  One card per entry, in order, from `reads` (`read/3`). `events` are the
  events of the entries' tasks by task id: stored ones
  (`Kanban.AgentActivity.list_for_tasks/2`) or broadcast ones
  (`Kanban.AgentActivity.ActivityPayload`). Pure.
  """
  @spec build_all([entry()], %{integer() => [map()]}, reads()) :: [card()]
  def build_all(entries, events, %{details: details, goals: goals}) do
    for %{task: %{id: id, parent_id: goal_id}} = entry <- entries, detail = details[id] do
      card(entry, detail, goals[goal_id], Map.get(events, id, []))
    end
  end

  defp goal_ids(tasks), do: for(%{parent_id: id} <- tasks, id != nil, uniq: true, do: id)

  # Each goal the viewer can see, with its target when it has an active one.
  # The target comes with its status or not at all.
  defp with_targets(goals, scope, now) do
    targets = Targets.goal_targets(scope, Map.keys(goals))
    statuses = Statuses.for_ids(scope, for({_id, %{target: t}} <- targets, do: t.id), now)

    Map.new(goals, fn {id, goal} ->
      {id, %{goal: goal, target: target(targets[id], statuses)}}
    end)
  end

  defp target(nil, _statuses), do: nil

  defp target(%{target: target}, statuses) do
    case Map.fetch(statuses, target.id) do
      {:ok, status} -> Map.put(target, :status, status)
      :error -> nil
    end
  end

  defp card(%{task: task, window: window} = entry, detail, goal, events) do
    tracker = tracker(entry, detail, events)

    %{
      task: task_fields(task, detail, entry),
      via: via(entry.actor),
      live_reporting: live_reporting?(task, tracker, entry.ended)
    }
    |> Map.merge(goal || %{goal: nil, target: nil})
    |> Map.merge(tracker)
    |> Map.merge(entry[:fields] || past_fields(task, tracker.log, window))
  end

  # A held claim that lost its assignee can no longer report, and the roster
  # reads no step or hook outcome of it (`Kanban.AgentActivity`), so neither
  # does its card.
  defp tracker(%{task: task, ended: ended} = entry, detail, events) do
    events = if ended or task.assigned_to != nil, do: events, else: []
    task |> Map.merge(detail) |> Tracker.build(events, entry.window, ended)
  end

  # The expiry is the live claim's, so a past claim has none to show. The
  # assignee is who holds the task now; the Release dialog confirms it (D531).
  defp task_fields(task, detail, %{window: {claimed_at, _until}, ended: ended}) do
    %{
      id: task.id,
      board_id: detail.board_id,
      identifier: task.identifier,
      title: task.title,
      column: task.column.name,
      status: task.status,
      complexity: detail.complexity,
      key_file_count: detail.key_file_count,
      needs_review: task.needs_review == true,
      assigned_to_id: task.assigned_to && task.assigned_to.id,
      claimed_at: claimed_at,
      claim_expires_at: if(ended, do: nil, else: task.claim_expires_at),
      completed_at: task.completed_at
    }
  end

  defp via(actor) do
    case Rollup.split(actor) do
      {:ok, {_parent, subagent}} -> subagent
      :error -> nil
    end
  end

  # Decided here for a current card and a replay alike, so the two agree: an
  # event reported live or, for a claim still held, what the roster goes by
  # (`Kanban.Agents.TaskStep` and `Kanban.AgentActivity.Liveness.heartbeat?/1`):
  # a running step in Doing, or a heartbeat.
  defp live_reporting?(task, tracker, ended) do
    Enum.any?(tracker.log, &Tracker.live?/1) or
      (not ended and (Liveness.heartbeat?(task) or running_step?(task, tracker)))
  end

  defp running_step?(task, tracker),
    do: Agents.doing?(task) and Enum.any?(tracker.steps, &(&1.status == :current))

  defp past_fields(task, log, {claimed_at, _until} = window) do
    opts = [returned_at: Tracker.returned_at(task, window)]

    %{
      waiting_since: nil,
      user_wait: nil,
      failed: log |> Steps.latest_hook_outcome(claimed_at, opts) |> Liveness.failed?()
    }
  end
end
