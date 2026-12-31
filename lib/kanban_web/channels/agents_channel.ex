defmodule KanbanWeb.AgentsChannel do
  @moduledoc """
  The app's `me:agents` channel on `KanbanWeb.UserSocket` (W2766,
  docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md §7.7): the Agents tab's
  roster and goal progress, live. docs/api/me_channels.md is the app's
  contract.

  On join (gated by `KanbanWeb.MeChannel.authorize_join/1`) it subscribes to
  `"agents:<id>"` (`Kanban.Tasks.Broadcaster.broadcast_agent_event/3`) and to
  `"board:<id>"` for every board the person can access in any workspace that
  the plan unlocks, and to the person's notification and board-access topics
  (`KanbanWeb.MeChannel.subscribe_person/1`), then pushes `"agents"` with the
  full roster and goal progress.

  An `{:agent_event, _}` on a board's agents topic (a task created, claimed,
  completed or reviewed, or a claimed task archived, unarchived, deleted, moved
  to another column, or given a new assignee, review setting, status or goal; or a
  goal given a new status), the outcome of a goal's after-goal step there
  (`{:agent_activity, _}`), a `{Kanban.Agents, :owner_renamed, board_id}` there
  (`Kanban.Agents.NameChanges`), a change on its board topic to a goal whose
  after-goal step was tried or to a task of a listed goal
  (`Kanban.Agents.AppAgents.goals_changed_by?/2`), or a bulk action on several tasks with
  such a one among them (`{:tasks_changed, _}`), a
  `{Kanban.Boards, :members_changed, board_id}` broadcast on its board topic, a
  `board_access_changed` notification, or a
  `{Kanban.Boards, :access_gained, board_ids}` signal naming a board the
  channel does not cover yet (`Kanban.Boards.AccessSignal`, D466: every
  gain, one that sends no notification included, such as a board moved into
  the person's Organization) asks for a rebuild, coalesced to one per second
  (`KanbanWeb.Coalescer`).

  Steps come often, and each rebuild reads the person's whole roster, so a step or a
  hook outcome an agent reports waits five seconds and shares that rebuild with all
  that follow it (W3415). A failed one does not wait, nor does the start or the end
  of a wait for the user: they ask for the rebuild within a second, as above. An
  outcome that came with a claim or a completion sends the activity broadcast alone,
  so both broadcasts are read. A heartbeat sends neither, except the first of a claim
  and one that ends a Quiet or a Silent, which send an event of kind `:heard`. That one
  waits the five seconds too, as many agents can end a Quiet close together (W3441).

  The board topic is subscribed for those goals and tasks and for `members_changed`, the only
  signal for an access loss that sends no notification, such as an org-admin
  removed from the Organization or a SCIM deprovisioning (D460). Every other
  message on it, and every other notification, is ignored. A rebuild first
  checks the device, the user and the plan again
  (`KanbanWeb.MeChannel.check_access/1`) and stops the channel when they
  fail, then re-reads the person's boards and re-subscribes both topics,
  dropping the boards they lost, then reads `Kanban.Agents.list_agents_for_app/2`
  in the device's time zone and renders it for that device with
  `KanbanWeb.API.Me.AgentJSON.index/1`, so the push is exactly what
  `GET /api/me/agents` returns for the same device. It pushes only when that
  full state differs from the last one pushed, and never a partial diff.

  After each push a timer asks for a rebuild for three of the changes that come with
  time alone: when the first task in Doing goes Silent or Stuck, or the claim of one
  whose agent waits for its user ends (`Kanban.AgentActivity.Liveness.next_stall_at/1`,
  W3415), when the roster's first session between tasks passes the Silent
  threshold (`Kanban.AgentActivity.Sessions.next_silent_at/1`), without waiting
  for the sweep's broadcast, and at midnight in the device's time zone when an
  agent finished a task today (W3414). A heartbeat moves the first of them on and
  usually sends nothing, so the timer can run out for a task that has signalled since:
  the rebuild then finds at most newer times of the last signal and the light judged
  from them, and sets the next timer.
  Others, such as `last_7d`, wait for the next rebuild.
  """
  use KanbanWeb, :channel

  alias Kanban.AgentActivity.Liveness
  alias Kanban.AgentActivity.Sessions
  alias Kanban.Agents
  alias Kanban.Agents.AppAgents
  alias Kanban.Notifications.Notification
  alias Kanban.Tasks.Task
  alias Kanban.Timezone
  alias KanbanWeb.API.Me.AgentJSON
  alias KanbanWeb.MeChannel

  @topics ["agents", "board"]
  @min_rebuild_delay_ms 1_000

  @impl true
  def join("me:agents", _params, socket), do: MeChannel.authorize_join(socket)

  @impl true
  def handle_info(:after_join, socket) do
    {:noreply,
     socket |> MeChannel.subscribe_person() |> MeChannel.sync_boards(@topics) |> push_agents()}
  end

  def handle_info(:rebuild, socket) do
    case socket |> MeChannel.rebuild_arrived() |> MeChannel.check_access() do
      {:ok, socket} ->
        {:noreply, socket |> MeChannel.sync_boards(@topics) |> push_agents()}

      {:error, _refused} ->
        {:stop, :normal, socket}
    end
  end

  # A step that failed asks again, sooner, with its `:agent_activity`.
  def handle_info({:agent_event, %{kind: kind}}, socket) when kind in [:step, :heard],
    do: {:noreply, MeChannel.request_rebuild_later(socket)}

  def handle_info({:agent_event, _event}, socket),
    do: {:noreply, MeChannel.request_rebuild(socket)}

  def handle_info({Kanban.Agents, :owner_renamed, _board_id}, socket),
    do: {:noreply, MeChannel.request_rebuild(socket)}

  # A failed after-goal step brings its goal in, and the goal's later changes, such as
  # a step that passes or a person's Mark as finished, take it off again (D553).
  def handle_info({:agent_activity, %{step: "after_goal"}}, socket),
    do: {:noreply, MeChannel.request_rebuild(socket)}

  def handle_info({:agent_activity, %{state: "failed"}}, socket),
    do: {:noreply, MeChannel.request_rebuild(socket)}

  def handle_info({:agent_activity, _payload}, socket),
    do: {:noreply, MeChannel.request_rebuild_later(socket)}

  # The tasks of the listed goals make their counts, and a task no agent held sends no
  # agent event when it is deleted or taken off its goal.
  def handle_info({Kanban.Tasks, _event, %Task{} = task}, socket),
    do: {:noreply, rebuild_for_goals(socket, [task])}

  def handle_info({:tasks_changed, tasks}, socket),
    do: {:noreply, rebuild_for_goals(socket, tasks)}

  def handle_info(:time_passed, socket),
    do: {:noreply, socket |> assign(:rebuild_timer, nil) |> MeChannel.request_rebuild()}

  def handle_info({Kanban.Boards, :members_changed, _board_id}, socket),
    do: {:noreply, MeChannel.request_rebuild(socket)}

  def handle_info({Kanban.Boards, :access_gained, board_ids}, socket),
    do: {:noreply, MeChannel.access_gained(socket, board_ids)}

  def handle_info(
        {:notification_created, %Notification{event_type: :board_access_changed}},
        socket
      ),
      do: {:noreply, MeChannel.request_rebuild(socket)}

  def handle_info(_other, socket), do: {:noreply, socket}

  defp rebuild_for_goals(socket, tasks) do
    goals = Map.get(socket.assigns, :goals, [])

    if Enum.any?(tasks, &AppAgents.goals_changed_by?(goals, &1)),
      do: MeChannel.request_rebuild(socket),
      else: socket
  end

  defp push_agents(%{assigns: %{current_scope: scope, current_device: device}} = socket) do
    # Before the read, so a midnight that passes during it is not missed.
    midnight = Timezone.next_local_midnight(time_zone(device) || "Etc/UTC", DateTime.utc_now())
    overview = Agents.list_agents_for_app(scope, timezone: time_zone(device))

    socket
    |> assign(:goals, overview.goals)
    |> MeChannel.push_changed("agents", AgentJSON.index(%{overview: overview, device: device}))
    |> schedule_rebuild(next_change_at(overview.agents, midnight))
  end

  # When time alone next changes the roster, or nil.
  defp next_change_at(agents, midnight) do
    midnight = if Enum.any?(agents, &(&1.today > 0)), do: midnight

    [Liveness.next_stall_at(agents), Sessions.next_silent_at(agents), midnight]
    |> Enum.reject(&is_nil/1)
    |> Enum.min(DateTime, fn -> nil end)
  end

  # Replaces the timer of the last push.
  defp schedule_rebuild(socket, at) do
    if ref = socket.assigns[:rebuild_timer], do: Process.cancel_timer(ref)
    assign(socket, :rebuild_timer, rebuild_timer(at))
  end

  defp rebuild_timer(nil), do: nil

  defp rebuild_timer(at) do
    delay = max(DateTime.diff(at, DateTime.utc_now(), :millisecond), @min_rebuild_delay_ms)
    Process.send_after(self(), :time_passed, delay)
  end

  defp time_zone(%{time_zone: zone}) when is_binary(zone), do: zone
  defp time_zone(_device), do: nil
end
