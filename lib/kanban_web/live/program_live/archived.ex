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

  Only the owner's rows link to the detail page at `/programs/:id` and carry
  the Unarchive button, because both open for the owner only
  (`Kanban.Programs.get_owned_program/2`); anyone else sees the row as plain
  text, so the list never offers an action that answers "Program not found".
  On success the list is re-read from the context, which drops the now-active
  program from the render. All Ecto access lives in `Kanban.Programs`; this
  LiveView issues no queries.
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

  # Whether the signed-in person owns `program`, which decides whether its row
  # links to the owner-only detail page and offers Unarchive. Display only:
  # Programs.unarchive_program/2 re-checks ownership on the event.
  defp owned?(%{owner_id: owner_id}, %{user: %{id: owner_id}}) when not is_nil(owner_id),
    do: true

  defp owned?(_program, _scope), do: false

  attr :href, :any, required: true, doc: "the detail path, or false for a row without a link"
  attr :style, :list, required: true
  slot :inner_block, required: true

  # The row's name, date and age: a link for the owner, plain text otherwise.
  defp row_summary(%{href: href} = assigns) when is_binary(href) do
    ~H"""
    <.link navigate={@href} data-archived-program-link style={@style}>
      {render_slot(@inner_block)}
    </.link>
    """
  end

  defp row_summary(assigns) do
    ~H"""
    <div data-archived-program-summary style={@style}>
      {render_slot(@inner_block)}
    </div>
    """
  end
end
