defmodule Kanban.Attachments do
  @moduledoc """
  Files attached to tasks and comments: the single entry point for the board
  UI, the REST API and MCP. Nothing outside this context touches
  `Kanban.Attachments.TaskAttachment`, `Kanban.Attachments.Storage` or the
  Repo for attachments.

  ## Order of checks

  Every public function runs the same steps, in this order:

    1. Find the board through the task's column, never from the caller.
    2. Resolve the caller's access once (`Kanban.Attachments.Policy`). A
       non-member gets `{:error, :not_found}`, so attachment ids reveal
       nothing.
    3. `Kanban.Plans.check_board(board_id, :attachments, surface: :context)`.
       While plans are enforced a free board gets
       `{:error, {:plan_required, :attachments}}` from every function, which
       stores, lists or removes nothing. Its files stay in storage, hidden,
       and reappear if the board moves back into an Organization.
    4. Check the right. A member without it gets `{:error, :unauthorized}`.
       The delete right depends on who uploaded the file, so a delete looks
       the attachment up first and checks the right on it.
    5. Only then look up the attachment or apply the limits.

  `store_rewrite_file/3`, `copy_rewrite_file/2`, `import_attachment/4` and
  `import_room/1` are the exceptions. They are for a Jira import's jobs
  (`RewriteFileWorker`, `TaskFileWorker` and `AttachmentWorker` in
  `Kanban.Imports.Workers`), which have no caller to resolve: they take the
  board from the rewrite, or from the task, check the plan and apply the
  limits, and leave the rights to the import.

  ## Rights

  Uploading needs owner or modify access; a comment-level upload also needs
  the comment to be on the same task and written by the uploader. Every
  member, `:read_only` included, may list and download. The uploader (while
  still a member) or the board owner may delete.

  ## Side effects

  A successful create or delete broadcasts
  `{Kanban.Attachments, :attachment_changed, %{task_id: _, board_id: _}}` on
  `"board:<board_id>"`. `delete_attachment/2` only deletes the row: the
  `AFTER DELETE` trigger queues the blob (`Kanban.Attachments.BlobDeletion`),
  so a rolled-back delete never loses a blob a row still points at. An owner
  deleting someone else's attachment emits the
  `:attachment_deleted_by_owner` audit event with ids only, linked to the
  board's Organization when it has one. Telemetry is
  `[:kanban, :attachment, :uploaded | :upload_refused | :downloaded |
  :deleted]`; see `docs/telemetry.md`.
  """

  import Ecto.Query, warn: false

  alias Kanban.Attachments.ImportFile
  alias Kanban.Attachments.Pipeline
  alias Kanban.Attachments.Policy
  alias Kanban.Attachments.RewriteFileCopy
  alias Kanban.Attachments.RewriteFiles
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Attachments.Usage
  alias Kanban.AuditLog
  alias Kanban.Devices.Activity
  alias Kanban.Devices.Device
  alias Kanban.Devices.Nonce
  alias Kanban.Devices.Nonces
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.RewriteFile
  alias Kanban.Imports.TaskLink
  alias Kanban.LegalHolds.Enforcement
  alias Kanban.Plans
  alias Kanban.Repo
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskComment

  # Which route fetched the bytes, sent as the downloaded event's `via`.
  @download_vias [:download, :preview, :head]

  @type upload :: %{path: Path.t(), filename: String.t(), content_type: String.t() | nil}

  @type refusal ::
          :too_large
          | :type_not_allowed
          | :type_mismatch
          | :empty
          | :too_many_files
          | :quota_exceeded
          | :storage_unavailable

  @type error ::
          :not_found
          | :revoked
          | :unauthorized
          | :unreadable
          | {:plan_required, :attachments}
          | refusal()
          | Ecto.Changeset.t()

  @doc """
  Attaches the uploaded file to `task`, or to one of its comments.

  `upload` is `%{path: temp_path, filename: name, content_type: type}`. The
  file's size comes from `File.stat` and its sha256 from reading it, never
  from the client. `task_id`, `uploaded_by_id` and the storage key are set by
  the server. The row stores no board: its board is always the task's.

  Options:

    * `:comment` — a `Kanban.Tasks.TaskComment` on the same task, written by
      the caller, to attach the file to. A comment that is gone or on another
      task is `:not_found`; someone else's comment is `:unauthorized`.
    * `:images_only` — `true` for the app's photo upload (W3444). The type is
      then read from the file's contents, never from `content_type`, and
      contents that are not a PNG, JPEG, GIF or WebP are `:type_not_allowed`.
    * `:idempotency` — a `Kanban.Devices.Nonces.attachment_key/4`, claimed
      and recorded in the transaction that inserts the row. When an upload
      with the same key was stored first, this one stores nothing and returns
      `{:error, {:replay, nonce}}`.
    * `:device` — the `Kanban.Devices.Device` the app sent the file from. In
      the transaction that inserts the row the device is locked and the
      caller's rights are checked once more, so a device revoked or an account
      disabled meanwhile is `{:error, :revoked}`, and access lost meanwhile is
      refused as before the file was read.

  Errors are `{:error, reason}` with `reason` one of `:not_found`,
  `:unauthorized`, `:revoked` (with `:device` only),
  `{:plan_required, :attachments}`, `:unreadable` (the temp file is missing or
  unreadable), a refusal (`:too_large`, `:type_not_allowed`,
  `:type_mismatch`, `:empty`, `:too_many_files`, `:quota_exceeded`,
  `:storage_unavailable`), or a changeset for any other invalid field, such as
  an unusable file name. A refused or failed upload leaves no row.
  """
  @spec create_attachment(term(), Task.t(), upload(), keyword()) ::
          {:ok, TaskAttachment.t()} | {:error, error() | {:replay, Nonce.t()}}
  def create_attachment(scope, task, upload, opts \\ [])

  def create_attachment(scope, %Task{id: task_id}, upload, opts) when is_integer(task_id) do
    with {:ok, base, board_id} <- authorize_upload(scope, task_id, Keyword.get(opts, :comment)) do
      base
      |> Pipeline.create(board_id, upload, pipeline_opts(scope, opts))
      |> broadcast_created(board_id)
    end
  end

  def create_attachment(_scope, _task, _upload, _opts), do: {:error, :not_found}

  defp pipeline_opts(scope, opts) do
    [
      source: :upload,
      images_only: Keyword.get(opts, :images_only, false),
      after_insert: fn row ->
        with :ok <- recheck_sender(opts[:device], scope, row),
             do: Nonces.claim_and_record(opts[:idempotency], row)
      end
    ]
  end

  # Runs after the insert's own locks, which start with the user's row.
  defp recheck_sender(nil, _scope, _row), do: :ok

  defp recheck_sender(%Device{} = device, scope, %TaskAttachment{task_id: task_id}) do
    with :ok <- Activity.lock_signed_in(device),
         {:ok, _base, _board_id} <- authorize_upload(scope, task_id, nil),
         do: :ok
  end

  @doc """
  Whether the caller may attach a file to `task` now: `:ok`, or the refusal
  `create_attachment/4` would give before it looks at the file. The app's
  upload route asks it before it reads the request's body.
  """
  @spec check_upload(term(), Task.t()) :: :ok | {:error, error()}
  def check_upload(scope, %Task{id: task_id}) when is_integer(task_id) do
    with {:ok, _base, _board_id} <- authorize_upload(scope, task_id, nil), do: :ok
  end

  @doc """
  The attachment of `task` with `attachment_id`, for any member of the board,
  without counting a download. An attachment of another task is `:not_found`,
  the same as one that is gone.
  """
  @spec get_task_attachment(term(), Task.t(), integer()) ::
          {:ok, TaskAttachment.t()} | {:error, error()}
  def get_task_attachment(scope, %Task{id: task_id}, attachment_id)
      when is_integer(task_id) and is_integer(attachment_id) do
    with {:ok, board_id} <- board_id_for_task(task_id),
         {:ok, _viewer} <- gate(scope, board_id, :read),
         do: fetch_on_task(attachment_id, task_id)
  end

  @doc """
  Stores a source file for `rewrite`, for an import job only: see
  `Kanban.Attachments.RewriteFiles.store/3`.
  """
  @spec store_rewrite_file(Rewrite.t(), upload(), RewriteFiles.source()) ::
          {:ok, RewriteFile.t()} | {:error, RewriteFiles.error()}
  defdelegate store_rewrite_file(rewrite, upload, source), to: RewriteFiles, as: :store

  @doc """
  Copies a source file of a signed-off rewrite onto a task that cites it, for
  an import job only: see `Kanban.Attachments.RewriteFileCopy.copy/2`. A copy
  is broadcast as any other created attachment.
  """
  @spec copy_rewrite_file(RewriteFile.t(), integer()) ::
          {:ok, TaskAttachment.t()} | {:error, RewriteFileCopy.error()}
  def copy_rewrite_file(file, task_id) do
    with {:ok, attachment, board_id} <- RewriteFileCopy.copy(file, task_id) do
      broadcast(task_id, board_id)
      {:ok, attachment}
    end
  end

  @doc "For an import job only: see `Kanban.Attachments.ImportFile.store/4`."
  @spec import_attachment(TaskLink.t(), String.t(), upload(), ImportFile.source()) ::
          {:ok, TaskAttachment.t()} | {:error, ImportFile.error()}
  defdelegate import_attachment(link, external_id, upload, source), to: ImportFile, as: :store

  @doc "How many more files an import job may put on the task `task_id`."
  @spec import_room(integer()) :: non_neg_integer()
  defdelegate import_room(task_id), to: ImportFile, as: :room

  @doc """
  Lists every attachment on `task`, task-level and comment-level together,
  oldest first. Each carries its `comment_id` (`nil` for a task-level file)
  and has `:uploaded_by` preloaded, which is `nil` once the uploader's account
  is deleted.
  """
  @spec list_task_attachments(term(), Task.t()) :: {:ok, [TaskAttachment.t()]} | {:error, error()}
  def list_task_attachments(scope, %Task{id: task_id}) when is_integer(task_id) do
    with {:ok, board_id} <- board_id_for_task(task_id),
         {:ok, _viewer} <- gate(scope, board_id, :read) do
      {:ok,
       TaskAttachment
       |> where([a], a.task_id == ^task_id)
       |> oldest_first()
       |> preload(:uploaded_by)
       |> Repo.all()}
    end
  end

  def list_task_attachments(_scope, _task), do: {:error, :not_found}

  @doc """
  Lists the attachments on `comment` only, oldest first, with `:uploaded_by`
  preloaded as `list_task_attachments/2` does.
  """
  @spec list_comment_attachments(term(), TaskComment.t()) ::
          {:ok, [TaskAttachment.t()]} | {:error, error()}
  def list_comment_attachments(scope, %TaskComment{id: comment_id}) when is_integer(comment_id) do
    with {:ok, board_id} <- board_id_for_comment(comment_id),
         {:ok, _viewer} <- gate(scope, board_id, :read) do
      {:ok,
       TaskAttachment
       |> where([a], a.comment_id == ^comment_id)
       |> oldest_first()
       |> preload(:uploaded_by)
       |> Repo.all()}
    end
  end

  def list_comment_attachments(_scope, _comment), do: {:error, :not_found}

  @doc """
  Lists the attachments of several tasks on `board_id` at once, task-level
  and comment-level together, as a map from task id to its files oldest
  first; a task with no files has no key. A task is included only when its
  column is on `board_id`, so a task id from another board returns nothing.
  `:uploaded_by` is preloaded. The checks are those of
  `list_task_attachments/2`, run once for the board. Used by the board's
  archive page, which lists many tasks in one read.
  """
  @spec list_attachments_by_task(term(), term(), [integer()]) ::
          {:ok, %{integer() => [TaskAttachment.t()]}} | {:error, error()}
  def list_attachments_by_task(scope, board_id, task_ids)
      when is_integer(board_id) and is_list(task_ids) do
    with {:ok, _viewer} <- gate(scope, board_id, :read) do
      {:ok,
       TaskAttachment
       |> join(:inner, [a], t in assoc(a, :task))
       |> join(:inner, [_a, t], col in assoc(t, :column))
       |> where([a, _t, col], col.board_id == ^board_id and a.task_id in ^task_ids)
       |> oldest_first()
       |> preload(:uploaded_by)
       |> Repo.all()
       |> Enum.group_by(& &1.task_id)}
    end
  end

  def list_attachments_by_task(_scope, _board_id, _task_ids), do: {:error, :not_found}

  @doc """
  Authorizes a download of the attachment with `attachment_id` and returns
  it. Any board member, `:read_only` included, may download; a non-member or
  an unknown or non-integer id gets `:not_found`. Emits
  `[:kanban, :attachment, :downloaded]` once the download is authorized, with
  `via` saying which route fetched the bytes: `:download` (the default)
  when a person downloads the file, `:preview` when a thumbnail or the
  lightbox shows it inline, and `:head` for a `HEAD` request, which gets the
  headers and no body.
  """
  @spec fetch_for_download(term(), term(), :download | :preview | :head) ::
          {:ok, TaskAttachment.t()} | {:error, error()}
  def fetch_for_download(scope, attachment_id, via \\ :download)

  def fetch_for_download(scope, attachment_id, via)
      when is_integer(attachment_id) and via in @download_vias do
    with {:ok, board_id} <- board_id_for_attachment(attachment_id),
         {:ok, viewer} <- gate(scope, board_id, :read),
         {:ok, attachment} <- fetch(attachment_id) do
      emit_downloaded(attachment, board_id, viewer, via)
      {:ok, attachment}
    end
  end

  def fetch_for_download(_scope, _attachment_id, via) when via in @download_vias,
    do: {:error, :not_found}

  @doc """
  Like `fetch_for_download/3`, but finds the attachment only among the files
  of `task`, task-level and comment-level alike. The board comes from the
  task, and an attachment of another task, on this board or any other, is
  `:not_found`, the same as a missing id. The downloaded event is emitted
  only for an attachment of `task`, so a refused id never counts as a
  download. The REST download route uses it.
  """
  @spec fetch_for_download_on_task(term(), Task.t(), term(), :download | :preview | :head) ::
          {:ok, TaskAttachment.t()} | {:error, error()}
  def fetch_for_download_on_task(scope, task, attachment_id, via \\ :download)

  def fetch_for_download_on_task(scope, %Task{id: task_id}, attachment_id, via)
      when is_integer(task_id) and is_integer(attachment_id) and via in @download_vias,
      do: download_on_task(scope, task_id, attachment_id, via)

  def fetch_for_download_on_task(_scope, _task, _attachment_id, via) when via in @download_vias,
    do: {:error, :not_found}

  defp download_on_task(scope, task_id, attachment_id, via) do
    with {:ok, board_id} <- board_id_for_task(task_id),
         {:ok, viewer} <- gate(scope, board_id, :read),
         {:ok, attachment} <- fetch_on_task(attachment_id, task_id) do
      emit_downloaded(attachment, board_id, viewer, via)
      {:ok, attachment}
    end
  end

  @doc """
  Deletes `attachment`. The uploader (while still a member) or the board
  owner may delete; another member gets `:unauthorized`. The row is re-read,
  so the caller's struct is used for its id only.

  Only the row is deleted here: the database trigger queues the blob for the
  cleanup worker.

  Returns `{:error, :legal_hold}`, recording the refusal, when the board is
  under an active legal hold (checked after the delete right). Nothing is
  queued then, so the file stays.
  """
  @spec delete_attachment(term(), TaskAttachment.t()) ::
          {:ok, TaskAttachment.t()} | {:error, error() | :legal_hold}
  def delete_attachment(scope, %TaskAttachment{id: id}) when is_integer(id) do
    with {:ok, current, board_id, viewer} <- authorize_delete(scope, id),
         {:ok, deleted} <- guarded_delete(viewer, current, board_id) do
      after_delete(viewer, deleted, board_id)
    end
  end

  def delete_attachment(_scope, _attachment), do: {:error, :not_found}

  defp guarded_delete(viewer, current, board_id) do
    Enforcement.guard(
      %{
        user_id: viewer.user_id,
        entity_type: :attachment,
        entity_id: current.id,
        board_id: board_id
      },
      fn -> current |> Repo.delete(stale_error_field: :id) |> map_stale() end
    )
  end

  # ── Checks ─────────────────────────────────────────────────────────

  # Steps 2 to 4 of the moduledoc: membership, the plan, then the right.
  defp gate(scope, board_id, right) do
    viewer = Policy.resolve(scope, board_id)

    with :ok <- membership(viewer),
         :ok <- Plans.check_board(board_id, :attachments, surface: :context),
         :ok <- authorize(Policy.allowed?(viewer, right)) do
      {:ok, viewer}
    end
  end

  # Resolves and checks everything an upload needs, and returns the base
  # struct with the server-set ids and the task's board.
  defp authorize_upload(scope, task_id, comment) do
    with {:ok, board_id} <- board_id_for_task(task_id),
         {:ok, viewer} <- gate(scope, board_id, :upload),
         {:ok, comment_id} <- comment_for_upload(viewer, task_id, comment) do
      {:ok,
       %TaskAttachment{task_id: task_id, comment_id: comment_id, uploaded_by_id: viewer.user_id},
       board_id}
    end
  end

  # The row is re-read after the gate, so the caller's struct is used for its
  # id only.
  defp authorize_delete(scope, attachment_id) do
    with {:ok, board_id} <- board_id_for_attachment(attachment_id),
         {:ok, viewer} <- gate(scope, board_id, :read),
         {:ok, current} <- fetch(attachment_id),
         :ok <- authorize(Policy.allowed?(viewer, :delete, current)) do
      {:ok, current, board_id, viewer}
    end
  end

  defp membership(viewer), do: if(Policy.member?(viewer), do: :ok, else: {:error, :not_found})

  defp authorize(true), do: :ok
  defp authorize(false), do: {:error, :unauthorized}

  defp comment_for_upload(_viewer, _task_id, nil), do: {:ok, nil}

  defp comment_for_upload(viewer, task_id, %TaskComment{id: comment_id})
       when is_integer(comment_id) do
    case Repo.get(TaskComment, comment_id) do
      %TaskComment{task_id: ^task_id} = comment ->
        with :ok <- authorize(Policy.allowed?(viewer, :upload_to_comment, comment)),
             do: {:ok, comment.id}

      _missing_or_elsewhere ->
        {:error, :not_found}
    end
  end

  defp comment_for_upload(_viewer, _task_id, _comment), do: {:error, :not_found}

  # ── Lookups ────────────────────────────────────────────────────────

  defp board_id_for_task(task_id) do
    Task
    |> join(:inner, [t], c in assoc(t, :column))
    |> where([t], t.id == ^task_id)
    |> select([_t, c], c.board_id)
    |> Repo.one()
    |> found()
  end

  defp board_id_for_comment(comment_id) do
    TaskComment
    |> join(:inner, [c], t in assoc(c, :task))
    |> join(:inner, [_c, t], col in assoc(t, :column))
    |> where([c], c.id == ^comment_id)
    |> select([_c, _t, col], col.board_id)
    |> Repo.one()
    |> found()
  end

  # The board comes from the attachment's task's column, not from the row's
  # own board_id, so it is always the board the task lives on now.
  defp board_id_for_attachment(attachment_id) do
    TaskAttachment
    |> join(:inner, [a], t in assoc(a, :task))
    |> join(:inner, [_a, t], col in assoc(t, :column))
    |> where([a], a.id == ^attachment_id)
    |> select([_a, _t, col], col.board_id)
    |> Repo.one()
    |> found()
  end

  defp fetch(attachment_id), do: TaskAttachment |> Repo.get(attachment_id) |> found()

  defp fetch_on_task(attachment_id, task_id),
    do: TaskAttachment |> Repo.get_by(id: attachment_id, task_id: task_id) |> found()

  defp found(nil), do: {:error, :not_found}
  defp found(value), do: {:ok, value}

  defp oldest_first(query), do: order_by(query, [a], asc: a.inserted_at, asc: a.id)

  # An attachment deleted between our read and our write surfaces as a
  # stale-entry error on :id; report it as gone.
  defp map_stale({:error, %Ecto.Changeset{errors: errors} = changeset}) do
    if Keyword.has_key?(errors, :id), do: {:error, :not_found}, else: {:error, changeset}
  end

  defp map_stale(result), do: result

  # ── Side effects ───────────────────────────────────────────────────

  defp after_delete(viewer, deleted, board_id) do
    maybe_audit_owner_delete(viewer, deleted, board_id)
    broadcast(deleted.task_id, board_id)
    emit_deleted(deleted, board_id, viewer)
    {:ok, deleted}
  end

  defp maybe_audit_owner_delete(%{user_id: user_id}, %TaskAttachment{} = deleted, board_id)
       when is_integer(user_id) and deleted.uploaded_by_id != user_id do
    metadata =
      [
        user_id: user_id,
        organization_id: organization_id(board_id),
        board_id: board_id,
        task_id: deleted.task_id,
        comment_id: deleted.comment_id,
        attachment_id: deleted.id,
        uploaded_by_id: deleted.uploaded_by_id
      ]
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)

    AuditLog.event(:attachment_deleted_by_owner, metadata)
  end

  defp maybe_audit_owner_delete(_viewer, _deleted, _board_id), do: :ok

  # The Organization of the board's workspace, so the row is listed in that
  # Organization's audit log; nil for a board outside any Organization.
  defp organization_id(board_id) do
    case Usage.quota_scope(board_id) do
      {:organization, organization_id} -> organization_id
      {:board, _board_id} -> nil
    end
  end

  defp broadcast_created({:ok, attachment} = created, board_id) do
    broadcast(attachment.task_id, board_id)
    created
  end

  defp broadcast_created({:error, _reason} = refused, _board_id), do: refused

  defp broadcast(task_id, board_id) do
    payload = %{task_id: task_id, board_id: board_id}

    Phoenix.PubSub.broadcast(
      Kanban.PubSub,
      "board:#{board_id}",
      {__MODULE__, :attachment_changed, payload}
    )

    Kanban.Telemetry.emit(
      [:kanban, :pubsub, :broadcast],
      %{count: 1},
      Map.put(payload, :event, :attachment_changed)
    )
  end

  defp emit_downloaded(attachment, board_id, viewer, via) do
    Kanban.Telemetry.emit(
      [:kanban, :attachment, :downloaded],
      %{count: 1, byte_size: attachment.byte_size},
      %{
        attachment_id: attachment.id,
        task_id: attachment.task_id,
        board_id: board_id,
        user_id: viewer.user_id,
        via: via
      }
    )
  end

  defp emit_deleted(attachment, board_id, viewer) do
    Kanban.Telemetry.emit(
      [:kanban, :attachment, :deleted],
      %{count: 1, byte_size: attachment.byte_size},
      %{
        attachment_id: attachment.id,
        task_id: attachment.task_id,
        board_id: board_id,
        user_id: viewer.user_id
      }
    )
  end
end
