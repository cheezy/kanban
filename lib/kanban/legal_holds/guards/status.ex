defmodule Kanban.LegalHolds.Guards.Status do
  @moduledoc """
  Checks the live catalog against the legal-hold guards that
  `Kanban.LegalHolds.Guards` defines, the revision triggers and the guard on
  `legal_hold_revisions` that `Kanban.LegalHolds.Guards.RevisionTriggers`
  defines, and the guards on `legal_holds` and `legal_hold_release_requests`
  they depend on, in one query.

  `Kanban.LegalHolds.Guards.status/1` delegates here, and
  `Kanban.Release.legal_hold_status/0` runs it after every deploy. It returns
  ids and reason atoms only, and logs nothing.
  """

  alias Kanban.LegalHolds.Guards
  alias Kanban.LegalHolds.Guards.RevisionTriggers

  @type reason ::
          :guard_trigger_missing
          | :guard_trigger_disabled
          | :guard_trigger_not_always
          | :guard_trigger_changed
          | :guard_function_missing
          | :guard_function_body_changed
          | :guard_function_search_path_not_pinned
          | :guard_unexpected_trigger
          | :guard_row_security_enabled
          | :guard_schema_changed

  # The reason each count in the status query's single row reports, in column
  # order.
  @status_reasons [
    :guard_trigger_missing,
    :guard_trigger_disabled,
    :guard_trigger_not_always,
    :guard_trigger_changed,
    :guard_function_missing,
    :guard_function_body_changed,
    :guard_function_search_path_not_pinned,
    :guard_unexpected_trigger,
    :guard_row_security_enabled,
    :guard_schema_changed
  ]

  # Postgres tgtype bits: ROW 1, BEFORE 2, INSERT 4, DELETE 8, UPDATE 16,
  # TRUNCATE 32.
  @before_row 3
  @insert 4
  @update_or_delete 24
  @before_truncate_statement 34
  @before_insert_update_delete_row 31

  # A BEFORE ROW UPDATE trigger can rewrite NEW, and Postgres decides whether
  # an UPDATE OF guard fires from the statement's SET list alone, so another
  # such trigger on a guarded table could move a held row past the move guard.
  # A BEFORE ROW DELETE trigger whose name sorts before a delete guard's fires
  # ahead of it; nothing Kanban creates does, so one is reported too. Either
  # kind is reported whether or not it is enabled: enabling it is one
  # statement.
  # Those that existed before the guards are listed with the md5 of their
  # function body; any other one is reported. The function name is the
  # signature of the function the trigger must call.
  @known_update_triggers [
    %{
      table: "workspaces",
      name: "workspaces_personal_immutable",
      function: "public.workspaces_personal_immutable()",
      body_md5: "a5902cb3973e81134ec447d7092c9a82"
    }
  ]

  # Migration 20261209100000_create_legal_holds creates these guards, which keep
  # a hold from being deleted or released outside the release flow. Every guard
  # in Kanban.LegalHolds.Guards decides from legal_holds, so check/1 checks them too, though this
  # module neither creates nor drops them. A body is pinned by the md5 of its
  # source as that migration creates it.
  @hold_table_triggers for table <- ~w(legal_holds legal_hold_release_requests),
                           {suffix, tgtype} <- [
                             {"rows", @before_insert_update_delete_row},
                             {"truncate", @before_truncate_statement}
                           ],
                           do: %{
                             table: table,
                             name: "#{table}_guard_#{suffix}",
                             function: "public.#{table}_guard()",
                             tgtype: tgtype,
                             column: nil
                           }

  # The guards find rows by column name, so renaming a column and adding a
  # look-alike under its name would point them at the wrong data. Each parent
  # link must still be the single column of a foreign key to its parent table
  # (a re-added column carries no foreign key), and each legal_holds column the
  # guards read must keep its position, type and absence of a default (a
  # re-added column gets a new position; a default released_at would release
  # every hold).
  # The last element is the key's ON DELETE action (pg_constraint.confdeltype):
  # r RESTRICT, c CASCADE. Every key keeps ON UPDATE NO ACTION (a), so
  # rewriting a parent id can't carry its children out of a hold. The guard on a board finds its hold through the
  # board's workspace, so a workspace delete must stay refused rather than
  # cascade into a board whose workspace the guard can no longer see.
  @schema_foreign_keys [
    {"workspaces", "organization_id", "organizations", "r"},
    {"boards", "workspace_id", "workspaces", "r"},
    {"columns", "board_id", "boards", "c"},
    {"labels", "board_id", "boards", "c"},
    {"tasks", "column_id", "columns", "c"},
    {"task_comments", "task_id", "tasks", "c"},
    {"task_attachments", "task_id", "tasks", "c"},
    {"task_history", "task_id", "tasks", "c"},
    {"task_labels", "task_id", "tasks", "c"},
    {"task_labels", "label_id", "labels", "c"},
    {"legal_holds", "organization_id", "organizations", "r"}
  ]

  @schema_hold_columns [
    {"organization_id", 2, "bigint"},
    {"scope_type", 5, "character varying(255)"},
    {"scope_id", 6, "bigint"},
    {"released_at", 10, "timestamp(0) without time zone"}
  ]

  @hold_table_functions [
    %{signature: "public.legal_holds_guard()", body_md5: "2bb7a1152414e73473feeadb036ad447"},
    %{
      signature: "public.legal_hold_release_requests_guard()",
      body_md5: "150a70eec219bfcc8802b9d3a96310fa"
    }
  ]

  @doc """
  Checks the live catalog through `runner` with one query.

  Returns `:intact`, or `{:degraded, reasons}` naming every way the guards
  differ from what `Kanban.LegalHolds.Guards` and
  `Kanban.LegalHolds.Guards.RevisionTriggers` expect: a trigger missing, disabled or set to
  replica (only `tgenabled` origin `O` and always `A` count as live), enabled
  but no longer `ALWAYS` (an `O` trigger does not fire under
  `session_replication_role = replica`), changed (another function, timing,
  condition or `UPDATE OF` column), or a function missing, with another body,
  or without its pinned search path. It also reports any other BEFORE ROW
  UPDATE or DELETE trigger on a guarded table, enabled or not (one could
  rewrite a parent column after an `UPDATE OF` guard has decided not to fire,
  or run before a delete guard) unless it is a known earlier trigger whose
  function body is unchanged, and row level security enabled or forced on a
  guarded table, `legal_holds` or `users`, which the hold tables' guards read
  (a policy could hide an active hold, or the user who placed it, from the
  guards). On `legal_holds`, `legal_hold_release_requests` and
  `legal_hold_revisions` a BEFORE ROW INSERT trigger is reported as well (one
  could store a hold as released, or drop or rewrite a revision). A policy on
  a table with row level security neither enabled nor forced has no effect
  and is not reported.

  The same checks cover the guards on `legal_holds` and
  `legal_hold_release_requests` that migration 20261209100000 creates: every
  guard here decides from `legal_holds`, so a hold deleted or released past
  those guards would let held rows go with no guard refusing. Last, it reports
  a changed schema under the guards: a parent link that is no longer the
  column of its foreign key or whose key has another delete action, or a `legal_holds` column the guards read that
  has moved, changed type or gained a default, or a guarded table that has
  gained a rewrite rule (one can drop or divert a statement before any trigger
  fires) or an inheritance child or partition (its rows are reached through
  the parent without the parent's row triggers), that has been attached as a
  partition itself (it takes its parent's row triggers, which are also
  reported as `:guard_unexpected_trigger` when one is a row-rewriting one), or
  whose foreign keys have an internal trigger disabled (the key is no longer
  enforced).

  Every catalog object and function the query names is qualified with
  `pg_catalog`, so a role that puts its own schema first on the search path
  cannot answer it with look-alike views or functions. Its operators (`=`,
  `&`, `<>`, `+`) are not qualified, and a look-alike operator in any schema
  on the search path could turn a count to zero, so the caller must pin the
  search path to `pg_catalog, pg_temp` first, as
  `Kanban.Release.legal_hold_status/0` does.
  """
  @spec check(Guards.runner()) :: :intact | {:degraded, [reason()]}
  def check(runner) do
    [counts] = runner.(status_sql()).rows

    @status_reasons
    |> Enum.zip(counts)
    |> Enum.map(fn {reason, count} -> {count > 0, reason} end)
    |> collect()
    |> case do
      [] -> :intact
      reasons -> {:degraded, reasons}
    end
  end

  @doc """
  The ids of the Organizations whose active hold pauses audit retention, in
  ascending order. Ids only: never a matter name or reason.
  """
  @spec paused_organization_ids(Guards.runner()) :: [pos_integer()]
  def paused_organization_ids(runner) do
    runner.("""
    SELECT DISTINCT h.organization_id
      FROM public.legal_holds h
     WHERE h.released_at IS NULL
       AND h.scope_type = 'organization'
       AND h.pauses_audit_retention
     ORDER BY 1
    """).rows
    |> List.flatten()
  end

  defp collect(checks), do: for({true, reason} <- checks, do: reason)

  # The query is built from four parts, joined in order: the expected
  # triggers, the other triggers and row security on the guarded tables, the
  # schema the guards read, and the functions with the final counts.
  defp status_sql,
    do: Enum.join([trigger_ctes(), other_trigger_ctes(), schema_ctes(), function_ctes()])

  defp trigger_ctes do
    expected_triggers =
      values(
        Guards.triggers() ++ RevisionTriggers.triggers() ++ @hold_table_triggers,
        &trigger_row/1
      )

    """
    WITH et(tbl, name, fn, tgtype, col) AS (VALUES #{expected_triggers}),
    ft AS (
      SELECT t.oid IS NOT NULL AS present,
             t.tgenabled IN ('O', 'A') AS live,
             t.tgenabled = 'A' AS always,
             (t.tgfoid = pg_catalog.to_regprocedure(e.fn)
              AND t.tgtype = e.tgtype
              AND t.tgqual IS NULL
              -- int2vector prints as space-separated attnums, '' when empty;
              -- its int2[] cast keeps lower bound 0, which = would compare.
              -- An UPDATE OF list is stored in attnum order.
              AND t.tgattr::text = coalesce(
                    (SELECT pg_catalog.string_agg(a.attnum::text, ' ' ORDER BY a.attnum)
                       FROM pg_catalog.pg_attribute a
                      WHERE a.attrelid = t.tgrelid
                        AND a.attname = ANY (pg_catalog.string_to_array(e.col, ', '))),
                    '')) AS as_expected
        FROM et e
        LEFT JOIN pg_catalog.pg_trigger t
               ON t.tgrelid = pg_catalog.to_regclass(e.tbl) AND t.tgname = e.name
    ),
    """
  end

  defp other_trigger_ctes do
    known_triggers = values(@known_update_triggers, &known_trigger_row/1)

    """
    kt(tbl, name, fn, body_md5) AS (VALUES #{known_triggers}),
    gt(rel) AS (SELECT DISTINCT pg_catalog.to_regclass(e.tbl) FROM et e),
    ut AS (
      SELECT t.oid
        FROM pg_catalog.pg_trigger t
        JOIN gt ON t.tgrelid = gt.rel
       -- A trigger a partition takes from its parent is marked internal
             -- before PostgreSQL 15 and not from 15 on; tgparentid names it on both.
       WHERE (NOT t.tgisinternal OR t.tgparentid <> 0)
         AND (t.tgtype::integer & #{@before_row}) = #{@before_row}
         AND ((t.tgtype::integer & #{@update_or_delete}) <> 0
              -- A BEFORE INSERT trigger on a hold table could store every new
              -- hold as released or covering nothing, and one on
              -- legal_hold_revisions could drop or rewrite every revision.
              OR ((t.tgtype::integer & #{@insert}) <> 0
                  AND t.tgrelid IN (pg_catalog.to_regclass('public.legal_holds'),
                                    pg_catalog.to_regclass('public.legal_hold_release_requests'),
                                    pg_catalog.to_regclass('public.legal_hold_revisions'))))
         AND NOT EXISTS (SELECT 1 FROM et e
                          WHERE e.name = t.tgname
                            AND pg_catalog.to_regclass(e.tbl) = t.tgrelid)
         AND NOT EXISTS (SELECT 1 FROM kt k
                           JOIN pg_catalog.pg_proc p ON p.oid = t.tgfoid
                          WHERE k.name = t.tgname
                            AND pg_catalog.to_regclass(k.tbl) = t.tgrelid
                            AND t.tgfoid = pg_catalog.to_regprocedure(k.fn)
                            AND pg_catalog.md5(p.prosrc) = k.body_md5)
    ),
    rt AS (
      SELECT c.oid
        FROM pg_catalog.pg_class c
       -- The guards on the hold tables also read users, which has no
       -- guard of its own.
       WHERE (c.oid IN (SELECT rel FROM gt) OR c.oid = pg_catalog.to_regclass('public.users'))
         AND (c.relrowsecurity OR c.relforcerowsecurity)
    ),
    """
  end

  defp schema_ctes do
    schema_foreign_keys = values(@schema_foreign_keys, &foreign_key_row/1)
    schema_hold_columns = values(@schema_hold_columns, &hold_column_row/1)

    """
    sk(tbl, col, parent, on_delete) AS (VALUES #{schema_foreign_keys}),
    sc(col, attnum, typ) AS (VALUES #{schema_hold_columns}),
    -- Every foreign key whose columns include a pinned column. There must be
    -- exactly one, of that column alone, to the pinned parent with the pinned
    -- actions: a second key could cascade where the pinned one restricts.
    fk AS (
      SELECT k.tbl, k.col,
             (pg_catalog.cardinality(c.conkey) = 1
              AND c.confrelid = pg_catalog.to_regclass(k.parent)
              AND c.confdeltype = k.on_delete::"char"
              AND c.confupdtype = 'a') AS as_expected
        FROM sk k
        JOIN pg_catalog.pg_attribute a
          ON a.attrelid = pg_catalog.to_regclass(k.tbl) AND a.attname = k.col
        JOIN pg_catalog.pg_constraint c
          ON c.contype = 'f' AND c.conrelid = a.attrelid AND a.attnum = ANY (c.conkey)
    ),
    bad_fk AS (
      SELECT 1
        FROM sk k
       WHERE (SELECT pg_catalog.count(*) FROM fk
               WHERE fk.tbl = k.tbl AND fk.col = k.col AND fk.as_expected) <> 1
          OR EXISTS (SELECT 1 FROM fk
                      WHERE fk.tbl = k.tbl AND fk.col = k.col AND NOT fk.as_expected)
    ),
    bad_col AS (
      SELECT 1
        FROM sc
       WHERE NOT EXISTS (
               SELECT 1
                 FROM pg_catalog.pg_attribute a
                WHERE a.attrelid = pg_catalog.to_regclass('public.legal_holds')
                  AND a.attnum = sc.attnum
                  AND a.attname = sc.col
                  AND NOT a.attisdropped
                  AND NOT a.atthasdef
                  AND pg_catalog.format_type(a.atttypid, a.atttypmod) = sc.typ)
    ),
    -- A rewrite rule on a guarded table can drop or divert a statement before
    -- any trigger fires, and a row stored in an inheritance child or a
    -- partition is reached through its parent without the parent's row
    -- triggers. A guarded table attached as a partition gets its new parent's
    -- row triggers, which ut also counts. A foreign key's internal
    -- triggers sit on both of its tables, and a disabled one stops enforcing a
    -- key the guards rely on. Kanban creates none of these.
    bad_rel AS (
      SELECT 1 FROM pg_catalog.pg_rewrite r WHERE r.ev_class IN (SELECT rel FROM gt)
      UNION ALL
      SELECT 1 FROM pg_catalog.pg_inherits i
       WHERE i.inhparent IN (SELECT rel FROM gt) OR i.inhrelid IN (SELECT rel FROM gt)
      UNION ALL
      SELECT 1 FROM pg_catalog.pg_trigger t
       WHERE t.tgisinternal
         AND t.tgenabled NOT IN ('O', 'A')
         AND (t.tgrelid IN (SELECT rel FROM gt) OR t.tgconstrrelid IN (SELECT rel FROM gt))
    ),
    """
  end

  defp function_ctes do
    expected_functions = values(expected_functions(), &function_row/1)

    """
    ef(sig, body_md5) AS (VALUES #{expected_functions}),
    ff AS (
      SELECT p.oid IS NOT NULL AS present,
             pg_catalog.md5(p.prosrc) = e.body_md5 AS body_ok,
             coalesce('search_path=#{Guards.pinned_search_path()}' = ANY (p.proconfig), false) AS pinned
        FROM ef e
        LEFT JOIN pg_catalog.pg_proc p ON p.oid = pg_catalog.to_regprocedure(e.sig)
    )
    SELECT (SELECT pg_catalog.count(*) FROM ft WHERE NOT present),
           (SELECT pg_catalog.count(*) FROM ft WHERE present AND NOT live),
           (SELECT pg_catalog.count(*) FROM ft WHERE present AND live AND NOT always),
           (SELECT pg_catalog.count(*) FROM ft WHERE present AND NOT as_expected),
           (SELECT pg_catalog.count(*) FROM ff WHERE NOT present),
           (SELECT pg_catalog.count(*) FROM ff WHERE present AND NOT body_ok),
           (SELECT pg_catalog.count(*) FROM ff WHERE present AND NOT pinned),
           (SELECT pg_catalog.count(*) FROM ut),
           (SELECT pg_catalog.count(*) FROM rt),
           (SELECT pg_catalog.count(*) FROM bad_fk) + (SELECT pg_catalog.count(*) FROM bad_col)
             + (SELECT pg_catalog.count(*) FROM bad_rel)
    """
  end

  defp values(items, row), do: Enum.map_join(items, ",\n", row)

  defp trigger_row(t) do
    column = if t.column, do: "'#{t.column}'", else: "NULL"
    "('public.#{t.table}', '#{t.name}', '#{t.function}', #{t.tgtype}, #{column}::text)"
  end

  defp known_trigger_row(t),
    do: "('public.#{t.table}', '#{t.name}', '#{t.function}', '#{t.body_md5}')"

  defp foreign_key_row({table, column, parent, on_delete}),
    do: "('public.#{table}', '#{column}', 'public.#{parent}', '#{on_delete}')"

  defp hold_column_row({column, attnum, type}),
    do: "('#{column}', #{attnum}::smallint, '#{type}')"

  defp function_row(f), do: "('#{f.signature}', '#{f.body_md5}')"

  defp expected_functions do
    (Guards.functions() ++ RevisionTriggers.functions())
    |> Enum.map(&%{signature: &1.signature, body_md5: md5(&1.body)})
    |> Kernel.++(@hold_table_functions)
  end

  defp md5(text), do: :md5 |> :crypto.hash(text) |> Base.encode16(case: :lower)
end
