defmodule Kanban.LegalHolds.EnforcementTest do
  @moduledoc """
  `Kanban.LegalHolds.Enforcement` (W2877, design §7.1, §7.2): the refusal,
  the KLH01 mapping, and the record a refusal leaves.

  Every hold lives in the sandbox transaction and is rolled back; the case of
  a refusal inside a caller's transaction whose record must outlive that
  transaction's rollback is in `Kanban.LegalHolds.EnforcementOuterTransactionTest`.
  """
  use Kanban.DataCase, async: true

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.LabelsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Attachments.Storage
  alias Kanban.Boards.Board
  alias Kanban.Columns.Column
  alias Kanban.Labels.Label
  alias Kanban.LegalHolds
  alias Kanban.LegalHolds.Enforcement
  alias Kanban.Tasks.Task

  @refused [:kanban, :legal_hold, :deletion_refused]

  setup do
    user = user_fixture()
    board = board_fixture(user)
    column = column_fixture(board)
    task = task_fixture(column)

    %{user: user, board: board, column: column, task: task}
  end

  defp ctx(user, type, id, board_id),
    do: %{user_id: user.id, entity_type: type, entity_id: id, board_id: board_id}

  defp task_ctx(%{user: user, task: task, board: board}),
    do: ctx(user, :task, task.id, board.id)

  describe "run/2" do
    test "maps a KLH01 error to {:error, :legal_hold} and re-raises any other Postgrex error",
         %{user: user, task: task} = setup do
      %{board: board} = held_board_fixture(setup.board, user)
      ctx = ctx(user, :task, task.id, board.id)

      assert Enforcement.run(ctx, fn -> Repo.delete(task) end) == {:error, :legal_hold}
      assert Repo.get(Task, task.id)

      foreign_key_violation = fn ->
        Repo.query!(
          "INSERT INTO task_comments (content, task_id, author_user_id, inserted_at, updated_at) VALUES ('c', -1, $1, now(), now())",
          [user.id]
        )

        {:ok, nil}
      end

      assert_raise Postgrex.Error, fn -> Enforcement.run(ctx, foreign_key_violation) end
      assert_raise RuntimeError, "boom", fn -> Enforcement.run(ctx, fn -> raise "boom" end) end

      Repo.transaction(fn ->
        assert_raise Postgrex.Error, fn -> Enforcement.run(ctx, foreign_key_violation) end
        assert_raise RuntimeError, "boom", fn -> Enforcement.run(ctx, fn -> raise "boom" end) end
        # The savepoint was rolled back, so the caller's transaction still works.
        assert %{rows: [[1]]} = Repo.query!("SELECT 1")
      end)

      assert length(deletion_refusals()) == 1
    end

    test "writes legal_hold_deletion_refused after the rollback when there is no outer transaction",
         %{user: user, task: task} = setup do
      %{board: board, organization: org, hold: hold} = held_board_fixture(setup.board, user)

      refute Repo.in_transaction?()

      assert user |> ctx(:task, task.id, board.id) |> Enforcement.run(fn -> Repo.delete(task) end) ==
               {:error, :legal_hold}

      assert [event] = deletion_refusals()
      assert event.actor_user_id == user.id
      assert event.organization_id == org.id

      assert event.metadata == %{
               "user_id" => user.id,
               "organization_id" => org.id,
               "entity_type" => "task",
               "entity_id" => task.id,
               "board_id" => board.id,
               "hold_ids" => [hold.id]
             }

      refute inspect(event) =~ hold.matter_name
      refute inspect(event) =~ hold.reason
    end

    test "without the context checks, Repo.delete, Repo.delete_all, a column delete, a board delete and a label delete each return {:error, :legal_hold} and change nothing, files included",
         %{user: user, task: task, column: column} = setup do
      label = label_fixture(setup.board)

      Repo.query!(
        "INSERT INTO task_labels (task_id, label_id, inserted_at, updated_at) VALUES ($1, $2, now(), now())",
        [task.id, label.id]
      )

      attachment = stored_attachment_fixture(task, "kept bytes")
      %{board: board} = held_board_fixture(setup.board, user)

      attempts = [
        {:task, task.id, fn -> Repo.delete(task) end},
        {:task, task.id,
         fn -> {:ok, Task |> where([t], t.id == ^task.id) |> Repo.delete_all()} end},
        {:column, column.id, fn -> Repo.delete(column) end},
        {:board, board.id, fn -> Repo.delete(board) end},
        {:label, label.id, fn -> Repo.delete(label) end},
        {:attachment, attachment.id, fn -> Repo.delete(attachment) end}
      ]

      for {type, id, delete} <- attempts do
        assert user |> ctx(type, id, board.id) |> Enforcement.run(delete) == {:error, :legal_hold}
      end

      assert Repo.get(Task, task.id)
      assert Repo.get(Column, column.id)
      assert Repo.get(Board, board.id)
      assert Repo.get(Label, label.id)
      assert Repo.get(Kanban.Attachments.TaskAttachment, attachment.id)
      assert queued_blobs(attachment.storage_key) == 0
      assert Storage.exists(attachment.storage_key) == {:ok, true}

      assert deletion_refusals() |> Enum.map(& &1.metadata["entity_type"]) ==
               ~w(task task column board label attachment)
    end

    test "a hold placed between the context check and the delete is refused by the database and recorded once",
         %{user: user, task: task} = setup do
      org = organization_fixture()
      board = move_board_to_organization(setup.board, org)

      refute LegalHolds.held_board?(board.id)
      hold = legal_hold_fixture(org, user, scope_type: :board, scope_id: board.id)

      assert user |> ctx(:task, task.id, board.id) |> Enforcement.run(fn -> Repo.delete(task) end) ==
               {:error, :legal_hold}

      assert Repo.get(Task, task.id)
      assert [event] = deletion_refusals()
      assert event.metadata["hold_ids"] == [hold.id]
    end

    test "an {:error, reason} result rolls back, at the top level and under a savepoint",
         %{task: task} = setup do
      delete_then_fail = fn ->
        {:ok, _} = Repo.delete(task)
        {:error, :changed_mind}
      end

      assert setup |> task_ctx() |> Enforcement.run(delete_then_fail) == {:error, :changed_mind}
      assert Repo.get(Task, task.id)

      Repo.transaction(fn ->
        assert setup |> task_ctx() |> Enforcement.run(delete_then_fail) == {:error, :changed_mind}
        assert Repo.get(Task, task.id)
      end)

      assert deletion_refusals() == []
    end

    test "an {:ok, value} result under a savepoint is kept when the caller commits",
         %{task: task} = setup do
      assert {:ok, {:ok, %Task{}}} =
               Repo.transaction(fn ->
                 Enforcement.run(task_ctx(setup), fn -> Repo.delete(task) end)
               end)

      refute Repo.get(Task, task.id)
    end

    test "inside an outer transaction a refusal returns {:error, :legal_hold} and the outer transaction stays usable",
         %{user: user, task: task} = setup do
      attach_telemetry([@refused])
      %{board: board} = held_board_fixture(setup.board, user)

      # The writer drops the test's allowance on purpose, so in the sandbox its
      # insert fails and is logged; the separate-session test proves the row.
      capture_log(fn ->
        assert {:ok, :still_usable} =
                 Repo.transaction(fn ->
                   assert Enforcement.run(ctx(user, :task, task.id, board.id), fn ->
                            Repo.delete(task)
                          end) == {:error, :legal_hold}

                   %{rows: [[1]]} = Repo.query!("SELECT 1")
                   :still_usable
                 end)
      end)

      assert_received {:telemetry_event, @refused, %{count: 1}, %{entity_type: :task}}
      refute_received {:telemetry_event, @refused, _, _}
      assert Repo.get(Task, task.id)
    end
  end

  describe "refusal?/1" do
    test "is true only for a database error carrying the KLH01 SQLSTATE" do
      assert Enforcement.refusal?(%Postgrex.Error{postgres: %{pg_code: "KLH01"}})
      refute Enforcement.refusal?(%Postgrex.Error{postgres: %{pg_code: "P0001"}})
      refute Enforcement.refusal?(%Postgrex.Error{message: "no postgres field"})
      refute Enforcement.refusal?(%ArgumentError{})
      refute Enforcement.refusal?(:legal_hold)
    end
  end

  describe "guard/2" do
    test "runs the delete on an unheld board", %{task: task} = setup do
      assert {:ok, %Task{}} =
               setup |> task_ctx() |> Enforcement.guard(fn -> Repo.delete(task) end)

      refute Repo.get(Task, task.id)
      assert deletion_refusals() == []
    end

    test "refuses a held board without running the delete", %{user: user, task: task} = setup do
      %{board: board} = held_board_fixture(setup.board, user)

      assert user
             |> ctx(:task, task.id, board.id)
             |> Enforcement.guard(fn ->
               flunk("the delete must not run on a held board")
             end) == {:error, :legal_hold}

      assert [_event] = deletion_refusals()
    end
  end

  describe "refuse/1" do
    test "the deletion_refused telemetry carries count and entity_type only", setup do
      attach_telemetry([@refused])

      assert Enforcement.refuse(%{task_ctx(setup) | entity_type: :comment}) ==
               {:error, :legal_hold}

      assert_received {:telemetry_event, @refused, measurements, metadata}
      assert measurements == %{count: 1}
      assert metadata == %{entity_type: :comment}

      {:ok, entry} = Kanban.Telemetry.Catalog.fetch(@refused)
      assert entry.tags == [:entity_type]
      assert entry.metadata == [:entity_type]
    end

    test "entity_types/0 is the fixed set of six" do
      assert Enforcement.entity_types() == [:task, :comment, :attachment, :label, :column, :board]
    end
  end

  describe "refusal/1 and refuse_as/1" do
    test "record the hold read by refusal/1, though it was released since",
         %{user: user, task: task} = setup do
      attach_telemetry([@refused])
      %{board: board, hold: hold} = held_board_fixture(setup.board, user)

      refusal = user |> ctx(:task, task.id, board.id) |> Enforcement.refusal()

      assert deletion_refusals() == []
      refute_received {:telemetry_event, @refused, _measurements, _metadata}

      release_legal_hold_fixture(hold, user)
      assert Enforcement.refuse_as(refusal) == {:error, :legal_hold}

      assert_received {:telemetry_event, @refused, %{count: 1}, %{entity_type: :task}}
      assert [%{metadata: metadata}] = deletion_refusals()
      assert metadata["entity_id"] == task.id
      assert metadata["hold_ids"] == [hold.id]
    end
  end

  describe "held_board?/1" do
    test "held_board?/1 agrees with board_legal_hold_active for Organization, workspace, board, released and unheld cases",
         %{user: user} do
      cases =
        for kind <- [:organization, :workspace, :board, :released, :unheld, :other_org, :personal] do
          board = board_fixture(user)
          org = organization_fixture()
          board = if kind == :personal, do: board, else: move_board_to_organization(board, org)
          place(kind, org, user, board)
          {kind, board.id}
        end

      for {kind, board_id} <- cases do
        expected = kind in [:organization, :workspace, :board]
        assert LegalHolds.held_board?(board_id) == expected, "#{kind}"
        assert active?(board_id) == expected, "#{kind}"
      end
    end
  end

  defp place(:organization, org, user, _board), do: legal_hold_fixture(org, user)

  defp place(:workspace, org, user, board),
    do: legal_hold_fixture(org, user, scope_type: :workspace, scope_id: board.workspace_id)

  defp place(:board, org, user, board),
    do: legal_hold_fixture(org, user, scope_type: :board, scope_id: board.id)

  defp place(:released, org, user, board),
    do: released_legal_hold_fixture(org, user, scope_type: :board, scope_id: board.id)

  defp place(:other_org, _org, user, board),
    do: legal_hold_fixture(organization_fixture(), user, scope_type: :board, scope_id: board.id)

  defp place(kind, _org, _user, _board) when kind in [:unheld, :personal], do: nil

  defp active?(board_id) do
    %{rows: [[active]]} =
      Repo.query!("SELECT public.board_legal_hold_active($1::bigint)", [board_id])

    active
  end

  defp queued_blobs(storage_key) do
    %{rows: [[count]]} =
      Repo.query!("SELECT count(*) FROM attachment_blob_deletions WHERE storage_key = $1", [
        storage_key
      ])

    count
  end
end
