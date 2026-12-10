defmodule Kanban.LegalHolds.GuardsTest do
  use ExUnit.Case, async: true

  alias Kanban.LegalHolds.Guards
  alias Kanban.LegalHolds.Guards.RevisionTriggers

  @reasons [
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

  @clean List.duplicate(0, length(@reasons))

  defp runner(rows) do
    test = self()

    fn sql ->
      send(test, {:sql, sql})
      %{rows: rows}
    end
  end

  defp status_of(rows), do: rows |> runner() |> Guards.status()
  defp paused_of(rows), do: rows |> runner() |> Guards.paused_organization_ids()

  describe "pinned_search_path/0" do
    test "is the search path every guard function is created with" do
      assert Guards.pinned_search_path() == "pg_catalog, pg_temp"

      for statement <- Guards.up_statements(), statement =~ "CREATE FUNCTION" do
        assert statement =~ "SET search_path = #{Guards.pinned_search_path()} AS"
      end
    end
  end

  describe "status/1" do
    test "delegates to Guards.Status.check/1" do
      clean = runner([@clean])
      assert Guards.status(clean) == Kanban.LegalHolds.Guards.Status.check(clean)
    end

    test "status/1 builds its reasons from the catalog rows a runner returns" do
      assert status_of([@clean]) == :intact

      for {reason, index} <- Enum.with_index(@reasons) do
        row = List.replace_at(@clean, index, 2)
        assert status_of([row]) == {:degraded, [reason]}
      end

      assert status_of([List.duplicate(1, length(@reasons))]) == {:degraded, @reasons}
    end

    test "checks every expected trigger and function in one query" do
      status_of([@clean])
      assert_received {:sql, sql}
      refute_received {:sql, _}

      for trigger <- Guards.triggers(), do: assert(sql =~ "'#{trigger.name}'")
      for function <- Guards.functions(), do: assert(sql =~ "'#{function.signature}'")

      for trigger <- RevisionTriggers.triggers(), do: assert(sql =~ "'#{trigger.name}'")

      for function <- RevisionTriggers.functions(),
          do: assert(sql =~ "'#{function.signature}'")

      assert sql =~ "tgenabled IN ('O', 'A')"
      assert sql =~ "tgenabled = 'A'"

      assert sql =~ "'workspaces_personal_immutable'"

      for name <- ~w(legal_holds_guard_rows legal_holds_guard_truncate
                     legal_hold_release_requests_guard_rows
                     legal_hold_release_requests_guard_truncate) do
        assert sql =~ "'#{name}'"
      end

      assert sql =~ "'public.legal_holds_guard()'"
      assert sql =~ "'public.legal_hold_release_requests_guard()'"
      assert sql =~ "relrowsecurity OR c.relforcerowsecurity"
      # Any other BEFORE ROW trigger for UPDATE (16) or DELETE (8), never a
      # foreign key's internal one.
      assert sql =~ "NOT t.tgisinternal"
      assert sql =~ "(t.tgtype::integer & 3) = 3"
      assert sql =~ "(t.tgtype::integer & 24) <> 0"
      assert sql =~ "pg_catalog.pg_rewrite r WHERE r.ev_class IN (SELECT rel FROM gt)"

      assert sql =~
               "WHERE i.inhparent IN (SELECT rel FROM gt) OR i.inhrelid IN (SELECT rel FROM gt)"

      assert sql =~ "t.tgenabled NOT IN ('O', 'A')"
      assert sql =~ "t.tgrelid IN (SELECT rel FROM gt) OR t.tgconstrrelid IN (SELECT rel FROM gt)"
      assert sql =~ "'public.legal_holds'"

      for object <-
            ~w(pg_trigger pg_proc pg_attribute pg_class pg_rewrite pg_inherits md5 to_regclass
                       to_regprocedure) do
        refute sql =~ ~r/(?<!pg_catalog\.)\b#{object}\b/,
               "#{object} must be qualified with pg_catalog"
      end

      assert sql =~ "search_path=pg_catalog, pg_temp"
    end
  end

  describe "paused_organization_ids/1" do
    test "returns the ids the runner returns, flattened" do
      assert paused_of([[3], [7]]) == [3, 7]
      assert paused_of([]) == []
      assert_received {:sql, sql}
      assert sql =~ "pauses_audit_retention"
      assert sql =~ "released_at IS NULL"
    end
  end

  describe "reinstall_statements/0" do
    test "replaces every function in place, drops each trigger before creating it, and enables each one always" do
      statements = Guards.reinstall_statements()
      functions = Enum.filter(statements, &String.starts_with?(&1, "CREATE OR REPLACE FUNCTION"))

      assert length(functions) == length(Guards.functions())
      refute Enum.any?(statements, &String.starts_with?(&1, "CREATE FUNCTION"))

      for %{body: body} <- Guards.functions() do
        assert Enum.any?(functions, &String.contains?(&1, "$klh$" <> body <> "$klh$"))
      end

      for trigger <- Guards.triggers() do
        drop = "DROP TRIGGER IF EXISTS #{trigger.name} ON public.#{trigger.table}"
        enable = "ALTER TABLE public.#{trigger.table} ENABLE ALWAYS TRIGGER #{trigger.name}"

        create =
          Enum.find_index(
            statements,
            &String.starts_with?(&1, "CREATE TRIGGER #{trigger.name} ")
          )

        assert Enum.find_index(statements, &(&1 == drop)) < create
        assert create < Enum.find_index(statements, &(&1 == enable))
      end
    end
  end

  describe "up_statements/0 and down_statements/0" do
    test "create every function pinned, every trigger, then enable each one always" do
      statements = Guards.up_statements()
      triggers = Guards.triggers()
      functions = Enum.filter(statements, &String.starts_with?(&1, "CREATE FUNCTION"))

      assert length(functions) == length(Guards.functions())
      assert Enum.all?(functions, &(&1 =~ "SET search_path = pg_catalog, pg_temp"))

      assert Enum.count(statements, &String.starts_with?(&1, "CREATE TRIGGER")) ==
               length(triggers)

      for trigger <- triggers do
        assert "ALTER TABLE public.#{trigger.table} ENABLE ALWAYS TRIGGER #{trigger.name}" in statements
      end
    end

    test "every function body is ASCII and holds the body exactly as the status hashes it" do
      for %{body: body} <- Guards.functions() do
        assert body == for(<<c <- body>>, c < 128, into: "", do: <<c>>)
        refute body =~ "$klh$"

        assert Enum.any?(
                 Guards.up_statements(),
                 &String.contains?(&1, "$klh$" <> body <> "$klh$")
               )
      end
    end

    test "guard every table the design names, but never a task_labels delete" do
      names = Enum.map(Guards.triggers(), & &1.name)

      for table <-
            ~w(workspaces boards columns tasks task_comments task_attachments task_history labels) do
        assert "#{table}_legal_hold_delete" in names
      end

      refute "task_labels_legal_hold_delete" in names

      for table <-
            ~w(workspaces boards columns labels tasks task_comments task_attachments task_history task_labels) do
        assert "#{table}_legal_hold_move" in names
      end

      for table <-
            ~w(boards columns tasks task_comments task_attachments task_history labels task_labels) do
        assert "#{table}_legal_hold_truncate" in names
      end
    end

    test "down drops every trigger and every function" do
      down = Guards.down_statements()

      for trigger <- Guards.triggers() do
        assert "DROP TRIGGER IF EXISTS #{trigger.name} ON public.#{trigger.table}" in down
      end

      for function <- Guards.functions() do
        assert "DROP FUNCTION IF EXISTS #{function.signature}" in down
      end
    end
  end

  test "refusal_code/0 is KLH01, the code every guard body raises" do
    assert Guards.refusal_code() == "KLH01"

    for %{body: body} <- Guards.functions(), body =~ "RAISE" do
      assert body =~ "ERRCODE = 'KLH01'"
    end
  end
end
