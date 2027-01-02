defmodule Kanban.Agents.Claims do
  @moduledoc """
  Who holds a task right now (W3170): the claimer-attribution rules of
  `Kanban.Agents.Roster` and the modules beside it.

  A task in Doing or Review belongs to the agent that claimed it,
  `claimed_by_agent`, under the human it was claimed for, `assigned_to`. Only
  when `claimed_by_agent` is nil (a task claimed before the column existed, or
  one moved by hand) does it fall back to the agent that created or completed
  it, the rule the roster used before.

  `claimed_by_agent` is read for unarchived Doing and Review tasks only. A task
  in Done keeps its claimer as history, and that is never current work, so
  every function here ignores it outside those two columns.

  These are display rules, never authorization: no access decision reads
  `claimed_by_agent`.
  """

  alias Kanban.Agents
  alias Kanban.Agents.HookOutcome
  alias Kanban.Agents.Rollup
  alias Kanban.Agents.TaskStep

  @doc """
  Whether a task is a live claim: unarchived, in Doing or Review, and carrying
  a `claimed_by_agent`. The single place that decides when `claimed_by_agent`
  counts. Maps without the key (older projections) are not live claims.
  """
  @spec active_claim?(map()) :: boolean()
  def active_claim?(task) do
    is_binary(Map.get(task, :claimed_by_agent)) and Agents.unarchived?(task) and
      (Agents.doing?(task) or Agents.in_review?(task))
  end

  @doc """
  Whether the agent identity `{name, owner_key}` is the live claimer of a
  task: the task is a live claim, its `claimed_by_agent` is `name`, and its
  `assigned_to` owner has `owner_key`.
  """
  @spec claimed_by?(map(), {String.t(), String.t()}) :: boolean()
  def claimed_by?(task, {name, owner_key}) do
    active_claim?(task) and task.claimed_by_agent == name and claim_owner_key(task) == owner_key
  end

  defp claim_owner_key(task), do: task |> claim_owner_map() |> Agents.owner_key_for_owner()

  @doc """
  Whether the agent identity holds a task as current work. A live claim
  belongs to its claimer alone; any other task falls back to the agent that
  created or completed it.
  """
  @spec holds?(map(), {String.t(), String.t()}) :: boolean()
  def holds?(task, identity) do
    if active_claim?(task),
      do: claimed_by?(task, identity),
      else: created_or_completed_by?(task, identity)
  end

  @doc """
  Whether an agent is shown to hold a task that nobody has claimed: unclaimed work in
  Doing or Review that an agent created or completed, the fallback of `holds?/2`. The
  task needs its `column` loaded. Archived work counts too, so that a change which
  archives or restores such a task can be told apart from one that shows nowhere.
  """
  @spec held_unclaimed?(map()) :: boolean()
  def held_unclaimed?(%{type: :goal}), do: false

  def held_unclaimed?(task) do
    task.claimed_by_agent == nil and agents_work?(task) and
      (Agents.doing?(task) or Agents.in_review?(task))
  end

  @doc "Whether an agent created or completed a task."
  @spec agents_work?(map()) :: boolean()
  def agents_work?(task), do: (task.created_by_agent || task.completed_by_agent) != nil

  @doc """
  Whether an identity created or completed a task, the owner matching on that
  side: the attribution rule from before claims, and the fallback for a task
  with no live claim.
  """
  @spec created_or_completed_by?(map(), {String.t(), String.t()}) :: boolean()
  def created_or_completed_by?(task, {name, owner_key}) do
    (task.created_by_agent == name and owner_key_of(task.created_by) == owner_key) or
      (task.completed_by_agent == name and owner_key_of(task.completed_by) == owner_key)
  end

  defp owner_key_of(owner), do: owner |> Agents.to_owner_map() |> Agents.owner_key_for_owner()

  @doc """
  The identity `{name, owner_key}` of a task's live claimer, or nil when the
  task is not a live claim.
  """
  @spec claimer_identity(map()) :: {String.t(), String.t()} | nil
  def claimer_identity(task) do
    if active_claim?(task),
      do: {task.claimed_by_agent, claim_owner_key(task)}
  end

  @doc """
  The owner map of a task's `assigned_to` user (the human a claim was made
  for), or nil.
  """
  @spec claim_owner_map(map()) :: map() | nil
  def claim_owner_map(task), do: task |> Map.get(:assigned_to) |> Agents.to_owner_map()

  @doc """
  The identity recorded as a task's last claimer, whatever column the task is
  in now, or nil when none is recorded. This is history, for replaying a past
  task: use `claimer_identity/1` for who holds it now.
  """
  @spec recorded_claimer(map()) :: {String.t(), String.t()} | nil
  def recorded_claimer(%{claimed_by_agent: name} = task) when is_binary(name),
    do: {name, claim_owner_key(task)}

  def recorded_claimer(_task), do: nil

  @doc """
  The identity that completed a task, or nil when none is recorded.
  """
  @spec completer(map()) :: {String.t(), String.t()} | nil
  def completer(%{completed_by_agent: name, completed_by: owner}) when is_binary(name),
    do: {name, owner_key_of(owner)}

  def completer(_task), do: nil

  @doc """
  The name under which the rolled-up roster entry `identity` holds `task`, which
  may be a subagent's: its live claimer, else the agent that completed or
  created it, the fallback of `holds?/2`. Nil when the entry does not hold it.
  """
  @spec holder_name(map(), {String.t(), String.t()}) :: String.t() | nil
  def holder_name(task, identity) do
    if active_claim?(task),
      do: rolled_name([claimer_identity(task)], identity),
      else: rolled_name([completer(task), creator(task)], identity)
  end

  defp creator(%{created_by_agent: name, created_by: owner}) when is_binary(name),
    do: {name, owner_key_of(owner)}

  defp creator(_task), do: nil

  defp rolled_name(actors, identity) do
    Enum.find_value(actors, fn actor ->
      if actor && Rollup.rolled_identity(actor) == identity, do: elem(actor, 0)
    end)
  end

  @typedoc "One `current_tasks` entry of an agent, as `held_refs/3` builds it."
  @type entry :: %{
          required(:id) => integer(),
          required(:identifier) => String.t(),
          required(:title) => String.t(),
          required(:column) => :doing | :review,
          required(:parent_id) => integer() | nil,
          required(:board_id) => integer() | nil,
          required(:claimed_at) => DateTime.t() | nil,
          required(:via) => String.t() | nil,
          optional(:step) => String.t() | nil,
          optional(:step_started_at) => DateTime.t() | nil,
          optional(:live_reporting) => boolean(),
          optional(:waiting_since) => DateTime.t() | nil,
          optional(:awaiting_review) => boolean(),
          optional(:changes_requested) => boolean(),
          optional(:last_hook_outcome) => Kanban.AgentActivity.Steps.hook_outcome() | nil,
          optional(:failed) => boolean(),
          optional(:user_wait) => map() | nil,
          optional(:stalls_at) => DateTime.t() | nil
        }

  @doc """
  The tasks an agent holds, each as the task paired with its `current_tasks`
  entry (the roster reads the entries; `Kanban.Agents.LivePanel` also shows
  more of the task than an entry carries): unarchived Doing and
  Review tasks, Doing first, newest activity first within each column and the
  newest id first among tasks last active in the same second. Each entry
  carries its `claimed_at`, nil for a task its creator holds without a claim,
  its `parent_id`, the goal it belongs to or nil, and its `board_id`, nil when
  the task was loaded without it.

  Given the step states of `Kanban.Agents.TaskStep.states/1` (the `/agents`
  roster), each entry also carries `TaskStep.fields/3`: `step`,
  `step_started_at`, `live_reporting` and, for a Review task, `waiting_since`,
  `awaiting_review` and `changes_requested`. A Review task has a step only when its claim
  sent a heartbeat.
  Given the hook outcomes of `Kanban.Agents.HookOutcome.outcomes/1`, each entry
  also carries `HookOutcome.fields/2`: `last_hook_outcome` and `failed`.
  Without states and outcomes (`nil`) the entries are the base keys above,
  with the task's `id` and `via`, the subagent that holds the claim (nil for a
  claim the agent holds itself). The roster adds each entry's `signal`,
  `stuck`, `stalls_at` and `user_wait` (`Kanban.Agents.Roster`).
  """
  @spec held_refs([map()], TaskStep.states() | nil, HookOutcome.outcomes() | nil) ::
          [{task :: map(), entry :: entry()}]
  def held_refs(held_tasks, states, outcomes) do
    held_tasks
    |> Enum.filter(&Agents.unarchived?/1)
    |> Enum.flat_map(&current_task_ref/1)
    |> Enum.sort_by(&sort_key/1)
    |> Enum.map(fn {_rank, _recency, task, _ref} = row ->
      {task, with_fields(row, states, outcomes)}
    end)
  end

  # The id breaks a tie, so tasks last active in the same second keep one order
  # from read to read.
  defp sort_key({rank, recency, task, _ref}), do: {rank, -recency, -task.id}

  defp with_fields({_rank, _recency, task, ref}, states, outcomes) do
    ref
    |> with_step(task, states)
    |> with_outcome(task, outcomes)
  end

  defp with_step(ref, _task, nil), do: ref
  defp with_step(ref, task, states), do: Map.merge(ref, TaskStep.fields(task, ref.column, states))

  defp with_outcome(ref, _task, nil), do: ref
  defp with_outcome(ref, task, outcomes), do: Map.merge(ref, HookOutcome.fields(task, outcomes))

  defp current_task_ref(task) do
    case column_of(task) do
      nil ->
        []

      column ->
        recency = task |> Agents.task_recency() |> to_unix()
        rank = if column == :doing, do: 0, else: 1

        ref = %{
          id: task.id,
          identifier: task.identifier,
          title: task.title,
          column: column,
          parent_id: Map.get(task, :parent_id),
          board_id: board_id(task),
          claimed_at: task.claimed_at,
          via: entry_via(task)
        }

        [{rank, recency, task, ref}]
    end
  end

  # The roster's fetch puts the board on the task itself, a loaded task has it
  # on its column.
  defp board_id(%{board_id: board_id}), do: board_id
  defp board_id(%{column: %{board_id: board_id}}), do: board_id
  defp board_id(_task), do: nil

  # The subagent a live claim was made by, from its `claimed_by_agent` name
  # ("Parent (subagent)"); nil for a claim made under the agent's own name.
  defp entry_via(task) do
    with true <- active_claim?(task),
         {:ok, {_parent, subagent}} <- Rollup.split(task.claimed_by_agent) do
      subagent
    else
      _ -> nil
    end
  end

  defp column_of(task) do
    cond do
      Agents.doing?(task) -> :doing
      Agents.in_review?(task) -> :review
      true -> nil
    end
  end

  defp to_unix(naive), do: naive |> DateTime.from_naive!("Etc/UTC") |> DateTime.to_unix()

  @doc """
  Merges the live claims into a task list, keeping each task once (by id), so
  a claim on a task older than the page's time range still reaches the
  roster.
  """
  @spec merge([map()], [map()]) :: [map()]
  def merge(tasks, claims) do
    seen = MapSet.new(tasks, & &1.id)
    tasks ++ Enum.reject(claims, &MapSet.member?(seen, &1.id))
  end
end
