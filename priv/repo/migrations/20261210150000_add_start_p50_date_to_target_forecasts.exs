defmodule Kanban.Repo.Migrations.AddStartP50DateToTargetForecasts do
  use Ecto.Migration

  # The median day a target can start once its predecessors finish, written by
  # Kanban.Forecasts.recompute_target/2 (W3159). Nullable: nil when the median
  # start is today or earlier, or when the target has no predecessors.
  def change do
    alter table(:target_forecasts) do
      add :start_p50_date, :date
    end
  end
end
