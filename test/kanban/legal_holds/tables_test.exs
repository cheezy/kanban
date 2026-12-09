defmodule Kanban.LegalHolds.TablesTest do
  @moduledoc """
  Every guard, constraint and index on legal_holds and
  legal_hold_release_requests (W2874), exercised with direct statements so
  the database refuses them whatever code path sends them.

  Every row here lives in the sandbox transaction and is rolled back: hold
  and request rows can never be deleted, so a committed one would break every
  later run.
  """
  # async: false because the migration round trip drops and recreates both
  # tables, taking locks held until the sandbox rolls back.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures

  alias Kanban.LegalHolds.LegalHold
  alias Kanban.LegalHolds.ReleaseRequest

  @migration "priv/repo/migrations/20261209100000_create_legal_holds.exs"
  @version 20_261_209_100_000
  @module Kanban.Repo.Migrations.CreateLegalHolds

  @tables ~w(legal_holds legal_hold_release_requests)
  @functions ~w(legal_holds_guard legal_hold_release_requests_guard)

  # A migrate run earlier in this VM (as on a partitioned test database) may
  # already hold the module; requiring the file again would redefine it and
  # warn under --warnings-as-errors.
  setup_all do
    unless Code.ensure_loaded?(@module), do: Code.require_file(@migration)
    :ok
  end

  setup do
    user = user_fixture()
    organization = organization_fixture()
    hold = legal_hold_fixture(organization, user)
    %{user: user, organization: organization, hold: hold}
  end

  describe "legal_holds" do
    test "refuses deleting a hold row and truncating legal_holds", %{hold: hold} do
      assert refused("DELETE FROM legal_holds WHERE id = $1", [hold.id]) =~
               "a hold can't be deleted, only released"

      assert_raise Postgrex.Error, ~r/a hold can't be deleted/, fn -> Repo.delete(hold) end

      # Truncating legal_holds alone is refused by the foreign key from the
      # requests table; with the requests table named too, or with CASCADE,
      # legal_holds' own truncate guard fires first and refuses it.
      assert refused("TRUNCATE legal_holds, legal_hold_release_requests") =~
               "legal_holds rows are permanent: TRUNCATE is not permitted"

      assert refused("TRUNCATE legal_holds CASCADE") =~
               "legal_holds rows are permanent: TRUNCATE is not permitted"

      assert Repo.get!(LegalHold, hold.id)
    end

    test "refuses changing matter_name, scope_type, scope_id, pauses_audit_retention, organization_id or placed_at on a hold",
         %{hold: hold} do
      other_organization = organization_fixture()

      for set <- [
            "matter_name = 'Renamed matter'",
            "matter_name = matter_name",
            "scope_type = 'workspace'",
            "scope_id = scope_id + 1",
            "pauses_audit_retention = true",
            "organization_id = #{other_organization.id}",
            "placed_at = placed_at - interval '1 day'",
            # A reason rewrite may not carry another change with it
            "reason = '\\x00'::bytea, matter_name = 'Renamed matter'"
          ] do
        message = refused("UPDATE legal_holds SET #{set} WHERE id = $1", [hold.id])
        assert message =~ "a hold's columns are fixed once placed", set
        refute message =~ hold.matter_name
      end

      assert {:ok, %{rows: [[unchanged]]}} =
               Repo.query("SELECT to_jsonb(h) FROM legal_holds h WHERE id = $1", [hold.id])

      assert unchanged["matter_name"] == hold.matter_name
      assert unchanged["scope_type"] == "organization"
      assert unchanged["pauses_audit_retention"] == false
    end

    test "refuses inserting a hold that is already released", %{
      user: user,
      organization: organization
    } do
      assert refused(insert_hold_sql("released_at"), [
               organization.id,
               user.id,
               "organization",
               false
             ]) =~
               "a hold can't be inserted already released"

      assert {:ok, _} =
               attempt(insert_hold_sql(), [organization.id, user.id, "organization", true])
    end

    test "allows released_at to be set once, only while an open request is past its effective_at",
         %{user: user, hold: hold} do
      now = db_now()
      release = "UPDATE legal_holds SET released_at = $2 WHERE id = $1"

      # No request at all
      assert refused(release, [hold.id, now]) =~ "open release request is past its effective_at"

      # A request that is not due yet
      future = release_request_fixture(hold, user, now)
      assert refused(release, [hold.id, now]) =~ "open release request is past its effective_at"

      # A due request that was cancelled
      cancel!(future, user)
      cancelled_due = backdated_request!(hold, user, DateTime.add(now, -8, :day))
      cancel!(cancelled_due, user)
      assert refused(release, [hold.id, now]) =~ "open release request is past its effective_at"

      # A due request whose effective_at is exactly now
      due = backdated_request!(hold, user, DateTime.add(now, -7, :day))
      assert due.effective_at == now

      # A time before the request's effective_at, or later than now: refused
      for at <- [DateTime.add(now, -1, :second), DateTime.add(now, 6, :minute)] do
        assert refused(release, [hold.id, at]) =~ "between that effective_at and now"
      end

      # Set together with another column: refused
      assert refused("UPDATE legal_holds SET released_at = $2, matter_name = 'x' WHERE id = $1", [
               hold.id,
               now
             ]) =~ "fixed once placed"

      assert {:ok, %{num_rows: 1}} = attempt(release, [hold.id, now])

      # Never set a second time, to the same value or cleared
      assert refused(release, [hold.id, now]) =~ "fixed once placed"
      assert refused(release, [hold.id, DateTime.add(now, 1, :second)]) =~ "fixed once placed"

      assert refused("UPDATE legal_holds SET released_at = NULL WHERE id = $1", [hold.id]) =~
               "fixed once placed"

      # The nightly release then applies the request, in that order
      assert {:ok, %{num_rows: 1}} =
               attempt("UPDATE legal_hold_release_requests SET applied_at = $2 WHERE id = $1", [
                 due.id,
                 now
               ])

      assert %LegalHold{released_at: ^now} = Repo.get!(LegalHold, hold.id)
    end

    test "allows the foreign key to clear placed_by_id and a declared key rotation to rewrite reason",
         %{organization: organization} do
      placer = user_fixture()
      hold = legal_hold_fixture(organization, placer)
      before = row_json("legal_holds", hold.id)

      # A direct statement is not the foreign key
      assert refused("UPDATE legal_holds SET placed_by_id = NULL WHERE id = $1", [hold.id]) =~
               "fixed once placed"

      # Inside another trigger (depth > 1) the whole row apart from
      # placed_by_id must still be unchanged
      assert refused_through_nested_trigger(
               "UPDATE public.legal_holds SET placed_by_id = NULL, matter_name = 'Smuggled' WHERE id = #{hold.id}"
             ) =~ "fixed once placed"

      # ...and the placer must be gone: any other trigger can't clear it
      assert refused_through_nested_trigger(
               "UPDATE public.legal_holds SET placed_by_id = NULL WHERE id = #{hold.id}"
             ) =~ "fixed once placed"

      Repo.delete!(placer)

      after_delete = row_json("legal_holds", hold.id)
      assert after_delete["placed_by_id"] == nil
      assert Map.delete(after_delete, "placed_by_id") == Map.delete(before, "placed_by_id")

      # Rewriting the reason outside a declared key rotation is refused,
      # through Ecto or a direct statement
      re_encrypt =
        hold |> Ecto.Changeset.change() |> Ecto.Changeset.force_change(:reason, hold.reason)

      assert_raise Postgrex.Error, ~r/fixed once placed/, fn ->
        Repo.transact(fn -> {:ok, Repo.update!(re_encrypt)} end)
      end

      rewrite = "UPDATE legal_holds SET reason = '\\x02'::bytea WHERE id = $1"
      assert refused(rewrite, [hold.id]) =~ "fixed once placed"

      # A key rotation that says so in its transaction re-encrypts it
      {:ok, rotated} =
        Repo.transact(fn ->
          Repo.query!("SET LOCAL kanban.legal_hold_reason_rotation = 'on'")
          {:ok, Repo.update!(re_encrypt)}
        end)

      refute row_json("legal_holds", hold.id)["reason"] == after_delete["reason"]
      assert Repo.get!(LegalHold, rotated.id).reason == hold.reason
    end

    test "the check constraint refuses the audit pause on a workspace or board hold",
         %{user: user, organization: organization} do
      for scope_type <- ["workspace", "board"] do
        assert {:error,
                %Postgrex.Error{postgres: %{code: :check_violation, constraint: constraint}}} =
                 attempt(insert_hold_sql(), [organization.id, user.id, scope_type, true])

        assert constraint == "legal_holds_audit_pause_scope_check"

        assert {:ok, _} =
                 attempt(insert_hold_sql(), [organization.id, user.id, scope_type, false])
      end

      assert {:error,
              %Postgrex.Error{
                postgres: %{code: :check_violation, constraint: "legal_holds_scope_type_check"}
              }} =
               attempt(insert_hold_sql(), [organization.id, user.id, "team", false])

      assert {:error, changeset} =
               %LegalHold{organization_id: organization.id, placed_by_id: user.id}
               |> Ecto.Changeset.change(%{
                 matter_name: "M",
                 reason: "R",
                 scope_type: :workspace,
                 scope_id: 1,
                 pauses_audit_retention: true,
                 placed_at: DateTime.utc_now(:second)
               })
               |> Ecto.Changeset.check_constraint(:pauses_audit_retention,
                 name: :legal_holds_audit_pause_scope_check
               )
               |> Repo.insert()

      assert %{pauses_audit_retention: ["is invalid"]} = errors_on(changeset)
    end

    test "an Organization with a hold cannot be deleted", %{organization: organization} do
      assert {:error,
              %Postgrex.Error{
                postgres: %{
                  code: :foreign_key_violation,
                  constraint: "legal_holds_organization_id_fkey"
                }
              }} = attempt("DELETE FROM organizations WHERE id = $1", [organization.id])
    end
  end

  describe "legal_hold_release_requests" do
    test "refuses deleting a release request row and truncating legal_hold_release_requests",
         %{user: user, hold: hold} do
      request = release_request_fixture(hold, user)

      assert refused("DELETE FROM legal_hold_release_requests WHERE id = $1", [request.id]) =~
               "a release request can't be deleted"

      assert_raise Postgrex.Error, ~r/a release request can't be deleted/, fn ->
        Repo.delete(request)
      end

      assert refused("TRUNCATE legal_hold_release_requests") =~
               "legal_hold_release_requests rows are permanent: TRUNCATE is not permitted"

      assert Repo.get!(ReleaseRequest, request.id)
    end

    test "refuses a second open request and a request for a released hold",
         %{user: user, organization: organization, hold: hold} do
      now = db_now()
      first = release_request_fixture(hold, user, now)

      message = refused(insert_request_sql(), [hold.id, user.id, now, "Again."])
      assert message =~ "a hold can have only one open release request"
      refute message =~ "Again."

      assert_raise Postgrex.Error, ~r/only one open release request/, fn ->
        release_request_fixture(hold, user, now)
      end

      # A request must be inserted open
      for column <- ["cancelled_at", "applied_at"] do
        other = legal_hold_fixture(organization, user)

        assert refused(insert_request_sql(column), [other.id, user.id, now, "Forged."]) =~
                 "a release request must be inserted open"
      end

      # A cancelled request followed by a new one: a new row, the cancelled
      # row unchanged
      cancel!(first, user)
      cancelled = row_json("legal_hold_release_requests", first.id)
      second = release_request_fixture(hold, user, now)
      refute second.id == first.id
      assert row_json("legal_hold_release_requests", first.id) == cancelled

      # A released hold
      released = released_hold_fixture(organization, user)

      assert refused(insert_request_sql(), [released.id, user.id, now, "Late."]) =~
               "a released hold can't be asked for release"
    end

    test "allows cancelled_at and cancelled_by_id once on an open request and refuses changing the note, requester or dates",
         %{user: user, organization: organization, hold: hold} do
      now = db_now()
      other_user = user_fixture()
      other_hold = legal_hold_fixture(organization, user)
      request = release_request_fixture(hold, user, now)

      for set <- [
            "note = 'A different note'",
            "note = note",
            "legal_hold_id = #{other_hold.id}",
            "requested_by_id = #{other_user.id}",
            "requested_by_id = NULL",
            "requested_at = requested_at - interval '1 day', effective_at = effective_at - interval '1 day'",
            # A cancel needs both columns, and nothing else with them
            "cancelled_at = now()",
            "cancelled_by_id = #{user.id}",
            "cancelled_at = now(), cancelled_by_id = #{user.id}, note = 'x'"
          ] do
        message =
          refused("UPDATE legal_hold_release_requests SET #{set} WHERE id = $1", [request.id])

        assert message =~ "note, requester and dates are fixed", set
        refute message =~ request.note
      end

      cancel =
        "UPDATE legal_hold_release_requests SET cancelled_at = $2, cancelled_by_id = $3 WHERE id = $1"

      # cancelled_at is the database's clock: not before requested_at, not
      # far in the past and not later than now (five minutes' skew)
      for at <- [
            DateTime.add(now, -1, :second),
            ~U[1970-01-01 00:00:00Z],
            DateTime.add(now, 6, :minute)
          ] do
        assert refused(cancel, [request.id, at, other_user.id]) =~ "fixed", inspect(at)
      end

      assert {:ok, %{num_rows: 1}} = attempt(cancel, [request.id, now, other_user.id])

      # Once only, and nothing else after it
      assert refused(cancel, [request.id, now, user.id]) =~ "fixed"

      # applied_at set on a cancelled request
      assert refused("UPDATE legal_hold_release_requests SET applied_at = $2 WHERE id = $1", [
               request.id,
               DateTime.add(now, 8, :day)
             ]) =~ "fixed"

      assert %ReleaseRequest{cancelled_at: ^now} = Repo.get!(ReleaseRequest, request.id)
    end

    test "allows applied_at once, at or after effective_at, on an open request", %{
      user: user,
      organization: organization
    } do
      now = db_now()
      apply = "UPDATE legal_hold_release_requests SET applied_at = $2 WHERE id = $1"

      # Not due yet (so its hold can't be released): refused even with a
      # date past effective_at
      not_due = release_request_fixture(legal_hold_fixture(organization, user), user, now)
      assert refused(apply, [not_due.id, DateTime.add(now, 8, :day)]) =~ "hold is released"

      # Due exactly now
      hold = legal_hold_fixture(organization, user)
      due = backdated_request!(hold, user, DateTime.add(now, -7, :day))
      assert due.effective_at == now

      # Due, but its hold is not released yet: refused, so a hold can never
      # be left active behind an applied request
      assert refused(apply, [due.id, now]) =~ "hold is released"

      assert {:ok, %{num_rows: 1}} =
               attempt("UPDATE legal_holds SET released_at = $2 WHERE id = $1", [hold.id, now])

      # Before effective_at, later than now, or with another change: refused
      for at <- [DateTime.add(now, -1, :second), DateTime.add(now, 6, :minute)] do
        assert refused(apply, [due.id, at]) =~ "fixed", inspect(at)
      end

      assert refused(
               "UPDATE legal_hold_release_requests SET applied_at = $2, note = 'x' WHERE id = $1",
               [due.id, now]
             ) =~
               "fixed"

      assert {:ok, %{num_rows: 1}} = attempt(apply, [due.id, now])

      # Once only; and an applied request can't then be cancelled
      assert refused(apply, [due.id, now]) =~ "fixed"

      assert refused(
               "UPDATE legal_hold_release_requests SET cancelled_at = $2, cancelled_by_id = $3 WHERE id = $1",
               [due.id, now, user.id]
             ) =~ "fixed"
    end

    test "refuses cancelling a due request once its hold is released", %{
      user: user,
      organization: organization
    } do
      now = db_now()
      hold = legal_hold_fixture(organization, user)
      due = backdated_request!(hold, user, DateTime.add(now, -7, :day))

      assert {:ok, %{num_rows: 1}} =
               attempt("UPDATE legal_holds SET released_at = $2 WHERE id = $1", [hold.id, now])

      assert refused(
               "UPDATE legal_hold_release_requests SET cancelled_at = $2, cancelled_by_id = $3 WHERE id = $1",
               [due.id, now, user.id]
             ) =~ "a released hold's request can't be cancelled"
    end

    test "the foreign keys clear requested_by_id and cancelled_by_id when those accounts are deleted",
         %{organization: organization, user: user} do
      requester = user_fixture()
      canceller = user_fixture()
      both = user_fixture()

      first = release_request_fixture(legal_hold_fixture(organization, user), requester)
      cancel!(first, canceller)
      second = release_request_fixture(legal_hold_fixture(organization, user), both)
      cancel!(second, both)

      first_before = row_json("legal_hold_release_requests", first.id)
      second_before = row_json("legal_hold_release_requests", second.id)

      # A direct statement is not the foreign key
      assert refused(
               "UPDATE legal_hold_release_requests SET cancelled_by_id = NULL WHERE id = $1",
               [first.id]
             ) =~
               "fixed"

      assert refused_through_nested_trigger(
               "UPDATE public.legal_hold_release_requests SET requested_by_id = NULL, note = 'Smuggled' WHERE id = #{first.id}"
             ) =~ "fixed"

      # Inside another trigger, but the accounts still exist: not the
      # foreign key either
      for column <- ~w(requested_by_id cancelled_by_id) do
        assert refused_through_nested_trigger(
                 "UPDATE public.legal_hold_release_requests SET #{column} = NULL WHERE id = #{first.id}"
               ) =~ "fixed",
               column
      end

      Repo.delete!(requester)
      Repo.delete!(canceller)
      Repo.delete!(both)

      cleared = ~w(requested_by_id cancelled_by_id)

      for {id, before} <- [{first.id, first_before}, {second.id, second_before}] do
        after_delete = row_json("legal_hold_release_requests", id)
        assert after_delete["requested_by_id"] == nil
        assert after_delete["cancelled_by_id"] == nil
        assert Map.drop(after_delete, cleared) == Map.drop(before, cleared)
      end
    end

    test "the partial unique index alone refuses a second open request with the triggers switched off",
         %{user: user, hold: hold} do
      now = db_now()
      release_request_fixture(hold, user, now)

      second =
        ReleaseRequest.create_changeset(
          %ReleaseRequest{legal_hold_id: hold.id, requested_by_id: user.id},
          %{note: "Raced past the trigger."},
          now
        )

      assert {:error, changeset} =
               Repo.transact(fn ->
                 Repo.query!(
                   "ALTER TABLE legal_hold_release_requests DISABLE TRIGGER legal_hold_release_requests_guard_rows"
                 )

                 Repo.insert(second)
               end)

      assert %{legal_hold_id: ["has already been taken"]} = errors_on(changeset)

      # The ALTER went with the rolled-back savepoint
      assert trigger_modes() |> Map.values() |> Enum.uniq() == ["A"]
    end

    test "refuses a request whose requested_at is not the database's clock", %{
      user: user,
      hold: hold
    } do
      now = db_now()

      for requested_at <- [
            DateTime.add(now, -7, :day),
            DateTime.add(now, -6, :minute),
            DateTime.add(now, 6, :minute)
          ] do
        assert refused(insert_request_sql(), [hold.id, user.id, requested_at, "Backdated."]) =~
                 "requested_at must be the time the request is made"
      end

      assert_raise Postgrex.Error, ~r/requested_at must be the time the request is made/, fn ->
        release_request_fixture(hold, user, DateTime.add(now, -7, :day))
      end

      assert {:ok, %{num_rows: 1}} =
               attempt(insert_request_sql(), [
                 hold.id,
                 user.id,
                 DateTime.add(now, -4, :minute),
                 "Skewed."
               ])
    end

    test "the guards fire even with session_replication_role set to replica", %{
      user: user,
      hold: hold
    } do
      request = release_request_fixture(hold, user)

      for {sql, params} <- [
            {"DELETE FROM legal_holds WHERE id = $1", [hold.id]},
            {"UPDATE legal_holds SET matter_name = 'Renamed' WHERE id = $1", [hold.id]},
            {"DELETE FROM legal_hold_release_requests WHERE legal_hold_id = $1", [hold.id]},
            {"TRUNCATE legal_hold_release_requests", []},
            {"TRUNCATE legal_hold_release_requests, legal_holds", []}
          ] do
        assert {:error, %Postgrex.Error{postgres: %{code: :raise_exception}}} =
                 Repo.transact(fn ->
                   Repo.query!("SET LOCAL session_replication_role = replica")
                   Repo.query(sql, params)
                 end),
               "expected #{sql} to be refused under replica"
      end

      assert Repo.get!(ReleaseRequest, request.id)
      assert trigger_modes() |> Map.values() |> Enum.uniq() == ["A"]
    end

    test "the check constraint holds effective_at at requested_at plus 7 days", %{
      user: user,
      hold: hold
    } do
      assert {:error,
              %Postgrex.Error{
                postgres: %{
                  code: :check_violation,
                  constraint: "legal_hold_release_requests_effective_at_check"
                }
              }} =
               attempt(
                 """
                 INSERT INTO legal_hold_release_requests (legal_hold_id, requested_by_id, requested_at, note, effective_at)
                 VALUES ($1, $2, $3, 'Short wait.', $3::timestamp + interval '6 days')
                 """,
                 [hold.id, user.id, db_now()]
               )
    end
  end

  describe "the migration" do
    test "the migration rolls back and migrates again cleanly" do
      before = schema_snapshot()

      assert length(before.columns) == 19
      assert length(before.indexes) == 6
      assert length(before.triggers) == 4

      assert Enum.map(before.functions, fn {name, _source, config} -> {name, config} end) == [
               {"legal_hold_release_requests_guard", ["search_path=pg_catalog, pg_temp"]},
               {"legal_holds_guard", ["search_path=pg_catalog, pg_temp"]}
             ]

      assert {"legal_holds", "legal_holds_audit_pause_scope_check",
              "CHECK (((NOT pauses_audit_retention) OR ((scope_type)::text = 'organization'::text)))"} in before.constraints

      # migration_lock: false because the migrator runs in a Task that shares
      # the sandbox connection (see Kanban.Programs.ProgramsMigrationTest).
      assert :ok = Ecto.Migrator.down(Repo, @version, @module, log: false, migration_lock: false)

      assert schema_snapshot() == %{
               columns: [],
               constraints: [],
               indexes: [],
               triggers: [],
               functions: []
             }

      assert :ok = Ecto.Migrator.up(Repo, @version, @module, log: false, migration_lock: false)

      assert schema_snapshot() == before
    end
  end

  # Each statement runs in its own savepoint, so a refusal does not abort the
  # sandbox transaction for the statements after it.
  defp attempt(sql, params), do: Repo.transact(fn -> Repo.query(sql, params) end)

  # Asserts a guard refused the statement and returns its message.
  defp refused(sql, params \\ []) do
    assert {:error, %Postgrex.Error{postgres: %{code: :raise_exception, message: message}}} =
             attempt(sql, params),
           "expected #{sql} to be refused by a guard"

    message
  end

  # Runs `update_sql` from inside another trigger, so pg_trigger_depth() is 2
  # as it is for a foreign key's cascade, and returns the guard's message.
  defp refused_through_nested_trigger(update_sql) do
    assert {:error, %Postgrex.Error{postgres: %{code: :raise_exception, message: message}}} =
             Repo.transact(fn ->
               with {:ok, _} <- Repo.query("CREATE TEMP TABLE legal_hold_poke (id int)"),
                    {:ok, _} <-
                      Repo.query("""
                      CREATE FUNCTION pg_temp.legal_hold_poke() RETURNS trigger LANGUAGE plpgsql AS $$
                      BEGIN
                        #{update_sql};
                        RETURN NEW;
                      END;
                      $$
                      """),
                    {:ok, _} <-
                      Repo.query("""
                      CREATE TRIGGER legal_hold_poke AFTER INSERT ON legal_hold_poke
                      FOR EACH ROW EXECUTE FUNCTION pg_temp.legal_hold_poke()
                      """) do
                 Repo.query("INSERT INTO legal_hold_poke VALUES (1)")
               end
             end)

    message
  end

  defp insert_hold_sql(extra_column \\ nil) do
    {columns, values} =
      case extra_column do
        nil -> {"", ""}
        column -> {", #{column}", ", now()"}
      end

    """
    INSERT INTO legal_holds
      (organization_id, placed_by_id, matter_name, reason, scope_type, scope_id, pauses_audit_retention, placed_at#{columns})
    VALUES ($1, $2, 'Direct matter', '\\x01'::bytea, $3, 1, $4, now()#{values})
    """
  end

  defp insert_request_sql(extra_column \\ nil) do
    {columns, values} =
      case extra_column do
        nil -> {"", ""}
        column -> {", #{column}", ", $3"}
      end

    """
    INSERT INTO legal_hold_release_requests
      (legal_hold_id, requested_by_id, requested_at, note, effective_at#{columns})
    VALUES ($1, $2, $3, $4, $3::timestamp + interval '7 days'#{values})
    """
  end

  defp released_hold_fixture(organization, user) do
    now = db_now()
    hold = legal_hold_fixture(organization, user)
    backdated_request!(hold, user, DateTime.add(now, -7, :day))

    {:ok, _} = attempt("UPDATE legal_holds SET released_at = $2 WHERE id = $1", [hold.id, now])
    hold
  end

  # A request made in the past, as if days had passed since. The insert guard
  # pins requested_at to the database's clock, so the row trigger is switched
  # off for this one insert, inside a savepoint that switches it back on
  # (ENABLE ALWAYS) before the test goes on.
  defp backdated_request!(hold, user, requested_at) do
    {:ok, request} =
      Repo.transact(fn ->
        Repo.query!(
          "ALTER TABLE legal_hold_release_requests DISABLE TRIGGER legal_hold_release_requests_guard_rows"
        )

        request = release_request_fixture(hold, user, requested_at)

        Repo.query!(
          "ALTER TABLE legal_hold_release_requests ENABLE ALWAYS TRIGGER legal_hold_release_requests_guard_rows"
        )

        {:ok, request}
      end)

    request
  end

  # tgname => tgenabled ("A" is ENABLE ALWAYS) for the four guard triggers.
  defp trigger_modes do
    %{rows: rows} =
      Repo.query!(
        """
        SELECT t.tgname, t.tgenabled::text
        FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
        WHERE c.relname = ANY($1) AND NOT t.tgisinternal
        """,
        [@tables]
      )

    Map.new(rows, fn [name, mode] -> {name, mode} end)
  end

  defp cancel!(request, user) do
    {:ok, %{num_rows: 1}} =
      attempt(
        "UPDATE legal_hold_release_requests SET cancelled_at = $2, cancelled_by_id = $3 WHERE id = $1",
        [request.id, db_now(), user.id]
      )
  end

  # The database's own clock, to the second, as the guards read it.
  defp db_now do
    %{rows: [[now]]} =
      Repo.query!("SELECT date_trunc('second', statement_timestamp() AT TIME ZONE 'UTC')")

    now |> DateTime.from_naive!("Etc/UTC") |> DateTime.truncate(:second)
  end

  defp row_json(table, id) when table in @tables do
    %{rows: [[row]]} = Repo.query!("SELECT to_jsonb(t) FROM #{table} t WHERE id = $1", [id])
    row
  end

  defp schema_snapshot do
    %{
      columns:
        rows(
          """
          SELECT table_name, column_name, data_type, character_maximum_length, column_default, is_nullable
          FROM information_schema.columns
          WHERE table_schema = 'public' AND table_name = ANY($1)
          ORDER BY table_name, column_name
          """,
          [@tables]
        ),
      constraints:
        rows(
          """
          SELECT c.relname, con.conname, pg_get_constraintdef(con.oid)
          FROM pg_constraint con JOIN pg_class c ON c.oid = con.conrelid
          WHERE c.relname = ANY($1)
          ORDER BY c.relname, con.conname
          """,
          [@tables]
        ),
      indexes:
        rows(
          "SELECT tablename, indexname, indexdef FROM pg_indexes WHERE tablename = ANY($1) ORDER BY indexname",
          [@tables]
        ),
      triggers:
        rows(
          """
          SELECT c.relname, t.tgname, pg_get_triggerdef(t.oid), t.tgenabled::text
          FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
          WHERE c.relname = ANY($1) AND NOT t.tgisinternal
          ORDER BY t.tgname
          """,
          [@tables]
        ),
      functions:
        rows(
          """
          SELECT p.proname, p.prosrc, p.proconfig
          FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
          WHERE n.nspname = 'public' AND p.proname = ANY($1)
          ORDER BY p.proname
          """,
          [@functions]
        )
    }
  end

  defp rows(sql, params), do: Repo.query!(sql, params).rows |> Enum.map(&List.to_tuple/1)
end
