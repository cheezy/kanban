defmodule Kanban.Imports.Rewrite.Freeze do
  @moduledoc """
  Builds and freezes the bundles of a written board's rewrites, after the
  board's transaction has committed (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  sections 4, 6A.5 and 16.3).

  `Kanban.Imports.Writer` creates each rewrite in `preparing`. As soon as the
  board is written `Kanban.Imports.Workers.ImportWorker` calls
  `after_write/3`, which, for every rewrite of the run on that board still in
  `preparing`:

    1. finds its group among the run's rows (`Kanban.Imports.Paths.split_rows/2`)
       by its `group_key`;
    2. decodes the group's staged items: the `rewrite` keys are the items
       to rewrite, and the `import` keys, the started and done work of a
       split epic (with the epic itself when it is imported), are context
       only. A file that a restricted comment on any issue of the run points
       at is marked `restricted?`
       (`Kanban.Imports.Staging.hidden_files/1`);
    3. when any file of the items to rewrite is to be copied from Jira
       (`Kanban.Imports.Rewrite.SourceFiles.plan/2`), enqueues
       `Kanban.Imports.Workers.RewriteFileWorker` and leaves the rewrite in
       `preparing`: that job copies the files and then calls `freeze/3`, so a
       bundle is never frozen before its files are settled;
    4. otherwise builds the bundle and freezes it at once with `freeze/3`,
       which moves the rewrite to `pending` with the bundle's exact bytes,
       hashed and stamped by `Kanban.Imports.Queries.transition_rewrite/3`.

  A job retried after its board committed (the writer answers
  `:already_written`) does the same for whatever its earlier attempt left in
  `preparing`. A rewrite whose group is gone from staging, or one of whose
  items cannot be decoded, stays `preparing` and is logged by its id and a
  fixed code, as is one whose copy could not be enqueued, which
  `Kanban.Imports.Rewrite.FileCopy.requeue_stranded/1` picks up later;
  nothing here raises for it or rolls the board back. One another attempt
  already moved is left as it is.

  Rebuild bundle (`Kanban.Imports.Rebuild`) returns a rewrite to `preparing`
  and always enqueues that job, which reads the group again (`load/2`) and
  freezes it with `freeze/3` whether or not it has a file to copy. The
  rewrite still holds its old bundle meanwhile, and `keep_bundle/1` returns
  it to that one when no new bundle can be built, so a rebuild never leaves
  it `preparing`.

  Every staged string is untrusted Jira text: none is logged.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Imports.Item
  alias Kanban.Imports.Item.Decoder
  alias Kanban.Imports.Paths
  alias Kanban.Imports.Queries
  alias Kanban.Imports.RestrictedOptIn
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Bundle
  alias Kanban.Imports.Rewrite.KeptDraft
  alias Kanban.Imports.Rewrite.SourceFiles
  alias Kanban.Imports.RewriteFile
  alias Kanban.Imports.Run
  alias Kanban.Imports.Staging
  alias Kanban.Imports.Workers.RewriteFileWorker
  alias Kanban.Repo

  require Logger

  @typedoc """
  How many rewrites were frozen, how many wait for their files to be copied,
  and how many stayed `preparing` for another reason.
  """
  @type counts :: %{
          frozen: non_neg_integer(),
          copying: non_neg_integer(),
          failed: non_neg_integer()
        }

  @typedoc """
  The issues of one rewrite: those it rewrites, and its context, with the
  `mapping_version` of the run they were split by, and whether the run lets
  the agent have its restricted issues
  (`Kanban.Imports.RestrictedOptIn.rewrite?/1`).
  """
  @type group :: %{
          rewrite: [Item.t()],
          context: [Item.t()],
          mapping_version: non_neg_integer(),
          restricted?: boolean()
        }

  @none %{frozen: 0, copying: 0, failed: 0}

  @doc """
  Freezes the rewrites of the board the import job for `container_key` of
  `run` wrote, or enqueues the copy of their files, given the writer's
  `result` (`Kanban.Imports.Writer.write_board/3`). Any result but a written
  board does nothing. Returns `:ok`.
  """
  @spec after_write(Run.t(), String.t(), term()) :: :ok
  def after_write(%Run{} = run, _container_key, {:ok, %{board: %{id: board_id}}}) do
    _counts = freeze_board(run, board_id)
    :ok
  end

  def after_write(%Run{} = run, container_key, {:ok, :already_written})
      when is_binary(container_key) do
    case Queries.run_board_id(run.id, container_key) do
      nil -> :ok
      board_id -> after_write(run, container_key, {:ok, %{board: %{id: board_id}}})
    end
  end

  def after_write(%Run{}, _container_key, _result), do: :ok

  @doc """
  Freezes every rewrite of `run` on the board `board_id` that is still in
  `preparing`, or enqueues the copy of its files; see the moduledoc. Reads
  the run's staging only when there is one. Returns the counts.
  """
  @spec freeze_board(Run.t(), integer()) :: counts()
  def freeze_board(%Run{id: run_id} = run, board_id) when is_integer(board_id) do
    from(r in Rewrite,
      where: r.run_id == ^run_id and r.board_id == ^board_id and r.status == :preparing,
      order_by: [asc: r.id]
    )
    |> Repo.all()
    |> freeze_all(run)
  end

  defp freeze_all([], _run), do: @none

  defp freeze_all(rewrites, run) do
    staged = Staging.plan_items(run)
    rows = rows(run, staged)
    data = Map.new(staged, &{&1.key, &1.data})
    hidden = Staging.hidden_files(run)

    Enum.reduce(rewrites, @none, &count(&1, prepare(&1, run, rows, data, hidden), &2))
  end

  defp count(rewrite, {:error, code}, counts) do
    log_failure(rewrite, code)
    Map.update!(counts, :failed, &(&1 + 1))
  end

  defp count(_rewrite, :moved, counts), do: counts
  defp count(_rewrite, outcome, counts), do: Map.update!(counts, outcome, &(&1 + 1))

  defp prepare(rewrite, run, rows, data, hidden) do
    with {:ok, row} <- fetch_row(rows, rewrite.group_key),
         {:ok, group} <- decode_group(run, row, data, hidden) do
      freeze_or_copy(rewrite, run, group)
    end
  end

  defp freeze_or_copy(rewrite, run, group) do
    case group |> sent_items() |> SourceFiles.plan(run) do
      %{copy: [], refused: reasons} ->
        with :ok <- freeze(rewrite, group, reasons), do: :frozen

      %{copy: [_ | _]} ->
        enqueue_copy(rewrite)
    end
  end

  defp enqueue_copy(rewrite) do
    case RewriteFileWorker.enqueue(rewrite) do
      {:ok, _job} -> :copying
      {:error, _reason} -> {:error, :copy_not_enqueued}
    end
  end

  @doc """
  The issues of `group` its bundle sends, the only ones whose files are copied
  (`Kanban.Imports.Rewrite.Bundle.sent_items/2`).
  """
  @spec sent_items(group()) :: [Item.t()]
  def sent_items(%{rewrite: items, restricted?: restricted?}),
    do: Bundle.sent_items(items, restricted?: restricted?)

  @doc """
  The issues of `rewrite`, read from the staging of its `run`: only its own
  group is loaded in full. `{:error, :group_missing}` when staging no longer
  has the group, `{:error, :undecodable}` when an item cannot be read back.
  """
  @spec load(Run.t(), Rewrite.t()) :: {:ok, group()} | {:error, :group_missing | :undecodable}
  def load(%Run{} = run, %Rewrite{group_key: group_key}) do
    with {:ok, row} <- run |> rows(Staging.split_items(run)) |> fetch_row(group_key) do
      data = Staging.items_data(run, row.rewrite ++ row.import)
      decode_group(run, row, data, Staging.hidden_files(run))
    end
  end

  @doc """
  Builds the bundle of `rewrite` from `group`, with the files the rewrite
  holds now, and moves it from `preparing` to `pending`. `reasons` says why
  each file that was to be copied was not, by its Jira attachment id.

  A rewrite whose bundle is built again may hold a draft: its coverage is
  worked out against the new bundle in the same update
  (`Kanban.Imports.Rewrite.KeptDraft`), and one that was `drafted` when
  Rebuild was pressed (`stale`) returns to `drafted` instead.

  The row and the held files are read and the rewrite is moved under its
  row's lock, which storing a file for it needs too, so the bundle lists
  every file the rewrite holds for it.

  Returns `:ok`, `:moved` when there was nothing left to freeze (another
  attempt froze it, or it is gone), or `{:error, code}`.
  """
  @spec freeze(Rewrite.t(), group(), %{optional(String.t()) => SourceFiles.reason()}) ::
          :ok | :moved | {:error, atom()}
  def freeze(%Rewrite{} = rewrite, group, reasons \\ %{}) do
    while_preparing(rewrite, fn locked ->
      sources = %{rewrite_id: locked.id, stored: stored(locked), reasons: reasons}
      opts = [restricted?: group.restricted?]
      %{bytes: bytes} = Bundle.build(group.rewrite, group.context, sources, opts)
      store_bundle(locked, bytes, group.mapping_version)
    end)
  end

  @doc """
  Returns `rewrite` from `preparing` to the bundle it held before Rebuild was
  pressed, byte for byte, with the mapping version that one was built with:
  for a job that cannot build a new one. It is `drafted` or `pending` again,
  as it was, with the draft and the person's marks.

  Returns `:ok`, `:moved` when it is no longer `preparing`, or
  `{:error, :no_bundle}` when it never had a bundle, and so stays as it is.
  """
  @spec keep_bundle(Rewrite.t()) :: :ok | :moved | {:error, atom()}
  def keep_bundle(%Rewrite{} = rewrite) do
    while_preparing(rewrite, fn
      %Rewrite{bundle_json: bytes, bundle_mapping_version: version} = locked
      when is_binary(bytes) ->
        store_bundle(locked, bytes, version)

      _never_frozen ->
        {:error, :no_bundle}
    end)
  end

  defp while_preparing(%Rewrite{id: id}, fun) do
    query = from(r in Rewrite, where: r.id == ^id, lock: "FOR NO KEY UPDATE")

    Repo.transact(fn ->
      case Repo.one(query) do
        %Rewrite{status: :preparing} = locked -> fun.(locked)
        _moved_or_gone -> {:error, :stale}
      end
    end)
    |> case do
      {:ok, _frozen} -> :ok
      {:error, :stale} -> :moved
      {:error, reason} -> {:error, reason}
    end
  end

  defp store_bundle(locked, bytes, mapping_version) do
    # The new bundle replaces the old one, so what that held out is kept apart.
    bundle = [
      bundle_json: bytes,
      mapping_version: mapping_version,
      held_out_keys: KeptDraft.ever_held_out(locked)
    ]

    Queries.transition_rewrite(
      locked,
      frozen_to(locked),
      bundle ++ KeptDraft.changes(locked, bytes)
    )
  end

  # Rebuild sets stale on a drafted rewrite only, which always has a draft.
  defp frozen_to(%Rewrite{stale: true, draft: %{}}), do: :drafted
  defp frozen_to(%Rewrite{}), do: :pending

  @doc "The files `rewrite` holds, by their Jira attachment id."
  @spec stored(Rewrite.t()) :: %{optional(String.t()) => RewriteFile.t()}
  def stored(%Rewrite{id: rewrite_id}) do
    from(f in RewriteFile, where: f.rewrite_id == ^rewrite_id)
    |> Repo.all()
    |> Map.new(&{&1.external_id, &1})
  end

  @doc """
  Logs why `rewrite` got no new bundle, by its ids and a fixed code, and what
  became of it: left `preparing`, or returned to the bundle it had.
  """
  @spec log_failure(Rewrite.t(), atom(), String.t()) :: :ok
  def log_failure(%Rewrite{} = rewrite, code, state \\ "left preparing")
      when is_atom(code) and is_binary(state) do
    Logger.warning("Jira import run #{rewrite.run_id}: rewrite #{rewrite.id} #{state}: #{code}")
  end

  defp rows(run, items), do: run |> Paths.split_rows(items) |> Map.new(&{&1.id, &1})

  defp fetch_row(rows, group_key) do
    case Map.fetch(rows, group_key) do
      {:ok, row} -> {:ok, row}
      :error -> {:error, :group_missing}
    end
  end

  defp decode_group(%Run{mapping_version: version} = run, row, data, hidden) do
    with {:ok, rewrite_items} <- decode(row.rewrite, data),
         {:ok, context_items} <- decode(row.import, data) do
      {:ok,
       %{
         rewrite: Enum.map(rewrite_items, &SourceFiles.hide(&1, hidden)),
         context: Enum.map(context_items, &SourceFiles.hide(&1, hidden)),
         mapping_version: version,
         restricted?: RestrictedOptIn.rewrite?(run)
       }}
    end
  end

  defp decode(keys, data) do
    Enum.reduce_while(keys, {:ok, []}, fn key, {:ok, items} ->
      case data |> Map.get(key) |> Decoder.decode() do
        {:ok, item} -> {:cont, {:ok, [item | items]}}
        :error -> {:halt, {:error, :undecodable}}
      end
    end)
  end
end
