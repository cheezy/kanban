defmodule Kanban.Repo.Migrations.CreateBoardDailyThroughputs do
  use Ecto.Migration

  # One row per board per UTC day with at least one completed non-goal task,
  # written only by Kanban.Metrics.Throughput (W2978). Days without
  # completions have no row; reads fill them with zeros.
  def change do
    create table(:board_daily_throughputs) do
      add :board_id, references(:boards, on_delete: :delete_all), null: false
      add :day, :date, null: false
      add :completed_count, :integer, null: false

      timestamps(type: :utc_datetime)
    end

    # Leads with board_id, so it also serves the per-board window read and
    # the foreign key's cascade.
    create unique_index(:board_daily_throughputs, [:board_id, :day])

    create constraint(:board_daily_throughputs, :completed_count_must_be_positive,
             check: "completed_count > 0"
           )
  end
end
