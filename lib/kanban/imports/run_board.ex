defmodule Kanban.Imports.RunBoard do
  @moduledoc """
  A board a Jira import run wrote (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  sections 16.4 and 17).

  One row per run and container, unique on `(run_id, container_key)`: the
  container is the Jira project or board the issues came from, or `all` for
  one board for everything. The row is the first written in a board's
  transaction, so a retried job finds it and writes nothing.

  `status` is `:written` or `:failed`; `error` is the short, redacted code a
  failed board ended with, never text from Jira. `run_id` and `board_id` are
  set by the caller, never cast from params.

  `unassigned_ids` holds the Jira issue ids (`external_id`) written unassigned
  although Jira has an assignee, since nobody here matched that person when the
  board was written. `Kanban.Imports.Writer.Assignees` sets it; it is nil on a
  board written before the column. It names issues, never people.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Kanban.Boards.Board
  alias Kanban.ChangesetText
  alias Kanban.Imports.Run

  @type status :: :written | :failed

  @type t :: %__MODULE__{}

  @statuses [:written, :failed]

  schema "import_run_boards" do
    belongs_to :run, Run
    belongs_to :board, Board
    field :container_key, :string
    field :status, Ecto.Enum, values: @statuses
    field :error, :string
    field :unassigned_ids, {:array, :string}

    timestamps(type: :utc_datetime)
  end

  @doc "The statuses a run board can be in."
  @spec statuses() :: [status()]
  def statuses, do: @statuses

  @doc """
  The changeset for a run board's container, status and error.

  `run_id` and `board_id` must already be set on `run_board`. A second row
  for the same run and container is refused with an error on
  `:container_key`.
  """
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(%__MODULE__{} = run_board, attrs) do
    run_board
    |> cast(attrs, [:container_key, :status, :error])
    |> validate_required([:run_id, :board_id, :container_key, :status])
    |> ChangesetText.validate_storable([:container_key, :error])
    |> unique_constraint(:container_key, name: :import_run_boards_run_id_container_key_index)
    |> check_constraint(:status, name: :import_run_boards_status_check)
    |> foreign_key_constraint(:run_id)
    |> foreign_key_constraint(:board_id)
  end
end
