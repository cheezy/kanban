defmodule Kanban.Agents.LatestSignals do
  @moduledoc """
  The latest signals of the agents an open page is about to call Quiet, Silent or Stuck
  (D541).

  A heartbeat is written on its task and sent to no page, and nor is a repeated signal of
  a session between tasks. A page that judges an agent by the signal it last read would
  call one that sends only heartbeats Silent. On its tick (`KanbanWeb.AgentsLive.Tick`) a
  page therefore asks `read/2` first, and puts the answer in its sets with
  `Kanban.Agents.LiveRoster.put_signals/2`.

  `due/2` picks what to read, without a query:

    * the held tasks whose last signal is no longer an Active one, whatever their light
      says, so an agent comes back when it reports again, and those with no heartbeat yet,
      whose first one gives them a light;
    * the sessions between tasks that are about to go Silent, which takes them off the page.

  It looks one tick ahead, as an event of an agent works all its lights out again between
  two ticks. `read/2` takes one query for the tasks and one for the sessions however many
  are due, and none when none is, as while every agent is Active. Both read through the
  viewer's scope, so what is on a board the viewer has lost gives nothing.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity.Liveness
  alias Kanban.Agents
  alias Kanban.Agents.BetweenTasks
  alias Kanban.Agents.LiveRoster
  alias Kanban.Agents.Queries

  # The 15 seconds between two ticks, and one for the time a tick itself takes.
  @lead_seconds 16

  @doc "The latest signals of what is due in any of `sets`."
  @spec read(Scope.t(), [LiveRoster.sets()]) :: LiveRoster.signals()
  def read(scope, sets) do
    due = Enum.map(sets, &due/1)

    %{
      tasks: due |> Enum.flat_map(& &1.tasks) |> Enum.uniq() |> read_tasks(scope),
      sessions: due |> Enum.flat_map(& &1.sessions) |> read_sessions(scope)
    }
  end

  defp read_tasks([], _scope), do: %{}
  defp read_tasks(ids, scope), do: Queries.fetch_signals(scope, ids)

  defp read_sessions([], _scope), do: %{}

  defp read_sessions(_ids, scope),
    do: [scope: scope] |> BetweenTasks.fetch() |> Map.new(&{&1.id, &1})

  @doc """
  The ids of the held tasks and of the sessions between tasks in `sets` to read again at
  `now`. A completed task in Review is never one: its claim takes no more signals.
  """
  @spec due(LiveRoster.sets(), DateTime.t()) :: %{tasks: [integer()], sessions: [integer()]}
  def due(sets, now \\ DateTime.utc_now()) do
    at = now |> DateTime.add(@lead_seconds) |> DateTime.to_naive()
    %{active_minutes: active, silent_minutes: silent} = Agents.signal_thresholds()

    %{
      tasks: for(task <- sets.roster_tasks, due?(task, sets.claims, at, active), do: task.id),
      sessions: for(s <- sets.sessions, old?(s.last_signal_at, at, silent), do: s.id)
    }
  end

  defp due?(task, claims, at, active) do
    is_map_key(claims, task.id) and is_nil(task.completed_at) and
      (not Liveness.heartbeat?(task) or old?(Liveness.last_signal(task), at, active))
  end

  defp old?(%DateTime{} = signal, at, minutes),
    do: signal |> DateTime.to_naive() |> old?(at, minutes)

  defp old?(signal, at, minutes), do: NaiveDateTime.diff(at, signal) >= minutes * 60
end
