defmodule Kanban.Repo.Migrations.CreatePrograms do
  use Ecto.Migration

  def change do
    create table(:programs) do
      add :name, :string, null: false
      add :target_date, :date, null: false
      add :description, :text
      add :owner_id, references(:users, on_delete: :nilify_all), null: true
      add :archived_at, :utc_datetime_usec
      add :last_notified_status, :string
      add :status_changed_at, :utc_datetime

      timestamps(type: :utc_datetime_usec)
    end

    create index(:programs, [:owner_id])

    # A delivery target may belong to at most one program. Nullable (targets
    # without a program are the common case), indexed, and nullified when the
    # program is removed — deleting a program never deletes its targets.
    alter table(:delivery_targets) do
      add :program_id, references(:programs, on_delete: :nilify_all)
    end

    create index(:delivery_targets, [:program_id])
  end
end
