defmodule KanbanWeb.WorkspaceLive.MoveMessages do
  @moduledoc """
  The flash messages for a refused board move in
  `KanbanWeb.WorkspaceLive.Settings`, kept out of the LiveView to hold it
  under the size limit. `refusal/2` takes the reason
  `Kanban.Workspaces.move_board_to_workspace/3` returned and the destination
  Organization's id.
  """

  use Gettext, backend: KanbanWeb.Gettext

  alias Kanban.Accounts.User
  alias Kanban.Attachments.Usage
  alias KanbanWeb.TaskLive.AttachmentUploads

  @doc """
  The message for a refused move, in the current locale:

    * `{:non_members, users}` names the users outside the Organization;
    * `{:quota_exceeded, sizes}` names the board's attachment bytes, what the
      Organization has left and the shortfall, in the attachment UI's units,
      then — when `organization_id` is given and a legal hold covers some of
      its files — how much of its storage is held
      (`KanbanWeb.TaskLive.AttachmentUploads.held_line/1`), naming no hold;
    * anything else gets the generic refusal.
  """
  @spec refusal(term(), integer() | nil) :: String.t()
  def refusal(reason, organization_id \\ nil)

  def refusal({:non_members, users}, _organization_id) do
    gettext(
      "That board can't be moved here: %{names} aren't members of this Organization. Remove them from the board, or invite them to this workspace, then move it.",
      names: Enum.map_join(users, ", ", &name_or_email/1)
    )
  end

  def refusal(
        {:quota_exceeded,
         %{board_bytes: board, available_bytes: available, shortfall_bytes: shortfall}},
        organization_id
      ) do
    base =
      gettext(
        "That board can't be moved here: its attachments take %{board}, but this Organization has %{available} of attachment storage left, so it is %{shortfall} short. Delete attachments from the board or from this Organization's other boards, then move it.",
        board: AttachmentUploads.format_size(board),
        available: AttachmentUploads.format_size(available),
        shortfall: AttachmentUploads.format_size(shortfall)
      )

    [base, organization_id |> held_bytes() |> AttachmentUploads.held_line()]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  def refusal(_reason, _organization_id),
    do: gettext("That board can't be moved here. Choose a board you own in your personal boards.")

  defp held_bytes(nil), do: 0
  defp held_bytes(organization_id), do: Usage.held_bytes({:organization, organization_id})

  defp name_or_email(%User{name: name}) when is_binary(name) and name != "", do: name
  defp name_or_email(%User{email: email}), do: email
end
