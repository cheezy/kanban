defmodule Kanban.LegalHoldsTest do
  @moduledoc """
  Placing legal holds, requesting and cancelling their release, listing them,
  and which boards they cover (W2875).

  Not async: releasing a hold backdates a release request by switching its
  insert guard off, and that ALTER TABLE holds its lock until the sandbox
  rolls back. Hold and request rows can never be deleted, so every row here
  must stay inside the sandbox transaction.
  """
  use Kanban.DataCase, async: false

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.User
  alias Kanban.AuditLog.AuditEvent
  alias Kanban.LegalHolds
  alias Kanban.LegalHolds.LegalHold
  alias Kanban.LegalHolds.ReleaseRequest
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Tasks.Task
  alias Kanban.Workspaces.BoardMoves

  @actions ~w(legal_hold_placed legal_hold_release_requested legal_hold_release_cancelled)
  @matter "Acme v. Initech"
  @reason "Counsel asked us to keep every record of the Initech contract."
  @note "Counsel confirmed the matter settled."

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    member = user_fixture()
    disabled_admin = user_fixture()

    organization_member_fixture(organization, admin, :org_admin)
    organization_member_fixture(organization, member, :member)
    organization_member_fixture(organization, disabled_admin, :org_admin)

    from(u in User, where: u.id == ^disabled_admin.id)
    |> Repo.update_all(set: [disabled_at: DateTime.utc_now(:second)])

    other_organization = organization_fixture()
    other_admin = user_fixture()
    organization_member_fixture(other_organization, other_admin, :org_admin)

    workspace = org_workspace_fixture(organization)
    board = place_board_in_workspace(workspace)
    column = column_fixture(board)
    task_fixture(column)
    archived = task_fixture(column)

    from(t in Task, where: t.id == ^archived.id)
    |> Repo.update_all(set: [archived_at: DateTime.utc_now(:second)])

    other_workspace = org_workspace_fixture(other_organization)
    other_board = place_board_in_workspace(other_workspace)

    %{
      organization: organization,
      admin: admin,
      scope: user_scope_fixture(admin),
      member: member,
      disabled_admin: disabled_admin,
      other_organization: other_organization,
      other_admin: other_admin,
      workspace: workspace,
      board: board,
      other_workspace: other_workspace,
      other_board: other_board,
      personal_board: board_fixture(user_fixture())
    }
  end

  defp attrs(scope_type, scope_id, extra \\ %{}) do
    Map.merge(
      %{matter_name: @matter, reason: @reason, scope_type: scope_type, scope_id: scope_id},
      extra
    )
  end

  defp org_attrs(ctx, extra \\ %{}), do: attrs(:organization, ctx.organization.id, extra)

  defp place!(ctx, attrs) do
    {:ok, hold} = LegalHolds.place_hold(ctx.scope, attrs)
    hold
  end

  defp events(action \\ nil) do
    actions = if action, do: [action], else: @actions
    from(e in AuditEvent, where: e.action in ^actions, order_by: e.id) |> Repo.all()
  end

  defp hold_count, do: Repo.aggregate(LegalHold, :count)
  defp request_count, do: Repo.aggregate(ReleaseRequest, :count)

  describe "place_hold/2" do
    test "keeps the revisions already written on the boards it covers for the new hold",
         ctx do
      first = place!(ctx, org_attrs(ctx))
      [task | _] = from(t in Task, where: is_nil(t.archived_at), limit: 1) |> Kanban.Repo.all()
      {:ok, _} = Kanban.Tasks.update_task(task, %{title: "Edited under the first hold"})

      second = place!(ctx, attrs(:board, ctx.board.id))

      assert Kanban.LegalHolds.Revisions.count_for_hold(first) >= 1

      assert Kanban.LegalHolds.Revisions.count_for_hold(second) ==
               Kanban.LegalHolds.Revisions.count_for_hold(first)
    end

    test "places an Organization, workspace or board hold and records legal_hold_placed with its six keys",
         ctx do
      for {type, id} <- [
            organization: ctx.organization.id,
            workspace: ctx.workspace.id,
            board: ctx.board.id
          ] do
        assert {:ok, %LegalHold{} = hold} = LegalHolds.place_hold(ctx.scope, attrs(type, id))
        assert hold.scope_type == type
        assert hold.scope_id == id
        assert hold.organization_id == ctx.organization.id
        assert hold.placed_by_id == ctx.admin.id
        assert hold.released_at == nil

        assert %AuditEvent{} = event = "legal_hold_placed" |> events() |> List.last()
        assert event.actor_user_id == ctx.admin.id
        assert event.organization_id == ctx.organization.id

        assert Map.take(event.metadata, ~w(hold_id scope_type scope_id pauses_audit_retention)) ==
                 %{
                   "hold_id" => hold.id,
                   "scope_type" => Atom.to_string(type),
                   "scope_id" => id,
                   "pauses_audit_retention" => type == :organization
                 }
      end

      assert length(events("legal_hold_placed")) == 3
    end

    test "the audit pause defaults on for an Organization hold and is refused for a workspace or board hold",
         ctx do
      assert place!(ctx, org_attrs(ctx)).pauses_audit_retention
      refute place!(ctx, org_attrs(ctx, %{pauses_audit_retention: false})).pauses_audit_retention

      string_attrs = stringify(org_attrs(ctx, %{pauses_audit_retention: false}))
      refute place!(ctx, string_attrs).pauses_audit_retention

      assert place!(ctx, Map.delete(string_attrs, "pauses_audit_retention")).pauses_audit_retention

      refute place!(ctx, attrs(:workspace, ctx.workspace.id)).pauses_audit_retention
      refute place!(ctx, attrs(:board, ctx.board.id)).pauses_audit_retention

      before = hold_count()

      for {type, id} <- [workspace: ctx.workspace.id, board: ctx.board.id] do
        assert {:error, %Ecto.Changeset{} = changeset} =
                 LegalHolds.place_hold(
                   ctx.scope,
                   attrs(type, id, %{pauses_audit_retention: true})
                 )

        assert "is only allowed for an Organization hold" in errors_on(changeset).pauses_audit_retention
      end

      assert hold_count() == before
    end

    test "refuses a workspace or board of another Organization and a board outside any Organization",
         ctx do
      refused = [
        attrs(:workspace, ctx.other_workspace.id),
        attrs(:board, ctx.other_board.id),
        attrs(:board, ctx.personal_board.id),
        attrs(:workspace, ctx.personal_board.workspace_id),
        attrs(:organization, ctx.other_organization.id),
        attrs(:board, 9_223_372_036_854_775_807),
        attrs(:workspace, -1)
      ]

      for attrs <- refused do
        assert LegalHolds.place_hold(ctx.scope, attrs) == {:error, :not_found}
      end

      # A scope id that is not an integer is a changeset error, not a lookup.
      assert {:error, %Ecto.Changeset{} = changeset} =
               LegalHolds.place_hold(ctx.scope, attrs(:board, "abc"))

      assert %{scope_id: ["is invalid"]} = errors_on(changeset)

      assert hold_count() == 0
      assert events() == []
    end

    test "refuses a 101st active hold and allows one again after a release", ctx do
      released = released_legal_hold_fixture(ctx.organization, ctx.admin)
      assert released.released_at

      for _n <- 1..99, do: legal_hold_fixture(ctx.organization, ctx.admin)

      # Released holds do not count: 99 active, so the 100th is allowed.
      assert {:ok, _hold} = LegalHolds.place_hold(ctx.scope, org_attrs(ctx))
      assert LegalHolds.max_active_holds() == 100

      before = hold_count()
      events_before = length(events())

      assert LegalHolds.place_hold(ctx.scope, attrs(:board, ctx.board.id)) ==
               {:error, :hold_limit_reached}

      assert hold_count() == before
      assert length(events()) == events_before

      # Another Organization's holds are counted separately.
      other_scope = user_scope_fixture(ctx.other_admin)

      assert {:ok, _hold} =
               LegalHolds.place_hold(other_scope, attrs(:organization, ctx.other_organization.id))

      # Releasing one of the 100 active holds makes room again.
      [one | _] =
        from(h in LegalHold,
          where: h.organization_id == ^ctx.organization.id and is_nil(h.released_at),
          limit: 1
        )
        |> Repo.all()

      release_legal_hold_fixture(one, ctx.admin)
      assert {:ok, _hold} = LegalHolds.place_hold(ctx.scope, attrs(:board, ctx.board.id))
    end

    test "accepts a matter name of 120 characters and a reason of 2,000, and refuses one more",
         ctx do
      assert {:ok, _hold} =
               LegalHolds.place_hold(
                 ctx.scope,
                 org_attrs(ctx, %{
                   matter_name: String.duplicate("m", 120),
                   reason: String.duplicate("r", 2_000)
                 })
               )

      assert {:error, changeset} =
               LegalHolds.place_hold(
                 ctx.scope,
                 org_attrs(ctx, %{
                   matter_name: String.duplicate("m", 121),
                   reason: String.duplicate("r", 2_001)
                 })
               )

      assert %{matter_name: [_], reason: [_]} = errors_on(changeset)
      assert changeset.action == :insert
    end
  end

  describe "authorization" do
    test "returns :unauthorized for a member, a disabled org-admin, a demoted org-admin and no user, writing nothing",
         ctx do
      hold = place!(ctx, org_attrs(ctx))
      request = release_request_fixture(hold, ctx.admin)
      holds_before = hold_count()
      requests_before = request_count()
      events_before = length(events())

      demoted = user_fixture()
      organization_member_fixture(ctx.organization, demoted, :org_admin)
      demoted_scope = user_scope_fixture(demoted)

      from(m in OrganizationMember, where: m.user_id == ^demoted.id)
      |> Repo.update_all(set: [role: :member])

      scopes = [
        user_scope_fixture(ctx.member),
        user_scope_fixture(ctx.disabled_admin),
        user_scope_fixture(user_fixture()),
        demoted_scope,
        nil
      ]

      for scope <- scopes do
        assert LegalHolds.place_hold(scope, org_attrs(ctx)) == {:error, :unauthorized}

        assert LegalHolds.request_release(scope, hold.id, %{note: @note}) ==
                 {:error, :unauthorized}

        assert LegalHolds.cancel_release(scope, hold.id) == {:error, :unauthorized}
        assert LegalHolds.list_holds(scope) == {:error, :unauthorized}
        assert LegalHolds.get_hold(scope, hold.id) == {:error, :unauthorized}
      end

      assert hold_count() == holds_before
      assert request_count() == requests_before
      assert length(events()) == events_before
      assert Repo.get!(ReleaseRequest, request.id).cancelled_at == nil
    end

    test "a caller revoked between the two checks gets :unauthorized whatever the attrs", ctx do
      for attrs <- [org_attrs(ctx), %{matter_name: "", scope_type: :organization}] do
        from(m in OrganizationMember, where: m.user_id == ^ctx.admin.id)
        |> Repo.update_all(set: [role: :org_admin])

        revoke_on_organization_lock(ctx.admin)

        assert LegalHolds.place_hold(ctx.scope, attrs) == {:error, :unauthorized}
      end

      assert hold_count() == 0
      assert events() == []
    end

    test "another Organization's hold and scope are :not_found to an org-admin", ctx do
      other_hold = legal_hold_fixture(ctx.other_organization, ctx.other_admin)
      other_scope = user_scope_fixture(ctx.other_admin)

      assert LegalHolds.place_hold(other_scope, org_attrs(ctx)) == {:error, :not_found}

      assert LegalHolds.place_hold(other_scope, attrs(:board, ctx.board.id)) ==
               {:error, :not_found}

      assert LegalHolds.get_hold(ctx.scope, other_hold.id) == {:error, :not_found}

      assert LegalHolds.request_release(ctx.scope, other_hold.id, %{note: @note}) ==
               {:error, :not_found}

      assert LegalHolds.cancel_release(ctx.scope, other_hold.id) == {:error, :not_found}
      assert LegalHolds.get_hold(ctx.scope, "nope") == {:error, :not_found}
      assert request_count() == 0
    end
  end

  describe "request_release/3 and cancel_release/2" do
    test "requests a release as a new row with effective_at 7 days ahead and records legal_hold_release_requested",
         ctx do
      hold = place!(ctx, attrs(:board, ctx.board.id))

      assert {:ok, %ReleaseRequest{} = request} =
               LegalHolds.request_release(ctx.scope, hold.id, %{note: @note})

      assert request.legal_hold_id == hold.id
      assert request.requested_by_id == ctx.admin.id
      assert request.note == @note
      assert DateTime.diff(request.effective_at, request.requested_at, :day) == 7
      assert_in_delta DateTime.diff(request.requested_at, DateTime.utc_now(), :second), 0, 5

      assert [event] = events("legal_hold_release_requested")
      assert event.actor_user_id == ctx.admin.id
      assert event.organization_id == ctx.organization.id

      assert Map.take(
               event.metadata,
               ~w(hold_id release_request_id scope_type scope_id effective_at)
             ) == %{
               "hold_id" => hold.id,
               "release_request_id" => request.id,
               "scope_type" => "board",
               "scope_id" => ctx.board.id,
               "effective_at" => DateTime.to_iso8601(request.effective_at)
             }
    end

    test "refuses a second open request and a request on a released hold", ctx do
      hold = place!(ctx, org_attrs(ctx))
      assert {:ok, first} = LegalHolds.request_release(ctx.scope, hold.id, %{note: @note})

      assert LegalHolds.request_release(ctx.scope, hold.id, %{note: "Again"}) ==
               {:error, :release_pending}

      assert Repo.get!(ReleaseRequest, first.id) == first

      released = released_legal_hold_fixture(ctx.organization, ctx.admin)
      before = request_count()

      assert LegalHolds.request_release(ctx.scope, released.id, %{note: @note}) ==
               {:error, :released}

      assert LegalHolds.cancel_release(ctx.scope, released.id) == {:error, :no_pending_release}
      assert request_count() == before
      assert length(events("legal_hold_release_requested")) == 1
    end

    test "refuses a note over 500 characters and a missing note", ctx do
      hold = place!(ctx, org_attrs(ctx))

      assert {:error, %Ecto.Changeset{} = changeset} =
               LegalHolds.request_release(ctx.scope, hold.id, %{note: String.duplicate("n", 501)})

      assert %{note: [_]} = errors_on(changeset)
      assert {:error, %Ecto.Changeset{}} = LegalHolds.request_release(ctx.scope, hold.id, %{})
      assert request_count() == 0
      assert events("legal_hold_release_requested") == []
    end

    test "cancel sets cancelled_at and cancelled_by_id, clears nothing and records legal_hold_release_cancelled",
         ctx do
      hold = place!(ctx, attrs(:workspace, ctx.workspace.id))
      assert LegalHolds.cancel_release(ctx.scope, hold.id) == {:error, :no_pending_release}

      {:ok, request} = LegalHolds.request_release(ctx.scope, hold.id, %{note: @note})

      assert {:ok, cancelled} = LegalHolds.cancel_release(ctx.scope, hold.id)
      assert cancelled.id == request.id
      assert cancelled.cancelled_by_id == ctx.admin.id
      assert_in_delta DateTime.diff(cancelled.cancelled_at, DateTime.utc_now(), :second), 0, 5

      stored = Repo.get!(ReleaseRequest, request.id)
      assert stored.note == @note
      assert stored.requested_at == request.requested_at
      assert stored.effective_at == request.effective_at
      assert stored.requested_by_id == ctx.admin.id
      assert stored.applied_at == nil

      # A hold whose only request was cancelled is still active.
      assert Repo.get!(LegalHold, hold.id).released_at == nil
      assert LegalHolds.held_board?(ctx.board.id)

      assert [event] = events("legal_hold_release_cancelled")
      assert event.actor_user_id == ctx.admin.id
      assert event.organization_id == ctx.organization.id

      assert Map.take(event.metadata, ~w(hold_id release_request_id)) == %{
               "hold_id" => hold.id,
               "release_request_id" => request.id
             }

      assert LegalHolds.cancel_release(ctx.scope, hold.id) == {:error, :no_pending_release}
    end

    test "a request after a cancel is a new row and the cancelled row keeps its note", ctx do
      hold = place!(ctx, org_attrs(ctx))
      {:ok, first} = LegalHolds.request_release(ctx.scope, hold.id, %{note: @note})
      {:ok, _cancelled} = LegalHolds.cancel_release(ctx.scope, hold.id)

      assert {:ok, second} =
               LegalHolds.request_release(ctx.scope, hold.id, %{note: "Settled for good."})

      assert second.id != first.id
      assert Repo.get!(ReleaseRequest, first.id).note == @note
      assert Repo.get!(ReleaseRequest, first.id).cancelled_at
      assert request_count() == 2

      {:ok, %{release_requests: requests}} = LegalHolds.get_hold(ctx.scope, hold.id)
      assert Enum.map(requests, & &1.id) == [second.id, first.id]
    end
  end

  describe "held_board?/1 and covering_hold_ids/1" do
    test "held_board? is true for a board under an Organization, workspace or board hold and false once it is released",
         ctx do
      refute LegalHolds.held_board?(ctx.board.id)
      assert LegalHolds.covering_hold_ids(ctx.board.id) == []

      for {type, id} <- [
            organization: ctx.organization.id,
            workspace: ctx.workspace.id,
            board: ctx.board.id
          ] do
        hold = place!(ctx, attrs(type, id))
        assert LegalHolds.held_board?(ctx.board.id)
        assert LegalHolds.held_board?("#{ctx.board.id}")
        assert LegalHolds.covering_hold_ids(ctx.board.id) == [hold.id]

        # Another Organization's board is not covered.
        refute LegalHolds.held_board?(ctx.other_board.id)

        release_legal_hold_fixture(hold, ctx.admin)
        refute LegalHolds.held_board?(ctx.board.id)
      end

      # Two overlapping holds: held until both are released.
      first = place!(ctx, attrs(:workspace, ctx.workspace.id))
      second = place!(ctx, attrs(:board, ctx.board.id))
      assert LegalHolds.covering_hold_ids(ctx.board.id) == [first.id, second.id]

      release_legal_hold_fixture(first, ctx.admin)
      assert LegalHolds.held_board?(ctx.board.id)
      assert LegalHolds.covering_hold_ids(ctx.board.id) == [second.id]

      release_legal_hold_fixture(second, ctx.admin)
      refute LegalHolds.held_board?(ctx.board.id)
    end

    test "held_board? is false for a board outside an Organization and for an unknown id", ctx do
      place!(ctx, org_attrs(ctx))

      refute LegalHolds.held_board?(ctx.personal_board.id)
      refute LegalHolds.held_board?(9_223_372_036_854_775_807)
      refute LegalHolds.held_board?(9_223_372_036_854_775_808)
      refute LegalHolds.held_board?(-1)
      refute LegalHolds.held_board?("abc")
      refute LegalHolds.held_board?(nil)
      assert LegalHolds.covering_hold_ids("abc") == []
      assert LegalHolds.covering_hold_ids(ctx.personal_board.id) == []
    end

    test "held_board_ids/1 returns the held ids among many boards in one call, by every scope, and not after release",
         ctx do
      ids = [ctx.board.id, ctx.other_board.id, ctx.personal_board.id, "abc", nil]
      assert LegalHolds.held_board_ids(ids) == MapSet.new()
      assert LegalHolds.held_board_ids([]) == MapSet.new()

      for {type, id} <- [
            organization: ctx.organization.id,
            workspace: ctx.workspace.id,
            board: ctx.board.id
          ] do
        hold = place!(ctx, attrs(type, id))
        assert LegalHolds.held_board_ids(ids) == MapSet.new([ctx.board.id])
        assert LegalHolds.held_board_ids(["#{ctx.board.id}"]) == MapSet.new([ctx.board.id])

        release_legal_hold_fixture(hold, ctx.admin)
        assert LegalHolds.held_board_ids(ids) == MapSet.new()
      end

      # Another Organization's hold never covers this Organization's board.
      ctx.other_admin
      |> user_scope_fixture()
      |> LegalHolds.place_hold(attrs(:organization, ctx.other_organization.id))

      assert LegalHolds.held_board_ids(ids) == MapSet.new([ctx.other_board.id])
    end

    test "a personal board moved into a held workspace becomes held", ctx do
      hold = place!(ctx, attrs(:workspace, ctx.workspace.id))
      board = board_fixture(ctx.admin)
      refute LegalHolds.held_board?(board.id)

      assert {:ok, _moved} = BoardMoves.move_board_to_workspace(ctx.admin, board, ctx.workspace)

      assert LegalHolds.held_board?(board.id)
      assert LegalHolds.covering_hold_ids(board.id) == [hold.id]
    end
  end

  describe "list_holds/1 and get_hold/2" do
    test "lists active holds first with any pending release, then released ones, with board and task counts",
         ctx do
      second_board = place_board_in_workspace(ctx.workspace)
      task_fixture(column_fixture(second_board))

      released = released_legal_hold_fixture(ctx.organization, ctx.admin)
      org_hold = place!(ctx, org_attrs(ctx))
      workspace_hold = place!(ctx, attrs(:workspace, ctx.workspace.id))
      board_hold = place!(ctx, attrs(:board, ctx.board.id))
      {:ok, pending} = LegalHolds.request_release(ctx.scope, workspace_hold.id, %{note: @note})
      legal_hold_fixture(ctx.other_organization, ctx.other_admin)

      assert {:ok, listed} = LegalHolds.list_holds(ctx.scope)

      assert Enum.map(listed, & &1.hold.id) == [
               board_hold.id,
               workspace_hold.id,
               org_hold.id,
               released.id
             ]

      by_id = Map.new(listed, &{&1.hold.id, &1})

      assert by_id[workspace_hold.id].pending_release.id == pending.id
      assert by_id[board_hold.id].pending_release == nil
      assert by_id[released.id].pending_release == nil

      assert Map.take(by_id[board_hold.id], [:board_count, :task_count]) ==
               %{board_count: 1, task_count: 2}

      assert Map.take(by_id[workspace_hold.id], [:board_count, :task_count]) ==
               %{board_count: 2, task_count: 3}

      assert Map.take(by_id[org_hold.id], [:board_count, :task_count]) ==
               %{board_count: 2, task_count: 3}

      # The reason is never loaded for the list.
      assert Enum.all?(listed, &(&1.hold.reason == nil))
      assert by_id[org_hold.id].hold.matter_name == @matter

      assert {:ok, detail} = LegalHolds.get_hold(ctx.scope, workspace_hold.id)
      assert detail.hold.reason == @reason
      assert Enum.map(detail.release_requests, & &1.id) == [pending.id]
      assert %{board_count: 2, task_count: 3} = detail
    end

    test "an Organization with no holds lists none", ctx do
      assert LegalHolds.list_holds(ctx.scope) == {:ok, []}
    end
  end

  describe "telemetry and redaction" do
    test "the placed telemetry carries count and scope_type and no Organization id", ctx do
      attach_telemetry([[:kanban, :legal_hold, :placed]])

      hold = place!(ctx, attrs(:board, ctx.board.id))

      assert_receive {:telemetry_event, [:kanban, :legal_hold, :placed], measurements, metadata}
      assert measurements == %{count: 1}
      assert metadata == %{scope_type: :board}
      assert hold.scope_type == :board

      # A refused placement emits nothing.
      {:error, :not_found} = LegalHolds.place_hold(ctx.scope, attrs(:board, ctx.other_board.id))

      {:error, %Ecto.Changeset{}} =
        LegalHolds.place_hold(ctx.scope, attrs(:board, ctx.board.id, %{matter_name: ""}))

      refute_receive {:telemetry_event, [:kanban, :legal_hold, :placed], _, _}
    end

    test "audit metadata and telemetry carry ids and the scope only, never the matter name, reason or note",
         ctx do
      attach_telemetry([
        [:kanban, :legal_hold, :placed],
        [:kanban, :audit, :legal_hold_placed],
        [:kanban, :audit, :legal_hold_release_requested],
        [:kanban, :audit, :legal_hold_release_cancelled]
      ])

      log =
        capture_log(fn ->
          hold = place!(ctx, org_attrs(ctx))
          {:ok, _request} = LegalHolds.request_release(ctx.scope, hold.id, %{note: @note})
          {:ok, _cancelled} = LegalHolds.cancel_release(ctx.scope, hold.id)
        end)

      received = collect_telemetry([])
      assert length(received) == 4

      assert [placed, requested, cancelled] = events()
      assert placed.action == "legal_hold_placed"
      assert requested.action == "legal_hold_release_requested"
      assert cancelled.action == "legal_hold_release_cancelled"

      everything = inspect({Enum.map(events(), & &1.metadata), received}) <> log

      for secret <- [@matter, @reason, @note, "Initech", "settled"] do
        refute everything =~ secret
      end
    end

    test "inspect output of holds, requests and invalid changesets never carries the matter name, reason or note",
         ctx do
      hold = place!(ctx, org_attrs(ctx))
      {:ok, request} = LegalHolds.request_release(ctx.scope, hold.id, %{note: @note})

      {:error, %Ecto.Changeset{} = hold_changeset} =
        LegalHolds.place_hold(ctx.scope, attrs(:board, ctx.board.id, %{reason: ""}))

      board_hold = place!(ctx, attrs(:board, ctx.board.id))

      {:error, %Ecto.Changeset{} = request_changeset} =
        LegalHolds.request_release(ctx.scope, board_hold.id, %{
          note: @note <> String.duplicate("x", 500)
        })

      # The values really are on the structs and in the changesets, so the
      # refutes below test redaction rather than absence.
      assert hold.matter_name == @matter
      assert request.note == @note
      assert hold_changeset.changes.matter_name == @matter
      assert request_changeset.changes.note =~ @note

      inspected =
        inspect([
          hold,
          request,
          hold_changeset,
          request_changeset,
          LegalHolds.get_hold(ctx.scope, hold.id),
          LegalHolds.list_holds(ctx.scope)
        ])

      for secret <- [@matter, @reason, @note] do
        refute inspected =~ secret
      end
    end
  end

  # Demotes `user` the moment this test process locks its Organization row,
  # which is after authorize/1 and before authorize_locked/2 reads the rights
  # again: a revocation committed during the call. Only this process's
  # queries trigger it, and it detaches itself before demoting.
  defp revoke_on_organization_lock(user) do
    handler_id = {__MODULE__, :revoke_on_organization_lock, make_ref()}
    test_pid = self()

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if self() == test_pid and metadata.source == "organizations" and
             metadata.query =~ "FOR UPDATE" do
          :telemetry.detach(handler_id)

          from(m in OrganizationMember, where: m.user_id == ^user.id)
          |> Repo.update_all(set: [role: :member])
        end
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end

  defp collect_telemetry(acc) do
    receive do
      {:telemetry_event, name, measurements, metadata} ->
        collect_telemetry([{name, measurements, metadata} | acc])
    after
      100 -> Enum.reverse(acc)
    end
  end

  defp stringify(attrs), do: Map.new(attrs, fn {k, v} -> {to_string(k), to_string(v)} end)
end
