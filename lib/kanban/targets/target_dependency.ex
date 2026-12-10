defmodule Kanban.Targets.TargetDependency do
  @moduledoc """
  One dependency edge between two delivery targets: `dependent` cannot start
  until `predecessor` is done.

  Edges are written only by `Kanban.Targets.Dependencies`, which checks the
  owner, visibility, archiving, the predecessor cap and cycles first. Both ids
  are set on the struct by that module and never cast from params, the same
  way `Kanban.Targets.DeliveryTarget` keeps `owner_id` and `program_id` out of
  its changesets. Deleting either target deletes the edge.
  """
  use Ecto.Schema

  import Ecto.Changeset

  alias Kanban.Targets.DeliveryTarget

  @type t :: %__MODULE__{}

  schema "target_dependencies" do
    belongs_to :dependent, DeliveryTarget
    belongs_to :predecessor, DeliveryTarget

    timestamps(type: :utc_datetime_usec)
  end

  @doc """
  The insert changeset for an edge whose ids are already set on the struct.
  Casts nothing; maps the table's constraints to changeset errors.
  """
  @spec insert_changeset(t()) :: Ecto.Changeset.t()
  def insert_changeset(%__MODULE__{} = dependency) do
    dependency
    |> change()
    |> unique_constraint([:dependent_id, :predecessor_id])
    |> check_constraint(:predecessor_id, name: :target_dependencies_not_self)
    |> foreign_key_constraint(:dependent_id)
    |> foreign_key_constraint(:predecessor_id)
  end
end
