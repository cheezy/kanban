defmodule Kanban.Imports.Mapping.GraphTest do
  # Pure functions over hand-built items: no Repo, so any insert would fail.
  use ExUnit.Case, async: true

  alias Kanban.Imports.Item
  alias Kanban.Imports.Mapping.Apply
  alias Kanban.Imports.Mapping.Defaults
  alias Kanban.Imports.Mapping.Graph

  @older ~U[2026-10-01 09:00:00Z]
  @newer ~U[2026-10-05 09:00:00Z]
  @newest ~U[2026-10-09 09:00:00Z]

  defp item(id, overrides \\ []) do
    struct!(
      %Item{
        external_id: id,
        external_key: "PROJ-#{id}",
        container_ref: "PROJ",
        kind: :issue,
        source_type: "Story",
        title: "Issue #{id}",
        status: %{id: nil, name: "Backlog", category: :todo},
        priority: %{id: nil, name: nil, rank: 0},
        created_at: @older
      },
      overrides
    )
  end

  defp blocks(id), do: link(:blocks, :outward, id)
  defp blocked_by(id), do: link(:blocks, :inward, id)
  defp duplicates(id), do: link(:duplicates, :outward, id)

  defp link(type, direction, id),
    do: %{type: type, direction: direction, external_id: id, external_key: "PROJ-#{id}"}

  defp result(id, column, status, overrides \\ []) do
    Enum.into(overrides, %{
      external_id: id,
      external_key: "PROJ-#{id}",
      skip?: false,
      valid?: true,
      column: column,
      attrs: %{status: status},
      labels: [],
      warnings: [],
      unmapped: %{}
    })
  end

  defp edges(dropped), do: Enum.map(dropped, &{&1.blocker_id, &1.blocked_id, &1.reason})

  describe "dependencies/2 (section 10.7)" do
    test "A two-node cycle drops the same edge twice" do
      # 1 blocks 2 and 2 blocks 1; 2 is newer, so its link to 1 is dropped.
      one = item("1", created_at: @older, links: [blocks("2"), blocked_by("2")])
      two = item("2", created_at: @newer, links: [blocks("1"), blocked_by("1")])

      first = Graph.dependencies([one, two])
      second = Graph.dependencies([one, two])

      assert first == second
      assert edges(first.dropped) == [{"2", "1", :cycle}]
      assert first.dependencies == %{"2" => ["1"]}

      assert [%{blocker_key: "PROJ-2", blocked_key: "PROJ-1"}] = first.dropped

      # Neither item order nor link order changes which edge is dropped.
      reordered = [
        %{two | links: Enum.reverse(two.links)},
        %{one | links: Enum.reverse(one.links)}
      ]

      assert Graph.dependencies(reordered) == first
    end

    test "a link reported on both issues is one dependency" do
      one = item("1", links: [blocks("2")])
      two = item("2", links: [blocked_by("1")])

      assert Graph.dependencies([one, two]) == %{dependencies: %{"2" => ["1"]}, dropped: []}
    end

    test "a three-node cycle drops the newest issue's link to the issue it blocks" do
      # 1 blocks 2, 2 blocks 3, 3 blocks 1; 2 is the newest.
      one = item("1", created_at: @older, links: [blocks("2")])
      two = item("2", created_at: @newest, links: [blocks("3")])
      three = item("3", created_at: @newer, links: [blocks("1")])

      for items <- [[one, two, three], [three, one, two], [two, three, one]] do
        result = Graph.dependencies(items)
        assert edges(result.dropped) == [{"2", "3", :cycle}]
        assert result.dependencies == %{"1" => ["3"], "2" => ["1"]}
      end
    end

    test "an issue with no created_at counts as the oldest, and a tie goes to the larger id" do
      undated = item("9", created_at: nil, links: [blocks("10")])
      dated = item("10", created_at: @older, links: [blocks("9")])

      assert edges(Graph.dependencies([undated, dated]).dropped) == [{"10", "9", :cycle}]

      # Same created_at: "10" is the larger id, numerically, though not as text.
      tied = %{undated | created_at: @older}
      assert edges(Graph.dependencies([tied, dated]).dropped) == [{"10", "9", :cycle}]
    end

    test "overlapping cycles are all broken, leaving no cycle" do
      # 1 <-> 2 and 2 <-> 3 share issue 2.
      one = item("1", created_at: @older, links: [blocks("2")])
      two = item("2", created_at: @newer, links: [blocks("1"), blocks("3")])
      three = item("3", created_at: @newest, links: [blocks("2")])

      result = Graph.dependencies([one, two, three])

      assert edges(result.dropped) == [{"2", "1", :cycle}, {"3", "2", :cycle}]
      assert result.dependencies == %{"3" => ["2"], "2" => ["1"]}
    end

    test "A link to an unknown key is reported" do
      one = item("1", links: [blocks("77"), blocked_by("78")])

      result = Graph.dependencies([one])

      assert result.dependencies == %{}

      assert result.dropped == [
               %{
                 blocker_id: "1",
                 blocker_key: "PROJ-1",
                 blocked_id: "77",
                 blocked_key: "PROJ-77",
                 reason: :not_imported
               },
               %{
                 blocker_id: "78",
                 blocker_key: "PROJ-78",
                 blocked_id: "1",
                 blocked_key: "PROJ-1",
                 reason: :not_imported
               }
             ]
    end

    test "a link with an epic or initiative at either end is not a dependency" do
      epic = item("1", kind: :epic, links: [blocks("2")])
      task = item("2", links: [blocks("3")])
      initiative = item("3", kind: :initiative)

      result = Graph.dependencies([epic, task, initiative])

      assert result.dependencies == %{}
      assert edges(result.dropped) == [{"1", "2", :not_a_task}, {"2", "3", :not_a_task}]
    end

    test "a link between issues on different boards is not a dependency" do
      one = item("1", container_ref: "PAY", links: [blocks("2")])
      two = item("2", container_ref: "WEB")

      assert edges(Graph.dependencies([one, two]).dropped) == [{"1", "2", :other_board}]

      same_board = Graph.dependencies([one, two], board_of: fn _item -> "one board" end)
      assert same_board == %{dependencies: %{"2" => ["1"]}, dropped: []}
    end

    test "a link to an item whose result is skipped or invalid is not written" do
      one = item("1", links: [blocks("2"), blocks("3"), blocks("4")])
      items = [one, item("2"), item("3"), item("4")]

      results = [
        result("1", "Backlog", :open),
        result("2", "Backlog", :open, skip?: true),
        result("3", "Backlog", :open, valid?: false),
        result("4", "Backlog", :open)
      ]

      written = Graph.dependencies(items, results: results)

      assert written.dependencies == %{"4" => ["1"]}
      assert edges(written.dropped) == [{"1", "2", :not_written}, {"1", "3", :not_written}]

      # Without results every item counts as written.
      assert Graph.dependencies(items).dependencies == %{
               "2" => ["1"],
               "3" => ["1"],
               "4" => ["1"]
             }
    end

    test "a self link is dropped and reported" do
      one = item("1", links: [blocks("1"), blocked_by("1")])

      assert Graph.dependencies([one]) == %{
               dependencies: %{},
               dropped: [
                 %{
                   blocker_id: "1",
                   blocker_key: "PROJ-1",
                   blocked_id: "1",
                   blocked_key: "PROJ-1",
                   reason: :self
                 }
               ]
             }
    end

    test "links of other types are not dependencies" do
      one = item("1", links: [link(:relates, :outward, "2"), duplicates("2")])
      two = item("2")

      assert Graph.dependencies([one, two]) == %{dependencies: %{}, dropped: []}
    end
  end

  describe "duplicates/2 (section 13.2)" do
    test "a duplicate whose original is imported on the same board is archived :duplicate" do
      dup = item("2", resolution: "Duplicate", links: [duplicates("1")])

      assert Graph.duplicates([item("1"), dup]) == %{
               "2" => %{archive: :duplicate, original_id: "1", original_key: "PROJ-1"}
             }
    end

    test "a duplicate whose original is on another board is archived :wontdo" do
      dup = item("2", resolution: "Duplicate", links: [duplicates("1")])
      original = item("1", container_ref: "OTHER")

      assert Graph.duplicates([original, dup]) == %{
               "2" => %{archive: :wontdo, original_id: "1", original_key: "PROJ-1"}
             }
    end

    test "a duplicate whose original is not imported, or that names none, is archived :wontdo" do
      named = item("2", resolution: "duplicate ", links: [duplicates("50")])
      unnamed = item("3", resolution: "Duplicate")

      assert Graph.duplicates([named, unnamed]) == %{
               "2" => %{archive: :wontdo, original_id: "50", original_key: "PROJ-50"},
               "3" => %{archive: :wontdo, original_id: nil, original_key: nil}
             }
    end

    test "a same-board original wins over one that is not imported" do
      dup = item("2", resolution: "Duplicate", links: [duplicates("50"), duplicates("1")])

      assert %{"2" => %{archive: :duplicate, original_id: "1"}} =
               Graph.duplicates([item("1"), dup])
    end

    test "an original imported on another board wins over one that is not imported" do
      links = [duplicates("50"), duplicates("60"), duplicates("70")]
      dup = item("80", resolution: "Duplicate", links: links)
      # An initiative is never written.
      items = [item("60", kind: :initiative), item("70", container_ref: "OTHER"), dup]

      assert %{"80" => %{archive: :wontdo, original_id: "70"}} = Graph.duplicates(items)
    end

    test "an item with another resolution, or none, is absent" do
      fixed = item("2", resolution: "Fixed", links: [duplicates("1")])
      open = item("3", links: [duplicates("1")])

      assert Graph.duplicates([item("1"), fixed, open]) == %{}
    end
  end

  describe "goal_columns/2 (section 10.3)" do
    test "Goal column from children" do
      epic = item("1", kind: :epic)
      doing = item("2", parent_external_id: "1")
      backlog = item("3", parent_external_id: "1")
      results = [result("2", "Doing", :in_progress), result("3", "Backlog", :open)]

      assert Graph.goal_columns([epic, doing, backlog], results) == %{"1" => "Backlog"}

      in_review = [result("2", "Review", :in_progress), result("3", "Done", :completed)]
      assert Graph.goal_columns([epic, doing, backlog], in_review) == %{"1" => "Review"}

      all_done = [result("2", "Done", :completed), result("3", "Done", :completed)]
      assert Graph.goal_columns([epic, doing, backlog], all_done) == %{"1" => "Done"}
    end

    test "a goal whose children are all completed goes to Done, wherever they sit" do
      epic = item("1", kind: :epic)
      child = item("2", parent_external_id: "1")

      assert Graph.goal_columns([epic, child], [result("2", "Review", :completed)]) ==
               %{"1" => "Done"}
    end

    test "a sub-task counts for the epic above its story" do
      epic = item("1", kind: :epic)
      story = item("2", parent_external_id: "1")
      subtask = item("3", kind: :subtask, parent_external_id: "2")

      results = %{
        "2" => result("2", "Done", :completed),
        "3" => result("3", "Doing", :in_progress)
      }

      assert Graph.goal_columns([epic, story, subtask], results) == %{"1" => "Doing"}
    end

    test "skipped and invalid children do not count, and an epic with none is absent" do
      epic = item("1", kind: :epic)
      lonely = item("9", kind: :epic)
      skipped = item("2", parent_external_id: "1")
      invalid = item("3", parent_external_id: "1")
      done = item("4", parent_external_id: "1")

      results = [
        result("2", "Backlog", :open, skip?: true),
        result("3", "Backlog", :open, valid?: false),
        result("4", "Done", :completed)
      ]

      assert Graph.goal_columns([epic, lonely, skipped, invalid, done], results) ==
               %{"1" => "Done"}
    end

    test "only the children on the board holding most of them place the goal" do
      epic = item("1", kind: :epic, container_ref: "PAY")
      pay = item("2", parent_external_id: "1", container_ref: "PAY")
      web_a = item("3", parent_external_id: "1", container_ref: "WEB")
      web_b = item("4", parent_external_id: "1", container_ref: "WEB")
      items = [epic, pay, web_a, web_b]

      results = [
        result("2", "Backlog", :open),
        result("3", "Done", :completed),
        result("4", "Review", :in_progress)
      ]

      # WEB holds two of the three children, so PAY's Backlog child does not count.
      assert Graph.goal_columns(items, results) == %{"1" => "Review"}

      # A tie goes to the epic's own board.
      tied = Graph.goal_columns([epic, pay, web_a], Enum.take(results, 2))
      assert tied == %{"1" => "Backlog"}

      # With every item on one board, every child counts.
      assert Graph.goal_columns(items, results, board_of: fn _item -> "one" end) ==
               %{"1" => "Backlog"}
    end

    test "archived children count for nothing beside one that is not archived" do
      epic = item("1", kind: :epic, container_ref: "PAY")
      pay = item("2", parent_external_id: "1", container_ref: "PAY")
      web_a = item("3", parent_external_id: "1", container_ref: "WEB")
      web_b = item("4", parent_external_id: "1", container_ref: "WEB")
      items = [epic, pay, web_a, web_b]
      archive = %{reason: :wontdo, note: "Imported: Won't Do", original_id: nil}

      results = [
        result("2", "Doing", :in_progress, archive: nil),
        result("3", "Done", :completed, archive: archive),
        result("4", "Done", :completed, archive: archive)
      ]

      # WEB holds two of the three children, but both are archived.
      assert Graph.goal_boards(items, results) == %{"1" => "PAY"}
      assert Graph.goal_columns(items, results) == %{"1" => "Doing"}
    end

    test "with every child archived, they still choose the board" do
      epic = item("1", kind: :epic, container_ref: "PAY")
      web = item("2", parent_external_id: "1", container_ref: "WEB")
      archive = %{reason: :wontdo, note: "Imported: Won't Do", original_id: nil}
      results = [result("2", "Done", :completed, archive: archive)]

      assert Graph.goal_boards([epic, web], results) == %{"1" => "WEB"}
    end

    test "an epic with only archived children is absent" do
      epic = item("1", kind: :epic)
      child = item("2", parent_external_id: "1")
      archive = %{reason: :cancelled, note: "Imported: Cancelled", original_id: nil}

      assert Graph.goal_columns([epic, child], [
               result("2", "Done", :completed, archive: archive)
             ]) == %{}
    end

    test "a parent loop in source data is not followed forever" do
      one = item("1", parent_external_id: "2")
      two = item("2", parent_external_id: "1")
      results = [result("1", "Backlog", :open), result("2", "Backlog", :open)]

      assert Graph.goal_columns([one, two], results) == %{}
    end

    test "reads Mapping.Apply results directly" do
      epic = item("1", kind: :epic)

      child =
        item("2",
          parent_external_id: "1",
          status: %{id: nil, name: "Doing", category: :in_progress}
        )

      mapping = Defaults.from_items([epic, child])
      results = Enum.map([epic, child], &Apply.apply(&1, mapping))

      assert Graph.goal_columns([epic, child], results) == %{"1" => "Doing"}
    end
  end

  describe "goal_boards/3 (section 10.2)" do
    test "a goal goes on the board holding most of its children, a tie to its own" do
      epic = item("1", kind: :epic, container_ref: "PAY")
      lonely = item("9", kind: :epic, container_ref: "PAY")
      pay = item("2", parent_external_id: "1", container_ref: "PAY")
      web_a = item("3", parent_external_id: "1", container_ref: "WEB")
      web_b = item("4", parent_external_id: "1", container_ref: "WEB")

      results = [
        result("2", "Backlog", :open),
        result("3", "Done", :completed),
        result("4", "Review", :in_progress)
      ]

      assert Graph.goal_boards([epic, lonely, pay, web_a, web_b], results) == %{"1" => "WEB"}

      # A tie goes to the epic's own board.
      assert Graph.goal_boards([epic, pay, web_a], Enum.take(results, 2)) == %{"1" => "PAY"}

      # The :board_of option decides the boards.
      assert Graph.goal_boards([epic, pay, web_a, web_b], results, board_of: fn _ -> "one" end) ==
               %{"1" => "one"}
    end
  end

  describe "the :parents option" do
    test "a child counts for the epic above a parent that is not imported" do
      epic = item("1", kind: :epic, container_ref: "PAY")
      story = item("2", parent_external_id: "1")
      sub_task = item("3", parent_external_id: "2", container_ref: "WEB")
      results = [result("3", "Done", :completed)]

      assert Graph.goal_boards([epic, sub_task], results) == %{}
      assert Graph.goal_boards([epic, sub_task], results, parents: [story]) == %{"1" => "WEB"}
      assert Graph.goal_columns([epic, sub_task], results, parents: [story]) == %{"1" => "Done"}

      # An epic that is itself only a parent gets no goal, so it has no place.
      assert Graph.goal_boards([sub_task], results, parents: [story, epic]) == %{}
      assert Graph.goal_columns([sub_task], results, parents: [story, epic]) == %{}
    end
  end

  describe "put_blocked/2 (section 10.7)" do
    test "Blocked status for open tasks with incomplete dependencies" do
      results = [
        result("1", "Doing", :in_progress),
        result("2", "Done", :completed),
        result("3", "Backlog", :open),
        result("4", "Backlog", :open),
        result("5", "Doing", :in_progress),
        result("6", "Backlog", :open)
      ]

      dependencies = %{"3" => ["1"], "4" => ["2"], "5" => ["1"], "6" => ["1", "2"]}

      statuses =
        results
        |> Graph.put_blocked(dependencies)
        |> Enum.map(&{&1.external_id, &1.attrs.status})

      assert statuses == [
               {"1", :in_progress},
               {"2", :completed},
               {"3", :blocked},
               {"4", :open},
               {"5", :in_progress},
               {"6", :blocked}
             ]
    end

    test "an open task with no dependencies, or an invalid result, is unchanged" do
      results = [result("1", "Backlog", :open), result("2", "Backlog", :open, valid?: false)]

      assert Graph.put_blocked(results, %{"2" => ["9"]}) == results
    end

    test "uses the dependencies of dependencies/2 end to end" do
      one = item("1", links: [blocks("2")])
      two = item("2")
      %{dependencies: deps} = Graph.dependencies([one, two])

      results = [result("1", "Doing", :in_progress), result("2", "Backlog", :open)]

      assert [_, %{attrs: %{status: :blocked}}] = Graph.put_blocked(results, deps)
    end
  end
end
