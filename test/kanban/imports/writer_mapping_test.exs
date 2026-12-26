defmodule Kanban.Imports.WriterMappingTest do
  @moduledoc """
  What Import writes under a mapping an org-admin changed, from the stored
  mapping to the board, and that the preview counts the same.
  """
  use Kanban.DataCase, async: true

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Planner
  alias Kanban.Imports.Staging
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Writer
  alias Kanban.Labels.Label
  alias Kanban.Tasks.Task

  @started ~U[2026-10-02 10:00:00Z]
  @moved ~U[2026-10-07 10:00:00Z]
  @resolved ~U[2026-11-02 10:00:00Z]

  setup do
    organization = organization_fixture()
    actor = user_fixture()
    organization_member_fixture(organization, actor, :org_admin)
    workspace = org_workspace_fixture(organization)

    %{actor: actor, workspace: workspace, connection: connection_fixture(workspace, actor)}
  end

  defp run_of(ctx, items, changes) do
    mapping = struct!(Mapping, changes)

    run =
      run_fixture(ctx.workspace, %{
        status: :importing,
        connection_id: ctx.connection.id,
        created_by_id: ctx.actor.id,
        scope: %{"projects" => ["PROJ"], "epics" => [], "closed_work" => "all"},
        mapping: Mapping.to_stored(mapping),
        mapping_version: 1
      })

    stage_full_items(run, items)
    run
  end

  defp write!(ctx, items, changes) do
    run = run_of(ctx, items, changes)
    [planned] = Planner.plan(run, Staging.plan_items(run)).boards
    {:ok, %{board: board}} = Writer.write_board(run, "PROJ", ctx.actor)
    tasks = tasks_of(board)

    # The preview and the board agree.
    goals = Enum.count(tasks, fn {_key, task} -> task.type == :goal end)
    assert {planned.goals, planned.tasks} == {goals, map_size(tasks) - goals}
    {board, tasks}
  end

  defp tasks_of(board) do
    from(l in TaskLink, where: l.board_id == ^board.id, join: t in Task, on: t.id == l.task_id)
    |> select([l, t], {l.key, t})
    |> Repo.all()
    |> Map.new(fn {key, task} -> {key, Repo.preload(task, [:column, :labels])} end)
  end

  test "a story with sub-tasks is written as a goal holding them, placed by them", ctx do
    items = [
      jira_item("PROJ-1", status: jira_status(:in_progress)),
      jira_item("PROJ-2", [status: jira_status(:review)] ++ jira_subtask_of("PROJ-1")),
      jira_item("PROJ-3", [status: jira_status(:review)] ++ jira_subtask_of("PROJ-1"))
    ]

    {_board, tasks} = write!(ctx, items, stories_as_goals: true)
    goal = tasks["PROJ-1"]

    assert {goal.type, goal.parent_id, goal.column.name} == {:goal, nil, "Review"}
    assert tasks["PROJ-2"].parent_id == goal.id
    assert tasks["PROJ-3"].parent_id == goal.id
  end

  test "with the choice off the story is a task beside its sub-tasks", ctx do
    items = [
      jira_item("PROJ-1", status: jira_status(:in_progress)),
      jira_item("PROJ-2", [status: jira_status(:in_progress)] ++ jira_subtask_of("PROJ-1"))
    ]

    {_board, tasks} = write!(ctx, items, types: %{"Sub-task" => "defect"})

    assert {tasks["PROJ-1"].type, tasks["PROJ-2"].type} == {:work, :defect}
    assert tasks["PROJ-2"].parent_id == nil
  end

  test "labels merged into one are written once, and once on a task that had both", ctx do
    doing = jira_status(:in_progress)

    items = [
      jira_item("PROJ-1", status: doing, labels: ["api", "Backend"]),
      jira_item("PROJ-2", status: doing, labels: ["api"])
    ]

    {board, tasks} =
      write!(ctx, items,
        labels: %{
          "api" => %{"into" => "backend"},
          "backend" => %{"name" => "Server", "color" => "teal"}
        }
      )

    assert [%{name: "Server", color: :teal} = label] =
             Label
             |> where([l], l.board_id == ^board.id and not like(l.name, "jira-status:%"))
             |> Repo.all()

    for {_key, task} <- tasks,
        do: assert(Enum.count(task.labels, &(&1.id == label.id)) == 1)
  end

  test "a status mapped to Done completes its issues when they entered it", ctx do
    review = jira_status(:review)

    items = [
      jira_item("PROJ-1",
        status: review,
        updated_at: ~U[2026-12-01 10:00:00Z],
        transitions: [
          jira_move(:todo, :in_progress, @started),
          jira_move(:in_progress, :review, @moved)
        ]
      )
    ]

    {_board, %{"PROJ-1" => task}} =
      write!(ctx, items, statuses: %{review.id => %{"column" => "Done"}})

    assert {task.column.name, task.status} == {"Done", :completed}
    assert DateTime.compare(task.completed_at, @moved) == :eq
  end

  test "a done status mapped to another column leaves its issues open there", ctx do
    items = [
      jira_item("PROJ-1",
        status: jira_status(:done),
        resolution: "Won't Do",
        resolved_at: @resolved
      )
    ]

    {_board, %{"PROJ-1" => task}} =
      write!(ctx, items, statuses: %{"5" => %{"column" => "Doing"}})

    assert {task.column.name, task.status} == {"Doing", :in_progress}
    assert {task.completed_at, task.archived_at} == {nil, nil}
  end
end
