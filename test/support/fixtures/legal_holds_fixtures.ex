defmodule Kanban.LegalHoldsFixtures do
  @moduledoc """
  Test helpers for legal holds and their release requests.

  Holds and requests are inserted straight through their create changesets.
  Their rows can never be deleted, so a fixture must only ever be used inside
  a sandboxed test transaction, which rolls them back: never commit one.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Accounts.User
  alias Kanban.AuditLog
  alias Kanban.LegalHolds.LegalHold
  alias Kanban.LegalHolds.ReleaseRequest
  alias Kanban.Repo

  def valid_legal_hold_attributes(attrs \\ %{}) do
    Enum.into(attrs, %{
      matter_name: "Matter #{System.unique_integer([:positive])}",
      reason: "Preserve every record for the pending matter.",
      scope_type: :organization,
      scope_id: System.unique_integer([:positive])
    })
  end

  @doc """
  Places a hold on `organization`, placed by `user`. An Organization scope
  holds the Organization's own id unless `attrs` names another scope.
  """
  def legal_hold_fixture(organization, user, attrs \\ %{}) do
    attrs = Enum.into(attrs, %{scope_id: organization.id})

    %LegalHold{organization_id: organization.id, placed_by_id: user.id}
    |> LegalHold.create_changeset(valid_legal_hold_attributes(attrs))
    |> Repo.insert!()
  end

  @doc """
  Requests the release of `hold`, by `user`, made at `now` (so it is due at
  `now` plus 7 days).
  """
  def release_request_fixture(hold, user, now \\ DateTime.utc_now(), attrs \\ %{}) do
    %ReleaseRequest{legal_hold_id: hold.id, requested_by_id: user.id}
    |> ReleaseRequest.create_changeset(Enum.into(attrs, %{note: "The matter has closed."}), now)
    |> Repo.insert!()
  end

  @doc """
  A hold on `organization` that the nightly job has released (see
  `release_legal_hold_fixture/2`).
  """
  def released_legal_hold_fixture(organization, user, attrs \\ %{}) do
    organization
    |> legal_hold_fixture(user, attrs)
    |> release_legal_hold_fixture(user)
  end

  @doc """
  Releases `hold` as the nightly job does: a release request backdated 7
  days, so it is due, then, in one transaction, the hold's released_at and
  the request's applied_at, in the order the guards require. Returns the
  released hold. `released_at` (the database's now by default) may be in
  the past: the request is then backdated to 7 days before it.
  """
  def release_legal_hold_fixture(hold, user, released_at \\ nil) do
    at = released_at || db_now()
    request = backdated_release_request_fixture(hold, user, DateTime.add(at, -7, :day))

    {:ok, _result} =
      Repo.transact(fn ->
        Repo.query!("UPDATE legal_holds SET released_at = $2 WHERE id = $1", [hold.id, at])

        Repo.query(
          "UPDATE legal_hold_release_requests SET applied_at = $2 WHERE id = $1",
          [request.id, at]
        )
      end)

    Repo.get!(LegalHold, hold.id)
  end

  @doc """
  A request made in the past, as if days had passed since. The insert guard
  pins requested_at to the database's clock, so the row trigger is switched
  off for this one insert, inside a savepoint that switches it back on
  (ENABLE ALWAYS) before the test goes on. The ALTER holds its table lock
  until the sandbox rolls back, so a test using it must not be async.
  """
  def backdated_release_request_fixture(hold, user, requested_at) do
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

  @doc """
  A release request for `hold` made 8 days before the database's now, so the
  nightly job finds it due. Not async-safe (see
  `backdated_release_request_fixture/3`).
  """
  def due_release_request_fixture(hold, user),
    do: backdated_release_request_fixture(hold, user, DateTime.add(db_now(), -8, :day))

  @doc """
  Inserts a revision kept for `hold_ids` straight into
  `legal_hold_revisions`, as the revision triggers would. Returns its id.
  """
  def revision_fixture(hold_ids, board_id \\ 1) when is_list(hold_ids) do
    %{rows: [[id]]} =
      Repo.query!(
        """
        INSERT INTO legal_hold_revisions (board_id, entity_type, entity_id, hold_ids, before)
        VALUES ($1, 'task', $2, $3, '{}') RETURNING id
        """,
        [board_id, System.unique_integer([:positive]), hold_ids]
      )

    id
  end

  @doc "The database's own clock, to the second, as the guards read it."
  def db_now do
    %{rows: [[now]]} =
      Repo.query!("SELECT date_trunc('second', statement_timestamp() AT TIME ZONE 'UTC')")

    now |> DateTime.from_naive!("Etc/UTC") |> DateTime.truncate(:second)
  end

  @doc """
  Moves `board` into a new Organization's workspace and places a board-scope
  hold on it, placed by `user`. Returns `%{board, organization, hold}`. Inside
  a sandboxed test only, like every hold fixture.
  """
  def held_board_fixture(board, user) do
    organization = Kanban.OrganizationsFixtures.organization_fixture()
    board = Kanban.BoardsFixtures.move_board_to_organization(board, organization)
    hold = legal_hold_fixture(organization, user, scope_type: :board, scope_id: board.id)
    %{board: board, organization: organization, hold: hold}
  end

  @doc "The recorded `legal_hold_custodian_removed` events, oldest first."
  def custodian_removals do
    AuditLog.list_events([action: "legal_hold_custodian_removed"], order: :asc)
  end

  @doc """
  Sends the test process `{:custodian_removed, removed_user_id,
  in_transaction?, user_row_present?}` the moment each of its own
  `legal_hold_custodian_removed` events is emitted. Account deletion emits
  it synchronously, so the two flags say whether the event was written inside
  the deleting transaction and before the user row was deleted. The handler
  runs in the emitting process, so it reads through the same sandboxed
  connection and transaction.
  """
  def observe_custodian_removals do
    handler_id = "custodian-removed-observer-#{System.unique_integer([:positive])}"

    :ok =
      :telemetry.attach(
        handler_id,
        [:kanban, :audit, :legal_hold_custodian_removed],
        &__MODULE__.handle_custodian_removed/4,
        %{pid: self()}
      )

    ExUnit.Callbacks.on_exit(fn -> :telemetry.detach(handler_id) end)
    :ok
  end

  @doc false
  def handle_custodian_removed(_event, _measurements, %{removed_user_id: id}, %{pid: pid}) do
    if self() == pid do
      present? = from(u in User, where: u.id == ^id) |> Repo.exists?()
      send(pid, {:custodian_removed, id, Repo.in_transaction?(), present?})
    end

    :ok
  end

  @doc "The recorded `legal_hold_deletion_refused` events, oldest first."
  def deletion_refusals do
    AuditLog.list_events([action: "legal_hold_deletion_refused"], order: :asc)
  end
end
