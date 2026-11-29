defmodule KanbanWeb.BoardLive.ModalOpenings do
  @moduledoc """
  Gives each opening of a board modal its own `:modal_opening` number (D482).

  The board's modals close with a `phx-remove` transition, so LiveView keeps a
  closing modal in the DOM for about 200 ms before it removes it. When browser
  Back and Forward are pressed quickly, LiveView buffers the two patches and
  applies them back to back: the first starts the closing modal's removal, and
  the second re-adds a modal with the same id. morphdom then reuses the closing
  node instead of adding a new one, `phx-mounted` does not run again, and the
  removal queued by the first patch deletes the node. The URL says the modal is
  open and the page shows the board.

  `KanbanWeb.DelayedModal.delayed_modal/1` adds this number to the modal's DOM
  ids, so a reopened modal has ids the closing one does not and is added as a
  new node. The number stays the same while the same view stays open, so
  patches inside an open modal (filters, a form's own patch) do not rebuild it.
  """

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [attach_hook: 4]

  @doc """
  Assigns `:modal_opening` and keeps it current on every `handle_params`.
  """
  def track(socket) do
    socket
    |> assign(:modal_opening, nil)
    |> assign(:modal_opening_action, nil)
    |> attach_hook(:modal_opening, :handle_params, &track_opening/3)
  end

  @doc """
  Starts a new opening when `live_action` changes, and keeps the current one
  while it stays the same.
  """
  def track_opening(_params, _uri, %{assigns: %{live_action: action}} = socket) do
    case socket.assigns do
      %{modal_opening_action: ^action, modal_opening: opening} when not is_nil(opening) ->
        {:cont, socket}

      _other ->
        {:cont,
         socket
         |> assign(:modal_opening_action, action)
         |> assign(:modal_opening, System.unique_integer([:positive, :monotonic]))}
    end
  end
end
