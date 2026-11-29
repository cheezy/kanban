defmodule KanbanWeb.TargetLive.Archived do
  @moduledoc """
  Archived delivery targets at `/targets/archived`, with a per-row Unarchive
  action.

  The archived mirror of the active-target surfaces: mounts inside the
  `:require_authenticated_user` live_session and lists via
  `Kanban.Targets.list_archived_targets/1`, which board-scopes visibility
  exactly as `list_targets/1` does — a target is visible through its accessible
  member goals, so an archived target with no member goal on a board the caller
  can reach is not listed here at all.

  Unarchiving delegates to `Kanban.Targets.unarchive_target/2`, which is
  *owner*-gated via `get_owned_target/2`. That asymmetry is deliberate and
  load-bearing: listing is board-scoped but mutation is owner-scoped, so a user
  who shares a board can SEE a colleague's archived target and will get
  `{:error, :not_found}` on unarchive. The row action is a convenience; the
  context call is the authorization. The same branch covers a race with a
  concurrent delete.

  A row links to the read-only drill-down at `/targets/:id`, which opens for
  the owner or for a member who can access the board of every member goal
  (`Kanban.Targets.get_viewable_target/2`). So a colleague who shares every
  board of an archived target lands on its drill-down, while one missing a
  board lands on the not-found flash. Unarchive stays owner-only either way.

  On success the list is re-read from the context and re-assigned, which drops
  the now-active target from the rendered list without a page reload. All Ecto
  access lives in `Kanban.Targets`; this LiveView issues no queries.
  """
  use KanbanWeb, :live_view

  alias Kanban.Targets
  alias KanbanWeb.TimeAgo

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, gettext("Archived targets"))
     |> load_targets()}
  end

  # The row is only rendered for targets the caller can SEE (board-scoped), which
  # is a strictly wider set than the ones they may unarchive (owner-scoped).
  # unarchive_target/2 re-checks ownership server-side, so a not-owned id — or a
  # stale row whose target was deleted meanwhile — is refused here, not trusted.
  #
  # The id is parsed before it reaches the context: it arrives from the client
  # over the socket and an uncastable value (`"abc"`) would raise
  # Ecto.Query.CastError inside the query and take the LiveView down. A
  # malformed id is indistinguishable from a missing one, so it lands in the
  # same not-found branch. Mirrors ArchiveLive.Index's parse_id/1.
  @impl true
  def handle_event("unarchive", %{"id" => id}, socket) do
    with {:ok, target_id} <- parse_id(id),
         {:ok, _target} <- Targets.unarchive_target(socket.assigns.current_scope, target_id) do
      {:noreply, target_unarchived(socket)}
    else
      {:error, %Ecto.Changeset{}} -> {:noreply, flash_error(socket, unarchive_failed_message())}
      _ -> {:noreply, flash_error(socket, not_found_message())}
    end
  end

  # Postgres bigint ceiling. Integer.parse/1 is unbounded and LiveView params are
  # JSON-decoded, so both "9223372036854775808" (a string) and 9223372036854775808
  # (a JSON number) reach parse_id/1 and would raise DBConnection.EncodeError when
  # Ecto tried to encode them as a bigint parameter. Ids are positive serials, so
  # 0 and negatives are rejected here too — every out-of-range value falls through
  # to the catch-all :error clause and lands in the existing not-found branch.
  @max_bigint 0x7FFFFFFFFFFFFFFF

  defp parse_id(id) when is_integer(id) and id in 1..@max_bigint, do: {:ok, id}

  defp parse_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {n, ""} when n in 1..@max_bigint -> {:ok, n}
      _ -> :error
    end
  end

  defp parse_id(_), do: :error

  defp target_unarchived(socket) do
    socket
    |> put_flash(:info, gettext("Target unarchived successfully"))
    |> load_targets()
  end

  defp flash_error(socket, message), do: put_flash(socket, :error, message)

  defp not_found_message, do: gettext("Target not found")

  defp unarchive_failed_message, do: gettext("Failed to unarchive target")

  # Re-reads the list from the context after a mutation so the unarchived target
  # drops out of the render. Shared with mount/3 so both paths build the assign
  # identically.
  defp load_targets(socket) do
    assign(socket, :targets, Targets.list_archived_targets(socket.assigns.current_scope))
  end

  defp format_date(%Date{} = date), do: KanbanWeb.LocalTime.format(date, :short_date)
end
