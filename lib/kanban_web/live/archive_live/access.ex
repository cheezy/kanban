defmodule KanbanWeb.ArchiveLive.Access do
  @moduledoc """
  The viewer's board access on the Archive view (`KanbanWeb.ArchiveLive.Index`).

  Access is read at mount and read again before every unarchive, delete, bulk
  archive and reload, and whenever the board's members change, so a viewer who
  is downgraded or removed while the page is open loses the controls and the
  actions at once (D486).
  """

  import Phoenix.Component, only: [assign: 3]

  alias Kanban.Boards

  @doc """
  Assigns `:user_access`, `:can_modify` and `:is_owner` from an access level
  (`:owner`, `:modify`, `:read_only` or `nil` for no access).
  """
  @spec assign_access(Phoenix.LiveView.Socket.t(), atom() | nil) :: Phoenix.LiveView.Socket.t()
  def assign_access(socket, user_access) do
    socket
    |> assign(:user_access, user_access)
    |> assign(:can_modify, user_access in [:owner, :modify])
    |> assign(:is_owner, user_access == :owner)
  end

  @doc """
  Reads the viewer's access to the socket's board again and assigns it.
  """
  @spec refresh(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def refresh(%{assigns: %{board: board, current_scope: %{user: user}}} = socket) do
    assign_access(socket, Boards.get_user_access(board.id, user.id))
  end
end
