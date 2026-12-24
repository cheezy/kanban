defmodule KanbanWeb.BoardLive.Index do
  use KanbanWeb, :live_view

  alias Kanban.Boards
  alias Kanban.LegalHolds
  alias Kanban.Programs
  alias Kanban.Targets
  alias Kanban.Workspaces.Current
  alias KanbanWeb.BoardAccent
  alias KanbanWeb.BoardLive.BoardGroups
  alias KanbanWeb.BoardsHeader
  alias KanbanWeb.ProgramsStrip
  alias KanbanWeb.TargetsStrip

  defp empty_state(assigns) do
    ~H"""
    <div class="flex items-center justify-center px-4" style="min-height: 60vh;">
      <div
        class="w-full grid gap-8 md:gap-12 items-center grid-cols-1 md:grid-cols-[1fr_auto]"
        style="max-width: 880px;"
      >
        <div
          class="flex flex-col items-start gap-4 text-left"
          style="max-width: 520px;"
        >
          <h1
            class="text-[26px] md:text-[30px]"
            style={[
              "margin: 0; font-weight: 600;",
              "letter-spacing: -0.025em; line-height: 1.15; color: var(--ink);",
              "text-wrap: balance;"
            ]}
          >
            {gettext("No boards yet.")}<br />{gettext("Let's start with one.")}
          </h1>
          <p style="margin: 0; font-size: 14.5px; line-height: 1.55; color: var(--ink-2); text-wrap: pretty;">
            {gettext(
              "A board is a workspace for a single product or codebase. Stride gives you the 5-column AI flow out of the box — your agents pull from Ready, humans approve in Review. You can change the columns later."
            )}
          </p>
          <div
            class="flex flex-col sm:flex-row sm:items-center gap-2 w-full sm:w-auto"
            style="margin-top: 6px;"
          >
            <.link navigate={~p"/boards/new?ai_optimized=true"} class="w-full sm:w-auto">
              <.button class="btn-primary btn-sm gap-2 w-full sm:w-auto">
                <.icon name="hero-plus" class="h-4 w-4" />
                {gettext("Create your first board")}
              </.button>
            </.link>
          </div>
        </div>

        <div class="hidden md:flex md:justify-center">
          <.boards_empty_diagram />
        </div>
      </div>
    </div>
    """
  end

  defp boards_empty_diagram(assigns) do
    ~H"""
    <div
      aria-hidden="true"
      style={[
        "width: 320px; height: 220px; padding: 14px;",
        "background: var(--surface); border: 1px solid var(--line);",
        "border-radius: 12px; box-shadow: var(--shadow-md);",
        "display: flex; flex-direction: column; gap: 10px;"
      ]}
    >
      <div style="display: flex; align-items: center; gap: 8px;">
        <span style="width: 26px; height: 26px; border-radius: 6px; background: var(--line);"></span>
        <span style="flex: 1; height: 10px; border-radius: 3px; background: var(--surface-sunken);"></span>
      </div>
      <span style="height: 8px; border-radius: 3px; background: var(--surface-sunken); width: 60%;"></span>
      <div style="height: 36px; background: var(--surface-sunken); border-radius: 6px; margin-top: 6px;">
      </div>
      <div style="display: grid; grid-template-columns: 1fr 1fr 1fr 1fr; gap: 4px; margin-top: 6px;">
        <div :for={_ <- 1..4} style="display: flex; flex-direction: column; gap: 4px;">
          <span style="height: 6px; background: var(--surface-sunken); border-radius: 2px; width: 60%;"></span>
          <span style="height: 14px; background: var(--line); border-radius: 3px; width: 50%;"></span>
        </div>
      </div>
      <div style="display: flex; gap: 4px; margin-top: auto;">
        <span style="width: 16px; height: 16px; border-radius: 8px; background: var(--line);"></span>
        <span style="width: 16px; height: 16px; border-radius: 8px; background: var(--line); margin-left: -6px;"></span>
        <span style="width: 16px; height: 16px; border-radius: 8px; background: var(--line); margin-left: -6px;"></span>
      </div>
    </div>
    """
  end

  # The boards index polls for fresh metrics every 30 seconds in
  # production. Tests override this via app env to avoid the timer
  # firing after the Ecto sandbox is checked back in.
  @default_refresh_interval_ms 30_000

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope
    timezone = socket.assigns.timezone
    boards = load_boards(scope.user)
    targets = load_targets(scope, timezone)
    programs = load_programs(scope, timezone)

    if connected?(socket), do: schedule_refresh()

    {:ok,
     socket
     |> assign(:nav_active, :boards)
     |> assign(:programs, programs)
     |> assign(:targets, targets)
     |> assign_boards(boards)}
  end

  defp schedule_refresh do
    case refresh_interval_ms() do
      ms when is_integer(ms) and ms > 0 ->
        Process.send_after(self(), :refresh_metrics, ms)

      _ ->
        :noop
    end
  end

  defp refresh_interval_ms do
    Application.get_env(:kanban, :board_index_refresh_ms, @default_refresh_interval_ms)
  end

  @impl true
  def handle_info(:refresh_metrics, socket) do
    scope = socket.assigns.current_scope
    boards = load_boards(scope.user)
    targets = load_targets(scope, socket.assigns.timezone)
    programs = load_programs(scope, socket.assigns.timezone)
    schedule_refresh()

    {:noreply,
     socket
     |> assign(:programs, programs)
     |> assign(:targets, targets)
     |> assign_boards(boards)}
  end

  # The one place the board list reaches the page, so mount/3, the
  # :refresh_metrics poll and the post-delete reload cannot drift apart. A user
  # with a current workspace gets three groups; everyone else the flat list
  # (Kanban.Workspaces.Current.group_boards/2 returns nil for them).
  defp assign_boards(socket, boards) do
    scope = socket.assigns.current_scope
    groups = Current.group_boards(boards, scope)

    socket
    |> assign(:has_boards, not Enum.empty?(boards))
    |> assign(:active_count, length(boards))
    |> assign_workspace_header(scope.user, boards)
    |> assign(:current_workspace, scope.workspace)
    |> stream_boards(boards, groups)
  end

  defp stream_boards(socket, boards, nil) do
    socket
    |> assign(:grouped, false)
    |> stream(:boards, boards, reset: true)
  end

  defp stream_boards(socket, _boards, groups) do
    socket
    |> assign(:grouped, true)
    |> assign(:group_counts, Map.new(groups, fn {group, list} -> {group, length(list)} end))
    |> stream(:workspace_boards, groups.workspace, reset: true)
    |> stream(:personal_boards, groups.personal, reset: true)
    |> stream(:shared_boards, groups.shared, reset: true)
  end

  # Each board carries `held`, from one query for the whole list, so a card
  # can disable its Delete while a legal hold covers the board.
  defp load_boards(user) do
    boards =
      user
      |> Boards.list_boards_with_metrics()
      |> BoardAccent.assign_to_boards()

    held = boards |> Enum.map(& &1.id) |> LegalHolds.held_board_ids()
    Enum.map(boards, &Map.put(&1, :held, MapSet.member?(held, &1.id)))
  end

  # Both header aggregates in one place so mount/3, the :refresh_metrics poll
  # and the post-delete reload cannot drift apart — a header left stale after
  # the first poll is exactly the failure this prevents.
  #
  # The counts fold over the boards the caller ALREADY loaded, which preserves
  # workspace_metrics_from/1's zero-query property; the roster is not derivable
  # from them and costs a fixed three queries.
  #
  # Both arguments must come from the current scope: workspace_metrics_from/1
  # does no scope filtering of its own — it sums whatever it is handed — and
  # `user` is what scopes the roster, so the header can never aggregate across
  # users.
  defp assign_workspace_header(socket, user, boards) do
    socket
    |> assign(:workspace_metrics, Boards.workspace_metrics_from(boards))
    |> assign(:workspace_members, Boards.list_workspace_members(user))
  end

  # Anchor delivery-target status on the viewer's local instant (not the
  # server's UTC clock) so the boards TargetsStrip agrees with
  # Kanban.Targets.DeliveryRollup (the apps' read), which already anchors on
  # the viewer's timezone. See D123.
  #
  # The anchor is an instant rather than a bare local date because the
  # completion estimate needs the time of day to tell whether the remaining
  # work fits inside the rest of the local day (D212). The calendar day the
  # status derives against is taken from this same value downstream.
  defp load_targets(scope, timezone) do
    Targets.list_targets_with_status(scope, Kanban.Timezone.local_now(timezone))
  end

  # Programs are loaded alongside the targets, on mount and on every refresh,
  # anchored on the same viewer-local instant (D123). The context lists only
  # programs the viewer can see, and a viewer with none costs a single list
  # query: no member or lead-time query runs for an empty list.
  defp load_programs(scope, timezone) do
    Programs.list_programs_with_status(scope, Kanban.Timezone.local_now(timezone))
  end

  @impl true
  def handle_params(_params, _url, socket) do
    {:noreply, assign(socket, :page_title, "Stride")}
  end

  @impl true
  def handle_event("delete", %{"id" => id}, socket) do
    user = socket.assigns.current_scope.user

    case Boards.get_board(id, user) do
      {:ok, board} -> attempt_board_deletion(socket, board, user)
      {:error, :not_found} -> board_not_found_response(socket)
    end
  end

  defp attempt_board_deletion(socket, board, user) do
    case Boards.delete_board(board, user) do
      {:ok, _} ->
        {:noreply, assign_boards(socket, load_boards(user))}

      {:error, :unauthorized} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("Only the board owner can delete this board"))
         |> push_navigate(to: ~p"/boards")}

      # Someone else deleted the board while this waited for it.
      {:error, :not_found} ->
        board_not_found_response(socket)

      # The card was hidden on click; reloading the page brings it back.
      {:error, :legal_hold} ->
        {:noreply,
         socket
         |> put_flash(:error, KanbanWeb.HoldNotice.refusal_message())
         |> push_navigate(to: ~p"/boards")}
    end
  end

  defp board_not_found_response(socket) do
    {:noreply,
     socket
     |> put_flash(:error, gettext("Board not found"))
     |> push_navigate(to: ~p"/boards")}
  end
end
