defmodule Kanban.LegalHolds.Guards.RevisionTriggers do
  @moduledoc """
  The database half of keeping earlier versions on a held board (design §6.5
  and §7.3), and the guard on the table that keeps them (§7.2).

  Revision triggers: `AFTER UPDATE` row triggers on `tasks`, `task_comments`,
  `task_history`, `task_attachments` and `labels`, and a `BEFORE DELETE` row
  trigger on `task_labels`, all running `legal_hold_keep_revision()`. When the
  row is on a board an active hold covers and a kept column changed, it writes
  one row to `legal_hold_revisions` holding only the changed kept columns'
  earlier values, the ids of the active holds covering the board
  (`board_legal_hold_ids(bigint)`), and the acting user read from the
  transaction-local setting `kanban.current_user_id` (`Kanban.LegalHolds.Actor`)
  through `nullif` with an empty string, so a pooled connection where an
  earlier transaction set it reads back `NULL` instead of aborting the edit.

  Kept columns: on `tasks`, every column except `position`, `column_id`, `status`, `updated_at`,
  `claimed_at`, `claim_expires_at`, `claimed_by_agent`, `last_signal_at`,
  `user_wait_kind`, `user_wait_started_at`, `assigned_to_id` and
  `completed_at`, which a move, a claim, an agent's signal or entering or
  leaving a Done column sets and the task history records (an exclude list, so
  a column added later is kept), with `assigned_to_id` kept only when it is
  cleared; on `task_comments`, `content` and
  `author_user_id`; on `task_history` and `task_attachments`, only
  `from_user_id`, `to_user_id` or `uploaded_by_id` being cleared; on `labels`,
  the name, when a task carries the label; on `task_labels`, the label's id
  and name when the link is removed. A row whose board can't be found (a
  cascade whose parents are gone) writes nothing.

  Guard: `legal_hold_revisions_guard()` refuses every update of a revision
  except one that only adds hold ids (`Kanban.LegalHolds.Revisions.keep_for_hold/2`
  adds a hold placed later on the revision's board), deleting one while any
  hold in its `hold_ids` is active or while an active hold covers its board,
  and truncating the table while any hold is active anywhere.

  This module is the one place their text lives. The migration
  `20261209120000_create_legal_hold_revisions` runs `up_statements/0` and
  `down_statements/0`, and `Kanban.LegalHolds.Guards.Status` checks the live
  catalog against `functions/0` and `triggers/0`. Because the migration calls
  this live code, nothing here may reference an object created by a later
  migration. No trigger name contains `_legal_hold_`, so the round trip of the
  earlier `20261209110000` guards can tell its own triggers apart.

  Every function pins its search path; a refusal raises SQLSTATE `KLH01` with
  a message naming the table only, never a hold id, matter name or reason.
  """

  alias Kanban.LegalHolds.Guards

  @delimiter "$klh$"

  # Postgres tgtype bits: ROW 1, BEFORE 2, DELETE 8, UPDATE 16, TRUNCATE 32.
  @after_update_row 17
  @before_delete_row 11
  @before_update_row 19
  @before_truncate_statement 34

  @board_hold_ids_body ~S"""

    SELECT pg_catalog.array_agg(h.id ORDER BY h.id)
    FROM public.boards b
    JOIN public.workspaces w ON w.id = b.workspace_id
    JOIN public.legal_holds h
      ON h.released_at IS NULL
     AND h.organization_id = w.organization_id
     AND ((h.scope_type = 'board' AND h.scope_id = b.id)
       OR (h.scope_type = 'workspace' AND h.scope_id = w.id)
       OR (h.scope_type = 'organization' AND h.scope_id = w.organization_id))
    WHERE b.id = p_board_id
  """

  @keep_revision_body ~S"""

  DECLARE
    v_board_id bigint;
    v_task_id bigint;
    v_entity text;
    v_hold_ids bigint[];
    v_new jsonb;
    v_before jsonb := '{}';
    v_excluded text[] := ARRAY['position', 'column_id', 'status', 'updated_at',
                               'claimed_at', 'claim_expires_at', 'claimed_by_agent',
                               'last_signal_at', 'user_wait_kind', 'user_wait_started_at',
                               'assigned_to_id', 'completed_at'];
  BEGIN
    IF TG_TABLE_NAME = 'tasks' THEN
      v_entity := 'task';
      v_task_id := OLD.id;
      SELECT c.board_id INTO v_board_id FROM public.columns c WHERE c.id = OLD.column_id;
    ELSIF TG_TABLE_NAME = 'labels' THEN
      v_entity := 'label';
      IF NEW.name IS DISTINCT FROM OLD.name
         AND EXISTS (SELECT 1 FROM public.task_labels tl WHERE tl.label_id = OLD.id) THEN
        v_board_id := OLD.board_id;
      END IF;
    ELSE
      v_entity := CASE TG_TABLE_NAME
                    WHEN 'task_comments' THEN 'comment'
                    WHEN 'task_history' THEN 'history'
                    WHEN 'task_attachments' THEN 'attachment'
                    ELSE 'task_label'
                  END;
      v_task_id := OLD.task_id;
      SELECT c.board_id INTO v_board_id
        FROM public.tasks t
        JOIN public.columns c ON c.id = t.column_id
       WHERE t.id = OLD.task_id;
    END IF;

    IF v_board_id IS NOT NULL THEN
      v_hold_ids := public.board_legal_hold_ids(v_board_id);
    END IF;

    IF v_hold_ids IS NOT NULL THEN
      IF TG_TABLE_NAME = 'tasks' THEN
        v_new := pg_catalog.to_jsonb(NEW) - v_excluded;
        SELECT coalesce(pg_catalog.jsonb_object_agg(o.key, o.value), '{}')
          INTO v_before
          FROM pg_catalog.jsonb_each(pg_catalog.to_jsonb(OLD) - v_excluded) o
         WHERE (v_new -> o.key) IS DISTINCT FROM o.value;
        IF OLD.assigned_to_id IS NOT NULL AND NEW.assigned_to_id IS NULL THEN
          v_before := v_before ||
            pg_catalog.jsonb_build_object('assigned_to_id', OLD.assigned_to_id);
        END IF;
      ELSIF TG_TABLE_NAME = 'task_comments' THEN
        IF NEW.content IS DISTINCT FROM OLD.content THEN
          v_before := v_before || pg_catalog.jsonb_build_object('content', OLD.content);
        END IF;
        IF NEW.author_user_id IS DISTINCT FROM OLD.author_user_id THEN
          v_before := v_before ||
            pg_catalog.jsonb_build_object('author_user_id', OLD.author_user_id);
        END IF;
      ELSIF TG_TABLE_NAME = 'task_history' THEN
        IF OLD.from_user_id IS NOT NULL AND NEW.from_user_id IS NULL THEN
          v_before := v_before ||
            pg_catalog.jsonb_build_object('from_user_id', OLD.from_user_id);
        END IF;
        IF OLD.to_user_id IS NOT NULL AND NEW.to_user_id IS NULL THEN
          v_before := v_before || pg_catalog.jsonb_build_object('to_user_id', OLD.to_user_id);
        END IF;
      ELSIF TG_TABLE_NAME = 'task_attachments' THEN
        IF OLD.uploaded_by_id IS NOT NULL AND NEW.uploaded_by_id IS NULL THEN
          v_before := v_before ||
            pg_catalog.jsonb_build_object('uploaded_by_id', OLD.uploaded_by_id);
        END IF;
      ELSIF TG_TABLE_NAME = 'labels' THEN
        v_before := pg_catalog.jsonb_build_object('name', OLD.name);
      ELSE
        v_before := pg_catalog.jsonb_build_object(
          'label_id', OLD.label_id,
          'name', (SELECT l.name FROM public.labels l WHERE l.id = OLD.label_id));
      END IF;
    END IF;

    IF v_before <> '{}' THEN
      INSERT INTO public.legal_hold_revisions
        (board_id, entity_type, entity_id, task_id, hold_ids, before, changed_by_id, inserted_at)
      VALUES
        (v_board_id, v_entity, OLD.id, v_task_id, v_hold_ids, v_before,
         nullif(pg_catalog.current_setting('kanban.current_user_id', true), '')::bigint,
         pg_catalog.timezone('UTC', pg_catalog.now()));
    END IF;

    IF TG_OP = 'DELETE' THEN
      RETURN OLD;
    END IF;

    RETURN NULL;
  END;
  """

  @revisions_guard_body ~S"""

  BEGIN
    IF TG_OP = 'UPDATE' THEN
      -- A hold placed later on the revision's board adds its id; nothing
      -- else about a revision can change, and no id can be taken away.
      IF (pg_catalog.to_jsonb(NEW) - 'hold_ids') = (pg_catalog.to_jsonb(OLD) - 'hold_ids')
         AND NEW.hold_ids @> OLD.hold_ids THEN
        RETURN NEW;
      END IF;

      RAISE EXCEPTION USING
        ERRCODE = 'KLH01',
        MESSAGE = 'legal hold: a row in legal_hold_revisions can''t be changed';
    ELSIF TG_OP = 'DELETE' THEN
      IF EXISTS (SELECT 1 FROM public.legal_holds h
                  WHERE h.id = ANY (OLD.hold_ids) AND h.released_at IS NULL)
         OR public.board_legal_hold_active(OLD.board_id) THEN
        RAISE EXCEPTION USING
          ERRCODE = 'KLH01',
          MESSAGE = 'legal hold: a row in legal_hold_revisions is kept for an active ' ||
                    'legal hold and can''t be deleted';
      END IF;

      RETURN OLD;
    ELSIF EXISTS (SELECT 1 FROM public.legal_holds h WHERE h.released_at IS NULL) THEN
      RAISE EXCEPTION USING
        ERRCODE = 'KLH01',
        MESSAGE = 'legal hold: legal_hold_revisions can''t be truncated while a legal ' ||
                  'hold is active';
    END IF;

    RETURN NULL;
  END;
  """

  @functions [
    %{
      signature: "public.board_legal_hold_ids(bigint)",
      create:
        "public.board_legal_hold_ids(p_board_id bigint) RETURNS bigint[] LANGUAGE sql STABLE",
      body: @board_hold_ids_body
    },
    %{
      signature: "public.legal_hold_keep_revision()",
      create: "public.legal_hold_keep_revision() RETURNS trigger LANGUAGE plpgsql",
      body: @keep_revision_body
    },
    %{
      signature: "public.legal_hold_revisions_guard()",
      create: "public.legal_hold_revisions_guard() RETURNS trigger LANGUAGE plpgsql",
      body: @revisions_guard_body
    }
  ]

  @revision_tables ~w(tasks task_comments task_history task_attachments labels)

  @triggers Enum.map(
              @revision_tables,
              &%{
                table: &1,
                name: "#{&1}_hold_revision",
                function: "public.legal_hold_keep_revision()",
                tgtype: @after_update_row,
                column: nil
              }
            ) ++
              [
                %{
                  table: "task_labels",
                  name: "task_labels_hold_revision",
                  function: "public.legal_hold_keep_revision()",
                  tgtype: @before_delete_row,
                  column: nil
                }
              ] ++
              Enum.map(
                [
                  {"update", @before_update_row},
                  {"delete", @before_delete_row},
                  {"truncate", @before_truncate_statement}
                ],
                fn {suffix, tgtype} ->
                  %{
                    table: "legal_hold_revisions",
                    name: "legal_hold_revisions_guard_#{suffix}",
                    function: "public.legal_hold_revisions_guard()",
                    tgtype: tgtype,
                    column: nil
                  }
                end
              )

  @doc "The expected functions: their signature, header and body."
  @spec functions() :: [%{signature: String.t(), create: String.t(), body: String.t()}]
  def functions, do: @functions

  @doc "The expected triggers, one map per trigger, in the shape `Kanban.LegalHolds.Guards.triggers/0` uses."
  @spec triggers() :: [
          %{
            table: String.t(),
            name: String.t(),
            function: String.t(),
            tgtype: pos_integer(),
            column: nil
          }
        ]
  def triggers, do: @triggers

  @doc """
  The statements the migration's up step runs after creating the table, in
  order: the functions, the triggers, then `ENABLE ALWAYS` for each trigger so
  it also fires under `session_replication_role = replica`.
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
    "CREATE FUNCTION #{create} SET search_path = #{Guards.pinned_search_path()} AS " <>
      @delimiter <> body <> @delimiter
  end

  defp create_trigger(%{tgtype: @after_update_row} = t),
    do: "CREATE TRIGGER #{t.name} AFTER UPDATE ON public.#{t.table} " <> row_clause(t)

  defp create_trigger(%{tgtype: @before_delete_row} = t),
    do: "CREATE TRIGGER #{t.name} BEFORE DELETE ON public.#{t.table} " <> row_clause(t)

  defp create_trigger(%{tgtype: @before_update_row} = t),
    do: "CREATE TRIGGER #{t.name} BEFORE UPDATE ON public.#{t.table} " <> row_clause(t)

  defp create_trigger(%{tgtype: @before_truncate_statement} = t),
    do:
      "CREATE TRIGGER #{t.name} BEFORE TRUNCATE ON public.#{t.table} " <>
        "FOR EACH STATEMENT EXECUTE FUNCTION #{t.function}"

  defp row_clause(t), do: "FOR EACH ROW EXECUTE FUNCTION #{t.function}"
end
