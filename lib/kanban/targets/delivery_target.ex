defmodule Kanban.Targets.DeliveryTarget do
  @moduledoc """
  A delivery target groups goals toward a dated outcome (name + target_date).

  A goal-type task may belong to a delivery target via `tasks.target_id`
  (see `Kanban.Tasks.Task`). Targets are owned by a user; the owner reference
  is nullable and nullifies when the user is removed.

  A target may belong to at most one `Kanban.Programs.Program` via the
  nullable `program_id`, which nullifies when the program is deleted.
  `changeset/2` never casts `program_id`; membership is written only by
  `Kanban.Programs.assign_target/3` and `Kanban.Programs.unassign_target/2`,
  which require the caller to own the program and to be able to see the
  target.

  `archived_at` is the archive flag: `nil` means active, a timestamp means
  archived. A target's delivery status is always derived at read time by
  `Kanban.Targets.Status.derive/4` (through
  `Kanban.Targets.list_targets_with_status/2`).

  `last_notified_status` and `status_changed_at` are NOT a stored status: they
  are the watermark `Kanban.Notifications.TargetStatusWorker` uses to notice a
  change and notify the owner once. They lag the derived status by up to an
  hour, are computed in the owner's stored time zone rather than a viewer's, and
  no read path may display or trust them. `status_time_zone` and
  `status_target_date` are the zone and the target date that status was worked
  out with, so the worker can tell a change of zone from a change of the target;
  an empty zone means UTC. The zone is the owner's, so it is redacted when a
  target is inspected. Only `status_changeset/2` casts the four.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Kanban.ChangesetDate
  alias Kanban.ChangesetText

  @statuses ~w(on_track at_risk missed complete)

  schema "delivery_targets" do
    field :name, :string
    field :target_date, :date
    field :description, :string
    field :archived_at, :utc_datetime_usec
    field :last_notified_status, :string
    field :status_changed_at, :utc_datetime
    field :status_time_zone, :string, redact: true
    field :status_target_date, :date

    belongs_to :owner, Kanban.Accounts.User
    belongs_to :program, Kanban.Programs.Program

    timestamps(type: :utc_datetime_usec)
  end

  @doc false
  def changeset(delivery_target, attrs) do
    # :owner_id is intentionally NOT cast — ownership is set server-side on the
    # struct (%DeliveryTarget{owner_id: current_user.id}), never from request
    # params. Casting it would let a caller forge a target's owner via
    # target[owner_id]. This mirrors the D94 sender_id pattern in
    # Kanban.Messages.Message. :program_id is not cast either, so a form
    # cannot move a target into someone else's program; membership is written
    # only by Kanban.Programs.assign_target/3 and unassign_target/2, which
    # check the caller owns the program and can see the target. The
    # foreign_key_constraints below still guard DB-level integrity.
    delivery_target
    |> cast(attrs, [:name, :target_date, :description])
    |> ChangesetText.validate_storable([:name, :description])
    |> validate_required([:name, :target_date])
    |> ChangesetText.validate_visible([:name])
    |> ChangesetDate.validate_calendar_year([:target_date])
    # delivery_targets.name is varchar(255): longer values would raise on insert.
    |> validate_length(:name, max: 255, count: :codepoints)
    |> foreign_key_constraint(:owner_id)
    |> foreign_key_constraint(:program_id)
  end

  @doc """
  Sets or clears `archived_at` — pass a timestamp to archive, `nil` to
  unarchive.

  One changeset serves both directions, mirroring
  `Kanban.Tasks.Task.archive_changeset/2`, which `Kanban.Tasks.Archiving` uses
  to archive *and* to unarchive (by passing `archived_at: nil`).

  `:archived_at` is the only castable field. `:owner_id` in particular is not
  cast here for the same reason as in `changeset/2` above — archiving must
  never be a path to forging a target's owner.
  """
  def archive_changeset(delivery_target, attrs) do
    cast(delivery_target, attrs, [:archived_at])
  end

  @doc """
  Records the status the target-status sweeper observed, when it changed, and
  the time zone and target date it was worked out with.

  Server-set only: built by `Kanban.Targets.StatusWatermark`, never from
  request params, and the only changeset that casts these four fields.
  `changeset/2` (the target form) and `archive_changeset/2` ignore them.
  """
  def status_changeset(delivery_target, attrs) do
    delivery_target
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
