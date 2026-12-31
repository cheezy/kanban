defmodule Kanban.Attachments.Pipeline do
  @moduledoc false
  # The scope-free core of storing a file, shared by
  # `Kanban.Attachments.create_attachment/4`,
  # `Kanban.Attachments.store_rewrite_file/3`,
  # `Kanban.Attachments.copy_rewrite_file/2` and
  # `Kanban.Attachments.import_attachment/4`. It never authorizes and never broadcasts: the
  # caller has already resolved the board (through the task's column, or from
  # the rewrite), checked access and the plan, and built the base struct with
  # the server-set ids. The board id comes alongside, not on the struct: a row
  # stores no board, and the board is used only for the storage key's prefix,
  # the quota pre-check, the board row's key-share lock and telemetry. Inside
  # the insert transaction the quota scope is derived again under the locks.
  #
  # The base is a TaskAttachment, or a RewriteFile for a source file a Jira
  # rewrite holds. `Kanban.Attachments.Pipeline.Destination` holds what
  # differs: a source file has no per-task count, and locks its rewrite where
  # an attachment locks its comment and task. Every other step is the same.
  #
  # The steps, in order:
  #
  #   1. Pre-check the per-task count, which needs no file IO.
  #   2. Refuse an empty or too large temp file from File.stat (never a
  #      client value) before reading it, then read it exactly once into a
  #      private snapshot capped one byte past the limit. byte_size is the
  #      snapshot's size, and every later step reads the snapshot, which is
  #      removed when the call ends.
  #   3. Hash the snapshot for its sha256. For an :images_only upload, read
  #      the image type from the snapshot too, in place of the client's.
  #   4. Build the changeset, which sniffs the contents against the type, and
  #      pre-check the quota, all before anything is stored. Bytes the caller's
  #      :frees says the insert will release from the scope do not count.
  #   5. Park a pending tombstone for the new key, due one hour later, then
  #      put the snapshot.
  #   6. In one transaction: run the caller's :before_lock, then key-share lock the uploader, board and comment
  #      rows, lock the task row (or, for a source file, share-lock its
  #      rewrite after the board), then the quota scope's advisory lock,
  #      re-check count and quota, insert, run the caller's :after_insert, and
  #      remove the pending tombstone, refusing with :storage_unavailable if
  #      the cleanup worker has already claimed the key (its attempts are no
  #      longer 0). An error from :after_insert undoes the insert and is
  #      returned as it is.
  #   7. If the put or the transaction fails, delete the blob and, only when
  #      that succeeds, its tombstone; otherwise the tombstone stays for the
  #      cleanup worker.
  #   8. If the file was not stored, whichever step stopped it, ask the
  #      caller's :if_not_stored whether that says anything about it.
  #
  # Telemetry: `uploaded` after the insert commits, `upload_refused` for each
  # of the seven refusal reasons, and `upload_refused` with `:invalid_file`
  # for a file the changeset refuses for any other reason (an unusable name,
  # say), whose caller still gets the changeset. Metadata carries ids, sizes
  # and the reason only, never the filename, the contents or the hash. An
  # :import event names no user: the row's uploader is the matched Jira author,
  # who did not act here.

  alias Ecto.Changeset
  alias Kanban.Attachments.FileChecks
  alias Kanban.Attachments.Limits
  alias Kanban.Attachments.PendingBlob
  alias Kanban.Attachments.Pipeline.Destination
  alias Kanban.Attachments.Storage
  alias Kanban.Attachments.Usage
  alias Kanban.Repo

  @not_allowed "is not an allowed type"
  @fk_fields [:task_id, :comment_id, :rewrite_id, :uploaded_by_id]

  @refusal_reasons [
    :too_large,
    :type_not_allowed,
    :type_mismatch,
    :empty,
    :too_many_files,
    :quota_exceeded,
    :storage_unavailable
  ]

  @type upload :: %{path: Path.t(), filename: String.t(), content_type: String.t() | nil}
  @type source :: :upload | :import | :rewrite

  @doc false
  @spec refusal_reasons() :: [atom()]
  def refusal_reasons, do: @refusal_reasons

  @doc false
  # Options: `:source` (required); `:before_lock`, a function of no arguments
  # run first inside the insert transaction, for a lock that must be taken
  # before the pipeline's own, returning `:ok` or `{:error, reason}`, which
  # stores nothing; `:after_insert`, a function given the
  # inserted row inside the insert transaction, returning `:ok` or
  # `{:error, reason}`; `:frees`, a function given the quota scope,
  # returning how many of the bytes counted against it `:after_insert` deletes
  # in that same transaction, at most the file's own size, which is asked when
  # the file does not fit without them, before the store and again under the
  # scope's lock; and `:if_not_stored`, a function of no arguments asked once
  # the file was refused or failed, after the insert transaction if it got that
  # far. It returns `:ok` to let that stand, or `{:error, reason}` to return
  # instead when another job stored this very file meanwhile. Return a reason
  # that is no refusal, and no event is emitted; and `:images_only`, `true` for
  # an upload that may only be a PNG, JPEG, GIF or WebP. Its type is then read
  # from the contents and the caller's `content_type` is ignored, and any other
  # contents are refused with `:type_not_allowed`.
  @spec create(row, integer(), term(), [
          {:source, source()}
          | {:before_lock, (-> :ok | {:error, atom()})}
          | {:after_insert, (row -> :ok | {:error, term()})}
          | {:frees, (Usage.quota_scope() -> non_neg_integer())}
          | {:if_not_stored, (-> :ok | {:error, atom()})}
          | {:images_only, boolean()}
        ]) :: {:ok, row} | {:error, term()}
        when row: Destination.t()
  def create(base, board_id, upload, opts) when is_integer(board_id) do
    source = Keyword.fetch!(opts, :source)
    hooks = hooks(opts)

    base
    |> run(board_id, upload, hooks)
    |> check_not_stored(hooks)
    |> report(base, board_id, source)
  end

  defp hooks(opts) do
    %{
      before_lock: Keyword.get(opts, :before_lock, fn -> :ok end),
      after_insert: Keyword.get(opts, :after_insert, fn _row -> :ok end),
      frees: Keyword.get(opts, :frees, fn _scope -> 0 end),
      if_not_stored: Keyword.get(opts, :if_not_stored, fn -> :ok end),
      images_only: Keyword.get(opts, :images_only, false)
    }
  end

  # Asked after a limit was, never only before it: another job can commit in
  # between. What it stored to fill the limit, it committed together with what
  # :if_not_stored reads.
  defp check_not_stored({:error, _reason} = error, hooks) do
    with :ok <- hooks.if_not_stored.(), do: error
  end

  defp check_not_stored(stored, _hooks), do: stored

  defp run(base, board_id, upload, hooks) do
    with {:ok, file, attrs} <- read_upload(upload, base) do
      try do
        prepare_and_store(base, board_id, attrs, file, hooks)
      after
        remove_snapshot(file.path)
      end
    end
  end

  defp prepare_and_store(base, board_id, attrs, file, hooks) do
    with {:ok, attrs} <- put_image_type(attrs, file, hooks.images_only),
         {:ok, changeset, key} <- prepare(base, board_id, attrs, file, hooks) do
      store(changeset, key, file, board_id, hooks)
    end
  end

  # An upload that may only be an image gets its type from the snapshot, so
  # the client's own type is never looked at. The changeset still holds the
  # name's extension to it.
  defp put_image_type(attrs, _file, false), do: {:ok, attrs}

  defp put_image_type(attrs, file, true) do
    with {:ok, type} <- FileChecks.image_type(file.path),
         do: {:ok, %{attrs | content_type: type}}
  end

  # The caller's file is read exactly once, into a private snapshot capped one
  # byte past the size limit. Its size, sha256, sniff and the stored bytes all
  # come from the snapshot, so a file that grows or is rewritten after the
  # size check can never store bytes that differ from what was checked and
  # counted against the quota.
  defp inspect_file(path) do
    with {:ok, _size} <- file_size(path),
         {:ok, snapshot, size} <- snapshot(path) do
      hash_snapshot(snapshot, size)
    end
  end

  defp hash_snapshot(snapshot, size) do
    case FileChecks.sha256(snapshot) do
      {:ok, sha256} -> {:ok, %{path: snapshot, size: size, sha256: sha256}}
      {:error, reason} -> discard_snapshot(snapshot, reason)
    end
  end

  # The snapshot is a Plug.Upload temp file, so Plug's upload server removes
  # it when this process ends, whatever ends it. The `after` in run/2 removes
  # it sooner on every normal return, but an exit signal (a LiveView killed
  # mid-upload, a shutdown) skips `after` clauses and left a full copy of the
  # user's file in the temp directory for good (G488 exploratory campaign,
  # 2026-11-02).
  defp snapshot(source) do
    with {:ok, target} <- Plug.Upload.random_file("stride-upload"),
         {:ok, device} <- File.open(target, [:write, :binary, :raw]) do
      copied = copy_capped(source, device, target)
      _ = File.close(device)
      settle_snapshot(copied, target)
    else
      _error -> {:error, :unreadable}
    end
  end

  # Both files are opened raw, in this process. Opened any other way, a file
  # is opened by the VM's one file server, so a source swapped for a FIFO
  # (or on a hung mount) after the size check would stall every other file
  # call in the VM behind this upload.
  defp copy_capped(source, device, target) do
    with :ok <- File.chmod(target, 0o600) do
      :file.copy({source, [:read, :binary, :raw]}, device, Limits.max_file_bytes() + 1)
    end
  end

  # A refused or failed snapshot is removed here, so the caller only ever
  # holds a snapshot path that it must clean up itself.
  defp settle_snapshot({:ok, 0}, target), do: discard_snapshot(target, :empty)

  defp settle_snapshot({:ok, size}, target) do
    if size > Limits.max_file_bytes(),
      do: discard_snapshot(target, :too_large),
      else: {:ok, target, size}
  end

  defp settle_snapshot(_error, target), do: discard_snapshot(target, :unreadable)

  defp discard_snapshot(snapshot, reason) do
    remove_snapshot(snapshot)
    {:error, reason}
  end

  # Plug.Upload.delete/1 also drops Plug's record of the file, which a
  # long-lived caller such as a LiveView would otherwise accumulate.
  defp remove_snapshot(snapshot) do
    _ = Plug.Upload.delete(snapshot)
    :ok
  end

  # Everything that can refuse the file before it is stored: the changeset,
  # then the quota.
  defp prepare(base, board_id, attrs, file, hooks) do
    key = storage_key(board_id)

    with {:ok, changeset} <- build_changeset(base, key, attrs, file),
         :ok <- check_limits(base, Usage.quota_scope(board_id), file.size, hooks) do
      {:ok, changeset, key}
    end
  end

  # The bytes the insert frees are asked after the bytes in use were read, and
  # those are then read again. Asked first, without the lock, they miss what
  # another job that commits in between lets this file free, though its bytes
  # are counted: a file that fits would be refused.
  defp check_limits(base, scope, size, hooks) do
    with {:error, :quota_exceeded} = full <- Destination.check_limits(base, scope, size) do
      case hooks.frees.(scope) do
        0 -> full
        freed -> Destination.check_limits(base, scope, size - freed)
      end
    end
  end

  # The upload's shape, then the per-task count, which needs no file IO, and
  # only then the file itself.
  defp read_upload(%{path: path, filename: filename} = upload, base)
       when is_binary(path) and is_binary(filename) do
    with :ok <- Destination.precheck(base),
         {:ok, file} <- inspect_file(path) do
      {:ok, file, %{filename: filename, content_type: Map.get(upload, :content_type)}}
    end
  end

  defp read_upload(_upload, _base), do: {:error, :unreadable}

  defp file_size(path) do
    case File.stat(path) do
      {:ok, %File.Stat{type: :regular, size: 0}} -> {:error, :empty}
      {:ok, %File.Stat{type: :regular, size: size}} -> check_size(size)
      _other -> {:error, :unreadable}
    end
  end

  defp check_size(size) do
    if size > Limits.max_file_bytes(), do: {:error, :too_large}, else: {:ok, size}
  end

  @doc """
  A new, unguessable storage key for a blob on the board with id `board_id`:
  `boards/<board_id>/<uuid>`. Every stored attachment gets its key here,
  including one restored by a workspace import, so keys have one format.
  """
  @spec storage_key(integer()) :: String.t()
  def storage_key(board_id) when is_integer(board_id),
    do: "boards/#{board_id}/#{Ecto.UUID.generate()}"

  # The changeset sniffs `{:file, path}` itself: its own head for a binary
  # type, and the whole body for a text type, which a fixed-size head could
  # not prove is text.
  defp build_changeset(base, key, attrs, file) do
    changeset =
      Destination.changeset(
        %{base | storage_key: key},
        Map.merge(attrs, %{byte_size: file.size, sha256: file.sha256}),
        {:file, file.path}
      )

    if changeset.valid?, do: {:ok, changeset}, else: refuse_changeset(changeset)
  end

  # A changeset refusal with no reason of its own is tagged here, so report/3
  # counts it as :invalid_file; the caller still gets the changeset.
  defp refuse_changeset(changeset) do
    case refusal_reason(changeset.errors) do
      nil -> {:error, {:invalid_file, changeset}}
      reason -> {:error, reason}
    end
  end

  # An unusable file name also leaves the type undeterminable, so it is
  # checked first: the caller gets the changeset, not a misleading
  # :type_mismatch.
  defp refusal_reason(errors) do
    cond do
      Keyword.has_key?(errors, :filename) -> nil
      size_error?(errors, :greater_than) -> :empty
      size_error?(errors, :less_than_or_equal_to) -> :too_large
      content_type_error(errors) == @not_allowed -> :type_not_allowed
      content_type_error(errors) != nil -> :type_mismatch
      true -> nil
    end
  end

  defp size_error?(errors, kind) do
    Enum.any?(errors, fn
      {:byte_size, {_message, opts}} -> opts[:kind] == kind
      _other -> false
    end)
  end

  defp content_type_error(errors) do
    case Keyword.get(errors, :content_type) do
      {message, _opts} -> message
      nil -> nil
    end
  end

  defp store(changeset, key, file, board_id, hooks) do
    PendingBlob.park!(key)
    content_type = Changeset.get_field(changeset, :content_type)

    case Storage.put(key, {:file, file.path}, content_type: content_type) do
      :ok ->
        changeset |> insert(key, file.size, board_id, hooks) |> discard_on_error(key)

      {:error, _reason} ->
        PendingBlob.discard(key)
        {:error, :storage_unavailable}
    end
  end

  # The row's ids are server-set, so they are on the changeset's struct, never
  # among its changes.
  defp insert(%Changeset{data: base} = changeset, key, size, board_id, hooks) do
    Repo.transact(fn ->
      with :ok <- hooks.before_lock.(),
           {:ok, scope} <- Destination.lock(base, board_id),
           :ok <- check_limits(base, scope, size, hooks),
           {:ok, row} <- insert_row(changeset, hooks.after_insert),
           :ok <- PendingBlob.release(key) do
        {:ok, row}
      end
    end)
  end

  defp insert_row(changeset, after_insert) do
    with {:ok, row} <- changeset |> Repo.insert() |> map_insert_error(),
         :ok <- after_insert.(row),
         do: {:ok, row}
  end

  # A task, comment, rewrite or uploader deleted between the checks and the
  # insert fails a foreign key; to the caller the thing it named is gone.
  defp map_insert_error({:error, %Changeset{errors: errors} = changeset}) do
    if errors != [] and Enum.all?(errors, fn {field, _} -> field in @fk_fields end),
      do: {:error, :not_found},
      else: {:error, changeset}
  end

  defp map_insert_error(result), do: result

  defp discard_on_error({:ok, _attachment} = result, _key), do: result

  defp discard_on_error({:error, _reason} = error, key) do
    PendingBlob.discard(key)
    error
  end

  defp report({:ok, row} = result, _base, board_id, source) do
    Kanban.Telemetry.emit(
      [:kanban, :attachment, :uploaded],
      %{count: 1, byte_size: row.byte_size},
      row
      |> Destination.uploaded_metadata()
      |> actor(source)
      |> Map.merge(%{board_id: board_id, source: source})
    )

    result
  end

  defp report({:error, {:invalid_file, changeset}}, base, board_id, source) do
    emit_refused(:invalid_file, base, board_id, source)
    {:error, changeset}
  end

  defp report({:error, reason} = result, base, board_id, source)
       when reason in @refusal_reasons do
    emit_refused(reason, base, board_id, source)
    result
  end

  defp report(result, _base, _board_id, _source), do: result

  defp emit_refused(reason, base, board_id, source) do
    Kanban.Telemetry.emit(
      [:kanban, :attachment, :upload_refused],
      %{count: 1},
      base
      |> Destination.refused_metadata()
      |> actor(source)
      |> Map.merge(%{reason: reason, source: source, board_id: board_id})
    )
  end

  defp actor(metadata, :import), do: Map.delete(metadata, :user_id)
  defp actor(metadata, _source), do: metadata
end
