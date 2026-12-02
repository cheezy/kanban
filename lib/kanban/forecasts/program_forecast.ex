defmodule Kanban.Forecasts.ProgramForecast do
  @moduledoc """
  One program's stored Monte Carlo forecast, a row of `program_forecasts`.

  Written only by `Kanban.Forecasts.recompute_program/2` from the pooled
  goals and boards of every member target, at most one row per program, and
  deleted with the program. Field meanings match
  `Kanban.Forecasts.TargetForecast`.
  """
  use Ecto.Schema

  import Ecto.Changeset

  alias Kanban.Forecasts.Compute

  @type t :: %__MODULE__{}

  schema "program_forecasts" do
    belongs_to :program, Kanban.Programs.Program
    field :p50_date, :date
    field :p85_date, :date
    field :p95_date, :date
    field :remaining, :integer
    field :sample_days, :integer
    field :trials, :integer
    field :outcome, :string
    field :computed_at, :utc_datetime_usec

    timestamps(type: :utc_datetime)
  end

  @doc """
  Casts a computed forecast. Every field is set by `Kanban.Forecasts`; none
  comes from user input.
  """
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(forecast, attrs) do
    forecast
    |> cast(attrs, [:program_id | Compute.fields()])
    |> validate_required([:program_id | Compute.required_fields()])
    |> Compute.validate_forecast()
    |> foreign_key_constraint(:program_id)
    |> unique_constraint(:program_id)
  end
end
