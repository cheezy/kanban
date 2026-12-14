defmodule Kanban.Imports.Rewrite.Freeze do
  @moduledoc """
  Builds and freezes the bundles of a written board's rewrites, after the
  board's transaction has committed (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  sections 4, 6A.5 and 16.3).

  `Kanban.Imports.Writer` creates each rewrite in `preparing`. The MVP copies
  no source files, so as soon as the board is written
  `Kanban.Imports.Workers.ImportWorker` calls `after_write/3`, which, for
  every rewrite of the run on that board still in `preparing`:

    1. finds its group among the run's rows (`Kanban.Imports.Paths.split_rows/2`)
       by its `group_key`;
    2. decodes the group's staged items: the `rewrite` keys are the items
       to rewrite, and the `import` keys, the started and done work of a
       split epic (with the epic itself when it is imported), are context
       only;
    3. builds the bundle (`Kanban.Imports.Rewrite.Bundle.build/2`), which
       leaves out restricted issues and holds out credential-shaped ones;
    4. moves the rewrite to `pending` with the bundle's exact bytes, which
       `Kanban.Imports.Queries.transition_rewrite/3` hashes and stamps.

  A job retried after its board committed (the writer answers
  `:already_written`) freezes whatever its earlier attempt left in
  `preparing`. A rewrite whose group is gone from staging, or one of whose
  items cannot be decoded, stays `preparing` and is logged by its id and a
  fixed code; nothing here raises for it or rolls the board back. One
  another attempt already moved is left as it is.

  Every staged string is untrusted Jira text: none is logged.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Imports.Item.Decoder
  alias Kanban.Imports.Paths
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Bundle
  alias Kanban.Imports.Run
  alias Kanban.Imports.Staging
  alias Kanban.Repo

  require Logger

  @typedoc "How many rewrites were frozen, and how many stayed `preparing`."
  @type counts :: %{frozen: non_neg_integer(), failed: non_neg_integer()}

  @doc """
  Freezes the rewrites of the board the import job for `container_key` of
  `run` wrote, given the writer's `result`
  (`Kanban.Imports.Writer.write_board/3`). Any result but a written board
  freezes nothing. Returns `:ok`.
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
  `preparing`; see the moduledoc. Reads the run's staging only when there
  is one to freeze. Returns the counts.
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

  defp freeze_all([], _run), do: %{frozen: 0, failed: 0}

  defp freeze_all(rewrites, run) do
    staged = Staging.plan_items(run)
    rows = run |> Paths.split_rows(staged) |> Map.new(&{&1.id, &1})
    data = Map.new(staged, &{&1.key, &1.data})

    Enum.reduce(rewrites, %{frozen: 0, failed: 0}, &count(&1, freeze(&1, rows, data), &2))
  end

  defp count(_rewrite, :ok, counts), do: Map.update!(counts, :frozen, &(&1 + 1))
  defp count(rewrite, {:error, code}, counts), do: log_failure(rewrite, code, counts)

  defp freeze(rewrite, rows, data) do
    with {:ok, row} <- fetch_row(rows, rewrite.group_key),
         {:ok, rewrite_items} <- decode(row.rewrite, data),
         {:ok, context_items} <- decode(row.import, data) do
      store(rewrite, Bundle.build(rewrite_items, context_items))
    end
  end

  defp store(rewrite, %{bytes: bytes}) do
    case Queries.transition_rewrite(rewrite, :pending, bundle_json: bytes) do
      {:ok, _pending} -> :ok
      # Another attempt froze it, or it was left in Jira meanwhile.
      {:error, :stale} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp fetch_row(rows, group_key) do
    case Map.fetch(rows, group_key) do
      {:ok, row} -> {:ok, row}
      :error -> {:error, :group_missing}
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

  defp log_failure(rewrite, code, counts) do
    Logger.warning(
      "Jira import run #{rewrite.run_id}: rewrite #{rewrite.id} left preparing: #{code}"
    )

    Map.update!(counts, :failed, &(&1 + 1))
  end
end
