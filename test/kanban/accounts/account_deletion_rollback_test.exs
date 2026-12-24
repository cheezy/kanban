defmodule Kanban.Accounts.AccountDeletionRollbackTest do
  @moduledoc """
  An account deletion that fails late leaves no audit event behind (W2881).

  Not async: the trigger that makes it fail locks the programs table until the
  sandbox rolls back. An async test that deletes an account holds the lock every
  account deletion takes (`Kanban.Accounts.AccountDeletionLocks`) just as long,
  so side by side each could wait for the other, and Postgres would abort one.
  """
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.ProgramsFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Accounts
  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Boards.BoardUser

  # Fails the deletion after the custodian event: the user's programs are
  # deleted later in the same transaction. Created inside the sandboxed test
  # transaction, so the function and trigger roll back with it.
  defp refuse_program_delete(program) do
    name = "kanban_test_refuse_program_delete_#{System.unique_integer([:positive])}"

    Repo.query!("""
    CREATE FUNCTION #{name}() RETURNS trigger AS $$
    BEGIN
      RAISE EXCEPTION 'program delete refused by test';
    END;
    $$ LANGUAGE plpgsql
    """)

    Repo.query!("""
    CREATE TRIGGER #{name} BEFORE DELETE ON programs
    FOR EACH ROW WHEN (OLD.id = #{program.id})
    EXECUTE FUNCTION #{name}()
    """)
  end

  defp delete(user) do
    user
    |> Scope.for_user()
    |> Accounts.delete_own_account(valid_user_password(), "delete my account")
  end

  test "a deletion that rolls back writes no legal_hold_custodian_removed event" do
    organization = organization_fixture()
    legal_hold_fixture(organization, user_fixture())
    user = user_fixture()
    organization_member_fixture(organization, user)
    refuse_program_delete(program_fixture(user))
    observe_custodian_removals()
    attach_telemetry([:kanban, :audit, :legal_hold_custodian_removed])

    assert_raise Postgrex.Error, ~r/program delete refused by test/, fn -> delete(user) end

    # It was written inside the deleting transaction and went with it; its
    # telemetry waited for a commit that never came.
    refute_received {:telemetry_event, [:kanban, :audit, :legal_hold_custodian_removed], _, _}
    refute_received {:custodian_removed, _id, _in_transaction, _present}
    assert custodian_removals() == []
    assert Repo.get(User, user.id)

    # A blocked deletion is refused before the event is written.
    Repo.insert!(%BoardUser{
      board_id: board_fixture(user).id,
      user_id: user_fixture().id,
      access: :modify
    })

    assert {:error, {:blocked, [{:shared_board, _board}]}} = delete(user)
    refute_received {:custodian_removed, _id, _in_transaction, _present}
    assert custodian_removals() == []
  end
end
