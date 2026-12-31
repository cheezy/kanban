defmodule Kanban.Programs.Program do
  @moduledoc """
  A program is a dated outcome (name + target_date) that groups delivery
  targets, one level above them.

  A `Kanban.Targets.DeliveryTarget` belongs to at most one program via the
  nullable `delivery_targets.program_id`, which nullifies when the program is
  deleted — removing a program never removes its targets. Programs contain only
  targets and never nest.

  Programs are owned by a user; the owner reference is nullable and nullifies
  when the user is removed. Ownership is set server-side on the struct and is
  never cast from params.

  `archived_at` is the archive flag: `nil` means active, a timestamp means
  archived.

  `last_notified_status`, `status_changed_at`, `status_time_zone` and
  `status_target_date` are NOT a stored status: like the same four on
  `Kanban.Targets.DeliveryTarget`, they are a notification watermark, and no
  read path may display or trust them. Only `status_changeset/2` casts them.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Kanban.ChangesetDate
  alias Kanban.ChangesetText

  @statuses ~w(on_track at_risk missed complete)

  schema "programs" do
    field :name, :string
    field :target_date, :date
    field :description, :string
    field :archived_at, :utc_datetime_usec
    field :last_notified_status, :string
    field :status_changed_at, :utc_datetime
    field :status_time_zone, :string, redact: true
    field :status_target_date, :date

    belongs_to :owner, Kanban.Accounts.User

    timestamps(type: :utc_datetime_usec)
  end

  @doc false
  def changeset(program, attrs) do
    # :owner_id is intentionally NOT cast — ownership is set server-side on the
    # struct (%Program{owner_id: current_user.id}), never from request params,
    # the same rule as Kanban.Targets.DeliveryTarget.changeset/2. The
    # watermark fields and archived_at are not cast either: only
    # status_changeset/2 and archive_changeset/2 write them. The
    # foreign_key_constraint below still guards DB-level integrity.
    program
    |> cast(attrs, [:name, :target_date, :description])
    |> ChangesetText.validate_storable([:name, :description])
    |> validate_required([:name, :target_date])
    |> ChangesetText.validate_visible([:name])
    |> ChangesetDate.validate_calendar_year([:target_date])
    # programs.name is varchar(255): longer values would raise on insert, and
    # trailing spaces past 255 would be cut silently by Postgres.
    |> validate_length(:name, max: 255, count: :codepoints)
    |> foreign_key_constraint(:owner_id)
  end

  @doc """
  Sets or clears `archived_at` — pass a timestamp to archive, `nil` to
  unarchive.

  `:archived_at` is the only castable field, mirroring
  `Kanban.Targets.DeliveryTarget.archive_changeset/2`, so archiving is never a
  path to forging a program's owner.
  """
  def archive_changeset(program, attrs) do
    cast(program, attrs, [:archived_at])
  end

  @doc """
  Records the status a sweeper observed, when it changed, and the time zone and
  target date it was worked out with.

  Server-set only, never built from request params, and the only changeset
  that casts these four fields. `changeset/2` and `archive_changeset/2` ignore
  them.
  """
  def status_changeset(program, attrs) do
    program
    |> cast(attrs, [
      :last_notified_status,
      :status_changed_at,
      :status_time_zone,
      :status_target_date
    ])
    |> validate_required([:last_notified_status, :status_changed_at])
    |> validate_inclusion(:last_notified_status, @statuses)
  end
end
