defmodule Kanban.LegalHolds.Guards do
  @moduledoc """
  The database half of legal-hold enforcement (design §7.2): the function
  `board_legal_hold_active(bigint)`, the guard functions and the triggers that
  refuse deleting, moving or truncating a held row, whatever code path sends
  the statement.

  This module is the one place their text lives. The migration
  `20261209110000_add_legal_hold_guards` runs `up_statements/0` and
  `down_statements/0`, and `status/1` (`Kanban.LegalHolds.Guards.Status`)
  checks the live catalog against the same
  names and bodies, so a status can never report a change that is not one.
  Because the migration calls this live code, nothing here may reference an
  object created by a later migration.

  A held row raises SQLSTATE `KLH01` (`refusal_code/0`). Its message names the
  rule and the table only, never a matter name, reason or hold id.

  The application role owns these tables and could drop or disable the
  triggers or replace a function (§7.4). `Kanban.Release.legal_hold_status/0`
  runs `status/1` and `paused_organization_ids/1` after every deploy so an
  operator can see that the protection is in place. The status also checks
  the revision triggers and the guard on `legal_hold_revisions`, whose text
  lives in `Kanban.LegalHolds.Guards.RevisionTriggers` because a later
  migration creates them.
  """

  alias Kanban.LegalHolds.Guards.Status

  @typedoc "Runs one SQL statement and returns its result, raising on error."
  @type runner :: (String.t() -> %{rows: [[term()]]})

  @refusal_code "KLH01"

  @pinned_search_path "pg_catalog, pg_temp"
  @delimiter "$klh$"

  # Postgres tgtype bits: ROW 1, BEFORE 2, DELETE 8, UPDATE 16, TRUNCATE 32.
  @before_delete_row 11
  @before_update_row 19
  @before_truncate_statement 34

  @board_active_body ~S"""

    SELECT EXISTS (
      SELECT 1
      FROM public.boards b
      JOIN public.workspaces w ON w.id = b.workspace_id
      JOIN public.legal_holds h
        ON h.released_at IS NULL
       AND h.organization_id = w.organization_id
       AND ((h.scope_type = 'board' AND h.scope_id = b.id)
         OR (h.scope_type = 'workspace' AND h.scope_id = w.id)
         OR (h.scope_type = 'organization' AND h.scope_id = w.organization_id))
      WHERE b.id = p_board_id
    )
  """

  @delete_guard_body ~S"""

  DECLARE
    v_board_id bigint;
  BEGIN
    IF TG_TABLE_NAME = 'workspaces' THEN
      -- Under session_replication_role = replica the boards foreign key no
      -- longer stops this delete, and a board left without its workspace is
      -- one board_legal_hold_active can no longer find.
      -- A workspace with no held board holds nothing to keep.
      IF EXISTS (SELECT 1 FROM public.boards b
                  WHERE b.workspace_id = OLD.id
                    AND public.board_legal_hold_active(b.id)) THEN
        RAISE EXCEPTION USING
          ERRCODE = 'KLH01',
          MESSAGE = 'legal hold: a row in workspaces is held for a legal matter and can''t be deleted';
      END IF;
      RETURN OLD;
    ELSIF TG_TABLE_NAME = 'boards' THEN
      v_board_id := OLD.id;
    ELSIF TG_TABLE_NAME = 'columns' THEN
      IF NOT EXISTS (SELECT 1 FROM public.tasks t WHERE t.column_id = OLD.id) THEN
        RETURN OLD;
      END IF;
      v_board_id := OLD.board_id;
    ELSIF TG_TABLE_NAME = 'labels' THEN
      IF NOT EXISTS (SELECT 1 FROM public.task_labels tl WHERE tl.label_id = OLD.id) THEN
        RETURN OLD;
      END IF;
      v_board_id := OLD.board_id;
    ELSIF TG_TABLE_NAME = 'tasks' THEN
      SELECT c.board_id INTO v_board_id FROM public.columns c WHERE c.id = OLD.column_id;
    ELSE
      SELECT c.board_id INTO v_board_id
        FROM public.tasks t
        JOIN public.columns c ON c.id = t.column_id
       WHERE t.id = OLD.task_id;
    END IF;

    IF v_board_id IS NOT NULL AND public.board_legal_hold_active(v_board_id) THEN
      RAISE EXCEPTION USING
        ERRCODE = 'KLH01',
        MESSAGE = 'legal hold: a row in ' || TG_TABLE_NAME ||
                  ' is held for a legal matter and can''t be deleted';
    END IF;

    RETURN OLD;
  END;
  """

  @move_guard_body ~S"""

  DECLARE
    v_held boolean := false;
    v_moved boolean := false;
    v_old_board_id bigint;
    v_new_board_id bigint;
  BEGIN
    IF TG_TABLE_NAME = 'workspaces' THEN
      IF NEW.organization_id IS DISTINCT FROM OLD.organization_id
         OR NEW.id IS DISTINCT FROM OLD.id THEN
        v_held := EXISTS (
          SELECT 1 FROM public.legal_holds h
           WHERE h.released_at IS NULL
             AND h.organization_id = OLD.organization_id
             AND ((h.scope_type = 'workspace' AND h.scope_id = OLD.id)
               OR (h.scope_type = 'organization' AND h.scope_id = OLD.organization_id)
               OR (h.scope_type = 'board' AND h.scope_id IN
                     (SELECT b.id FROM public.boards b WHERE b.workspace_id = OLD.id))));
      END IF;
    ELSIF TG_TABLE_NAME = 'boards' THEN
      IF NEW.workspace_id IS DISTINCT FROM OLD.workspace_id OR NEW.id IS DISTINCT FROM OLD.id THEN
        v_held := public.board_legal_hold_active(OLD.id);
      END IF;
    ELSIF TG_TABLE_NAME = 'columns' THEN
      IF NEW.board_id IS DISTINCT FROM OLD.board_id
         OR (NEW.id IS DISTINCT FROM OLD.id
             AND EXISTS (SELECT 1 FROM public.tasks t WHERE t.column_id = OLD.id)) THEN
        v_held := public.board_legal_hold_active(OLD.board_id);
      END IF;
    ELSIF TG_TABLE_NAME = 'labels' THEN
      IF NEW.board_id IS DISTINCT FROM OLD.board_id
         AND EXISTS (SELECT 1 FROM public.task_labels tl WHERE tl.label_id = OLD.id) THEN
        v_held := public.board_legal_hold_active(OLD.board_id);
      END IF;
    ELSIF TG_TABLE_NAME = 'tasks' THEN
      IF NEW.id IS DISTINCT FROM OLD.id THEN
        SELECT c.board_id INTO v_old_board_id FROM public.columns c WHERE c.id = OLD.column_id;
        IF v_old_board_id IS NOT NULL THEN
          v_held := public.board_legal_hold_active(v_old_board_id);
        END IF;
      ELSIF NEW.column_id IS DISTINCT FROM OLD.column_id THEN
        SELECT c.board_id INTO v_old_board_id FROM public.columns c WHERE c.id = OLD.column_id;
        SELECT c.board_id INTO v_new_board_id FROM public.columns c WHERE c.id = NEW.column_id;
        IF v_old_board_id IS DISTINCT FROM v_new_board_id AND v_old_board_id IS NOT NULL THEN
          v_held := public.board_legal_hold_active(v_old_board_id);
        END IF;
      END IF;
    ELSE
      IF TG_TABLE_NAME = 'task_labels' THEN
        v_moved := NEW.task_id IS DISTINCT FROM OLD.task_id
                   OR NEW.label_id IS DISTINCT FROM OLD.label_id;
      ELSE
        v_moved := NEW.task_id IS DISTINCT FROM OLD.task_id;
      END IF;

      IF v_moved THEN
        SELECT c.board_id INTO v_old_board_id
          FROM public.tasks t
          JOIN public.columns c ON c.id = t.column_id
         WHERE t.id = OLD.task_id;
        IF v_old_board_id IS NOT NULL THEN
          v_held := public.board_legal_hold_active(v_old_board_id);
        END IF;
      END IF;
    END IF;

    IF v_held THEN
      RAISE EXCEPTION USING
        ERRCODE = 'KLH01',
        MESSAGE = 'legal hold: a held row in ' || TG_TABLE_NAME ||
                  ' can''t be moved out of its legal hold';
    END IF;

    RETURN NEW;
  END;
  """

  @truncate_guard_body ~S"""

  BEGIN
    IF EXISTS (SELECT 1 FROM public.legal_holds h WHERE h.released_at IS NULL) THEN
      RAISE EXCEPTION USING
        ERRCODE = 'KLH01',
        MESSAGE = 'legal hold: ' || TG_TABLE_NAME ||
                  ' can''t be truncated while a legal hold is active';
    END IF;

    RETURN NULL;
  END;
  """

  @functions [
    %{
      signature: "public.board_legal_hold_active(bigint)",
      create:
        "public.board_legal_hold_active(p_board_id bigint) RETURNS boolean LANGUAGE sql STABLE",
      body: @board_active_body
    },
    %{
      signature: "public.legal_hold_delete_guard()",
      create: "public.legal_hold_delete_guard() RETURNS trigger LANGUAGE plpgsql",
      body: @delete_guard_body
    },
    %{
      signature: "public.legal_hold_move_guard()",
      create: "public.legal_hold_move_guard() RETURNS trigger LANGUAGE plpgsql",
      body: @move_guard_body
    },
    %{
      signature: "public.legal_hold_truncate_guard()",
      create: "public.legal_hold_truncate_guard() RETURNS trigger LANGUAGE plpgsql",
      body: @truncate_guard_body
    }
  ]

  # The child guards find a row's board through its live parent rows, so a
  # parent deleted or re-keyed while the foreign keys are off
  # (session_replication_role = replica) would hide the hold from them.
  # Workspaces get a delete guard, and workspaces, columns and tasks refuse an
  # id rewrite, for that reason.
  @delete_tables ~w(workspaces boards columns tasks task_comments task_attachments task_history labels)
  @move_columns [
    {"workspaces", "id, organization_id"},
    # A board-scoped hold names the board by id, so rewriting the id would
    # carry an otherwise empty held board out of its hold.
    {"boards", "id, workspace_id"},
    {"columns", "id, board_id"},
    {"labels", "board_id"},
    {"tasks", "id, column_id"},
    {"task_comments", "task_id"},
    {"task_attachments", "task_id"},
    {"task_history", "task_id"},
    # Repointing a held task's label would let the label be deleted, and
    # would skip the revision a task_labels delete records.
    {"task_labels", "task_id, label_id"}
  ]
  @truncate_tables ~w(boards columns tasks task_comments task_attachments task_history labels task_labels)

  @triggers Enum.map(
              @delete_tables,
              &%{
                table: &1,
                name: "#{&1}_legal_hold_delete",
                function: "public.legal_hold_delete_guard()",
                tgtype: @before_delete_row,
                column: nil
              }
            ) ++
              Enum.map(
                @move_columns,
                fn {table, column} ->
                  %{
                    table: table,
                    name: "#{table}_legal_hold_move",
                    function: "public.legal_hold_move_guard()",
                    tgtype: @before_update_row,
                    column: column
                  }
                end
              ) ++
              Enum.map(
                @truncate_tables,
                &%{
                  table: &1,
                  name: "#{&1}_legal_hold_truncate",
                  function: "public.legal_hold_truncate_guard()",
                  tgtype: @before_truncate_statement,
                  column: nil
                }
              )

  @typedoc "A way the live guards differ from what is expected."
  @type reason :: Status.reason()

  @doc "The search path every guard function pins."
  @spec pinned_search_path() :: String.t()
  def pinned_search_path, do: @pinned_search_path

  @doc "See `Kanban.LegalHolds.Guards.Status.check/1`."
  @spec status(runner()) :: :intact | {:degraded, [reason()]}
  defdelegate status(runner), to: Status, as: :check

  @doc "See `Kanban.LegalHolds.Guards.Status.paused_organization_ids/1`."
  @spec paused_organization_ids(runner()) :: [pos_integer()]
  defdelegate paused_organization_ids(runner), to: Status

  @doc "The SQLSTATE a held row raises."
  @spec refusal_code() :: String.t()
  def refusal_code, do: @refusal_code

  @doc "The expected functions: their signature, header and body."
  @spec functions() :: [%{signature: String.t(), create: String.t(), body: String.t()}]
  def functions, do: @functions

  @doc "The expected triggers, one map per trigger."
  @spec triggers() :: [
          %{
            table: String.t(),
            name: String.t(),
            function: String.t(),
            tgtype: pos_integer(),
            column: String.t() | nil
          }
        ]
  def triggers, do: @triggers

  @doc """
  The statements the migration's up step runs, in order: the functions, the
  triggers, then `ENABLE ALWAYS` for each trigger so it also fires under
  `session_replication_role = replica`.
  """
  @spec up_statements() :: [String.t()]
  def up_statements do
    Enum.map(@functions, &create_function/1) ++
      Enum.map(@triggers, &create_trigger/1) ++
      Enum.map(@triggers, &"ALTER TABLE public.#{&1.table} ENABLE ALWAYS TRIGGER #{&1.name}")
  end

  @doc """
  The statements a later migration runs to bring an installed database to the
  current text: every function replaced in place, then every trigger dropped
  and created again, then `ENABLE ALWAYS` for each. Running them on a
  database that already has the current text changes nothing.
  """
  @spec reinstall_statements() :: [String.t()]
  def reinstall_statements do
    Enum.map(
      @functions,
      &String.replace_prefix(create_function(&1), "CREATE ", "CREATE OR REPLACE ")
    ) ++
      Enum.map(@triggers, &"DROP TRIGGER IF EXISTS #{&1.name} ON public.#{&1.table}") ++
      Enum.map(@triggers, &create_trigger/1) ++
      Enum.map(@triggers, &"ALTER TABLE public.#{&1.table} ENABLE ALWAYS TRIGGER #{&1.name}")
  end

  @doc "The statements the migration's down step runs: every trigger, then every function."
  @spec down_statements() :: [String.t()]
  def down_statements do
    Enum.map(@triggers, &"DROP TRIGGER IF EXISTS #{&1.name} ON public.#{&1.table}") ++
      (@functions |> Enum.reverse() |> Enum.map(&"DROP FUNCTION IF EXISTS #{&1.signature}"))
  end

  defp create_function(%{create: create, body: body}) do
    "CREATE FUNCTION #{create} SET search_path = #{@pinned_search_path} AS " <>
      @delimiter <> body <> @delimiter
  end

  defp create_trigger(%{tgtype: @before_delete_row} = t),
    do: "CREATE TRIGGER #{t.name} BEFORE DELETE ON public.#{t.table} " <> row_clause(t)

  defp create_trigger(%{tgtype: @before_update_row} = t),
    do:
      "CREATE TRIGGER #{t.name} BEFORE UPDATE OF #{t.column} ON public.#{t.table} " <>
        row_clause(t)

  defp create_trigger(%{tgtype: @before_truncate_statement} = t),
    do:
      "CREATE TRIGGER #{t.name} BEFORE TRUNCATE ON public.#{t.table} " <>
        "FOR EACH STATEMENT EXECUTE FUNCTION #{t.function}"

  defp row_clause(t), do: "FOR EACH ROW EXECUTE FUNCTION #{t.function}"
end
