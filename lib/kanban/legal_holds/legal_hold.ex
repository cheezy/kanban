defmodule Kanban.LegalHolds.LegalHold do
  @moduledoc """
  A legal hold on an Organization, one of its workspaces or one of its boards
  (RETENTION-AND-LEGAL-HOLD-DESIGN.md section 9.2).

  A hold is a permanent record: it is never deleted, only released, and its
  matter name, scope and audit pause are fixed once it is placed. The
  database enforces that with the guard triggers in the
  `create_legal_holds` migration, and this schema has a create changeset
  only. To hold a different scope, place a new hold.

  The `reason` may carry privileged legal detail, so it is encrypted at rest
  (`Kanban.Encryption.EncryptedBinary`) and redacted from inspection. Its
  2,000-character limit is checked here, before encryption, because the
  database only sees ciphertext. The matter name is stored in plain text but
  redacted from inspection too, and `Kanban.Repo.QueryLogger` logs every text
  param of a `legal_holds` query as `"**redacted**"`, so neither reaches a
  log line.

  `released_at` is never cast: the nightly release sets it once a release
  request is due (`Kanban.LegalHolds.ReleaseRequest`).
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Kanban.Accounts.User
  alias Kanban.ChangesetText
  alias Kanban.Organizations.Organization

  @type t :: %__MODULE__{}
  @type scope_type :: :organization | :workspace | :board

  @scope_types [:organization, :workspace, :board]
  @max_matter_name 120
  @max_reason 2_000

  schema "legal_holds" do
    belongs_to :organization, Organization
    field :matter_name, :string, redact: true
    field :reason, Kanban.Encryption.EncryptedBinary, redact: true
    field :scope_type, Ecto.Enum, values: @scope_types
    field :scope_id, :integer
    field :pauses_audit_retention, :boolean, default: false
    belongs_to :placed_by, User
    field :placed_at, :utc_datetime
    field :released_at, :utc_datetime
  end

  @doc """
  A changeset placing a new hold.

  The caller sets `organization_id` and `placed_by_id` on the struct; they are
  never cast. `placed_at` is `now`, truncated to the second. Only the matter
  name, reason, scope and audit pause are cast, and the pause is allowed only
  for an Organization scope. Whether `scope_id` belongs to the Organization is
  the context's check, not this changeset's.
  """
  @spec create_changeset(t(), map(), DateTime.t()) :: Ecto.Changeset.t()
  def create_changeset(%__MODULE__{} = hold, attrs, now \\ DateTime.utc_now()) do
    hold
    |> cast(attrs, [:matter_name, :reason, :scope_type, :scope_id, :pauses_audit_retention])
    |> ChangesetText.validate_storable([:matter_name, :reason])
    |> validate_required([:matter_name, :reason, :scope_type, :scope_id])
    |> ChangesetText.validate_visible([:matter_name, :reason])
    |> validate_length(:matter_name, max: @max_matter_name, count: :codepoints)
    |> validate_length(:reason, max: @max_reason, count: :codepoints)
    |> validate_audit_pause_scope()
    |> put_change(:placed_at, DateTime.truncate(now, :second))
    |> check_constraint(:scope_type, name: :legal_holds_scope_type_check)
    |> check_constraint(:pauses_audit_retention, name: :legal_holds_audit_pause_scope_check)
    |> foreign_key_constraint(:organization_id)
  end

  defp validate_audit_pause_scope(changeset) do
    case {get_field(changeset, :pauses_audit_retention), get_field(changeset, :scope_type)} do
      {true, scope_type} when scope_type != :organization ->
        add_error(changeset, :pauses_audit_retention, "is only allowed for an Organization hold")

      _ ->
        changeset
    end
  end
end
