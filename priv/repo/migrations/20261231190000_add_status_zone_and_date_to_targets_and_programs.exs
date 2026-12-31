defmodule Kanban.Repo.Migrations.AddStatusZoneAndDateToTargetsAndPrograms do
  @moduledoc """
  The time zone and the target date a target's or a program's
  `last_notified_status` was worked out with (W3453), so the status sweeper can
  tell a status that changed because its owner's time zone did from one that
  changed because the date or the work did.

  Both columns are nullable with no default. An empty zone means UTC, the only
  zone the sweeper used before them, and an empty date means it is not known, so
  there is nothing to backfill. The sweeper fills both as it goes.

  The `lock_timeout` keeps a waiting lock from queueing every request behind it;
  when it runs out, nothing has changed and the migration can be run again.
  """
  use Ecto.Migration

  def after_begin do
    repo().query!("SET LOCAL lock_timeout TO '5s'")
  end

  def change do
    alter table(:delivery_targets) do
      add :status_time_zone, :string
      add :status_target_date, :date
    end

    alter table(:programs) do
      add :status_time_zone, :string
      add :status_target_date, :date
    end
  end
end
