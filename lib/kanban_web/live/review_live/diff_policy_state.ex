defmodule KanbanWeb.ReviewLive.DiffPolicyState do
  @moduledoc """
  The review queue's view of the `refuse_code_diffs` Organization policy
  (W2991, `Kanban.Organizations.CodeDiffPolicy`).

  `assign_diff_policy_state/1` reads, for the boards in the queue, which
  refuse code diffs and when each one's policy last deleted stored diffs.
  `KanbanWeb.ReviewLive` calls it when the queue loads and again whenever a
  diff is about to be shown or re-fetched, so a view opened before an
  org-admin turned the policy on never goes on showing a diff it deleted.

  Split out of `KanbanWeb.ReviewLive` to keep that module under the
  module-size guidance in `AGENTS.md`.
  """

  import Phoenix.Component, only: [assign: 3]

  alias Kanban.Organizations.CodeDiffPolicy

  @doc """
  Assigns `:diffs_refused_board_ids` and `:diffs_cleared_at_by_board` for the
  tasks in the socket's `:pending` queue, in two queries.
  """
  @spec assign_diff_policy_state(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def assign_diff_policy_state(socket) do
    board_ids = Enum.map(socket.assigns.pending, & &1.column.board_id)

    socket
    |> assign(:diffs_refused_board_ids, CodeDiffPolicy.refusing_board_ids(board_ids))
    |> assign(:diffs_cleared_at_by_board, CodeDiffPolicy.diffs_cleared_at_by_board(board_ids))
  end

  @doc """
  Re-reads the selected task's diff when the policy may have deleted it since
  the queue loaded (`CodeDiffPolicy.refresh_cleared_diff/2`), in `:selected`
  and in its `:pending` entry. Call it after `assign_diff_policy_state/1`.
  """
  @spec refresh_selected_diff(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def refresh_selected_diff(%{assigns: %{selected: %{id: id} = selected}} = socket) do
    refreshed =
      CodeDiffPolicy.refresh_cleared_diff(selected, socket.assigns.diffs_cleared_at_by_board)

    pending = Enum.map(socket.assigns.pending, &if(&1.id == id, do: refreshed, else: &1))

    socket
    |> assign(:selected, refreshed)
    |> assign(:pending, pending)
  end

  def refresh_selected_diff(socket), do: socket

  @doc """
  True when `task` is on a board whose Organization refuses code diffs, among
  `refused_board_ids` from `assign_diff_policy_state/1`.
  """
  @spec diffs_refused?(map() | nil, MapSet.t(integer())) :: boolean()
  def diffs_refused?(%{column: %{board_id: board_id}}, refused_board_ids),
    do: MapSet.member?(refused_board_ids, board_id)

  def diffs_refused?(_task, _refused_board_ids), do: false

  @doc """
  True when `task`'s missing diff may have been deleted by the policy before
  it was turned off again (`CodeDiffPolicy.removed_by_policy?/2`), so the
  view does not call it lost in transit.
  """
  @spec diff_removed_by_policy?(map() | nil, %{integer() => DateTime.t()}) :: boolean()
  def diff_removed_by_policy?(task, cleared_at_by_board),
    do: CodeDiffPolicy.removed_by_policy?(task, cleared_at_by_board)
end
