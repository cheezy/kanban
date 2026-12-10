defmodule KanbanWeb.ProgramLive.Show do
  @moduledoc """
  Detail page for a single Program at `/programs/:id`.

  Renders the `KanbanWeb.ProgramProgressHeader` hero (pooled percentage,
  progress bar, status badge, "Due." and "Est.") followed by one
  `KanbanWeb.ProgramTargetRow` per member target, each with its own status,
  dates and progress and each linking to `/targets/:id`. The row badges are
  what show which target is holding the program back. Behind
  `:target_dependencies`, a row whose estimate a predecessor moved also says
  which target it waits on (W3164).

  Mounts inside the `:require_authenticated_user` live_session and loads the
  program with `Kanban.Programs.get_owned_program/2`, so only its owner can
  open it — an empty, still-memberless program included. Anyone else, and any
  missing or malformed id, is redirected to `/boards` with the same
  "Program not found" flash, so the page never reveals that a program exists.
  The member-target rows come from `Kanban.Programs.get_program_progress/3`,
  which board-scopes every read, so a target on a board the owner can no
  longer reach drops out of the rows and the totals.

  The Archive action renders only when the derived status is `:complete` and
  the program is not already archived, and delegates to
  `Kanban.Programs.archive_program/2`, which re-derives that status
  server-side — the hidden button is a UI affordance, never the gate. On
  success the page navigates to `/programs/archived`, where the program now
  lives. An archived program stays a valid destination: the header says so
  with an indicator pill, hides the Archive button and points its back-link at
  `/programs/archived`.

  All Ecto access lives in `Kanban.Programs`; this LiveView issues no queries.
  """
  use KanbanWeb, :live_view

  alias Kanban.FeatureFlags
  alias Kanban.Programs
  alias Kanban.Targets.AppDependencies
  alias KanbanWeb.IdParams
  alias KanbanWeb.ProgramProgressHeader
  alias KanbanWeb.ProgramTargetRow
  alias KanbanWeb.TimeAgo

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    scope = socket.assigns.current_scope

    with {:ok, program_id} <- IdParams.parse(id),
         {:ok, program} <- Programs.get_owned_program(scope, program_id) do
      {:ok, assign_progress(socket, program)}
    else
      _ -> {:ok, program_not_found(socket)}
    end
  end

  # The button is gated on the derived :complete status, but that gate is a UI
  # affordance only — Programs.archive_program/2 re-checks ownership AND
  # completeness server-side, so a stale page (a target changed in another tab)
  # is refused here rather than trusted.
  @impl true
  def handle_event("archive_program", _params, socket) do
    case Programs.archive_program(socket.assigns.current_scope, socket.assigns.program.id) do
      {:ok, _program} -> {:noreply, program_archived(socket)}
      {:error, :not_complete} -> {:noreply, flash_error(socket, not_complete_message())}
      {:error, :not_found} -> {:noreply, program_not_found(socket)}
      {:error, %Ecto.Changeset{}} -> {:noreply, flash_error(socket, archive_failed_message())}
    end
  end

  defp program_archived(socket) do
    socket
    |> put_flash(:info, gettext("Program archived successfully"))
    |> push_navigate(to: ~p"/programs/archived")
  end

  # Shared by mount/3 and the archive event so both render the same message and
  # destination for a program that is missing or not the caller's.
  defp program_not_found(socket) do
    socket
    |> put_flash(:error, gettext("Program not found"))
    |> push_navigate(to: ~p"/boards")
  end

  defp flash_error(socket, message), do: put_flash(socket, :error, message)

  defp not_complete_message, do: gettext("Only a complete program can be archived")

  defp archive_failed_message, do: gettext("Failed to archive program")

  # Status derives against the viewer's local instant, as on the boards strip,
  # so the badge here agrees with the Programs strip card (D123, D212).
  defp assign_progress(socket, program) do
    scope = socket.assigns.current_scope
    now = Kanban.Timezone.local_now(socket.assigns.timezone)
    progress = Programs.get_program_progress(scope, program, now)

    socket
    |> assign(:program, program)
    |> assign(:archived?, not is_nil(program.archived_at))
    |> assign(:summary, progress.summary)
    |> assign(:targets, progress.targets)
    |> assign_waiting_on(scope, progress.targets)
    |> assign(:page_title, program.name)
  end

  # Behind :target_dependencies, checked with the current scope: the
  # predecessor that moved each row's estimate, named only when the viewer can
  # see it (W3164). One batch for every row.
  defp assign_waiting_on(socket, scope, targets) do
    case FeatureFlags.enabled?(scope, :target_dependencies) do
      true ->
        assign(socket,
          dependencies?: true,
          waiting_on: AppDependencies.resolve_waiting_on(scope, targets)
        )

      false ->
        assign(socket, dependencies?: false, waiting_on: %{})
    end
  end
end
