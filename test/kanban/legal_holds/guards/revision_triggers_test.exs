defmodule Kanban.LegalHolds.Guards.RevisionTriggersTest do
  use ExUnit.Case, async: true

  alias Kanban.LegalHolds.Guards
  alias Kanban.LegalHolds.Guards.RevisionTriggers

  describe "functions/0" do
    test "every body is ASCII, holds no delimiter, and is created pinned exactly as the status hashes it" do
      statements = RevisionTriggers.up_statements()

      for %{body: body} <- RevisionTriggers.functions() do
        assert body == for(<<c <- body>>, c < 128, into: "", do: <<c>>)
        refute body =~ "$klh$"
        assert Enum.any?(statements, &String.contains?(&1, "$klh$" <> body <> "$klh$"))
      end

      functions = Enum.filter(statements, &String.starts_with?(&1, "CREATE FUNCTION"))
      assert length(functions) == length(RevisionTriggers.functions())

      assert Enum.all?(
               functions,
               &(&1 =~ "SET search_path = #{Guards.pinned_search_path()} AS")
             )
    end

    test "every RAISE uses KLH01, and the actor is read through nullif before the cast" do
      for %{body: body} <- RevisionTriggers.functions(), body =~ "RAISE" do
        assert body =~ "ERRCODE = '#{Guards.refusal_code()}'"
      end

      %{body: keep} =
        Enum.find(RevisionTriggers.functions(), &(&1.signature =~ "legal_hold_keep_revision"))

      assert keep =~
               "nullif(pg_catalog.current_setting('kanban.current_user_id', true), '')::bigint"
    end
  end

  describe "triggers/0" do
    test "names each revision and guard trigger with its timing" do
      tgtypes = Map.new(RevisionTriggers.triggers(), &{&1.name, {&1.table, &1.tgtype}})

      for table <- ~w(tasks task_comments task_history task_attachments labels) do
        assert tgtypes["#{table}_hold_revision"] == {table, 17}
      end

      assert tgtypes["task_labels_hold_revision"] == {"task_labels", 11}
      assert tgtypes["legal_hold_revisions_guard_update"] == {"legal_hold_revisions", 19}
      assert tgtypes["legal_hold_revisions_guard_delete"] == {"legal_hold_revisions", 11}
      assert tgtypes["legal_hold_revisions_guard_truncate"] == {"legal_hold_revisions", 34}
      assert map_size(tgtypes) == 9
    end

    test "no trigger name contains _legal_hold_, so the earlier guards' round trip ignores them" do
      for %{name: name} <- RevisionTriggers.triggers() do
        refute name =~ "_legal_hold_"
      end
    end
  end

  describe "reinstall_statements/0" do
    test "replaces every function in place, drops each trigger before creating it, and enables each one always" do
      statements = RevisionTriggers.reinstall_statements()
      functions = Enum.filter(statements, &String.starts_with?(&1, "CREATE OR REPLACE FUNCTION"))

      assert length(functions) == length(RevisionTriggers.functions())
      refute Enum.any?(statements, &String.starts_with?(&1, "CREATE FUNCTION"))

      for %{body: body} <- RevisionTriggers.functions() do
        assert Enum.any?(functions, &String.contains?(&1, "$klh$" <> body <> "$klh$"))
      end

      for trigger <- RevisionTriggers.triggers() do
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
    test "up creates every trigger with its timing and enables each one always" do
      statements = RevisionTriggers.up_statements()
      triggers = RevisionTriggers.triggers()

      assert Enum.count(statements, &String.starts_with?(&1, "CREATE TRIGGER")) ==
               length(triggers)

      assert ("CREATE TRIGGER tasks_hold_revision AFTER UPDATE ON public.tasks " <>
                "FOR EACH ROW EXECUTE FUNCTION public.legal_hold_keep_revision()") in statements

      assert ("CREATE TRIGGER task_labels_hold_revision BEFORE DELETE ON public.task_labels " <>
                "FOR EACH ROW EXECUTE FUNCTION public.legal_hold_keep_revision()") in statements

      assert ("CREATE TRIGGER legal_hold_revisions_guard_update BEFORE UPDATE ON " <>
                "public.legal_hold_revisions FOR EACH ROW EXECUTE FUNCTION " <>
                "public.legal_hold_revisions_guard()") in statements

      assert ("CREATE TRIGGER legal_hold_revisions_guard_truncate BEFORE TRUNCATE ON " <>
                "public.legal_hold_revisions FOR EACH STATEMENT EXECUTE FUNCTION " <>
                "public.legal_hold_revisions_guard()") in statements

      for trigger <- triggers do
        assert "ALTER TABLE public.#{trigger.table} ENABLE ALWAYS TRIGGER #{trigger.name}" in statements
      end
    end

    test "down drops every trigger, then every function" do
      down = RevisionTriggers.down_statements()

      for trigger <- RevisionTriggers.triggers() do
        assert "DROP TRIGGER IF EXISTS #{trigger.name} ON public.#{trigger.table}" in down
      end

      for function <- RevisionTriggers.functions() do
        assert "DROP FUNCTION IF EXISTS #{function.signature}" in down
      end

      assert length(down) ==
               length(RevisionTriggers.triggers()) + length(RevisionTriggers.functions())
    end
  end
end
