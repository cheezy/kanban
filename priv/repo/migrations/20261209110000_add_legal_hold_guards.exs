defmodule Kanban.Repo.Migrations.AddLegalHoldGuards do
  @moduledoc """
  Adds the database guards for legal holds (design §7.2): the function
  `board_legal_hold_active(bigint)`, three guard functions, and triggers that
  refuse deleting a held row, moving one out of its hold, or truncating a
  guarded table while any hold is active. A refusal raises SQLSTATE `KLH01`.

  The statements come from `Kanban.LegalHolds.Guards`, the one place their
  text lives, so `Kanban.Release.legal_hold_status/0` checks the live catalog
  against exactly what this migration created. Because this migration runs
  that live code at its own position, `Guards` must never reference an object
  created by a later migration. Every trigger is `ENABLE ALWAYS`, so it also
  fires under `session_replication_role = replica`.

  The application role owns these tables and could drop or disable the
  triggers (§7.4); `legal_hold_status/0` is how an operator sees that.

  Any later migration that deletes or moves task data (boards, columns,
  tasks, comments, attachments, history, labels) must check for active legal
  holds first, or it will fail on `KLH01` — or, if it disables these
  triggers, destroy held data (§16).
  """
  use Ecto.Migration

  alias Kanban.LegalHolds.Guards

  def up do
    Enum.each(Guards.up_statements(), &execute/1)
  end

  def down do
    Enum.each(Guards.down_statements(), &execute/1)
  end
end
