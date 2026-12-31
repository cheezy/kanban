defmodule Kanban.AgentActivity.Liveness do
  @moduledoc """
  The signal light of one held task: Waiting for you, Failed, Active, Quiet or
  Silent (Live Agent View design, section 10.1; section 13.1).

  Every reader of the light computes it here, so the wall's tiles, the
  counts, the status filter and the live panel cannot disagree. It is pure:
  it reads the task map it is given, the thresholds and `now`, and never
  reads configuration or the clock. `Kanban.Agents.signal_thresholds/0` is
  the one reader of the thresholds.

  The rules it holds once:

    * `signal_state/3`, the state itself.
    * `heartbeat?/1`: whether the claim has sent a heartbeat. A claim's own
      write is not one.
    * `last_signal/1`: when a heartbeating task last showed life.
    * `failed?/1`: whether a hook outcome is Failed.
    * `waiting?/2`: whether the agent waits for its user, so that its silence
      counts neither as Silent nor as stuck.
    * `user_wait/2`: what it waits for and since when, for a page to show.
    * `stalls_at/3`: when it goes Silent or Stuck if nothing more is heard.
    * `gone_quiet?/3`: whether a signal received now ends a Quiet or a Silent.
  """

  alias Kanban.AgentActivity.Steps
  alias Kanban.AgentActivity.UserWait
  alias Kanban.Agents

  @type state :: :waiting_for_you | :active | :quiet | :silent | :failed

  @type thresholds :: %{
          required(:active_minutes) => pos_integer(),
          required(:silent_minutes) => pos_integer(),
          optional(atom()) => term()
        }

  @doc """
  The signal state of `task` before `now`, a `NaiveDateTime` or `DateTime`
  in UTC, with `thresholds` from `Kanban.Agents.signal_thresholds/0`.

  `task` is a task map with its `column` and, where it has them,
  `claimed_at`, `last_signal_at`, `reviewed_at`, `returned_to_doing_at`,
  `claim_expires_at`, `user_wait_kind` and `last_hook_outcome` (the latest hook
  outcome of the claim, `Kanban.Agents.HookOutcome`). Any of those but `column`
  may be missing and counts as nil. In order of precedence:

    * `:waiting_for_you`: the agent of a task in Doing waits for its user
      (`user_wait/2`). Nothing goes on until the user acts, so it comes before a
      failed hook, and a wait in the claim's own second counts too.
    * `nil`: the claim has sent no heartbeat (`heartbeat?/1`), as with a
      legacy agent, whatever its hooks did. It keeps the stuck threshold
      that `Kanban.Agents.Roster.stuck_task?/2` applies.
    * `:failed`: the latest hook outcome failed or timed out and no newer
      attempt has started (`failed?/1`), in Doing or Review.
    * `:silent`: only for a task in Doing, whose `last_signal/1` is more than
      `silent_minutes` old. A task in Review waits on a person and is never
      silent.
    * `:active`: the last signal is less than `active_minutes` old, or later
      than `now`, as clock skew can make it.
    * `:quiet`: otherwise, from exactly `active_minutes` to exactly
      `silent_minutes`, or for as long as the task waits on a person in Review.
  """
  @spec signal_state(map(), thresholds(), NaiveDateTime.t() | DateTime.t()) :: state() | nil
  def signal_state(task, thresholds, now) do
    now = naive(now)

    cond do
      user_wait(task, now) -> :waiting_for_you
      not heartbeat?(task) -> nil
      failed?(Map.get(task, :last_hook_outcome)) -> :failed
      silent?(task, thresholds, now) -> :silent
      newer_than?(last_signal(task), now, thresholds.active_minutes) -> :active
      true -> :quiet
    end
  end

  @doc """
  True when `outcome` (from `Kanban.AgentActivity.Steps.latest_hook_outcome/3`)
  failed or timed out, so no newer attempt of any hook has started. A newer
  attempt that is running, and no outcome at all, are not failed.
  """
  @spec failed?(Steps.hook_outcome() | nil) :: boolean()
  def failed?(%{state: "failed"}), do: true
  def failed?(_outcome), do: false

  @doc """
  Whether the task's current claim has sent a heartbeat. The claim writes the
  same instant to `claimed_at` (seconds) and `last_signal_at` (microseconds),
  so a non-nil `last_signal_at` alone is not a heartbeat: only a signal in a
  later second than the claim counts, comparing both truncated to the second.
  Also the rule behind `Kanban.Agents.Roster`'s stuck threshold.
  """
  @spec heartbeat?(map()) :: boolean()
  def heartbeat?(task) do
    case {Map.get(task, :last_signal_at), Map.get(task, :claimed_at)} do
      {nil, _claimed_at} -> false
      {_signal, nil} -> false
      {signal, claimed_at} -> signal |> second() |> NaiveDateTime.after?(second(claimed_at))
    end
  end

  @doc """
  Whether the agent of `task`, a task in Doing, waits for its user at `now`, by
  the rule of `Kanban.AgentActivity.UserWait.current/2`: a wait is stored and the
  claim's last second has not passed. Nothing clears a wait when its claim runs
  out, so from then on the task is judged by its last signal again.
  """
  @spec waiting?(map(), NaiveDateTime.t() | DateTime.t()) :: boolean()
  def waiting?(task, now) do
    # A roster map or a `%Task{}`, and a map may lack either key.
    expires_at = Map.get(task, :claim_expires_at)
    Map.get(task, :user_wait_kind) != nil and claimed?(expires_at, now)
  end

  @doc """
  The wait of `task` for its user that is on at `now`, or nil: the task is in Doing
  and `waiting?/2` is true. The one source of what a page shows of a wait, by the
  rule its light goes by. `started_at` is nil for a map without the start time.
  """
  @spec user_wait(map(), NaiveDateTime.t() | DateTime.t()) ::
          %{kind: UserWait.kind(), started_at: DateTime.t() | nil} | nil
  def user_wait(task, now) do
    if waiting?(task, now) and Agents.doing?(task),
      do: %{kind: task.user_wait_kind, started_at: Map.get(task, :user_wait_started_at)}
  end

  defp claimed?(nil, _now), do: true

  defp claimed?(expires_at, now),
    do: expires_at |> second() |> NaiveDateTime.compare(second(now)) != :lt

  @doc """
  When time alone next makes `task` Silent or Stuck, by the rule of
  `Kanban.Agents.Roster.stuck_task?/2`, which holds for every Silent task too, or
  nil when it will not. That is `silent_minutes` after its `last_signal/1`, or for
  a claim with no heartbeat `stuck_minutes` after its last activity. While its agent
  waits for its user it is the end of the claim, as the wait ends then and the task
  is judged by its last signal again.

  A second is added, as the rule compares whole seconds. A time that has passed at
  `now` is nil: a reader that sets a timer for it would set one again and again.
  """
  @spec stalls_at(map(), thresholds(), NaiveDateTime.t() | DateTime.t()) :: DateTime.t() | nil
  def stalls_at(task, thresholds, now) do
    with true <- Agents.doing?(task),
         %NaiveDateTime{} = limit <- limit(task, thresholds, now),
         at = NaiveDateTime.add(limit, 1, :second),
         true <- NaiveDateTime.after?(at, naive(now)) do
      DateTime.from_naive!(at, "Etc/UTC")
    else
      _never_or_already -> nil
    end
  end

  defp limit(task, thresholds, now) do
    cond do
      waiting?(task, now) -> claim_end(task)
      heartbeat?(task) -> minutes_after(last_signal(task), thresholds.silent_minutes)
      true -> task |> Agents.task_recency() |> naive() |> minutes_after(thresholds.stuck_minutes)
    end
  end

  # nil for a claim with no end, whose wait lasts until the agent ends it.
  defp claim_end(task), do: if(at = Map.get(task, :claim_expires_at), do: second(at))

  defp minutes_after(stamp, minutes), do: NaiveDateTime.add(stamp, minutes * 60, :second)

  @doc """
  The earliest `stalls_at` (`stalls_at/3`) of the tasks `agents` hold, or nil. An
  open view reads its agents again then.
  """
  @spec next_stall_at([map()]) :: DateTime.t() | nil
  def next_stall_at(agents) when is_list(agents) do
    agents
    |> Enum.flat_map(& &1.current_tasks)
    |> Enum.map(&Map.get(&1, :stalls_at))
    |> Enum.reject(&is_nil/1)
    |> Enum.min(DateTime, fn -> nil end)
  end

  @doc """
  When a heartbeating task last showed life: its newest signal, its verdict
  (`reviewed_at`) or its last move from Review back to Doing
  (`returned_to_doing_at`), whichever is latest, so time spent waiting on a
  human in Review never counts as the agent's silence, even when the task goes
  back long after its verdict or with none. nil when the task has none of them.
  """
  @spec last_signal(map()) :: NaiveDateTime.t() | nil
  def last_signal(task) do
    [:last_signal_at, :reviewed_at, :returned_to_doing_at]
    |> Enum.map(&Map.get(task, &1))
    |> Enum.reject(&is_nil/1)
    |> Enum.map(&naive/1)
    |> newest()
  end

  @doc """
  Whether `task`, as it was before a signal received at `now`, had gone Quiet or
  Silent, so that the signal changes its light. False for a claim with no heartbeat
  yet, and while the agent waits for its user, when no signal changes the light. A
  failed hook is not looked at, so it may be true for a task whose light is Failed.

  A last signal exactly `active_minutes` old still counts as Active here: only one
  older than that ends a Quiet. `signal_state/3` turns Quiet at that same instant,
  so the two differ for that one microsecond and no longer.
  """
  @spec gone_quiet?(map(), thresholds(), NaiveDateTime.t() | DateTime.t()) :: boolean()
  def gone_quiet?(task, thresholds, now) do
    now = naive(now)

    heartbeat?(task) and user_wait(task, now) == nil and
      (older_than?(last_signal(task), now, thresholds.active_minutes) or
         silent?(task, thresholds, now))
  end

  defp newest([]), do: nil
  defp newest(stamps), do: Enum.max(stamps, NaiveDateTime)

  defp silent?(task, %{silent_minutes: minutes}, now),
    do: Agents.doing?(task) and older_than?(last_signal(task), now, minutes)

  defp older_than?(stamp, now, minutes),
    do: NaiveDateTime.compare(stamp, cutoff(now, minutes)) == :lt

  defp newer_than?(stamp, now, minutes),
    do: NaiveDateTime.compare(stamp, cutoff(now, minutes)) == :gt

  defp cutoff(now, minutes), do: NaiveDateTime.add(now, -minutes * 60, :second)

  defp second(stamp), do: stamp |> naive() |> NaiveDateTime.truncate(:second)

  defp naive(%NaiveDateTime{} = stamp), do: stamp
  defp naive(%DateTime{} = stamp), do: DateTime.to_naive(stamp)
end
