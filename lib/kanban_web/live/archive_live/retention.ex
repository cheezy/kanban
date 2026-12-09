defmodule KanbanWeb.ArchiveLive.Retention do
  @moduledoc """
  Assigns what the Archive page shows about how long archived tasks are kept:
  `:retention`, the board's `Kanban.Archives.RetentionStatus`, and
  `:row_states`, each archived row's state by task id. Read through
  `Kanban.Archives` on mount and on every reload, so a task archived or
  unarchived elsewhere gets its state with the existing broadcast, and a
  period changed elsewhere shows on the next load.
  """
  import Phoenix.Component, only: [assign: 3]

  alias Kanban.Archives

  @doc "Assigns `:retention` and `:row_states` from the socket's `:board` and `:all_rows`."
  @spec assign_retention(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def assign_retention(%{assigns: %{board: board, all_rows: rows}} = socket) do
    status = Archives.retention_status(board)

    socket
    |> assign(:retention, status)
    |> assign(:row_states, Archives.retention_row_states(status, rows))
  end
end
