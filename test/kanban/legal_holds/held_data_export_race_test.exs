defmodule Kanban.LegalHolds.HeldDataExportRaceTest do
  @moduledoc """
  Two org-admins clicking Export held data for one hold at the same moment
  (W2883): each request runs on its own real Postgres session, so the
  Organization and hold row locks and the one-active-export index are what
  decide, and exactly one set of export rows is created.

  The sandboxed tests cannot show it: there every process shares the test's
  connection. The hold has to be committed for both sessions to see it, and
  a hold can never be deleted, so this runs only in a throwaway database.

  ## Running

  These tests carry `@moduletag :legal_hold_race`, which `test/test_helper.exs`
  excludes, so the normal suite never runs them. Run them in a database whose
  name ends in `_race`, dropped before and after the run:

      dropdb --if-exists kanban_test_lh_race
      MIX_TEST_PARTITION=_lh_race MIX_ENV=test mix test --only legal_hold_race test/kanban/legal_holds/held_data_export_race_test.exs
      dropdb kanban_test_lh_race

  `setup_all` refuses any database whose name does not end in `_race`.
  """
  use ExUnit.Case, async: false

  import Ecto.Query, only: [from: 2]
  import Kanban.AccountsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.AuditLog
  alias Kanban.Boards
  alias Kanban.LegalHolds
  alias Kanban.Repo
  alias Kanban.Workspaces.Export.WorkspaceExport

  @moduletag :legal_hold_race

  setup_all do
    database = Repo.config()[:database]

    unless String.ends_with?(database, "_race") do
      raise """
      #{inspect(__MODULE__)} commits a legal hold, so it runs only in a throwaway \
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

    organization = organization_fixture()
    first_admin = user_fixture()
    second_admin = user_fixture()
    organization_member_fixture(organization, first_admin, :org_admin)
    organization_member_fixture(organization, second_admin, :org_admin)

    alpha = org_workspace_fixture(organization, name: "Alpha workspace")
    beta = org_workspace_fixture(organization, name: "Beta workspace")
    {:ok, _board} = Boards.create_board(first_admin, %{name: "Alpha board"}, workspace: alpha)
    {:ok, _board} = Boards.create_board(first_admin, %{name: "Beta board"}, workspace: beta)

    hold = legal_hold_fixture(organization, first_admin)

    %{hold: hold, admins: [first_admin, second_admin], workspace_ids: [alpha.id, beta.id]}
  end

  test "two requests for the same hold racing on two connections create one set of rows", ctx do
    gate = self()

    tasks =
      for admin <- ctx.admins do
        Task.async(fn ->
          send(gate, {:ready, self()})

          receive do
            :go -> admin |> user_scope_fixture() |> LegalHolds.export_held_data(ctx.hold.id)
          end
        end)
      end

    pids = for _task <- tasks, do: receive(do: ({:ready, pid} -> pid))
    Enum.each(pids, &send(&1, :go))

    results = Enum.map(tasks, &Task.await(&1, 15_000))

    assert [{:ok, exports}] = Enum.filter(results, &match?({:ok, _}, &1))
    assert [{:error, {:already_running, workspace}}] = Enum.reject(results, &match?({:ok, _}, &1))
    assert workspace.id in ctx.workspace_ids
    assert Enum.map(exports, & &1.workspace_id) |> Enum.sort() == Enum.sort(ctx.workspace_ids)

    rows =
      from(e in WorkspaceExport, where: e.legal_hold_id == ^ctx.hold.id)
      |> Repo.all()

    assert length(rows) == 2

    assert [_one] =
             AuditLog.list_events([action: "legal_hold_export_requested"], order: :asc)
             |> Enum.filter(&(&1.metadata["hold_id"] == ctx.hold.id))
  end
end
