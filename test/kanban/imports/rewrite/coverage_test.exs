defmodule Kanban.Imports.Rewrite.CoverageTest do
  # No DataCase and no sandbox: coverage reads and writes no row, so any Repo
  # call here would fail the test.
  use ExUnit.Case, async: true

  import Kanban.ImportsFixtures, only: [jira_item: 2, jira_comment: 2]

  alias Kanban.Imports.Rewrite.Bundle
  alias Kanban.Imports.Rewrite.Coverage
  alias Kanban.Imports.Rewrite.Draft

  doctest Coverage

  @at ~U[2026-10-02 09:00:00Z]

  # A fake token, built at run time so no literal token is in the source.
  defp github_token, do: "ghp_" <> String.duplicate("b", 24)

  defp item(key, body, comments \\ []),
    do: jira_item(key, body: body, comments: Enum.map(comments, &jira_comment(&1, @at)))

  # PAY-1: two description paragraphs and a comment; PAY-2 and PAY-3: one
  # paragraph each.
  defp items do
    [
      item("PAY-1", "Users export invoices as CSV.\n\nThe export includes refunds.", [
        "Totals must match the ledger."
      ]),
      item("PAY-2", "Customers receive payment receipts by email."),
      item("PAY-3", "Admins archive settled accounts monthly.")
    ]
  end

  defp bundle(items \\ items(), context \\ []), do: Bundle.build(items, context)

  # The source ids of `key` in `bundle`, in bundle order.
  defp ids(%{bytes: bytes}, key) do
    item = bytes |> Jason.decode!() |> Map.fetch!("items") |> Enum.find(&(&1["key"] == key))

    source_ids(item["description"]) ++
      Enum.flat_map(item["comments"], &source_ids(&1["paragraphs"]))
  end

  defp source_ids(sources), do: Enum.map(sources, & &1["id"])

  # The ids of `key` as the report lists them.
  defp id_refs(bundle, key), do: bundle |> ids(key) |> Enum.map(&%{key: key, id: &1})

  defp task(title, attrs \\ %{}), do: Map.merge(%{"title" => title, "type" => "work"}, attrs)

  # `covers` is a list of {task_index, [{key, ids}]}.
  defp draft(tasks, covers, dropped \\ []) do
    %Draft{
      tasks: tasks,
      coverage_map: %{
        "tasks" =>
          Enum.map(covers, fn {index, cited} ->
            %{
              "task_index" => index,
              "covers" => Enum.map(cited, fn {key, ids} -> %{"key" => key, "ids" => ids} end),
              "files" => []
            }
          end),
        "dropped" => dropped,
        "files_not_needed" => []
      }
    }
  end

  defp compute(bundle, draft, opts \\ []), do: Coverage.compute(bundle.bytes, draft, opts)

  # Every issue cited one to one, with all its ids, by a task sharing terms.
  defp full_draft(bundle) do
    draft(
      [task("Export invoices"), task("Send payment receipts"), task("Archive settled accounts")],
      [
        {0, [{"PAY-1", ids(bundle, "PAY-1")}]},
        {1, [{"PAY-2", ids(bundle, "PAY-2")}]},
        {2, [{"PAY-3", ids(bundle, "PAY-3")}]}
      ]
    )
  end

  describe "compute/3: full coverage" do
    test "Full coverage reports nothing" do
      bundle = bundle()
      report = compute(bundle, full_draft(bundle))

      assert report.uncovered == %{keys: [], ids: []}
      assert report.dropped == []
      assert report.dropped_without_reason == []
      assert report.unknown == %{keys: [], ids: []}
      assert report.merges == []
      assert report.splits == []
      assert report.warnings == []
      assert report.held_out == []
      assert Enum.map(report.covered, & &1.key) == ["PAY-1", "PAY-2", "PAY-3"]

      assert [%{key: "PAY-1", task_indexes: [0], ids: pay1_ids} | _rest] = report.covered
      assert pay1_ids == bundle |> ids("PAY-1") |> Enum.map(&%{id: &1, task_indexes: [0]})
      assert Coverage.complete?(report)
    end

    test "a context-only item is never uncovered" do
      bundle = bundle(items(), [item("PAY-9", "Context about refunds.")])
      report = compute(bundle, full_draft(bundle))

      assert report.uncovered == %{keys: [], ids: []}
      refute Enum.any?(report.covered, &(&1.key == "PAY-9"))
    end
  end

  describe "compute/3: uncovered keys and ids" do
    test "Uncovered key reported" do
      bundle = bundle()
      draft = draft([task("Export invoices")], [{0, [{"PAY-1", ids(bundle, "PAY-1")}]}])

      report = compute(bundle, draft)

      assert report.uncovered.keys == ["PAY-2", "PAY-3"]

      assert report.uncovered.ids == id_refs(bundle, "PAY-2") ++ id_refs(bundle, "PAY-3")

      refute Coverage.complete?(report)
    end

    test "Uncovered id reported" do
      bundle = bundle()
      [first, second, comment] = ids(bundle, "PAY-1")
      draft = full_draft(bundle)

      draft =
        put_in(draft.coverage_map["tasks"], [
          cover(0, "PAY-1", [first]) | tl(draft.coverage_map["tasks"])
        ])

      report = compute(bundle, draft)

      assert report.uncovered.keys == []
      assert report.uncovered.ids == [%{key: "PAY-1", id: second}, %{key: "PAY-1", id: comment}]
      assert String.starts_with?(comment, "comment:")
      refute Coverage.complete?(report)
    end

    test "nil or absent ids cite the key only" do
      bundle = bundle([item("PAY-1", "Users export invoices.")])

      for cover <- [%{"key" => "PAY-1", "ids" => nil}, %{"key" => "PAY-1"}] do
        draft = %Draft{
          tasks: [task("Export invoices")],
          coverage_map: %{"tasks" => [%{"task_index" => 0, "covers" => [cover]}]}
        }

        report = compute(bundle, draft)

        assert report.uncovered == %{keys: [], ids: id_refs(bundle, "PAY-1")}
      end
    end

    test "an out-of-range task index covers nothing" do
      bundle = bundle([item("PAY-1", "Users export invoices.")])
      draft = draft([task("Export invoices")], [{3, [{"PAY-1", ids(bundle, "PAY-1")}]}])

      assert compute(bundle, draft).uncovered.keys == ["PAY-1"]
    end
  end

  describe "compute/3: dropped keys and ids" do
    test "a key dropped with a reason accounts for the key and all its ids" do
      bundle = bundle()
      draft = full_draft(bundle)
      draft = put_in(draft.coverage_map["tasks"], Enum.take(draft.coverage_map["tasks"], 2))

      draft =
        put_in(draft.coverage_map["dropped"], [
          %{"key" => "PAY-3", "reason" => " Duplicate of PAY-2 "}
        ])

      report = compute(bundle, draft)

      assert report.uncovered == %{keys: [], ids: []}
      assert report.dropped == [%{key: "PAY-3", id: nil, reason: "Duplicate of PAY-2"}]
      assert Coverage.complete?(report)
    end

    test "an id dropped with a reason accounts for that id only" do
      bundle = bundle()
      [first, second, comment] = ids(bundle, "PAY-1")

      draft =
        draft([task("Export invoices")], [], [
          %{"key" => "PAY-1", "id" => second, "reason" => "Background"}
        ])

      report = compute(bundle, draft)

      assert "PAY-1" in report.uncovered.keys
      assert %{key: "PAY-1", id: first} in report.uncovered.ids
      assert %{key: "PAY-1", id: comment} in report.uncovered.ids
      refute %{key: "PAY-1", id: second} in report.uncovered.ids
      assert report.dropped == [%{key: "PAY-1", id: second, reason: "Background"}]
    end

    test "Dropped without reason reported" do
      bundle = bundle()
      [first | _rest] = ids(bundle, "PAY-1")
      draft = full_draft(bundle)
      draft = put_in(draft.coverage_map["tasks"], Enum.take(draft.coverage_map["tasks"], 1))

      dropped = [
        %{"key" => "PAY-2"},
        %{"key" => "PAY-3", "reason" => "   "},
        %{"key" => "PAY-1", "id" => first, "reason" => 7}
      ]

      report = compute(bundle, put_in(draft.coverage_map["dropped"], dropped))

      assert report.dropped_without_reason == [
               %{key: "PAY-2", id: nil},
               %{key: "PAY-3", id: nil},
               %{key: "PAY-1", id: first}
             ]

      assert report.dropped == []
      assert report.uncovered.keys == ["PAY-2", "PAY-3"]
      refute Coverage.complete?(report)
    end

    test "a dropped id without a reason stays uncovered" do
      bundle = bundle([item("PAY-1", "Users export invoices.\n\nBackground only.")])
      [first, second] = ids(bundle, "PAY-1")

      draft =
        draft([task("Export invoices")], [{0, [{"PAY-1", [first]}]}], [
          %{"key" => "PAY-1", "id" => second, "reason" => ""}
        ])

      report = compute(bundle, draft)

      assert report.uncovered.ids == [%{key: "PAY-1", id: second}]
      assert report.dropped_without_reason == [%{key: "PAY-1", id: second}]
    end

    test "a dropped entry naming no usable key or id is ignored" do
      bundle = bundle([item("PAY-1", "Users export invoices.")])

      dropped = [
        %{"key" => 12, "reason" => "Bad key"},
        %{"key" => "PAY-1", "id" => 4, "reason" => "Bad id"},
        "PAY-1"
      ]

      report = compute(bundle, draft([task("Export invoices")], [], dropped))

      assert report.dropped == []
      assert report.dropped_without_reason == []
      assert report.unknown == %{keys: [], ids: []}
      assert report.uncovered.keys == ["PAY-1"]
    end

    test "a key both cited and dropped is in both lists" do
      bundle = bundle()

      draft =
        put_in(full_draft(bundle).coverage_map["dropped"], [
          %{"key" => "PAY-2", "reason" => "Done"}
        ])

      report = compute(bundle, draft)

      assert Enum.any?(report.covered, &(&1.key == "PAY-2"))
      assert report.dropped == [%{key: "PAY-2", id: nil, reason: "Done"}]
    end
  end

  describe "compute/3: held-out issues" do
    defp held_out_bundle,
      do: bundle(items() ++ [item("PAY-4", "Token #{github_token()} for the sandbox.")])

    test "Held-out issue uncovered" do
      bundle = held_out_bundle()
      report = compute(bundle, full_draft(bundle))

      assert report.held_out == ["PAY-4"]
      assert report.uncovered == %{keys: ["PAY-4"], ids: []}
      refute Coverage.complete?(report)
    end

    test "a held-out issue cited by a task is still uncovered" do
      bundle = held_out_bundle()
      draft = full_draft(bundle)

      draft =
        put_in(
          draft.coverage_map["tasks"],
          draft.coverage_map["tasks"] ++ [cover(0, "PAY-4", [])]
        )

      report = compute(bundle, draft)

      assert report.uncovered.keys == ["PAY-4"]
      refute Enum.any?(report.covered, &(&1.key == "PAY-4"))
      assert report.merges == []
      assert report.unknown == %{keys: [], ids: []}
    end

    test "a held-out issue dropped with a reason is accounted for" do
      bundle = held_out_bundle()

      draft =
        put_in(full_draft(bundle).coverage_map["dropped"], [
          %{"key" => "PAY-4", "reason" => "Stays in Jira"}
        ])

      report = compute(bundle, draft)

      assert report.uncovered == %{keys: [], ids: []}
      assert report.dropped == [%{key: "PAY-4", id: nil, reason: "Stays in Jira"}]
      assert Coverage.complete?(report)
    end

    test "a held-out issue dropped without a reason stays uncovered" do
      bundle = held_out_bundle()

      draft =
        put_in(full_draft(bundle).coverage_map["dropped"], [%{"key" => "PAY-4", "reason" => " "}])

      report = compute(bundle, draft)

      assert report.uncovered.keys == ["PAY-4"]
      assert report.dropped_without_reason == [%{key: "PAY-4", id: nil}]
    end
  end

  describe "compute/3: unknown citations" do
    test "keys and ids the bundle does not hold are unknown and cover nothing" do
      bundle =
        bundle([item("PAY-1", "Users export invoices."), item("PAY-2", "Users export invoices.")])

      [pay1_id] = ids(bundle, "PAY-1")
      # The same text has the same id in both issues, so the uncovered ids
      # below are told apart by their key.
      assert ids(bundle, "PAY-2") == [pay1_id]

      draft =
        draft(
          [task("Export invoices")],
          [{0, [{"PAY-1", ["para:000000000000"]}, {"PAY-77", ["para:1"]}]}],
          [
            %{"key" => "PAY-88", "reason" => "Gone"},
            %{"key" => "PAY-2", "id" => "para:ffffffffffff", "reason" => "Gone"}
          ]
        )

      report = compute(bundle, draft)

      assert report.unknown == %{
               keys: ["PAY-77", "PAY-88"],
               ids: [
                 %{key: "PAY-1", id: "para:000000000000"},
                 %{key: "PAY-2", id: "para:ffffffffffff"}
               ]
             }

      assert report.uncovered.ids == [%{key: "PAY-1", id: pay1_id}, %{key: "PAY-2", id: pay1_id}]
      assert report.dropped == []
    end

    test "an id cited under another issue's key does not cover it" do
      bundle = bundle()
      [pay2_id] = ids(bundle, "PAY-2")
      draft = draft([task("Export invoices")], [{0, [{"PAY-1", [pay2_id]}]}])

      report = compute(bundle, draft)

      assert report.unknown.ids == [%{key: "PAY-1", id: pay2_id}]
      assert %{key: "PAY-2", id: pay2_id} in report.uncovered.ids
    end
  end

  describe "compute/3: merges and splits" do
    test "a merge of three issues into one task" do
      bundle = bundle()

      draft =
        draft([task("Export invoices, send payment receipts, archive settled accounts")], [
          {0, Enum.map(["PAY-1", "PAY-2", "PAY-3"], &{&1, ids(bundle, &1)})}
        ])

      report = compute(bundle, draft)

      assert report.merges == [%{task_index: 0, keys: ["PAY-1", "PAY-2", "PAY-3"]}]
      assert report.splits == []
      assert report.warnings == []
      assert Coverage.complete?(report)
    end

    test "a split of one issue into many tasks" do
      bundle =
        bundle([
          item("PAY-1", "Users export invoices as CSV.\n\nThe export includes refunds.", [
            "Totals must match the ledger."
          ])
        ])

      [first, second, comment] = ids(bundle, "PAY-1")

      draft =
        draft([task("Export invoices"), task("Export refunds"), task("Match ledger totals")], [
          {0, [{"PAY-1", [first]}]},
          {1, [{"PAY-1", [second]}]},
          {2, [{"PAY-1", [comment]}]}
        ])

      report = compute(bundle, draft)

      assert report.splits == [%{key: "PAY-1", task_indexes: [0, 1, 2]}]
      assert report.merges == []

      assert report.covered == [
               %{
                 key: "PAY-1",
                 task_indexes: [0, 1, 2],
                 ids: [
                   %{id: first, task_indexes: [0]},
                   %{id: second, task_indexes: [1]},
                   %{id: comment, task_indexes: [2]}
                 ]
               }
             ]

      assert report.warnings == []
    end

    test "a task index or key repeated in the map counts once" do
      bundle = bundle([item("PAY-1", "Users export invoices.")])
      cover = cover(0, "PAY-1", ids(bundle, "PAY-1"))
      draft = %Draft{tasks: [task("Export invoices")], coverage_map: %{"tasks" => [cover, cover]}}

      report = compute(bundle, draft)

      assert report.splits == []
      assert [%{task_indexes: [0], ids: [%{task_indexes: [0]}]}] = report.covered
    end
  end

  describe "compute/3: Each computed warning" do
    test "thin_citation: prose cited only by its key" do
      bundle = bundle()
      draft = full_draft(bundle)

      draft =
        put_in(draft.coverage_map["tasks"], [
          cover(0, "PAY-1", []) | tl(draft.coverage_map["tasks"])
        ])

      assert compute(bundle, draft).warnings == [
               %{type: "thin_citation", key: "PAY-1", task_indexes: [0]}
             ]
    end

    test "thin_citation: an issue with no prose is not thin" do
      bundle = bundle([item("PAY-1", nil)])
      assert ids(bundle, "PAY-1") == []
      draft = draft([task("Export invoices")], [{0, [{"PAY-1", []}]}])

      assert compute(bundle, draft).warnings == []
    end

    test "thin_citation: an id drop is not a citation" do
      bundle = bundle([item("PAY-1", "Users export invoices.")])
      [id] = ids(bundle, "PAY-1")

      draft =
        draft([task("Export invoices")], [{0, [{"PAY-1", []}]}], [
          %{"key" => "PAY-1", "id" => id, "reason" => "Background"}
        ])

      report = compute(bundle, draft)
      assert report.warnings == [%{type: "thin_citation", key: "PAY-1", task_indexes: [0]}]
      assert Coverage.complete?(report)
    end

    test "wide_task: more than the configured number of keys" do
      keys = Enum.map(1..6, &"PAY-#{&1}")
      bundle = bundle(Enum.map(keys, &item(&1, "Users export invoices.")))

      wide = fn keys ->
        draft([task("Export invoices")], [{0, Enum.map(keys, &{&1, ids(bundle, &1)})}])
      end

      assert compute(bundle, wide.(keys)).warnings == [
               %{type: "wide_task", task_index: 0, key_count: 6, limit: 5}
             ]

      five = keys |> Enum.take(5) |> wide.()
      three = keys |> Enum.take(3) |> wide.()

      assert compute(bundle, five).warnings == []

      assert compute(bundle, three, wide_task_keys: 2).warnings == [
               %{type: "wide_task", task_index: 0, key_count: 3, limit: 2}
             ]
    end

    test "no_shared_terms: a task sharing only common words or the key" do
      bundle = bundle([item("PAY-1", "Users export invoices as CSV.")])
      [id] = ids(bundle, "PAY-1")
      title = "Issue PAY-1: make this work for all of them"

      draft =
        draft([task("Rotate the API keys", %{"description" => title})], [{0, [{"PAY-1", [id]}]}])

      assert compute(bundle, draft).warnings == [
               %{type: "no_shared_terms", task_index: 0, keys: ["PAY-1"]}
             ]
    end

    test "no_shared_terms: a term in the acceptance criteria, or a plural, is shared" do
      bundle = bundle([item("PAY-1", "Users export invoices as CSV.")])
      [id] = ids(bundle, "PAY-1")

      for task <- [
            task("Rotate keys", %{"acceptance_criteria" => "A CSV file downloads"}),
            task("Rotate keys", %{"acceptance_criteria" => ["One invoice per row"]}),
            task("Invoice exporting", %{"description" => "Exports"})
          ] do
        assert compute(bundle, draft([task], [{0, [{"PAY-1", [id]}]}])).warnings == []
      end
    end

    test "no_shared_terms: an issue with no terms never warns" do
      bundle = bundle([item("PAY-1", nil)])
      draft = draft([task("Rotate keys")], [{0, [{"PAY-1", []}]}])

      assert compute(bundle, draft).warnings == []
    end

    test "every warning in one report, in a fixed order" do
      keys = Enum.map(1..6, &"PAY-#{&1}")
      bundle = bundle(Enum.map(keys ++ ["PAY-7"], &item(&1, "Users export invoices.")))

      # Task 1 cites PAY-7 by its key only (thin) and shares no term with
      # either issue it cites.
      draft =
        draft([task("Export invoices"), task("Rotate keys")], [
          {0, Enum.map(keys, &{&1, ids(bundle, &1)})},
          {1, [{"PAY-1", []}, {"PAY-7", []}]}
        ])

      assert compute(bundle, draft).warnings == [
               %{type: "thin_citation", key: "PAY-7", task_indexes: [1]},
               %{type: "wide_task", task_index: 0, key_count: 6, limit: 5},
               %{type: "no_shared_terms", task_index: 1, keys: ["PAY-1", "PAY-7"]}
             ]
    end
  end

  describe "compute/3: files" do
    # The draft of the four files 1 to 4, listed in the bundle but for 4.
    defp with_files(bundle, cited, results) do
      draft = full_draft(bundle)

      map =
        Map.update!(draft.coverage_map, "tasks", fn entries ->
          Enum.map(entries, &Map.put(&1, "files", Map.get(cited, &1["task_index"], [])))
        end)

      results = Enum.map(results, fn {id, result} -> %{"file_id" => id, "result" => result} end)
      %{draft | coverage_map: map, download_results: results}
    end

    defp listing(bundle, ids) do
      files = Enum.map(ids, &%{"id" => &1})
      bytes = bundle.bytes |> Jason.decode!() |> Map.put("files", files) |> Jason.encode!()
      %{bundle | bytes: bytes}
    end

    test "warns of each cited file no agent downloaded, by file id and citing tasks" do
      bundle = listing(bundle(), [1, 2, 3])
      results = [{1, "downloaded"}, {2, "failed"}, {4, "downloaded"}]
      draft = with_files(bundle, %{0 => [2, 1, 4], 2 => [2, 3]}, results)

      report = compute(bundle, draft)

      assert report.warnings == [
               %{type: "file_not_downloaded", file_id: 2, task_indexes: [0, 2]},
               %{type: "file_not_downloaded", file_id: 3, task_indexes: [2]},
               %{type: "file_not_downloaded", file_id: 4, task_indexes: [0]}
             ]

      # A warning asks for nothing more before sign-off.
      assert Coverage.complete?(report)
    end

    test "names only tasks the draft holds" do
      bundle = listing(bundle(), [1, 2])
      draft = with_files(bundle, %{0 => [1]}, [{2, "downloaded"}])
      extra = %{"task_index" => 9, "covers" => [], "files" => [1, 2, 3]}
      draft = update_in(draft.coverage_map["tasks"], &(&1 ++ [extra]))

      # Task 9 does not exist, so file 2 is cited by no task.
      assert compute(bundle, draft).warnings == [
               %{type: "file_not_downloaded", file_id: 1, task_indexes: [0]},
               %{type: "file_not_cited", file_id: 2}
             ]
    end
  end

  describe "compute/3: the report" do
    test "is JSON-encodable and never carries the bundle's Jira text" do
      bundle = held_out_bundle()

      draft =
        put_in(full_draft(bundle).coverage_map["dropped"], [
          %{"key" => "PAY-3", "reason" => "Done"}
        ])

      json = bundle |> compute(draft) |> Jason.encode!()
      stored = Jason.decode!(json)

      for text <- ["export invoices", "refunds", "ledger", "receipts", "archive", "sandbox"] do
        refute json =~ text
      end

      refute json =~ github_token()
      assert stored["held_out"] == ["PAY-4"]
      refute Coverage.complete?(stored)
    end

    test "raises on an unknown option" do
      bundle = bundle()
      assert_raise ArgumentError, fn -> compute(bundle, full_draft(bundle), limit: 3) end
    end
  end

  describe "complete?/1" do
    test "reads a report with atom or string keys" do
      assert Coverage.complete?(%{uncovered: %{keys: [], ids: []}})
      assert Coverage.complete?(%{"uncovered" => %{"keys" => [], "ids" => []}})
      refute Coverage.complete?(%{uncovered: %{keys: ["PAY-1"], ids: []}})
      refute Coverage.complete?(%{"uncovered" => %{"keys" => [], "ids" => [%{"key" => "PAY-1"}]}})
      refute Coverage.complete?(%{})
    end
  end

  defp cover(index, key, ids),
    do: %{"task_index" => index, "covers" => [%{"key" => key, "ids" => ids}], "files" => []}
end
