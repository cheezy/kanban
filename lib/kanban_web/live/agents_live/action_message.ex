defmodule KanbanWeb.AgentsLive.ActionMessage do
  @moduledoc """
  The message an action on the Agents pages ends with (D542).

  An action takes the messages of earlier actions off the page, so that two of them
  never contradict each other. The message that the page's data could not be read again
  is of no action: it stays, and comes back when a refusal had taken its place
  (`DataLoader.show_failure/1`).
  """
  import Phoenix.Component, only: [assign: 2]
  import Phoenix.LiveView, only: [clear_flash: 1, put_flash: 3]

  alias KanbanWeb.AgentsLive.DataLoader

  @doc "Shows `message` in place of the messages of earlier actions."
  def put(socket, kind, message),
    do: socket |> clear() |> assign(message_at: now()) |> put_flash(kind, message)

  @doc "Takes the messages of earlier actions off the page, for an action that shows none."
  def clear(%{assigns: %{flash: flash}} = socket) do
    cleared = clear_flash(socket)

    # With no error to take off, the viewer has closed the message of a failed load.
    if Phoenix.Flash.get(flash, :error),
      do: DataLoader.show_failure(cleared),
      else: cleared
  end

  @doc """
  As `clear/1`, for an action that ended at `at` (`now/0`) and says so only now. The
  message of an action that ended after it stays.
  """
  def clear(%{assigns: %{message_at: message_at}} = socket, at) when message_at > at, do: socket
  def clear(socket, _at), do: clear(socket)

  @doc "A number greater than every earlier one, which orders the actions."
  def now, do: System.unique_integer([:monotonic])
end
