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
  in the same snapshot, as format version 3; otherwise it is version 2. Its
  manifest, and when a signing key is configured its `manifest.json.sig`
  and `README.txt`, are written by `Writer.HoldManifest` (W2884), which
  hashes every other file once the attachments are copied.

  Errors come back as a code and never as a message or a path:
  `:storage_unavailable` when the disk or attachment storage refused a read
  or a write, `:signing_key_changed` when a hold's export would be signed by
  another key than the one current when it started (or by none),
  `:export_failed` for anything else.
  """

  import Ecto.Query, warn: false

  alias Kanban.Accounts.User
  alias Kanban.Boards.Board
  alias Kanban.Repo
  alias Kanban.TmpDirGuard
  alias Kanban.Workspaces.Export.AttachmentBlobs
  alias Kanban.Workspaces.Export.Serializer
  alias Kanban.Workspaces.Export.Writer.BoardQueries
  alias Kanban.Workspaces.Export.Writer.HoldFiles
  alias Kanban.Workspaces.Export.Writer.HoldManifest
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

  @type result :: %{
          path: String.t(),
          byte_size: non_neg_integer(),
          counts: map(),
          signed_key_id: String.t() | nil
        }

  @doc """
  Writes the archive of `workspace` for the export with `export_id` under
  `export_dir`. Returns the final path, its size and the per-entity counts.

  The scratch directory is checked out through `Kanban.TmpDirGuard`; when no
  guard can be started the export fails with `:export_failed` before anything
  is written. `:supervisor` names the task supervisor for the guard, for
  tests (default `Kanban.TaskSupervisor`). `:legal_hold_id` and `:board_ids`
  make it a hold's export; the Worker reads both, and `:requested_by`
  (`%{user_id, email}`) and `:requested_at` for its manifest, from the export
  row. `signed_key_id` is the key that signed a hold's archive, else nil.
  """
  @spec write_archive(Workspace.t(), integer(), String.t(), keyword()) ::
          {:ok, result()}
          | {:error, :storage_unavailable | :signing_key_changed | :export_failed}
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

  defp hold_filter(opts) do
    %{legal_hold_id: nil, board_ids: nil, requested_by: nil, requested_at: nil}
    |> Map.merge(Map.new(opts))
    |> Map.take([:legal_hold_id, :board_ids, :requested_by, :requested_at])
    |> Map.put(:key_id, opts[:legal_hold_id] && HoldManifest.start_key_id())
  end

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
    {:storage, reason} ->
      {:error, error_code(reason)}

    {:signing, :key_changed} ->
      Logger.warning("workspace export #{export_id} failed: signing_key_changed")
      {:error, :signing_key_changed}
  after
    TmpDirGuard.release(scratch, @label)
  end

  defp archive_path(export_dir, workspace_id, export_id),
    do: Path.join([export_dir, Integer.to_string(workspace_id), "#{export_id}.zip"])

  defp build_archive(job, tmp_dir, final) do
    with :ok <- final |> Path.dirname() |> mkdir(),
         {:ok, %{names: names} = contents} <- write_contents(job, tmp_dir),
         {:ok, size} <- finish_archive(tmp_dir, final, entry_names(job, names)) do
      {:ok,
       %{path: final, byte_size: size, counts: contents.counts, signed_key_id: contents.key_id}}
    else
      {:error, reason} -> {:error, error_code(reason)}
    end
  end

  # The snapshot transaction first; the blobs are copied once it has ended,
  # and the manifest is written last, once the attachments left out are known.
  # The names returned are the blobs and any signature and README.
  defp write_contents(job, tmp_dir) do
    with {:ok, {counts, blobs, snapshot}} <- write_files(job, tmp_dir),
         {:ok, copied} <- AttachmentBlobs.copy(blobs, tmp_dir) do
      counts = drop_skipped(tmp_dir, counts, copied.skipped)
      {:ok, finish_contents(tmp_dir, job, snapshot, counts, copied)}
    end
  end

  defp finish_contents(tmp_dir, job, snapshot, counts, %{names: blob_names, skipped: skipped}) do
    snapshot = Map.merge(snapshot, %{counts: counts, skipped: skipped, blob_names: blob_names})
    {extra_names, key_id} = write_manifest(tmp_dir, job, snapshot)
    %{counts: counts, names: blob_names ++ extra_names, key_id: key_id}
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
  # blobs to copy once the transaction has ended, the snapshot's time and
  # the boards exported.
  defp write_snapshot({workspace, filter} = job, tmp_dir) do
    snapshot()
    exported_at = DateTime.utc_now()
    board_ids = board_ids(workspace.id, filter.board_ids)
    {counts, user_ids, blobs} = write_board_entities(tmp_dir, board_ids)
    counts = write_people_and_hold(tmp_dir, job, board_ids, {counts, user_ids})
    {counts, Enum.reverse(blobs), %{exported_at: exported_at, board_ids: board_ids}}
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

  defp write_manifest(tmp_dir, {workspace, %{legal_hold_id: nil}}, snapshot) do
    %{counts: counts, exported_at: exported_at, skipped: skipped} = snapshot
    manifest = Serializer.encode_manifest(workspace.name, counts, exported_at, skipped)
    write_file!(Path.join(tmp_dir, Serializer.file_name(:manifest)), manifest)
    {[], nil}
  end

  defp write_manifest(tmp_dir, {workspace, filter}, snapshot) do
    input = filter |> Map.merge(snapshot) |> Map.put(:workspace, workspace)
    HoldManifest.write!(tmp_dir, input)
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
    |> BoardQueries.board_query(board_id)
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
