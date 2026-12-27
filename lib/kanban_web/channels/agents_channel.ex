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

  After each push a timer asks for a rebuild when the first session between
  tasks in the roster passes the Silent threshold
  (`Kanban.AgentActivity.Sessions.next_silent_at/1`), so a session that goes
  quiet leaves the app then, without waiting for the sweep's broadcast.
  """
  use KanbanWeb, :channel

  alias Kanban.AgentActivity.Sessions
  alias Kanban.Agents
  alias Kanban.Agents.AppAgents
  alias Kanban.Notifications.Notification
  alias Kanban.Tasks.Task
  alias KanbanWeb.API.Me.AgentJSON
  alias KanbanWeb.MeChannel

  @topics ["agents", "board"]
  @min_silent_delay_ms 1_000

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

  def handle_info({:agent_event, _event}, socket),
    do: {:noreply, MeChannel.request_rebuild(socket)}

  def handle_info({Kanban.Agents, :owner_renamed, _board_id}, socket),
    do: {:noreply, MeChannel.request_rebuild(socket)}

  # A failed after-goal step brings its goal in, and the goal's later changes, such as
  # a step that passes or a person's Mark as finished, take it off again (D553).
  def handle_info({:agent_activity, %{step: "after_goal"}}, socket),
    do: {:noreply, MeChannel.request_rebuild(socket)}

  # The tasks of the listed goals make their counts, and a task no agent held sends no
  # agent event when it is deleted or taken off its goal.
  def handle_info({Kanban.Tasks, _event, %Task{} = task}, socket),
    do: {:noreply, rebuild_for_goals(socket, [task])}

  def handle_info({:tasks_changed, tasks}, socket),
    do: {:noreply, rebuild_for_goals(socket, tasks)}

  def handle_info(:session_silent, socket),
    do: {:noreply, socket |> assign(:silent_timer, nil) |> MeChannel.request_rebuild()}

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
    overview = Agents.list_agents_for_app(scope, timezone: time_zone(device))

    socket
    |> assign(:goals, overview.goals)
    |> MeChannel.push_changed("agents", AgentJSON.index(%{overview: overview, device: device}))
    |> schedule_silent_rebuild(Sessions.next_silent_at(overview.agents))
  end

  # Replaces the timer for the moment the first session between tasks in the
  # pushed roster passes the Silent threshold, when the channel rebuilds so the
  # session leaves the app without waiting for the sweep.
  defp schedule_silent_rebuild(socket, at) do
    if ref = socket.assigns[:silent_timer], do: Process.cancel_timer(ref)
    assign(socket, :silent_timer, silent_timer(at))
  end

  defp silent_timer(nil), do: nil

  defp silent_timer(at) do
    delay = max(DateTime.diff(at, DateTime.utc_now(), :millisecond), @min_silent_delay_ms)
    Process.send_after(self(), :session_silent, delay)
  end

  defp time_zone(%{time_zone: zone}) when is_binary(zone), do: zone
  defp time_zone(_device), do: nil
end
