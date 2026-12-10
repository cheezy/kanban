defmodule Kanban.Forecasts.TargetForecast do
  @moduledoc """
  One delivery target's stored Monte Carlo forecast, a row of
  `target_forecasts`.

  Written only by `Kanban.Forecasts.recompute_target/2`, at most one row per
  target, and deleted with the target. The dates are `nil` when `outcome` is
  not `"forecast"`, or — for `"beyond_horizon"` — for each percentile that fell
  beyond the simulation horizon. The row carries aggregate dates and counts
  only, never a title or any task data.

  `start_p50_date` is the median day the target can start once its
  predecessors finish (see "Dependencies" in `Kanban.Forecasts`). It is `nil`
  when that median start is today or earlier, including when the target has
  no predecessors, and when the median predecessor finish is beyond the
  horizon. Program rows have no such field.
  """
  use Ecto.Schema

  import Ecto.Changeset

  alias Kanban.Forecasts.Compute

  @type t :: %__MODULE__{}

  schema "target_forecasts" do
    belongs_to :target, Kanban.Targets.DeliveryTarget
    field :p50_date, :date
    field :p85_date, :date
    field :p95_date, :date
    field :remaining, :integer
    field :sample_days, :integer
    field :trials, :integer
    field :outcome, :string
    field :computed_at, :utc_datetime_usec
    field :start_p50_date, :date

    timestamps(type: :utc_datetime)
  end

  @doc """
  Casts a computed forecast. Every field is set by `Kanban.Forecasts`; none
  comes from user input.
  """
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(forecast, attrs) do
    forecast
    |> cast(attrs, [:target_id, :start_p50_date | Compute.fields()])
    |> validate_required([:target_id | Compute.required_fields()])
    |> Compute.validate_forecast()
    |> foreign_key_constraint(:target_id)
    |> unique_constraint(:target_id)
  end
end
