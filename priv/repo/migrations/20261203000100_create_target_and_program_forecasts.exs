defmodule Kanban.Repo.Migrations.CreateTargetAndProgramForecasts do
  use Ecto.Migration

  # One stored Monte Carlo forecast per delivery target and per program,
  # written only by Kanban.Forecasts (W2980) and deleted with its parent.
  # The dates are nullable: a forecast with nothing remaining, no throughput
  # or a percentile beyond the horizon stores nil and an outcome saying why.
  def change do
    for {table, parent, parent_table} <- [
          {:target_forecasts, :target_id, :delivery_targets},
          {:program_forecasts, :program_id, :programs}
        ] do
      create table(table) do
        add parent, references(parent_table, on_delete: :delete_all), null: false
        add :p50_date, :date
        add :p85_date, :date
        add :p95_date, :date
        add :remaining, :integer, null: false
        add :sample_days, :integer, null: false
        add :trials, :integer
        add :outcome, :string, null: false
        add :computed_at, :utc_datetime_usec, null: false

        timestamps(type: :utc_datetime)
      end

      # One row per parent; also the upsert's conflict target and the
      # foreign key's cascade index.
      create unique_index(table, [parent])

      create constraint(table, :outcome_must_be_known,
               check:
                 "outcome IN ('forecast', 'nothing_remaining', 'no_throughput', 'beyond_horizon')"
             )
    end
  end
end
