defmodule KanbanWeb.BoardLive.BoardState do
  @moduledoc """
  Board, column and task loading for `KanbanWeb.BoardLive.Show`, extracted from
  the LiveView to keep it under the module-size guideline. Assigns the common
  board state, loads every column's tasks together with the goal-derived
  assigns, and re-reads them after a change. Moved unchanged: the stream-reset
  choices in each reload are deliberate (see the comments on each).
  """

  use Gettext, backend: KanbanWeb.Gettext

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [put_flash: 3, stream: 3, stream: 4]

  alias Kanban.Archives
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Tasks
  alias Kanban.Tasks.BoardFilters
  alias KanbanWeb.BoardAccent
  alias KanbanWeb.BoardLive.BulkSelection
  alias KanbanWeb.BoardLive.Goals
  alias KanbanWeb.BoardLive.Integrations

  @doc false
  def assign_common_board_state(socket, board, user_access, columns) do
    user = socket.assigns.current_scope.user
    board_with_metrics = put_board_metrics(board, user)

    socket
    |> assign(:page_title, page_title(socket.assigns.live_action))
    |> assign(:board, board_with_metrics)
    |> assign_access(user_access)
    |> BulkSelection.assign_lock(board)
    |> assign_archive_retention(board)
    |> assign(:field_visibility, board.field_visibility || %{})
    |> assign(:has_columns, not Enum.empty?(columns))
    |> assign_hold_state()
    |> stream(:columns, columns, reset: true)
    |> load_tasks_for_columns(columns)
  end

  @doc """
  Assigns `:hold`, the open board's legal-hold state
  (`Kanban.LegalHolds.board_hold_state/1`), read once for the page: whether
  its Delete actions are disabled, and which columns and labels count as used.
  Called on every load of the board's state.
  """
  def assign_hold_state(socket) do
    assign(socket, :hold, Kanban.LegalHolds.board_hold_state(socket.assigns.board.id))
  end

  @doc """
  Assigns `:archive_retention_days`, how many days `board` keeps archived
  tasks (`:infinity` when they are kept forever), which the card's Archive
  action and the bulk bar's Archive confirmation state (W2872). Read the first
  time this socket loads the board and kept on later patches, like the bulk
  lock, so a filter change does not re-read the policy.
  """
  def assign_archive_retention(
        %{assigns: %{archive_retention_board_id: board_id}} = socket,
        %{id: board_id}
      ),
      do: socket

  def assign_archive_retention(socket, board) do
    socket
    |> assign(:archive_retention_days, Archives.retention_status(board).days)
    |> assign(:archive_retention_board_id, board.id)
  end

  @doc """
  Re-reads the user's effective access to the open board from the database
  (`Kanban.Boards.get_user_access/2`, derived org-admin access included) and
  re-assigns `:user_access`, `:can_modify` and `:is_owner`.

  Mount-time access goes stale while the page stays open: a removed member or a
  demoted org-admin keeps it. Events that manage the board or its API tokens
  call this before checking, and a membership change calls it to notice that
  access is gone (W2218).
  """
  def refresh_access(socket) do
    %{board: board, current_scope: %{user: user}} = socket.assigns
    assign_access(socket, Boards.get_user_access(board.id, user.id))
  end

  @doc false
  def assign_access(socket, user_access) do
    socket
    |> assign(:user_access, user_access)
    |> assign(:can_modify, user_access in [:owner, :modify])
    |> assign(:is_owner, user_access == :owner)
    |> end_integrations_opening(user_access)
  end

  # The Integrations view is shown to the owner only, so losing ownership hides
  # it and it must not come back with the secret it was showing (D480).
  defp end_integrations_opening(socket, :owner), do: socket
  defp end_integrations_opening(socket, _access), do: Integrations.end_opening(socket)

  # Attach the per-board metrics map AND the members list to the board
  # struct so the BoardHeader sub-band can render the in-flight/in-
  # review/shipped counts plus an avatar stack of everyone on the
  # board to the right of the stats. Falls back to an empty metrics
  # map (zeros) and an empty member list when the user can't read
  # them, which BoardHeader handles via Map.get fallbacks.
  def put_board_metrics(board, user) do
    board =
      case Boards.get_board_metrics(user, board.id) do
        {:ok, metrics} -> %{board | metrics: metrics}
        {:error, _} -> board
      end

    board = %{board | members: Boards.list_board_members(board.id)}
    Map.put(board, :accent, BoardAccent.for_board(board, user))
  end

  @doc """
  Answers a delete the server refused because a legal hold covers the board:
  reloads the board's state, so the hold state is current and the stream
  rows re-render with their Delete disabled, and flashes the refusal.
  """
  def refuse_held_delete(socket) do
    {:noreply, socket} =
      assign_board_state(socket, socket.assigns.board, socket.assigns.user_access)

    {:noreply, put_flash(socket, :error, KanbanWeb.HoldNotice.refusal_message())}
  end

  def assign_board_state(socket, board, user_access) do
    columns = Columns.list_columns(board)

    {:noreply, assign_common_board_state(socket, board, user_access, columns)}
  end

  def reload_board_columns(socket) do
    columns = Columns.list_columns(socket.assigns.board)

    {:noreply,
     socket
     |> stream(:columns, columns, reset: true)
     |> load_tasks_for_columns(columns)
     |> refresh_board_metrics()}
  end

  @doc """
  The id of the task form component the board mounts for `live_action`.
  New task and New goal get different ids, so switching from one to the other
  mounts a fresh form and its staged files are never stored by the other;
  an edit form is keyed by its task.
  """
  @spec task_form_id(:new_task | :new_goal | :edit_task, term()) :: String.t()
  def task_form_id(:new_task, _task), do: "new-task"
  def task_form_id(:new_goal, _task), do: "new-goal"
  def task_form_id(:edit_task, %{id: id}), do: "edit-#{id}"

  def page_title(:show), do: "Stride"
  def page_title(:new_column), do: gettext("New column")
  def page_title(:edit_column), do: gettext("Edit Column")
  def page_title(:new_task), do: "Stride"
  def page_title(:new_goal), do: "Stride"
  def page_title(:api_tokens), do: "Stride"
  def page_title(:edit_task), do: gettext("Edit Task")
  def page_title(:manage_members), do: gettext("Manage Members")
  def page_title(:board_settings), do: gettext("Board Settings")
  def page_title(:integrations), do: gettext("Integrations")

  @doc """
  Loads every column's tasks and the goal-derived assigns.

  `:tasks_by_column` always holds the unfiltered tasks: the goal strip, goal
  progress, goal chips and WIP limits are computed from it, so filtering never
  distorts them. `:visible_tasks_by_column` holds what the columns render —
  the same map when no filter is active, otherwise a second, filtered query
  using the socket's `:board_filters` (W2235). Every reload goes through here,
  so PubSub-triggered reloads keep the current filters, and the bulk
  selection is pruned to the cards still visible (W2238). `:board_columns`
  keeps the column list for the bulk action bar and for re-rendering cards
  when the selection changes.
  """
  def load_tasks_for_columns(socket, columns) do
    tasks_by_column = group_tasks_by_column(columns, [])
    filters = socket.assigns[:board_filters]
    filters_active = BoardFilters.active?(filters)
    previous_columns = BulkSelection.task_columns(socket)

    socket
    |> assign(:tasks_by_column, tasks_by_column)
    |> assign(:visible_tasks_by_column, visible_tasks(columns, tasks_by_column, filters))
    |> assign(:filters_active, filters_active)
    |> assign_goal_data(columns, tasks_by_column)
    |> assign(:ready_column_id, ready_column_id(columns))
    |> assign(:tasks_version, :os.system_time(:millisecond))
    |> assign(:board_columns, columns)
    |> BulkSelection.prune(previous_columns)
  end

  defp visible_tasks(columns, tasks_by_column, filters) do
    if BoardFilters.active?(filters),
      do: group_tasks_by_column(columns, filters: filters),
      else: tasks_by_column
  end

  defp assign_goal_data(socket, columns, tasks_by_column) do
    goal_progress = Goals.compute_goal_progress(tasks_by_column, socket.assigns.board.id)
    backlog_goals_with_children = Goals.compute_backlog_promotable_goals(columns, tasks_by_column)
    goals_by_id = Goals.compute_goals_by_id(tasks_by_column)

    goals =
      Goals.compute_active_goals(
        tasks_by_column,
        columns,
        goals_by_id,
        backlog_goals_with_children
      )

    socket
    |> assign(:goal_progress, goal_progress)
    |> assign(:backlog_goals_with_children, backlog_goals_with_children)
    |> assign(:goals_by_id, goals_by_id)
    |> assign(:goals, goals)
  end

  defp group_tasks_by_column(columns, opts) do
    grouped = Tasks.list_tasks_by_columns(columns, opts)

    Enum.into(columns, %{}, fn column ->
      tasks = grouped |> Map.get(column.id, []) |> sort_column_tasks(column)
      {column.id, tasks}
    end)
  end

  @doc """
  The id of the board's Ready column (first column named "Ready", ignoring
  case and surrounding whitespace, by position), or `nil` when there is
  none. Computed in memory from the already-loaded columns, once per load.
  """
  def ready_column_id(columns) do
    columns
    |> Enum.sort_by(& &1.position)
    |> Enum.find_value(fn column -> if Columns.named?(column, "Ready"), do: column.id end)
  end

  @doc """
  Whether a board card gets the hover "Move to Ready" arrow: the viewer can
  modify the board, the board has a Ready column, the card's column is
  actually named Backlog (not merely mapped to :backlog by `column_status/1`)
  and the task is work or a defect (goals have their own promote button).
  """
  def show_move_to_ready?(can_modify, ready_column_id, column, task) do
    can_modify == true and not is_nil(ready_column_id) and
      Columns.named?(column, "Backlog") and Map.get(task, :type) in [:work, :defect]
  end

  # Every standard column, so a goal and its children stay together wherever
  # they are, Doing and Review included.
  @goal_hierarchy_columns ~w(Backlog Ready Doing Review Done)

  defp sort_column_tasks(tasks, %{name: name}) when name in @goal_hierarchy_columns,
    do: Tasks.sort_by_goal_hierarchy(tasks)

  defp sort_column_tasks(tasks, _column), do: tasks

  @doc """
  Returns true when the column is rendered using the goal-hierarchy sort
  (`sort_by_goal_hierarchy/1`), which groups each goal with its children and
  cannot be reproduced by ordering DOM elements by raw `data-position`. The
  client-side Sortable hook needs this signal so it skips its position-based
  resort and leaves the server-rendered order intact.
  """
  def goal_hierarchy_column?(%{name: name}) when name in @goal_hierarchy_columns, do: true
  def goal_hierarchy_column?(_), do: false

  def reload_board_data(socket) do
    columns = Columns.list_columns(socket.assigns.board)

    {:noreply,
     socket
     |> stream(:columns, columns)
     |> load_tasks_for_columns(columns)
     |> refresh_board_metrics()}
  end

  @doc """
  Re-reads the board's columns after one was added, renamed, deleted or
  reordered, possibly by another session. The stream is reset, because
  re-inserting items alone never removes a deleted column.
  """
  def reload_columns(socket) do
    columns = Columns.list_columns(socket.assigns.board)

    {:noreply,
     socket
     |> assign(:has_columns, columns != [])
     |> stream(:columns, columns, reset: true)
     |> load_tasks_for_columns(columns)
     |> refresh_board_metrics()}
  end

  # Re-reads the metrics for the currently-loaded board and reassigns
  # `:board` so the BoardHeader KV counts stay in sync after every
  # task move / create / delete / status change.
  def refresh_board_metrics(socket) do
    user = socket.assigns.current_scope.user
    board = put_board_metrics(socket.assigns.board, user)
    assign(socket, :board, board)
  end

  @doc """
  Re-reads the board's tasks after a same-board patch. Pass `true` as the
  third (`restream?`) argument when the visible cards changed (a filter
  change), because the cards render inside the `:columns` stream items and
  only re-render when those are re-inserted.
  """
  def refresh_board_tasks(socket, board, restream? \\ false) do
    columns = Columns.list_columns(board)

    {:noreply,
     socket
     |> assign(:page_title, page_title(socket.assigns.live_action))
     |> assign(:viewing_task_id, nil)
     |> assign(:show_task_modal, false)
     |> maybe_restream_columns(columns, restream?)
     |> load_tasks_for_columns(columns)}
  end

  defp maybe_restream_columns(socket, columns, true), do: stream(socket, :columns, columns)
  defp maybe_restream_columns(socket, _columns, false), do: socket

  @doc """
  Applies a task moved by another client by re-rendering the columns from the
  server, filtered or not. Each card's controls depend on its column (the
  Backlog-only Move to Ready arrow, the per-column card styling), so a card
  must never just be moved in the DOM: it would keep the controls of the
  column it left. The tasks and board metrics are re-read so the goal strip
  and header counts recompute.
  """
  def handle_remote_task_move(socket, _task) do
    columns = Columns.list_columns(socket.assigns.board)

    {:noreply,
     socket
     |> stream(:columns, columns)
     |> load_tasks_for_columns(columns)
     |> refresh_board_metrics()}
  end
end
