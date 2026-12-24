defmodule Kanban.Boards.DeletionLocksTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ImportsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.RowLockHelpers
  import Kanban.TasksFixtures
  import Kanban.WebhooksFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.AgentSession
  alias Kanban.ApiTokens.ApiToken
  alias Kanban.Boards
  alias Kanban.Boards.Board
  alias Kanban.Boards.DeletionLocks
  alias Kanban.Notifications.Notification
  alias Kanban.Tasks.TaskComment
  alias Kanban.Tasks.TaskHistory

  defp named(board),
    do: [board.id] |> DeletionLocks.user_ids() |> Repo.all() |> Enum.reject(&is_nil/1)

  describe "lock/1" do
    test "locks the invitations to the board before the Organization" do
      organization = organization_fixture()
      owner = user_fixture()
      board = board_fixture(owner)
      move_board_to_organization(board, organization)
      workspace = org_workspace_fixture(organization)
      grant = [board_id: board.id, board_access: :modify]
      invitations = for _ <- 1..2, do: invitation_fixture(workspace, grant)
      invitation_fixture(workspace)

      assert row_locks(fn -> DeletionLocks.lock(board) end) ==
               {:ok,
                [
                  {"workspace_invitations", "FOR UPDATE", Enum.map(invitations, & &1.id)},
                  {"organizations", "FOR KEY SHARE", [organization.id]},
                  {"users", "FOR KEY SHARE", [owner.id]}
                ]}
    end

    test "Several uploaders on one board, locked in id order, after the Organization" do
      organization = organization_fixture()
      owner = user_fixture()
      [first, second] = [user_fixture(), user_fixture()]
      board = board_fixture(owner)
      move_board_to_organization(board, organization)
      task = board |> column_fixture() |> task_fixture()

      for id <- [second.id, first.id, nil, second.id],
          do: attachment_fixture(task, uploaded_by_id: id)

      assert row_locks(fn -> DeletionLocks.lock(board) end) ==
               {:ok,
                [
                  {"organizations", "FOR KEY SHARE", [organization.id]},
                  {"users", "FOR KEY SHARE", [owner.id, first.id, second.id]}
                ]}
    end

    test "a personal board has no Organization to lock" do
      owner = user_fixture()
      board = board_fixture(owner)

      assert row_locks(fn -> DeletionLocks.lock(board) end) ==
               {:ok, [{"users", "FOR KEY SHARE", [owner.id]}]}
    end
  end

  describe "user_ids/1" do
    # A column that names a user on a new table, or a new one on an old table,
    # has to be added to DeletionLocks, or deleting that user can deadlock
    # with a board delete again.
    test "covers every foreign key to users on a row a board delete cascades to" do
      %{rows: rows} =
        Repo.query!("""
        WITH RECURSIVE keys AS (
          SELECT c.conrelid, c.confrelid, a.attname, c.confdeltype
          FROM pg_constraint c
          JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
          WHERE c.contype = 'f'
        ),
        deleted (id) AS (
          SELECT 'boards'::regclass::oid
          UNION
          SELECT keys.conrelid FROM keys JOIN deleted ON keys.confrelid = deleted.id
          WHERE keys.confdeltype = 'c'
        )
        SELECT keys.conrelid::regclass::text, keys.attname::text FROM keys
        WHERE keys.confrelid = 'users'::regclass AND keys.conrelid IN (SELECT id FROM deleted)
        """)

      covered =
        for {schema, field} <- DeletionLocks.named_columns(),
            do: [schema.__schema__(:source), to_string(schema.__schema__(:field_source, field))]

      assert Enum.sort(covered) == Enum.sort(rows)
    end

    test "lists everyone named on the board, whatever row names them, and no one else" do
      owner = user_fixture()
      board = board_fixture(owner)
      named = for _ <- 1..17, do: user_fixture().id
      [archiver, assignee, completer, creator, reviewer | rest] = named
      [uploader, author, from, to, signer, leaver, source_uploader | rest] = rest
      [token_owner, webhook_creator, notified, reporter, actor] = rest

      task =
        board
        |> column_fixture()
        |> task_fixture()
        |> Ecto.Changeset.change(
          archived_by_id: archiver,
          assigned_to_id: assignee,
          completed_by_id: completer,
          created_by_id: creator,
          reviewed_by_id: reviewer
        )
        |> Repo.update!()

      attachment_fixture(task, uploaded_by_id: uploader)
      Repo.insert!(%TaskComment{task_id: task.id, content: "Hi", author_user_id: author})

      Repo.insert!(%TaskHistory{
        task_id: task.id,
        type: :assignment,
        from_user_id: from,
        to_user_id: to
      })

      run_fixture(org_workspace_fixture(organization_fixture()), status: :imported)
      |> rewrite_fixture(board)
      |> Ecto.Changeset.change(signed_off_by_id: signer, left_in_jira_by_id: leaver)
      |> Repo.update!()
      |> rewrite_file_fixture(uploaded_by_id: source_uploader)

      token =
        Repo.insert!(%ApiToken{
          name: "Agent",
          token_hash: "hash-#{System.unique_integer([:positive])}",
          board_id: board.id,
          user_id: token_owner
        })

      webhook_endpoint_fixture(board, created_by_id: webhook_creator)
      insert_agent_rows(board, task, token, [reporter, actor])

      Repo.insert!(%Notification{
        board_id: board.id,
        user_id: notified,
        event_type: :board_access_changed,
        title: "Board access changed",
        dedupe_key: "deletion-locks-#{board.id}"
      })

      attachment_fixture(
        user_fixture() |> board_fixture() |> column_fixture() |> task_fixture(),
        uploaded_by_id: user_fixture().id
      )

      assert board |> named() |> Enum.uniq() |> Enum.sort() == Enum.sort([owner.id | named])
    end
  end

  describe "deleting a board" do
    test "A board with no attachments is still deleted" do
      owner = user_fixture()
      board = board_fixture(owner)
      board |> column_fixture() |> task_fixture()

      assert {:ok, %Board{}} = Boards.delete_board(board, owner)
      refute Repo.get(Board, board.id)
    end

    test "a board with a file whose uploader is gone is deleted" do
      owner = user_fixture()
      board = board_fixture(owner)
      board |> column_fixture() |> task_fixture() |> attachment_fixture(uploaded_by_id: nil)

      assert {:ok, %Board{}} = Boards.delete_board(board, owner)
      refute Repo.get(Board, board.id)
    end

    # Both refusals come before any lock.
    test "A board under a legal hold is still refused" do
      owner = user_fixture()
      board = board_fixture(owner)
      board |> column_fixture() |> task_fixture() |> attachment_fixture(uploaded_by_id: owner.id)
      held_board_fixture(board, owner)

      assert {{:error, :legal_hold}, []} = row_locks(fn -> Boards.delete_board(board, owner) end)
      assert Repo.get(Board, board.id)
      assert [_refusal] = deletion_refusals()
    end

    test "someone who does not own the board is still refused" do
      board = board_fixture(user_fixture())
      stranger = user_fixture()

      assert {{:error, :unauthorized}, []} =
               row_locks(fn -> Boards.delete_board(board, stranger) end)

      assert Repo.get(Board, board.id)
    end
  end

  defp insert_agent_rows(board, task, token, [reporter_id, actor_id]) do
    now = DateTime.utc_now()

    Repo.insert!(%AgentSession{
      api_token_id: token.id,
      board_id: board.id,
      owner_id: reporter_id,
      session_key: String.duplicate("a", 64),
      last_signal_at: now
    })

    Repo.insert!(%ActivityEvent{
      board_id: board.id,
      task_id: task.id,
      owner_id: actor_id,
      step: "explorer",
      state: "started",
      occurred_at: now
    })
  end
end
