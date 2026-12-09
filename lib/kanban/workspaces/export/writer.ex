defmodule Kanban.Workspaces.Export.Writer do
  @moduledoc """
  Writes a workspace export archive to disk (W2222).

  The rows are read inside one database transaction, board by board, with
  `Repo.stream/2`, and each row is written to its entity file as soon as it is
  read, so a workspace with thousands of tasks is never held in memory at
  once. The transaction runs at REPEATABLE READ, READ ONLY, so every file and
  the manifest's counts describe one consistent snapshot.

  The entity files are written to a scratch directory inside the export
  directory, zipped there, and the zip is renamed into
  `<export_dir>/<workspace_id>/<export_id>.zip` — a rename on one filesystem,
  so a half-written archive is never visible at the final path. The scratch
  directory has an unpredictable name (`create_tmp_dir/1`, 128 random bits)
  and is created exclusively and owner-only, so nothing can be planted at its
  path beforehand: an existing directory or symlink there fails the export
  instead of being written through. It is removed when the write returns,
  raises or throws; a guard process (`Kanban.TmpDirGuard`) removes it when
  the job process is killed; and the hourly
  `Kanban.Workspaces.Export.CleanupWorker` removes one a killed VM left once
  it is an hour older than that worker's `:stale_after_hours`, provided the export
  directory is this user's own directory that no other user can write to and
  this user made the scratch directory.

  Attachment blobs are copied from `Kanban.Attachments.Storage` into the
  scratch directory after the snapshot transaction has ended, so slow
  storage never holds a read transaction open
  (`Kanban.Workspaces.Export.AttachmentBlobs`), and zipped as
  `attachments/<id>` entries beside the JSON files. A file deleted after the
  snapshot, missing from storage, or no longer matching its row is left out
  rather than failing the export (decided 2026-11-03): its row is dropped
  from `attachments.json`, the manifest counts what the archive holds, and
  the manifest's `skipped_attachments` lists each id left out with its
  reason, `"missing"` or `"changed"`.

  A hold's export (W2883) keeps only `opts[:board_ids]` of the workspace's
  own boards (`[]`: all) and adds the two files of `Writer.HoldFiles`, read
  in the same snapshot, as format version 3; otherwise it is version 2.

  Errors come back as one of two codes and never as a message or a path:
  `:storage_unavailable` when the disk or attachment storage refused a read
  or a write, `:export_failed` for anything else.
  """

  import Ecto.Query, warn: false

  alias Kanban.Accounts.User
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Boards.Board
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns.Column
  alias Kanban.Labels.Label
  alias Kanban.Labels.TaskLabel
  alias Kanban.Repo
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskComment
  alias Kanban.Tasks.TaskHistory
  alias Kanban.TmpDirGuard
  alias Kanban.Workspaces.Export.AttachmentBlobs
  alias Kanban.Workspaces.Export.Serializer
  alias Kanban.Workspaces.Export.Writer.HoldFiles
  alias Kanban.Workspaces.Workspace
  alias Kanban.Workspaces.WorkspaceMember

  require Logger

  @max_rows 500
  @doc false
  def max_rows, do: @max_rows
  @label "workspace export"
  @board_entities [
    :boards,
    :columns,
    :labels,
    :tasks,
    :task_labels,
    :comments,
    :task_history,
    :attachments,
    :board_users
  ]
  @task_user_fields [
    :assigned_to_id,
    :created_by_id,
    :completed_by_id,
    :reviewed_by_id,
    :archived_by_id
  ]

  @type result :: %{path: String.t(), byte_size: non_neg_integer(), counts: map()}

  @doc """
  Writes the archive of `workspace` for the export with `export_id` under
  `export_dir`. Returns the final path, its size and the per-entity counts.

  The scratch directory is checked out through `Kanban.TmpDirGuard`; when no
  guard can be started the export fails with `:export_failed` before anything
  is written. `:supervisor` names the task supervisor for the guard, for
  tests (default `Kanban.TaskSupervisor`). `:legal_hold_id` and `:board_ids`
  make it a hold's export; the Worker reads both from the export row.
  """
  @spec write_archive(Workspace.t(), integer(), String.t(), keyword()) ::
          {:ok, result()} | {:error, :storage_unavailable | :export_failed}
  def write_archive(%Workspace{} = workspace, export_id, export_dir, opts \\ [])
      when is_integer(export_id) and is_binary(export_dir) do
    job = {workspace, hold_filter(opts)}

    case checkout_scratch(export_dir, opts) do
      {:ok, scratch} ->
        build_in(job, export_id, scratch, archive_path(export_dir, workspace.id, export_id))

      {:error, reason} ->
        {:error, error_code(reason)}
    end
  end

  defp hold_filter(opts),
    do: %{legal_hold_id: opts[:legal_hold_id], board_ids: opts[:board_ids]}

  # The guard creates the directory itself, once it is monitoring this process.
  defp checkout_scratch(export_dir, opts) do
    create = fn -> create_tmp_dir(export_dir) end

    with :ok <- mkdir(export_dir),
         do: TmpDirGuard.checkout(create, @label, Keyword.take(opts, [:supervisor]))
  end

  @doc """
  Creates a new owner-only scratch directory in `export_dir` with a random
  name, `.tmp-` and 22 URL-safe characters (128 bits from
  `:crypto.strong_rand_bytes/1`), so its path cannot be guessed. It is created
  exclusively: `{:error, :eexist}` when anything, a symlink included, already
  has that name. The name carries no export or workspace id.
  """
  @spec create_tmp_dir(String.t()) :: {:ok, String.t()} | {:error, File.posix()}
  def create_tmp_dir(export_dir) when is_binary(export_dir) do
    name = ".tmp-" <> (16 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false))
    path = Path.join(export_dir, name)

    with :ok <- mkdir_exclusive(path), do: {:ok, path}
  end

  @doc false
  # File.mkdir/1, unlike mkdir_p, fails on an existing path instead of
  # reusing it, and never follows a symlink planted there.
  @spec mkdir_exclusive(String.t()) :: :ok | {:error, File.posix()}
  def mkdir_exclusive(path) do
    with :ok <- File.mkdir(path), do: restrict(path, 0o700)
  end

  defp build_in(job, export_id, scratch, final) do
    build_archive(job, scratch.path, final)
  rescue
    error ->
      Logger.warning("workspace export #{export_id} failed: #{inspect(error.__struct__)}")

      {:error, error_code(error)}
  catch
    {:storage, reason} -> {:error, error_code(reason)}
  after
    TmpDirGuard.release(scratch, @label)
  end

  defp archive_path(export_dir, workspace_id, export_id),
    do: Path.join([export_dir, Integer.to_string(workspace_id), "#{export_id}.zip"])

  defp build_archive(job, tmp_dir, final) do
    with :ok <- final |> Path.dirname() |> mkdir(),
         {:ok, {counts, blob_names}} <- write_contents(job, tmp_dir),
         {:ok, size} <- finish_archive(tmp_dir, final, entry_names(job, blob_names)) do
      {:ok, %{path: final, byte_size: size, counts: counts}}
    else
      {:error, reason} -> {:error, error_code(reason)}
    end
  end

  # The snapshot transaction first; the blobs are copied once it has ended,
  # and the manifest is written last, once the attachments left out are known.
  defp write_contents(job, tmp_dir) do
    with {:ok, {counts, blobs, exported_at}} <- write_files(job, tmp_dir),
         {:ok, %{names: blob_names, skipped: skipped}} <- AttachmentBlobs.copy(blobs, tmp_dir) do
      counts = drop_skipped(tmp_dir, counts, skipped)
      write_manifest(tmp_dir, job, counts, {exported_at, skipped})
      {:ok, {counts, blob_names}}
    end
  end

  # A blob left out of the archive takes its attachments.json row with it,
  # so every row still has its blob. The rows are small metadata, so the
  # file is read back whole.
  defp drop_skipped(_tmp_dir, counts, []), do: counts

  defp drop_skipped(tmp_dir, counts, skipped) do
    path = Path.join(tmp_dir, Serializer.file_name(:attachments))
    ids = MapSet.new(skipped, & &1.id)
    rows = path |> File.read!() |> Jason.decode!() |> Enum.reject(&MapSet.member?(ids, &1["id"]))
    write_file!(path, Jason.encode_to_iodata!(rows))
    Map.put(counts, :attachments, length(rows))
  end

  # Zips the scratch directory into the final path, restricts the archive to
  # its owner and returns its size.
  defp finish_archive(tmp_dir, final, names) do
    with :ok <- zip(tmp_dir, final, names),
         :ok <- restrict(final, 0o600),
         {:ok, %File.Stat{size: size}} <- File.stat(final) do
      {:ok, size}
    end
  end

  defp mkdir(path) do
    with :ok <- File.mkdir_p(path), do: restrict(path, 0o700)
  end

  # Owner-only, so other OS users on a shared host cannot read the archives.
  # Best effort: an operator-provided EXPORT_DIR the app may write to but not
  # chmod still works.
  defp restrict(path, mode) do
    _ = File.chmod(path, mode)
    :ok
  end

  defp write_files(job, tmp_dir) do
    Repo.transaction(fn -> write_snapshot(job, tmp_dir) end, timeout: :infinity)
  end

  defp version({_workspace, %{legal_hold_id: nil}}), do: Serializer.format_version()
  defp version({_workspace, %{legal_hold_id: _hold_id}}), do: Serializer.hold_format_version()

  defp entry_names(job, blob_names),
    do: (job |> version() |> Serializer.file_names()) ++ blob_names

  # Runs inside the transaction: every entity file. Returns the counts, the
  # blobs to copy once the transaction has ended and the snapshot's time.
  defp write_snapshot({workspace, filter} = job, tmp_dir) do
    snapshot()
    exported_at = DateTime.utc_now()
    board_ids = board_ids(workspace.id, filter.board_ids)
    {counts, user_ids, blobs} = write_board_entities(tmp_dir, board_ids)
    counts = write_people_and_hold(tmp_dir, job, board_ids, {counts, user_ids})
    {counts, Enum.reverse(blobs), exported_at}
  end

  # The members, the hold's two files (a hold's export only) and, last, every
  # user the other files name.
  defp write_people_and_hold(tmp_dir, {workspace, _filter} = job, board_ids, {counts, user_ids}) do
    {member_count, user_ids} = write_members(tmp_dir, workspace.id, user_ids)
    {hold_counts, user_ids} = HoldFiles.write(tmp_dir, job, board_ids, user_ids)

    counts
    |> Map.merge(hold_counts)
    |> Map.put(:workspace_members, member_count)
    |> Map.put(:users, write_users(tmp_dir, user_ids))
  end

  defp write_board_entities(tmp_dir, board_ids) do
    Enum.reduce(@board_entities, {%{}, MapSet.new(), []}, fn entity, {counts, user_ids, blobs} ->
      {count, user_ids, blobs} = write_entity(tmp_dir, entity, board_ids, {user_ids, blobs})
      {Map.put(counts, entity, count), user_ids, blobs}
    end)
  end

  defp write_manifest(tmp_dir, {workspace, _filter} = job, counts, {exported_at, skipped}) do
    manifest =
      Serializer.encode_manifest(workspace.name, counts, exported_at, skipped, version(job))

    path = Path.join(tmp_dir, Serializer.file_name(:manifest))
    write_file!(path, manifest)
  end

  # The export reads one snapshot. The test sandbox runs every transaction
  # nested inside its own, where the level can no longer be set, so
  # config/test.exs turns this off.
  defp snapshot do
    settings = Application.get_env(:kanban, __MODULE__, [])

    if Keyword.get(settings, :snapshot_isolation, true) do
      Repo.query!("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
    end

    :ok
  end

  # Always the workspace's own boards: a hold's list only narrows them, so a
  # board id of another workspace in the row is never exported.
  defp board_ids(workspace_id, only) do
    from(b in Board, where: b.workspace_id == ^workspace_id, order_by: b.id, select: b.id)
    |> only_boards(only)
    |> Repo.all()
  end

  defp only_boards(query, [_ | _] = ids), do: from(b in query, where: b.id in ^ids)
  defp only_boards(query, _every_board), do: query

  defp write_entity(tmp_dir, entity, board_ids, {user_ids, blobs}) do
    path = Path.join(tmp_dir, Serializer.file_name(entity))

    open_array!(path, fn io ->
      Enum.reduce(board_ids, {0, user_ids, blobs}, &write_board_rows(io, entity, &1, &2))
    end)
  end

  defp write_board_rows(io, entity, board_id, acc) do
    entity
    |> board_query(board_id)
    |> Repo.stream(max_rows: @max_rows)
    |> Enum.reduce(acc, fn row, {count, ids, blobs} ->
      write_row!(io, entity, row, count)
      {count + 1, collect_user_ids(entity, row, ids), collect_blob(entity, row, blobs)}
    end)
  end

  defp write_members(tmp_dir, workspace_id, user_ids) do
    path = Path.join(tmp_dir, Serializer.file_name(:workspace_members))

    query =
      from m in WorkspaceMember,
        where: m.workspace_id == ^workspace_id and m.role in [:member, :guest],
        order_by: m.id

    open_array!(path, fn io ->
      query
      |> Repo.stream(max_rows: @max_rows)
      |> Enum.reduce({0, user_ids}, fn row, {count, ids} ->
        write_row!(io, :workspace_members, row, count)
        {count + 1, MapSet.put(ids, row.user_id)}
      end)
    end)
  end

  defp write_users(tmp_dir, user_ids) do
    ids = user_ids |> MapSet.delete(nil) |> MapSet.to_list()

    from(u in User,
      where: u.id in ^ids,
      order_by: u.id,
      select: %{id: u.id, email: u.email, name: u.name}
    )
    |> Repo.all()
    |> then(&write_rows!(tmp_dir, :users, &1))
  end

  @doc false
  # A small, already-loaded list of rows as one entity file; its count.
  def write_rows!(tmp_dir, entity, rows) do
    path = Path.join(tmp_dir, Serializer.file_name(entity))

    {count, _ids} =
      open_array!(path, fn io ->
        rows
        |> Enum.with_index()
        |> Enum.each(fn {row, index} -> write_row!(io, entity, row, index) end)

        {length(rows), nil}
      end)

    count
  end

  defp board_query(:boards, board_id), do: from(b in Board, where: b.id == ^board_id)

  defp board_query(:columns, board_id),
    do: from(c in Column, where: c.board_id == ^board_id, order_by: c.id)

  defp board_query(:labels, board_id),
    do: from(l in Label, where: l.board_id == ^board_id, order_by: l.id)

  defp board_query(:board_users, board_id),
    do: from(bu in BoardUser, where: bu.board_id == ^board_id, order_by: bu.id)

  defp board_query(:tasks, board_id) do
    from t in Task,
      join: c in Column,
      on: c.id == t.column_id,
      where: c.board_id == ^board_id,
      order_by: t.id
  end

  defp board_query(:task_labels, board_id) do
    from tl in TaskLabel,
      join: t in Task,
      on: t.id == tl.task_id,
      join: c in Column,
      on: c.id == t.column_id,
      where: c.board_id == ^board_id,
      order_by: tl.id,
      select: %{task_id: tl.task_id, label_id: tl.label_id}
  end

  defp board_query(:comments, board_id), do: task_child_query(TaskComment, board_id)
  defp board_query(:task_history, board_id), do: task_child_query(TaskHistory, board_id)
  defp board_query(:attachments, board_id), do: task_child_query(TaskAttachment, board_id)

  defp task_child_query(schema, board_id) do
    from r in schema,
      join: t in Task,
      on: t.id == r.task_id,
      join: c in Column,
      on: c.id == t.column_id,
      where: c.board_id == ^board_id,
      order_by: r.id
  end

  defp collect_user_ids(:tasks, task, ids),
    do: Enum.reduce(@task_user_fields, ids, &MapSet.put(&2, Map.fetch!(task, &1)))

  defp collect_user_ids(:comments, comment, ids) do
    [comment.author_user_id | comment.mentioned_user_ids || []]
    |> Enum.reduce(ids, &MapSet.put(&2, &1))
  end

  defp collect_user_ids(:task_history, history, ids),
    do: ids |> MapSet.put(history.from_user_id) |> MapSet.put(history.to_user_id)

  defp collect_user_ids(:attachments, attachment, ids),
    do: MapSet.put(ids, attachment.uploaded_by_id)

  defp collect_user_ids(:board_users, board_user, ids), do: MapSet.put(ids, board_user.user_id)
  defp collect_user_ids(_entity, _row, ids), do: ids

  # The storage key leaves the transaction only in this list, never in a row.
  defp collect_blob(:attachments, attachment, blobs),
    do: [Map.take(attachment, [:id, :storage_key, :byte_size, :sha256]) | blobs]

  defp collect_blob(_entity, _row, blobs), do: blobs

  @doc false
  # Writes a JSON array to `path`; `fun` writes its rows and its result is returned.
  def open_array!(path, fun) do
    # No :delayed_write: a disk-full error then surfaces on the write itself,
    # as a storage error, rather than on close as a MatchError.
    case File.open(path, [:write, :binary], fn io ->
           write!(io, "[")
           result = fun.(io)
           write!(io, "]")
           result
         end) do
      {:ok, result} -> result
      {:error, reason} -> throw({:storage, reason})
    end
  end

  @doc false
  def write_row!(io, entity, row, index) do
    separator = if index == 0, do: "", else: ","
    json = entity |> Serializer.encode_row(row) |> Jason.encode_to_iodata!()
    write!(io, [separator, json])
  end

  defp write!(io, data) do
    case :file.write(io, data) do
      :ok -> :ok
      {:error, reason} -> throw({:storage, reason})
    end
  end

  defp write_file!(path, data) do
    case File.write(path, data) do
      :ok -> :ok
      {:error, reason} -> throw({:storage, reason})
    end
  end

  # Files only, never the attachments directory itself, so the zip holds no
  # directory entry for the importer to refuse.
  defp zip(tmp_dir, final, names) do
    tmp_zip = Path.join(tmp_dir, "archive.zip")
    files = Enum.map(names, &String.to_charlist/1)

    zip_name = String.to_charlist(tmp_zip)
    cwd = String.to_charlist(tmp_dir)

    with {:ok, _name} <- :zip.create(zip_name, files, cwd: cwd) do
      File.rename(tmp_zip, final)
    end
  end

  @storage_errors [:eacces, :enospc, :erofs, :enoent, :enotdir, :eisdir, :edquot, :eperm, :eexist]

  defp error_code(reason) when reason in @storage_errors, do: :storage_unavailable
  defp error_code(:storage_unavailable), do: :storage_unavailable
  defp error_code(%File.Error{}), do: :storage_unavailable
  defp error_code(_reason), do: :export_failed
end
