defmodule Kanban.Attachments.ImportFile do
  @moduledoc """
  Stores a file downloaded from Jira on the task its issue became
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 14.3). Call it through
  `Kanban.Attachments.import_attachment/4` and
  `Kanban.Attachments.import_room/1` only.

  It takes no scope and checks no rights: the caller must be an import job
  whose import is already authorized (`Kanban.Imports.Policy`). Never call it
  from a request, or inside a transaction, for the reason
  `Kanban.Attachments.RewriteFiles.store/3` gives. It sends no broadcast: the
  job reloads the board once, when it is done.

  `store/4`, in this order:

    1. finds the board through the task's column now, as every attachment's
       board is found, and checks that board's plan;
    2. refuses a file whose `Kanban.Imports.AttachmentLink` exists, also when
       the attachment itself was since removed in Stride;
    3. stores the file as any upload is stored
       (`Kanban.Attachments.Pipeline`): the per-task count, the quota and the
       contents against the type. The uploader is the matched Jira author and
       `inserted_at` the Jira upload time;
    4. writes the link in the transaction that inserts the attachment, and
       takes the file off the list of those not copied
       (`Kanban.Imports.Attachments.NotCopied`).

  That transaction locks the run before anything else and refuses one that is
  no longer importing or imported. Undo import locks the run and then deletes
  its boards; taken last, as the link's foreign key would take it, the two
  would deadlock. A run another session has locked is not waited for
  (`:storage_unavailable`), since an undo of a large import can take longer
  than the database timeout.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Attachments
  alias Kanban.Attachments.Limits
  alias Kanban.Attachments.Pipeline
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Attachments.Usage
  alias Kanban.Columns.Column
  alias Kanban.Imports.AttachmentLink
  alias Kanban.Imports.Attachments.NotCopied
  alias Kanban.Imports.Run
  alias Kanban.Imports.TaskLink
  alias Kanban.Plans
  alias Kanban.Repo
  alias Kanban.Tasks.Task

  @typedoc """
  The matched Jira author's user id, when the file was uploaded to Jira, and
  the task's comment it belongs to. The caller has checked that the comment
  is on the task; a file with none belongs to the task.
  """
  @type source :: %{
          optional(:uploaded_by_id) => integer() | nil,
          optional(:uploaded_at) => DateTime.t() | nil,
          optional(:comment_id) => integer() | nil
        }

  @type error ::
          :already_copied
          | :import_closed
          | :not_found
          | :unreadable
          | {:plan_required, :attachments}
          | Attachments.refusal()
          | Ecto.Changeset.t()

  @doc """
  Stores the Jira attachment `external_id`, downloaded to `upload`, on the
  task of `link`, the import link of its issue.

  `:already_copied` means the task was given the file before.
  `:import_closed` means the run was undone or is gone. `:not_found` (the
  task, its board, the comment or the uploader is gone), `:unreadable` and
  `:storage_unavailable` may be retried. A refused or failed store leaves
  neither an attachment nor a link.
  """
  @spec store(TaskLink.t(), String.t(), Attachments.upload(), source()) ::
          {:ok, TaskAttachment.t()} | {:error, error()}
  def store(%TaskLink{task_id: task_id} = link, external_id, upload, source)
      when is_integer(task_id) and is_binary(external_id) and is_map(source) do
    with {:ok, board_id} <- open_board(link, external_id) do
      task_id
      |> attachment(source)
      |> Pipeline.create(board_id, upload, hooks(link, external_id))
      |> copied_or_full(link, external_id)
    end
  end

  def store(_link, _external_id, _upload, _source), do: {:error, :not_found}

  defp hooks(link, external_id) do
    [
      source: :import,
      before_lock: fn -> lock_run(link.run_id) end,
      after_insert: &insert_link(&1, link, external_id)
    ]
  end

  defp attachment(task_id, source) do
    %TaskAttachment{
      task_id: task_id,
      comment_id: source[:comment_id],
      uploaded_by_id: source[:uploaded_by_id],
      inserted_at: naive(source[:uploaded_at])
    }
  end

  @doc "How many more files the task `task_id` takes before the per-task limit."
  @spec room(integer()) :: non_neg_integer()
  def room(task_id) when is_integer(task_id),
    do: max(Limits.max_files_per_task() - Usage.count_for_task(task_id), 0)

  # The board of the task, if its plan includes attachments and the task was
  # never given the file.
  defp open_board(link, external_id) do
    with {:ok, board_id} <- board_id(link.task_id),
         :ok <- Plans.check_board(board_id, :attachments, surface: :context),
         :ok <- not_copied(link, external_id),
         do: {:ok, board_id}
  end

  defp board_id(task_id) do
    from(t in Task,
      join: c in Column,
      on: c.id == t.column_id,
      where: t.id == ^task_id,
      select: c.board_id
    )
    |> Repo.one()
    |> case do
      nil -> {:error, :not_found}
      board_id -> {:ok, board_id}
    end
  end

  # nil lets Ecto set the time of the copy.
  defp naive(nil), do: nil
  defp naive(%DateTime{} = at), do: at |> DateTime.truncate(:second) |> DateTime.to_naive()

  defp not_copied(link, external_id) do
    copied? =
      from(l in AttachmentLink,
        where: l.board_id == ^link.board_id and l.source_site == ^link.source_site,
        where: l.external_id == ^external_id and l.task_id == ^link.task_id
      )
      |> Repo.exists?()

    if copied?, do: {:error, :already_copied}, else: :ok
  end

  # Another job may have stored this very file meanwhile and taken the last
  # of the room: the limit then says nothing about it.
  defp copied_or_full({:error, reason} = full, link, external_id)
       when reason in [:too_many_files, :quota_exceeded] do
    with :ok <- not_copied(link, external_id), do: full
  end

  defp copied_or_full(result, _link, _external_id), do: result

  # -- inside the insert transaction --------------------------------------------------

  defp lock_run(nil), do: {:error, :import_closed}

  defp lock_run(run_id) do
    run = from(r in Run, where: r.id == ^run_id, select: r.status)

    locking = from(r in run, lock: "FOR KEY SHARE SKIP LOCKED")

    case Repo.one(locking) do
      nil -> if Repo.exists?(run), do: {:error, :storage_unavailable}, else: closed()
      status when status in [:importing, :imported] -> :ok
      _undone -> closed()
    end
  end

  defp closed, do: {:error, :import_closed}

  defp insert_link(%TaskAttachment{id: id, comment_id: comment_id}, link, external_id) do
    %AttachmentLink{
      task_attachment_id: id,
      task_id: link.task_id,
      comment_id: comment_id,
      board_id: link.board_id,
      run_id: link.run_id
    }
    |> AttachmentLink.changeset(%{source_site: link.source_site, external_id: external_id})
    |> Repo.insert()
    |> case do
      {:ok, _link} -> not_listed_any_more(link)
      {:error, %Ecto.Changeset{errors: errors}} -> {:error, link_error(errors[:external_id])}
    end
  end

  # Another job may have listed the file as not copied. This drops it, and
  # locks the list until the commit, so a job that lists files now waits and
  # then finds this one copied.
  defp not_listed_any_more(link) do
    _ = NotCopied.record(link.id, [])
    :ok
  end

  # The unique index settles two jobs storing the same file at once. Anything
  # else names a task, a board or a Jira attachment there is not.
  defp link_error({_message, opts}) do
    if opts[:constraint] == :unique, do: :already_copied, else: :not_found
  end

  defp link_error(nil), do: :not_found
end
