defmodule Kanban.Forecasts.Worker do
  @moduledoc """
  Recomputes one stored forecast, a delivery target's or a program's, through
  `Kanban.Forecasts.recompute_target/2` or `Kanban.Forecasts.recompute_program/2`,
  so a view reads a fresh row instead of simulating on every request.

  A job's args are only `%{"kind" => "target" | "program", "id" => integer}`.
  `perform/1` matches the two kind strings explicitly and cancels anything
  else, never turning job args into atoms.

  Jobs are enqueued two ways:

    * `enqueue_for_completed_task/1`, after a completion or a move into or out
      of Done, for the task's own target and that target's program only. Each
      job is scheduled 60 seconds out and is unique on `[:kind, :id]` for
      60 seconds over `:available` and `:scheduled`, so a burst of completions
      on one target collapses into one job per target and one per program.
      `:executing` is deliberately left out: a completion arriving while the
      subject's recompute runs schedules a fresh job, so its change is never
      dropped. The insert waits for the commit when it is called inside
      `Kanban.Telemetry.AfterCommit.after_commit/1`, and a failed insert is
      logged and never fails the completion.
    * `enqueue_all_active/0`, from the hourly
      `Kanban.Notifications.TargetStatusWorker`, for every active target and
      program, as the freshness backstop: board throughput only changes at
      the nightly rollup, which this sweep picks up. It also enqueues every
      archived target or program that still has a stored row, whose
      recompute deletes it. It inserts with
      `Oban.insert_all/1` in chunks of 500, which skips the unique check on the
      Basic engine, so it first leaves out subjects that already have an
      available or scheduled job that `perform/1` would run; a job with a
      malformed id neither counts nor stops the sweep. A completion racing the sweep can still add
      one extra job, which is harmless: a recompute is an idempotent upsert.

  When debounce and freshness conflict, the debounce wins; the hourly sweep
  keeps every forecast at most about an hour stale.

  A recompute that cannot store its row (the subject vanished between the
  read and the upsert) is cancelled rather than retried: the next recompute
  finds the subject missing and deletes the row. Only a raised exception, a
  transient database failure, uses the remaining attempts.
  """

  use Oban.Worker,
    queue: :forecasts,
    max_attempts: 3,
    unique: [period: 60, keys: [:kind, :id], states: [:available, :scheduled]]

  import Ecto.Query, warn: false

  alias Kanban.Forecasts
  alias Kanban.Repo
  alias Kanban.Tasks.Task
  alias Kanban.Telemetry.AfterCommit

  require Logger

  @debounce_seconds 60
  @chunk_size 500
  @kinds %{target: "target", program: "program"}

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"kind" => "target", "id" => id}}) when is_integer(id),
    do: id |> Forecasts.recompute_target(DateTime.utc_now()) |> result()

  def perform(%Oban.Job{args: %{"kind" => "program", "id" => id}}) when is_integer(id),
    do: id |> Forecasts.recompute_program(DateTime.utc_now()) |> result()

  def perform(%Oban.Job{}), do: {:cancel, :invalid_args}

  defp result({:ok, _forecast}), do: :ok
  defp result(:ok), do: :ok
  defp result({:error, %Ecto.Changeset{}}), do: {:cancel, :upsert_refused}

  @doc """
  Schedules a recompute of the target and program `task` changes, as listed by
  `Kanban.Forecasts.subjects_for_task/1`, #{@debounce_seconds} seconds out.
  Inside `Kanban.Telemetry.AfterCommit.after_commit/1` it waits for the
  commit, and a rolled-back change enqueues nothing. Never raises: a failure
  is logged. Returns `:ok`.
  """
  @spec enqueue_for_completed_task(Task.t()) :: :ok
  def enqueue_for_completed_task(%Task{} = task) do
    AfterCommit.defer(fn -> safely(task.id, fn -> enqueue_subjects(task) end) end)
  end

  defp enqueue_subjects(task) do
    task
    |> Forecasts.subjects_for_task()
    |> Enum.each(&insert_debounced/1)
  end

  defp insert_debounced({kind, id}) do
    case @kinds |> Map.fetch!(kind) |> job(id, schedule_in: @debounce_seconds) |> Oban.insert() do
      {:ok, _job} -> :ok
      {:error, reason} -> Logger.warning("forecast enqueue failed: #{inspect(reason)}")
    end
  end

  defp safely(task_id, fun) do
    fun.()
  rescue
    exception ->
      Logger.warning(
        "forecast enqueue failed for task #{task_id}: #{inspect(exception.__struct__)}"
      )
  end

  @doc """
  Enqueues a recompute, available now, for every active target and program,
  and every archived one that still has a stored row, that has no available
  or scheduled one yet, in chunks of #{@chunk_size}. Returns how many jobs
  were inserted.
  """
  @spec enqueue_all_active() :: non_neg_integer()
  def enqueue_all_active do
    @kinds
    |> Enum.map(fn {kind, name} -> enqueue_kind(kind, name) end)
    |> Enum.sum()
  end

  defp enqueue_kind(kind, name) do
    pending = pending_ids(name)

    kind
    |> Forecasts.list_sweep_ids()
    |> Enum.reject(&MapSet.member?(pending, &1))
    |> Enum.chunk_every(@chunk_size)
    |> Enum.map(fn chunk -> chunk |> Enum.map(&job(name, &1, [])) |> Oban.insert_all() end)
    |> Enum.map(&length/1)
    |> Enum.sum()
  end

  # The subject ids of this kind that already have a job waiting to run. Only
  # a job perform/1 would run counts: its id must be a JSON integer, the same
  # shape the is_integer/1 guard accepts, so a job it would cancel never hides
  # a subject from the sweep. The digit check also keeps a malformed id from
  # reaching the bigint cast, which would raise and stop the whole sweep.
  defp pending_ids(name) do
    worker = inspect(__MODULE__)

    from(j in Oban.Job,
      where: j.worker == ^worker and j.state in ["available", "scheduled"],
      where: fragment("?->>'kind'", j.args) == ^name,
      where: fragment("jsonb_typeof(?->'id') = 'number'", j.args),
      where: fragment("(?->>'id') ~ '^[0-9]{1,18}$'", j.args),
      select: fragment("(?->>'id')::bigint", j.args)
    )
    |> Repo.all()
    |> MapSet.new()
  end

  defp job(name, id, opts), do: new(%{"kind" => name, "id" => id}, opts)
end
