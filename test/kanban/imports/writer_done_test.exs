defmodule Kanban.Imports.WriterDoneTest do
  @moduledoc """
  What the import writes for each kind of issue: a test for each row of
  `docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 13.2, then its goals, the
  done-work choice of section 6.2 and the silence of the write.
  """
  use Kanban.DataCase, async: true
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Boards.BoardUser
  alias Kanban.Decisions.DecisionAction
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Undo.Changes
  alias Kanban.Imports.Writer
  alias Kanban.Notifications.Notification
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskComment
  alias Kanban.Tasks.TaskHistory

  @silent_workers [
    Kanban.Notifications.EmailWorker,
    Kanban.Notifications.GoalCompletedWorker,
    Kanban.Notifications.TargetStatusWorker,
    Kanban.Webhooks.DeliveryWorker,
    Kanban.Push.PushWorker,
    Kanban.AfterGoal.GraceWorker,
    Kanban.Forecasts.Worker,
    Kanban.Metrics.ThroughputRollupWorker,
    Kanban.AuditStream.DispatchWorker
  ]

  @started ~U[2026-10-02 10:00:00Z]
  @resolved ~U[2026-11-02 10:00:00Z]
  @epic_resolved ~U[2026-11-05 16:30:00Z]

  setup do
    organization = organization_fixture()
    actor = user_fixture()
    organization_member_fixture(organization, actor, :org_admin)
    workspace = org_workspace_fixture(organization)
    connection = connection_fixture(workspace, actor)

    colleague = user_fixture()
    organization_member_fixture(organization, colleague, :member)

    %{actor: actor, colleague: colleague, workspace: workspace, connection: connection}
  end

  # -- helpers -----------------------------------------------------------------

  # A run that stages `items` and imports `closed_work` ("all" by default).
  defp run_of(context, items, closed_work \\ "all") do
    run =
      run_fixture(context.workspace, %{
        status: :importing,
        connection_id: context.connection.id,
        created_by_id: context.actor.id,
        scope: %{"projects" => ["PROJ", "OPS"], "epics" => [], "closed_work" => closed_work}
      })

    stage_full_items(run, items)
    run
  end

  # Writes `items` and returns the tasks of the PROJ board by issue key.
  defp write!(context, items, closed_work \\ "all"),
    do: context |> run_of(items, closed_work) |> write_board!("PROJ", context.actor)

  defp write_board!(run, key, actor) do
    {:ok, %{board: board}} = Writer.write_board(run, key, actor)

    from(l in TaskLink, where: l.board_id == ^board.id, join: t in Task, on: t.id == l.task_id)
    |> select([l, t], {l.key, t})
    |> Repo.all()
    |> Map.new(fn {key, task} -> {key, Repo.preload(task, :column)} end)
  end

  defp done(key, resolution, overrides \\ []),
    do:
      jira_item(
        key,
        [status: jira_status(:done), resolution: resolution, resolved_at: @resolved] ++ overrides
      )

  defp done_epic(key, resolution, overrides \\ []),
    do:
      jira_epic(
        key,
        jira_status(:done),
        [resolution: resolution, resolved_at: @epic_resolved] ++ overrides
      )

  defp duplicate_of(key),
    do: [
      links: [
        %{type: :duplicates, direction: :outward, external_id: "id-" <> key, external_key: key}
      ]
    ]

  # No other issue has to be in In Progress for this move to count.
  defp started, do: [transitions: [jira_move(:todo, :in_progress, @started)]]

  # The overrides that assign an issue to the Stride user `user`, named by
  # their address in other capitals.
  defp assigned_to(user),
    do: [assignee: %{jira_person("Jane Doe") | email: String.upcase(user.email)}]

  defp label_names(task),
    do: task |> Repo.preload(:labels) |> Map.fetch!(:labels) |> Enum.map(& &1.name) |> Enum.sort()

  # The time of the import, which every task it writes has as its `updated_at`.
  defp imported_at(task), do: DateTime.from_naive!(task.updated_at, "Etc/UTC")

  defp refute_archived(task) do
    assert {task.archived_at, task.archive_reason, task.archive_note, task.duplicate_of_id} ==
             {nil, nil, nil, nil}
  end

  # -- section 13.2, row by row ------------------------------------------------

  describe "write_board/3, section 13.2" do
    defp not_started_epic,
      do: [
        jira_epic("PROJ-1", jira_status(:todo)),
        jira_item("PROJ-2", jira_under("PROJ-1")),
        jira_item("PROJ-3", status: jira_status(:in_progress))
      ]

    test "To Do work of an epic being rewritten gets no task", context do
      run = run_of(context, not_started_epic())

      assert run |> write_board!("PROJ", context.actor) |> Map.keys() == ["PROJ-3"]
      assert [%{epic_external_key: "PROJ-1"}] = rewrites(run)
    end

    test "To Do work of an epic left in Jira gets no task", context do
      left = %{"reason" => "Ops plans in Jira", "by_id" => context.actor.id, "at" => "2026-12-13"}
      run = run_of(context, not_started_epic())
      run = %{run | options: %{"left_in_jira" => %{"PROJ-1" => left}}}

      assert run |> write_board!("PROJ", context.actor) |> Map.keys() == ["PROJ-3"]
      assert [%{status: :left_in_jira}] = rewrites(run)
    end

    defp rewrites(run), do: Rewrite |> where(run_id: ^run.id) |> Repo.all()

    test "To Do epic whose only child is cancelled is rewritten, with no empty goal", context do
      items = [
        jira_epic("PROJ-1", jira_status(:todo)),
        done("PROJ-2", "Cancelled", jira_under("PROJ-1"))
      ]

      for {closed_work, written} <- [{"recent", []}, {"none", []}, {"all", ["PROJ-2"]}] do
        run = run_of(context, items, closed_work)
        tasks = write_board!(run, "PROJ", context.actor)

        assert Map.keys(tasks) == written, closed_work
        assert [%{epic_external_key: "PROJ-1", goal_id: nil}] = rewrites(run)

        for {_key, task} <- tasks,
            do: assert({task.archive_reason, task.parent_id} == {:cancelled, nil})
      end
    end

    test "To Do sub-task of a started story goes to Backlog, open", context do
      items = [
        jira_item("PROJ-1", status: jira_status(:in_progress)),
        jira_item("PROJ-2", jira_subtask_of("PROJ-1"))
      ]

      assert %{"PROJ-2" => task} = write!(context, items)
      assert {task.column.name, task.status} == {"Backlog", :open}
      assert {task.claimed_at, task.completed_at} == {nil, nil}
      refute_archived(task)
    end

    test "In Progress with a matched assignee goes to Doing, assigned to them", context do
      task = write_started!(context, assigned_to(context.colleague))

      assert_started(task)
      assert task.assigned_to_id == context.colleague.id
      assert is_nil(task.completed_by_id)

      # An assignee has to reach the board.
      assert Repo.get_by!(BoardUser,
               board_id: task.column.board_id,
               user_id: context.colleague.id
             ).access == :modify
    end

    test "In Progress assigned to somebody outside the Organization stays unassigned",
         context do
      stranger = user_fixture()
      task = write_started!(context, assigned_to(stranger))

      assert_started(task)
      assert is_nil(task.assigned_to_id)
      refute Repo.get_by(BoardUser, user_id: stranger.id)
    end

    test "In Progress with an unmatched assignee goes to Doing, unassigned", context do
      task = write_started!(context, assignee: jira_person("Jane Doe"))

      assert_started(task)
      assert is_nil(task.assigned_to_id)
    end

    test "In Progress with no assignee goes to Doing, unassigned", context do
      task = write_started!(context, [])

      assert_started(task)
      assert is_nil(task.assigned_to_id)
    end

    defp write_started!(context, overrides) do
      item =
        jira_item("PROJ-1", [status: jira_status(:in_progress)] ++ started() ++ overrides)

      %{"PROJ-1" => task} = write!(context, [item])
      task
    end

    defp assert_started(task) do
      assert {task.column.name, task.status} == {"Doing", :in_progress}
      assert {task.claimed_at, task.claim_expires_at} == {@started, nil}
      assert is_nil(task.completed_at)
      refute_archived(task)
    end

    test "In review goes to Review, its review requested at the import time", context do
      before = DateTime.utc_now(:second)
      item = jira_item("PROJ-1", [status: jira_status(:review)] ++ started())

      assert %{"PROJ-1" => task} = write!(context, [item])
      assert {task.column.name, task.status} == {"Review", :in_progress}
      assert {task.needs_review, task.review_status} == {true, :pending}
      assert task.claimed_at == @started
      assert DateTime.compare(task.review_requested_at, before) in [:gt, :eq]
    end

    test "Done task completed_at from Jira", context do
      items = [
        done("PROJ-1", "Done", started() ++ assigned_to(context.colleague)),
        done("PROJ-2", "Fixed", assignee: jira_person("Sam Hidden")),
        done("PROJ-3", nil)
      ]

      tasks = write!(context, items)
      assert map_size(tasks) == 3

      for {_key, task} <- tasks do
        assert {task.column.name, task.status} == {"Done", :completed}
        assert task.completed_at == @resolved
        refute_archived(task)
      end

      assert tasks["PROJ-1"].claimed_at == @started
      assert tasks["PROJ-2"].claimed_at == nil

      # Completed by the assignee, when that is somebody Stride knows.
      assert tasks["PROJ-1"].completed_by_id == context.colleague.id
      assert tasks["PROJ-2"].completed_by_id == nil
    end

    test "Done task keeps claimed_at and history whatever statuses the other issues are in",
         context do
      reviewed = ~U[2026-10-10 10:00:00Z]

      story =
        done("PROJ-1", "Done",
          transitions: [
            jira_move(:todo, :in_progress, @started),
            jira_move(:in_progress, :review, reviewed),
            jira_move(:review, :done, @resolved)
          ]
        )

      for others <- [[], [:review], [:in_progress]] do
        others = for status <- others, do: jira_item("PROJ-2", status: jira_status(status))
        assert %{"PROJ-1" => task} = write!(context, [story | others])

        assert task.claimed_at == @started
        assert moves(task) == [{"Backlog", "Doing"}, {"Doing", "Review"}, {"Review", "Done"}]
      end
    end

    defp moves(task) do
      TaskHistory
      |> where(task_id: ^task.id, type: :move)
      |> order_by([h], [h.inserted_at, h.id])
      |> select([h], {h.from_column, h.to_column})
      |> Repo.all()
    end

    test "Done task reopened after its resolution date is completed at its last close", context do
      item =
        done("PROJ-1", "Done",
          resolved_at: ~U[2026-10-01 12:00:00Z],
          transitions: [
            jira_move(:todo, :done, ~U[2026-10-01 12:00:00Z]),
            jira_move(:done, :in_progress, @started),
            jira_move(:in_progress, :done, @resolved)
          ]
        )

      assert %{"PROJ-1" => task} = write!(context, [item])
      assert {task.claimed_at, task.completed_at} == {@started, @resolved}
    end

    test "Won't Do, Won't Fix, Declined and Cannot Reproduce archived won't do", context do
      resolutions = %{
        "PROJ-1" => "Won't Do",
        "PROJ-2" => "Won't Fix",
        "PROJ-3" => "Declined",
        "PROJ-4" => "Cannot Reproduce"
      }

      tasks = write!(context, for({key, resolution} <- resolutions, do: done(key, resolution)))

      for {key, resolution} <- resolutions do
        task = Map.fetch!(tasks, key)
        assert {task.column.name, task.status} == {"Done", :completed}
        assert {task.completed_at, task.archived_at} == {@resolved, imported_at(task)}
        assert task.archive_reason == :wontdo
        assert task.archive_note == "Imported: " <> resolution
        assert is_nil(task.archived_by_id)
      end
    end

    # The design names the reason `:cancelled`; "won't do" is the task's word
    # for all work that was closed without being done.
    test "Cancelled archived won't do", context do
      items = [
        done("PROJ-1", "Cancelled", started() ++ [comments: [jira_comment("Why", @resolved)]]),
        done("PROJ-2", "Done")
      ]

      assert %{"PROJ-1" => task, "PROJ-2" => live} = write!(context, items)
      assert {task.column.name, task.status} == {"Done", :completed}
      assert {task.completed_at, task.archived_at} == {@resolved, imported_at(task)}
      assert task.archive_reason == :cancelled
      assert task.archive_note == "Imported: Cancelled"

      # It keeps what a done task keeps, and comes after the live cards.
      assert task.claimed_at == @started
      assert TaskComment |> where(task_id: ^task.id) |> Repo.aggregate(:count) == 1
      assert TaskHistory |> where(task_id: ^task.id, to_column: "Doing") |> Repo.exists?()
      assert {live.position, task.position} == {0, 1}
    end

    test "Duplicate of a task on the same board archived as its duplicate", context do
      # The duplicate is staged first, so its original has no id when it is
      # inserted.
      items = [
        done("PROJ-1", "Duplicate", duplicate_of("PROJ-2")),
        jira_item("PROJ-2", status: jira_status(:in_progress))
      ]

      run = run_of(context, items)

      assert %{"PROJ-1" => task, "PROJ-2" => original} =
               write_board!(run, "PROJ", context.actor)

      assert {task.column.name, task.status} == {"Done", :completed}
      assert {task.completed_at, task.archived_at} == {@resolved, imported_at(task)}
      assert {task.archive_reason, task.duplicate_of_id} == {:duplicate, original.id}
      assert is_nil(task.archive_note)
      refute_archived(original)

      # The second update of the row is the import's, not an edit in Stride.
      assert Changes.counts(run, [task.column.board_id]).tasks_edited == 0
    end

    test "two issues that duplicate each other are both archived", context do
      items = [
        done("PROJ-1", "Duplicate", duplicate_of("PROJ-2")),
        done("PROJ-2", "Duplicate", duplicate_of("PROJ-1"))
      ]

      assert %{"PROJ-1" => one, "PROJ-2" => two} = write!(context, items)
      assert {one.archive_reason, one.duplicate_of_id} == {:duplicate, two.id}
      assert {two.archive_reason, two.duplicate_of_id} == {:duplicate, one.id}
    end

    test "Duplicate archived won't do", context do
      items = [
        # Not imported, no original named, and on a board not written yet.
        done("PROJ-1", "Duplicate", duplicate_of("PROJ-99")),
        done("PROJ-2", "Duplicate"),
        done("PROJ-3", "Duplicate", duplicate_of("OPS-1")),
        done("OPS-1", "Done")
      ]

      tasks = write!(context, items)

      for {_key, task} <- tasks do
        assert {task.column.name, task.archive_reason} == {"Done", :wontdo}
        assert {task.archived_at, task.duplicate_of_id} == {imported_at(task), nil}
      end

      assert tasks["PROJ-1"].archive_note == "Imported: duplicate of PROJ-99"
      assert tasks["PROJ-2"].archive_note == "Imported: Duplicate"
      assert tasks["PROJ-3"].archive_note == "Imported: duplicate of OPS-1"
    end

    test "Duplicate of a task on a board already written names that task", context do
      items = [
        done("PROJ-1", "Duplicate", duplicate_of("OPS-1")),
        done("OPS-1", "Done")
      ]

      run = run_of(context, items)

      assert %{"OPS-1" => original} = write_board!(run, "OPS", context.actor)
      assert %{"PROJ-1" => task} = write_board!(run, "PROJ", context.actor)

      assert {task.archive_reason, task.duplicate_of_id} == {:wontdo, nil}

      assert task.archive_note ==
               "Imported: duplicate of OPS-1 (#{original.identifier} on OPS (from Jira))"
    end

    test "Closed epic with open child not archived", context do
      items = [
        done_epic("PROJ-1", "Won't Do"),
        jira_item("PROJ-2", [status: jira_status(:in_progress)] ++ jira_under("PROJ-1")),
        done("PROJ-3", "Won't Do", jira_under("PROJ-1"))
      ]

      assert %{"PROJ-1" => goal, "PROJ-2" => open, "PROJ-3" => closed} = write!(context, items)

      assert goal.type == :goal
      assert {goal.column.name, goal.status} == {"Doing", :completed}
      assert goal.completed_at == @epic_resolved
      refute_archived(goal)
      refute_archived(open)
      assert closed.archive_reason == :wontdo
      assert {open.parent_id, closed.parent_id} == {goal.id, goal.id}
    end

    test "A status named Blocked, or a Flagged issue, goes to the column of its category " <>
           "with the label blocked",
         context do
      blocked = %{id: "8", name: "Blocked", category: :in_progress}
      flag = %{name: "Flagged", type: "array", value: [%{"value" => "Impediment"}]}

      items = [
        jira_item("PROJ-1", status: blocked),
        jira_item("PROJ-2",
          status: jira_status(:review),
          fields: %{"customfield_10021" => flag}
        )
      ]

      assert %{"PROJ-1" => named, "PROJ-2" => flagged} = write!(context, items)
      assert {named.column.name, named.status} == {"Doing", :in_progress}
      assert label_names(named) == ["blocked", "jira-status: Blocked"]
      assert {flagged.column.name, flagged.status} == {"Review", :in_progress}
      assert "blocked" in label_names(flagged)
    end
  end

  describe "write_board/3 goals" do
    test "Goal completed_at from Jira", context do
      items = [
        done_epic("PROJ-1", "Done", assigned_to(context.colleague)),
        done("PROJ-2", "Done", jira_under("PROJ-1"))
      ]

      assert %{"PROJ-1" => goal, "PROJ-2" => child} = write!(context, items)

      assert {goal.type, goal.column.name, goal.status} == {:goal, "Done", :completed}
      # Its own time: not its child's, and not the import's.
      assert goal.completed_at == @epic_resolved
      assert child.completed_at == @resolved
      assert {goal.assigned_to_id, goal.completed_by_id} == {context.colleague.id, nil}
      refute_archived(goal)
    end

    test "a done epic whose children are all cancelled stays in Done", context do
      items = [
        done_epic("PROJ-1", "Done"),
        done("PROJ-2", "Cancelled", jira_under("PROJ-1")),
        done("PROJ-3", "Won't Do", jira_under("PROJ-1"))
      ]

      assert %{"PROJ-1" => goal} = tasks = write!(context, items)

      assert {goal.column.name, goal.status} == {"Done", :completed}
      assert goal.completed_at == @epic_resolved
      refute_archived(goal)

      assert {tasks["PROJ-2"].archive_reason, tasks["PROJ-3"].archive_reason} ==
               {:cancelled, :wontdo}

      assert {tasks["PROJ-2"].parent_id, tasks["PROJ-3"].parent_id} == {goal.id, goal.id}
    end

    test "a cancelled epic with nothing alive under it is archived with its children",
         context do
      items = [
        done_epic("PROJ-1", "Cancelled"),
        done("PROJ-2", "Won't Do", jira_under("PROJ-1"))
      ]

      assert %{"PROJ-1" => goal, "PROJ-2" => child} = write!(context, items)
      assert {goal.column.name, goal.archive_reason} == {"Done", :cancelled}
      assert {goal.completed_at, goal.archived_at} == {@epic_resolved, imported_at(goal)}
      assert child.archived_at == goal.archived_at
      assert {child.archive_reason, child.parent_id} == {:wontdo, goal.id}
    end
  end

  describe "write_board/3, section 6.2" do
    test "only a run of all done work writes what was closed without being done", context do
      items = [
        done_epic("PROJ-1", "Cancelled"),
        done("PROJ-2", "Won't Do", jira_under("PROJ-1")),
        done("PROJ-3", "Duplicate", duplicate_of("PROJ-4")),
        done("PROJ-4", "Done")
      ]

      assert context |> write!(items, "recent") |> Map.keys() == ["PROJ-4"]
    end
  end

  test "No notification, email, push or webhook job enqueued", context do
    items = [
      done_epic("PROJ-1", "Done"),
      done("PROJ-2", "Done", jira_under("PROJ-1") ++ assigned_to(context.colleague)),
      done("PROJ-3", "Cancelled"),
      done("PROJ-4", "Duplicate", duplicate_of("PROJ-2")),
      jira_item("PROJ-5", status: jira_status(:review))
    ]

    assert map_size(write!(context, items)) == 5

    for worker <- @silent_workers, do: refute_enqueued(worker: worker)
    assert all_enqueued() == []
    assert Repo.aggregate(DecisionAction, :count) == 0
    assert Repo.aggregate(Notification, :count) == 0
  end
end
