defmodule Kanban.Imports.AttachmentLink do
  @moduledoc """
  The permanent link from a Jira attachment to the copy of it on a Stride task
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 14.3 and 17).

  `Kanban.Attachments.import_attachment/4` writes it in the transaction that
  inserts the attachment, so a file is on the task exactly when its link is.
  Unique on `(board_id, source_site, external_id, task_id)`: it is what keeps
  a retried copy from storing a file twice.

  `task_attachment_id` is nilified when the file is removed in Stride, and a
  database trigger sets `deleted_in_stride_at` then. The link stays, so the
  file is not copied again. `comment_id` is the comment the file is attached
  to, if any. A file that was **not** copied has no link here: it is listed
  with its reason in its issue's own link
  (`Kanban.Imports.Attachments.NotCopied`).

  `external_id` is untrusted Jira text. Every id is set by the caller, never
  cast.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Boards.Board
  alias Kanban.ChangesetText
  alias Kanban.Imports.Run
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskComment

  @type t :: %__MODULE__{}

  @source_fields [:source_site, :external_id]

  schema "import_attachment_links" do
    belongs_to :task_attachment, TaskAttachment
    belongs_to :task, Task
    belongs_to :comment, TaskComment
    belongs_to :board, Board
    belongs_to :run, Run
    field :source_site, :string
    field :external_id, :string
    field :deleted_in_stride_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  @doc """
  The changeset for a new link: the Jira site and attachment id from `attrs`,
  at most 255 characters each, which keeps them within what an index entry can
  hold. The ids must already be set on `link`. A file the task already has a
  link for is refused with an error on `:external_id`.
  """
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(%__MODULE__{} = link, attrs) do
    link
    |> cast(attrs, @source_fields)
    |> validate_required([:task_attachment_id, :task_id, :board_id | @source_fields])
    |> ChangesetText.validate_storable(@source_fields)
    |> validate_length(:source_site, max: 255)
    |> validate_length(:external_id, max: 255)
    |> unique_constraint(:external_id, name: :import_attachment_links_file_index)
    |> unique_constraint(:task_attachment_id)
    |> foreign_key_constraint(:task_attachment_id)
    |> foreign_key_constraint(:task_id)
    |> foreign_key_constraint(:comment_id)
    |> foreign_key_constraint(:board_id)
    |> foreign_key_constraint(:run_id)
  end
end
