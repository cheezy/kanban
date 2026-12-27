defmodule KanbanWeb.AgentsLive.DataLoader do
  @moduledoc """
  The data-load path for `KanbanWeb.AgentsLive`, extracted from the LiveView to
  keep it under the module-size guideline.

  A load fetches the board-scoped task sets once through `Kanban.Agents.LiveRoster`
  (no Ecto in the LiveView, W1734) and hands them to
  `KanbanWeb.AgentsLive.WallState.load/2`, which derives the page. It builds no
  delivery rollup: each target's status and its interventions are on the target page
  (W3183). A DB error keeps the last-good data (D125), without that of a board the
  viewer has lost since (`board_lost/1`), and counts the failures in a row in
  `load_failures`, by which `KanbanWeb.AgentsLive.NextLoad` tries again. The load that
  works takes the failure's message off the page. The disconnected mount gets
  the empty wall instead, with no query.

  This module also works out the counts of the stat cards (`count_assigns/3`) and
  reads the selected agent's live panel. The page keeps the agents and the sets they
  came from (`agents`, `task_sets`), so `KanbanWeb.AgentsLive.Activity` can apply a
  broadcast event without a query.

  The LiveView keeps the mount/event/info callbacks that call into this module.
  """

  use Gettext, backend: KanbanWeb.Gettext

  import Phoenix.Component, only: [assign: 2]
  import Phoenix.LiveView, only: [clear_flash: 2, put_flash: 3]

  alias Kanban.Agents
  alias Kanban.Agents.LivePanel
  alias Kanban.Agents.LiveRoster
  alias Kanban.Agents.Metrics
  alias KanbanWeb.AgentsLive.WallState

  require Logger

  # Zero-DB stand-in for the heavy load path, used on the disconnected mount so
  # the static first render is instant. It sets every assign a load sets (no
  # nil-crash in the template), so the shell renders the empty wall, replaced on
  # connect by the real load.
  @doc false
  def assign_placeholder_data(%{assigns: %{timezone: timezone}} = socket) do
    sets = LiveRoster.empty()

    socket
    |> WallState.configure()
    |> assign(agents: [], task_sets: sets, goal_targets: %{}, agent_panel: nil)
    |> assign(board_lost?: false, boards_changed?: false)
    |> assign(no_failures())
    |> assign(count_assigns([], %{task_sets: sets, timezone: timezone}))
    |> WallState.stream_tiles()
  end

  @doc false
  def load_agents_data(%{assigns: %{current_scope: scope, board_id: board_id}} = socket) do
    sets = LiveRoster.fetch(scope, board_id)

    socket
    |> drop_unbound_panel()
    |> WallState.load(sets)
    |> load_worked()
    |> assign(board_lost?: false, boards_changed?: false)
  rescue
    error in [DBConnection.ConnectionError, Postgrex.Error] ->
      socket |> drop_lost_boards() |> load_failed(error)
  end

  @doc "The assigns that `load_worked/1` and `load_failed/2` keep, before the first load."
  def no_failures, do: [load_failures: 0, failure_shown?: false]

  @doc "The socket after a load that worked, without the message of the failed ones."
  def load_worked(socket), do: socket |> clear_failure() |> assign(no_failures())

  @doc """
  The socket after a load that failed, with the data it had. Several failures in a row
  say so once on the page, so a retry neither brings back a message the viewer closed
  (D522) nor takes the place of another one, such as an action's refusal (D542).
  """
  def load_failed(%{assigns: %{load_failures: failures}} = socket, error) do
    log_failure(error)
    socket = assign(socket, load_failures: failures + 1)
    if socket.assigns.failure_shown?, do: socket, else: show_failure(socket)
  end

  @doc """
  The socket with the message of `keep_last_data/2` while the last load has failed,
  unless another error shows. LiveView takes every message off when the page's address
  changes, and an action may have taken its place, though what the page shows is still
  out of date (D522).
  """
  def show_failure(%{assigns: %{load_failures: 0}} = socket), do: socket

  def show_failure(%{assigns: %{flash: flash}} = socket) do
    if Phoenix.Flash.get(flash, :error),
      do: socket,
      else: put_failure(socket)
  end

  defp put_failure(socket),
    do: socket |> put_flash(:error, failure_message()) |> assign(failure_shown?: true)

  # Takes back the message of `keep_last_data/2`, and no other.
  defp clear_failure(%{assigns: %{load_failures: 0}} = socket), do: socket

  defp clear_failure(%{assigns: %{flash: flash}} = socket) do
    if Phoenix.Flash.get(flash, :error) == failure_message(),
      do: clear_flash(socket, :error),
      else: socket
  end

  @doc """
  The socket after the viewer lost a board, until the next load has read the page again.
  Should that load fail, it keeps only what is of the boards still allowed (D521).

  What a release left on the page goes now, as it holds nothing that says which boards it
  was read from.
  """
  def board_lost(socket),
    do: socket |> drop_released_panel() |> boards_changed() |> assign(board_lost?: true)

  @doc """
  The socket after a change of the boards the page shows, until the next load that works.
  That one reads the panel through the viewer's scope alone (`drop_unbound_panel/1`);
  while loads fail, the panel stays open as it is (D522).
  """
  def boards_changed(socket), do: assign(socket, boards_changed?: true)

  defp drop_lost_boards(%{assigns: %{board_lost?: true, boards: boards}} = socket),
    do: socket |> WallState.keep_boards(MapSet.new(boards, & &1.id)) |> assign(board_lost?: false)

  defp drop_lost_boards(socket), do: socket

  @doc """
  Logs a failed reload and says so in a flash, keeping the last-good or
  placeholder assigns already on the socket.

  A transient DB failure (e.g. a statement timeout on a large history) must not
  crash the LiveView → "Something went wrong" → reconnect → remount → reload loop
  (D125). Callers rescue only DB connection and timeout errors; any other
  exception re-raises so genuine logic bugs are never masked.
  """
  def keep_last_data(socket, error) do
    log_failure(error)
    put_failure(socket)
  end

  @doc "Logs a failed read of the page, which keeps the data it had."
  def log_failure(error) do
    Logger.error("[AgentsLive] load failed, keeping last-good data: " <> Exception.message(error))
  end

  defp failure_message,
    do: gettext("Agent data could not be refreshed just now. Showing the last available data.")

  @doc """
  The counts of the page's stat cards: the fleet health of `agents`, and the tasks
  created, claimed, completed and approved today in the viewer's timezone.

  Runs no query, so the page works the counts out again on a load, a broadcast
  and a tick. Give it every agent of the page, not those of the chosen status.
  `today` is the viewer's current day, read from the clock when it is nil.
  """
  @spec count_assigns(
          [Agents.Agent.t()],
          %{
            :task_sets => %{:tasks => [map()], optional(any()) => any()},
            :timezone => String.t(),
            optional(any()) => any()
          },
          Date.t() | nil
        ) :: %{fleet_health: map(), between_tasks_count: non_neg_integer(), stats: map()}
  def count_assigns(agents, assigns, today \\ nil) do
    %{task_sets: %{tasks: tasks}, timezone: timezone} = assigns

    %{
      stats: Agents.header_stats_from(tasks, timezone, today),
      # Its :working is Agents.working_count_from/1 over the selected boards'
      # displayed roster: the same count the app's surfaces use (W3172).
      fleet_health: Agents.fleet_health_from(agents),
      # The between-tasks part of that :working, shown beside it as
      # "of which N between tasks" (W3259).
      between_tasks_count: Metrics.between_tasks_count_from(agents)
    }
  end

  # The selected agent's live panel (W3291), nil when no agent is selected or the
  # agent is not on the roster: it went dormant, or the board filter hides it.
  # `PanelSelection.load/2` then ends the selection. A load passes the sets it read,
  # so the panel refreshes with the tiles and from the same read; a selection reads
  # them again.
  @doc false
  def assign_agent_panel(socket, task_sets \\ nil) do
    assign(socket, agent_panel: agent_panel_for(socket.assigns, task_sets))
  end

  defp agent_panel_for(%{selected_agent: nil}, _task_sets), do: nil

  defp agent_panel_for(%{current_scope: scope} = assigns, task_sets) do
    sets = task_sets || LiveRoster.fetch(scope, assigns.board_id)

    case LivePanel.build(scope, assigns.selected_agent, timezone: assigns.timezone, sets: sets) do
      {:ok, panel} -> panel
      :not_found -> released_panel(assigns[:agent_panel], assigns.selected_agent)
    end
  end

  # An agent whose only work was a task just released here has left the roster;
  # the page keeps the emptied panel while that agent stays selected.
  defp released_panel(%{released: true, header: header} = panel, {name, owner_key}) do
    if header.name == name and header.owner_key == owner_key, do: panel
  end

  defp released_panel(_panel, _identity), do: nil

  # The loss of a board, or a change of the board filter, ends what a release left
  # on the page, so the next load reads the panel through the viewer's scope alone.
  # It ends a panel with no task too: no card in it says which board it is of.
  defp drop_unbound_panel(%{assigns: %{boards_changed?: false}} = socket), do: socket

  defp drop_unbound_panel(%{assigns: %{agent_panel: %{cards: []}}} = socket),
    do: assign(socket, agent_panel: nil)

  defp drop_unbound_panel(socket), do: drop_released_panel(socket)

  defp drop_released_panel(%{assigns: %{agent_panel: %{released: true}}} = socket),
    do: assign(socket, agent_panel: nil)

  defp drop_released_panel(socket), do: socket
end
