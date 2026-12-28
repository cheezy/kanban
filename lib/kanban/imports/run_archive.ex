defmodule Kanban.Imports.RunArchive do
  @moduledoc """
  The Jira data archive of a run: the stored gzip file of everything the run
  fetched (`Kanban.Imports.Archive`,
  `docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 4 and 17).

  A run has at most one. `item_count` is how many issues the file holds,
  `byte_size` and `sha256` describe the file as stored, and `storage_key`
  names it in `Kanban.Attachments.Storage`; the key is never shown.

  Rows are written only by `Kanban.Imports.Archive.store/2`. A row goes with
  its run, and so with its workspace; deleting it by any path queues its blob
  for removal through the `AFTER DELETE` trigger described in
  `Kanban.Attachments.BlobDeletion`.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Kanban.Imports.Run

  @type t :: %__MODULE__{}

  @fields [:item_count, :byte_size, :sha256, :storage_key]

  schema "import_archives" do
    belongs_to :run, Run
    field :item_count, :integer
    field :byte_size, :integer
    field :sha256, :string
    field :storage_key, :string

    timestamps(type: :utc_datetime)
  end

  @doc """
  The changeset for a new archive of the run set on `archive`. `attrs` comes
  from the job that built the file, never from a request.
  """
  @spec create_changeset(t(), map()) :: Ecto.Changeset.t()
  def create_changeset(%__MODULE__{} = archive, attrs) do
    archive
    |> cast(attrs, @fields)
    |> validate_required([:run_id | @fields])
    |> check_constraint(:byte_size, name: :import_archives_byte_size_check)
    |> check_constraint(:item_count, name: :import_archives_item_count_check)
    |> unique_constraint(:run_id)
    |> unique_constraint(:storage_key)
    |> foreign_key_constraint(:run_id)
  end
end
