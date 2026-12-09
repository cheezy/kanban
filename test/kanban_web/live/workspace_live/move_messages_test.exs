defmodule KanbanWeb.WorkspaceLive.MoveMessagesTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.User
  alias KanbanWeb.WorkspaceLive.MoveMessages

  test "names the non-members, by name or else by email" do
    users = [
      %User{name: "Olive Outsider", email: "olive@x.test"},
      %User{name: "", email: "e@x.test"}
    ]

    assert MoveMessages.refusal({:non_members, users}) ==
             "That board can't be moved here: Olive Outsider, e@x.test aren't members of this Organization. Remove them from the board, or invite them to this workspace, then move it."
  end

  test "names the board's attachment size, what is left and the shortfall in the attachment UI's units" do
    sizes = %{board_bytes: 3 * 1024 * 1024, available_bytes: 1024 * 1024, shortfall_bytes: 2048}

    assert MoveMessages.refusal({:quota_exceeded, sizes}) ==
             "That board can't be moved here: its attachments take 3 MB, but this Organization has 1 MB of attachment storage left, so it is 2 KB short. Delete attachments from the board or from this Organization's other boards, then move it."
  end

  test "is translated, sizes included" do
    sizes = %{board_bytes: 45, available_bytes: 0, shortfall_bytes: 2048}

    message =
      Gettext.with_locale(KanbanWeb.Gettext, "fr", fn ->
        MoveMessages.refusal({:quota_exceeded, sizes})
      end)

    assert message =~ "Ce tableau ne peut pas être déplacé ici : ses pièces jointes occupent 45 o"
    assert message =~ "que 0 o d’espace"
    assert message =~ "soit 2 Ko de moins"
  end

  test "gives the generic refusal for any other reason" do
    for reason <- [:not_found, :not_owner, :not_in_personal_workspace, :something_else] do
      assert MoveMessages.refusal(reason) ==
               "That board can't be moved here. Choose a board you own in your personal boards."
    end
  end

  describe "with the destination Organization" do
    @sizes %{board_bytes: 3 * 1024 * 1024, available_bytes: 1024 * 1024, shortfall_bytes: 2048}

    test "adds how much of its storage is held, naming no hold, only when some is held" do
      owner = user_fixture()
      board = board_fixture(owner)
      task = board |> column_fixture() |> task_fixture()
      %{organization: organization, hold: hold} = held_board_fixture(board, owner)

      refute MoveMessages.refusal({:quota_exceeded, @sizes}, organization.id) =~ "held"

      attachment_fixture(task, %{byte_size: 4096})
      message = MoveMessages.refusal({:quota_exceeded, @sizes}, organization.id)

      assert message =~ "so it is 2 KB short."

      assert message =~
               "4 KB of this storage is held: held files can't be deleted until their hold is released. An org-admin can ask Stride for more storage."

      refute message =~ hold.matter_name
      assert MoveMessages.refusal(:not_found, organization.id) =~ "Choose a board you own"
    end
  end
end
