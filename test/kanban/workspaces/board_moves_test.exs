defmodule Kanban.Workspaces.BoardMovesTest do
  # Not async: the cap test switches plan enforcement on for the VM.
  use Kanban.DataCase, async: false

  import Ecto.Query, only: [where: 3]
  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.TasksFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Attachments.Limits
  alias Kanban.Attachments.Usage
  alias Kanban.Boards
  alias Kanban.Boards.AccessSignal
  alias Kanban.Boards.Board
  alias Kanban.Boards.BoardUser
  alias Kanban.Organizations
  alias Kanban.Organizations.SecurityPolicies
  alias Kanban.Plans
  alias Kanban.Repo
  alias Kanban.Workspaces
  alias Kanban.Workspaces.Invitation

  setup do
    organization = organization_fixture()
    org_admin = user_fixture()
    organization_member_fixture(organization, org_admin, :org_admin)
    workspace = org_workspace_fixture(organization)
    board = board_fixture(org_admin)

    %{organization: organization, org_admin: org_admin, workspace: workspace, board: board}
  end

  defp grant(board, user, access) do
    %BoardUser{}
    |> BoardUser.changeset(%{board_id: board.id, user_id: user.id, access: access})
    |> Repo.insert!()
  end

  defp workspace_id(board), do: Repo.get!(Board, board.id).workspace_id

  # An open board-only invitation from the board's owner, as the members form
  # sends one on a free board.
  defp board_invitation!(board, owner, attrs \\ []) do
    {_token, hash} = Invitation.build_token()

    %Invitation{
      workspace_id: Workspaces.get_personal_workspace(owner).id,
      board_id: board.id,
      board_access: :read_only,
      email: "invitee#{System.unique_integer([:positive])}@example.com",
      invited_by_id: owner.id,
      token_hash: hash,
      expires_at: Invitation.expires_at_from(DateTime.utc_now())
    }
    |> struct(attrs)
    |> Repo.insert!()
  end

  defp reload(invitation), do: Repo.get!(Invitation, invitation.id)

  test "moves an owned personal board, keeps its members' rows and adds nobody to the Organization",
       ctx do
    reader = user_fixture()
    organization_member_fixture(ctx.organization, reader)
    grant(ctx.board, reader, :read_only)
    Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{ctx.board.id}")

    assert {:ok, %Board{workspace_id: workspace_id}} =
             Workspaces.move_board_to_workspace(ctx.org_admin, ctx.board, ctx.workspace)

    assert workspace_id == ctx.workspace.id
    assert Boards.get_user_access(ctx.board.id, reader.id) == :read_only
    assert Boards.get_user_access(ctx.board.id, ctx.org_admin.id) == :owner
    assert Organizations.member?(reader, ctx.organization)
    assert Organizations.list_members(ctx.organization) |> length() == 2
    assert Plans.paid_board?(ctx.board.id)

    board_id = ctx.board.id
    assert_receive {Kanban.Boards, :members_changed, ^board_id}
  end

  test "refuses a board with members outside the target Organization, naming them, and changes nothing",
       ctx do
    outsider = user_fixture()
    grant(ctx.board, outsider, :modify)
    other_org_member = user_fixture()
    organization_member_fixture(organization_fixture(), other_org_member)
    grant(ctx.board, other_org_member, :read_only)
    invitation = board_invitation!(ctx.board, ctx.org_admin)
    personal_workspace_id = workspace_id(ctx.board)

    assert {:error, {:non_members, users}} =
             Workspaces.move_board_to_workspace(ctx.org_admin, ctx.board, ctx.workspace)

    assert Enum.map(users, & &1.id) == Enum.sort([outsider.id, other_org_member.id])
    assert workspace_id(ctx.board) == personal_workspace_id
    assert Boards.get_user_access(ctx.board.id, outsider.id) == :modify
    assert %Invitation{revoked_at: nil} = reload(invitation)
  end

  describe "organization_joined_at" do
    test "a move into an Organization sets organization_joined_at", ctx do
      before = DateTime.utc_now(:second)
      assert Repo.get!(Board, ctx.board.id).organization_joined_at == nil

      assert {:ok, %Board{organization_joined_at: joined_at}} =
               Workspaces.move_board_to_workspace(ctx.org_admin, ctx.board, ctx.workspace)

      assert Repo.get!(Board, ctx.board.id).organization_joined_at == joined_at
      assert DateTime.compare(joined_at, before) != :lt
      assert DateTime.diff(DateTime.utc_now(), joined_at) < 5
    end

    test "a refused move leaves organization_joined_at empty", ctx do
      grant(ctx.board, user_fixture(), :modify)

      assert {:error, {:non_members, [_outsider]}} =
               Workspaces.move_board_to_workspace(ctx.org_admin, ctx.board, ctx.workspace)

      assert Repo.get!(Board, ctx.board.id).organization_joined_at == nil
    end
  end

  test "moves the board once its non-members are removed", ctx do
    outsider = user_fixture()
    grant(ctx.board, outsider, :modify)

    assert {:error, {:non_members, _}} =
             Workspaces.move_board_to_workspace(ctx.org_admin, ctx.board, ctx.workspace)

    {:ok, _} = Boards.remove_user_from_board(ctx.board, outsider, ctx.org_admin)

    assert {:ok, _} = Workspaces.move_board_to_workspace(ctx.org_admin, ctx.board, ctx.workspace)
  end

  test "revokes the board's open board-only invitations and no others", ctx do
    open = board_invitation!(ctx.board, ctx.org_admin)
    accepted_at = DateTime.utc_now(:second) |> DateTime.add(-60)
    accepted = board_invitation!(ctx.board, ctx.org_admin, accepted_at: accepted_at)
    other_board = board_fixture(ctx.org_admin)
    elsewhere = board_invitation!(other_board, ctx.org_admin)

    assert {:ok, _} = Workspaces.move_board_to_workspace(ctx.org_admin, ctx.board, ctx.workspace)

    assert %Invitation{revoked_at: %DateTime{}} = reload(open)
    assert %Invitation{revoked_at: nil, accepted_at: ^accepted_at} = reload(accepted)
    assert %Invitation{revoked_at: nil} = reload(elsewhere)
  end

  test "a refused move revokes nothing", ctx do
    invitation = board_invitation!(ctx.board, ctx.org_admin)
    foreign = org_workspace_fixture(organization_fixture())

    assert {:error, :not_found} =
             Workspaces.move_board_to_workspace(ctx.org_admin, ctx.board, foreign)

    assert %Invitation{revoked_at: nil} = reload(invitation)
  end

  test "lifts the free-board cap: a fourth member can be added", ctx do
    enforce_plans()

    for _ <- 1..2 do
      reader = user_fixture()
      organization_member_fixture(ctx.organization, reader)
      grant(ctx.board, reader, :read_only)
    end

    assert %{count: 3, reached?: true} = Boards.member_cap_status(ctx.board)

    assert {:ok, _} =
             Workspaces.move_board_to_workspace(ctx.org_admin, ctx.board.id, ctx.workspace.id)

    board = Repo.get!(Board, ctx.board.id)
    assert %{cap: nil, reached?: false} = Boards.member_cap_status(board)
    newcomer = join_board_organization(board, user_fixture())
    assert {:ok, _} = Boards.add_user_to_board(board, newcomer, :read_only, ctx.org_admin)
  end

  test "refuses a caller with only a modify row", ctx do
    board = board_fixture(user_fixture())
    grant(board, ctx.org_admin, :modify)

    assert Workspaces.move_board_to_workspace(ctx.org_admin, board, ctx.workspace) ==
             {:error, :not_owner}
  end

  test "refuses the personal workspace's owner who has no owner row on a backfilled board", ctx do
    board = ctx.org_admin |> personal_workspace_fixture() |> place_board_in_workspace()
    before = workspace_id(board)

    assert Workspaces.move_board_to_workspace(ctx.org_admin, board, ctx.workspace) ==
             {:error, :not_owner}

    assert workspace_id(board) == before
  end

  test "refuses a board outside the caller's personal workspace, including one already moved",
       ctx do
    other_workspace = org_workspace_fixture(ctx.organization)
    {:ok, _} = Workspaces.move_board_to_workspace(ctx.org_admin, ctx.board, ctx.workspace)

    assert Workspaces.move_board_to_workspace(ctx.org_admin, ctx.board, other_workspace) ==
             {:error, :not_in_personal_workspace}

    assert workspace_id(ctx.board) == ctx.workspace.id
  end

  test "refuses a board owned outside the caller's personal workspace", ctx do
    board = board_fixture(ctx.org_admin)

    {1, _} =
      Board
      |> where([b], b.id == ^board.id)
      |> Repo.update_all(set: [workspace_id: personal_workspace_fixture(user_fixture()).id])

    assert Workspaces.move_board_to_workspace(ctx.org_admin, board, ctx.workspace) ==
             {:error, :not_in_personal_workspace}
  end

  test "refuses another Organization's, an archived and a personal workspace like a missing one",
       ctx do
    foreign = org_workspace_fixture(organization_fixture())
    archived = org_workspace_fixture(ctx.organization, archived_at: DateTime.utc_now(:second))
    personal = personal_workspace_fixture(user_fixture())

    for target <- [foreign, archived, personal, 999_999_999, "abc", nil] do
      assert Workspaces.move_board_to_workspace(ctx.org_admin, ctx.board, target) ==
               {:error, :not_found}
    end

    assert workspace_id(ctx.board) == Workspaces.get_personal_workspace(ctx.org_admin).id
  end

  test "refuses a board owner who is not an org-admin of the target's Organization", ctx do
    member = user_fixture()
    organization_member_fixture(ctx.organization, member, :member)
    workspace_member_fixture(ctx.workspace, member, :member)
    board = board_fixture(member)

    assert Workspaces.move_board_to_workspace(member, board, ctx.workspace) ==
             {:error, :not_found}
  end

  test "refuses a missing board", ctx do
    for board <- [999_999_999, "x", nil] do
      assert Workspaces.move_board_to_workspace(ctx.org_admin, board, ctx.workspace) ==
               {:error, :not_found}
    end
  end

  # W2991: a board moved into an Organization that already refuses code diffs
  # loses its stored diffs as it moves, since turning the policy on never saw
  # them.
  describe "the Organization's refuse_code_diffs policy" do
    @entry %{"path" => "lib/foo.ex", "diff" => "@@ -1 +1 @@\n-old\n+new"}

    defp store_diff!(board) do
      task = task_fixture(column_fixture(board), %{needs_review: true})

      {1, _} =
        Kanban.Tasks.Task
        |> where([t], t.id == ^task.id)
        |> Repo.update_all(set: [changed_files: [@entry]])

      task
    end

    test "clears the board's diffs when the Organization refuses code diffs", ctx do
      {:ok, _} =
        SecurityPolicies.update_policy(ctx.org_admin, %{
          "refuse_code_diffs" => "true"
        })

      task = store_diff!(ctx.board)

      assert {:ok, _} =
               Workspaces.move_board_to_workspace(ctx.org_admin, ctx.board, ctx.workspace)

      assert Repo.reload!(task).changed_files == []

      assert SecurityPolicies.policy_for_organization(ctx.organization.id).code_diffs_cleared_at
    end

    test "keeps the board's diffs when the Organization stores them", ctx do
      task = store_diff!(ctx.board)

      assert {:ok, _} =
               Workspaces.move_board_to_workspace(ctx.org_admin, ctx.board, ctx.workspace)

      assert Repo.reload!(task).changed_files == [@entry]
    end
  end

  describe "attachment quota" do
    setup ctx do
      previous = Application.get_env(:kanban, Limits)

      on_exit(fn ->
        if previous,
          do: Application.put_env(:kanban, Limits, previous),
          else: Application.delete_env(:kanban, Limits)
      end)

      Application.put_env(:kanban, Limits, organization_quota_bytes: 100)

      org_board =
        ctx.org_admin |> board_fixture() |> move_board_to_organization(ctx.organization)

      attachment_fixture(org_board |> column_fixture() |> task_fixture(), %{byte_size: 70})
      :ok
    end

    defp attach(board, byte_size),
      do: attachment_fixture(board |> column_fixture() |> task_fixture(), %{byte_size: byte_size})

    test "refuses a board whose attachments do not fit, naming the sizes, and changes nothing",
         ctx do
      attach(ctx.board, 20)
      attach(ctx.board, 25)
      invitation = board_invitation!(ctx.board, ctx.org_admin)
      personal_workspace_id = workspace_id(ctx.board)
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{ctx.board.id}")

      assert Workspaces.move_board_to_workspace(ctx.org_admin, ctx.board, ctx.workspace) ==
               {:error,
                {:quota_exceeded, %{board_bytes: 45, available_bytes: 30, shortfall_bytes: 15}}}

      assert workspace_id(ctx.board) == personal_workspace_id
      assert is_nil(reload(invitation).revoked_at)
      assert Usage.bytes_used({:organization, ctx.organization.id}) == 70
      refute_receive {Kanban.Boards, :members_changed, _board_id}
    end

    test "moves a board whose attachments fill the quota exactly, and counts them there", ctx do
      attach(ctx.board, 30)

      assert {:ok, %Board{}} =
               Workspaces.move_board_to_workspace(ctx.org_admin, ctx.board, ctx.workspace)

      assert Usage.bytes_used({:organization, ctx.organization.id}) == 100
    end

    test "moves a board without attachments into an Organization over its quota", ctx do
      Application.put_env(:kanban, Limits, organization_quota_bytes: 10)

      assert {:ok, %Board{workspace_id: workspace_id}} =
               Workspaces.move_board_to_workspace(ctx.org_admin, ctx.board, ctx.workspace)

      assert workspace_id == ctx.workspace.id
    end

    test "checks members first: a board with outsiders is refused for them, not for storage",
         ctx do
      attach(ctx.board, 99)
      outsider = user_fixture()
      grant(ctx.board, outsider, :read_only)

      assert {:error, {:non_members, [%{id: outsider_id}]}} =
               Workspaces.move_board_to_workspace(ctx.org_admin, ctx.board, ctx.workspace)

      assert outsider_id == outsider.id
    end
  end

  # D466: a move grants access with no board_access_changed notification.
  describe "the gain signal" do
    # A process subscribed to `user`'s board-access topic that forwards what
    # it hears to the test, tagged with the user's id.
    defp listen(%{id: user_id} = user) do
      test = self()

      pid =
        spawn_link(fn ->
          AccessSignal.subscribe(user)
          send(test, {:listening, user_id})
          forward(test, user_id)
        end)

      assert_receive {:listening, ^user_id}
      pid
    end

    defp forward(test, user_id) do
      receive do
        message ->
          send(test, {:heard, user_id, message})
          forward(test, user_id)
      end
    end

    test "signals the board to its members and the Organization's org-admins", ctx do
      reader = user_fixture()
      organization_member_fixture(ctx.organization, reader)
      grant(ctx.board, reader, :read_only)
      other_admin = user_fixture()
      organization_member_fixture(ctx.organization, other_admin, :org_admin)
      stranger = user_fixture()

      for user <- [ctx.org_admin, reader, other_admin, stranger], do: listen(user)

      assert {:ok, %Board{}} =
               Workspaces.move_board_to_workspace(ctx.org_admin, ctx.board, ctx.workspace)

      board_ids = [ctx.board.id]

      for %{id: user_id} <- [ctx.org_admin, reader, other_admin],
          do: assert_receive({:heard, ^user_id, {Kanban.Boards, :access_gained, ^board_ids}})

      stranger_id = stranger.id
      refute_receive {:heard, ^stranger_id, _message}, 50
    end

    test "sends no gain signal when the move fails", ctx do
      outsider = user_fixture()
      grant(ctx.board, outsider, :modify)
      listen(ctx.org_admin)
      listen(outsider)

      assert {:error, {:non_members, _users}} =
               Workspaces.move_board_to_workspace(ctx.org_admin, ctx.board, ctx.workspace)

      refute_receive {:heard, _user_id, _message}, 50
    end

    test "broadcasts with no subscribers", ctx do
      assert {:ok, %Board{workspace_id: workspace_id}} =
               Workspaces.move_board_to_workspace(ctx.org_admin, ctx.board, ctx.workspace)

      assert workspace_id == ctx.workspace.id
    end
  end
end
