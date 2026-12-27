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
  alias Kanban.Imports.Paths
  alias Kanban.Imports.Planner
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Run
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

  describe "an epic over one issue closed without being done, in a status mapped to Done" do
    @declined %{id: "8", name: "Declined", category: :in_progress}

    defp declined_items(overrides) do
      [
        jira_epic("PROJ-1", jira_status(:todo)),
        jira_item(
          "PROJ-2",
          [status: @declined, resolution: "Won't Do", resolved_at: @resolved] ++
            jira_under("PROJ-1") ++ overrides
        )
      ]
    end

    # Each way the staged issues are read has to split them the same.
    defp rows_of(run) do
      loads = [Staging.plan_items(run), Staging.split_items(run), Staging.mapping_items(run)]
      [rows] = loads |> Enum.map(&Paths.split_rows(run, &1)) |> Enum.uniq_by(&placed/1)
      placed(rows)
    end

    defp placed(rows), do: Enum.map(rows, &{&1.epic_key, &1.path, &1.import, &1.rewrite})

    test "is offered for the rewrite, not written as an empty goal", ctx do
      changes = [statuses: %{"8" => %{"column" => "Done"}}]
      {_board, tasks} = write!(ctx, declined_items([]), changes)

      assert Map.keys(tasks) == ["PROJ-2"]
      assert tasks["PROJ-2"].archived_at
      assert [%Rewrite{epic_external_key: "PROJ-1", run_id: run_id}] = Repo.all(Rewrite)

      assert rows_of(Repo.get!(Run, run_id)) == [{"PROJ-1", :rewrite, ["PROJ-2"], ["PROJ-1"]}]
    end

    test "comes along as its goal when the issue was reopened since", ctx do
      status = jira_status(:done)

      reopened = %{
        jira_move(:done, :in_progress, DateTime.add(@resolved, 1, :day))
        | to: @declined.name,
          to_id: @declined.id,
          from: status.name
      }

      items = declined_items(transitions: [reopened])
      {_board, tasks} = write!(ctx, items, statuses: %{"8" => %{"column" => "Done"}})

      assert Map.keys(tasks) == ["PROJ-1", "PROJ-2"]
      assert tasks["PROJ-2"].parent_id == tasks["PROJ-1"].id
      assert tasks["PROJ-2"].archived_at == nil

      run = run_of(ctx, items, statuses: %{"8" => %{"column" => "Done"}})
      assert rows_of(run) == [{"PROJ-1", :import, ["PROJ-1", "PROJ-2"], []}]
    end
  end
end
