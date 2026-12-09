defmodule Kanban.LegalHolds.ReleaseRequest do
  @moduledoc """
  A request to release a legal hold (RETENTION-AND-LEGAL-HOLD-DESIGN.md
  sections 6.6 and 9.2, D10 and D20).

  Each request is its own row and is never deleted. It takes effect 7 days
  after it is made (`effective_at`), and a hold has at most one open request
  (neither cancelled nor applied). A cancel sets `cancelled_at` and
  `cancelled_by_id` and clears nothing, and a request after a cancel is a new
  row, so every note anyone gave stays on record. The nightly release sets
  `applied_at` together with the hold's `released_at`.

  The note, requester, `requested_at` and `effective_at` never change. The
  database enforces that with the guard triggers in the `create_legal_holds`
  migration, and this schema has a create changeset only.

  The note may carry legal detail, so it is redacted from inspection, and
  `Kanban.Repo.QueryLogger` logs every text param of a
  `legal_hold_release_requests` query as `"**redacted**"`.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Kanban.Accounts.User
  alias Kanban.ChangesetText
  alias Kanban.LegalHolds.LegalHold

  @type t :: %__MODULE__{}

  @release_wait_days 7
  @max_note 500

  schema "legal_hold_release_requests" do
    belongs_to :legal_hold, LegalHold
    belongs_to :requested_by, User
    field :requested_at, :utc_datetime
    field :note, :string, redact: true
    field :effective_at, :utc_datetime
    field :cancelled_at, :utc_datetime
    belongs_to :cancelled_by, User
    field :applied_at, :utc_datetime
  end

  @doc """
  A changeset for a new release request.

  The caller sets `legal_hold_id` and `requested_by_id` on the struct; they
  are never cast. Only the note is cast. `requested_at` is `now`, truncated to
  the second, and `effective_at` is 7 days after it.
  """
  @spec create_changeset(t(), map(), DateTime.t()) :: Ecto.Changeset.t()
  def create_changeset(%__MODULE__{} = request, attrs, now \\ DateTime.utc_now()) do
    requested_at = DateTime.truncate(now, :second)

    request
    |> cast(attrs, [:note])
    |> ChangesetText.validate_storable([:note])
    |> validate_required([:note])
    |> ChangesetText.validate_visible([:note])
    |> validate_length(:note, max: @max_note, count: :codepoints)
    |> put_change(:requested_at, requested_at)
    |> put_change(:effective_at, DateTime.add(requested_at, @release_wait_days, :day))
    |> check_constraint(:effective_at, name: :legal_hold_release_requests_effective_at_check)
    |> unique_constraint(:legal_hold_id, name: :legal_hold_release_requests_one_open_index)
    |> foreign_key_constraint(:legal_hold_id)
  end
end
