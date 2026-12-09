defmodule KanbanWeb.ArchiveLive.Index do
  @moduledoc """
  Workspace Archive page at `/boards/:id/archive`.

  Replaces the legacy daisyUI table with the W570-W576 composition:
  `ArchiveStatsStrip` + `ArchiveFilterChips` + a flat goal-grouped list of
  `ArchiveRow` rows (via `Kanban.Tasks.group_rows_by_goal/1`) + a read-only
  footer hint. All data reads route through `Kanban.Archives` per the
  project rule against Ecto in LiveViews.

  Each row with files shows them read-only (`KanbanWeb.ArchiveLive.RowWithMenu`),
  loaded in one read by `Kanban.Attachments.list_attachments_by_task/3` and
  re-read when a file changes on the board. A free board while plans are
  enforced, or a viewer who is not a member, gets no file lists.

  Filter changes re-derive `:rows` from `:all_rows` in memory rather
  than re-querying — mirrors the filter-tab pattern in
  `KanbanWeb.AgentsLive`. A task broadcast reloads the rows only when
  `KanbanWeb.ArchiveLive.Reload` says it can show here, and a burst of them is
  coalesced into one reload.
  """
  use KanbanWeb, :live_view

  import KanbanWeb.ArchiveLive.RowWithMenu, only: [row_with_menu: 1]

  alias Kanban.Archives
  alias Kanban.Attachments
  alias Kanban.Boards
  alias Kanban.Plans
  alias Kanban.Tasks
  alias KanbanWeb.ArchiveLive.Access
  alias KanbanWeb.ArchiveLive.Filters
  alias KanbanWeb.ArchiveLive.Reload
  alias KanbanWeb.IdParams

  @impl true
  def mount(%{"id" => board_id}, _session, socket) do
    user = socket.assigns.current_scope.user

    case Boards.get_board(board_id, user) do
      {:ok, board} ->
        {:ok, assign_archive_state(socket, board, user)}

      {:error, :not_found} ->
        {:ok,
         socket
         |> put_flash(:error, gettext("Board not found"))
         |> push_navigate(to: ~p"/boards")}
    end
  end

  @impl true
  def handle_params(_params, _url, socket), do: {:noreply, socket}

  # --- Events ---------------------------------------------------------------

  @impl true
  def handle_event("filter_archive", %{"reason" => raw}, socket) do
    {:noreply,
     socket
     |> assign(:filter, Filters.parse_reason(raw))
     |> recompute_rows()
     |> close_menu()}
  end

  @impl true
  def handle_event("toggle_assignee_menu", _params, socket) do
    {:noreply,
     socket
     |> assign(:assignee_menu_open, not socket.assigns.assignee_menu_open)
     |> assign(:date_menu_open, false)
     |> close_menu()}
  end

  @impl true
  def handle_event("close_assignee_menu", _params, socket) do
    {:noreply, assign(socket, :assignee_menu_open, false)}
  end

  @impl true
  def handle_event("filter_assignee", %{"assignee" => raw}, socket) do
    {:noreply,
     socket
     |> assign(:assignee_filter, Filters.parse_assignee(raw))
     |> assign(:assignee_menu_open, false)
     |> recompute_rows()
     |> close_menu()}
  end

  @impl true
  def handle_event("toggle_date_menu", _params, socket) do
    {:noreply,
     socket
     |> assign(:date_menu_open, not socket.assigns.date_menu_open)
     |> assign(:assignee_menu_open, false)
     |> close_menu()}
  end

  @impl true
  def handle_event("filter_date_range", params, socket) do
    {:noreply,
     socket
     |> assign(:date_from, Filters.parse_date(params["from"]))
     |> assign(:date_to, Filters.parse_date(params["to"]))
     |> assign(:date_menu_open, false)
     |> recompute_rows()
     |> close_menu()}
  end

  @impl true
  def handle_event("clear_date_range", _params, socket) do
    {:noreply,
     socket
     |> assign(:date_from, nil)
     |> assign(:date_to, nil)
     |> assign(:date_menu_open, false)
     |> recompute_rows()
     |> close_menu()}
  end

  @impl true
  def handle_event("search_archive", %{"query" => query}, socket) do
    {:noreply,
     socket
     |> assign(:search_query, String.trim(query))
     |> recompute_rows()
     |> close_menu()}
  end

  @impl true
  def handle_event("open_archive_menu", %{"id" => id}, socket) do
    {:noreply, assign(socket, :menu_open_for, to_string(id))}
  end

  @impl true
  def handle_event("close_archive_menu", _params, socket) do
    {:noreply, close_menu(socket)}
  end

  @impl true
  def handle_event("toggle_goal_group", %{"group_key" => key}, socket) when is_binary(key) do
    {:noreply,
     assign(
       socket,
       :collapsed_goal_groups,
       toggle_member(socket.assigns.collapsed_goal_groups, key)
     )}
  end

  @impl true
  def handle_event("toggle_all_goal_groups", _params, socket) do
    current = socket.assigns.collapsed_goal_groups
    key_list = collapsible_group_keys(socket.assigns.rows)
    keys = MapSet.new(key_list)

    # Union to collapse / difference to expand over the collapsible group keys,
    # so the toggle composes cleanly with any per-group chevron state already in
    # the set.
    collapsed =
      if all_keys_collapsed?(key_list, current) do
        MapSet.difference(current, keys)
      else
        MapSet.union(current, keys)
      end

    {:noreply, assign(socket, :collapsed_goal_groups, collapsed)}
  end

  @impl true
  def handle_event("bulk_archive_old", _params, socket) do
    socket = Access.refresh(socket)

    if socket.assigns.can_modify do
      perform_bulk_archive(socket)
    else
      {:noreply,
       put_flash(
         socket,
         :error,
         gettext("You do not have permission to archive tasks on this board")
       )}
    end
  end

  @impl true
  def handle_event("unarchive", %{"id" => id}, socket) do
    socket = Access.refresh(socket)

    socket
    |> authorize_modify_for_archived(id)
    |> case do
      {:ok, task} -> perform_unarchive(socket, task)
      {:error, reason} -> {:noreply, flash_for(socket, :unarchive, reason)}
    end
  end

  @impl true
  def handle_event("delete", %{"id" => id}, socket) do
    socket = Access.refresh(socket)

    socket
    |> authorize_modify_for_archived(id)
    |> case do
      {:ok, task} -> perform_delete(socket, task)
      {:error, reason} -> {:noreply, flash_for(socket, :delete, reason)}
    end
  end

  # --- PubSub --------------------------------------------------------------

  # Only a change that can show here reloads the page, and a burst of them
  # reloads it once (KanbanWeb.ArchiveLive.Reload, D486).
  @impl true
  def handle_info({Kanban.Tasks, event, task}, socket)
      when event in [:task_updated, :task_deleted] do
    if Reload.relevant?(socket.assigns.all_rows, task, event) do
      {:noreply, schedule_reload(socket)}
    else
      {:noreply, socket}
    end
  end

  def handle_info(:reload_archive, socket) do
    {:noreply, socket |> assign(:reload_timer, nil) |> reload()}
  end

  def handle_info({Kanban.Attachments, :attachment_changed, _payload}, socket),
    do: {:noreply, assign_attachments(socket)}

  # Membership changes can take the viewer's rights away; a column delete
  # removes archived rows and a bulk archive elsewhere adds them (D486).
  def handle_info({Kanban.Boards, :members_changed, _board_id}, socket) do
    case Access.refresh(socket) do
      %{assigns: %{user_access: nil}} = socket -> {:noreply, leave_board(socket)}
      socket -> {:noreply, close_menu(socket)}
    end
  end

  def handle_info({source, event, _board_id}, socket)
      when {source, event} in [
             {Kanban.Columns, :columns_changed},
             {Kanban.Tasks, :tasks_bulk_archived}
           ],
      do: {:noreply, schedule_reload(socket)}

  # Deleting a comment deletes its files through the database cascade, with
  # no attachment broadcast of its own, and the file count here includes
  # comment files, so a comment change recounts them too.
  def handle_info({Kanban.Tasks.Comments, :comment_changed, _payload}, socket),
    do: {:noreply, assign_attachments(socket)}

  @impl true
  def handle_info(_msg, socket), do: {:noreply, socket}

  # --- State ---------------------------------------------------------------

  defp assign_archive_state(socket, board, user) do
    subscribe_to_board_updates(socket, board.id)

    all_rows = load_rows(board.id)
    stats = load_stats(board.id)

    socket
    |> assign(:page_title, "Stride · Archive")
    |> assign(:board, board)
    |> Access.assign_access(Boards.get_user_access(board.id, user.id))
    |> assign_default_filters()
    |> assign(:all_rows, all_rows)
    |> assign(:rows, all_rows)
    |> assign(:stats, stats)
    |> assign(:menu_open_for, nil)
    |> assign(:collapsed_goal_groups, MapSet.new())
    |> assign(:reload_timer, nil)
    |> assign_attachments()
  end

  # The reset state for every filter dimension — reason, assignee (and its
  # dropdown), and the date range. Grouped so mount stays under the per-function
  # complexity cap as dimensions are added.
  defp assign_default_filters(socket) do
    assign(socket, %{
      filter: :all,
      assignee_filter: :all,
      assignee_menu_open: false,
      date_from: nil,
      date_to: nil,
      date_menu_open: false,
      search_query: ""
    })
  end

  defp reload(socket) do
    case Access.refresh(socket) do
      %{assigns: %{user_access: nil}} = socket ->
        leave_board(socket)

      socket ->
        socket
        |> assign(:all_rows, load_rows(socket.assigns.board.id))
        |> recompute_rows()
        |> assign(:stats, load_stats(socket.assigns.board.id))
        |> assign_attachments()
        |> close_menu()
    end
  end

  defp leave_board(socket) do
    socket |> put_flash(:error, gettext("Board not found")) |> push_navigate(to: ~p"/boards")
  end

  defp schedule_reload(socket) do
    case Reload.plan(socket.assigns.reload_timer) do
      :pending -> socket
      :now -> reload(socket)
      {:later, timer} -> assign(socket, :reload_timer, timer)
    end
  end

  # The files of every archived task, read once for the board. Checking the
  # plan first keeps a free board's page from recording a feature refusal on
  # every load; a non-member's refusal leaves the map empty.
  defp assign_attachments(socket) do
    %{board: board, all_rows: rows, current_scope: scope} = socket.assigns

    by_task =
      with true <- Plans.board_unlocked?(board.id),
           {:ok, by_task} <-
             Attachments.list_attachments_by_task(scope, board.id, Enum.map(rows, & &1.id)) do
        by_task
      else
        _hidden -> %{}
      end

    assign(socket, :attachments_by_task, by_task)
  end

  defp load_rows(board_id), do: Archives.list_archived_for_board(board_id)

  defp load_stats(board_id), do: Archives.archive_stats_for_board(board_id)

  # Re-derive the visible :rows from :all_rows by composing every filter
  # dimension (reason, then assignee, then date range). Every event/reload
  # that changes any dimension or reloads the rows must route through here so
  # no filter silently resets another.
  defp recompute_rows(socket) do
    rows =
      socket.assigns.all_rows
      |> Filters.apply_reason(socket.assigns.filter)
      |> Filters.apply_assignee(socket.assigns.assignee_filter)
      |> Filters.apply_date_range(
        socket.assigns.date_from,
        socket.assigns.date_to,
        socket.assigns.timezone
      )
      |> Filters.apply_search(socket.assigns.search_query)

    assign(socket, :rows, rows)
  end

  defp close_menu(socket), do: assign(socket, :menu_open_for, nil)

  # --- Goal grouping for the table body ------------------------------------

  # The archive renders one flat list of goal groups (each goal's own row with
  # its chevron and nested children) plus the "Tasks Without Goals" group — no
  # month sections. Keys are the plain group_rows_by_goal/1 keys
  # ("goal:<id>" / "no_goal").
  defp goal_groups(rows), do: Tasks.group_rows_by_goal(rows)

  # A goal group renders expanded unless the user has collapsed it. Tracking
  # collapsed keys (rather than expanded ones) means the default — empty set —
  # is "all expanded", and keys that vanish after a filter/reload are simply
  # ignored instead of needing recomputation.
  defp group_expanded?(collapsed, key), do: not MapSet.member?(collapsed, key)

  # The keys of the currently-visible groups that have children — every group
  # that renders a chevron is collapsible and is targeted by the expand/
  # collapse-all control. This includes the "Tasks Without Goals" group
  # (kind :no_goal) alongside the goal groups. Derived in-memory from the
  # already-loaded (filtered) @rows; no Ecto query.
  defp collapsible_group_keys(rows) do
    rows
    |> goal_groups()
    |> Enum.filter(&(&1.child_rows != []))
    |> Enum.map(& &1.key)
  end

  # True when every collapsible group is currently collapsed. An empty key list
  # is treated as "not all collapsed" so the expand/collapse-all control is
  # never shown (and never labelled) for a board with no collapsible groups.
  defp all_keys_collapsed?([], _collapsed), do: false
  defp all_keys_collapsed?(keys, collapsed), do: Enum.all?(keys, &MapSet.member?(collapsed, &1))

  defp all_groups_collapsed?(rows, collapsed) do
    all_keys_collapsed?(collapsible_group_keys(rows), collapsed)
  end

  # Flip a member's presence in a MapSet: drop it when present, add it when
  # absent. Backs the per-goal-group collapse state.
  defp toggle_member(set, member) do
    if MapSet.member?(set, member),
      do: MapSet.delete(set, member),
      else: MapSet.put(set, member)
  end

  # --- Mutations -----------------------------------------------------------

  defp perform_bulk_archive(socket) do
    board_id = socket.assigns.board.id
    {:ok, count} = Tasks.bulk_archive_completed_tasks_older_than(board_id)

    {:noreply,
     socket
     |> put_flash(:info, bulk_archive_flash(count))
     |> reload()}
  end

  defp bulk_archive_flash(0), do: gettext("No completed tasks older than 30 days were found.")

  defp bulk_archive_flash(1), do: gettext("Archived 1 completed task older than 30 days.")

  defp bulk_archive_flash(count) do
    gettext("Archived %{count} completed tasks older than 30 days.", count: count)
  end

  defp perform_unarchive(socket, task) do
    case Tasks.unarchive_task(task) do
      {:ok, _task} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Task unarchived successfully"))
         |> reload()}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, gettext("Failed to unarchive task"))}
    end
  end

  defp perform_delete(socket, task) do
    case Tasks.delete_task(task, socket.assigns.current_scope.user) do
      {:ok, _task} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Task deleted successfully"))
         |> reload()}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, gettext("Failed to delete task"))}
    end
  end

  defp flash_for(socket, :unarchive, :not_authorized) do
    put_flash(
      socket,
      :error,
      gettext("You do not have permission to unarchive tasks on this board")
    )
  end

  defp flash_for(socket, :delete, :not_authorized) do
    put_flash(
      socket,
      :error,
      gettext("You do not have permission to delete tasks on this board")
    )
  end

  defp flash_for(socket, :unarchive, _other) do
    put_flash(socket, :error, gettext("Failed to unarchive task"))
  end

  defp flash_for(socket, :delete, _other) do
    put_flash(socket, :error, gettext("Failed to delete task"))
  end

  # --- Lookup helpers ------------------------------------------------------

  defp authorize_modify_for_archived(socket, raw_id) do
    if socket.assigns.can_modify do
      lookup_archived_task(socket, raw_id)
    else
      {:error, :not_authorized}
    end
  end

  defp lookup_archived_task(socket, raw_id) do
    with {:ok, id} <- IdParams.parse(raw_id),
         %{} = task <- Tasks.get_archived_task_for_board(id, socket.assigns.board.id) do
      {:ok, task}
    else
      _ -> {:error, :not_found}
    end
  end

  defp subscribe_to_board_updates(socket, board_id) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{board_id}")
    end
  end
end
