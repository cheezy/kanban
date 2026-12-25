defmodule Kanban.Repo.Migrations.AddUserWaitToTasks do
  @moduledoc """
  Adds what a claimed task's agent has stopped to ask its user, and since when
  (W3374): `user_wait_kind` (`permission` or `question`) and
  `user_wait_started_at`. Both are null on every existing row, and nothing about
  the prompt itself is ever stored.

  Both are claim state rather than content, so the legal-hold revision trigger
  excludes them, as it does `last_signal_at`: `up` reinstalls it from
  `Kanban.LegalHolds.Guards.RevisionTriggers`, whose text names the two new
  columns. `down` leaves the trigger text in place, since excluding a column
  that does not exist changes nothing.
  """
  use Ecto.Migration

  alias Kanban.LegalHolds.Guards.RevisionTriggers

  def up do
    alter table(:tasks) do
      add :user_wait_kind, :string
      add :user_wait_started_at, :utc_datetime_usec
    end

    flush()

    Enum.each(RevisionTriggers.reinstall_statements(), &execute/1)
  end

  def down do
    alter table(:tasks) do
      remove :user_wait_kind
      remove :user_wait_started_at
    end
  end
end
