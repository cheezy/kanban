defmodule KanbanWeb.ArchiveLive.Flashes do
  @moduledoc """
  The refusal flashes of the Archive view (`KanbanWeb.ArchiveLive.Index`)
  for an unarchive or delete that did not happen, by action and reason.
  Extracted from the LiveView to keep it under the module-size guideline.
  Flash strings are asserted in tests and shown to users — do not reword.
  """

  use Gettext, backend: KanbanWeb.Gettext

  import Phoenix.LiveView, only: [put_flash: 3]

  @doc """
  Puts the error flash for `action` (`:unarchive` or `:delete`) refused for
  `reason`: no permission, a legal hold on the board (delete only, naming no
  hold), or anything else.
  """
  @spec refusal(Phoenix.LiveView.Socket.t(), :unarchive | :delete, term()) ::
          Phoenix.LiveView.Socket.t()
  def refusal(socket, :unarchive, :not_authorized) do
    put_flash(
      socket,
      :error,
      gettext("You do not have permission to unarchive tasks on this board")
    )
  end

  def refusal(socket, :delete, :not_authorized) do
    put_flash(
      socket,
      :error,
      gettext("You do not have permission to delete tasks on this board")
    )
  end

  def refusal(socket, :delete, :legal_hold),
    do: put_flash(socket, :error, KanbanWeb.HoldNotice.refusal_message())

  def refusal(socket, :unarchive, _other),
    do: put_flash(socket, :error, gettext("Failed to unarchive task"))

  def refusal(socket, :delete, _other),
    do: put_flash(socket, :error, gettext("Failed to delete task"))
end
