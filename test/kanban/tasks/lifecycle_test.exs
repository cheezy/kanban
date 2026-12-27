defmodule Kanban.Tasks.LifecycleTest do
  @moduledoc """
  Tests for `Kanban.Tasks.Lifecycle`: `update_changed_files/2` (D36 nil
  rejection), the `update_task/3` task_assigned notifications (W2203) and
  completion time (D524), the refusal of dependencies that name no task on the
  board, and `Kanban.Tasks.delete_task/2` (`Kanban.Tasks.Deletion`, W2877) on
  held and unheld boards.
  The archive tests moved to `Kanban.Tasks.ArchivingTest` in W2350.
  """
  use Kanban.DataCase
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.ColumnLockHelpers
  alias Kanban.Notifications
  alias Kanban.Notifications.EmailWorker
  alias Kanban.Notifications.Notification
  alias Kanban.Organizations.SecurityPolicies
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Lifecycle
  alias Kanban.Tasks.Task

  setup do
    user = user_fixture()
    board = board_fixture(user)
    column = column_fixture(board)
    %{user: user, board: board, column: column}
  end

  describe "update_changed_files/2 — D36 nil rejection" do
    test "raises FunctionClauseError when given nil", %{column: column} do
      task = task_fixture(column)

      assert_raise FunctionClauseError, fn ->
        # apply/3 keeps the deliberately-invalid nil opaque to the Elixir 1.20
        # type checker while still raising at runtime.
        # credo:disable-for-next-line Credo.Check.Refactor.Apply
        apply(Lifecycle, :update_changed_files, [task, nil])
      end
    end

    test "accepts an empty list (explicit clear)", %{column: column} do
      task = task_fixture(column, %{needs_review: true})
      assert {:ok, %Task{changed_files: []}} = Lifecycle.update_changed_files(task, [])
    end

    test "accepts a populated list", %{column: column} do
      task = task_fixture(column, %{needs_review: true})
      entry = %{"path" => "lib/foo.ex", "diff" => "@@ -1 +1 @@\n-old\n+new"}
      assert {:ok, %Task{changed_files: [^entry]}} = Lifecycle.update_changed_files(task, [entry])
    end
  end

  # W2985: a diff exists only to support a human review, so a task that will
  # never be reviewed never has its diff stored.
  describe "update_changed_files/2 — needs_review decides whether the diff is stored" do
    @entry %{"path" => "lib/foo.ex", "diff" => "@@ -1 +1 @@\n-old\n+new"}

    test "Tasks.update_changed_files leaves changed_files empty when needs_review is false",
         %{column: column} do
      task = task_fixture(column, %{needs_review: false})

      assert {:discarded, returned} = Tasks.update_changed_files(task, [@entry])
      assert returned.changed_files == []
      assert Repo.reload!(task).changed_files == []
    end

    test "Tasks.update_changed_files stores the diff when needs_review is true",
         %{column: column} do
      task = task_fixture(column, %{needs_review: true})

      assert {:ok, %Task{changed_files: [@entry]}} = Tasks.update_changed_files(task, [@entry])
      assert Repo.reload!(task).changed_files == [@entry]
    end

    test "Tasks.update_changed_files with an empty list on a needs_review=false task is a no-op success",
         %{column: column} do
      task = task_fixture(column, %{needs_review: false})

      assert {:discarded, ^task} = Tasks.update_changed_files(task, [])
      assert Repo.reload!(task).updated_at == task.updated_at
    end

    test "still refuses an unstorable entry on a needs_review=false task", %{column: column} do
      task = task_fixture(column, %{needs_review: false})
      entry = %{"path" => "lib/nul.ex", "diff" => "bad\u0000byte"}

      assert {:error, changeset} = Tasks.update_changed_files(task, [entry])
      assert %{changed_files: [_message]} = errors_on(changeset)
    end

    test "decides from the stored task, so a task flipped to needs_review keeps the next upload",
         %{column: column} do
      task = task_fixture(column, %{needs_review: false})
      assert {:discarded, _} = Tasks.update_changed_files(task, [@entry])

      {:ok, flipped} = Tasks.update_task(task, %{needs_review: true})

      assert {:ok, _} = Tasks.update_changed_files(flipped, [@entry])
      assert Repo.reload!(task).changed_files == [@entry]
    end

    test "discards when needs_review turned false after the caller loaded the task",
         %{column: column} do
      loaded = task_fixture(column, %{needs_review: true})
      set_stored_needs_review(loaded, false)

      assert {:discarded, returned} = Tasks.update_changed_files(loaded, [@entry])
      assert returned.changed_files == []
      refute returned.needs_review
      assert Repo.reload!(loaded).changed_files == []
    end

    test "stores when needs_review turned true after the caller loaded the task",
         %{column: column} do
      loaded = task_fixture(column, %{needs_review: false})
      set_stored_needs_review(loaded, true)

      assert {:ok, %Task{changed_files: [@entry]}} = Tasks.update_changed_files(loaded, [@entry])
      assert Repo.reload!(loaded).changed_files == [@entry]
    end

    test "stores unless the review is approved", %{column: column} do
      for review_status <- [nil, :pending, :changes_requested, :rejected] do
        task = task_fixture(column, %{needs_review: true})
        set_stored_review_status(task, review_status)

        assert {:ok, _} = Tasks.update_changed_files(task, [@entry])
        assert Repo.reload!(task).changed_files == [@entry]
      end
    end

    test "discards once the review is approved (W2986)", %{column: column} do
      loaded = task_fixture(column, %{needs_review: true})
      set_stored_review_status(loaded, :approved)

      assert {:discarded, returned} = Tasks.update_changed_files(loaded, [@entry])
      assert returned.changed_files == []
      assert returned.needs_review
      assert returned.review_status == :approved
      assert Repo.reload!(loaded).changed_files == []
    end

    defp set_stored_review_status(%Task{id: id}, value) do
      {1, _} =
        Task
        |> where([t], t.id == ^id)
        |> Repo.update_all(set: [review_status: value])
    end

    # A second session's committed write, leaving the caller's struct stale.
    defp set_stored_needs_review(%Task{id: id}, value) do
      {1, _} =
        Task
        |> where([t], t.id == ^id)
        |> Repo.update_all(set: [needs_review: value])
    end
  end

  # W2991: an Organization whose security policy refuses code diffs gets no
  # diff stored for any of its boards, not even for a task that needs review.
  describe "update_changed_files/2 — the Organization's refuse_code_diffs policy" do
    @refused_entry %{"path" => "lib/foo.ex", "diff" => "@@ -1 +1 @@\n-old\n+new"}

    setup %{user: user, board: board} do
      org = organization_fixture()
      organization_member_fixture(org, user, :org_admin)
      org_board = move_board_to_organization(board_fixture(user), org)
      %{org: org, org_column: column_fixture(org_board), personal_column: column_fixture(board)}
    end

    test "Diff upload is discarded when the policy is on even for needs_review=true",
         %{user: user, org_column: org_column} do
      {:ok, _policy} = SecurityPolicies.update_policy(user, %{"refuse_code_diffs" => "true"})
      task = task_fixture(org_column, %{needs_review: true})

      assert {:discarded, returned} = Tasks.update_changed_files(task, [@refused_entry])
      assert returned.changed_files == []
      assert returned.needs_review == true
      assert Repo.reload!(task).changed_files == []
    end

    test "stores the diff for an Organization board while the policy is off",
         %{user: user, org_column: org_column} do
      {:ok, _policy} = SecurityPolicies.update_policy(user, %{"refuse_code_diffs" => "false"})
      task = task_fixture(org_column, %{needs_review: true})

      assert {:ok, _} = Tasks.update_changed_files(task, [@refused_entry])
      assert Repo.reload!(task).changed_files == [@refused_entry]
    end

    test "Diff upload is stored for boards with no organization",
         %{user: user, personal_column: personal_column} do
      {:ok, _policy} = SecurityPolicies.update_policy(user, %{"refuse_code_diffs" => "true"})
      task = task_fixture(personal_column, %{needs_review: true})

      assert {:ok, _} = Tasks.update_changed_files(task, [@refused_entry])
      assert Repo.reload!(task).changed_files == [@refused_entry]
    end

    test "a discard never echoes a diff the policy cleared after the task was loaded",
         %{user: user, org_column: org_column} do
      task = task_fixture(org_column, %{needs_review: true})
      assert {:ok, loaded} = Tasks.update_changed_files(task, [@refused_entry])
      assert loaded.changed_files == [@refused_entry]

      {:ok, _policy} = SecurityPolicies.update_policy(user, %{"refuse_code_diffs" => "true"})

      assert {:discarded, returned} = Tasks.update_changed_files(loaded, [@refused_entry])
      assert returned.changed_files == []
    end

    test "turning the policy off stores later uploads again",
         %{user: user, org_column: org_column} do
      {:ok, _policy} = SecurityPolicies.update_policy(user, %{"refuse_code_diffs" => "true"})
      task = task_fixture(org_column, %{needs_review: true})
      assert {:discarded, _} = Tasks.update_changed_files(task, [@refused_entry])

      {:ok, _policy} = SecurityPolicies.update_policy(user, %{"refuse_code_diffs" => "false"})

      assert {:ok, _} = Tasks.update_changed_files(task, [@refused_entry])
      assert Repo.reload!(task).changed_files == [@refused_entry]
    end
  end

  describe "update_task/3 and api_update_task/2 — dependencies on the board" do
    test "refuse an identifier with no task on the board and save nothing", %{column: column} do
      task = task_fixture(column)

      for update <- [
            &Tasks.update_task(&1, %{dependencies: ["W900"]}),
            &Lifecycle.api_update_task(&1, %{"dependencies" => ["W900"]})
          ] do
        assert {:error, changeset} = update.(task)

        assert errors_on(changeset).dependencies == [
                 "lists tasks that are not on this board: W900"
               ]
      end

      assert Repo.get!(Task, task.id).dependencies == []
    end

    test "still save other edits to a task that already holds a dangling dependency", %{
      column: column
    } do
      task =
        column
        |> task_fixture()
        |> Ecto.Changeset.change(dependencies: ["W900"])
        |> Repo.update!()

      assert {:ok, %Task{title: "Renamed"}} = Tasks.update_task(task, %{title: "Renamed"})
    end
  end

  describe "update_task/3 — task_assigned notifications (W2203)" do
    setup %{user: user, board: board} do
      assignee = user_fixture()
      {:ok, _} = Kanban.Boards.add_user_to_board(board, assignee, :modify, user)
      %{assignee: assignee}
    end

    defp assignments do
      Notification
      |> where(event_type: :task_assigned)
      |> Repo.all()
    end

    test "notifies the new assignee once, live and by email", ctx do
      task = task_fixture(ctx.column)
      :ok = Notifications.subscribe(ctx.assignee)

      assert {:ok, _} =
               Tasks.update_task(task, %{assigned_to_id: ctx.assignee.id}, actor: ctx.user)

      assert [%Notification{user_id: user_id} = n] = assignments()
      assert user_id == ctx.assignee.id
      assert n.url_path == "/boards/#{ctx.board.id}/tasks/#{task.id}/edit"
      assert n.task_id == task.id
      assert_receive {:notification_created, %Notification{event_type: :task_assigned}}
      assert_enqueued(worker: EmailWorker, args: %{notification_id: n.id})
    end

    test "assigning a task to yourself notifies nobody", ctx do
      task = task_fixture(ctx.column)

      assert {:ok, _} = Tasks.update_task(task, %{assigned_to_id: ctx.user.id}, actor: ctx.user)
      assert assignments() == []
    end

    test "clearing the assignee notifies nobody", ctx do
      task = task_fixture(ctx.column, %{assigned_to_id: ctx.assignee.id})

      assert {:ok, _} = Tasks.update_task(task, %{assigned_to_id: nil}, actor: ctx.user)
      assert assignments() == []
    end

    test "update_task/2 without an actor still notifies the assignee", ctx do
      task = task_fixture(ctx.column)

      assert {:ok, _} = Tasks.update_task(task, %{assigned_to_id: ctx.assignee.id})
      assert [%Notification{}] = assignments()
    end

    test "a change that leaves the assignee alone notifies nobody", ctx do
      task = task_fixture(ctx.column, %{assigned_to_id: ctx.assignee.id})

      assert {:ok, _} = Tasks.update_task(task, %{title: "Renamed"}, actor: ctx.user)
      assert assignments() == []
    end

    test "a goal reassignment that cascades to children notifies once, for the goal", ctx do
      goal = task_fixture(ctx.column, %{type: :goal})
      for _ <- 1..3, do: task_fixture(ctx.column, %{parent_id: goal.id})

      assert {:ok, _} =
               Tasks.update_task(goal, %{assigned_to_id: ctx.assignee.id}, actor: ctx.user)

      assert [%Notification{task_id: task_id}] = assignments()
      assert task_id == goal.id
    end

    test "a goal whose children already have the assignee still notifies once", ctx do
      goal = task_fixture(ctx.column, %{type: :goal})

      for _ <- 1..2,
          do: task_fixture(ctx.column, %{parent_id: goal.id, assigned_to_id: ctx.assignee.id})

      assert {:ok, _} =
               Tasks.update_task(goal, %{assigned_to_id: ctx.assignee.id}, actor: ctx.user)

      assert [%Notification{}] = assignments()
    end

    test "an assignee who is not on the board is not notified", ctx do
      task = task_fixture(ctx.column)
      outsider = user_fixture()

      assert {:ok, _} = Tasks.update_task(task, %{assigned_to_id: outsider.id}, actor: ctx.user)
      assert assignments() == []
    end

    test "a failed update notifies nobody", ctx do
      task = task_fixture(ctx.column)

      assert {:error, _} =
               Tasks.update_task(task, %{assigned_to_id: ctx.assignee.id, title: ""},
                 actor: ctx.user
               )

      assert assignments() == []
    end
  end

  describe "update_task/3 — a task whose agent waits for its user" do
    setup %{column: column} do
      # Edited from a struct read before the wait started.
      task = task_fixture(column, %{status: :in_progress})
      at = DateTime.utc_now()

      {1, _} =
        from(t in Task, where: t.id == ^task.id)
        |> Repo.update_all(set: [user_wait_kind: :question, user_wait_started_at: at])

      %{task: task, at: at}
    end

    defp user_wait(task) do
      task = Repo.reload!(task)
      {task.user_wait_kind, task.user_wait_started_at}
    end

    test "completing it ends the wait and reports the status alone", %{task: task} do
      attach_telemetry([[:kanban, :task, :updated]])
      attrs = %{status: :completed, completed_at: DateTime.utc_now(:second)}

      assert {:ok, _} = Tasks.update_task(task, attrs)
      assert user_wait(task) == {nil, nil}

      assert_receive {:telemetry_event, [:kanban, :task, :updated], _, metadata}
      refute inspect(metadata) =~ "user_wait"
    end

    test "moving it to another column brings the claim's end back", %{task: task} do
      now = DateTime.utc_now(:second)

      {1, _} =
        from(t in Task, where: t.id == ^task.id)
        |> Repo.update_all(
          set: [claimed_at: now, claim_expires_at: DateTime.add(now, 4 * 60 * 60)]
        )

      board = Repo.get!(Kanban.Boards.Board, Repo.preload(task, :column).column.board_id)
      other = column_fixture(board)
      assert {:ok, _} = Tasks.update_task(task, %{column_id: other.id})
      assert user_wait(task) == {nil, nil}
      assert DateTime.diff(Repo.reload!(task).claim_expires_at, now) in 3600..3605
    end

    test "another edit keeps it", %{task: task, at: at} do
      assert {:ok, _} = Tasks.update_task(task, %{title: "New title"})
      assert user_wait(task) == {:question, at}
    end
  end

  describe "moving a task between goals re-places both under column locks (D373)" do
    test "moving a task between goals via update_task re-places both goals under locks",
         %{column: created_in, board: board} do
      old_goal_column = column_fixture(board, %{name: "Old goal column"})
      new_goal_column = column_fixture(board, %{name: "New goal column"})
      old_goal = task_fixture(created_in, %{title: "Old goal", type: :goal})
      new_goal = task_fixture(created_in, %{title: "New goal", type: :goal})
      task = task_fixture(created_in, %{title: "Mover", parent_id: old_goal.id})
      _stays = task_fixture(created_in, %{title: "Stays", parent_id: old_goal.id})

      # Both goals sit in columns only the second session locks; each is
      # re-placed into its children's column, so each must wait for it.
      ColumnLockHelpers.relocate!(old_goal.id, old_goal_column.id, 0)
      ColumnLockHelpers.relocate!(new_goal.id, new_goal_column.id, 0)
      holder = ColumnLockHelpers.hold_columns([old_goal_column.id, new_goal_column.id], 400)

      {waited, result} =
        ColumnLockHelpers.timed(fn -> Tasks.update_task(task, %{parent_id: new_goal.id}) end)

      assert {:ok, :held} = Elixir.Task.await(holder, 10_000)
      assert {:ok, %Task{parent_id: parent_id}} = result
      assert parent_id == new_goal.id
      assert waited >= 300
      assert Repo.get!(Task, old_goal.id).column_id == created_in.id
      assert Repo.get!(Task, new_goal.id).column_id == created_in.id
    end
  end

  # D524: the completion time follows the status.
  describe "update_task/3 and the completion time" do
    @earlier ~U[2026-01-05 09:30:00Z]

    defp completed_fixture(column),
      do: task_fixture(column, %{status: :completed, completed_at: @earlier})

    defp stored(task), do: task |> Repo.reload!() |> Map.take([:status, :completed_at])

    defp just_now?(time), do: DateTime.diff(DateTime.utc_now(), time, :second) in 0..5

    test "update: completed to in progress clears the completion time", %{column: column} do
      task = completed_fixture(column)

      assert {:ok, saved} = Tasks.update_task(task, %{"status" => "in_progress"})
      assert %{status: :in_progress, completed_at: nil} = saved
      assert stored(task) == %{status: :in_progress, completed_at: nil}
    end

    # Edge case: completed to open and to blocked.
    test "update: every status but completed clears the completion time", %{column: column} do
      for status <- Ecto.Enum.values(Task, :status) -- [:completed] do
        task = completed_fixture(column)

        assert {:ok, _saved} = Tasks.update_task(task, %{status: status})
        assert stored(task) == %{status: status, completed_at: nil}
      end
    end

    test "update: a submitted time does not survive a status that is not completed",
         %{column: column} do
      task = completed_fixture(column)

      assert {:ok, _saved} =
               Tasks.update_task(task, %{status: :open, completed_at: DateTime.utc_now(:second)})

      assert stored(task) == %{status: :open, completed_at: nil}
    end

    test "update: completing again records the new time", %{column: column} do
      task = completed_fixture(column)
      {:ok, reopened} = Tasks.update_task(task, %{"status" => "in_progress"})

      assert {:ok, saved} = Tasks.update_task(reopened, %{"status" => "completed"})
      assert just_now?(saved.completed_at)
      assert stored(task) == %{status: :completed, completed_at: saved.completed_at}
    end

    # A row reopened before D524 still holds the time of the first completion.
    test "update: completing a reopened task that kept its old time records the new time",
         %{column: column} do
      task = column |> completed_fixture() |> Ecto.Changeset.change(status: :open)
      task = Repo.update!(task)

      assert {:ok, saved} = Tasks.update_task(task, %{status: :completed})
      assert just_now?(saved.completed_at)
    end

    # Edge case: a completed task is saved with only its title changed.
    test "update: a title change keeps the completion time", %{column: column} do
      task = completed_fixture(column)

      for attrs <- [
            %{title: "Renamed"},
            %{"title" => "Renamed again", "status" => "completed"}
          ] do
        assert {:ok, _saved} = Tasks.update_task(task, attrs)
        assert stored(task) == %{status: :completed, completed_at: @earlier}
      end
    end

    # Edge case: a task that never had a completion time changes status.
    test "update: a task with no completion time stays without one", %{column: column} do
      task = task_fixture(column, %{status: :open})

      for status <- [:in_progress, :blocked, :open] do
        assert {:ok, _saved} = task |> Repo.reload!() |> Tasks.update_task(%{status: status})
        assert stored(task) == %{status: status, completed_at: nil}
      end
    end

    test "update: a time trusted code passes with the status completed is recorded",
         %{column: column} do
      task = task_fixture(column)

      assert {:ok, _saved} =
               Tasks.update_task(task, %{status: :completed, completed_at: @earlier})

      assert stored(task) == %{status: :completed, completed_at: @earlier}
    end

    test "update: an old completed task without a time gets one when saved as completed",
         %{column: column} do
      task = task_fixture(column) |> Ecto.Changeset.change(status: :completed) |> Repo.update!()

      assert {:ok, saved} = Tasks.update_task(task, %{"status" => "completed"})
      assert just_now?(saved.completed_at)
      assert {:error, changeset} = Tasks.update_task(task, %{title: "Renamed"})
      assert %{completed_at: [_message]} = errors_on(changeset)
    end

    test "update: a goal given a new assignee in the same save loses its time when reopened",
         %{column: column, user: user} do
      goal = task_fixture(column, %{type: :goal, status: :completed, completed_at: @earlier})

      assert {:ok, _saved} =
               Tasks.update_task(goal, %{status: :in_progress, assigned_to_id: user.id})

      assert stored(goal) == %{status: :in_progress, completed_at: nil}
    end

    test "update: a stale save that completes a task completed meanwhile keeps its time",
         %{column: column} do
      loaded = task_fixture(column)
      {:ok, _done} = Tasks.update_task(loaded, %{status: :completed, completed_at: @earlier})

      assert {:ok, _saved} = Tasks.update_task(loaded, %{"status" => "completed"})
      assert stored(loaded) == %{status: :completed, completed_at: @earlier}
    end

    test "update: a stale save with another status clears the time recorded meanwhile",
         %{column: column} do
      loaded = task_fixture(column)
      {:ok, _done} = Tasks.update_task(loaded, %{status: :completed, completed_at: @earlier})

      assert {:ok, saved} = Tasks.update_task(loaded, %{"status" => "in_progress"})
      assert saved.completed_at == nil
      assert stored(loaded) == %{status: :in_progress, completed_at: nil}
    end

    test "update: a stale save that leaves the status alone changes neither status nor time",
         %{column: column} do
      loaded_open = task_fixture(column)
      {:ok, done} = Tasks.update_task(loaded_open, %{status: :completed, completed_at: @earlier})

      assert {:ok, _saved} = Tasks.update_task(loaded_open, %{title: "Renamed", status: :open})
      assert stored(done) == %{status: :completed, completed_at: @earlier}

      {:ok, _reopened} = Tasks.update_task(done, %{status: :open})
      assert {:ok, _saved} = Tasks.update_task(done, %{title: "Again", status: :completed})
      assert stored(done) == %{status: :open, completed_at: nil}
    end
  end

  # D525: what a reopened task gives up (`Kanban.Tasks.Reopening`).
  describe "update_task/3 and the completion and review" do
    @cleared [
      :completed_by_agent,
      :completed_by_id,
      :review_status,
      :reviewed_by_id,
      :reviewed_at,
      :claimed_at,
      :claimed_by_agent
    ]

    defp finished_by_agent(column, user) do
      column
      |> completed_fixture()
      |> Ecto.Changeset.change(%{
        completed_by_agent: "Claude",
        completed_by_id: user.id,
        review_status: :approved,
        reviewed_by_id: user.id,
        reviewed_at: @earlier,
        review_notes: "Good",
        claimed_at: @earlier,
        claimed_by_agent: "Claude",
        claim_expires_at: DateTime.add(@earlier, 1, :hour)
      })
      |> Repo.update!()
    end

    defp cleared(task), do: task |> Repo.reload!() |> Map.take(@cleared)
    defp nothing, do: Map.new(@cleared, &{&1, nil})

    defp outcomes(task) do
      for row <- Tasks.get_task_with_history!(task.id).task_histories,
          row.type in [:completion, :review],
          do: {row.type, row.agent_name, row.from_user_id, row.review_status}
    end

    test "reopen by form clears the same fields", %{column: column, user: user} do
      for status <- ["open", "in_progress", "blocked"] do
        task = finished_by_agent(column, user)

        # The form sends the agent's name back with every save.
        attrs = %{"status" => status, "completed_by_agent" => "Claude"}
        assert {:ok, saved} = Tasks.update_task(task, attrs)

        assert Map.take(saved, @cleared) == nothing()
        assert cleared(task) == nothing()
        assert Repo.reload!(task).review_notes == "Good"

        assert task |> outcomes() |> Enum.sort() == [
                 {:completion, "Claude", user.id, nil},
                 {:review, nil, user.id, :approved}
               ]

        assert {:ok, _saved} = Tasks.update_task(saved, %{"status" => "completed"})
        assert cleared(task) == nothing()
      end
    end

    test "a stale form is judged by the stored status", %{column: column, user: user} do
      # Loaded open, completed meanwhile, saved with another status.
      stale = %{finished_by_agent(column, user) | status: :open, completed_by_agent: nil}
      assert {:ok, _saved} = Tasks.update_task(stale, %{status: :in_progress})
      assert cleared(stale) == nothing()
      assert length(outcomes(stale)) == 2

      # Loaded completed, reopened and sent back for changes meanwhile.
      loaded = finished_by_agent(column, user)

      loaded
      |> Ecto.Changeset.change(status: :in_progress, review_status: :changes_requested)
      |> Repo.update!()

      assert {:ok, _saved} = Tasks.update_task(loaded, %{status: :blocked})
      assert %{review_status: :changes_requested, completed_by_agent: "Claude"} = cleared(loaded)
      assert outcomes(loaded) == []
    end

    test "a status change of a task that was not completed keeps its review",
         %{column: column, user: user} do
      task =
        column
        |> finished_by_agent(user)
        |> Ecto.Changeset.change(
          status: :in_progress,
          completed_at: nil,
          review_status: :changes_requested
        )
        |> Repo.update!()

      before = cleared(task)

      for status <- [:blocked, :open, :in_progress] do
        assert {:ok, _saved} = task |> Repo.reload!() |> Tasks.update_task(%{status: status})
        assert cleared(task) == before
      end

      assert outcomes(task) == []
    end

    test "a save that keeps a task completed keeps its completion and review",
         %{column: column, user: user} do
      task = finished_by_agent(column, user)
      before = cleared(task)

      assert {:ok, _saved} =
               Tasks.update_task(task, %{"title" => "Renamed", "status" => "completed"})

      assert cleared(task) == before
      assert outcomes(task) == []
    end

    test "a refused save clears nothing and leaves no history", %{column: column, user: user} do
      task = finished_by_agent(column, user)
      before = cleared(task)

      assert {:error, _changeset} = Tasks.update_task(task, %{status: :open, title: ""})
      assert cleared(task) == before
      assert outcomes(task) == []
    end

    test "a goal reopened with a new assignee in the same save is cleared",
         %{column: column, user: user} do
      goal = column |> finished_by_agent(user) |> Ecto.Changeset.change(type: :goal)
      goal = Repo.update!(goal)
      other = user_fixture()

      assert {:ok, _saved} = Tasks.update_task(goal, %{status: :open, assigned_to_id: other.id})
      assert cleared(goal) == nothing()
      assert length(outcomes(goal)) == 2
    end
  end

  describe "delete_task/2" do
    test "delete_task/2 refuses a task on a held board with {:error, :legal_hold} and records the refusal naming the actor",
         %{user: user, board: board, column: column} do
      task = task_fixture(column)
      actor = user_fixture()
      %{hold: hold} = held_board_fixture(board, user)

      assert Tasks.delete_task(task, actor) == {:error, :legal_hold}
      assert Repo.get(Task, task.id)

      assert [event] = deletion_refusals()
      assert event.actor_user_id == actor.id
      assert event.metadata["entity_type"] == "task"
      assert event.metadata["entity_id"] == task.id
      assert event.metadata["hold_ids"] == [hold.id]
    end

    test "delete_task/2 keeps both a goal and its last child when the child is refused",
         %{user: user, board: board, column: column} do
      {:ok, goal} = Tasks.create_task(column, %{"title" => "Goal", "type" => "goal"})
      {:ok, child} = Tasks.create_task(column, %{"title" => "Child", "parent_id" => goal.id})
      held_board_fixture(board, user)

      assert Tasks.delete_task(child, user) == {:error, :legal_hold}
      assert Repo.get(Task, child.id)
      assert Repo.get(Task, goal.id)
    end

    test "delete_task/2 keeps the child when the database refuses its goal's delete",
         %{user: user, column: column} do
      {:ok, goal} = Tasks.create_task(column, %{"title" => "Goal", "type" => "goal"})
      {:ok, child} = Tasks.create_task(column, %{"title" => "Child", "parent_id" => goal.id})

      # The goal sits on a second board, which alone is held, so the context
      # check passes and only the goal's delete is refused by the trigger.
      other_column = user |> board_fixture() |> column_fixture()
      {1, _} = Task |> where(id: ^goal.id) |> Repo.update_all(set: [column_id: other_column.id])
      held_board_fixture(Repo.get!(Kanban.Boards.Board, other_column.board_id), user)

      assert Tasks.delete_task(child, user) == {:error, :legal_hold}
      assert Repo.get(Task, child.id)
      assert Repo.get(Task, goal.id)
    end

    test "delete_task/2 deletes the last child and its goal in one transaction on an unheld board",
         %{user: user, column: column} do
      {:ok, goal} = Tasks.create_task(column, %{"title" => "Goal", "type" => "goal"})
      {:ok, child} = Tasks.create_task(column, %{"title" => "Child", "parent_id" => goal.id})

      assert {:ok, %Task{id: id}} = Tasks.delete_task(child, user)
      assert id == child.id
      refute Repo.get(Task, child.id)
      refute Repo.get(Task, goal.id)
      assert deletion_refusals() == []
    end

    test "delete_task/2 keeps a goal that other tasks depend on when its last child is deleted",
         %{user: user, column: column} do
      {:ok, goal} = Tasks.create_task(column, %{"title" => "Goal", "type" => "goal"})
      {:ok, child} = Tasks.create_task(column, %{"title" => "Child", "parent_id" => goal.id})

      {:ok, _dependent} =
        Tasks.create_task(column, %{"title" => "Dependent", "dependencies" => [goal.identifier]})

      assert {:ok, %Task{}} = Tasks.delete_task(child, user)
      refute Repo.get(Task, child.id)
      assert Repo.get(Task, goal.id)
    end

    test ":legal_hold comes before :has_dependents on a held board",
         %{user: user, board: board, column: column} do
      {:ok, target} = Tasks.create_task(column, %{"title" => "Target", "identifier" => "W9101"})

      {:ok, _dependent} =
        Tasks.create_task(column, %{"title" => "Dependent", "dependencies" => [target.identifier]})

      assert Tasks.delete_task(target, user) == {:error, :has_dependents}
      held_board_fixture(board, user)
      assert Tasks.delete_task(target, user) == {:error, :legal_hold}
    end

    test "an org-admin deleting through a stale page after the hold was placed gets :legal_hold and one event",
         %{user: user, board: board, column: column} do
      stale = column |> task_fixture() |> then(&Tasks.get_task!(&1.id))
      held_board_fixture(board, user)

      assert Tasks.delete_task(stale, user) == {:error, :legal_hold}
      assert length(deletion_refusals()) == 1
    end
  end
end
