defmodule Kanban.Agents.LivePanel do
  @moduledoc """
  The data of one agent's live panel
  (`docs/plans/LIVE-AGENT-VIEW-DESIGN.md`, sections 7 and 23, Phase 9): the
  same map for the panel inside `/agents`, its full page and the read-only
  replay of a past task.

    * `build/3` gives the header, one card per task the agent holds, and the
      tasks it completed earlier today.
    * `replay/3` gives one card for a past claim of one task.
    * `apply_events/2` puts broadcast events on a panel already built, from
      what that panel holds and with no query.
    * `release/2` takes a released task's card off a panel, with no query.
    * `not_working/1` takes every task off a panel, with no query.
    * `put_following/2` says whether the viewer follows the agent, with no query.

  ## Who may see what

  Everything is read through the viewer's scope, again on every call, so a
  viewer who loses a board loses the agents and tasks on it at the next call.
  The identity is what `KanbanWeb.AgentKey` decodes from a URL, and naming an
  agent never grants anything: an agent or task the viewer cannot see answers
  `:not_found`, exactly as one that does not exist does.

  ## Which agents have a panel

  Every agent of `Kanban.Agents.LiveRoster`, the older idle ones `/agents` folds
  away included, under its rolled-up identity: a subagent's work is on its parent's panel, with the subagent named
  in the card's `via`, and the subagent's own name is `:not_found`. So is a
  dormant agent. A dormant agent's past task can still be replayed, since a
  replay is about the task.

  `Kanban.Agents.LivePanel.Cards` builds the cards and
  `Kanban.Agents.LivePanel.Tracker` the step tracker, hooks list and log in
  each. `Kanban.Agents.LivePanel.Replay` finds the past claim of a replay. The
  number of queries never depends on how many tasks an agent holds.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.ActivityPayload
  alias Kanban.AgentActivity.HeldClaim
  alias Kanban.AgentActivity.Sessions
  alias Kanban.AgentFollows
  alias Kanban.Agents.Agent
  alias Kanban.Agents.Claims
  alias Kanban.Agents.HookOutcome
  alias Kanban.Agents.LivePanel.Cards
  alias Kanban.Agents.LivePanel.Replay
  alias Kanban.Agents.LiveRoster
  alias Kanban.Agents.Rollup
  alias Kanban.Agents.Roster
  alias Kanban.Agents.TaskStep
  alias Kanban.Tasks.TaskClaim
  alias Kanban.Timezone

  @default_timezone "Etc/UTC"
  # The largest id a bigint column can hold, and its number of digits.
  @max_task_id 9_223_372_036_854_775_807
  @max_task_id_digits 19

  @typedoc "An agent's rolled-up identity: its name and `Kanban.Agents`' owner key."
  @type identity :: {name :: String.t(), owner_key :: String.t()}

  @typedoc """
  `plugin` and `plugin_version` are those of the newest activity event of the
  tasks the panel shows, nil when none named them. `last_signal_at` is the
  newest signal of those tasks and of the agent's sessions between tasks;
  `signal` is the agent's light (`Kanban.Agents.Agent`, nil when no claim has
  sent a heartbeat); the other fields are the roster's. `success_rate` is nil
  for an agent none of whose tasks has been reviewed.
  """
  @type header :: %{
          name: String.t(),
          owner_key: String.t(),
          owner: map() | nil,
          plugin: String.t() | nil,
          plugin_version: String.t() | nil,
          last_signal_at: DateTime.t() | nil,
          last_active_at: NaiveDateTime.t() | nil,
          status: atom(),
          stuck: boolean(),
          failed: boolean(),
          signal: Kanban.AgentActivity.Liveness.state() | nil,
          via: [String.t()],
          between_tasks: [map()],
          today: non_neg_integer(),
          last_7d: non_neg_integer(),
          success_rate: float() | nil
        }

  @type past_task :: %{
          id: integer(),
          identifier: String.t(),
          title: String.t(),
          claimed_at: DateTime.t() | nil,
          completed_at: DateTime.t(),
          time_spent_minutes: integer() | nil
        }

  @typedoc """
  `following` is whether the viewer follows the agent (`Kanban.AgentFollows`).
  `released` is set by `release/2` and `not_working/1` alone.
  """
  @type t :: %{
          optional(:released) => true,
          header: header(),
          following: boolean(),
          cards: [Cards.card()],
          last_completed: past_task() | nil,
          earlier_today: [past_task()],
          source: source()
        }

  @typedoc """
  What `build/3` read, kept so that `apply_events/2` derives the panel again
  without reading: the roster's sets, the viewer's timezone, the stored events
  of the shown tasks, each held task's claim start, the cards' own reads and
  whether the viewer follows the agent.
  """
  @type source :: %{
          following: boolean(),
          sets: LiveRoster.sets(),
          timezone: String.t(),
          events: %{integer() => [map()]},
          starts: %{integer() => DateTime.t()},
          cards: Cards.reads()
        }

  @doc """
  The live panel of the agent `identity`, or `:not_found` when the viewer sees
  no such agent.

  `cards` has one entry per task the agent holds, in the roster's order.
  `last_completed` is the agent's newest completed task, only when it holds
  none. `earlier_today` lists what it completed today in the viewer's
  `:timezone` (an option, `"Etc/UTC"` by default), newest first; a task it
  holds is never in it. Both read the roster's tasks (`Kanban.Agents.ShownTasks`).

  A caller that already read the roster's sets passes them as `:sets`, and the
  panel covers what they hold: the result of `LiveRoster.fetch/2` for this same
  `scope`, of every board or of one.
  """
  @spec build(Scope.t() | nil, identity(), keyword()) :: {:ok, t()} | :not_found
  def build(scope, identity, opts \\ [])

  def build(%Scope{user: %User{}} = scope, {_name, _owner_key} = identity, opts) do
    timezone = Keyword.get(opts, :timezone, @default_timezone)
    sets = Keyword.get_lazy(opts, :sets, fn -> LiveRoster.fetch(scope) end)

    case LiveRoster.agent(sets, timezone, identity) do
      nil -> :not_found
      agent -> {:ok, panel(agent, read(scope, agent, sets, timezone))}
    end
  end

  def build(_scope, _identity, _opts), do: :not_found

  @doc """
  `panel` with broadcast activity events (`{:agent_activity, payload}`)
  applied, as a new `build/3` would show it but without a query: each event
  joins its task's log in order, and the tracker, hooks list, header and
  states follow. Events of tasks the agent does not hold change nothing.
  """
  @spec apply_events(t(), [ActivityPayload.t()]) :: t()
  def apply_events(%{source: source} = panel, payloads) do
    case Enum.filter(payloads, &on_panel?(panel, &1)) do
      [] -> panel
      own -> rebuild(panel, Enum.reduce(own, source, &add_event/2))
    end
  end

  @doc """
  `panel` as it stands now: its light and everything else that depends on the
  time, derived again from what `build/3` read and the latest `signals` the caller has
  (`Kanban.Agents.LatestSignals.read/2`), without a query. A session between tasks that
  has gone Silent leaves it. An agent that was only that is `not_working/1` from then on;
  any other that has left the roster since keeps the panel it had.
  """
  @spec refresh(t(), LiveRoster.signals()) :: t()
  def refresh(%{source: source} = panel, signals \\ %{tasks: %{}, sessions: %{}}) do
    source = %{source | sets: source.sets |> LiveRoster.put_signals(signals) |> drop_silent()}

    case {roster_agent(panel, source), panel.header.between_tasks} do
      {nil, []} -> panel
      {nil, _gone_silent} -> not_working(panel)
      {agent, _sessions} -> panel(agent, source)
    end
  end

  defp drop_silent(%{sessions: sessions} = sets),
    do: %{sets | sessions: Sessions.drop_silent(sessions, DateTime.utc_now())}

  @doc """
  `panel` after the viewer followed or unfollowed its agent, without a query.
  A later `apply_events/2` or `refresh/1` keeps it.
  """
  @spec put_following(t(), boolean()) :: t()
  def put_following(%{source: source} = panel, following),
    do: %{panel | following: following, source: %{source | following: following}}

  defp on_panel?(%{cards: cards, source: source}, %{task_id: task_id}),
    do: is_map_key(source.sets.claims, task_id) and Enum.any?(cards, &(&1.task.id == task_id))

  defp add_event(payload, %{sets: sets, events: events} = source) do
    claim = %{sets.claims[payload.task_id] | events: current_events(source, payload.task_id)}
    added = HeldClaim.add_event(claim, payload).events

    %{
      source
      | sets: LiveRoster.apply_event(sets, payload),
        events: Map.put(events, payload.task_id, added)
    }
  end

  # An earlier claim's events are not on the card, and must not decide which
  # of this claim's outcomes counts.
  defp current_events(%{sets: sets, events: events}, task_id) do
    claim_at = sets.claims[task_id].claim_at
    events |> Map.get(task_id, []) |> Enum.reject(&DateTime.before?(&1.occurred_at, claim_at))
  end

  defp rebuild(panel, source) do
    case roster_agent(panel, source) do
      nil -> panel
      agent -> panel(agent, source)
    end
  end

  defp roster_agent(%{header: header}, source),
    do: LiveRoster.agent(source.sets, source.timezone, {header.name, header.owner_key})

  @doc """
  One past claim of the task `task_id` by the agent `identity`, as a card in
  the shape of `build/3`'s, or `:not_found`.

  `task_id` may come straight from a URL: an integer or its decimal string,
  anything else is `:not_found`. So is a task the viewer cannot see, and one
  the agent neither claimed nor completed. The claim shown is the agent's
  last: the task's latest when the agent made it, else the one it completed or
  last reported on. `:timezone` dates the target's status.

  The tracker comes from the stored events; once retention has removed them,
  or for an agent that never sent any, it comes from the task's
  `workflow_steps` (`Kanban.Agents.LivePanel.Tracker`). When the agent still
  holds the task, the tracker can still have a current step; its
  `waiting_since` and `user_wait` are always nil here.
  """
  @spec replay(Scope.t() | nil, identity(), integer() | String.t(), keyword()) ::
          {:ok, Cards.card()} | :not_found
  defdelegate replay(scope, identity, task_id, opts \\ []), to: Replay

  defp identity(%Agent{name: name, owner_key: owner_key}), do: {name, owner_key}

  @doc """
  A task id a client sent, as an integer a bigint column can hold, or `:error`.
  """
  @spec parse_task_id(term()) :: {:ok, pos_integer()} | :error
  def parse_task_id(id) when is_integer(id) and id > 0 and id <= @max_task_id, do: {:ok, id}

  def parse_task_id(id) when is_binary(id) and byte_size(id) <= @max_task_id_digits do
    case Integer.parse(id) do
      {parsed, ""} when parsed > 0 and parsed <= @max_task_id -> {:ok, parsed}
      _other -> :error
    end
  end

  def parse_task_id(_id), do: :error

  @doc """
  `panel` with the task `task_id` released: its card is gone, without a query.

  A release clears the claim, so an agent with no other work leaves the roster
  and `build/3` no longer answers for it. The result, marked `released: true`,
  is what the page that released the task keeps showing: with no card left it
  says the agent is not working on a task, and `refresh/1` does not bring the
  card back. A later `build/3` replaces it. A task the panel has no card for
  changes nothing.
  """
  @spec release(t(), integer()) :: t()
  def release(%{cards: cards} = panel, task_id) do
    case Enum.reject(cards, &(&1.task.id == task_id)) do
      ^cards -> panel
      [] -> not_working(panel)
      kept -> without_card(panel, kept, task_id)
    end
  end

  @doc """
  `panel` for an agent that has left the roster, without a query: the agent is
  not working and has no card, last completed task or earlier task. Marked
  `released: true`, as `release/2` marks it.
  """
  @spec not_working(t()) :: t()
  def not_working(%{header: header, source: source} = panel) do
    Map.merge(panel, %{
      header: idle(header),
      cards: [],
      last_completed: nil,
      earlier_today: [],
      source: %{source | sets: LiveRoster.empty()},
      released: true
    })
  end

  defp without_card(%{source: source} = panel, kept, task_id) do
    sets = without_task(source.sets, task_id)
    Map.merge(panel, %{cards: kept, source: %{source | sets: sets}, released: true})
  end

  # Or a later refresh/1 would build the released card again.
  defp without_task(%{roster_tasks: tasks, claims: claims} = sets, task_id) do
    %{
      sets
      | roster_tasks: Enum.reject(tasks, &(&1.id == task_id)),
        claims: Map.delete(claims, task_id)
    }
  end

  defp idle(header) do
    %{
      header
      | status: :idle,
        stuck: false,
        failed: false,
        signal: nil,
        last_signal_at: nil,
        via: [],
        between_tasks: []
    }
  end

  # ---------------------------------------------------------------------------
  # Panel
  # ---------------------------------------------------------------------------

  # Every read the panel needs beyond the roster's sets.
  defp read(scope, agent, sets, timezone) do
    held = held(agent, sets)

    %{
      following: AgentFollows.following?(scope, identity(agent)),
      sets: sets,
      timezone: timezone,
      events: shown_events(scope, held, completed_tasks(agent, held, sets)),
      starts: held |> Enum.map(&task_id/1) |> TaskClaim.latest_claims(),
      cards:
        held
        |> Enum.map(&elem(&1, 0))
        |> then(&Cards.read(scope, &1, Timezone.local_now(timezone)))
    }
  end

  defp shown_events(scope, held, completed) do
    ids = held |> shown_tasks(completed) |> Enum.map(& &1.id)
    AgentActivity.list_for_tasks(scope, ids)
  end

  # Pure: the panel follows from what `read/4` read.
  defp panel(agent, %{sets: sets, events: events, timezone: timezone} = source) do
    held = held(agent, sets)
    completed = completed_tasks(agent, held, sets)
    shown = shown_tasks(held, completed)

    %{
      header: header(agent, shown, events),
      following: source.following,
      cards: agent |> entries(held, source) |> Cards.build_all(events, source.cards),
      last_completed: last_completed(held, shown),
      earlier_today: earlier_today(completed, timezone),
      source: source
    }
  end

  # The tasks the panel speaks of: the held ones, or the one it last had.
  defp shown_tasks([], completed), do: Enum.take(completed, 1)
  defp shown_tasks(held, _completed), do: Enum.map(held, fn {task, _ref} -> task end)

  defp last_completed([], [task]), do: past_task(task)
  defp last_completed(_held, _shown), do: nil

  # The tasks the agent holds, each with the roster's entry for it.
  defp held(agent, sets) do
    sets.roster_tasks
    |> Roster.held_tasks(identity(agent))
    |> Claims.held_refs(TaskStep.states(sets.claims), HookOutcome.outcomes(sets.claims))
  end

  defp task_id({task, _ref}), do: task.id

  # The wait for the user is the roster's own (`current_tasks`), so a card and the
  # header's light, and the tile on the wall, agree.
  defp entries(agent, held, %{starts: starts}) do
    waits = Map.new(agent.current_tasks, &{&1.id, Map.get(&1, :user_wait)})
    Enum.map(held, &current_entry(&1, identity(agent), starts, waits))
  end

  defp current_entry({task, ref}, identity, starts, waits) do
    %{
      task: task,
      window: {claim_start(task, starts), nil},
      ended: false,
      actor: Claims.holder_name(task, identity),
      fields: ref |> Map.take([:waiting_since, :failed]) |> Map.put(:user_wait, waits[task.id])
    }
  end

  # A task held without a claim (moved to Doing by hand) has no start, so no
  # event of an earlier claim shows as its own.
  defp claim_start(%{claimed_at: nil}, _starts), do: nil
  defp claim_start(task, starts), do: Map.get(starts, task.id, task.claimed_at)

  defp completed_tasks(agent, held, %{roster_tasks: tasks}) do
    identity = identity(agent)
    held_ids = Enum.map(held, &task_id/1)

    tasks
    |> Enum.filter(&(&1.id not in held_ids and completed_by?(&1, identity)))
    |> Enum.sort_by(&completion_order/1, :desc)
  end

  defp completion_order(task), do: {DateTime.to_unix(task.completed_at), task.id}

  # A completed task keeps its `completed_at` only while it is completed, but
  # an older row may not have, so both are asked for.
  defp completed_by?(%{status: :completed, completed_at: %DateTime{}} = task, identity),
    do: rolled(Claims.completer(task)) == identity

  defp completed_by?(_task, _identity), do: false

  defp rolled(nil), do: nil
  defp rolled(actor), do: Rollup.rolled_identity(actor)

  defp earlier_today(completed, timezone) do
    today = Timezone.local_today(timezone)

    for task <- completed,
        Timezone.local_date(task.completed_at, timezone) == today,
        do: past_task(task)
  end

  defp past_task(task),
    do:
      Map.take(task, [
        :id,
        :identifier,
        :title,
        :claimed_at,
        :completed_at,
        :time_spent_minutes
      ])

  defp header(agent, tasks, events) do
    client = newest_client(tasks, events)

    agent
    |> Map.take([
      :name,
      :owner_key,
      :owner,
      :last_active_at,
      :status,
      :stuck,
      :failed,
      :signal,
      :via,
      :between_tasks,
      :today,
      :last_7d,
      :success_rate
    ])
    |> Map.merge(%{
      plugin: client && client.client_plugin,
      plugin_version: client && client.client_version,
      last_signal_at: last_signal_at(tasks, agent.between_tasks)
    })
  end

  # Only events since each task's claim count, so a task another agent held
  # before never lends this one its plugin.
  defp newest_client(tasks, events) do
    for(
      task <- tasks,
      event <- Map.get(events, task.id, []),
      event.client_plugin != nil and since_claim?(event, task),
      do: event
    )
    |> Enum.max_by(& &1.occurred_at, DateTime, fn -> nil end)
  end

  defp since_claim?(_event, %{claimed_at: nil}), do: false

  defp since_claim?(%{occurred_at: at}, %{claimed_at: claimed_at}),
    do: not DateTime.before?(at, claimed_at)

  defp last_signal_at(tasks, between_tasks) do
    (tasks ++ between_tasks)
    |> Enum.map(& &1.last_signal_at)
    |> Enum.reject(&is_nil/1)
    |> Enum.max(DateTime, fn -> nil end)
  end
end
