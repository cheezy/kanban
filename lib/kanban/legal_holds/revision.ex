defmodule Kanban.LegalHolds.Revision do
  @moduledoc """
  An earlier version of an edit on a held board (RETENTION-AND-LEGAL-HOLD-DESIGN.md
  sections 6.5, 7.3 and 9.3).

  Only the database writes revisions, through the triggers in
  `Kanban.LegalHolds.Guards.RevisionTriggers`, and it refuses every change to
  one, so this schema has no changeset. `before` holds the changed kept
  columns' earlier values only, keyed by column name. `board_id` is a copy,
  not a foreign key, and `hold_ids` names the active holds covering the board
  when the revision was written. `changed_by_id` is who made the edit, when
  the context knew (`Kanban.LegalHolds.Actor`).

  `before` may hold personal data, so it is redacted from inspection; a
  revision is never shown on the board or logged.
  """

  use Ecto.Schema

  alias Kanban.Tasks.Task

  @type t :: %__MODULE__{}

  @entity_types [:task, :comment, :history, :attachment, :label, :task_label]

  schema "legal_hold_revisions" do
    field :board_id, :integer
    field :entity_type, Ecto.Enum, values: @entity_types
    field :entity_id, :integer
    belongs_to :task, Task
    field :hold_ids, {:array, :integer}
    field :before, :map, redact: true
    field :changed_by_id, :integer
    field :inserted_at, :utc_datetime_usec, read_after_writes: true
  end

  @doc "The six kinds of row a revision can keep."
  @spec entity_types() :: [atom()]
  def entity_types, do: @entity_types
end
