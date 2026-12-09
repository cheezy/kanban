defmodule Kanban.LegalHolds.ReleasesTest do
  @moduledoc """
  `Kanban.LegalHolds.Releases`: which holds are due, and applying one only
  while it is still active and its open request still due.

  Not async: the backdated request fixture switches a trigger off inside a
  savepoint, which locks the table until the sandbox rolls back.
  """
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import ExUnit.CaptureLog
  import Kanban.TelemetryHelpers

  import Kanban.AccountsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures

  alias Kanban.LegalHolds.LegalHold
  alias Kanban.LegalHolds.ReleaseRequest
  alias Kanban.LegalHolds.Releases

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    %{organization: organization, admin: admin}
  end

  test "list_due/1 lists active holds whose open request is due, once each, by id", ctx do
    due = legal_hold_fixture(ctx.organization, ctx.admin)
    due_release_request_fixture(due, ctx.admin)
    not_due = legal_hold_fixture(ctx.organization, ctx.admin, scope_type: :board)
    release_request_fixture(not_due, ctx.admin)
    no_request = legal_hold_fixture(ctx.organization, ctx.admin, scope_type: :workspace)
    released = released_legal_hold_fixture(ctx.organization, ctx.admin, scope_type: :board)

    due_ids = Releases.list_due(DateTime.utc_now())

    assert due.id in due_ids
    refute not_due.id in due_ids
    refute no_request.id in due_ids
    refute released.id in due_ids
    assert due_ids == Enum.sort(due_ids)
  end

  test "apply_due/2 applies a due release once and returns :not_due after", ctx do
    hold = legal_hold_fixture(ctx.organization, ctx.admin)
    request = due_release_request_fixture(hold, ctx.admin)

    assert Releases.apply_due(hold.id, DateTime.utc_now()) == {:ok, :applied}
    assert Repo.get!(LegalHold, hold.id).released_at
    assert Repo.get!(ReleaseRequest, request.id).applied_at

    assert Releases.apply_due(hold.id, DateTime.utc_now()) == {:ok, :not_due}
  end

  test "apply_due/2 rolls the whole release back when its audit row cannot be stored", ctx do
    hold = legal_hold_fixture(ctx.organization, ctx.admin)
    request = due_release_request_fixture(hold, ctx.admin)

    Repo.query!("""
    CREATE FUNCTION w2880_no_released_event() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN RAISE EXCEPTION 'audit insert failed'; END
    $$
    """)

    Repo.query!(
      "CREATE TRIGGER w2880_no_released_event BEFORE INSERT ON audit_events FOR EACH ROW " <>
        "WHEN (NEW.action = 'legal_hold_released') EXECUTE FUNCTION w2880_no_released_event()"
    )

    attach_telemetry([:kanban, :legal_hold, :released])

    capture_log(fn ->
      assert Releases.apply_due(hold.id, DateTime.utc_now()) ==
               {:error, :audit_event_not_recorded}
    end)

    refute_received {:telemetry_event, [:kanban, :legal_hold, :released], _, _}

    assert Repo.get!(LegalHold, hold.id).released_at == nil
    assert Repo.get!(ReleaseRequest, request.id).applied_at == nil
    assert all_enqueued(worker: Kanban.Notifications.LegalHoldEmailWorker) == []
  end

  test "apply_due/2 leaves a request not yet due, and an unknown hold, alone", ctx do
    hold = legal_hold_fixture(ctx.organization, ctx.admin)
    release_request_fixture(hold, ctx.admin)

    assert Releases.apply_due(hold.id, DateTime.utc_now()) == {:ok, :not_due}
    assert Repo.get!(LegalHold, hold.id).released_at == nil
    assert Releases.apply_due(-1, DateTime.utc_now()) == {:ok, :not_due}
  end
end
