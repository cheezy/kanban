defmodule Kanban.Imports.Staging do
  @moduledoc """
  Writes fetched issues into staging and empties it
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6.3 and 16.3).

  `upsert_page/2` writes one page of issues for a run in one transaction. It
  upserts on `(run_id, external_id)`, so a retried page replaces its rows and
  never duplicates them, and sets each row's `byte_size` to the length of its
  `data` encoded as JSON. In the same transaction it sums the run's
  `byte_size` and, when the total is over the staging limit, rolls the page
  back and returns `{:error, :staging_limit}`. A total exactly at the limit is
  accepted. The run's row is locked first, so two pages of one run are
  checked one after the other and cannot both pass on the same total.

  The limit is read from `config :kanban, Kanban.Imports, staging_limit_bytes:`
  every time it is asked for, so an operator can raise it; it defaults to
  500,000,000 bytes (500 MB).

  Nothing here authorizes: the caller has already been allowed to act on the
  run. The staged data is untrusted Jira text and is never logged.
  """

  import Ecto.Query

  alias Kanban.Imports.Run
  alias Kanban.Imports.StagedItem
  alias Kanban.Repo

  @default_limit_bytes 500_000_000

  # Rows per INSERT, well under PostgreSQL's 65,535 bind parameters at
  # eleven columns a row.
  @chunk_size 1_000

  @replaced_fields [
    :key,
    :issue_type,
    :status_category,
    :epic_key,
    :parent_key,
    :data,
    :byte_size,
    :updated_at
  ]

  @typedoc """
  One issue of a page. `external_id` (the Jira issue id) and `data` (the
  normalised issue) are required; the other keys are optional.
  """
  @type item :: %{
          required(:external_id) => String.t(),
          required(:data) => map(),
          optional(:key) => String.t() | nil,
          optional(:issue_type) => String.t() | nil,
          optional(:status_category) => String.t() | nil,
          optional(:epic_key) => String.t() | nil,
          optional(:parent_key) => String.t() | nil
        }

  @doc """
  Upserts one page of issues for `run` and checks the run's staged total
  against the limit, in one transaction.

  Returns `{:ok, staged_bytes}`, the run's total after the page, or
  `{:error, :staging_limit}` when the page would take the total over the
  limit, in which case nothing of the page is written. Returns
  `{:error, :not_found}` when the run no longer exists. An issue that appears
  twice in one page is written once, the later copy winning.
  """
  @spec upsert_page(Run.t(), [item()]) ::
          {:ok, non_neg_integer()} | {:error, :staging_limit | :not_found}
  def upsert_page(%Run{id: run_id}, items) when is_list(items) do
    rows = build_rows(run_id, items)
    limit = limit_bytes()

    Repo.transact(fn ->
      with :ok <- lock_run(run_id) do
        insert_rows(rows)
        check_limit(staged_bytes_for(run_id), limit)
      end
    end)
  end

  @doc "Deletes every staged item of `run`. Returns `{:ok, deleted_count}`."
  @spec purge(Run.t()) :: {:ok, non_neg_integer()}
  def purge(%Run{id: run_id}) do
    {count, _} = StagedItem |> where([s], s.run_id == ^run_id) |> Repo.delete_all()
    {:ok, count}
  end

  @doc "The sum of `byte_size` over `run`'s staged items, in bytes."
  @spec staged_bytes(Run.t()) :: non_neg_integer()
  def staged_bytes(%Run{id: run_id}), do: staged_bytes_for(run_id)

  @doc "The staging limit per run, in bytes."
  @spec limit_bytes() :: pos_integer()
  def limit_bytes do
    :kanban
    |> Application.get_env(Kanban.Imports, [])
    |> Keyword.get(:staging_limit_bytes, @default_limit_bytes)
  end

  @doc "The `byte_size` a staged item's `data` is counted as: its JSON length."
  @spec encoded_size(map()) :: non_neg_integer()
  def encoded_size(data) when is_map(data) do
    data |> Jason.encode_to_iodata!() |> IO.iodata_length()
  end

  defp build_rows(run_id, items) do
    now = DateTime.utc_now(:second)

    items
    |> Enum.map(&build_row(run_id, &1, now))
    |> Enum.reverse()
    |> Enum.uniq_by(& &1.external_id)
    |> Enum.reverse()
  end

  defp build_row(run_id, %{external_id: external_id, data: data} = item, now)
       when is_binary(external_id) and external_id != "" and is_map(data) do
    %{
      run_id: run_id,
      external_id: external_id,
      key: Map.get(item, :key),
      issue_type: Map.get(item, :issue_type),
      status_category: Map.get(item, :status_category),
      epic_key: Map.get(item, :epic_key),
      parent_key: Map.get(item, :parent_key),
      data: data,
      byte_size: encoded_size(data),
      inserted_at: now,
      updated_at: now
    }
  end

  defp lock_run(run_id) do
    query = from(r in Run, where: r.id == ^run_id, select: r.id, lock: "FOR UPDATE")

    case Repo.one(query) do
      nil -> {:error, :not_found}
      _id -> :ok
    end
  end

  defp insert_rows(rows) do
    rows
    |> Enum.chunk_every(@chunk_size)
    |> Enum.each(fn chunk ->
      Repo.insert_all(StagedItem, chunk,
        on_conflict: {:replace, @replaced_fields},
        conflict_target: [:run_id, :external_id]
      )
    end)
  end

  defp staged_bytes_for(run_id) do
    StagedItem
    |> where([s], s.run_id == ^run_id)
    |> select([s], coalesce(sum(s.byte_size), 0))
    |> Repo.one()
  end

  defp check_limit(total, limit) when total > limit, do: {:error, :staging_limit}
  defp check_limit(total, _limit), do: {:ok, total}
end
