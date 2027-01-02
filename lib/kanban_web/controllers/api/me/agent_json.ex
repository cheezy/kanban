defmodule KanbanWeb.API.Me.AgentJSON do
  @moduledoc """
  JSON rendering for the app's Agents tab (W2761,
  docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md §6.10, §7.10): `GET
  /api/me/agents` and `GET /api/me/goals/:id/after_goal`.

  The keys are a contract with every supported app version: add fields, never
  remove or rename one (design §7.2). `priv/openapi/stride-api.json` documents
  the same keys, and
  `test/kanban_web/controllers/api/open_api_contract_test.exs` checks they
  agree.

  `current_tasks` (W3173) lists every task the agent holds in Doing or Review;
  `current_task` stays for the apps that read only one.

  `between_tasks` (W3258) lists the agent's live sessions between tasks, newest
  first, each as its `activity` and `last_signal_at` only: never the session
  key, token or board (LIVE-AGENT-VIEW-DESIGN.md §13.4). `status` keeps its
  three values; such an agent counts toward the working count instead.

  `idle_until` (W3365) is when an idle agent stops being current, or null for one that
  is always current (`Kanban.Agents.idle_until/1`), and `idle_hours` is the limit it is
  counted with. The list keeps every agent and the app folds the older ones, as `/agents`
  does: a time stays right in a saved roster, where a yes or no would not.

  Each agent has its `signal`, the worst of its tasks', and `live_reporting`
  (`Kanban.Agents.Agent.live_reporting?/1`), and each of its `current_tasks` its `via`,
  `step`, `step_started_at`, `signal`, `last_signal_at`, `failed_hook` and `waiting`
  (W3440). They are the roster's own values (`Kanban.Agents.Roster`,
  `Kanban.Agents.TaskStep`, `Kanban.Agents.HookOutcome`), never worked out again here. A
  failed hook is its name only, never the command or its output, and a wait its kind and
  start only, the same for the agent's owner and any other member. `signal_minutes` has
  the limits an app ages a signal by on its own clock.

  An app version that shows nothing else of what an agent does gets its state in front of
  `current_task`'s title (`KanbanWeb.API.Me.AgentRowText`, W3413), in the device's
  language. The keys are the same, and `current_tasks` always has the plain titles. For
  such a version an idle agent with a session between tasks is `working`, as the count is
  (W3414).

  An agent's owner is named by id and name only, never by email. A goal's
  after_goal attempt carries no output: no web page shows it (decision 9).
  """

  alias Kanban.Agents
  alias Kanban.Agents.Agent
  alias Kanban.Devices.AppPolicy
  alias Kanban.Locales
  alias Kanban.Tasks.AfterGoalAttempt
  alias Kanban.Tasks.Task
  alias KanbanWeb.API.Me.AgentRowText

  @doc "The roster and the open goals its agents work on, for the app on `device`."
  def index(%{overview: %{agents: agents, goals: goals}, device: device}) do
    reader = reader(device)

    %{
      data: %{
        agents: Enum.map(agents, &agent(&1, reader)),
        goals: Enum.map(goals, &goal/1),
        idle_hours: Agents.idle_hours(),
        signal_minutes: signal_minutes()
      }
    }
  end

  @doc """
  Whom `agent/2` writes the agent's state for: the language and the user of `device` when
  its app needs the state as text (`Kanban.Devices.AppPolicy.agent_text?/1`), else nil.
  """
  @spec reader(map() | nil) :: AgentRowText.reader() | nil
  def reader(device) do
    if AppPolicy.agent_text?(device),
      do: %{locale: Locales.resolve(device.locale), user_id: device.user_id}
  end

  @doc "A goal's last after_goal attempt."
  def after_goal(%{goal: %Task{} = goal}), do: %{data: attempt(goal)}

  @doc """
  One agent of the roster. With a `reader`, its `current_task` has the agent's state in
  front of the title, as `KanbanWeb.API.Me.AgentRowText.current_task/2` writes it, and an
  agent between tasks is `working`.
  """
  def agent(%Agent{} = agent, reader \\ nil) do
    agent
    |> Map.take([:name, :stuck, :signal, :dormant, :today, :last_7d, :via])
    |> Map.merge(work(agent, reader))
    |> Map.merge(%{
      owner: owner(agent.owner),
      live_reporting: Agent.live_reporting?(agent),
      last_active_at: utc(agent.last_active_at),
      idle_until: Agents.idle_until(agent)
    })
  end

  @doc "One open goal with an agent on it."
  def goal(%{goal: %Task{} = goal, board_id: board_id, counts: counts, hook_failed: failed}) do
    %{
      id: goal.id,
      identifier: goal.identifier,
      title: goal.title,
      status: goal.status,
      board_id: board_id,
      counts: Map.take(counts, [:total, :completed, :doing, :review, :blocked]),
      hook_failed: failed
    }
  end

  @doc "A goal's last after_goal attempt, read by `Kanban.Tasks.AfterGoalAttempt.last/1`."
  def attempt(%Task{} = goal) do
    last = AfterGoalAttempt.last(goal)

    %{
      goal_id: goal.id,
      identifier: goal.identifier,
      status: last.status,
      exit_code: last.exit_code,
      duration_ms: last.duration_ms,
      reported_at: last.reported_at,
      failed: last.failed
    }
  end

  defp owner(%{id: id, name: name}), do: %{id: id, name: name}
  defp owner(_owner), do: nil

  # What the agent does now. The first two depend on the reader's app version.
  defp work(agent, reader) do
    %{
      status: status(agent, reader),
      current_task: current_task(agent, reader),
      current_tasks: Enum.map(agent.current_tasks, &held_task/1),
      between_tasks: Enum.map(agent.between_tasks, &between_task/1)
    }
  end

  defp status(%{status: :idle, between_tasks: [_ | _]}, %{}), do: :working
  defp status(agent, _reader), do: agent.status

  defp current_task(agent, nil), do: named_task(agent.current_task)
  defp current_task(agent, reader), do: agent |> AgentRowText.current_task(reader) |> named_task()

  defp named_task(%{identifier: identifier, title: title}),
    do: %{identifier: identifier, title: title}

  defp named_task(_task), do: nil

  # The signal limits, named by the state each one starts.
  defp signal_minutes do
    %{active_minutes: quiet, silent_minutes: silent} = Agents.signal_thresholds()
    %{quiet: quiet, silent: silent}
  end

  # Only these keys leave: no description or other task content (W3173), and nothing a
  # hook ran or printed (W3440). The times are already UTC DateTimes, or nil: `claimed_at`
  # for an unclaimed task. An entry built without the live fields has nulls for them, and
  # one without `id` or `board_id`, which open the task in the app (W3459), nulls for those.
  @held_task_keys [:id, :board_id, :via, :step, :step_started_at, :signal, :last_signal_at]

  defp held_task(%{identifier: identifier, title: title, column: column, claimed_at: at} = entry) do
    @held_task_keys
    |> Map.new(&{&1, Map.get(entry, &1)})
    |> Map.merge(%{
      identifier: identifier,
      title: title,
      column: column,
      claimed_at: at,
      failed_hook: failed_hook(entry),
      waiting: waiting(Map.get(entry, :user_wait))
    })
  end

  # The outcome of a hook that runs again or passed is there too, so `failed` decides.
  defp failed_hook(%{failed: true, last_hook_outcome: %{hook: hook}}), do: hook
  defp failed_hook(_entry), do: nil

  defp waiting(%{kind: kind, started_at: started_at}), do: %{kind: kind, started_at: started_at}
  defp waiting(_no_wait), do: nil

  # Only these two keys leave for a session between tasks (W3258, §13.4).
  # `last_signal_at` is already a UTC DateTime.
  defp between_task(%{activity: activity, last_signal_at: at}),
    do: %{activity: activity, last_signal_at: at}

  # The roster's times are naive UTC; the app gets them with their zone.
  defp utc(%NaiveDateTime{} = at), do: DateTime.from_naive!(at, "Etc/UTC")
  defp utc(_at), do: nil
end
