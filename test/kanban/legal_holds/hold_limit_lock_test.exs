defmodule Kanban.LegalHolds.HoldLimitLockTest do
  @moduledoc """
  Shows that `Kanban.LegalHolds.place_hold/2` counts an Organization's active
  holds under the Organization row lock, which a concurrent placement really
  contends with, using a second, real Postgres session (W2875).

  The test sandbox never commits, so a second session cannot see sandboxed
  rows. This module therefore checks out an unsandboxed connection and commits
  its fixtures for real, which is why it is not async. The fixtures are an
  Organization, a user and a membership, inserted straight through `Repo`, and
  `on_exit` deletes them.

  A legal hold and its audit row can never be deleted, so nothing here may
  commit one: the competitor takes the lock and rolls back, and the
  placement under test runs inside a transaction the test rolls back.
  """
  use ExUnit.Case, async: false

  import Ecto.Query
  import Kanban.OrganizationsFixtures

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.LegalHolds
  alias Kanban.LegalHolds.LegalHold
  alias Kanban.Organizations.Organization
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Repo

  @hold_ms 300

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)

    admin =
      Repo.insert!(%User{email: "hold-lock-#{System.unique_integer([:positive])}@example.com"})

    organization = organization_fixture()
    organization_member_fixture(organization, admin, :org_admin)

    on_exit(fn -> delete_committed(organization.id, admin.id) end)

    %{admin: admin, organization: organization}
  end

  test "a placement waits on the Organization row lock another placement holds", ctx do
    competitor = hold_organization_lock(ctx.organization.id)

    started = System.monotonic_time(:millisecond)

    result =
      Repo.transaction(fn ->
        Repo.rollback(
          LegalHolds.place_hold(Scope.for_user(ctx.admin), %{
            matter_name: "Lock matter",
            reason: "Shows the placement waits on the lock.",
            scope_type: :organization,
            scope_id: ctx.organization.id
          })
        )
      end)

    elapsed_ms = System.monotonic_time(:millisecond) - started

    assert {:error, :rolled_back} = Task.await(competitor)

    # Without the lock the count would not wait for the competitor, and two
    # placements at 99 active holds could both pass the 100-hold limit.
    assert {:error, {:ok, %LegalHold{}}} = result
    assert elapsed_ms >= @hold_ms - 50

    placed =
      from(h in LegalHold, where: h.organization_id == ^ctx.organization.id)
      |> Repo.aggregate(:count)

    assert placed == 0
  end

  # Locks the Organization row, holds it, then rolls back, so the competitor
  # commits nothing. FOR NO KEY UPDATE conflicts with place_hold/2's FOR UPDATE
  # but not with the FOR KEY SHARE its foreign-key checks take, so the
  # placement waits only if it really takes the Organization lock.
  defp hold_organization_lock(organization_id) do
    test_pid = self()
    conn = second_session()

    competitor =
      Task.async(fn ->
        Postgrex.transaction(conn, fn c ->
          Postgrex.query!(c, "SET LOCAL lock_timeout = '5s'", [])

          Postgrex.query!(c, "SELECT id FROM organizations WHERE id = $1 FOR NO KEY UPDATE", [
            organization_id
          ])

          send(test_pid, :competitor_holding)
          Process.sleep(@hold_ms)
          Postgrex.rollback(c, :rolled_back)
        end)
      end)

    assert_receive :competitor_holding, 5_000
    competitor
  end

  # A raw connection outside the sandbox: a second Postgres session whose row
  # lock really contends with the placement's. Linked to the test process, so
  # it closes when the test ends.
  defp second_session do
    config = Keyword.drop(Repo.config(), [:pool, :pool_size, :ownership_timeout])
    {:ok, conn} = Postgrex.start_link(config)
    conn
  end

  # on_exit runs in its own process, which needs its own connection.
  defp delete_committed(organization_id, user_id) do
    :ok = Sandbox.checkout(Repo, sandbox: false)

    from(m in OrganizationMember, where: m.organization_id == ^organization_id)
    |> Repo.delete_all()

    from(o in Organization, where: o.id == ^organization_id) |> Repo.delete_all()
    from(u in User, where: u.id == ^user_id) |> Repo.delete_all()
  end
end
