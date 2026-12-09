defmodule Kanban.LegalHoldsFixtures do
  @moduledoc """
  Test helpers for legal holds and their release requests.

  Holds and requests are inserted straight through their create changesets.
  Their rows can never be deleted, so a fixture must only ever be used inside
  a sandboxed test transaction, which rolls them back: never commit one.
  """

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
end
