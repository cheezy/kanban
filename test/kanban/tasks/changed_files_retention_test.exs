defmodule Kanban.Tasks.ChangedFilesRetentionTest do
  @moduledoc """
  W2987: a task keeps its uploaded diff only while a human review can still
  happen. These tests cover every transition that ends that wait without a
  review decision — needs_review switched off, any move to Done, archiving —
  and the moves that must keep the diff.
  """

  use Kanban.DataCase
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  alias Kanban.AfterGoal.GraceWorker
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.BulkActions
  alias Kanban.Tasks.ChangedFilesRetention
  alias Kanban.Tasks.GoalCompletion
  alias Kanban.Tasks.Task

  @diff [%{"path" => "lib/foo.ex", "status" => "modified", "diff" => "@@ -1 +1 @@\n-a\n+b\n"}]

  # Writes the diff straight to the row, as a later upload would, so a struct
  # loaded before this call is stale.
  defp seed_diff!(%Task{id: id}) do
    {1, _} = Task |> where([t], t.id == ^id) |> Repo.update_all(set: [changed_files: @diff])
  end

  defp stored_diff(%Task{id: id}), do: Repo.get!(Task, id).changed_files

  defp reload(%Task{id: id}), do: Repo.get!(Task, id)

  defp workflow_columns(user) do
    board = ai_optimized_board_fixture(user)
    columns = Columns.list_columns(board)
    by_name = Map.new(columns, &{&1.name, &1})
    %{board: board, columns: by_name}
  end

  describe "clear/1" do
    test "writes [] even when the loaded struct already holds []" do
      changeset =
        %Task{changed_files: []} |> Ecto.Changeset.change() |> ChangedFilesRetention.clear()

      assert Ecto.Changeset.fetch_change(changeset, :changed_files) == {:ok, []}
    end
  end

  describe "on_review_dropped/1" do
    test "clears when needs_review changes to false" do
      changeset =
        %Task{needs_review: true, changed_files: @diff}
        |> Ecto.Changeset.cast(%{needs_review: false}, [:needs_review])
        |> ChangedFilesRetention.on_review_dropped()

      assert Ecto.Changeset.fetch_change(changeset, :changed_files) == {:ok, []}
    end

    test "leaves the diff alone when needs_review changes to true or does not change" do
      for {from, to} <- [{false, true}, {true, true}, {false, false}] do
        changeset =
          %Task{needs_review: from, changed_files: @diff}
          |> Ecto.Changeset.cast(%{needs_review: to}, [:needs_review])
          |> ChangedFilesRetention.on_review_dropped()

        assert Ecto.Changeset.fetch_change(changeset, :changed_files) == :error
      end
    end
  end

  describe "on_archive/1" do
    test "clears when archived_at is set" do
      changeset =
        %Task{changed_files: @diff}
        |> Ecto.Changeset.cast(%{archived_at: DateTime.utc_now(:second)}, [:archived_at])
        |> ChangedFilesRetention.on_archive()

      assert Ecto.Changeset.fetch_change(changeset, :changed_files) == {:ok, []}
    end

    test "leaves the diff alone on unarchive or when archived_at does not change" do
      archived = %Task{changed_files: @diff, archived_at: DateTime.utc_now(:second)}

      for {task, attrs} <- [{archived, %{archived_at: nil}}, {%Task{changed_files: @diff}, %{}}] do
        changeset =
          task
          |> Ecto.Changeset.cast(attrs, [:archived_at])
          |> ChangedFilesRetention.on_archive()

        assert Ecto.Changeset.fetch_change(changeset, :changed_files) == :error
      end
    end
  end

  describe "for_stage/1" do
    test "clears only for the Done stage" do
      assert ChangedFilesRetention.for_stage(:done) == %{changed_files: []}
      assert ChangedFilesRetention.for_stage(:in_progress) == %{}
      assert ChangedFilesRetention.for_stage(:not_started) == %{}
    end
  end

  # A task struct waiting in Review, as Completion.move_to_review leaves it
  # (W2988): still :in_progress, no verdict, with a diff.
  defp awaiting_review(attrs \\ %{}) do
    struct(
      Task,
      Map.merge(
        %{
          needs_review: true,
          archived_at: nil,
          review_status: nil,
          status: :in_progress,
          column: %Kanban.Columns.Column{name: "Review"},
          changed_files: @diff
        },
        attrs
      )
    )
  end

  describe "servable?/1 (W2988)" do
    test "true only while the task waits in Review for a decision" do
      assert awaiting_review() |> ChangedFilesRetention.servable?()
      assert %{review_status: :pending} |> awaiting_review() |> ChangedFilesRetention.servable?()
    end

    test "false before Review and after changes are requested or the task is rejected" do
      refute %{column: %Kanban.Columns.Column{name: "Doing"}}
             |> awaiting_review()
             |> ChangedFilesRetention.servable?()

      for review_status <- [:changes_requested, :rejected] do
        refute %{review_status: review_status}
               |> awaiting_review()
               |> ChangedFilesRetention.servable?()
      end
    end

    test "false when the column is not loaded" do
      refute %{column: %Ecto.Association.NotLoaded{}}
             |> awaiting_review()
             |> ChangedFilesRetention.servable?()
    end

    test "false once the review is over or cannot happen" do
      refute %{needs_review: false} |> awaiting_review() |> ChangedFilesRetention.servable?()
      refute %{review_status: :approved} |> awaiting_review() |> ChangedFilesRetention.servable?()
      refute %{status: :completed} |> awaiting_review() |> ChangedFilesRetention.servable?()

      refute %{archived_at: ~U[2026-01-01 00:00:00Z]}
             |> awaiting_review()
             |> ChangedFilesRetention.servable?()

      refute %{column: %Kanban.Columns.Column{name: " done "}}
             |> awaiting_review()
             |> ChangedFilesRetention.servable?()

      refute ChangedFilesRetention.servable?(%{})
    end
  end

  describe "servable_changed_files/1 (W2988)" do
    test "returns the diff while servable, else an empty list" do
      assert awaiting_review() |> ChangedFilesRetention.servable_changed_files() == @diff

      assert %{status: :completed}
             |> awaiting_review()
             |> ChangedFilesRetention.servable_changed_files() ==
               []

      assert %{changed_files: nil}
             |> awaiting_review()
             |> ChangedFilesRetention.servable_changed_files() ==
               []
    end
  end

  describe "needs_review transitions" do
    setup do
      user = user_fixture()
      %{columns: columns} = workflow_columns(user)
      %{review: columns["Review"]}
    end

    test "Switching needs_review from true to false clears changed_files", %{review: review} do
      task = task_fixture(review, %{needs_review: true})
      # The struct predates the upload, so only a forced write clears the row.
      seed_diff!(task)

      assert {:ok, updated} = Tasks.update_task(task, %{needs_review: false})
      assert updated.changed_files == []
      assert stored_diff(task) == []
    end

    test "the API update path clears the diff too", %{review: review} do
      task = task_fixture(review, %{needs_review: true})
      seed_diff!(task)

      assert {:ok, _} = Tasks.api_update_task(task, %{"needs_review" => false})
      assert stored_diff(task) == []
    end

    test "an update that leaves needs_review on keeps the diff", %{review: review} do
      task = task_fixture(review, %{needs_review: true})
      seed_diff!(task)

      assert {:ok, _} = Tasks.update_task(task, %{title: "Renamed"})
      assert stored_diff(task) == @diff
    end

    test "Switching needs_review from false to true leaves changed_files empty", %{review: review} do
      task = task_fixture(review, %{needs_review: false})
      assert {:discarded, _} = Tasks.update_changed_files(task, @diff)

      assert {:ok, updated} = Tasks.update_task(task, %{needs_review: true})
      assert updated.changed_files == []
      assert stored_diff(task) == []
    end

    test "a failed update keeps changed_files", %{review: review} do
      task = task_fixture(review, %{needs_review: true})
      seed_diff!(task)

      assert {:error, _} = Tasks.update_task(task, %{needs_review: false, title: ""})
      assert stored_diff(task) == @diff
    end
  end

  describe "moves" do
    setup do
      user = user_fixture()
      %{columns: columns} = workflow_columns(user)
      %{user: user, doing: columns["Doing"], review: columns["Review"], done: columns["Done"]}
    end

    test "Moving a task to Done clears changed_files", %{review: review, done: done} do
      task = task_fixture(review, %{needs_review: true})
      seed_diff!(task)

      assert {:ok, moved} = Tasks.move_task(task, done, 0)
      assert moved.column_id == done.id
      assert moved.changed_files == []
      assert stored_diff(task) == []
    end

    test "a blocked task moved to Done loses its diff too", %{review: review, done: done} do
      task = task_fixture(review, %{needs_review: true})
      {1, _} = Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: [status: :blocked])
      seed_diff!(task)

      assert {:ok, _} = task |> reload() |> Tasks.move_task(done, 0)
      assert stored_diff(task) == []
    end

    test "Moving a task between non-Done columns keeps the diff while it still needs review",
         %{doing: doing, review: review} do
      task = task_fixture(doing, %{needs_review: true})
      seed_diff!(task)
      _other = task_fixture(review)

      assert {:ok, in_review} = task |> reload() |> Tasks.move_task(review, 0)
      assert stored_diff(task) == @diff

      assert {:ok, reordered} = Tasks.move_task(in_review, review, 1)
      assert reordered.column_id == review.id
      assert stored_diff(task) == @diff

      assert {:ok, _} = Tasks.move_task(reordered, doing, 0)
      assert stored_diff(task) == @diff
    end

    test "A failed move keeps changed_files", %{user: user} do
      board = board_fixture(user)
      source = column_fixture(board, %{name: "Review"})
      full_done = column_fixture(board, %{name: "Done", wip_limit: 1})
      task_fixture(full_done)
      task = task_fixture(source, %{needs_review: true})
      seed_diff!(task)

      assert {:error, :wip_limit_reached} = Tasks.move_task(task, full_done, 0)
      assert stored_diff(task) == @diff
    end

    test "bulk moves to Done clear every moved task", %{user: user} do
      board = board_fixture(user)
      todo = column_fixture(board, %{name: "Review"})
      done = column_fixture(board, %{name: "Done"})
      t1 = task_fixture(todo, %{needs_review: true})
      t2 = task_fixture(todo, %{needs_review: true})
      seed_diff!(t1)
      seed_diff!(t2)

      assert {:ok, %{count: 2}} =
               user |> user_scope_fixture() |> BulkActions.move(board, [t1.id, t2.id], done.id)

      assert stored_diff(t1) == []
      assert stored_diff(t2) == []
    end

    test "bulk moves between non-Done columns keep the diff", %{user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})
      review = column_fixture(board, %{name: "Review"})
      task = task_fixture(doing, %{needs_review: true})
      seed_diff!(task)

      assert {:ok, %{count: 1}} =
               user |> user_scope_fixture() |> BulkActions.move(board, [task.id], review.id)

      assert stored_diff(task) == @diff
    end

    test "the deprecated mark_done clears the diff", %{user: user, review: review} do
      {:ok, task} =
        Tasks.create_task(review, %{
          "title" => "Review Task",
          "status" => "in_progress",
          "needs_review" => true,
          "created_by_id" => user.id
        })

      seed_diff!(task)

      assert {:ok, _} = Tasks.mark_done(task, user)
      assert stored_diff(task) == []
    end
  end

  describe "auto-Done and goal promotion" do
    setup do
      user = user_fixture()
      %{columns: columns} = workflow_columns(user)
      %{user: user, doing: columns["Doing"], done: columns["Done"]}
    end

    test "finalize_child clears a diff uploaded after the task was loaded", %{
      doing: doing,
      done: done
    } do
      task = task_fixture(doing, %{needs_review: true})
      seed_diff!(task)

      assert {:ok, _tag, _goal_id} =
               GoalCompletion.finalize_child(task, %{column_id: done.id, position: 0})

      assert stored_diff(task) == []
    end

    test "a goal that follows its last child into Done loses its diff", %{
      doing: doing,
      done: done
    } do
      goal = task_fixture(doing, %{type: :goal, title: "Goal"})
      child = task_fixture(doing, %{parent_id: goal.id})
      seed_diff!(goal)

      assert {:ok, _} = child |> reload() |> Tasks.move_task(done, 0)

      followed = Repo.get!(Task, goal.id)
      assert followed.column_id == done.id
      assert followed.changed_files == []
    end

    test "The grace-window worker moving tasks to Done leaves no diffs", %{
      user: user,
      doing: doing,
      done: done
    } do
      {:ok, goal} =
        Tasks.create_task(doing, %{
          "title" => "Goal awaiting grace expiry",
          "type" => "goal",
          "created_by_id" => user.id
        })

      {1, _} =
        Task
        |> where([t], t.id == ^goal.id)
        |> Repo.update_all(set: [after_goal_status: :pending])

      seed_diff!(goal)

      assert :ok = perform_job(GraceWorker, %{"goal_id" => goal.id})

      promoted = Repo.get!(Task, goal.id)
      assert promoted.column_id == done.id
      assert promoted.changed_files == []
    end
  end

  describe "archiving" do
    setup do
      user = user_fixture()
      %{board: board, columns: columns} = workflow_columns(user)
      %{user: user, board: board, review: columns["Review"], done: columns["Done"]}
    end

    test "archiving a task still in Review clears the diff", %{review: review} do
      task = task_fixture(review, %{needs_review: true})
      seed_diff!(task)

      assert {:ok, archived} = Tasks.archive_task(task)
      assert archived.changed_files == []
      assert stored_diff(task) == []
    end

    test "archiving a goal clears its cascaded children's diffs", %{review: review} do
      goal = task_fixture(review, %{type: :goal, title: "Goal"})
      child = task_fixture(review, %{parent_id: goal.id, needs_review: true})
      seed_diff!(child)

      assert {:ok, _} = Tasks.archive_task(goal)
      assert stored_diff(child) == []
    end

    test "bulk archive clears every archived task", %{user: user, board: board, review: review} do
      task = task_fixture(review, %{needs_review: true})
      seed_diff!(task)

      assert {:ok, %{count: 1}} =
               user |> user_scope_fixture() |> BulkActions.archive(board, [task.id])

      assert stored_diff(task) == []
    end

    test "archiving old completed tasks clears their diffs", %{board: board, done: done} do
      task = task_fixture(done, %{needs_review: true})
      long_ago = :second |> DateTime.utc_now() |> DateTime.add(-40 * 86_400, :second)

      {1, _} =
        Task
        |> where([t], t.id == ^task.id)
        |> Repo.update_all(set: [status: :completed, completed_at: long_ago])

      seed_diff!(task)

      assert {:ok, 1} = Tasks.bulk_archive_completed_tasks_older_than(board.id, 30)
      assert stored_diff(task) == []
    end

    test "a failed archive keeps the diff", %{review: review} do
      task = task_fixture(review, %{needs_review: true})
      seed_diff!(task)

      assert {:error, _} = Tasks.archive_task(task, %{archive_reason: :wontdo})
      assert stored_diff(task) == @diff
    end
  end

  describe "uploads after the review wait ended" do
    setup do
      user = user_fixture()
      %{columns: columns} = workflow_columns(user)
      %{review: columns["Review"], done: columns["Done"]}
    end

    test "an upload to a task in Done is discarded", %{review: review, done: done} do
      task = task_fixture(review, %{needs_review: true})
      assert {:ok, in_done} = Tasks.move_task(task, done, 0)

      assert {:discarded, returned} = Tasks.update_changed_files(in_done, @diff)
      assert returned.changed_files == []
      assert stored_diff(task) == []
    end

    test "an upload to a task in a column named \" done \" is discarded", %{review: review} do
      done_like = column_fixture(Repo.preload(review, :board).board, %{name: " done "})
      task = task_fixture(done_like, %{needs_review: true})

      assert {:discarded, _} = Tasks.update_changed_files(task, @diff)
      assert stored_diff(task) == []
    end

    test "an upload to an archived task is discarded", %{review: review} do
      task = task_fixture(review, %{needs_review: true})
      assert {:ok, archived} = Tasks.archive_task(task)

      assert {:discarded, _} = Tasks.update_changed_files(archived, @diff)
      assert stored_diff(task) == []
    end

    test "an upload to a task still in Review is stored", %{review: review} do
      task = task_fixture(review, %{needs_review: true})

      assert {:ok, stored} = Tasks.update_changed_files(task, @diff)
      assert stored.changed_files == @diff
      assert stored_diff(task) == @diff
    end
  end

  describe "Done-stage columns by the Stage rule" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})
      %{board: board, doing: doing}
    end

    test "a goal that follows its last child into a padded \"Done \" column loses its diff",
         %{board: board, doing: doing} do
      padded_done = column_fixture(board, %{name: "Done "})
      goal = task_fixture(doing, %{type: :goal, title: "Goal"})
      child = task_fixture(doing, %{parent_id: goal.id})
      seed_diff!(goal)

      assert {:ok, _} = child |> reload() |> Tasks.move_task(padded_done, 0)

      followed = reload(goal)
      assert followed.column_id == padded_done.id
      assert followed.status == :completed
      assert followed.changed_files == []
    end

    test "an upload to a task in a \"Done\" column padded with a tab is discarded",
         %{board: board} do
      tab_done = column_fixture(board, %{name: "Done\t"})
      task = task_fixture(tab_done, %{needs_review: true})

      assert {:discarded, _} = Tasks.update_changed_files(task, @diff)
      assert stored_diff(task) == []
    end

    test "done_column_ids/1 lists only the board's Done-stage columns", %{
      board: board,
      doing: doing
    } do
      done = column_fixture(board, %{name: " done "})
      _other_board_done = column_fixture(board_fixture(user_fixture()), %{name: "Done"})
      task = task_fixture(doing)

      assert ChangedFilesRetention.done_column_ids(task.id) == [done.id]
      assert ChangedFilesRetention.done_column_ids(-1) == []
    end
  end

  describe "an edit that changes column_id" do
    setup do
      user = user_fixture()
      %{columns: columns} = workflow_columns(user)
      %{review: columns["Review"], doing: columns["Doing"], done: columns["Done"]}
    end

    test "an edit save moving a task into Done clears the diff", %{review: review, done: done} do
      task = task_fixture(review, %{needs_review: true})
      seed_diff!(task)

      assert {:ok, _} = Tasks.update_task(task, %{"column_id" => done.id})
      assert stored_diff(task) == []
    end

    test "an edit save moving a task into a non-Done column keeps the diff", %{
      review: review,
      doing: doing
    } do
      task = task_fixture(review, %{needs_review: true})
      seed_diff!(task)

      assert {:ok, _} = task |> reload() |> Tasks.update_task(%{"column_id" => doing.id})
      assert stored_diff(task) == @diff
    end

    test "on_move_to_done/1 leaves an invalid changeset alone without reading the column" do
      changeset =
        %Task{changed_files: @diff}
        |> Ecto.Changeset.change(column_id: 99_999_999_999_999_999_999)
        |> Ecto.Changeset.add_error(:column_id, "is out of range")
        |> ChangedFilesRetention.on_move_to_done()

      assert Ecto.Changeset.fetch_change(changeset, :changed_files) == :error
    end

    test "on_move_to_done/1 leaves a changeset without a column change alone" do
      changeset =
        %Task{changed_files: @diff}
        |> Ecto.Changeset.change(title: "x")
        |> ChangedFilesRetention.on_move_to_done()

      assert Ecto.Changeset.fetch_change(changeset, :changed_files) == :error
    end
  end
end
