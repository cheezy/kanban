defmodule Kanban.ForecastsFixtures do
  @moduledoc """
  Test helpers that store `Kanban.Forecasts` rows directly, so a read-path test
  can pin the exact p85 date a target or program reads without running a
  simulation.
  """

  alias Kanban.Forecasts.ProgramForecast
  alias Kanban.Forecasts.TargetForecast
  alias Kanban.Programs.Program
  alias Kanban.Repo
  alias Kanban.Targets.DeliveryTarget

  @doc """
  Stores a forecast row for `target` whose p85 date is `p85_date` (`nil` stores
  a row with no dates, as a `no_throughput` recompute does).
  """
  def target_forecast_fixture(%DeliveryTarget{id: id}, p85_date, attrs \\ %{}) do
    %TargetForecast{target_id: id}
    |> struct!(forecast_fields(p85_date, attrs))
    |> Repo.insert!()
  end

  @doc """
  Stores a forecast row for `program` whose p85 date is `p85_date`.
  """
  def program_forecast_fixture(%Program{id: id}, p85_date, attrs \\ %{}) do
    %ProgramForecast{program_id: id}
    |> struct!(forecast_fields(p85_date, attrs))
    |> Repo.insert!()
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

  defp forecast_fields(%Date{} = p85_date, attrs) do
    Enum.into(attrs, %{
      p50_date: Date.add(p85_date, -1),
      p85_date: p85_date,
      p95_date: Date.add(p85_date, 1),
      remaining: 1,
      sample_days: 28,
      trials: 1000,
      outcome: "forecast",
      computed_at: DateTime.utc_now()
    })
  end
end
