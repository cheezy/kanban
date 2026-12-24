defmodule Kanban.Imports.Rewrite.TaskFiles do
  @moduledoc """
  Puts the source files of a signed-off rewrite on the tasks that cite them
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.7 and 16.4).

  `assign/3` runs inside the sign-off transaction
  (`Kanban.Imports.Rewrite.Writer`). It copies nothing: it writes down which
  tasks each file goes to (`pending_task_ids` on
  `Kanban.Imports.RewriteFile`), deletes the files that go to none, and
  enqueues the job that copies the rest, so the job exists exactly when the
  sign-off committed.

  `copy/2` is one attempt of that job
  (`Kanban.Imports.Workers.TaskFileWorker`), after the commit. It copies each
  file onto each task still pending
  (`Kanban.Attachments.copy_rewrite_file/2`), which checks the plan and the
  quota of the task's board then. Nothing is copied twice: a copy takes its
  task off the file in the same transaction. The last one deletes the file,
  so its blob is queued for removal (`Kanban.Attachments.BlobDeletion`).

  A copy that fails for a passing cause makes the attempt fail, after every
  other copy was tried, and the job is retried. A copy the plan or a limit
  refuses is not: retrying at once would not help. Its file stays held and
  pending, counted against the quota, and `requeue_stranded/1` tries it again
  every day. But when the attempt also made a copy or dropped a deleted task,
  that may have freed the room a refused copy needed, so the attempt tries
  those again until nothing more changes.

  File names and issue keys come from Jira: none is logged.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Attachments
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.RewriteFile
  alias Kanban.Imports.Run
  alias Kanban.Imports.Workers.TaskFileWorker
  alias Kanban.Repo

  require Logger

  # Failures another attempt may not meet again; every other one is a refusal.
  @transient [:storage_unavailable, :unreadable, :not_found]

  # A signed-off rewrite still holding files this long after is enqueued again.
  @stranded_after_s 3600

  @typedoc """
  What an attempt counted: the copies it made, those already made or whose
  task is gone (`skipped`), those a plan or limit refused, and those that
  failed for a passing cause.
  """
  @type counts :: %{
          copied: non_neg_integer(),
          skipped: non_neg_integer(),
          refused: non_neg_integer(),
          failed: non_neg_integer()
        }

  @doc """
  Inside the sign-off transaction, which has locked `rewrite`: gives each
  file in `files` (`t:Kanban.Imports.Rewrite.Writer.Plan.t/0`'s `files`, a
  file id to draft task indexes) the tasks `task_ids` wrote for those
  indexes, deletes every other file the rewrite holds, and enqueues the copy
  when a file is left.

  The file ids are the agent's: only those of this rewrite are used, so an id
  of another rewrite, or one too large for the column, changes nothing. The
  caller has locked the files' uploaders (`Kanban.Imports.AccountLocks`).
  """
  @spec assign(Rewrite.t(), %{integer() => [non_neg_integer()]}, %{
          non_neg_integer() => integer()
        }) :: :ok | {:error, term()}
  def assign(%Rewrite{id: rewrite_id} = rewrite, files, task_ids)
      when is_map(files) and is_map(task_ids) do
    pending = files |> Map.take(held_ids(rewrite_id)) |> pending(task_ids)

    Enum.each(pending, &set_pending/1)
    delete_unassigned(rewrite_id, Enum.map(pending, &elem(&1, 0)))
    enqueue(rewrite, pending)
  end

  defp held_ids(rewrite_id) do
    from(f in RewriteFile, where: f.rewrite_id == ^rewrite_id, order_by: f.id, select: f.id)
    |> Repo.all()
  end

  defp pending(files, task_ids) do
    for {file_id, indexes} <- files,
        ids = task_ids |> Map.take(indexes) |> Map.values() |> Enum.sort(),
        ids != [],
        do: {file_id, ids}
  end

  defp set_pending({file_id, task_ids}) do
    from(f in RewriteFile, where: f.id == ^file_id)
    |> Repo.update_all(set: [pending_task_ids: task_ids])
  end

  defp delete_unassigned(rewrite_id, assigned) do
    from(f in RewriteFile, where: f.rewrite_id == ^rewrite_id and f.id not in ^assigned)
    |> Repo.delete_all()
  end

  defp enqueue(_rewrite, []), do: :ok

  defp enqueue(rewrite, _pending) do
    with {:ok, _job} <- TaskFileWorker.enqueue(rewrite), do: :ok
  end

  @doc """
  One attempt at copying the files of the rewrite `rewrite_id` of the run
  `run_id`; see the moduledoc. Does nothing unless the rewrite is signed off
  in a run that was not undone.

  Returns `:ok`, or `{:error, :files_unavailable}` when a copy may work on
  another attempt. Each copy is broadcast on its task's board, as an upload
  is, so an open task shows it, and an attempt that took a file off a task's
  list broadcasts the run, so an open run page counts it.
  """
  @spec copy(integer(), integer()) :: :ok | {:error, :files_unavailable}
  def copy(run_id, rewrite_id) when is_integer(run_id) and is_integer(rewrite_id) do
    case signed_off(run_id, rewrite_id) do
      nil -> :ok
      %Rewrite{} = rewrite -> rewrite |> copy_files() |> settle(rewrite)
    end
  end

  # Only the columns used: a rewrite's bundle and draft can be large.
  defp signed_off(run_id, rewrite_id) do
    from(r in Rewrite,
      join: run in Run,
      on: run.id == r.run_id,
      where: r.id == ^rewrite_id and r.run_id == ^run_id and r.status == :signed_off,
      where: run.status in [:importing, :imported],
      select: struct(r, [:id, :run_id, :board_id])
    )
    |> Repo.one()
  end

  defp copy_files(%Rewrite{id: rewrite_id}) do
    delete_finished(rewrite_id)
    copy_passes(rewrite_id, %{copied: 0, skipped: 0, refused: 0, failed: 0})
  end

  # Each copy made or passed over takes a task off its file, so the passes
  # end. After a failure the job's own retry is the next pass.
  defp copy_passes(rewrite_id, before) do
    counts = copy_pass(rewrite_id, %{before | refused: 0})
    progress? = counts.copied + counts.skipped > before.copied + before.skipped

    if progress? and counts.refused > 0 and counts.failed == 0,
      do: copy_passes(rewrite_id, counts),
      else: counts
  end

  defp copy_pass(rewrite_id, counts) do
    rewrite_id
    |> held_ids()
    |> Stream.flat_map(&copy_file/1)
    |> Enum.reduce(counts, fn outcome, counts -> Map.update!(counts, outcome, &(&1 + 1)) end)
  end

  # Nothing is left to copy of a file with no pending task.
  defp delete_finished(rewrite_id) do
    from(f in RewriteFile, where: f.rewrite_id == ^rewrite_id and f.pending_task_ids == ^[])
    |> Repo.delete_all()
  end

  # Read again before each file: an attempt can take minutes.
  defp copy_file(id) do
    case Repo.get(RewriteFile, id) do
      nil -> []
      file -> file.pending_task_ids |> Enum.sort() |> Enum.map(&copy_onto(file, &1))
    end
  end

  defp copy_onto(file, task_id),
    do: file |> Attachments.copy_rewrite_file(task_id) |> outcome()

  defp outcome({:ok, _attachment}), do: :copied
  defp outcome({:error, reason}) when reason in [:already_copied, :task_deleted], do: :skipped
  defp outcome({:error, reason}) when reason in @transient, do: :failed
  defp outcome({:error, _refused}), do: :refused

  # The report on the run's page counts the files too.
  defp settle(counts, rewrite) do
    if counts.copied + counts.skipped > 0, do: Fetch.broadcast_by_id(rewrite.run_id)
    log(counts, rewrite)
    if counts.failed > 0, do: {:error, :files_unavailable}, else: :ok
  end

  defp log(%{refused: 0, failed: 0}, _rewrite), do: :ok

  defp log(counts, rewrite) do
    Logger.warning(
      "Jira import: rewrite #{rewrite.id}: #{counts.copied} files copied onto tasks, " <>
        "#{counts.refused} refused by the board's plan or a limit, #{counts.failed} to retry"
    )
  end

  @doc """
  The files of the signed-off rewrite `rewrite_id` that are not on all their
  tasks yet, by id, each with how many tasks still wait for it: the copy has
  not run, failed, or was refused by the board's plan or a limit. The
  filename is untrusted Jira text. Checks no rights: the caller has.
  """
  @spec waiting(integer()) :: [
          %{id: integer(), filename: String.t(), task_count: non_neg_integer()}
        ]
  def waiting(rewrite_id) when is_integer(rewrite_id) do
    from(f in RewriteFile,
      join: r in assoc(f, :rewrite),
      where: f.rewrite_id == ^rewrite_id and r.status == :signed_off,
      where: f.pending_task_ids != ^[],
      order_by: f.id,
      select: %{
        id: f.id,
        filename: f.filename,
        task_count: fragment("cardinality(?)", f.pending_task_ids)
      }
    )
    |> Repo.all()
  end

  @doc """
  Enqueues the copy again for every rewrite signed off more than an hour
  before `now` that still holds files: its job was lost or gave up, or a plan
  or limit refused a copy, which it may allow by now. A rewrite whose job
  still waits gets no second one. For the daily
  `Kanban.Imports.Workers.CleanupWorker`. Returns how many it enqueued.
  """
  @spec requeue_stranded(DateTime.t()) :: non_neg_integer()
  def requeue_stranded(%DateTime{} = now) do
    cutoff = DateTime.add(now, -@stranded_after_s)

    from(r in Rewrite,
      as: :rewrite,
      join: run in Run,
      on: run.id == r.run_id,
      where: r.status == :signed_off and r.signed_off_at <= ^cutoff,
      where: run.status in [:importing, :imported],
      where: exists(from(f in RewriteFile, where: f.rewrite_id == parent_as(:rewrite).id)),
      select: struct(r, [:id, :run_id])
    )
    |> Repo.all()
    |> Enum.count(&match?({:ok, %Oban.Job{conflict?: false}}, TaskFileWorker.enqueue(&1)))
  end
end
