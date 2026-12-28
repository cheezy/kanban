defmodule Kanban.Imports.Archive.Builder do
  @moduledoc """
  Writes a run's staged issues to a gzip file of JSON lines, for
  `Kanban.Imports.Archive`: one issue per line
  (`Kanban.Imports.Archive.Line`), in the order they were staged.

  The issues are streamed from the database and written one at a time, so a
  run at the staging limit (500 MB) is never in memory. The read holds a
  database connection, but no lock, for as long as it takes to write the
  file; it is over before the file is uploaded.

  The file is in a scratch directory of its own under
  `Kanban.Workspaces.Export.export_dir/0`, made and removed as a workspace
  export's is: `Kanban.TmpDirGuard` removes it when the job returns, raises
  or is killed, and `Kanban.Workspaces.Export.CleanupWorker` sweeps the one a
  killed VM leaves. It needs up to about as much free space as the run staged.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Imports.Archive.Line
  alias Kanban.Imports.Run
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.Staging
  alias Kanban.Repo
  alias Kanban.TmpDirGuard
  alias Kanban.Workspaces.Export
  alias Kanban.Workspaces.Export.Writer

  require Logger

  @label "jira data archive"
  @file_name "archive"
  @chunk_bytes 65_536
  # An issue can be megabytes, so few are read at a time.
  @rows_per_read 20

  @typedoc """
  The written file. `staged_version` names the state of staging it was built
  from, for `unchanged?/2`.
  """
  @type built :: %{
          path: String.t(),
          byte_size: pos_integer(),
          sha256: String.t(),
          item_count: non_neg_integer(),
          staged_version: staged_version()
        }

  @typep staged_version :: {non_neg_integer(), String.t()}

  @doc """
  Writes the archive of `run` and returns what `fun` returns for it. The file
  is gone once this returns. `{:error, :archive_unavailable}` when it could
  not be written: `fun` is not called.
  """
  @spec with_file(Run.t(), (built() -> result)) :: result | {:error, :archive_unavailable}
        when result: term()
  def with_file(%Run{} = run, fun) when is_function(fun, 1) do
    case checkout() do
      {:ok, scratch} ->
        try do
          run |> write(Path.join(scratch.path, @file_name)) |> hand_over(run, fun)
        after
          TmpDirGuard.release(scratch, @label)
        end

      {:error, reason} ->
        refuse(run, reason)
    end
  end

  @doc """
  Whether `run`'s staging still holds what `built` was written from, and has
  not been written to since the build began. Called in the transaction that
  holds the run's row, when no page can be staged.
  """
  @spec unchanged?(Run.t(), built()) :: boolean()
  def unchanged?(%Run{} = run, %{staged_version: version}), do: staged_version(run) == version

  # `xmin` is the transaction that wrote a row's current version, so staging
  # an issue again shows here whatever its new text is, and no text is read.
  # The table is named without its schema, which has no such field.
  defp staged_version(%Run{id: run_id}) do
    from(s in StagedItem.__schema__(:source),
      where: s.run_id == ^run_id,
      select: {count(s.id), fragment("coalesce(sum(?::text::bigint), 0)::text", s.xmin)}
    )
    |> Repo.one!()
  end

  defp checkout do
    dir = Export.export_dir()

    with :ok <- File.mkdir_p(dir) do
      # Owner-only, as the workspace export keeps it; best effort, since an
      # operator's own directory may not let the app change it.
      _ = File.chmod(dir, 0o700)
      TmpDirGuard.checkout(fn -> Writer.create_tmp_dir(dir) end, @label)
    end
  end

  defp hand_over({:ok, built}, _run, fun), do: fun.(built)
  defp hand_over({:error, reason}, run, _fun), do: refuse(run, reason)

  # A full disk can show only at close, when the last of the gzip is written.
  defp write(run, path) do
    with {:ok, file} <- File.open(path, [:write, :exclusive, :raw, :binary, :compressed]) do
      written = write_items(run, file)
      closed = File.close(file)

      with {:ok, source} <- written, :ok <- closed, do: describe(path, source)
    end
  end

  # The version is read first: the hidden files and the issues are two reads,
  # and a page staged between them must count as a change.
  defp write_items(run, file) do
    version = staged_version(run)
    hidden = Staging.hidden_files(run)

    query =
      from(s in StagedItem,
        where: s.run_id == ^run.id,
        order_by: s.id,
        select: {s.external_id, s.data}
      )

    written =
      Repo.transact(
        fn ->
          query
          |> Repo.stream(max_rows: @rows_per_read)
          |> Enum.reduce_while({:ok, 0}, &write_item(file, &1, hidden, &2))
        end,
        timeout: to_timeout(minute: 10)
      )

    with {:ok, count} <- written, do: {:ok, %{item_count: count, staged_version: version}}
  end

  # JSON escapes a line break in a text, so an issue is always one line.
  defp write_item(file, {external_id, data}, hidden, {:ok, count}) do
    line = external_id |> Line.build(data, hidden) |> Jason.encode_to_iodata!()

    case :file.write(file, [line, ?\n]) do
      :ok -> {:cont, {:ok, count + 1}}
      {:error, _reason} = error -> {:halt, error}
    end
  end

  defp describe(path, source) do
    with {:ok, %File.Stat{size: size}} <- File.stat(path) do
      {:ok, Map.merge(source, %{path: path, byte_size: size, sha256: sha256(path)})}
    end
  end

  defp sha256(path) do
    path
    |> File.stream!(@chunk_bytes)
    |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
    |> :crypto.hash_final()
    |> Base.encode16(case: :lower)
  end

  # The reason is a posix code or a fixed atom, never a path.
  defp refuse(run, reason) do
    Logger.warning("Jira data archive of run #{run.id} not written: #{inspect(reason)}")
    {:error, :archive_unavailable}
  end
end
