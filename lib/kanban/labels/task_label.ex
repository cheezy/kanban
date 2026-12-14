defmodule Kanban.Labels.TaskLabel do
  @moduledoc """
  Join schema between tasks and labels.

  The `[task_id, label_id]` pair is unique in the database, so concurrent
  edits cannot duplicate a row. Both foreign keys cascade on delete: removing
  a label or a task removes only its join rows.
  """
  use Ecto.Schema
  import Ecto.Changeset

  schema "task_labels" do
    belongs_to :task, Kanban.Tasks.Task
    belongs_to :label, Kanban.Labels.Label

    timestamps()
  end

  @doc """
  The changeset for one task's label: both ids are required, must name an
  existing task and label, and the pair must be new.
  """
  @spec changeset(%__MODULE__{}, map()) :: Ecto.Changeset.t()
  def changeset(%__MODULE__{} = task_label, attrs) do
    task_label
    |> cast(attrs, [:task_id, :label_id])
    |> validate_required([:task_id, :label_id])
    |> foreign_key_constraint(:task_id)
    |> foreign_key_constraint(:label_id)
    |> unique_constraint([:task_id, :label_id])
  end
end
