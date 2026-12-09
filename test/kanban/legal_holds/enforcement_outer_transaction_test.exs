defmodule Kanban.LegalHolds.EnforcementOuterTransactionTest do
  @moduledoc """
  A legal-hold refusal inside a caller's transaction that then rolls back
  still leaves its `legal_hold_deletion_refused` record (W2877, design §7.2).

  `Kanban.LegalHolds.Enforcement` writes that record from a supervised task
  on its own connection. The sandboxed tests cannot show it: there every
  process shares the test's connection, so the row would roll back with the
  test. Here the test runs on a real, unsandboxed session, and the sandbox is
  in `:auto` mode so the writer checks out a connection of its own.

  The hold is placed inside the transaction that rolls back, so it is never
  committed. The record itself commits, and the append-only trigger never
  lets it be deleted, so this runs only in a throwaway database.

  ## Running

  These tests carry `@moduletag :legal_hold_race`, which `test/test_helper.exs`
  excludes, so the normal suite never runs them. Run them in a database whose
  name ends in `_race`, dropped before and after the run:

      dropdb --if-exists kanban_test_lh_race
      MIX_TEST_PARTITION=_lh_race MIX_ENV=test mix test --only legal_hold_race test/kanban/legal_holds/enforcement_outer_transaction_test.exs
      dropdb kanban_test_lh_race

  `setup_all` refuses any database whose name does not end in `_race`.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.LegalHolds.Enforcement
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Task

  @moduletag :legal_hold_race

  setup_all do
    database = Repo.config()[:database]

    unless String.ends_with?(database, "_race") do
      raise """
      #{inspect(__MODULE__)} commits audit events, so it runs only in a throwaway \
      database whose name ends in _race, not #{database}:

          dropdb --if-exists kanban_test_lh_race
          MIX_TEST_PARTITION=_lh_race MIX_ENV=test mix test --only legal_hold_race #{Path.relative_to_cwd(__ENV__.file)}
          dropdb kanban_test_lh_race
      """
    end

    :ok
  end

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    Sandbox.mode(Repo, :auto)
    on_exit(fn -> Sandbox.mode(Repo, :manual) end)

    user = user_fixture()
    organization = organization_fixture()
    board = user |> board_fixture() |> move_board_to_organization(organization)
    task = board |> column_fixture() |> task_fixture()

    %{user: user, organization: organization, board: board, task: task}
  end

  test "a refusal inside an outer transaction still records its audit event after the outer rollback",
       %{user: user, organization: organization, board: board, task: task} do
    assert {:error, {{:error, :legal_hold}, hold_id}} =
             Repo.transaction(fn ->
               hold =
                 legal_hold_fixture(organization, user, scope_type: :board, scope_id: board.id)

               Repo.rollback({Tasks.delete_task(task, user), hold.id})
             end)

    assert Repo.get(Task, task.id)
    assert [event] = refusals_for(task.id)
    assert event.actor_user_id == user.id
    assert event.organization_id == organization.id
    assert event.metadata["hold_ids"] == [hold_id]
  end

  test "a database refusal under a savepoint is recorded once and survives the outer rollback",
       %{user: user, organization: organization, board: board, task: task} do
    ctx = %{user_id: user.id, entity_type: :task, entity_id: task.id, board_id: board.id}

    assert {:error, {:error, :legal_hold}} =
             Repo.transaction(fn ->
               legal_hold_fixture(organization, user, scope_type: :board, scope_id: board.id)
               Repo.rollback(Enforcement.run(ctx, fn -> Repo.delete(task) end))
             end)

    assert Repo.get(Task, task.id)
    assert [_event] = refusals_for(task.id)
  end

  test "a writer blocked by the caller's own row lock gives up within lock_timeout and says so truthfully",
       %{user: user, organization: organization, board: board, task: task} do
    previous = Application.get_env(:kanban, Enforcement)
    Application.put_env(:kanban, Enforcement, lock_timeout_ms: 200)
    on_exit(fn -> restore_config(previous) end)

    ctx = %{user_id: user.id, entity_type: :task, entity_id: task.id, board_id: board.id}

    log =
      capture_log(fn ->
        {elapsed_us, result} =
          :timer.tc(fn ->
            Repo.transaction(fn ->
              legal_hold_fixture(organization, user, scope_type: :board, scope_id: board.id)
              # The audit insert needs KEY SHARE on this row for its foreign key.
              Repo.query!("SELECT 1 FROM users WHERE id = $1 FOR UPDATE", [user.id])
              Repo.rollback(Enforcement.guard(ctx, fn -> flunk("the delete must not run") end))
            end)
          end)

        assert {:error, {:error, :legal_hold}} = result
        assert elapsed_us < 2_000_000
      end)

    assert log =~ "legal_hold_deletion_refused record lost (not written)"
    assert log =~ "entity_id: #{task.id}"
    refute log =~ ~r/matter/i

    # Nothing commits after the log line: the blocked insert rolled back.
    Process.sleep(300)
    assert refusals_for(task.id) == []
  end

  defp restore_config(nil), do: Application.delete_env(:kanban, Enforcement)
  defp restore_config(previous), do: Application.put_env(:kanban, Enforcement, previous)

  defp refusals_for(task_id),
    do: Enum.filter(deletion_refusals(), &(&1.metadata["entity_id"] == task_id))
end
