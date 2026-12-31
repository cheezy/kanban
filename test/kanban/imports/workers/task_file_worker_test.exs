defmodule Kanban.Imports.Workers.TaskFileWorkerTest do
  @moduledoc """
  The job that copies a signed-off rewrite's files onto its tasks, and
  `Kanban.Imports.Rewrite.TaskFiles` behind it: what a retry does, when it
  does nothing, and the daily retry. Sign-off itself is in
  `Kanban.Imports.Rewrite.WriterFilesTest`.
  """
  # Not async: tests swap the application-wide storage adapter and limits.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query
  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.AttachmentHookStorage, only: [use_hook_storage: 0]
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures, only: [organization_fixture: 0]
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers, only: [attach_telemetry: 1]

  alias Kanban.Attachments.Limits
  alias Kanban.Attachments.Storage.Local
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.TaskFiles
  alias Kanban.Imports.Workers.TaskFileWorker
  alias Kanban.Workspaces.Workspace

  @signed_off_at ~U[2026-01-10 12:00:00Z]

  setup do
    use_hook_storage()
    previous = Application.fetch_env(:kanban, Limits)
    on_exit(fn -> restore_limits(previous) end)

    user_fixture()
    |> board_fixture()
    |> move_board_to_organization(organization_fixture())
    |> imported_into()
  end

  # `board`, two tasks on it and a signed-off rewrite of a run into its workspace.
  defp imported_into(board) do
    run = run_fixture(Repo.get!(Workspace, board.workspace_id), status: :imported)
    column = column_fixture(board)

    %{
      board: board,
      run: run,
      first: task_fixture(column),
      second: task_fixture(column),
      rewrite: signed_off(run, board)
    }
  end

  defp restore_limits({:ok, limits}), do: Application.put_env(:kanban, Limits, limits)
  defp restore_limits(:error), do: Application.delete_env(:kanban, Limits)

  defp signed_off(run, board, overrides \\ %{}) do
    rewrite_fixture(
      run,
      board,
      Map.merge(%{status: :signed_off, signed_off_at: @signed_off_at}, overrides)
    )
  end

  defp source(ctx, bytes, tasks),
    do:
      stored_rewrite_file_fixture(ctx.rewrite, bytes, pending_task_ids: Enum.map(tasks, & &1.id))

  defp task_fixture_gone(ctx) do
    task = Kanban.Columns.Column |> Repo.get!(ctx.first.column_id) |> task_fixture()
    Repo.delete!(task)
  end

  defp undo(run), do: run |> Ecto.Changeset.change(status: :undone) |> Repo.update!()

  # What the daily cleanup enqueues, `seconds` after the sign-off.
  defp requeue(seconds),
    do: @signed_off_at |> DateTime.add(seconds) |> TaskFiles.requeue_stranded()

  defp run_job(rewrite),
    do: perform_job(TaskFileWorker, %{run_id: rewrite.run_id, rewrite_id: rewrite.id})

  defp hashes(task) do
    from(a in TaskAttachment, where: a.task_id == ^task.id, select: a.sha256, order_by: a.id)
    |> Repo.all()
  end

  # The store fails for `key` only.
  defp fail_stream(key) do
    Process.put(:on_stream, fn
      ^key -> {:error, :unavailable}
      other -> Local.stream(other)
    end)
  end

  describe "a failed copy" do
    test "fails the attempt after every other copy, and the retry makes only the missing one",
         ctx do
      failing = source(ctx, "First file.", [ctx.first, ctx.second])
      fine = source(ctx, "Second file.", [ctx.first])
      fail_stream(failing.storage_key)

      log =
        capture_log(fn ->
          assert {:error, :files_unavailable} = run_job(ctx.rewrite)
        end)

      assert log =~ "1 files copied onto tasks, 0 refused by the board's plan or a limit"
      assert log =~ "2 to retry"
      refute log =~ failing.filename

      assert hashes(ctx.first) == [fine.sha256]
      assert hashes(ctx.second) == []

      Process.delete(:on_stream)
      assert :ok = run_job(ctx.rewrite)
      assert ctx.first |> hashes() |> Enum.sort() == Enum.sort([fine.sha256, failing.sha256])
      assert hashes(ctx.second) == [failing.sha256]
    end

    test "a refusal is not retried, and stops no other file", ctx do
      big = source(ctx, String.duplicate("x", 100), [ctx.first, ctx.second])
      small = source(ctx, "Small.", [ctx.first])
      Application.put_env(:kanban, Limits, organization_quota_bytes: 150)

      assert capture_log(fn -> assert :ok = run_job(ctx.rewrite) end) =~
               "2 refused by the board's plan or a limit, 0 to retry"

      assert hashes(ctx.first) == [small.sha256]
      assert Repo.reload!(big).pending_task_ids == [ctx.first.id, ctx.second.id]
    end

    test "a file another attempt put on its task meanwhile, filling it, counts as no refusal",
         ctx do
      file = source(ctx, "Only file.", [ctx.first])
      Application.put_env(:kanban, Limits, max_files_per_task: 1)

      # The other attempt runs whole while this one reads the stored file.
      Process.put(:on_stream, fn key ->
        Process.delete(:on_stream)
        assert :ok = run_job(ctx.rewrite)
        Local.stream(key)
      end)

      refute capture_log(fn -> assert :ok = run_job(ctx.rewrite) end) =~ "refused"
      assert hashes(ctx.first) == [file.sha256]
    end
  end

  describe "the run's page" do
    test "is told when a file reached a task or its task is gone, and only then", ctx do
      run_id = ctx.run.id
      Phoenix.PubSub.subscribe(Kanban.PubSub, "import_run:#{run_id}")
      file = source(ctx, "First file.", [ctx.first])

      fail_stream(file.storage_key)
      capture_log(fn -> assert {:error, :files_unavailable} = run_job(ctx.rewrite) end)
      refute_received {:import_run_updated, _update}

      Process.delete(:on_stream)
      assert :ok = run_job(ctx.rewrite)
      assert_received {:import_run_updated, %{id: ^run_id, status: :imported}}
      refute_received {:import_run_updated, _update}

      source(ctx, "Second file.", [ctx.second])
      Repo.delete!(ctx.second)
      assert :ok = run_job(ctx.rewrite)
      assert_received {:import_run_updated, %{id: ^run_id}}
    end

    test "is told of each copy as it is made, before the attempt goes on", ctx do
      run_id = ctx.run.id
      Phoenix.PubSub.subscribe(Kanban.PubSub, "import_run:#{run_id}")
      first = source(ctx, "First file.", [ctx.first, ctx.second])
      second = source(ctx, "Second file.", [ctx.first])

      # What an open page would list when the second file is read.
      Process.put(:on_stream, fn key ->
        if key == second.storage_key do
          assert_received {:import_run_updated, %{id: ^run_id}}
          assert_received {:import_run_updated, %{id: ^run_id}}
          refute_received {:import_run_updated, _update}
          assert [%{id: id}] = TaskFiles.waiting(ctx.rewrite.id)
          assert id == second.id
          send(self(), :second_read)
        end

        Local.stream(key)
      end)

      assert :ok = run_job(ctx.rewrite)

      assert_received :second_read
      assert_received {:import_run_updated, %{id: ^run_id}}
      assert hashes(ctx.second) == [first.sha256]
    end
  end

  describe "room freed later in the same attempt" do
    test "by a deleted task after the refused one lets the last copy through", ctx do
      file = source(ctx, String.duplicate("x", 100), [ctx.first, ctx.second])
      Application.put_env(:kanban, Limits, organization_quota_bytes: 100)
      Repo.delete!(ctx.second)

      assert capture_log(fn -> assert :ok = run_job(ctx.rewrite) end) == ""
      assert hashes(ctx.first) == [file.sha256]
      refute Repo.reload(file)
    end

    test "by a later file whose tasks are gone lets a refused copy through", ctx do
      kept = source(ctx, String.duplicate("x", 100), [ctx.first, ctx.second])
      gone = source(ctx, String.duplicate("y", 100), [task_fixture_gone(ctx)])
      Application.put_env(:kanban, Limits, organization_quota_bytes: 200)

      assert :ok = run_job(ctx.rewrite)
      assert hashes(ctx.first) == [kept.sha256]
      assert hashes(ctx.second) == [kept.sha256]
      refute Repo.reload(gone)
    end

    # docs/telemetry.md: the events count tries, the log counts files.
    test "makes a refused copy emit one refusal for each try", ctx do
      attachment_fixture(ctx.first)
      source(ctx, "Refused twice.", [ctx.first])
      source(ctx, "Copied.", [ctx.second])
      Application.put_env(:kanban, Limits, max_files_per_task: 1)
      attach_telemetry([:kanban, :attachment, :upload_refused])

      assert capture_log(fn -> assert :ok = run_job(ctx.rewrite) end) =~
               "1 files copied onto tasks, 1 refused"

      for _try <- 1..2 do
        assert_received {:telemetry_event, [:kanban, :attachment, :upload_refused], _count,
                         %{reason: :too_many_files, source: :import}}
      end

      refute_received {:telemetry_event, _event, _count, _metadata}
    end

    test "is not looked for again when nothing changed", ctx do
      source(ctx, String.duplicate("x", 100), [ctx.first, ctx.second])
      Application.put_env(:kanban, Limits, organization_quota_bytes: 100)
      test_pid = self()

      Process.put(:on_stream, fn key ->
        send(test_pid, :read)
        Local.stream(key)
      end)

      capture_log(fn -> assert :ok = run_job(ctx.rewrite) end)
      for _task <- 1..2, do: assert_received(:read)
      refute_received :read
    end
  end

  describe "tasks and files that went" do
    test "a deleted task is passed over, and the source goes with it", ctx do
      file = source(ctx, "First file.", [ctx.first, ctx.second])
      Repo.delete!(ctx.first)

      assert :ok = run_job(ctx.rewrite)
      assert hashes(ctx.second) == [file.sha256]
      refute Repo.reload(file)
    end

    test "a file with no task left is deleted", ctx do
      file = source(ctx, "First file.", [])
      assert :ok = run_job(ctx.rewrite)
      refute Repo.reload(file)
    end
  end

  describe "does nothing" do
    test "for a rewrite that is not signed off, whatever its files say", ctx do
      drafted = rewrite_fixture(ctx.run, ctx.board, status: :drafted)

      file =
        stored_rewrite_file_fixture(drafted, "First file.", pending_task_ids: [ctx.first.id])

      assert :ok = run_job(drafted)
      assert hashes(ctx.first) == []
      assert Repo.reload!(file).pending_task_ids == [ctx.first.id]
    end

    test "for a run that was undone, and for a rewrite of another run", ctx do
      source(ctx, "First file.", [ctx.first])
      other = run_fixture(%{id: ctx.run.workspace_id}, status: :imported)

      assert :ok = run_job(%Rewrite{id: ctx.rewrite.id, run_id: other.id})
      undo(ctx.run)
      assert :ok = run_job(ctx.rewrite)

      assert hashes(ctx.first) == []
    end

    # Nothing is imported into a personal workspace. The app cannot make such a
    # run, so a fixture does; plans are not enforced here, so no plan refuses it.
    test "for a run into a personal workspace, though its rewrite is signed off" do
      personal = user_fixture() |> board_fixture() |> imported_into()
      file = source(personal, "First file.", [personal.first])

      assert :ok = run_job(personal.rewrite)

      assert hashes(personal.first) == []
      assert Repo.reload!(file).pending_task_ids == [personal.first.id]
      assert requeue(86_400) == 0
    end

    test "for args it does not know" do
      assert :ok = perform_job(TaskFileWorker, %{rewrite_id: "7"})
    end
  end

  test "enqueue/1 adds no second job while one waits", ctx do
    assert {:ok, %Oban.Job{conflict?: false}} = TaskFileWorker.enqueue(ctx.rewrite)
    assert {:ok, %Oban.Job{conflict?: true}} = TaskFileWorker.enqueue(ctx.rewrite)
  end

  describe "enqueue_now/1" do
    defp set_job(job, state, at) do
      from(j in Oban.Job, where: j.id == ^job.id)
      |> Repo.update_all(set: [state: state, scheduled_at: at])
    end

    test "enqueues a rewrite with no job, and adds no second one while it waits", ctx do
      assert :ok = TaskFileWorker.enqueue_now(ctx.rewrite)
      assert :ok = TaskFileWorker.enqueue_now(ctx.rewrite)

      assert [%{state: "available"}] = Repo.all(Oban.Job)
    end

    test "makes a job waiting for later run now, and touches no other rewrite's", ctx do
      later = DateTime.add(DateTime.utc_now(), 3600)
      {:ok, job} = TaskFileWorker.enqueue(ctx.rewrite)
      {:ok, other} = ctx.run |> signed_off(ctx.board) |> TaskFileWorker.enqueue()

      for state <- ["retryable", "scheduled"] do
        set_job(job, state, later)
        set_job(other, state, later)

        assert :ok = TaskFileWorker.enqueue_now(ctx.rewrite)

        assert %{state: "available", scheduled_at: at} = Repo.reload!(job)
        assert DateTime.before?(at, later)
        assert %{state: ^state, scheduled_at: ^later} = Repo.reload!(other)
        assert Repo.aggregate(Oban.Job, :count) == 2
      end
    end

    test "adds one job, not two, behind a running one", ctx do
      {:ok, running} = TaskFileWorker.enqueue(ctx.rewrite)
      set_job(running, "executing", DateTime.utc_now())

      assert :ok = TaskFileWorker.enqueue_now(ctx.rewrite)
      assert :ok = TaskFileWorker.enqueue_now(ctx.rewrite)

      assert Repo.reload!(running).state == "executing"
      assert Repo.aggregate(Oban.Job, :count) == 2
    end
  end

  test "the timeout stays under Lifeline's rescue_after" do
    assert TaskFileWorker.timeout(%Oban.Job{}) < to_timeout(minute: 60)
  end

  describe "requeue_stranded/1" do
    test "enqueues a rewrite that still holds files an hour after its sign-off", ctx do
      source(ctx, "First file.", [ctx.first])
      _copied = signed_off(ctx.run, ctx.board)

      drafted = rewrite_fixture(ctx.run, ctx.board, status: :drafted)
      rewrite_file_fixture(drafted)

      assert requeue(3599) == 0
      assert requeue(3600) == 1
      assert_enqueued(worker: TaskFileWorker, args: %{rewrite_id: ctx.rewrite.id})

      # Its job still waits.
      assert requeue(3600) == 0
      assert [_one] = all_enqueued(worker: TaskFileWorker)
    end

    test "leaves a run that was undone alone", ctx do
      source(ctx, "First file.", [ctx.first])
      undo(ctx.run)

      assert requeue(86_400) == 0
    end
  end
end
