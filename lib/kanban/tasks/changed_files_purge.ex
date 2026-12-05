defmodule Kanban.Tasks.ChangedFilesPurge do
  @moduledoc """
  The one-time cleanup of diffs stored before the clearing rules in
  `Kanban.Tasks.ChangedFilesRetention` existed (W2990).

  Those rules only stop new diffs from outliving a review, so a task that was
  completed, decided or never needed review before them can still hold one.
  `purge/1` clears `changed_files` on every task that holds a diff and is not
  awaiting review, that is every task outside
  `ChangedFilesRetention.servable_query/0`, so a task still waiting in Review
  keeps its diff. `mix kanban.purge_reviewed_diffs` and
  `Kanban.Release.purge_reviewed_diffs/1` run it.

  It clears in batches of ids, each its own short `UPDATE`, never one statement
  over the whole table, and re-checks the rule inside every `UPDATE`, so a task
  that enters Review while the purge runs keeps its diff. A second run finds
  nothing. It never selects, logs or returns diff content: only ids and counts.
  """

  import Ecto.Query

  alias Kanban.Repo
  alias Kanban.Tasks.ChangedFilesRetention
  alias Kanban.Tasks.Task

  @default_batch_size 500
  # Bounds one UPDATE, so no batch holds row locks for long, and keeps the
  # value inside Postgres's bigint LIMIT.
  @max_batch_size 10_000

  @typedoc "How many tasks matched before the run, and how many it cleared."
  @type result :: %{matched: non_neg_integer(), cleared: non_neg_integer()}

  @doc """
  Clears the diff of every task that holds one and is not awaiting review.

  Options:

    * `:dry_run` — `true` counts the matching tasks and writes nothing
      (default `false`);
    * `:batch_size` — how many tasks one `UPDATE` clears at most, an integer
      from 1 to #{@max_batch_size} (default #{@default_batch_size}).

  Any other option, a non-boolean `:dry_run` or a `:batch_size` outside that
  range raises `ArgumentError` before anything is read or written.

  Returns `{:ok, %{matched: n, cleared: m}}`: `matched` is the count before
  the run, and `cleared` is `0` on a dry run.
  """
  @spec purge(keyword()) :: {:ok, result()}
  def purge(opts \\ []) when is_list(opts) do
    opts = validate!(opts)
    matched = count()

    cleared =
      if opts[:dry_run],
        do: 0,
        else: clear_in_batches(0, opts[:batch_size], opts[:before_update], 0)

    {:ok, %{matched: matched, cleared: cleared}}
  end

  @doc "The largest `:batch_size` `purge/1` accepts."
  @spec max_batch_size() :: pos_integer()
  def max_batch_size, do: @max_batch_size

  @doc """
  How many tasks hold a diff and are not awaiting review: what `purge/1`
  would clear now.
  """
  @spec count() :: non_neg_integer()
  def count, do: Repo.aggregate(purge_query(), :count)

  @doc """
  The tasks `purge/1` clears: those whose `changed_files` is not empty and
  that are not in `ChangedFilesRetention.servable_query/0`. A `NULL`
  `changed_files` holds nothing and is left alone.
  """
  @spec purge_query() :: Ecto.Query.t()
  def purge_query do
    from(t in Task,
      as: :task,
      where: not is_nil(t.changed_files) and fragment("? <> '[]'::jsonb", t.changed_files),
      where:
        not exists(
          from(s in ChangedFilesRetention.servable_query(),
            where: s.id == parent_as(:task).id,
            select: 1
          )
        )
    )
  end

  # Keyset batches: ids after `last_id`, in order, so the loop always ends even
  # if a row could not be cleared. The UPDATE repeats the rule, so a task that
  # entered Review after its id was read is kept.
  defp clear_in_batches(last_id, batch_size, before_update, total) do
    ids =
      purge_query()
      |> where([t], t.id > ^last_id)
      |> order_by([t], asc: t.id)
      |> limit(^batch_size)
      |> select([t], t.id)
      |> Repo.all()

    case ids do
      [] ->
        total

      ids ->
        before_update.(ids)

        {cleared, _} =
          purge_query()
          |> where([t], t.id in ^ids)
          |> Repo.update_all(set: [changed_files: []])

        clear_in_batches(List.last(ids), batch_size, before_update, total + cleared)
    end
  end

  # `:before_update` is a test seam, called with each batch's ids just before
  # its UPDATE, so a test can move a task into Review mid-run.
  defp validate!(opts) do
    opts =
      Keyword.validate!(opts,
        dry_run: false,
        batch_size: @default_batch_size,
        before_update: fn _ids -> :ok end
      )

    unless is_boolean(opts[:dry_run]) do
      raise ArgumentError, ":dry_run must be true or false, got: #{inspect(opts[:dry_run])}"
    end

    unless is_integer(opts[:batch_size]) and opts[:batch_size] in 1..@max_batch_size do
      raise ArgumentError,
            ":batch_size must be an integer from 1 to #{@max_batch_size}, " <>
              "got: #{inspect(opts[:batch_size])}"
    end

    opts
  end
end
