defmodule Kanban.Imports.FetchTurnTest do
  use Kanban.DataCase, async: true

  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Imports.Fetch
  alias Kanban.Imports.FetchTurn
  alias Kanban.Imports.Run
  alias Kanban.Imports.Workers.FetchWorker
  alias Kanban.Repo

  setup do
    workspace = org_workspace_fixture(organization_fixture(), name: "Platform")
    %{workspace: workspace, run: fetching(workspace), other: fetching(workspace)}
  end

  defp fetching(workspace), do: run_fixture(workspace, %{status: :fetching})

  # A job of `run` as Oban leaves it once it has started it.
  defp started(run, attrs \\ []) do
    defaults = [state: "executing", attempt: 1, attempted_at: DateTime.utc_now()]

    %{run_id: run.id}
    |> FetchWorker.new()
    |> Ecto.Changeset.change(Keyword.merge(defaults, attrs))
    |> Repo.insert!()
  end

  # A job of `run` that asked for the turn, was queued, and is now in `state`.
  defp waiting(run, state \\ "scheduled") do
    job = started(run)
    assert FetchTurn.take(run, job) == :queued
    snooze(job, state)
  end

  defp snooze(job, state \\ "scheduled"),
    do: job |> Repo.reload!() |> Ecto.Changeset.change(state: state) |> Repo.update!()

  defp run_again(job) do
    job
    |> Repo.reload!()
    |> Ecto.Changeset.change(state: "executing", attempted_at: DateTime.utc_now())
    |> Repo.update!()
  end

  defp minutes_ago(minutes), do: DateTime.add(DateTime.utc_now(), -minutes, :minute)

  describe "take/2" do
    test "gives the turn to one job of the workspace and queues the next", ctx do
      job = started(ctx.run)
      next = started(ctx.other)

      assert {:ok, %Run{} = run} = FetchTurn.take(ctx.run, job)
      assert run.progress == ctx.run.progress
      assert FetchTurn.take(ctx.other, next) == :queued

      assert Repo.reload!(job).meta == %{"holds_fetch_turn" => true}

      assert %{"fetch_turn_waits" => 1, "fetch_queued_at" => _time} =
               meta = Repo.reload!(next).meta

      assert map_size(meta) == 2
    end

    test "counts each wait and keeps the job's other meta", ctx do
      {:ok, _run} = FetchTurn.take(ctx.run, started(ctx.run))
      next = started(ctx.other, meta: %{"snoozed" => 3})

      assert FetchTurn.take(ctx.other, next) == :queued
      queued_at = Repo.reload!(next).meta["fetch_queued_at"]
      assert ctx.other |> Repo.reload!() |> FetchTurn.take(next) == :queued

      # The time it began to wait is its place in the line, so it stays.
      assert Repo.reload!(next).meta ==
               %{"snoozed" => 3, "fetch_turn_waits" => 2, "fetch_queued_at" => queued_at}
    end

    test "runs that wait get the turn in the order they began to wait", ctx do
      holder = started(ctx.run)
      {:ok, _run} = FetchTurn.take(ctx.run, holder)

      # The later job row waits first, so the order is not that of the rows.
      late = fetching(ctx.workspace)
      later = started(late)
      first = waiting(ctx.other)
      assert FetchTurn.take(late, later) == :queued
      snooze(later)

      # The turn is free, but a run that comes now, or the holder coming back
      # from a 429, stays behind the two that wait.
      snooze(holder)
      new = fetching(ctx.workspace)
      assert FetchTurn.take(new, started(new)) == :queued
      assert FetchTurn.take(ctx.run, run_again(holder)) == :queued
      assert FetchTurn.take(late, run_again(later)) == :queued
      snooze(later)

      assert {:ok, _run} = FetchTurn.take(ctx.other, run_again(first))
      refute Map.has_key?(Repo.reload!(first).meta, "fetch_queued_at")

      first |> Ecto.Changeset.change(state: "completed") |> Repo.update!()
      assert {:ok, _run} = FetchTurn.take(late, run_again(later))
    end

    for state <- ~w(retryable completed discarded cancelled) do
      test "a waiting job that is #{state} holds nobody up", ctx do
        {:ok, _run} = FetchTurn.take(ctx.run, holder = started(ctx.run))
        waiting(ctx.other, unquote(state))
        holder |> Ecto.Changeset.change(state: "completed") |> Repo.update!()

        new = fetching(ctx.workspace)
        assert {:ok, _run} = FetchTurn.take(new, started(new))
      end
    end

    test "a waiting job Oban has made available again keeps its place", ctx do
      {:ok, _run} = FetchTurn.take(ctx.run, holder = started(ctx.run))
      waiting(ctx.other, "available")
      holder |> Ecto.Changeset.change(state: "completed") |> Repo.update!()

      new = fetching(ctx.workspace)
      assert FetchTurn.take(new, started(new)) == :queued
    end

    test "a job that holds the turn may ask again", ctx do
      job = started(ctx.run)

      assert {:ok, _run} = FetchTurn.take(ctx.run, job)
      assert {:ok, _run} = FetchTurn.take(ctx.run, job)
    end

    test "a job that has started but not asked yet does not hold the turn", ctx do
      started(ctx.other)

      assert {:ok, _run} = FetchTurn.take(ctx.run, started(ctx.run))
    end

    test "two jobs that held the turn in an earlier attempt never both wait", ctx do
      mark = %{"holds_fetch_turn" => true}
      job = started(ctx.run, meta: mark)
      next = started(ctx.other, meta: mark)

      assert FetchTurn.take(ctx.run, job) == :queued
      assert {:ok, _run} = FetchTurn.take(ctx.other, next)
    end

    for state <- ~w(available scheduled retryable completed discarded cancelled) do
      test "a job that is #{state} does not hold the turn", ctx do
        started(ctx.other, state: unquote(state), meta: %{"holds_fetch_turn" => true})

        assert {:ok, _run} = FetchTurn.take(ctx.run, started(ctx.run))
      end
    end

    test "a job of a killed node holds the turn no longer than a job may run", ctx do
      mark = %{"holds_fetch_turn" => true}
      killed = started(ctx.other, meta: mark, attempted_at: minutes_ago(29))

      assert FetchTurn.take(ctx.run, started(ctx.run)) == :queued

      killed |> Ecto.Changeset.change(attempted_at: minutes_ago(32)) |> Repo.update!()

      assert {:ok, _run} = FetchTurn.take(ctx.run, started(ctx.run))
    end

    test "a fetch of another workspace does not count", ctx do
      workspace = org_workspace_fixture(organization_fixture())
      elsewhere = fetching(workspace)
      {:ok, _run} = FetchTurn.take(elsewhere, started(elsewhere))
      waiting(fetching(workspace))

      assert {:ok, _run} = FetchTurn.take(ctx.run, started(ctx.run))
    end

    test "marks the run queued while it waits and fetching again after, keeping its counts",
         ctx do
      progress = %{"phase" => "issues", "done" => 4, "total" => 12, "pages" => 1}
      waiting = ctx.run |> Ecto.Changeset.change(progress: progress) |> Repo.update!()
      holder = started(ctx.other)
      {:ok, _run} = FetchTurn.take(ctx.other, holder)
      job = started(waiting)
      :ok = Fetch.subscribe(waiting.id)

      assert FetchTurn.take(waiting, job) == :queued

      queued = Repo.reload!(waiting)
      assert queued.progress == %{progress | "phase" => "queued"}
      assert_received {:import_run_updated, %{progress: %{"phase" => "queued", "done" => 4}}}

      holder |> Ecto.Changeset.change(state: "completed") |> Repo.update!()

      assert {:ok, %Run{progress: ^progress}} = FetchTurn.take(queued, job)
      assert Repo.reload!(waiting).progress == progress
      assert_received {:import_run_updated, %{progress: ^progress}}
    end

    test "leaves a run cancelled meanwhile as it is", ctx do
      {:ok, _run} = FetchTurn.take(ctx.other, started(ctx.other))
      ctx.run |> Ecto.Changeset.change(status: :cancelled) |> Repo.update!()
      :ok = Fetch.subscribe(ctx.run.id)

      assert FetchTurn.take(ctx.run, started(ctx.run)) == :queued

      assert %{status: :cancelled, progress: %{}} = run = Repo.reload!(ctx.run)
      refute Map.has_key?(run.progress, "phase")
      refute_received {:import_run_updated, _run}
    end
  end

  test "queued?/1 is true only for a fetching run that waits" do
    queued = %{"phase" => "queued"}

    assert FetchTurn.queued?(%{status: :fetching, progress: queued})

    for status <- Run.statuses() -- [:fetching],
        do: refute(FetchTurn.queued?(%{status: status, progress: queued}))

    refute FetchTurn.queued?(%{status: :fetching, progress: %{"phase" => "issues"}})
    refute FetchTurn.queued?(%{status: :fetching, progress: %{}})
    refute FetchTurn.queued?(%{status: :fetching, progress: nil})
  end

  test "other_snoozes/1 leaves the waits out" do
    assert FetchTurn.other_snoozes(%Oban.Job{meta: %{}}) == 0
    assert FetchTurn.other_snoozes(%Oban.Job{meta: %{"snoozed" => 5}}) == 5

    waited = %{"snoozed" => 5, "fetch_turn_waits" => 3}
    assert FetchTurn.other_snoozes(%Oban.Job{meta: waited}) == 2
    # A wait counted in an attempt that was killed before Oban counted it.
    assert FetchTurn.other_snoozes(%Oban.Job{meta: %{"fetch_turn_waits" => 1}}) == 0
  end

  test "wait_seconds/0 is short enough to start soon after the other fetch ends" do
    assert FetchTurn.wait_seconds() in 5..60
  end
end
