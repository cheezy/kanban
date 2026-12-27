defmodule Kanban.Imports.Rewrite.DraftTest do
  # No DataCase and no sandbox: validation reads and writes no row, so any
  # Repo call here would fail the test.
  use ExUnit.Case, async: true

  import Kanban.ImportsFixtures, only: [jira_item: 1, jira_item: 2, jira_blocks: 1]

  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Bundle
  alias Kanban.Imports.Rewrite.Draft
  alias Kanban.Imports.Rewrite.Draft.Credentials
  alias Kanban.Imports.Rewrite.Draft.Graph
  alias Kanban.Imports.Rewrite.Draft.Shape

  doctest Draft
  doctest Credentials
  doctest Graph
  doctest Shape

  # Fake tokens, built at run time so no literal token is in the source.
  defp github_token, do: "ghp_" <> String.duplicate("b", 24)
  defp atlassian_token, do: "ATATT3x" <> String.duplicate("Fk9_", 45)

  # PAY-1 blocks PAY-2; PAY-3 has no link.
  defp bundle do
    Bundle.build(
      [jira_item("PAY-1", links: [jira_blocks("PAY-2")]), jira_item("PAY-2"), jira_item("PAY-3")],
      []
    )
  end

  defp rewrite(overrides \\ []) do
    %{bytes: bytes, sha256: sha256} = bundle()
    struct!(%Rewrite{bundle_json: bytes, bundle_sha256: sha256, goal_id: nil}, overrides)
  end

  defp task(attrs \\ %{}),
    do: Map.merge(%{"title" => "A task", "type" => "work", "priority" => "medium"}, attrs)

  defp covers(index, keys),
    do: %{
      "task_index" => index,
      "covers" => Enum.map(keys, &%{"key" => &1, "ids" => []}),
      "files" => []
    }

  # A goal with `tasks`, task i covering the keys at `keys` position i.
  defp params(tasks, keys \\ nil) do
    keys = keys || Enum.map(tasks, fn _task -> [] end)

    %{
      "bundle_sha256" => bundle().sha256,
      "goals" => [%{"title" => "Payments", "priority" => "high", "tasks" => tasks}],
      "coverage_map" => %{
        "tasks" => keys |> Enum.with_index() |> Enum.map(fn {k, i} -> covers(i, k) end),
        "dropped" => [],
        "files_not_needed" => []
      },
      "download_results" => [%{"file_id" => 7, "result" => "downloaded"}]
    }
  end

  defp put_task(params, index, task),
    do: update_in(params, ["goals", Access.at(0), "tasks"], &List.replace_at(&1, index, task))

  defp errors(rewrite \\ rewrite(), params) do
    assert {:error, {:invalid_draft, errors}} = Draft.validate(rewrite, params)
    errors
  end

  defp fields(errors), do: Enum.map(errors, & &1.field)

  describe "validate/2: a valid draft" do
    test "Valid draft passes" do
      tasks = [task(), task(%{"dependencies" => [0]}), task(%{"dependencies" => [0, 1, 1]})]
      params = params(tasks, [["PAY-1"], ["PAY-2"], ["PAY-3"]])

      assert {:ok, %Draft{} = draft} = Draft.validate(rewrite(), params)

      assert draft.goal == %{"title" => "Payments", "priority" => "high", "type" => "goal"}
      assert draft.tasks == tasks
      assert draft.bundle_sha256 == bundle().sha256
      assert draft.coverage_map == params["coverage_map"]
      assert draft.download_results == params["download_results"]
      # PAY-1 blocks PAY-2, so the task covering PAY-2 depends on PAY-1's.
      assert draft.jira_dependencies == [{1, 0}]
    end

    test "the draft returned holds no server-controlled key" do
      server = %{"identifier" => "W1", "column_id" => 9, "parent_id" => 3, "created_by_id" => 1}

      params =
        [task(server)]
        |> params()
        |> update_in(["goals", Access.at(0)], &Map.merge(&1, Map.put(server, "type", "work")))

      assert {:ok, %Draft{goal: goal, tasks: [task]}} = Draft.validate(rewrite(), params)

      assert goal == %{"title" => "Payments", "priority" => "high", "type" => "goal"}
      assert task == task()
    end

    test "unknown keys such as the reviewer's findings are left to the caller" do
      params = [task()] |> params() |> Map.put("reviewer_findings", [%{"note" => "fine"}])
      assert {:ok, %Draft{}} = Draft.validate(rewrite(), params)
    end
  end

  describe "validate/2: the size cap" do
    test "Over 200 tasks refused" do
      over = task() |> List.duplicate(Draft.max_tasks() + 1) |> params()
      assert Draft.validate(rewrite(), over) == {:error, :draft_too_large}

      at_cap = task() |> List.duplicate(Draft.max_tasks()) |> params()
      assert {:ok, %Draft{tasks: tasks}} = Draft.validate(rewrite(), at_cap)
      assert length(tasks) == 200
    end

    test "more than 2 MiB of JSON is refused" do
      big = task(%{"description" => "a" |> String.duplicate(Draft.max_bytes())})
      assert Draft.validate(rewrite(), params([big])) == {:error, :draft_too_large}
    end

    test "tasks across two goals count toward the cap" do
      goals = [
        %{"title" => "A", "tasks" => List.duplicate(task(), 101)},
        %{"title" => "B", "tasks" => List.duplicate(task(), 100)}
      ]

      params = [] |> params() |> Map.put("goals", goals)

      assert Draft.validate(rewrite(), params) == {:error, :draft_too_large}
    end

    test "too large wins over a stale hash" do
      params = task() |> List.duplicate(201) |> params() |> Map.put("bundle_sha256", "0")
      assert Draft.validate(rewrite(), params) == {:error, :draft_too_large}
    end
  end

  describe "validate/2: the bundle hash" do
    test "Stale hash refused" do
      stale = [task()] |> params() |> Map.put("bundle_sha256", String.duplicate("0", 64))
      assert Draft.validate(rewrite(), stale) == {:error, :stale_bundle}
    end

    test "a rewrite with no bundle yet refuses any hash as stale" do
      rewrite = rewrite(bundle_sha256: nil)
      assert Draft.validate(rewrite, params([task()])) == {:error, :stale_bundle}
    end

    test "stale wins over an invalid task" do
      params = [task(%{"title" => ""})] |> params() |> Map.put("bundle_sha256", "0")
      assert Draft.validate(rewrite(), params) == {:error, :stale_bundle}
    end

    test "a draft that does not name the note it must answer is stale" do
      rewrite = rewrite(send_back_note: "Split it")
      named = &([&1] |> params() |> Map.put("send_back_note_sha256", &2))

      for wrong <- [nil, "", 7, Rewrite.sha256_hex("Split it ")],
          do: assert(Draft.validate(rewrite, named.(task(), wrong)) == {:error, :stale_note})

      assert Draft.validate(rewrite, params([task()])) == {:error, :stale_note}

      assert {:ok, _draft} =
               Draft.validate(rewrite, named.(task(), Rewrite.sha256_hex("Split it")))

      # The note wins over an invalid task, and the bundle over the note.
      assert Draft.validate(rewrite, params([task(%{"title" => ""})])) == {:error, :stale_note}
      stale = [task()] |> params() |> Map.put("bundle_sha256", "0")
      assert Draft.validate(rewrite, stale) == {:error, :stale_bundle}
    end

    test "a missing hash is an error, not stale" do
      errors = [task()] |> params() |> Map.delete("bundle_sha256") |> errors()
      assert [%{index: nil, field: "bundle_sha256", message: "is required" <> _}] = errors
    end
  end

  describe "validate/2: each task through its changeset" do
    test "Invalid task refused with field errors" do
      params =
        put_task(params([task(), task()]), 1, task(%{"title" => "", "priority" => "urgent"}))

      assert errors(params) == [
               %{index: 1, field: "goals[0].tasks[1].priority", message: "is invalid"},
               %{index: 1, field: "goals[0].tasks[1].title", message: "can't be blank"}
             ]
    end

    test "an embedded row's error names its position" do
      step = %{"step_type" => "dance", "step_text" => "Run it", "position" => 0}
      errors = errors(params([task(%{"verification_steps" => [step]})]))

      assert [%{index: 0, field: "goals[0].tasks[0].verification_steps[0].step_type"}] = errors
    end

    test "a goal or a nested task inside the goal is refused" do
      params = params([task(%{"type" => "goal"}), task(%{"tasks" => [task()]})])
      errors = errors(params)

      assert %{index: 0, field: "goals[0].tasks[0].type"} =
               Enum.find(errors, &(&1.field == "goals[0].tasks[0].type"))

      assert %{index: 1, field: "goals[0].tasks[1].tasks"} =
               Enum.find(errors, &(&1.field == "goals[0].tasks[1].tasks"))
    end

    test "a task that is not an object is refused" do
      assert [%{index: 0, field: "goals[0].tasks[0]", message: "must be an object"}] =
               errors(params(["not a task"], [[]]))
    end

    test "labels must be a list of names" do
      assert [%{index: 0, field: "goals[0].tasks[0].labels"}] =
               errors(params([task(%{"labels" => [1]})]))
    end

    test "server-controlled fields are ignored, never an error" do
      task =
        task(%{"identifier" => 12, "position" => "x", "column_id" => "y", "parent_id" => "z"})

      assert {:ok, %Draft{}} = Draft.validate(rewrite(), params([task]))
    end

    test "the goal goes through its changeset too" do
      params = update_in(params([task()]), ["goals", Access.at(0)], &Map.put(&1, "title", ""))
      assert [%{index: nil, field: "goals[0].title", message: "can't be blank"}] = errors(params)
    end

    test "the goal depends on no task" do
      params =
        update_in(params([task()]), ["goals", Access.at(0)], &Map.put(&1, "dependencies", [0]))

      assert [%{index: nil, field: "goals[0].dependencies"}] = errors(params)
    end
  end

  describe "validate/2: index dependencies" do
    test "Out-of-range and self dependency refused" do
      tasks = [
        task(%{"dependencies" => [3]}),
        task(%{"dependencies" => [-1, 1]}),
        task(%{"dependencies" => ["W12", 1.0]})
      ]

      assert errors(params(tasks)) == [
               %{
                 index: 0,
                 field: "goals[0].tasks[0].dependencies[0]",
                 message: "must be the index of another task in the draft, from 0 to 2"
               },
               %{
                 index: 1,
                 field: "goals[0].tasks[1].dependencies[0]",
                 message: "must be the index of another task in the draft, from 0 to 2"
               },
               %{
                 index: 1,
                 field: "goals[0].tasks[1].dependencies[1]",
                 message: "cannot depend on itself"
               },
               %{
                 index: 2,
                 field: "goals[0].tasks[2].dependencies[0]",
                 message: "must be the index of another task in the draft, from 0 to 2"
               },
               %{
                 index: 2,
                 field: "goals[0].tasks[2].dependencies[1]",
                 message: "must be the index of another task in the draft, from 0 to 2"
               }
             ]
    end

    test "dependencies that are not a list are refused" do
      assert [%{index: 0, field: "goals[0].tasks[0].dependencies"}] =
               errors(params([task(%{"dependencies" => 0})]))
    end
  end

  describe "validate/2: cycles" do
    test "Cycle within the draft and with Jira links refused" do
      within = params([task(%{"dependencies" => [1]}), task(%{"dependencies" => [0]})])

      assert errors(within) == [
               %{
                 index: 0,
                 field: "goals[0].tasks",
                 message: "tasks 0 and 1 depend on each other in a cycle"
               }
             ]

      # Task 0 depends on task 1, and PAY-1 (task 0) blocks PAY-2 (task 1).
      with_jira = params([task(%{"dependencies" => [1]}), task()], [["PAY-1"], ["PAY-2"]])

      assert [%{index: 0, field: "goals[0].tasks", message: message}] = errors(with_jira)

      assert message ==
               "tasks 0 and 1 depend on each other in a cycle, " <>
                 "counting the dependencies Jira blocks links add at sign-off"
    end

    test "the same dependency with no Jira link between the tasks passes" do
      params = params([task(%{"dependencies" => [1]}), task()], [["PAY-1"], ["PAY-3"]])
      assert {:ok, %Draft{jira_dependencies: []}} = Draft.validate(rewrite(), params)
    end

    test "an inward link is read from the blocked side" do
      %{bytes: bytes, sha256: sha256} =
        Bundle.build(
          [
            jira_item("PAY-1"),
            jira_item("PAY-2", links: [%{jira_blocks("PAY-1") | direction: :inward}])
          ],
          []
        )

      rewrite = rewrite(bundle_json: bytes, bundle_sha256: sha256)

      params =
        [task(%{"dependencies" => [1]}), task()]
        |> params([["PAY-1"], ["PAY-2"]])
        |> Map.put("bundle_sha256", sha256)

      assert [%{field: "goals[0].tasks"}] = errors(rewrite, params)
    end

    test "a coverage index outside the draft's tasks places no link" do
      coverage = %{
        "tasks" => [
          %{"task_index" => 0, "covers" => [%{"key" => "PAY-1"}]},
          %{"task_index" => 1, "covers" => [%{"key" => "PAY-2"}]},
          %{"task_index" => 5, "covers" => [%{"key" => "PAY-2"}]},
          %{"task_index" => "1", "covers" => [%{"key" => "PAY-2"}]}
        ]
      }

      assert Graph.jira_edges(bundle().bytes, coverage, 2) == [{1, 0}]
      assert Graph.jira_edges(bundle().bytes, coverage, 0) == []
    end

    test "one task covering both ends of a link is not a cycle" do
      params = params([task()], [["PAY-1", "PAY-2"]])
      assert {:ok, %Draft{jira_dependencies: []}} = Draft.validate(rewrite(), params)
    end

    test "a longer cycle names every task in it" do
      tasks = [
        task(%{"dependencies" => [2]}),
        task(%{"dependencies" => [0]}),
        task(%{"dependencies" => [1]}),
        task()
      ]

      assert [%{message: "tasks 0, 1 and 2 depend on each other in a cycle"}] =
               errors(params(tasks))
    end
  end

  describe "validate/2: credentials" do
    test "Credential-shaped value refused" do
      github = github_token()
      atlassian = atlassian_token()

      params =
        params([
          task(%{"description" => "use #{github} to push"}),
          task(%{"testing_strategy" => %{"unit_tests" => ["token #{atlassian}"]}})
        ])
        |> put_in(["coverage_map", "dropped"], [%{"key" => "PAY-3", "reason" => github}])
        |> Map.put("reviewer_findings", %{github => "a key named like a token"})

      result = Draft.validate(rewrite(), params)
      assert {:error, {:invalid_draft, errors}} = result

      assert fields(errors) == [
               "coverage_map.dropped[0].reason",
               "goals[0].tasks[0].description",
               "goals[0].tasks[1].testing_strategy.unit_tests[0]",
               "reviewer_findings.[key]"
             ]

      assert Enum.map(errors, & &1.index) == [nil, 0, 1, nil]
      assert Enum.all?(errors, &(&1.message =~ "looks like a credential"))
      refute inspect(result) =~ github
      refute inspect(result) =~ atlassian
    end

    test "a changeset message never quotes the draft" do
      token = github_token()

      tasks = [
        task(%{"required_capabilities" => [token]}),
        task(%{"testing_strategy" => %{token => 1}}),
        task(%{"required_capabilities" => ["juggling"]})
      ]

      result = Draft.validate(rewrite(), params(tasks))
      assert {:error, {:invalid_draft, errors}} = result

      assert Enum.map(errors, &{&1.field, &1.message}) == [
               {"goals[0].tasks[0].required_capabilities[0]",
                "looks like a credential; remove it and submit the draft again"},
               {"goals[0].tasks[1].testing_strategy.[key]",
                "looks like a credential; remove it and submit the draft again"},
               {"goals[0].tasks[0].required_capabilities", "must list only known capabilities"},
               {"goals[0].tasks[1].testing_strategy",
                "all values must be strings or arrays of strings"},
               {"goals[0].tasks[2].required_capabilities", "must list only known capabilities"}
             ]

      refute inspect(result) =~ token
      refute inspect(result) =~ "juggling"
    end

    test "a deeply nested value is still found" do
      nested = Enum.reduce(1..200, github_token(), fn _level, acc -> %{"x" => [acc]} end)
      params = [task()] |> params() |> Map.put("reviewer_findings", nested)

      assert [%{field: "reviewer_findings" <> _}] = errors(params)
    end
  end

  describe "validate/2: a split epic" do
    setup do
      params =
        params([task()])
        |> update_in(["goals", Access.at(0)], fn goal ->
          Map.merge(goal, %{"title" => "", "type" => "work", "priority" => "bogus"})
        end)

      %{params: params}
    end

    test "the goal's fields are ignored when the goal exists", %{params: params} do
      rewrite = rewrite(goal_id: 42)
      assert {:ok, %Draft{goal: nil, tasks: [_task]}} = Draft.validate(rewrite, params)
    end

    test "the same goal fields are refused when the goal is new", %{params: params} do
      assert ["goals[0].priority", "goals[0].title"] = params |> errors() |> fields()
    end

    test "an ignored goal field is still scanned for credentials", %{params: params} do
      params =
        update_in(params, ["goals", Access.at(0)], &Map.put(&1, "description", github_token()))

      assert [%{field: "goals[0].description"}] = errors(rewrite(goal_id: 42), params)
    end
  end

  describe "validate/2: the draft's shape" do
    test "goals must hold exactly one goal with at least one task" do
      assert [%{field: "goals"}] = [task()] |> params() |> Map.delete("goals") |> errors()

      two = [task()] |> params() |> Map.update!("goals", &(&1 ++ &1))
      assert [%{field: "goals"}] = errors(two)

      assert [%{field: "goals[0].tasks"}] = [] |> params([]) |> errors()
    end

    test "a coverage task index must name a task" do
      params = [task()] |> params() |> put_in(["coverage_map", "tasks"], [covers(1, ["PAY-1"])])

      assert [
               %{
                 field: "coverage_map.tasks[0].task_index",
                 message: "must be a task index from 0 to 0"
               }
             ] = errors(params)
    end

    test "the coverage map must have the section 16A.4 shape" do
      assert [%{field: "coverage_map"}] =
               [task()] |> params() |> Map.delete("coverage_map") |> errors()

      bad =
        params([task()])
        |> put_in(["coverage_map", "tasks"], [
          %{"task_index" => 0, "covers" => [%{"ids" => [1]}], "files" => ["17"]}
        ])
        |> put_in(["coverage_map", "dropped"], "none")

      assert bad |> errors() |> fields() == [
               "coverage_map.tasks[0].covers[0].key",
               "coverage_map.tasks[0].files",
               "coverage_map.dropped"
             ]
    end

    test "every download result names its file once with a known result" do
      assert [%{field: "download_results"}] =
               [task()] |> params() |> Map.delete("download_results") |> errors()

      results = [
        %{"file_id" => 1, "result" => "downloaded"},
        %{"file_id" => 1, "result" => "lost"},
        %{"result" => "failed"},
        "x"
      ]

      params = [task()] |> params() |> Map.put("download_results", results)

      assert params |> errors() |> fields() == [
               "download_results[1].file_id",
               "download_results[1].result",
               "download_results[2].file_id",
               "download_results[3]"
             ]
    end
  end
end
