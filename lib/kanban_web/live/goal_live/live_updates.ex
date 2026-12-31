defmodule KanbanWeb.GoalLive.LiveUpdates do
  @moduledoc """
  Keeps `KanbanWeb.GoalLive.Show` live: it subscribes the page to its board's
  `"board:<id>"` PubSub topic once connected and decides what each message on
  that topic means for the open goal.

  A change to the goal or to one of its children schedules a reload; the page
  reloads through the same calls its mount uses, never from the broadcast
  payload, so the board access and field visibility rules still apply. An
  agent completing a task sends several events in a row, so one reload is
  scheduled 100 ms after the first and every event that arrives while it
  is pending is absorbed by it.

  A column change reloads too, since the sections are grouped by column name,
  and so does a bulk archive on the board, which may take any of the children.
  A membership change re-reads the viewer's access straight away; a viewer it
  removed is unsubscribed and sent back to `/boards`. The goal being deleted
  sends the viewer to the board with a flash.

  A file added to or removed from the goal refreshes its Attachments section
  and reloads nothing else. A change to the goal's comments does too, since a
  comment's files count toward the same limit, and so does a membership change
  that leaves the viewer on the board: it can change their rights or the
  board's plan, and the page's own reload does not re-read the section. The
  files and comments of other tasks, and every other message on the topic, are
  ignored.

  A bulk action names only its last task on that topic, so the page also
  follows `"agents:<id>"`, for the `{:tasks_changed, tasks}` that names them all.
  The other messages there are ignored.
  """
  use Gettext, backend: KanbanWeb.Gettext
  use KanbanWeb, :verified_routes

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [connected?: 1, push_navigate: 2, put_flash: 3]

  alias Kanban.Boards
  alias KanbanWeb.TaskLive.AttachmentsComponent

  @refresh_delay_ms 100

  # The `{event, task}` shapes the agent API paths broadcast (claim, unclaim,
  # dependencies, completion, review).
  @simple_task_events [
    :task_updated,
    :task_moved_to_review,
    :task_completed,
    :task_returned_to_doing
  ]

  @doc """
  Subscribes the socket to the board's two topics when it is connected (never on
  the static render) and sets the assigns `handle/2` relies on.
  """
  def subscribe(socket, board_id) do
    if connected?(socket),
      do: for(topic <- topics(board_id), do: Phoenix.PubSub.subscribe(Kanban.PubSub, topic))

    socket
    |> assign(:refresh_scheduled?, false)
    |> assign(:goal_gone?, false)
  end

  @doc """
  Applies one board-topic message to the socket and returns the socket. The
  reload itself is the `:refresh_goal` message this schedules, which the view
  handles.
  """
  def handle(_message, %{assigns: %{goal_gone?: true}} = socket), do: socket

  def handle({Kanban.Tasks, :task_deleted, %{id: id}}, %{assigns: %{goal: %{id: id}}} = socket),
    do: goal_deleted(socket)

  # A bulk archive names only the board, so any of the goal's children may be in it.
  def handle({Kanban.Tasks, :tasks_bulk_archived, _board_id}, socket),
    do: schedule_refresh(socket)

  def handle({Kanban.Tasks, _event, task}, socket), do: refresh_if_affected(socket, task)

  def handle({event, task}, socket) when event in @simple_task_events,
    do: refresh_if_affected(socket, task)

  # The tasks of a bulk action, on the agents topic.
  def handle({:tasks_changed, tasks}, socket) do
    if Enum.any?(tasks, &affects_goal?(socket.assigns, &1)),
      do: schedule_refresh(socket),
      else: socket
  end

  def handle({Kanban.Columns, :columns_changed, _board_id}, socket),
    do: schedule_refresh(socket)

  def handle({Kanban.Boards, :members_changed, _board_id}, socket),
    do: recheck_access(socket)

  def handle({source, _event, %{task_id: id}}, %{assigns: %{goal: %{id: id}}} = socket)
      when source in [Kanban.Attachments, Kanban.Tasks.Comments],
      do: refresh_attachments(socket)

  def handle(_message, socket), do: socket

  @doc """
  Returns true when a broadcast task is the goal itself or one of its
  children: its `parent_id` is the goal's id, or it is a child the page shows
  now (a child moved to another goal carries its new `parent_id`, and the
  page still has to drop it). Anything that is not a task is false.
  """
  def affects_goal?(%{goal: %{id: goal_id}} = view, %{id: id, parent_id: parent_id}) do
    id == goal_id or parent_id == goal_id or shown_child?(view, id)
  end

  def affects_goal?(_view, _task), do: false

  @doc """
  Clears the pending-reload flag; the view calls it when `:refresh_goal`
  arrives, before it reloads.
  """
  def refreshed(socket), do: assign(socket, :refresh_scheduled?, false)

  @doc """
  Leaves the page because the goal is gone, for a viewer who may still read
  the board: unsubscribes, flashes and navigates to the board.
  """
  def goal_deleted(socket) do
    socket
    |> leave()
    |> put_flash(:info, gettext("This goal was deleted."))
    |> push_navigate(to: ~p"/boards/#{socket.assigns.board}")
  end

  @doc """
  Leaves the page because the viewer can no longer read the board:
  unsubscribes, flashes and navigates to `/boards`, as mount does for a
  viewer without access.
  """
  def access_lost(socket) do
    socket
    |> leave()
    |> put_flash(:error, gettext("Goal not found"))
    |> push_navigate(to: ~p"/boards")
  end

  defp refresh_if_affected(socket, task) do
    if affects_goal?(socket.assigns, task), do: schedule_refresh(socket), else: socket
  end

  defp schedule_refresh(%{assigns: %{refresh_scheduled?: true}} = socket), do: socket

  defp schedule_refresh(socket) do
    Process.send_after(self(), :refresh_goal, @refresh_delay_ms)
    assign(socket, :refresh_scheduled?, true)
  end

  defp recheck_access(socket) do
    %{board: board, current_scope: %{user: user}} = socket.assigns

    case Boards.get_board(board.id, user) do
      {:ok, _board} -> socket |> refresh_attachments() |> schedule_refresh()
      {:error, _reason} -> access_lost(socket)
    end
  end

  defp refresh_attachments(socket) do
    AttachmentsComponent.refresh(socket.assigns.goal.id)
    socket
  end

  defp leave(socket) do
    for topic <- topics(socket.assigns.board.id),
        do: Phoenix.PubSub.unsubscribe(Kanban.PubSub, topic)

    assign(socket, :goal_gone?, true)
  end

  defp shown_child?(%{children: children}, id) when is_list(children),
    do: Enum.any?(children, &(&1.id == id))

  defp shown_child?(_view, _id), do: false

  defp topics(board_id), do: ["board:#{board_id}", "agents:#{board_id}"]
end
