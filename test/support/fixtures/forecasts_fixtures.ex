defmodule Kanban.ForecastsFixtures do
  @moduledoc """
  Test helpers that store `Kanban.Forecasts` rows directly, so a read-path test
  can pin the exact p50 date (the estimate) a target or program reads without running a
  simulation.
  """

  alias Kanban.Forecasts.ProgramForecast
  alias Kanban.Forecasts.TargetForecast
  alias Kanban.Programs.Program
  alias Kanban.Repo
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Tasks
  alias Kanban.TasksFixtures

  @doc """
  Stores a forecast row for `target` whose p50 date is `p50_date`, with its
  p85 and p95 dates one and two days later (`nil` stores a row with no dates,
  as a `no_throughput` recompute does). Pass `attrs` to override any field.
  """
  def target_forecast_fixture(%DeliveryTarget{id: id}, p50_date, attrs \\ %{}) do
    %TargetForecast{target_id: id}
    |> struct!(forecast_fields(p50_date, attrs))
    |> Repo.insert!()
  end

  @doc """
  Stores a forecast row for `program` whose p50 date is `p50_date`, laid out
  as `target_forecast_fixture/3` lays out a target's.
  """
  def program_forecast_fixture(%Program{id: id}, p50_date, attrs \\ %{}) do
    %ProgramForecast{program_id: id}
    |> struct!(forecast_fields(p50_date, attrs))
    |> Repo.insert!()
  end

  @doc """
  Puts a goal on `target` in `doing` with a lead-time history behind it: 9
  children completed in `done` 10 days ago at an exact 3-day lead, plus one
  still open in `doing`. The history sits inside the 90-day lead-time window,
  so with no stored forecast the target has a lead-time estimate a few days
  out. Returns the goal.
  """
  def lead_time_history_goal_fixture(%DeliveryTarget{} = target, doing, done) do
    goal = TasksFixtures.task_fixture(doing, %{type: :goal})
    {:ok, goal} = Tasks.update_task(goal, %{target_id: target.id})
    completed_at = DateTime.utc_now(:second) |> DateTime.add(-10 * 86_400)
    inserted_at = completed_at |> DateTime.add(-3 * 86_400) |> DateTime.to_naive()

    for _ <- 1..9 do
      done
      |> TasksFixtures.task_fixture(%{parent_id: goal.id})
      |> Ecto.Changeset.change(
        status: :completed,
        completed_at: completed_at,
        inserted_at: inserted_at
      )
      |> Repo.update!()
    end

    TasksFixtures.task_fixture(doing, %{parent_id: goal.id})
    goal
  end

  defp forecast_fields(nil, attrs) do
    Enum.into(attrs, %{
      p50_date: nil,
      p85_date: nil,
      p95_date: nil,
      remaining: 1,
      sample_days: 0,
      trials: nil,
      outcome: "no_throughput",
      computed_at: DateTime.utc_now()
    })
  end

  defp forecast_fields(%Date{} = p50_date, attrs) do
    Enum.into(attrs, %{
      p50_date: p50_date,
      p85_date: Date.add(p50_date, 1),
      p95_date: Date.add(p50_date, 2),
      remaining: 1,
      sample_days: 28,
      trials: 1000,
      outcome: "forecast",
      computed_at: DateTime.utc_now()
    })
  end
end
