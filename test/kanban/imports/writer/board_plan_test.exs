defmodule Kanban.Imports.Writer.BoardPlanTest do
  use ExUnit.Case, async: true

  import Kanban.ImportsFixtures

  alias Kanban.Imports.Planner
  alias Kanban.Imports.Run
  alias Kanban.Imports.Writer.BoardPlan

  defp mapped(items) do
    run = %Run{id: 1, status: :importing, options: %{}}
    Planner.map_run(run, staged_items(run, items))
  end

  defp plan(items \\ jira_board_items(), key \\ "STRA") do
    {:ok, plan} = items |> mapped() |> BoardPlan.build(key)
    plan
  end

  defp entry(plan, key), do: Enum.find(plan.goals ++ plan.tasks, &(&1.external_key == key))

  describe "build/2" do
    test "keeps the goals and tasks placed on the container" do
      plan = plan()

      assert plan.container_key == "STRA"
      assert plan.board_name == "STRA (from Jira)"
      assert Enum.map(plan.goals, & &1.external_key) == ~w(STRA-10 STRA-20)

      assert Enum.map(plan.tasks, & &1.external_key) ==
               ~w(STRA-11 STRA-13 STRA-14 STRA-21 STRA-30 STRA-40 STRA-41 STRA-42)

      assert [%{external_key: "OPS-3"}] = plan(jira_board_items(), "OPS").tasks
    end

    test "keeps the assignee of each goal and task" do
      jane = jira_person("Jane")
      doing = jira_status(:in_progress)

      plan =
        plan([
          jira_epic("STRA-10", doing, assignee: jane),
          jira_item("STRA-11", [status: doing, assignee: jane] ++ jira_under("STRA-10")),
          jira_item("STRA-12", status: doing)
        ])

      assert entry(plan, "STRA-10").assignee.account_id == jane.account_id
      assert entry(plan, "STRA-11").assignee.account_id == jane.account_id
      assert entry(plan, "STRA-12").assignee == nil
    end

    test "places goals by their children and keeps their own status" do
      plan = plan()

      assert entry(plan, "STRA-10").column == "Backlog"
      assert entry(plan, "STRA-10").attrs.status == :in_progress
      assert entry(plan, "STRA-20").column == "Done"
    end

    test "puts each task under the goal above it, keeping a sub-task's story" do
      plan = plan()

      assert entry(plan, "STRA-11").goal_external_id == "id-STRA-10"
      assert entry(plan, "STRA-13").goal_external_id == "id-STRA-10"
      assert entry(plan, "STRA-13").unmapped["parent_key"] == "STRA-11"
      refute Map.has_key?(entry(plan, "STRA-11").unmapped, "parent_key")
      assert entry(plan, "STRA-30").goal_external_id == nil
    end

    test "a sub-task whose story is rewritten stays under its epic's goal" do
      # STRA-12 has not started, so it is rewritten and not on the board, but
      # its done and started sub-tasks are. STRA-99 is not staged.
      items = [
        jira_epic("STRA-10", jira_status(:todo)),
        jira_item("STRA-12", jira_under("STRA-10")),
        jira_item("STRA-13", [status: jira_status(:done)] ++ jira_subtask_of("STRA-12")),
        jira_item(
          "STRA-14",
          [status: jira_status(:in_progress)] ++ jira_subtask_of("STRA-12")
        ),
        jira_item("STRA-15", [status: jira_status(:done)] ++ jira_subtask_of("STRA-99"))
      ]

      plan = plan(items)

      assert Enum.map(plan.tasks, & &1.external_key) == ~w(STRA-13 STRA-14 STRA-15)
      assert entry(plan, "STRA-13").goal_external_id == "id-STRA-10"
      assert entry(plan, "STRA-14").goal_external_id == "id-STRA-10"
      assert entry(plan, "STRA-15").goal_external_id == nil
      # The goal's column comes from those sub-tasks too: with none counted it
      # would fall back to the epic's own.
      assert entry(plan, "STRA-10").column == "Doing"
      assert entry(plan, "STRA-13").unmapped["parent_key"] == "STRA-12"
    end

    test "a child on another board loses its goal" do
      items = [
        jira_epic("STRA-10", jira_status(:in_progress)),
        jira_item("STRA-11", [status: jira_status(:in_progress)] ++ jira_under("STRA-10")),
        jira_item("STRA-12", [status: jira_status(:in_progress)] ++ jira_under("STRA-10")),
        jira_item(
          "OPS-1",
          [status: jira_status(:in_progress), container_ref: "OPS"] ++ jira_under("STRA-10")
        )
      ]

      ops = entry(plan(items, "OPS"), "OPS-1")
      assert ops.goal_external_id == nil
      assert ops.unmapped["parent_key"] == "STRA-10"
    end

    test "numbers archived entries after the live ones, keeping the entries' order" do
      done = [status: jira_status(:done), resolved_at: ~U[2026-11-02 10:00:00Z]]

      items = [
        jira_epic("STRA-1", jira_status(:done), [resolution: "Cancelled"] ++ tl(done)),
        jira_item("STRA-2", [resolution: "Won't Do"] ++ done),
        jira_epic("STRA-3", jira_status(:done), tl(done)),
        jira_item("STRA-4", done)
      ]

      scope = %{"projects" => ["STRA"], "epics" => [], "closed_work" => "all"}
      run = %Run{id: 1, status: :importing, options: %{}, scope: scope}
      {:ok, plan} = run |> Planner.map_run(staged_items(run, items)) |> BoardPlan.build("STRA")

      assert Enum.map(plan.goals, &{&1.external_key, &1.position}) ==
               [{"STRA-1", 2}, {"STRA-3", 0}]

      assert Enum.map(plan.tasks, &{&1.external_key, &1.position}) ==
               [{"STRA-2", 3}, {"STRA-4", 1}]

      assert entry(plan, "STRA-2").archive.reason == :wontdo
      assert entry(plan, "STRA-4").archive == nil
    end

    test "numbers positions from 0 in each column, goals first" do
      plan = plan()

      for {_column, entries} <- Enum.group_by(plan.goals ++ plan.tasks, & &1.column) do
        assert entries |> Enum.map(& &1.position) |> Enum.sort() ==
                 Enum.to_list(0..(length(entries) - 1))
      end

      assert entry(plan, "STRA-10").position == 0
      assert entry(plan, "STRA-13").position == 1
    end

    test "holds each label once, the first name winning, and the keys per entry" do
      plan = plan()

      names = Enum.map(plan.labels, & &1.name)
      assert "Backend" in names
      refute "backend" in names
      assert names == Enum.uniq_by(names, &String.downcase/1)
      assert "backend" in entry(plan, "STRA-13").label_keys
    end

    test "keeps the dependencies on this board, with :blocked set and the cycle broken" do
      plan = plan()

      assert plan.dependencies == %{
               "id-STRA-13" => ["id-STRA-11"],
               "id-STRA-14" => ["id-STRA-21"],
               "id-STRA-41" => ["id-STRA-40"],
               "id-STRA-42" => ["id-STRA-41"]
             }

      assert entry(plan, "STRA-13").attrs.status == :blocked
      assert entry(plan, "STRA-14").attrs.status == :open
    end

    test "the first name and colour of a label win when two issues differ" do
      mapped = mapped(jira_board_items())

      recolour = fn
        %{external_key: "STRA-13"} = result ->
          %{result | labels: Enum.map(result.labels, &%{&1 | name: "BACKEND", color: "red"})}

        result ->
          result
      end

      {:ok, plan} =
        BoardPlan.build(%{mapped | results: Enum.map(mapped.results, recolour)}, "STRA")

      assert [%{name: "Backend"}] = Enum.filter(plan.labels, &(&1.key == "backend"))
      assert plan.labels == Enum.uniq_by(plan.labels, & &1.key)
    end

    test "leaves another board's dependencies out" do
      assert plan(jira_board_items(), "OPS").dependencies == %{}
    end

    test "refuses a run with an issue it cannot decode" do
      run = %Run{id: 1, status: :importing, options: %{}}
      [first | rest] = staged_items(run, jira_board_items())
      staged = [%{first | data: %{"kind" => "issue"}} | rest]

      assert run |> Planner.map_run(staged) |> BoardPlan.build("STRA") ==
               {:error, :not_importable}
    end

    test "returns :nothing_to_write for a container with nothing on it" do
      assert jira_board_items() |> mapped() |> BoardPlan.build("NONE") ==
               {:error, :nothing_to_write}
    end
  end

  describe "board_name/1" do
    test "names the board after its project and keeps it within 50 characters" do
      assert BoardPlan.board_name("PAY") == "PAY (from Jira)"
      assert "A" |> String.duplicate(60) |> BoardPlan.board_name() |> String.length() == 50
    end
  end
end
