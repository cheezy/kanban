defmodule Kanban.LegalHolds.EmailFacts do
  @moduledoc """
  What a legal hold email shows, read when it is sent
  (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §11.2, §12.3, D15).

  The email jobs carry ids only, never the matter name or a release note, so
  `Kanban.Notifications.LegalHoldEmailWorker` reads them here: the matter name
  and scope from the hold, and the note, requester and date from the one
  release request the job names. Holds and requests are never deleted and
  those columns never change, so the email shows what was true when the job
  was queued. The reason is never loaded.

  It takes no scope: the worker has already checked that the recipient is an
  enabled org-admin of the Organization, and a hold or request is matched
  together with that Organization, so another Organization's id is
  `:not_found`.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.LegalHolds.LegalHold
  alias Kanban.LegalHolds.ReleaseRequest
  alias Kanban.LegalHolds.Scopes
  alias Kanban.Repo

  @type request :: %{
          note: String.t(),
          requested_by_id: pos_integer() | nil,
          effective_at: DateTime.t(),
          cancelled_by_id: pos_integer() | nil
        }

  @type t :: %{
          matter_name: String.t(),
          scope_type: LegalHold.scope_type(),
          scope_name: String.t() | nil,
          request: request() | nil
        }

  @doc """
  The facts for an email about `hold_id` of `organization_id` and, when
  `request_id` is not `nil`, that hold's release request `request_id`.
  Returns `{:error, :not_found}` when either is not there.
  """
  @spec fetch(pos_integer(), pos_integer(), pos_integer() | nil) ::
          {:ok, t()} | {:error, :not_found}
  def fetch(organization_id, hold_id, request_id) do
    with {:ok, hold} <- fetch_hold(organization_id, hold_id),
         {:ok, request} <- fetch_request(hold_id, request_id) do
      {:ok,
       %{
         matter_name: hold.matter_name,
         scope_type: hold.scope_type,
         scope_name: Scopes.names(organization_id, [hold])[hold.id],
         request: request
       }}
    end
  end

  defp fetch_hold(organization_id, hold_id) do
    from(h in LegalHold,
      where: h.id == ^hold_id and h.organization_id == ^organization_id,
      select: struct(h, [:id, :organization_id, :matter_name, :scope_type, :scope_id])
    )
    |> Repo.one()
    |> found()
  end

  defp fetch_request(_hold_id, nil), do: {:ok, nil}

  defp fetch_request(hold_id, request_id) do
    from(r in ReleaseRequest,
      where: r.id == ^request_id and r.legal_hold_id == ^hold_id,
      select: %{
        note: r.note,
        requested_by_id: r.requested_by_id,
        effective_at: r.effective_at,
        cancelled_by_id: r.cancelled_by_id
      }
    )
    |> Repo.one()
    |> found()
  end

  defp found(nil), do: {:error, :not_found}
  defp found(row), do: {:ok, row}
end
