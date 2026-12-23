defmodule Kanban.Attachments.Pipeline.Destination do
  @moduledoc false
  # What differs between the two rows `Kanban.Attachments.Pipeline` stores a
  # file for: a task's attachment (`TaskAttachment`) and a Jira rewrite's
  # source file (`RewriteFile`). Each function takes the base struct, whose
  # server-set ids name where the file goes. A source file has no per-task
  # count, because its task does not exist yet; every other check is the same.

  alias Kanban.Attachments.FileChecks
  alias Kanban.Attachments.Limits
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Attachments.Usage
  alias Kanban.Imports.RewriteFile

  @type t :: TaskAttachment.t() | RewriteFile.t()

  @doc false
  # The limits that need no file IO.
  @spec precheck(t()) :: :ok | {:error, :too_many_files}
  def precheck(%TaskAttachment{task_id: task_id}) do
    if Usage.count_for_task(task_id) >= Limits.max_files_per_task(),
      do: {:error, :too_many_files},
      else: :ok
  end

  def precheck(%RewriteFile{}), do: :ok

  @doc false
  @spec changeset(t(), map(), FileChecks.contents()) :: Ecto.Changeset.t()
  def changeset(%TaskAttachment{} = base, attrs, sniff),
    do: TaskAttachment.create_changeset(base, attrs, sniff)

  def changeset(%RewriteFile{} = base, attrs, sniff),
    do: RewriteFile.create_changeset(base, attrs, sniff)

  @doc false
  @spec check_limits(t(), Usage.quota_scope(), non_neg_integer()) ::
          :ok | {:error, :too_many_files | :quota_exceeded}
  def check_limits(%TaskAttachment{task_id: task_id}, scope, byte_size),
    do: Usage.check_limits(task_id, scope, byte_size)

  def check_limits(%RewriteFile{}, scope, byte_size), do: Usage.check_quota(scope, byte_size)

  @doc false
  # Every lock the insert needs, inside its transaction. The board is locked
  # although neither row references it: a board deletion locks it before its
  # cascade, and a board move into an Organization locks it FOR UPDATE
  # (Kanban.Workspaces.BoardMoves), so the insert serializes with both.
  @spec lock(t(), integer()) ::
          {:ok, Usage.quota_scope()}
          | {:error, :not_found | :rewrite_closed | :storage_unavailable}
  def lock(%TaskAttachment{} = base, board_id) do
    Usage.lock_for_upload(base.task_id,
      uploaded_by_id: base.uploaded_by_id,
      board_id: board_id,
      comment_id: base.comment_id
    )
  end

  def lock(%RewriteFile{} = base, board_id),
    do: Usage.lock_for_rewrite_file(base.rewrite_id, board_id, base.uploaded_by_id)

  @doc false
  # The ids an event carries besides `board_id` and `source`. A source file
  # carries no user: its `uploaded_by_id` is the matched Jira author, who did
  # not act here.
  @spec uploaded_metadata(t()) :: map()
  def uploaded_metadata(%TaskAttachment{} = attachment) do
    %{
      attachment_id: attachment.id,
      task_id: attachment.task_id,
      comment_id: attachment.comment_id,
      user_id: attachment.uploaded_by_id
    }
  end

  def uploaded_metadata(%RewriteFile{} = file), do: %{rewrite_id: file.rewrite_id}

  @doc false
  @spec refused_metadata(t()) :: map()
  def refused_metadata(%TaskAttachment{} = base),
    do: %{task_id: base.task_id, user_id: base.uploaded_by_id}

  def refused_metadata(%RewriteFile{} = base), do: %{rewrite_id: base.rewrite_id}
end
