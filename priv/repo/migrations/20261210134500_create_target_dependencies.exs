defmodule Kanban.Repo.Migrations.CreateTargetDependencies do
  use Ecto.Migration

  # One row per "dependent must wait for predecessor" edge between delivery
  # targets, written only by Kanban.Targets.Dependencies (W3157). Deleting
  # either target deletes its edges in both directions.
  def change do
    create table(:target_dependencies) do
      add :dependent_id, references(:delivery_targets, on_delete: :delete_all), null: false
      add :predecessor_id, references(:delivery_targets, on_delete: :delete_all), null: false

      timestamps(type: :utc_datetime_usec)
    end

    # One edge per pair; also the dependent_id cascade index and the index the
    # predecessor walk and the 20-predecessor count read.
    create unique_index(:target_dependencies, [:dependent_id, :predecessor_id])

    # The dependent walk and the predecessor_id cascade.
    create index(:target_dependencies, [:predecessor_id])

    create constraint(:target_dependencies, :target_dependencies_not_self,
             check: "dependent_id <> predecessor_id"
           )
  end
end
