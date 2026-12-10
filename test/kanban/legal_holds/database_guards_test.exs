defmodule Kanban.LegalHolds.DatabaseGuardsTest do
  @moduledoc """
  The legal-hold database guards (W2876, design §7.2), exercised with direct
  statements so the database refuses them whatever code path sends them.

  Every hold here lives in the sandbox transaction and is rolled back: hold
  rows can never be deleted, so a committed one would block deletes on every
  later run.
  """
  # async: false: the migration round trip and the TRUNCATE statements take
  # locks held until the sandbox rolls back.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.LabelsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Boards.Board
  alias Kanban.LegalHolds.Guards

  @migration "priv/repo/migrations/20261209110000_add_legal_hold_guards.exs"
  @version 20_261_209_110_000
  @module Kanban.Repo.Migrations.AddLegalHoldGuards

  @guard_functions ~w(board_legal_hold_active legal_hold_delete_guard legal_hold_move_guard legal_hold_truncate_guard)

  setup_all do
    unless Code.ensure_loaded?(@module), do: Code.require_file(@migration)
    :ok
  end

  setup do
    user = user_fixture()
    organization = organization_fixture()
    %{user: user, organization: organization, tree: tree(user, organization)}
  end

  describe "deleting a held row" do
    test "refuses deleting a held board, task, comment, attachment and history row",
         %{user: user, organization: org, tree: tree} do
      hold = hold_board(org, user, tree.board)
      before = counts(tree)

      for {table, id} <- [
            {"task_history", tree.history_id},
            {"task_attachments", tree.attachment.id},
            {"task_attachments", tree.comment_attachment.id},
            {"task_comments", tree.comment_id},
            {"tasks", tree.task.id},
            {"columns", tree.column.id},
            {"labels", tree.label.id},
            {"boards", tree.board.id}
          ] do
        message = refused("DELETE FROM #{table} WHERE id = $1", [id])
        assert message =~ "legal hold: a row in"
        refute message =~ hold.matter_name
        refute message =~ hold.reason
        refute message =~ Integer.to_string(hold.id)
      end

      assert counts(tree) == before
    end

    test "a refused board delete leaves every child row in place",
         %{user: user, organization: org, tree: tree} do
      hold_board(org, user, tree.board)
      before = counts(tree)

      refused("DELETE FROM boards WHERE id = $1", [tree.board.id])

      assert counts(tree) == before
      assert before |> Map.values() |> Enum.all?(&(&1 > 0))
    end

    test "refuses a column that holds only an archived task, and allows an empty one",
         %{user: user, organization: org, tree: tree} do
      hold_board(org, user, tree.board)
      archived_column = column_fixture(tree.board)
      archived = task_fixture(archived_column)
      archive!(archived)
      empty_column = column_fixture(tree.board)

      refused("DELETE FROM columns WHERE id = $1", [archived_column.id])

      assert {:ok, %{num_rows: 1}} =
               attempt("DELETE FROM columns WHERE id = $1", [empty_column.id])
    end

    test "refuses a label an archived task carries, allows an unused one and allows removing a label from a task",
         %{user: user, organization: org, tree: tree} do
      hold_board(org, user, tree.board)
      archived = task_fixture(column_fixture(tree.board))
      carried = label_fixture(tree.board)
      label_task!(archived, carried)
      archive!(archived)
      unused = label_fixture(tree.board)

      refused("DELETE FROM labels WHERE id = $1", [carried.id])
      assert {:ok, %{num_rows: 1}} = attempt("DELETE FROM labels WHERE id = $1", [unused.id])

      assert {:ok, %{num_rows: 1}} =
               attempt("DELETE FROM task_labels WHERE id = $1", [tree.task_label_id])
    end

    test "refuses deleting a comment that carries an attachment, and that attachment",
         %{user: user, organization: org, tree: tree} do
      hold_board(org, user, tree.board)

      refused("DELETE FROM task_comments WHERE id = $1", [tree.comment_id])
      refused("DELETE FROM task_attachments WHERE id = $1", [tree.comment_attachment.id])
      assert row_exists?("task_attachments", tree.comment_attachment.id)
    end

    test "a refused attachment delete queues no file, while an allowed one does",
         %{user: user, organization: org, tree: tree} do
      hold_board(org, user, tree.board)
      refused("DELETE FROM task_attachments WHERE id = $1", [tree.attachment.id])
      assert queued_blobs(tree.attachment.storage_key) == 0

      other = tree(user, org)

      assert {:ok, %{num_rows: 1}} =
               attempt("DELETE FROM task_attachments WHERE id = $1", [other.attachment.id])

      assert queued_blobs(other.attachment.storage_key) == 1
    end
  end

  describe "deleting a row no hold covers" do
    test "allows every delete on an unheld board, and its cascade finishes",
         %{user: user, organization: org, tree: tree} do
      # A hold on another board of the same Organization covers nothing here.
      other = tree(user, org)
      hold_board(org, user, other.board)

      assert {:ok, %{num_rows: 1}} = attempt("DELETE FROM boards WHERE id = $1", [tree.board.id])
      assert tree |> counts() |> Map.values() |> Enum.all?(&(&1 == 0))
    end

    test "allows deleting a personal board while an Organization hold exists elsewhere",
         %{user: user, organization: org} do
      legal_hold_fixture(org, user)
      personal = board_fixture(user)
      task_fixture(column_fixture(personal))

      assert {:ok, %{num_rows: 1}} = attempt("DELETE FROM boards WHERE id = $1", [personal.id])
    end

    test "refuses while an active hold lasts beside a released one on the same board, then allows",
         %{user: user, organization: org, tree: tree} do
      released_legal_hold_fixture(org, user, scope_type: :board, scope_id: tree.board.id)
      active = hold_board(org, user, tree.board)

      refused("DELETE FROM tasks WHERE id = $1", [tree.task.id])
      assert active?(tree.board.id)

      release_legal_hold_fixture(active, user)
      refute active?(tree.board.id)
      assert {:ok, %{num_rows: 1}} = attempt("DELETE FROM tasks WHERE id = $1", [tree.task.id])
    end

    test "allows every delete once the hold is released", %{
      user: user,
      organization: org,
      tree: tree
    } do
      released_legal_hold_fixture(org, user, scope_type: :board, scope_id: tree.board.id)

      assert {:ok, %{num_rows: 1}} = attempt("DELETE FROM boards WHERE id = $1", [tree.board.id])
    end
  end

  describe "moving a held row" do
    test "refuses moving a board, column or carried label out of its held board",
         %{user: user, organization: org, tree: tree} do
      hold_board(org, user, tree.board)
      other = tree(user, org)

      message =
        refused("UPDATE boards SET workspace_id = $2 WHERE id = $1", [
          tree.board.id,
          other.board.workspace_id
        ])

      assert message =~ "can't be moved out of its legal hold"

      refused("UPDATE columns SET board_id = $2 WHERE id = $1", [tree.column.id, other.board.id])
      refused("UPDATE labels SET board_id = $2 WHERE id = $1", [tree.label.id, other.board.id])
    end

    test "refuses rewriting a held board's id, which would carry it out of a board hold",
         %{user: user, organization: org, tree: tree} do
      hold_board(org, user, tree.board)
      other = tree(user, org)
      empty = user |> board_fixture() |> move_board_to_organization(org)
      hold_board(org, user, empty)

      refused("UPDATE boards SET id = $2 WHERE id = $1", [
        tree.board.id,
        tree.board.id + 1_000_000
      ])

      refused("UPDATE boards SET id = $2 WHERE id = $1", [empty.id, empty.id + 1_000_000])

      # An unheld board's id change reaches the foreign keys, not the guard.
      assert {:error, %Postgrex.Error{postgres: %{pg_code: code}}} =
               attempt("UPDATE boards SET id = $2 WHERE id = $1", [
                 other.board.id,
                 other.board.id + 1_000_000
               ])

      refute code == "KLH01"
    end

    test "under session_replication_role = replica, refuses deleting or re-keying a held board's workspace, column or task",
         %{user: user, organization: org, tree: tree} do
      hold_board(org, user, tree.board)
      workspace_id = Repo.get!(Board, tree.board.id).workspace_id

      for {sql, params} <- [
            {"DELETE FROM workspaces WHERE id = $1", [workspace_id]},
            {"UPDATE workspaces SET id = $2 WHERE id = $1",
             [workspace_id, workspace_id + 1_000_000]},
            {"UPDATE columns SET id = $2 WHERE id = $1",
             [tree.column.id, tree.column.id + 1_000_000]},
            {"UPDATE tasks SET id = $2 WHERE id = $1", [tree.task.id, tree.task.id + 1_000_000]}
          ] do
        assert {:error, %Postgrex.Error{postgres: %{pg_code: "KLH01"}}} =
                 Repo.transact(fn ->
                   Repo.query!("SET LOCAL session_replication_role = replica")
                   Repo.query(sql, params)
                 end),
               "expected #{sql} to be refused under replica"
      end

      assert Repo.query!("SELECT board_legal_hold_active($1)", [tree.board.id]).rows == [[true]]
      refused("DELETE FROM boards WHERE id = $1", [tree.board.id])
    end

    test "refuses deleting a workspace that holds a held board with KLH01, and allows an empty one",
         %{user: user, organization: org, tree: tree} do
      legal_hold_fixture(org, user, scope_type: :organization, scope_id: org.id)
      workspace_id = Repo.get!(Board, tree.board.id).workspace_id
      empty = org_workspace_fixture(org, name: "Empty")

      refused("DELETE FROM workspaces WHERE id = $1", [workspace_id])
      assert {:ok, %{num_rows: 1}} = attempt("DELETE FROM workspaces WHERE id = $1", [empty.id])
    end

    test "allows re-keying an empty column on a held board",
         %{user: user, organization: org, tree: tree} do
      hold_board(org, user, tree.board)
      empty = column_fixture(tree.board)

      assert {:ok, %{num_rows: 1}} =
               attempt("UPDATE columns SET id = $2 WHERE id = $1", [
                 empty.id,
                 empty.id + 1_000_000
               ])
    end

    test "refuses moving a task to another board's column and allows moving it within its board",
         %{user: user, organization: org, tree: tree} do
      hold_board(org, user, tree.board)
      other = tree(user, org)
      empty_column = column_fixture(tree.board)

      refused("UPDATE tasks SET column_id = $2, position = 900 WHERE id = $1", [
        tree.task.id,
        other.column.id
      ])

      assert {:ok, %{num_rows: 1}} =
               attempt("UPDATE tasks SET column_id = $2 WHERE id = $1", [
                 tree.task.id,
                 empty_column.id
               ])
    end

    test "refuses moving a comment, attachment, history row or task label to another task",
         %{user: user, organization: org, tree: tree} do
      hold_board(org, user, tree.board)
      other = tree(user, org)

      for {table, id} <- [
            {"task_comments", tree.comment_id},
            {"task_attachments", tree.attachment.id},
            {"task_history", tree.history_id},
            {"task_labels", tree.task_label_id}
          ] do
        assert refused("UPDATE #{table} SET task_id = $2 WHERE id = $1", [id, other.task.id]) =~
                 table
      end
    end

    test "refuses repointing a held task's label, which would let the held label be deleted",
         %{user: user, organization: org, tree: tree} do
      hold_board(org, user, tree.board)
      other = tree(user, org)

      assert refused("UPDATE task_labels SET label_id = $2 WHERE id = $1", [
               tree.task_label_id,
               other.label.id
             ]) =~ "task_labels"

      assert refused("DELETE FROM labels WHERE id = $1", [tree.label.id]) =~ "labels"

      assert %{rows: [[label_id]]} =
               Repo.query!("SELECT label_id FROM task_labels WHERE id = $1", [tree.task_label_id])

      assert label_id == tree.label.id
    end

    test "refuses moving a workspace to another Organization under an Organization, workspace or board hold",
         %{user: user, organization: org, tree: tree} do
      elsewhere = organization_fixture()
      move = "UPDATE workspaces SET organization_id = $2 WHERE id = $1"

      for attrs <- [
            [scope_type: :organization, scope_id: org.id],
            [scope_type: :workspace, scope_id: tree.board.workspace_id],
            [scope_type: :board, scope_id: tree.board.id]
          ] do
        Repo.transact(fn ->
          legal_hold_fixture(org, user, attrs)
          refused(move, [tree.board.workspace_id, elsewhere.id])
          Repo.rollback(:done)
        end)
      end

      assert {:ok, %{num_rows: 1}} = attempt(move, [tree.board.workspace_id, elsewhere.id])
    end

    test "checks a board's move against its old workspace's hold",
         %{user: user, organization: org, tree: tree} do
      legal_hold_fixture(org, user, scope_type: :workspace, scope_id: tree.board.workspace_id)
      new_workspace = org_workspace_fixture(org)

      refused("UPDATE boards SET workspace_id = $2 WHERE id = $1", [
        tree.board.id,
        new_workspace.id
      ])
    end

    test "allows reordering and archiving on a held board, and nulling a deleted author",
         %{user: user, organization: org, tree: tree} do
      hold_board(org, user, tree.board)

      assert {:ok, %{num_rows: 1}} =
               attempt("UPDATE tasks SET position = position + 100 WHERE id = $1", [tree.task.id])

      assert {:ok, %{num_rows: 1}} =
               attempt("UPDATE tasks SET archived_at = now() WHERE id = $1", [tree.task.id])

      assert {:ok, %{num_rows: 1}} = attempt("DELETE FROM users WHERE id = $1", [tree.author.id])

      assert %{rows: [[nil]]} =
               Repo.query!("SELECT author_user_id FROM task_comments WHERE id = $1", [
                 tree.comment_id
               ])

      assert %{rows: [[nil]]} =
               Repo.query!("SELECT from_user_id FROM task_history WHERE id = $1", [
                 tree.history_id
               ])
    end

    test "allows every parent change on an unheld board", %{
      user: user,
      organization: org,
      tree: tree
    } do
      other = tree(user, org)

      for {sql, params} <- [
            {"UPDATE task_comments SET task_id = $2 WHERE id = $1",
             [tree.comment_id, other.task.id]},
            {"UPDATE task_history SET task_id = $2 WHERE id = $1",
             [tree.history_id, other.task.id]},
            {"UPDATE task_labels SET task_id = $2 WHERE id = $1",
             [tree.task_label_id, other.task.id]},
            {"UPDATE task_labels SET label_id = $2 WHERE id = $1",
             [tree.task_label_id, label_fixture(other.board).id]},
            {"UPDATE tasks SET column_id = $2, position = 900 WHERE id = $1",
             [tree.task.id, other.column.id]},
            {"UPDATE columns SET board_id = $2, position = 900 WHERE id = $1",
             [tree.column.id, other.board.id]},
            {"UPDATE boards SET workspace_id = $2 WHERE id = $1",
             [tree.board.id, other.board.workspace_id]}
          ] do
        assert {:ok, %{num_rows: 1}} = attempt(sql, params)
      end
    end
  end

  describe "truncating a guarded table" do
    test "refuses each guarded table while any hold is active",
         %{user: user, organization: org} do
      legal_hold_fixture(org, user)

      for table <-
            ~w(task_labels task_history task_attachments task_comments labels tasks columns boards) do
        # The named table's own trigger fires first, so its name is in the
        # message even where a descendant's trigger would also refuse.
        assert refused("TRUNCATE #{table} CASCADE") ==
                 "legal hold: #{table} can't be truncated while a legal hold is active"
      end
    end

    test "allows truncating once no hold is active", %{user: user, organization: org} do
      released_legal_hold_fixture(org, user)

      assert {:error, :truncated} =
               Repo.transact(fn ->
                 Repo.query!("TRUNCATE task_labels, task_history")
                 Repo.rollback(:truncated)
               end)
    end
  end

  describe "board_legal_hold_active/1" do
    test "is false for an unknown board, a board outside an Organization and a released hold",
         %{user: user, organization: org, tree: tree} do
      assert active?(-1) == false
      assert active?(nil) == false
      assert active?(board_fixture(user).id) == false

      released_legal_hold_fixture(org, user, scope_type: :board, scope_id: tree.board.id)
      assert active?(tree.board.id) == false

      # A hold in another Organization naming this board's id covers nothing.
      elsewhere = organization_fixture()
      legal_hold_fixture(elsewhere, user, scope_type: :board, scope_id: tree.board.id)
      assert active?(tree.board.id) == false
    end

    test "is true for an Organization, workspace or board hold", %{
      user: user,
      organization: org,
      tree: tree
    } do
      for attrs <- [
            [scope_type: :organization, scope_id: org.id],
            [scope_type: :workspace, scope_id: tree.board.workspace_id],
            [scope_type: :board, scope_id: tree.board.id]
          ] do
        Repo.transact(fn ->
          legal_hold_fixture(org, user, attrs)
          assert active?(tree.board.id)
          Repo.rollback(:done)
        end)
      end
    end
  end

  test "a hold placed after a first delete in the same transaction refuses the next one",
       %{user: user, organization: org, tree: tree} do
    second = task_fixture(tree.column)

    assert {:error, %Postgrex.Error{postgres: %{pg_code: "KLH01"}}} =
             Repo.transact(fn ->
               {:ok, %{num_rows: 1}} =
                 Repo.query("DELETE FROM task_history WHERE id = $1", [tree.history_id])

               hold_board(org, user, tree.board)
               Repo.query("DELETE FROM tasks WHERE id = $1", [second.id])
             end)

    assert row_exists?("tasks", second.id)
  end

  test "running the reinstall statements again leaves the guards intact and still refusing" do
    alias Kanban.LegalHolds.Guards.RevisionTriggers

    Enum.each(
      Guards.reinstall_statements() ++ RevisionTriggers.reinstall_statements(),
      &Repo.query!/1
    )

    assert Guards.status(&Repo.query!/1) == :intact
  end

  test "Guards.status/1 qualifies every catalog object, so look-alikes on the search path are ignored" do
    assert {:error, :done} =
             Repo.transact(fn ->
               Repo.query!("SET LOCAL search_path = public, pg_catalog")

               Repo.query!(
                 "CREATE FUNCTION public.md5(text) RETURNS text LANGUAGE sql AS $$ SELECT 'forged'::text $$"
               )

               Repo.query!("ALTER TABLE boards DISABLE TRIGGER boards_legal_hold_delete")

               Repo.query!(
                 "CREATE VIEW public.pg_trigger AS SELECT oid, tgrelid, tgname, tgfoid, tgtype, 'A'::\"char\" AS tgenabled, tgqual, tgattr FROM pg_catalog.pg_trigger"
               )

               assert Guards.status(&Repo.query!/1) == {:degraded, [:guard_trigger_disabled]}
               Repo.rollback(:done)
             end)
  end

  test "Guards.status/1 reads row level security from pg_catalog.pg_class, so a look-alike pg_class on the search path can't hide it" do
    assert {:error, :done} =
             Repo.transact(fn ->
               Repo.query!("SET LOCAL search_path = public, pg_catalog")
               Repo.query!("ALTER TABLE tasks ENABLE ROW LEVEL SECURITY")

               Repo.query!(
                 "CREATE VIEW public.pg_class AS SELECT oid, false AS relrowsecurity, false AS relforcerowsecurity FROM pg_catalog.pg_class"
               )

               assert Guards.status(&Repo.query!/1) == {:degraded, [:guard_row_security_enabled]}
               Repo.rollback(:done)
             end)
  end

  test "Guards.status/1 reports another BEFORE ROW UPDATE or DELETE trigger on a guarded table, which could rewrite a parent column past the move guard or run ahead of the delete guard" do
    for {table, timing, expected} <- [
          {"task_comments", "BEFORE UPDATE", {:degraded, [:guard_unexpected_trigger]}},
          {"task_comments", "BEFORE DELETE", {:degraded, [:guard_unexpected_trigger]}},
          {"legal_holds", "BEFORE DELETE", {:degraded, [:guard_unexpected_trigger]}},
          {"task_attachments", "AFTER DELETE", :intact},
          {"tasks", "BEFORE INSERT OR UPDATE", {:degraded, [:guard_unexpected_trigger]}},
          {"tasks", "AFTER UPDATE", :intact},
          {"tasks", "BEFORE INSERT", :intact},
          {"legal_holds", "BEFORE INSERT", {:degraded, [:guard_unexpected_trigger]}},
          {"legal_hold_release_requests", "BEFORE INSERT",
           {:degraded, [:guard_unexpected_trigger]}},
          {"legal_hold_revisions", "BEFORE INSERT", {:degraded, [:guard_unexpected_trigger]}},
          {"legal_holds", "AFTER INSERT", :intact}
        ] do
      assert {:error, :done} =
               Repo.transact(fn ->
                 Repo.query!(
                   "CREATE FUNCTION public.klh_test_rewrite() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RETURN coalesce(NEW, OLD); END; $$"
                 )

                 Repo.query!(
                   "CREATE TRIGGER zz_klh_test_rewrite #{timing} ON #{table} FOR EACH ROW EXECUTE FUNCTION public.klh_test_rewrite()"
                 )

                 assert Guards.status(&Repo.query!/1) == expected, "#{timing} on #{table}"
                 Repo.rollback(:done)
               end)
    end

    assert Guards.status(&Repo.query!/1) == :intact
  end

  test "Guards.status/1 accepts the earlier workspaces trigger only while its function body is unchanged" do
    assert {:error, :done} =
             Repo.transact(fn ->
               Repo.query!(
                 "CREATE OR REPLACE FUNCTION public.workspaces_personal_immutable() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN NEW.organization_id := NULL; RETURN NEW; END; $$"
               )

               assert Guards.status(&Repo.query!/1) == {:degraded, [:guard_unexpected_trigger]}
               Repo.rollback(:done)
             end)

    assert Guards.status(&Repo.query!/1) == :intact
  end

  test "Guards.status/1 reports row level security on a guarded table or legal_holds, which could hide a hold from the guards" do
    for sql <- [
          "ALTER TABLE legal_holds ENABLE ROW LEVEL SECURITY",
          "ALTER TABLE legal_holds FORCE ROW LEVEL SECURITY",
          "ALTER TABLE boards ENABLE ROW LEVEL SECURITY"
        ] do
      assert {:error, :done} =
               Repo.transact(fn ->
                 Repo.query!(sql)

                 assert Guards.status(&Repo.query!/1) ==
                          {:degraded, [:guard_row_security_enabled]}

                 Repo.rollback(:done)
               end)
    end
  end

  test "Guards.status/1 checks the guards that keep a hold from being deleted or released outside the release flow" do
    for {sql, expected} <- [
          {"ALTER TABLE legal_holds DISABLE TRIGGER legal_holds_guard_rows",
           [:guard_trigger_disabled]},
          {"ALTER TABLE legal_hold_release_requests ENABLE TRIGGER legal_hold_release_requests_guard_truncate",
           [:guard_trigger_not_always]},
          {"DROP TRIGGER legal_holds_guard_truncate ON legal_holds", [:guard_trigger_missing]},
          {"CREATE OR REPLACE FUNCTION public.legal_holds_guard() RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$ BEGIN RETURN NEW; END; $$",
           [:guard_function_body_changed]},
          {"ALTER FUNCTION public.legal_hold_release_requests_guard() RESET search_path",
           [:guard_function_search_path_not_pinned]},
          {"ALTER TABLE legal_hold_release_requests ENABLE ROW LEVEL SECURITY",
           [:guard_row_security_enabled]}
        ] do
      assert {:error, :done} =
               Repo.transact(fn ->
                 Repo.query!(sql)
                 assert Guards.status(&Repo.query!/1) == {:degraded, expected}, sql
                 Repo.rollback(:done)
               end)
    end

    assert Guards.status(&Repo.query!/1) == :intact
  end

  test "Guards.status/1 reports a renamed and re-added column the guards read, or a default released_at" do
    schema = [:guard_schema_changed]

    for {sql, expected} <- [
          {"ALTER TABLE legal_holds RENAME COLUMN released_at TO released_at_was; ALTER TABLE legal_holds ADD COLUMN released_at timestamp(0)",
           schema},
          {"ALTER TABLE legal_holds ALTER COLUMN released_at SET DEFAULT now()", schema},
          {"ALTER TABLE legal_holds ALTER COLUMN scope_type TYPE text", schema},
          # The move trigger keeps the renamed column, so it no longer matches either.
          {"ALTER TABLE boards RENAME COLUMN workspace_id TO workspace_id_was; ALTER TABLE boards ADD COLUMN workspace_id bigint",
           [:guard_trigger_changed | schema]},
          {"ALTER TABLE task_labels DROP CONSTRAINT task_labels_label_id_fkey", schema},
          {"ALTER TABLE boards DROP CONSTRAINT boards_workspace_id_fkey; ALTER TABLE boards ADD CONSTRAINT boards_workspace_id_fkey FOREIGN KEY (workspace_id) REFERENCES workspaces(id) ON DELETE CASCADE",
           schema},
          {"ALTER TABLE boards ADD CONSTRAINT boards_workspace_id_cascade FOREIGN KEY (workspace_id) REFERENCES workspaces(id) ON DELETE CASCADE",
           schema},
          {"ALTER TABLE boards DROP CONSTRAINT boards_workspace_id_fkey; ALTER TABLE boards ADD CONSTRAINT boards_workspace_id_fkey FOREIGN KEY (workspace_id) REFERENCES workspaces(id) ON DELETE RESTRICT ON UPDATE CASCADE",
           schema}
        ] do
      assert {:error, :done} =
               Repo.transact(fn ->
                 for statement <- String.split(sql, "; "), do: Repo.query!(statement)
                 assert Guards.status(&Repo.query!/1) == {:degraded, expected}, sql
                 Repo.rollback(:done)
               end)
    end

    assert Guards.status(&Repo.query!/1) == :intact
  end

  test "the migration's down removes every trigger and function, and up restores them" do
    assert Guards.status(&Repo.query!/1) == :intact

    assert :ok = Ecto.Migrator.down(Repo, @version, @module, log: false, migration_lock: false)

    assert %{rows: [[0]]} =
             Repo.query!(
               "SELECT count(*) FROM pg_trigger WHERE tgname LIKE '%\\_legal\\_hold\\_%'"
             )

    assert %{rows: [[0]]} =
             Repo.query!("SELECT count(*) FROM pg_proc WHERE proname = ANY($1)", [
               @guard_functions
             ])

    assert {:degraded, [:guard_trigger_missing, :guard_function_missing]} =
             Guards.status(&Repo.query!/1)

    assert :ok = Ecto.Migrator.up(Repo, @version, @module, log: false, migration_lock: false)
    assert Guards.status(&Repo.query!/1) == :intact
  end

  # A board in `organization` with one row in every guarded table.
  defp tree(user, organization) do
    board = user |> board_fixture() |> move_board_to_organization(organization)
    column = column_fixture(board)
    task = task_fixture(column)
    author = user_fixture()
    label = label_fixture(board)

    comment_id =
      insert!(
        "INSERT INTO task_comments (content, task_id, author_user_id, inserted_at, updated_at) VALUES ('c', $1, $2, now(), now())",
        [task.id, author.id]
      )

    history_id =
      insert!(
        "INSERT INTO task_history (type, task_id, from_user_id, inserted_at) VALUES ('creation', $1, $2, now())",
        [task.id, author.id]
      )

    %{
      board: Repo.get!(Board, board.id),
      column: column,
      task: task,
      author: author,
      label: label,
      comment_id: comment_id,
      history_id: history_id,
      attachment: attachment_fixture(task),
      comment_attachment: attachment_fixture(task, comment: %{id: comment_id}),
      task_label_id: label_task!(task, label)
    }
  end

  defp hold_board(organization, user, board),
    do: legal_hold_fixture(organization, user, scope_type: :board, scope_id: board.id)

  defp label_task!(task, label) do
    insert!(
      "INSERT INTO task_labels (task_id, label_id, inserted_at, updated_at) VALUES ($1, $2, now(), now())",
      [task.id, label.id]
    )
  end

  defp archive!(task),
    do: Repo.query!("UPDATE tasks SET archived_at = now() WHERE id = $1", [task.id])

  defp insert!(sql, params) do
    %{rows: [[id]]} = Repo.query!(sql <> " RETURNING id", params)
    id
  end

  # Row counts under the tree's board, by table.
  defp counts(tree) do
    %{rows: [row]} =
      Repo.query!(
        """
        WITH t AS (SELECT t.id FROM tasks t JOIN columns c ON c.id = t.column_id WHERE c.board_id = $1)
        SELECT (SELECT count(*) FROM boards WHERE id = $1),
               (SELECT count(*) FROM columns WHERE board_id = $1),
               (SELECT count(*) FROM t),
               (SELECT count(*) FROM task_comments WHERE task_id IN (SELECT id FROM t)),
               (SELECT count(*) FROM task_attachments WHERE task_id IN (SELECT id FROM t)),
               (SELECT count(*) FROM task_history WHERE task_id IN (SELECT id FROM t)),
               (SELECT count(*) FROM labels WHERE board_id = $1),
               (SELECT count(*) FROM task_labels WHERE task_id IN (SELECT id FROM t))
        """,
        [tree.board.id]
      )

    ~w(boards columns tasks task_comments task_attachments task_history labels task_labels)a
    |> Enum.zip(row)
    |> Map.new()
  end

  defp row_exists?(table, id) do
    %{rows: [[found]]} = Repo.query!("SELECT EXISTS (SELECT 1 FROM #{table} WHERE id = $1)", [id])
    found
  end

  defp queued_blobs(storage_key) do
    %{rows: [[count]]} =
      Repo.query!("SELECT count(*) FROM attachment_blob_deletions WHERE storage_key = $1", [
        storage_key
      ])

    count
  end

  defp active?(board_id) do
    %{rows: [[active]]} =
      Repo.query!("SELECT public.board_legal_hold_active($1::bigint)", [board_id])

    active
  end

  # Each statement runs in its own savepoint, so a refusal does not abort the
  # sandbox transaction for the statements after it.
  defp attempt(sql, params), do: Repo.transact(fn -> Repo.query(sql, params) end)

  # Asserts a legal-hold guard refused the statement and returns its message.
  defp refused(sql, params \\ []) do
    assert {:error, %Postgrex.Error{postgres: %{pg_code: "KLH01", message: message}}} =
             attempt(sql, params),
           "expected #{sql} to be refused by a legal-hold guard"

    message
  end
end
