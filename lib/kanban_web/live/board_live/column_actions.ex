defmodule KanbanWeb.BoardLive.ColumnActions do
  @moduledoc """
  Column and board-display handlers for `KanbanWeb.BoardLive.Show`, extracted
  from the LiveView to keep it under the module-size guideline: opening the
  column-deletion confirmation step, deleting and reordering columns,
  toggling field visibility, and the column name and status helpers the board
  template and `KanbanWeb.BoardLive.Goals` use. The
  owner and AI-board checks stay in the LiveView's `handle_event/3` clauses.
  Flash strings are asserted in tests and shown to users — do not reword.
  """

  use Gettext, backend: KanbanWeb.Gettext

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [put_flash: 3, push_event: 3, stream: 4, stream_delete: 3]

  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.LegalHolds
  alias KanbanWeb.BoardLive.BoardState
  alias KanbanWeb.BoardLive.Show
  alias KanbanWeb.HoldNotice

  @doc """
  Opens the column-deletion confirmation step for the column `raw_id` names.

  Resolves the column on this board, counts its open and archived tasks and
  the tasks in other columns that depend on them at this moment, and assigns
  `:column_deletion` as
  `%{column_id: id, open: n, archived: m, dependents: d, held: boolean}`, which renders the
  `delete-column-modal`. While `d` is above zero the modal offers no delete.
  On a held board a column holding any task gets `held: true`, which shows
  the hold sentence and offers no delete. A column that is not on this board gets
  "Column not found on this board" and opens nothing. The caller has already
  run the owner and AI-board checks; any further refusal (such as a held
  board) belongs in this function.
  """
  def open_column_deletion(socket, raw_id) do
    with {:ok, column_id} <- Show.parse_task_id(raw_id),
         %Columns.Column{} = column <-
           Columns.get_column_for_board(column_id, socket.assigns.board.id) do
      {:noreply, assign(socket, :column_deletion, column_deletion_step(column, socket))}
    else
      _ ->
        {:noreply,
         socket
         |> assign(:column_deletion, nil)
         |> put_flash(:error, gettext("Column not found on this board"))}
    end
  end

  # On a held board a column that holds any task, open or archived, is
  # refused here with the hold sentence; an empty one still deletes (D16).
  # The held flag is read now, not from the page's assign, so a hold placed
  # since the page loaded is honoured.
  defp column_deletion_step(column, socket) do
    counts = Columns.count_column_tasks(column)

    Map.merge(counts, %{
      column_id: column.id,
      dependents: Columns.count_column_dependents(column),
      held: holds_task?(counts) and LegalHolds.held_board?(socket.assigns.board.id)
    })
  end

  defp holds_task?(%{open: open, archived: archived}), do: open + archived > 0

  @doc "Whether a `:column_deletion` step offers its Delete button."
  def column_deletion_allowed?(%{held: true}), do: false
  def column_deletion_allowed?(%{dependents: dependents}), do: dependents == 0

  @doc """
  The confirmation sentence the `delete-column-modal` shows for a
  `:column_deletion` step: the hold sentence when a legal hold refuses it,
  else why the column can't be deleted while tasks in
  other columns depend on its tasks, else both counts when the column holds
  tasks, and only "Delete this column?" when it holds none.
  """
  def column_deletion_prompt(%{held: true}), do: HoldNotice.sentence()

  def column_deletion_prompt(%{dependents: dependents}) when dependents > 0 do
    ngettext(
      "Cannot delete this column: %{count} task in another column depends on tasks in it. Remove those dependencies first.",
      "Cannot delete this column: %{count} tasks in other columns depend on tasks in it. Remove those dependencies first.",
      dependents
    )
  end

  def column_deletion_prompt(%{open: 0, archived: 0}), do: gettext("Delete this column?")

  def column_deletion_prompt(%{open: open, archived: archived}) do
    gettext(
      "Delete this column? It holds %{open_tasks} and %{archived_tasks}, which will be deleted with it.",
      open_tasks: ngettext("%{count} open task", "%{count} open tasks", open),
      archived_tasks: ngettext("%{count} archived task", "%{count} archived tasks", archived)
    )
  end

  @doc """
  Runs `fun` on `socket` only while the column a confirmation step stored is
  still on this board. A column, or its board, deleted elsewhere since the
  step opened gets "Column not found on this board" instead, before any access
  check can answer for a board that no longer exists.
  """
  def with_column_on_board(socket, column_id, fun) do
    case Columns.get_column_for_board(column_id, socket.assigns.board.id) do
      %Columns.Column{} -> fun.(socket)
      nil -> {:noreply, put_flash(socket, :error, gettext("Column not found on this board"))}
    end
  end

  def do_delete_column(socket, raw_id) do
    with {:ok, column_id} <- Show.parse_task_id(raw_id),
         %Columns.Column{} = column <-
           Columns.get_column_for_board(column_id, socket.assigns.board.id) do
      perform_column_deletion(socket, column)
    else
      _ ->
        {:noreply, put_flash(socket, :error, gettext("Column not found on this board"))}
    end
  end

  defp perform_column_deletion(socket, column) do
    case Columns.delete_column(column, socket.assigns.current_scope.user) do
      {:ok, _column} ->
        columns = Columns.list_columns(socket.assigns.board)

        {:noreply,
         socket
         |> put_flash(:info, gettext("Column deleted successfully"))
         |> assign(:has_columns, not Enum.empty?(columns))
         |> assign(:board_columns, columns)
         |> stream_delete(:columns, column)}

      {:error, reason} ->
        refuse_column_deletion(socket, reason)
    end
  end

  defp refuse_column_deletion(socket, :has_dependents) do
    {:noreply,
     put_flash(
       socket,
       :error,
       gettext(
         "Cannot delete column: tasks in other columns depend on its tasks. Remove those dependencies first."
       )
     )}
  end

  defp refuse_column_deletion(socket, :legal_hold), do: BoardState.refuse_held_delete(socket)

  defp refuse_column_deletion(socket, _changeset),
    do: {:noreply, put_flash(socket, :error, gettext("Failed to delete column"))}

  def do_toggle_field(socket, field_name) do
    board = socket.assigns.board
    current_visibility = socket.assigns.field_visibility

    new_visibility =
      Map.put(current_visibility, field_name, !Map.get(current_visibility, field_name, false))

    case Boards.update_field_visibility(
           board,
           new_visibility,
           socket.assigns.current_scope.user
         ) do
      {:ok, updated_board} ->
        {:noreply, assign(socket, :field_visibility, updated_board.field_visibility)}

      {:error, :unauthorized} ->
        {:noreply,
         put_flash(socket, :error, gettext("Only board owners can change field visibility"))}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, gettext("Failed to update field visibility"))}
    end
  end

  def do_move_column(socket, column_id, column_ids) do
    case KanbanWeb.IdParams.parse_list(column_ids) do
      {:ok, column_ids} -> reorder_columns(socket, column_id, column_ids)
      :error -> {:noreply, socket}
    end
  end

  defp reorder_columns(socket, column_id, column_ids) do
    require Logger

    Logger.info("Move column event: column_id=#{column_id}, new_order=#{inspect(column_ids)}")

    Columns.reorder_columns(
      socket.assigns.board,
      column_ids,
      socket.assigns.current_scope.user
    )

    columns = Columns.list_columns(socket.assigns.board)

    {:noreply,
     socket
     |> push_event("move_column_success", %{})
     |> stream(:columns, columns, reset: true)
     |> BoardState.load_tasks_for_columns(columns)}
  end

  @doc """
  Translates AI board column names if they match the standard keys.
  For AI optimized boards, column names are stored as English keys and translated dynamically.
  For custom boards, column names are returned as-is.
  """
  def translate_column_name(column_name) do
    case column_name do
      "Backlog" -> dgettext("boards", "Backlog")
      "Ready" -> dgettext("boards", "Ready")
      "Doing" -> dgettext("boards", "Doing")
      "Review" -> dgettext("boards", "Review")
      "Done" -> dgettext("boards", "Done")
      _ -> column_name
    end
  end

  @doc """
  Maps a column name to a canonical status atom for the per-column
  status-colored chrome (status dot color, empty-state hint copy).
  Falls back to `:backlog` for custom column names on non-AI-optimized
  boards.
  """
  def column_status(name) when is_binary(name) do
    case String.downcase(name) do
      "backlog" -> :backlog
      "ready" -> :ready
      "doing" -> :doing
      "review" -> :review
      "done" -> :done
      _ -> :backlog
    end
  end

  def column_status(_), do: :backlog
end
