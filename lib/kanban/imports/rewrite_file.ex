defmodule Kanban.Imports.RewriteFile do
  @moduledoc """
  A source file a rewrite holds: Stride's copy of one attachment of one of
  its Jira issues (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.5
  and 17).

  The rewrite holds it, not a task, because the tasks it belongs to do not
  exist until sign-off. `filename`, `content_type`, `byte_size`, `sha256`
  and `storage_key` are as on `Kanban.Attachments.TaskAttachment` and pass
  the same checks (`Kanban.Attachments.FileChecks`). `external_id` is the
  Jira attachment's id, unique per rewrite, `external_key` the issue it is
  on, and `comment_external_id` the comment that embeds it, when there is
  exactly one. `uploaded_by_id` is the matched Jira author and `uploaded_at`
  the Jira upload time.

  `pending_task_ids` names the tasks the file still has to be copied onto. It
  is empty until sign-off, which fills it for a file its tasks cite and
  deletes the others (`Kanban.Imports.Rewrite.TaskFiles`). Each copy takes its
  task out, and the last one deletes the row. It is never cast.

  Rows are written only by `Kanban.Attachments.store_rewrite_file/3`, which
  stores the bytes. A row goes with its rewrite, and so with its run and its
  board; deleting it by any path queues its blob for removal through the
  `AFTER DELETE` trigger described in `Kanban.Attachments.BlobDeletion`.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Kanban.Accounts.User
  alias Kanban.Attachments.FileChecks
  alias Kanban.ChangesetText
  alias Kanban.Imports.Rewrite

  @type t :: %__MODULE__{}

  @source_fields [:external_id, :external_key, :comment_external_id]

  schema "import_rewrite_files" do
    belongs_to :rewrite, Rewrite
    field :external_id, :string
    field :external_key, :string
    field :comment_external_id, :string
    field :filename, :string
    field :content_type, :string
    field :byte_size, :integer
    field :sha256, :string
    field :storage_key, :string
    belongs_to :uploaded_by, User
    field :uploaded_at, :utc_datetime
    field :pending_task_ids, {:array, :integer}, default: []

    timestamps(type: :utc_datetime)
  end

  @doc """
  The changeset for a new source file. Only the file's own fields are cast
  from `attrs`, and checked against `sniff`, by
  `Kanban.Attachments.FileChecks.cast_file/3`; the rest are set on the
  struct by the caller. A file the rewrite already holds is refused with an
  error on `:external_id`.
  """
  @spec create_changeset(t(), map(), FileChecks.contents()) :: Ecto.Changeset.t()
  def create_changeset(%__MODULE__{} = file, attrs, sniff) do
    file
    |> FileChecks.cast_file(attrs, sniff)
    |> validate_required([:rewrite_id, :external_id, :external_key, :storage_key])
    |> check_constraint(:byte_size, name: :import_rewrite_files_byte_size_check)
    |> unique_constraint(:external_id, name: :import_rewrite_files_rewrite_id_external_id_index)
    |> unique_constraint(:storage_key)
    |> foreign_key_constraint(:rewrite_id)
    |> foreign_key_constraint(:uploaded_by_id)
  end

  @doc """
  The changeset for what Jira says of the file: its ids, its issue's key and
  its upload time, cast from `attrs` before the file is read. The text is
  untrusted: it must be storable and at most 255 characters, which keeps it
  within what an index entry can hold.
  """
  @spec source_changeset(t(), map()) :: Ecto.Changeset.t()
  def source_changeset(%__MODULE__{} = file, attrs) do
    changeset =
      file
      |> cast(attrs, @source_fields ++ [:uploaded_at])
      |> validate_required([:external_id, :external_key])
      |> ChangesetText.validate_storable(@source_fields)

    Enum.reduce(@source_fields, changeset, &validate_length(&2, &1, max: 255))
  end
end
