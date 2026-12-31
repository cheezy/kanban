defmodule Kanban.Repo.Migrations.CreateGoalProgressFollowers do
  @moduledoc """
  Creates `goal_progress_followers`, the goals a device keeps on its lock
  screen (docs/plans/NATIVE-MOBILE-APPS-1.1-PLAN.md §2.2).

  One row per device and goal. An iPhone's row holds its Live Activity's push
  token and that token's environment, always both or neither, and an ended row
  holds no token. A row is deleted with its device or its goal.
  """
  use Ecto.Migration

  def change do
    create table(:goal_progress_followers) do
      add :device_id, references(:user_devices, on_delete: :delete_all), null: false
      add :goal_id, references(:tasks, on_delete: :delete_all), null: false
      add :activity_token, :text
      add :environment, :string
      add :last_state, :map
      add :started_at, :utc_datetime, null: false
      add :ended_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:goal_progress_followers, [:device_id, :goal_id])
    create index(:goal_progress_followers, [:goal_id])
    create_token_constraints()
  end

  defp create_token_constraints do
    create constraint(:goal_progress_followers, :goal_progress_followers_environment,
             check: "environment IN ('sandbox', 'production')"
           )

    create constraint(:goal_progress_followers, :goal_progress_followers_token_pair,
             check: "(activity_token IS NULL) = (environment IS NULL)"
           )

    create constraint(:goal_progress_followers, :goal_progress_followers_ended_token,
             check: "ended_at IS NULL OR activity_token IS NULL"
           )
  end
end
