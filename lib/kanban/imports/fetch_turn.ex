defmodule Kanban.Imports.FetchTurn do
  @moduledoc """
  One running fetch per workspace
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 16.3), so several nodes
  never fetch the issues of one workspace's imports at once. Fetches of other
  workspaces, and the jobs that copy an import's files, do not ask for the
  turn, even when they read the same Jira site.

  Each `Kanban.Imports.Workers.FetchWorker` job asks `take/2` for the
  workspace's turn before its first request. The queue's own limit counts the
  jobs of one node, and Oban's open-source engine cannot limit them per
  workspace, so the turn is decided here: in one short transaction, under an
  advisory lock on the workspace, the job looks for another fetch of the
  workspace that holds the turn or has waited for it longer. When there is
  none it marks its own job as the holder; when there is one it counts the wait
  on its job and is told to come back in `wait_seconds/0`.

  Runs get the turn in the order they began to wait, so a run that starts later
  does not overtake a waiting one, unless both ask in the same moment. A job
  that comes back from a `429` or an error has given its turn up, and waits
  behind the runs that queued meanwhile.

  A job holds the turn only while Oban lists it as `executing`, so nothing has
  to give the turn back: a job that ends, waits out a `429`, retries after an
  error or crashes, or is cancelled, has left that state. A job whose node was
  killed keeps it until Oban's Lifeline finds it, so the mark counts no longer
  than a job may run (`Kanban.Imports.Workers.FetchWorker.timeout/1`), plus a
  minute for clocks that differ.

  A run that waits has `"queued"` as its progress's `phase`, which the run page
  shows (`queued?/1`), and `"issues"` again once it has the turn. Both changes
  are broadcast.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Run
  alias Kanban.Imports.Workers.FetchWorker
  alias Kanban.Repo

  @wait_seconds 30
  @clock_slack_ms to_timeout(minute: 1)

  # Keys of the job's meta. The mark of the last attempt that held the turn may
  # still be there when the job runs again; a job that must wait removes it.
  # `@queued_at` is the database's time when the job began to wait, there only
  # until it gets the turn.
  @holds "holds_fetch_turn"
  @waits "fetch_turn_waits"
  @queued_at "fetch_queued_at"

  @doc "The seconds a job waits before it asks for the turn again."
  @spec wait_seconds() :: pos_integer()
  def wait_seconds, do: @wait_seconds

  @doc "Whether `run` is fetching but waits for another fetch of its workspace."
  @spec queued?(%{status: atom(), progress: map() | nil}) :: boolean()
  def queued?(%{status: :fetching, progress: %{"phase" => "queued"}}), do: true
  def queued?(_run), do: false

  @doc """
  Takes the turn of `run`'s workspace for `job`: see the moduledoc. Returns
  `{:ok, run}` with the run as it is now when the job may fetch, or `:queued`
  when another fetch holds the turn or comes before it.
  """
  @spec take(Run.t(), Oban.Job.t()) :: {:ok, Run.t()} | :queued
  def take(%Run{} = run, %Oban.Job{} = job) do
    {:ok, {answer, current}} =
      Repo.transact(fn ->
        lock(run.workspace_id)
        {:ok, if(free?(run, job), do: hold(run, job), else: wait(run, job))}
      end)

    if current.progress != run.progress, do: Fetch.broadcast(current)
    if answer == :hold, do: {:ok, current}, else: :queued
  end

  @doc """
  How often `job` was snoozed for another reason than waiting for its turn:
  Oban counts every snooze in one number, and a long wait must not use up the
  ones a `429` may cost.
  """
  @spec other_snoozes(Oban.Job.t()) :: non_neg_integer()
  def other_snoozes(%Oban.Job{meta: meta}),
    do: max(Map.get(meta, "snoozed", 0) - Map.get(meta, @waits, 0), 0)

  defp lock(workspace_id) do
    key = "import_fetch:#{workspace_id}"
    Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [key])
  end

  defp free?(run, job), do: not held?(run, job) and first_in_line?(run, job)

  defp held?(run, %Oban.Job{id: id} = job) do
    longest = FetchWorker.timeout(job) + @clock_slack_ms
    since = DateTime.add(DateTime.utc_now(), -longest, :millisecond)

    from(j in fetch_jobs(run),
      where:
        j.state == "executing" and j.id != ^id and j.attempted_at > ^since and
          fragment("jsonb_exists(?, ?)", j.meta, @holds)
    )
    |> Repo.exists?()
  end

  # Only a job Oban will run again keeps its place, so a cancelled or discarded
  # one holds nobody up. A retryable one may wait long for its next attempt; it
  # is passed meanwhile and finds its place again.
  defp first_in_line?(run, %Oban.Job{id: id}) do
    from(j in fetch_jobs(run),
      where:
        fragment("jsonb_exists(?, ?)", j.meta, @queued_at) and
          (j.id == ^id or j.state in ["available", "scheduled"]),
      order_by: [asc: fragment("(?->>?)::numeric", j.meta, @queued_at), asc: j.id],
      limit: 1,
      select: j.id
    )
    |> Repo.one()
    |> then(&(&1 in [nil, id]))
  end

  defp fetch_jobs(%Run{workspace_id: workspace_id}) do
    from(j in Oban.Job,
      join: r in Run,
      on: fragment("(?->>'run_id')::bigint", j.args) == r.id,
      where: j.worker == ^Oban.Worker.to_string(FetchWorker) and r.workspace_id == ^workspace_id
    )
  end

  defp hold(run, job) do
    from(j in Oban.Job,
      where: j.id == ^job.id,
      update: [
        set: [
          meta:
            fragment(
              "(? - ?::text) || jsonb_build_object(?::text, true)",
              j.meta,
              @queued_at,
              @holds
            )
        ]
      ]
    )
    |> Repo.update_all([])

    {:hold, if(queued?(run), do: put_phase(run, "issues"), else: run)}
  end

  defp wait(run, job) do
    from(j in Oban.Job,
      where: j.id == ^job.id,
      update: [
        set: [
          meta:
            fragment(
              """
              (? - ?::text) || jsonb_build_object(
                ?::text, coalesce((?->>?)::int, 0) + 1,
                ?::text, coalesce(?->?, to_jsonb(extract(epoch from clock_timestamp()))))
              """,
              j.meta,
              @holds,
              @waits,
              j.meta,
              @waits,
              @queued_at,
              j.meta,
              @queued_at
            )
        ]
      ]
    )
    |> Repo.update_all([])

    {:wait, if(queued?(run), do: run, else: put_phase(run, "queued"))}
  end

  # A run cancelled meanwhile is left as it is; the job finds out at its next
  # check or page.
  defp put_phase(%Run{id: id} = run, phase) do
    progress = Map.put(run.progress, "phase", phase)

    from(r in Run, where: r.id == ^id and r.status == :fetching, select: r)
    |> Repo.update_all(set: [progress: progress, updated_at: DateTime.utc_now(:second)])
    |> case do
      {1, [current]} -> current
      {0, _rows} -> run
    end
  end
end
