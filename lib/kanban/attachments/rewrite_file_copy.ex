defmodule Kanban.Attachments.RewriteFileCopy do
  @moduledoc """
  Copies a source file of a signed-off Jira rewrite onto one of the tasks
  that cite it. Call it through `Kanban.Attachments.copy_rewrite_file/2` only.

  The copy is an attachment of its own, with its own blob: a file on two
  tasks counts twice against the quota. The source it copies counts too while
  it is held, but not against its own last copy, which deletes it. It takes
  no scope and checks no
  rights, because signing off already did: only
  `Kanban.Imports.Rewrite.TaskFiles` calls it. Never call it inside a
  transaction, for the reason `Kanban.Attachments.RewriteFiles.store/3`
  gives.

  `copy/2`, in this order:

    1. finds the board through the task's column now, as every attachment's
       board is found, rather than taking the rewrite's;
    2. checks that the task is still pending, and that board's plan, before a
       byte is read;
    3. streams the stored file to a temporary file, never past its recorded
       size, and checks that size;
    4. stores that file as any upload is stored
       (`Kanban.Attachments.Pipeline`): the per-task count, the quota and the
       contents against the type. The uploader is the matched Jira author and
       `inserted_at` the Jira upload time;
    5. in the transaction that inserts the attachment, takes the task out of
       the file's `pending_task_ids`, and deletes the file once no task is
       left. So one file is never put on a task twice, however many jobs run,
       and the source's blob is queued for removal exactly when its last copy
       commits.

  When a copy fails or is refused, whichever step stopped it, it looks again
  whether the task is still pending. If it is not, an overlapping copy has put
  the file there, and may have taken the last of the room or deleted the
  source itself, so the answer is `:already_copied` and no refusal of the file
  is reported.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Attachments
  alias Kanban.Attachments.Pipeline
  alias Kanban.Attachments.Storage
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Attachments.Usage
  alias Kanban.Columns.Column
  alias Kanban.Imports.RewriteFile
  alias Kanban.Plans
  alias Kanban.Repo
  alias Kanban.Tasks.Task

  @type error ::
          :task_deleted
          | :already_copied
          | :not_found
          | :unreadable
          | {:plan_required, :attachments}
          | Attachments.refusal()
          | Ecto.Changeset.t()

  @doc """
  Copies `file` onto the task with id `task_id`, one of its
  `pending_task_ids`; see the moduledoc.

  Returns `{:ok, attachment, board_id}`, with the board the task is on, or
  `{:error, reason}`. A copy that fails leaves
  no attachment. `:storage_unavailable` (the stored file could not be read
  whole, or the copy could not be stored), `:unreadable` (no temporary file)
  and `:not_found` (the task, its board or the uploader went while the file
  was copied) may be retried. `:task_deleted` means the task is gone, and it
  is no longer pending. `:already_copied` means the task is not pending any
  more, whatever else stands in the way of a copy by now: a full task, a
  used-up quota, a lost plan or a deleted source. Everything else is a refusal
  by the board's plan or by a limit, and the task stays pending.
  """
  @spec copy(RewriteFile.t(), integer()) ::
          {:ok, TaskAttachment.t(), integer()} | {:error, error()}
  def copy(%RewriteFile{} = file, task_id) when is_integer(task_id) do
    case board_id(task_id) do
      nil ->
        _ = take_out(file, task_id)
        {:error, :task_deleted}

      board_id ->
        copy_onto(file, task_id, board_id)
    end
  end

  # Asked first, so a copy already made is no refusal by the plan, and again
  # after whatever stopped this one: another copy of the same file onto the
  # same task can commit in between, take the last of the room and delete the
  # source, and the error then says nothing about this one.
  defp copy_onto(file, task_id, board_id) do
    with :ok <- still_pending(file, task_id),
         :ok <- Plans.check_board(board_id, :attachments, surface: :context),
         {:ok, attachment} <- with_temporary_file(&copy_through(&1, file, task_id, board_id)) do
      {:ok, attachment, board_id}
    else
      {:error, _reason} = error -> with :ok <- still_pending(file, task_id), do: error
    end
  end

  defp board_id(task_id) do
    from(t in Task,
      join: c in Column,
      on: c.id == t.column_id,
      where: t.id == ^task_id,
      select: c.board_id
    )
    |> Repo.one()
  end

  defp copy_through(path, file, task_id, board_id) do
    with :ok <- read_blob(file, path) do
      %TaskAttachment{
        task_id: task_id,
        uploaded_by_id: file.uploaded_by_id,
        inserted_at: DateTime.to_naive(file.uploaded_at || file.inserted_at)
      }
      |> Pipeline.create(
        board_id,
        %{path: path, filename: file.filename, content_type: file.content_type},
        source: :import,
        after_insert: &claim(&1, file),
        frees: &freed_bytes(&1, file, task_id),
        # Here too, or the pipeline reports a refusal first.
        if_not_stored: fn -> still_pending(file, task_id) end
      )
    end
  end

  # The last copy deletes the source, so it takes no more room than the source
  # gives back, where both count against the same quota. A file's pending
  # tasks are only ever taken out, so a file whose last one is `task_id` stays
  # so until this copy, or another of the same task, commits. Once another one
  # has, this copy takes no room either: `claim/2` undoes it.
  defp freed_bytes(scope, %RewriteFile{byte_size: byte_size} = file, task_id) do
    from(f in pending(file, task_id),
      join: r in assoc(f, :rewrite),
      select: {f.pending_task_ids, r.board_id}
    )
    |> Repo.one()
    |> case do
      nil -> byte_size
      {[_last], board_id} -> if Usage.quota_scope(board_id) == scope, do: byte_size, else: 0
      {_pending, _board_id} -> 0
    end
  end

  defp still_pending(file, task_id) do
    if file |> pending(task_id) |> Repo.exists?(), do: :ok, else: {:error, :already_copied}
  end

  # The source's row, while `task_id` still waits for a copy of it.
  defp pending(%RewriteFile{id: id}, task_id),
    do: from(f in RewriteFile, where: f.id == ^id and ^task_id in f.pending_task_ids)

  # -- the claim, inside the insert transaction -------------------------------------

  # The size was checked as the file was read; the hash the pipeline took of
  # it must be the source's too, or the store gave back other bytes.
  defp claim(%TaskAttachment{sha256: sha256, task_id: task_id}, %RewriteFile{} = file) do
    if sha256 == file.sha256, do: take_out(file, task_id), else: {:error, :storage_unavailable}
  end

  # One statement, so of two jobs copying the same file onto the same task the
  # second waits for the first and then finds nothing to take out.
  defp take_out(%RewriteFile{id: id} = file, task_id) do
    from(f in pending(file, task_id), select: f.pending_task_ids)
    |> Repo.update_all(pull: [pending_task_ids: task_id])
    |> case do
      {0, _none} -> {:error, :already_copied}
      {_one, [[]]} -> delete(id)
      {_one, _left} -> :ok
    end
  end

  defp delete(id) do
    from(f in RewriteFile, where: f.id == ^id) |> Repo.delete_all()
    :ok
  end

  # -- reading the stored file ------------------------------------------------------

  # Plug removes the file too when the job's process ends without getting here.
  defp with_temporary_file(fun) do
    case Plug.Upload.random_file("stride-rewrite-file") do
      {:ok, path} ->
        try do
          fun.(path)
        after
          Plug.Upload.delete(path)
        end

      _no_file ->
        {:error, :unreadable}
    end
  end

  # Opened raw, in this process, as the pipeline opens its own files.
  defp read_blob(file, path) do
    with {:ok, chunks} <- open_blob(file),
         {:ok, device} <- open_target(path) do
      write_chunks(chunks, device, file.byte_size)
    end
  end

  defp open_blob(%RewriteFile{storage_key: key}) do
    case Storage.stream(key) do
      {:ok, chunks} -> {:ok, chunks}
      {:error, _reason} -> {:error, :storage_unavailable}
    end
  end

  defp open_target(path) do
    with :ok <- File.chmod(path, 0o600),
         {:ok, device} <- File.open(path, [:write, :binary, :raw]) do
      {:ok, device}
    else
      {:error, _posix} -> {:error, :unreadable}
    end
  end

  # Enumerated here, in the process that called Storage.stream/1, as the S3
  # stream requires. A store can fail mid-stream: the local one raises, and
  # the S3 one can raise or exit.
  defp write_chunks(chunks, device, expected) do
    chunks
    |> Enum.reduce_while(0, &write_chunk(IO.iodata_to_binary(&1), &2, device, expected))
    |> case do
      ^expected -> :ok
      written when is_integer(written) -> {:error, :storage_unavailable}
      error -> error
    end
  rescue
    _exception -> {:error, :storage_unavailable}
  catch
    :exit, _reason -> {:error, :storage_unavailable}
  after
    File.close(device)
  end

  # A blob longer than its recorded size stops the read at once.
  defp write_chunk(chunk, written, _device, expected)
       when written + byte_size(chunk) > expected,
       do: {:halt, {:error, :storage_unavailable}}

  defp write_chunk(chunk, written, device, _expected) do
    case :file.write(device, chunk) do
      :ok -> {:cont, written + byte_size(chunk)}
      {:error, _posix} -> {:halt, {:error, :unreadable}}
    end
  end
end
