defmodule Mix.Tasks.Kanban.PurgeReviewedDiffsTest do
  @moduledoc """
  W2990: the one-time purge clears stored diffs on every task that is not
  awaiting review, keeps them on tasks that are, and is idempotent.
  """

  # async: false — swaps the process-wide Mix shell.
  use Kanban.DataCase, async: false

  import ExUnit.CaptureIO
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.ChangedFilesPurge
  alias Kanban.Tasks.ChangedFilesRetention
  alias Kanban.Tasks.Task
  alias Mix.Tasks.Kanban.PurgeReviewedDiffs

  @secret_line "+purge-test-diff-content-w2990"
  @diff [
    %{
      "path" => "lib/foo.ex",
      "status" => "modified",
      "diff" => "@@ -1 +1 @@\n-a\n#{@secret_line}\n"
    }
  ]

  setup do
    previous_shell = Mix.shell()
    Mix.shell(Mix.Shell.IO)
    on_exit(fn -> Mix.shell(previous_shell) end)

    board = ai_optimized_board_fixture(user_fixture())
    columns = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    %{columns: columns}
  end

  # Builds a task in `column_name`, sets its review fields straight on the row
  # and stores a diff on it, as a pre-W2985 upload would have.
  defp task_with_diff(columns, column_name, fields) do
    task = task_fixture(Map.fetch!(columns, column_name))
    set = Keyword.merge([changed_files: @diff], fields)
    {1, _} = Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: set)
    Repo.get!(Task, task.id)
  end

  defp awaiting_review(columns) do
    task_with_diff(columns, "Review",
      needs_review: true,
      review_status: :pending,
      status: :in_progress
    )
  end

  # One task for every way a task can be outside review while holding a diff.
  defp not_awaiting_review(columns) do
    [
      task_with_diff(columns, "Done",
        needs_review: true,
        review_status: :approved,
        status: :completed
      ),
      task_with_diff(columns, "Done", needs_review: false, status: :completed),
      task_with_diff(columns, "Doing", needs_review: false, status: :in_progress),
      task_with_diff(columns, "Doing", needs_review: true, status: :in_progress),
      task_with_diff(columns, "Review",
        needs_review: true,
        review_status: :approved,
        status: :in_progress
      ),
      task_with_diff(columns, "Review",
        needs_review: true,
        review_status: :changes_requested,
        status: :in_progress
      ),
      task_with_diff(columns, "Review",
        needs_review: true,
        review_status: :pending,
        status: :in_progress,
        archived_at: DateTime.utc_now(:second)
      ),
      task_with_diff(columns, "Review",
        needs_review: true,
        review_status: nil,
        status: :completed
      )
    ]
  end

  defp stored_diff(%Task{id: id}), do: Repo.get!(Task, id).changed_files

  defp run_task(args), do: capture_io(fn -> assert PurgeReviewedDiffs.run(args) == :ok end)

  describe "mix kanban.purge_reviewed_diffs" do
    test "Clears diffs on tasks not awaiting review", %{columns: columns} do
      purgeable = not_awaiting_review(columns)

      output = run_task([])

      assert output ==
               "8 task(s) hold a diff and are not awaiting review.\n" <>
                 "Cleared the diff on 8 task(s).\n"

      for task <- purgeable, do: assert(stored_diff(task) == [])
      refute output =~ @secret_line
    end

    test "Keeps diffs on tasks awaiting review", %{columns: columns} do
      kept = awaiting_review(columns)
      not_awaiting_review(columns)

      run_task([])

      assert stored_diff(kept) == @diff
    end

    test "Dry run changes nothing", %{columns: columns} do
      tasks = [awaiting_review(columns) | not_awaiting_review(columns)]

      output = run_task(["--dry-run"])

      assert output ==
               "Dry run: 8 task(s) hold a diff and are not awaiting review. Nothing was changed.\n"

      for task <- tasks, do: assert(stored_diff(task) == @diff)
    end

    test "Reports zero when nothing matches", %{columns: columns} do
      awaiting_review(columns)
      task_fixture(columns["Done"])

      assert run_task([]) == "No task holds a diff outside review. Nothing to clear.\n"
      assert run_task(["--dry-run"]) == "No task holds a diff outside review. Nothing to clear.\n"
    end

    test "Running twice clears nothing the second time", %{columns: columns} do
      not_awaiting_review(columns)

      assert run_task([]) =~ "Cleared the diff on 8 task(s)."
      assert run_task([]) == "No task holds a diff outside review. Nothing to clear.\n"
    end

    test "Batching processes more rows than one batch size", %{columns: columns} do
      purgeable = for _ <- 1..5, do: task_with_diff(columns, "Done", status: :completed)
      kept = awaiting_review(columns)

      output = run_task(["--batch-size", "2"])

      assert output =~ "Cleared the diff on 5 task(s)."
      for task <- purgeable, do: assert(stored_diff(task) == [])
      assert stored_diff(kept) == @diff
    end

    test "refuses unknown switches, extra arguments and a non-positive batch size" do
      for args <- [
            ["--bogus"],
            ["extra"],
            ["--batch-size", "0"],
            ["--batch-size", "x"],
            ["--batch-size", "10001"],
            ["--batch-size", "9223372036854775808"]
          ] do
        assert_raise Mix.Error, ~r/See mix help kanban.purge_reviewed_diffs/, fn ->
          PurgeReviewedDiffs.run(args)
        end
      end
    end
  end

  describe "ChangedFilesPurge.purge/1" do
    test "keeps the diff of a task that enters Review while the purge runs", %{columns: columns} do
      tasks =
        for _ <- 1..3,
            do: task_with_diff(columns, "Doing", needs_review: true, status: :in_progress)

      [moved | _] = tasks
      review = columns["Review"]

      move_into_review = fn ids ->
        if moved.id in ids do
          Task
          |> where([t], t.id == ^moved.id)
          |> Repo.update_all(set: [column_id: review.id, review_status: :pending])
        end
      end

      assert {:ok, %{matched: 3, cleared: 2}} =
               ChangedFilesPurge.purge(batch_size: 2, before_update: move_into_review)

      assert stored_diff(moved) == @diff
      for task <- tl(tasks), do: assert(stored_diff(task) == [])
    end

    test "dry run counts and writes nothing", %{columns: columns} do
      task = task_with_diff(columns, "Done", status: :completed)

      assert {:ok, %{matched: 1, cleared: 0}} = Tasks.purge_reviewed_diffs(dry_run: true)
      assert stored_diff(task) == @diff
    end

    test "leaves a NULL changed_files alone", %{columns: columns} do
      task = task_with_diff(columns, "Done", status: :completed, changed_files: nil)

      assert {:ok, %{matched: 0, cleared: 0}} = ChangedFilesPurge.purge()
      assert Repo.get!(Task, task.id).changed_files == nil
    end

    test "purges exactly the tasks servable?/1 refuses", %{columns: columns} do
      tasks = [awaiting_review(columns) | not_awaiting_review(columns)]

      purge_ids =
        ChangedFilesPurge.purge_query() |> select([t], t.id) |> Repo.all() |> MapSet.new()

      for task <- tasks do
        servable = task |> Repo.preload(:column) |> ChangedFilesRetention.servable?()
        assert servable == not MapSet.member?(purge_ids, task.id)
      end
    end

    test "raises on an unknown option or an invalid value" do
      assert_raise ArgumentError, fn -> ChangedFilesPurge.purge(dryrun: true) end
      assert_raise ArgumentError, ~r/:dry_run/, fn -> ChangedFilesPurge.purge(dry_run: "yes") end

      assert_raise ArgumentError, ~r/:batch_size/, fn ->
        ChangedFilesPurge.purge(batch_size: 0)
      end

      assert_raise ArgumentError, ~r/:batch_size/, fn ->
        ChangedFilesPurge.purge(batch_size: 10_001)
      end

      assert_raise ArgumentError, ~r/:batch_size/, fn ->
        ChangedFilesPurge.purge(dry_run: true, batch_size: 2 ** 63)
      end
    end
  end

  describe "ChangedFilesRetention.servable_query/0" do
    test "returns only tasks awaiting review", %{columns: columns} do
      kept = awaiting_review(columns)
      not_awaiting_review(columns)

      assert ChangedFilesRetention.servable_query() |> select([t], t.id) |> Repo.all() == [
               kept.id
             ]
    end
  end

  describe "Kanban.Release.purge_reviewed_diffs/1" do
    test "runs the purge through the release path", %{columns: columns} do
      task = task_with_diff(columns, "Done", status: :completed)

      assert {:ok, %{matched: 1, cleared: 0}} = Kanban.Release.purge_reviewed_diffs(dry_run: true)
      assert stored_diff(task) == @diff

      assert {:ok, %{matched: 1, cleared: 1}} = Kanban.Release.purge_reviewed_diffs()
      assert stored_diff(task) == []
    end
  end
end
