defmodule Kanban.Boards.DeleteBoardLockTest do
  @moduledoc """
  Shows that deleting a board, by `Kanban.Boards.delete_board/2` or as one of
  the personal boards an account deletion deletes, and deleting or
  deprovisioning the account of someone named on it take their locks in the
  same order (`Kanban.Boards.DeletionLocks`), so one waits for the other
  instead of deadlocking, using real, separate Postgres sessions.

  Deleting a user clears them from their files and tasks in the order the
  database finds them, while a board's cascade deletes the same rows column
  by column. The fixtures put the row of the last column first, so each
  session held a row the other needed next, and Postgres aborted one with
  `40P01`.

  The interleaving is made deterministic by a third session that holds a row
  only the first deletion needs (`hold/2`), or by the first stopping itself at
  a chosen statement (`start_paused/2`). `pg_stat_activity` confirms who waits
  before it goes on (`Kanban.LockSessions`).

  The test sandbox never commits, so these sessions cannot see sandboxed rows.
  This module therefore checks out unsandboxed connections and commits its
  fixtures for real (`Kanban.CommittedBoards`), which is why it is not async;
  `on_exit` deletes them.
  Every deletion runs inside a transaction that is always rolled back, so none
  commits an audit row, which could never be deleted.
  """
  use ExUnit.Case, async: false

  import Ecto.Query
  import Kanban.AttachmentsFixtures
  import Kanban.CommittedBoards
  import Kanban.LegalHoldsFixtures
  import Kanban.LockSessions
  import Kanban.OrganizationsFixtures
  import Kanban.SCIMFixtures
  import Kanban.WebhooksFixtures
  import Kanban.WorkspacesFixtures

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.Accounts
  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Boards
  alias Kanban.Boards.Board
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns.Column
  alias Kanban.Repo
  alias Kanban.SCIM.Lifecycle
  alias Kanban.Tasks.ClaimRelease
  alias Kanban.Workspaces
  alias Kanban.Workspaces.Invitation

  # The statement that locks the row of the account being deleted.
  @user_locked ~r/FROM "users".*FOR UPDATE$/s

  # The statement that locks one column.
  @column_locked "SELECT pg_advisory_xact_lock($1)"

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)

    uniq = System.unique_integer([:positive])
    # Registered before the first insert, so a setup that fails part-way
    # still deletes whatever it committed.
    on_exit(fn -> delete_committed(uniq) end)

    owner = committed_user("owner", uniq)
    named = committed_user("named", uniq)
    {:ok, workspace} = Workspaces.ensure_personal_workspace(owner)

    %{uniq: uniq, owner: owner, named: named, workspace: workspace}
  end

  describe "a board deletion and the deletion of an uploader's account" do
    setup ctx do
      board = committed_board(ctx.workspace, ctx.owner, ctx.uniq)
      other = committed_board(ctx.workspace, ctx.owner, ctx.uniq)

      # In the order the account deletion clears them: the board's cascade
      # deletes the first column's file first.
      [last, elsewhere, first] =
        for task <- [board.last, other.first, board.first],
            do: attachment_fixture(task, uploaded_by_id: ctx.named.id)

      %{board: board, last: last, elsewhere: elsewhere, first: first}
    end

    test "Board deletion waits for the uploader's account deletion, without a deadlock", ctx do
      holder = hold(ctx.elsewhere, "FOR SHARE")
      account = start_waiting(fn -> delete_account(ctx.named) end, 1)
      board = start_waiting(fn -> delete_board(ctx) end, 2)

      release(holder)
      assert {:ok, %{user: %User{}}} = result(account)
      assert {:ok, %Board{}} = result(board)
    end

    test "Account deletion waits for a board deletion, without a deadlock", ctx do
      holder = hold(insert_comment(ctx.board.last), "FOR KEY SHARE")
      board = start_waiting(fn -> delete_board(ctx) end, 1)
      account = start_waiting(fn -> delete_account(ctx.named) end, 2)

      release(holder)
      assert {:ok, %Board{}} = result(board)
      assert {:ok, %{user: %User{}}} = result(account)
    end

    test "a site admin deleting the uploader waits for a board deletion too", ctx do
      holder = hold(insert_comment(ctx.board.last), "FOR KEY SHARE")
      board = start_waiting(fn -> delete_board(ctx) end, 1)

      account =
        start_waiting(fn -> Accounts.delete_user(ctx.named, %{ctx.owner | type: :admin}) end, 2)

      release(holder)
      assert {:ok, %Board{}} = result(board)
      assert {:ok, %User{}} = result(account)
    end
  end

  # The deletion waits for the row of someone named on the board, as it does
  # while they delete their account.
  describe "a board that changes while its deletion waits" do
    setup ctx do
      board = committed_board(ctx.workspace, ctx.owner, ctx.uniq, created_by_id: ctx.named.id)
      ctx = Map.put(ctx, :board, board)
      holder = hold(ctx.named, "FOR UPDATE")
      %{board: board, holder: holder, deletion: start_waiting(fn -> delete_board(ctx) end, 1)}
    end

    # Written straight to the table: a transfer's audit row could never be
    # deleted.
    test "someone who lost the board meanwhile is refused", ctx do
      from(bu in BoardUser, where: bu.board_id == ^ctx.board.board.id)
      |> Repo.update_all(set: [access: :modify])

      release(ctx.holder)
      assert {:error, :unauthorized} = result(ctx.deletion)
    end

    test "a board deleted meanwhile is not found", ctx do
      from(b in Board, where: b.id == ^ctx.board.board.id) |> Repo.delete_all()

      release(ctx.holder)
      assert {:error, :not_found} = result(ctx.deletion)
    end
  end

  # Both change the invitation, so both lock it before the sender's row.
  test "a board deletion waits for the account deletion of whoever sent an invitation to it",
       ctx do
    attach_pauses()
    board = committed_board(ctx.workspace, ctx.owner, ctx.uniq)
    attachment_fixture(board.first, uploaded_by_id: ctx.named.id)
    fields = [board_id: board.board.id, board_access: :modify, invited_by_id: ctx.named.id]
    invitation_fixture(ctx.workspace, fields)

    account = start_paused(fn -> delete_account(ctx.named) end, @user_locked)
    deletion = start_waiting(fn -> delete_board(Map.put(ctx, :board, board)) end, 1)

    resume(account)
    assert {:ok, %{user: %User{}}} = result(account)
    assert {:ok, %Board{}} = result(deletion)
  end

  # The deletion gives a board with no members to the earliest site admin, who
  # is named on nothing of theirs.
  describe "an account deletion that gives a board to a site admin" do
    setup ctx do
      attach_pauses()
      make_admin(ctx.owner)
      spare = "spare" |> committed_user(ctx.uniq) |> make_admin()
      {:ok, workspace} = Workspaces.ensure_personal_workspace(ctx.named)
      Repo.insert!(%Board{name: committed_name(ctx.uniq), workspace_id: workspace.id})
      admins_board = committed_board(ctx.workspace, ctx.owner, ctx.uniq)
      attachment_fixture(admins_board.first, uploaded_by_id: ctx.named.id)
      %{spare: spare}
    end

    test "a site admin deleting their account waits for one that gives them a board", ctx do
      account = start_paused(fn -> delete_account(ctx.named) end, @user_locked)
      admin = start_waiting(fn -> delete_account(ctx.owner) end, 1)

      resume(account)
      assert {:ok, %{user: %User{}}} = result(account)
      assert {:ok, %{user: %User{}}} = result(admin)
    end

    # The board goes to the next one when the first is disabled meanwhile.
    test "the next site admin deleting their account waits when the first is gone", ctx do
      earlier = DateTime.add(ctx.owner.inserted_at, -1, :day)
      spare = ctx.spare |> Ecto.Changeset.change(inserted_at: earlier) |> Repo.update!()

      account = start_paused(fn -> delete_account(ctx.named) end, @user_locked)
      admin = start_waiting(fn -> delete_account(ctx.owner) end, 1)

      resume(account, fn -> disable(spare) end)
      assert {:ok, %{user: %User{}}} = result(account)
      assert {:ok, %{user: %User{}}} = result(admin)
    end
  end

  # Under a legal hold, deleting an account writes an audit row that needs the
  # Organization. A committed hold could never be deleted, so the session adds
  # it to its own transaction.
  test "a site admin deleting an uploader under a legal hold does not deadlock with the board owner's account deletion",
       ctx do
    attach_pauses()
    organization = organization_fixture(name: committed_name(ctx.uniq))
    for user <- [ctx.owner, ctx.named], do: organization_member_fixture(organization, user)
    board = committed_board(ctx.workspace, ctx.owner, ctx.uniq)
    attachment_fixture(board.first, uploaded_by_id: ctx.named.id)
    admin = %{ctx.owner | type: :admin}

    uploader = start_paused(fn -> Accounts.delete_user(ctx.named, admin) end, @user_locked)
    owner = start_waiting(fn -> delete_account(ctx.owner) end, 1)

    resume(uploader, fn -> legal_hold_fixture(organization, ctx.owner) end)
    assert {:ok, %User{}} = result(uploader)
    assert {:ok, %{user: %User{}}} = result(owner)
  end

  test "Account deletion of someone named only on tasks waits for a board deletion", ctx do
    board = committed_board(ctx.workspace, ctx.owner, ctx.uniq, created_by_id: ctx.named.id)

    holder = hold(insert_comment(board.last), "FOR KEY SHARE")
    deletion = start_waiting(fn -> delete_board(Map.put(ctx, :board, board)) end, 1)
    account = start_waiting(fn -> delete_account(ctx.named) end, 2)

    release(holder)
    assert {:ok, %Board{}} = result(deletion)
    assert {:ok, %{user: %User{}}} = result(account)
  end

  describe "two members with files on each other's personal boards" do
    setup ctx do
      {:ok, workspace} = Workspaces.ensure_personal_workspace(ctx.named)
      theirs = committed_board(workspace, ctx.named, ctx.uniq)
      ours = committed_board(ctx.workspace, ctx.owner, ctx.uniq)

      attachment_fixture(ours.first, uploaded_by_id: ctx.named.id)
      attachment_fixture(theirs.first, uploaded_by_id: ctx.owner.id)
      attach_pauses()
    end

    test "Two members deleting accounts with files on each other's personal boards finish without a deadlock",
         ctx do
      assert_both_deleted(ctx.owner, ctx.named)
    end

    test "they finish without a deadlock in the other order too", ctx do
      assert_both_deleted(ctx.named, ctx.owner)
    end

    # Each needs both users' rows, and takes its own first.
    test "one that starts once the other holds its own user row waits, without a deadlock",
         ctx do
      assert_both_deleted(ctx.owner, ctx.named, @user_locked)
      assert_both_deleted(ctx.named, ctx.owner, @user_locked)
    end
  end

  # A deletion clears its person from the tasks one column at a time, so the two
  # would take the tasks they share in opposite orders. The held task keeps the
  # first one between its first column and the next.
  describe "two people named on the same tasks of someone else's board" do
    setup ctx do
      admin = "spare" |> committed_user(ctx.uniq) |> make_admin()
      {:ok, workspace} = Workspaces.ensure_personal_workspace(admin)
      [first, second] = [ctx.owner.id, ctx.named.id]

      [_, _, both] =
        for {creator, assignee} <- [{first, second}, {second, first}, {first, first}] do
          fields = [created_by_id: creator, assigned_to_id: assignee]
          committed_board(workspace, admin, ctx.uniq, fields).last
        end

      %{admin: admin, held: both}
    end

    test "both deleting their accounts at once finish without a deadlock", ctx do
      assert_both_finish(ctx, fn user ->
        with {:ok, %{user: deleted}} <- delete_account(user), do: {:ok, deleted}
      end)
    end

    test "a site admin deleting both at once finishes without a deadlock", ctx do
      assert_both_finish(ctx, &Accounts.delete_user(&1, ctx.admin))
    end
  end

  # As leaving an Organization or a workspace does, without an account deletion.
  test "releasing the claims of two people on the same two boards finishes without a deadlock",
       ctx do
    attach_pauses()
    boards = for _ <- 1..2, do: committed_board(ctx.workspace, ctx.owner, ctx.uniq)

    for %{board: board} <- boards,
        do: Repo.insert!(%Column{name: "Ready", position: 2, board_id: board.id})

    now = DateTime.utc_now(:second)

    for {user, position, order} <- [
          {ctx.owner, 1, boards},
          {ctx.named, 2, Enum.reverse(boards)}
        ],
        %{first: task} <- order do
      claim = [assigned_to_id: user.id, status: :in_progress, claimed_at: now]
      Column |> Repo.get!(task.column_id) |> insert_task([position: position] ++ claim)
    end

    ahead = start_paused(fn -> ClaimRelease.release(ctx.owner.id, :all) end, @column_locked)
    behind = start_waiting(fn -> ClaimRelease.release(ctx.named.id, :all) end, 1)

    resume(ahead)
    assert [_, _] = result(ahead)
    assert [_, _] = result(behind)
  end

  describe "SCIM deprovisioning" do
    setup ctx do
      organization = organization_fixture(name: committed_name(ctx.uniq))

      named =
        ctx.named
        |> Ecto.Changeset.change(managed_by_organization_id: organization.id)
        |> Repo.update!()

      organization_member_fixture(organization, named)
      {token, _plain} = scim_token_fixture(organization, %{created_by: ctx.owner})

      %{named: named, organization: organization, token: token}
    end

    test "SCIM deprovisioning during a board deletion finishes without a deadlock", ctx do
      ctx = linked_board(ctx)

      # The cascade clears the invitations between the endpoints and the tokens.
      holder = hold_writes(Invitation)
      deletion = start_waiting(fn -> delete_board(ctx) end, 1)
      scim = start_waiting(fn -> deprovision(ctx) end, 2)

      release(holder)
      assert {:ok, %Board{}} = result(deletion)
      assert {:ok, {:revoked, []}} = result(scim)
    end

    test "a board deletion during SCIM deprovisioning finishes without a deadlock", ctx do
      attach_pauses()
      ctx = linked_board(ctx)

      scim = start_paused(fn -> deprovision(ctx) end, ~s(UPDATE "api_tokens"))
      deletion = start_waiting(fn -> delete_board(ctx) end, 1)

      resume(scim)
      assert {:ok, {:revoked, []}} = result(scim)
      assert {:ok, %Board{}} = result(deletion)
    end

    # The deprovisioning revokes the invitation, and the board's delete clears
    # the board from it. The person has nothing else on the board.
    test "a board deletion during the deprovisioning of someone invited to the board finishes",
         ctx do
      workspace = org_workspace_fixture(ctx.organization, name: committed_name(ctx.uniq))
      board = committed_board(workspace, ctx.owner, ctx.uniq)
      fields = [email: ctx.named.email, board_id: board.board.id, board_access: :modify]
      invitation_fixture(workspace, fields)

      holder = hold(ctx.organization, "FOR KEY SHARE")
      scim = start_waiting(fn -> deprovision(ctx) end, 1)
      deletion = start_waiting(fn -> delete_board(Map.put(ctx, :board, board)) end, 2)

      release(holder)
      assert {:ok, {:revoked, []}} = result(scim)
      assert {:ok, %Board{}} = result(deletion)
    end

    # The tokens of a managed account are revoked in one statement, and the
    # personal boards they open are deleted one by one.
    test "deprovisioning during an account deletion finishes without a deadlock", ctx do
      [first, second] =
        for _ <- 1..2, do: committed_board(ctx.workspace, ctx.owner, ctx.uniq)

      for %{board: board} <- [second, first], do: insert_token(board, ctx.named)
      attachment_fixture(first.first, uploaded_by_id: ctx.named.id)
      attach_pauses()

      account = start_paused(fn -> delete_account(ctx.owner) end, ~s(DELETE FROM "boards"))
      scim = start_waiting(fn -> deprovision(ctx) end, 1)

      resume(account)
      assert {:ok, %{user: %User{}}} = result(account)
      assert {:ok, {:revoked, []}} = result(scim)
    end
  end

  # A board of the Organization with an API token and a webhook endpoint of a
  # person who is not a member of the board. The deprovisioning revokes the
  # token and then pauses the endpoint, while the board's cascade deletes the
  # endpoint and then the token.
  defp linked_board(ctx) do
    workspace = org_workspace_fixture(ctx.organization, name: committed_name(ctx.uniq))
    board = committed_board(workspace, ctx.owner, ctx.uniq)
    insert_token(board.board, ctx.named)
    webhook_endpoint_fixture(board.board, created_by_id: ctx.named.id)
    Map.put(ctx, :board, board)
  end

  # Deletes the account of `first` up to its first statement matching `text`,
  # and starts deleting the account of `second` there.
  defp assert_both_deleted(first, second, text \\ ~s(DELETE FROM "boards")) do
    ahead = start_paused(fn -> delete_account(first) end, text)
    behind = start_waiting(fn -> delete_account(second) end, 1)

    resume(ahead)
    assert {:ok, %{user: %User{}}} = result(ahead)
    assert {:ok, %{user: %User{}}} = result(behind)
  end

  # Both deletions with `delete`, the owner's stopped at the held task.
  defp assert_both_finish(ctx, delete) do
    holder = hold(ctx.held, "FOR SHARE")
    ahead = start_waiting(fn -> delete.(ctx.owner) end, 1)
    behind = start_waiting(fn -> delete.(ctx.named) end, 2)

    release(holder)
    assert {:ok, %User{}} = result(ahead)
    assert {:ok, %User{}} = result(behind)
  end

  defp delete_board(ctx), do: Boards.delete_board(ctx.board.board, ctx.owner)

  defp delete_account(user) do
    user
    |> Scope.for_user()
    |> Accounts.delete_own_account(committed_password(), "delete my account")
  end

  defp deprovision(ctx), do: Lifecycle.deprovision(ctx.token, ctx.named, :deactivated)

  defp make_admin(user), do: user |> Ecto.Changeset.change(type: :admin) |> Repo.update!()

  defp disable(user),
    do: user |> Ecto.Changeset.change(disabled_at: DateTime.utc_now(:second)) |> Repo.update!()
end
