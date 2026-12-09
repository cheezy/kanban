defmodule Kanban.LegalHolds.ReleaseRequestTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures

  alias Kanban.LegalHolds.ReleaseRequest

  defp new_request, do: %ReleaseRequest{legal_hold_id: 1, requested_by_id: 1}

  describe "create_changeset/3" do
    test "requires a note of at most 500 characters and sets effective_at 7 days after requested_at" do
      now = ~U[2026-12-09 10:11:12.987654Z]

      changeset =
        ReleaseRequest.create_changeset(new_request(), %{note: String.duplicate("n", 500)}, now)

      assert changeset.valid?
      assert get_change(changeset, :requested_at) == ~U[2026-12-09 10:11:12Z]
      assert get_change(changeset, :effective_at) == ~U[2026-12-16 10:11:12Z]

      assert %{note: ["should be at most 500 character(s)"]} =
               errors_on(
                 ReleaseRequest.create_changeset(new_request(), %{
                   note: String.duplicate("n", 501)
                 })
               )

      assert %{note: ["can't be blank"]} =
               errors_on(ReleaseRequest.create_changeset(new_request(), %{}))

      assert %{note: ["can't be blank"]} =
               errors_on(ReleaseRequest.create_changeset(new_request(), %{note: " \n "}))

      assert %{note: ["contains characters that are not allowed"]} =
               errors_on(ReleaseRequest.create_changeset(new_request(), %{note: "a\0b"}))
    end

    test "never casts the hold, requester or dates" do
      changeset =
        ReleaseRequest.create_changeset(new_request(), %{
          note: "Closed.",
          legal_hold_id: 99,
          requested_by_id: 99,
          effective_at: ~U[2020-01-01 00:00:00Z],
          cancelled_at: ~U[2020-01-01 00:00:00Z],
          cancelled_by_id: 99,
          applied_at: ~U[2020-01-01 00:00:00Z]
        })

      assert get_field(changeset, :legal_hold_id) == 1
      assert get_field(changeset, :requested_by_id) == 1

      effective_at = get_field(changeset, :effective_at)
      assert DateTime.diff(effective_at, get_field(changeset, :requested_at), :day) == 7

      for field <- [:cancelled_at, :cancelled_by_id, :applied_at] do
        assert get_field(changeset, field) == nil
      end
    end

    test "inserts a request the database's effective_at check accepts" do
      user = user_fixture()
      hold = legal_hold_fixture(organization_fixture(), user)

      request = release_request_fixture(hold, user)
      stored = Repo.get!(ReleaseRequest, request.id)

      assert stored.requested_at == request.requested_at
      assert stored.effective_at == DateTime.add(request.requested_at, 7, :day)
    end
  end
end
