defmodule KanbanWeb.ProgramLive.Archived do
  @moduledoc """
  Archived Programs at `/programs/archived`, with a per-row Unarchive action.

  The archived mirror of the Programs strip: mounts inside the
  `:require_authenticated_user` live_session and lists via
  `Kanban.Programs.list_archived_programs/1`, which board-scopes visibility
  exactly as the active listing does — a program is visible through its
  accessible member targets.

  Unarchiving delegates to `Kanban.Programs.unarchive_program/2`, which is
  *owner*-gated. Listing is board-scoped but mutation is owner-scoped, so a
  user who shares a board can SEE a colleague's archived program and gets the
  not-found flash on unarchive. The row action is a convenience; the context
  call is the authorization. The same branch covers a race with a concurrent
  delete, and a malformed id arriving over the socket.

  A row links to the detail page at `/programs/:id`, which opens for the owner
  only (`Kanban.Programs.get_owned_program/2`). On success the list is re-read
  from the context, which drops the now-active program from the render. All
  Ecto access lives in `Kanban.Programs`; this LiveView issues no queries.
  """
  use KanbanWeb, :live_view

  alias Kanban.Programs
  alias KanbanWeb.IdParams
  alias KanbanWeb.TimeAgo

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, gettext("Archived programs"))
     |> load_programs()}
  end

  # The id arrives from the client, so it is parsed before it reaches the
  # context; a malformed id is indistinguishable from a missing one and lands
  # in the same not-found branch. unarchive_program/2 re-checks ownership.
  @impl true
  def handle_event("unarchive", %{"id" => id}, socket) do
    with {:ok, program_id} <- IdParams.parse(id),
         {:ok, _program} <- Programs.unarchive_program(socket.assigns.current_scope, program_id) do
      {:noreply, program_unarchived(socket)}
    else
      {:error, %Ecto.Changeset{}} -> {:noreply, flash_error(socket, unarchive_failed_message())}
      _ -> {:noreply, flash_error(socket, not_found_message())}
    end
  end

  defp program_unarchived(socket) do
    socket
    |> put_flash(:info, gettext("Program unarchived successfully"))
    |> load_programs()
  end

  defp flash_error(socket, message), do: put_flash(socket, :error, message)

  defp not_found_message, do: gettext("Program not found")

  defp unarchive_failed_message, do: gettext("Failed to unarchive program")

  defp load_programs(socket) do
    assign(socket, :programs, Programs.list_archived_programs(socket.assigns.current_scope))
  end

  defp format_date(%Date{} = date), do: KanbanWeb.LocalTime.format(date, :short_date)
end
