defmodule Kanban.Attachments.TaskAttachment do
  @moduledoc """
  One file attached to a task, and optionally to one of the task's comments.

  The row records what the file is (`filename`, `content_type`, `byte_size`,
  `sha256`) and where its bytes live (`storage_key`, a key for
  `Kanban.Attachments.Storage`). Deleting a row by any path, including a
  cascade from its task, comment or board, queues its blob for removal
  through the `AFTER DELETE` trigger described in
  `Kanban.Attachments.BlobDeletion`. Deleting the uploader keeps the row and
  sets `uploaded_by_id` to `nil`.

  The database does not check that `comment_id` belongs to the same task as
  `task_id`; the attachments context does.
  """

  use Ecto.Schema
  import Ecto.Changeset

  alias Kanban.Attachments.FileChecks

  @type t :: %__MODULE__{}

  schema "task_attachments" do
    field :filename, :string
    field :content_type, :string
    field :byte_size, :integer
    field :sha256, :string
    field :storage_key, :string

    belongs_to :task, Kanban.Tasks.Task
    belongs_to :comment, Kanban.Tasks.TaskComment
    belongs_to :uploaded_by, Kanban.Accounts.User

    timestamps()
  end

  @doc """
  A changeset for a new attachment.

  Only `:filename`, `:content_type`, `:byte_size` and `:sha256` are cast from
  `attrs`. `:task_id`, `:comment_id`, `:uploaded_by_id` and `:storage_key`
  are server-set: the caller puts them on the struct
  (`%TaskAttachment{task_id: task.id, storage_key: ...}`), so a
  client-supplied value can never attach a file to another task or point a
  row at someone else's blob, even if a future caller forgets to overwrite
  it. `validate_required` still asserts the struct carries `task_id` and
  `storage_key`.

  A row stores no board: an attachment's board is always its task's board,
  found through the task's column, so it can never disagree with where the
  task is.

  The file itself (`filename`, `content_type`, `byte_size`, `sha256` and its
  contents, `sniff`) is checked by
  `Kanban.Attachments.FileChecks.cast_file/3`, the same checks an import's
  source file passes.
  """
  @spec create_changeset(t(), map(), FileChecks.contents()) :: Ecto.Changeset.t()
  def create_changeset(%__MODULE__{} = attachment, attrs, sniff)
      when is_binary(sniff) or (is_tuple(sniff) and elem(sniff, 0) == :file) do
    attachment
    |> FileChecks.cast_file(attrs, sniff)
    |> validate_required([:task_id, :storage_key])
    |> check_constraint(:byte_size, name: :byte_size_positive)
    |> unique_constraint(:storage_key)
    |> foreign_key_constraint(:task_id)
    |> foreign_key_constraint(:comment_id)
    |> foreign_key_constraint(:uploaded_by_id)
  end
end
