defmodule Kanban.Imports.Rewrite.SplitTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Rewrite.Split
  alias Kanban.Imports.Run
  alias Kanban.Imports.StagedItem

  doctest Split

  @run %Run{id: 1}

  # Hand-built staged rows, in the shape FetchWorker writes: the category is
  # the normalised one ("todo", "in_progress", "review", "done"), an issue
  # under an epic names it in both epic_key and parent_key, and a sub-task
  # names only its story.
  defp item(key, category, kind, overrides \\ []) do
    struct!(
      %StagedItem{run_id: 1, key: key, status_category: category, data: %{"kind" => kind}},
      overrides
    )
  end

  defp epic(key, category), do: item(key, category, "epic")

  defp issue(key, category, epic_key \\ nil),
    do: item(key, category, "issue", epic_key: epic_key, parent_key: epic_key)

  defp subtask(key, category, story_key),
    do: item(key, category, "subtask", parent_key: story_key)

  defp split(items), do: Split.split(@run, items)

  defp entry_for(entries, epic_key, project \\ nil) do
    Enum.find(entries, fn entry ->
      entry.epic_key == epic_key and (is_nil(project) or entry.project == project)
    end)
  end

  defp all_keys(entries),
    do: Enum.flat_map(entries, &(&1.import ++ &1.rewrite ++ &1.restricted_held))

  defp restrict(%StagedItem{data: data} = item),
    do: %{item | data: Map.put(data, "restricted?", true)}

  # A run that opted in to both, the second for `keys`.
  defp split_and_send(items, keys \\ ["A-2"]) do
    run = %{
      @run
      | scope: %{"restricted" => true},
        options: %{"restricted_rewrite" => %{"by_id" => 1, "keys" => keys}}
    }

    Split.split(run, items)
  end

  describe "split/2, section 6A.2" do
    test "An all-not-started epic is all rewrite" do
      entries =
        split([epic("A-1", "todo"), issue("A-2", "todo", "A-1"), issue("A-3", "todo", "A-1")])

      assert [entry] = entries
      assert entry.epic_key == "A-1"
      assert entry.project == "A"
      assert entry.path == :rewrite
      assert entry.import == []
      assert entry.rewrite == ["A-1", "A-2", "A-3"]
      assert entry.counts == %{not_started: 2, in_progress: 0, done: 0}
    end

    test "A mixed epic splits by status category" do
      entries =
        split([
          epic("A-1", "in_progress"),
          issue("A-2", "in_progress", "A-1"),
          issue("A-3", "todo", "A-1"),
          issue("A-4", "review", "A-1"),
          issue("A-5", "todo", "A-1")
        ])

      assert [entry] = entries
      assert entry.path == :import_and_rewrite
      assert entry.import == ["A-1", "A-2", "A-4"]
      assert entry.rewrite == ["A-3", "A-5"]
      assert entry.counts == %{not_started: 2, in_progress: 2, done: 0}
    end

    test "An all-started epic has no rewrite" do
      entries =
        split([
          epic("A-1", "todo"),
          issue("A-2", "in_progress", "A-1"),
          issue("A-3", "review", "A-1")
        ])

      assert [entry] = entries
      assert entry.path == :import
      assert entry.rewrite == []
      assert entry.import == ["A-1", "A-2", "A-3"]
    end
  end

  describe "split/2, section 6A.3" do
    test "A not-started sub-task of a not-started story is rewritten" do
      entries =
        split([
          epic("A-1", "todo"),
          issue("A-2", "todo", "A-1"),
          subtask("A-3", "todo", "A-2")
        ])

      assert [%{path: :rewrite, rewrite: ["A-1", "A-2", "A-3"], import: []}] = entries
    end

    test "A not-started sub-task of a started story is imported" do
      entries =
        split([
          epic("A-1", "in_progress"),
          issue("A-2", "in_progress", "A-1"),
          subtask("A-3", "todo", "A-2"),
          issue("A-4", "review", "A-1"),
          subtask("A-5", "todo", "A-4")
        ])

      assert [entry] = entries
      assert entry.path == :import
      assert entry.import == ["A-1", "A-2", "A-3", "A-4", "A-5"]
      assert entry.rewrite == []
    end

    test "A not-started sub-task of a done story is rewritten" do
      entries =
        split([
          epic("A-1", "in_progress"),
          issue("A-2", "done", "A-1"),
          subtask("A-3", "todo", "A-2")
        ])

      assert [entry] = entries
      assert entry.import == ["A-1", "A-2"]
      assert entry.rewrite == ["A-3"]
    end

    test "A started sub-task of a not-started story is imported and the story rewritten" do
      entries =
        split([
          epic("A-1", "todo"),
          issue("A-2", "todo", "A-1"),
          subtask("A-3", "in_progress", "A-2")
        ])

      assert [entry] = entries
      assert entry.import == ["A-1", "A-3"]
      assert entry.rewrite == ["A-2"]
    end

    test "In progress and in review issues are imported" do
      entries =
        split([
          epic("A-1", "in_progress"),
          issue("A-2", "in_progress", "A-1"),
          issue("A-3", "review", "A-1")
        ])

      assert [%{import: ["A-1", "A-2", "A-3"], rewrite: []}] = entries
    end

    test "Done issues are imported" do
      entries = split([epic("A-1", "done"), issue("A-2", "done", "A-1")])

      assert [entry] = entries
      assert entry.path == :import
      assert entry.import == ["A-1", "A-2"]
      assert entry.counts == %{not_started: 0, in_progress: 0, done: 1}
    end

    test "An epic issue that is itself started while all children are not started" do
      entries =
        split([
          epic("A-1", "in_progress"),
          issue("A-2", "todo", "A-1"),
          issue("A-3", "todo", "A-1")
        ])

      assert [entry] = entries
      assert entry.path == :import_and_rewrite
      assert entry.import == ["A-1"]
      assert entry.rewrite == ["A-2", "A-3"]
      assert entry.counts == %{not_started: 2, in_progress: 0, done: 0}
    end

    test "An epic with no staged issues follows its own status" do
      assert [%{path: :import, import: ["A-1"], rewrite: []}] = split([epic("A-1", "review")])
      assert [%{path: :rewrite, import: [], rewrite: ["B-1"]}] = split([epic("B-1", "todo")])
    end
  end

  describe "split/2, issues closed without being done" do
    defp closed(key, epic_key, resolution \\ "Cancelled") do
      item(key, "done", "issue",
        epic_key: epic_key,
        parent_key: epic_key,
        data: %{"kind" => "issue", "resolution" => resolution}
      )
    end

    test "closed_keys/2 names them" do
      items = [epic("A-1", "todo"), closed("A-2", "A-1"), closed("A-3", "A-1", "Fixed")]
      assert @run |> Split.closed_keys(items) |> MapSet.to_list() == ["A-2"]
      assert @run |> Split.closed_keys([]) |> MapSet.to_list() == []
    end

    test "a not-started epic whose issues were all closed that way is rewritten" do
      for resolution <- ["Cancelled", "Won't Do", "Duplicate"] do
        assert [entry] = split([epic("A-1", "todo"), closed("A-2", "A-1", resolution)])

        assert %{path: :rewrite, import: ["A-2"], rewrite: ["A-1"]} = entry
        assert entry.counts == %{not_started: 0, in_progress: 0, done: 1}
      end

      # Its not-started issues are rewritten with it.
      assert [%{path: :rewrite, import: ["A-2"], rewrite: ["A-1", "A-3"]}] =
               split([epic("A-1", "todo"), closed("A-2", "A-1"), issue("A-3", "todo", "A-1")])
    end

    test "any live issue still imports the epic" do
      for live <- [closed("A-3", "A-1", "Fixed"), closed("A-3", "A-1", nil)] do
        assert [%{path: :import, import: ["A-1", "A-2", "A-3"], rewrite: []}] =
                 split([epic("A-1", "todo"), closed("A-2", "A-1"), live])
      end

      # A resolution left on a reopened issue does not close it.
      reopened = %{closed("A-3", "A-1") | status_category: "in_progress"}

      assert [%{path: :import, import: ["A-1", "A-2", "A-3"]}] =
               split([epic("A-1", "todo"), closed("A-2", "A-1"), reopened])
    end

    test "an epic that is itself started or done is imported as before" do
      cancelled = %{"kind" => "epic", "resolution" => "Cancelled"}

      # The last one is itself cancelled: with work to rewrite it stays the goal,
      # and with none Import writes nothing of it.
      for {epic, path} <- [
            {epic("A-1", "in_progress"), :import},
            {epic("A-1", "done"), :import},
            {%{epic("A-1", "done") | data: cancelled}, :closed}
          ] do
        assert [%{path: ^path, import: ["A-1", "A-2"], rewrite: []}] =
                 split([epic, closed("A-2", "A-1")])

        assert [%{path: :import_and_rewrite, import: ["A-1", "A-2"], rewrite: ["A-3"]}] =
                 split([epic, closed("A-2", "A-1"), issue("A-3", "todo", "A-1")])
      end
    end

    test "a project's issues with no epic follow the same path rule" do
      assert [%{path: :rewrite, import: ["A-1"], rewrite: ["A-2"]}] =
               split([closed("A-1", nil), issue("A-2", "todo")])

      assert [%{path: :closed, import: ["A-1"], rewrite: []}] = split([closed("A-1", nil)])

      assert [%{path: :import, import: ["A-1", "A-2"], rewrite: []}] =
               split([closed("A-1", nil), closed("A-2", nil, "Fixed")])
    end
  end

  describe "split/2, restricted issues" do
    test "one that would be rewritten is held until the run lets the agent have it" do
      items = [
        epic("A-1", "in_progress"),
        restrict(issue("A-2", "todo", "A-1")),
        issue("A-3", "todo", "A-1")
      ]

      assert [%{path: :import_and_rewrite, import: ["A-1"], rewrite: ["A-3"]} = entry] =
               split(items)

      assert entry.restricted_held == ["A-2"]
      # It still counts as work of the epic.
      assert entry.counts == %{not_started: 2, in_progress: 0, done: 0}

      assert [%{rewrite: ["A-2", "A-3"], restricted_held: []}] = split_and_send(items)
    end

    test "one that has started, or whose story has, is imported either way" do
      items = [
        epic("A-1", "in_progress"),
        restrict(issue("A-2", "in_progress", "A-1")),
        restrict(subtask("A-3", "todo", "A-2")),
        restrict(issue("A-4", "done", "A-1"))
      ]

      for entries <- [split(items), split_and_send(items)] do
        assert [%{import: ["A-1", "A-2", "A-3", "A-4"], rewrite: [], restricted_held: []}] =
                 entries
      end
    end

    test "a group with nothing else is held" do
      assert [%{path: :held, epic_key: "A-1", restricted_held: ["A-1", "A-2"]} = entry] =
               split([restrict(epic("A-1", "todo")), restrict(issue("A-2", "todo", "A-1"))])

      assert {entry.import, entry.rewrite} == {[], []}

      assert [%{path: :held, epic_key: nil, restricted_held: ["A-1"]}] =
               split([restrict(issue("A-1", "todo"))])
    end

    test "an open epic whose issues are all held is still rewritten, alone" do
      assert [%{path: :rewrite, rewrite: ["A-1"], restricted_held: ["A-2"]}] =
               split([epic("A-1", "todo"), restrict(issue("A-2", "todo", "A-1"))])
    end

    test "one the run was not opted in for is held, whatever else it may send" do
      items = [
        epic("A-1", "in_progress"),
        restrict(issue("A-2", "todo", "A-1")),
        restrict(issue("A-3", "todo", "A-1"))
      ]

      assert [%{rewrite: ["A-2"], restricted_held: ["A-3"]}] = split_and_send(items, ["A-2"])
      assert [%{rewrite: ["A-2", "A-3"]}] = split_and_send(items, ["A-2", "A-3"])
    end

    test "an epic closed without being done is imported over held work" do
      cancelled = %{epic("A-1", "done") | data: %{"kind" => "epic", "resolution" => "Cancelled"}}
      held = restrict(issue("A-2", "todo", "A-1"))

      assert [%{path: :import, import: ["A-1"], restricted_held: ["A-2"]}] =
               split([cancelled, held])

      # Its other work closed that way does not keep it.
      assert [%{path: :closed, restricted_held: []}] = split([cancelled, closed("A-3", "A-1")])

      # With no epic of its own there is nothing to keep.
      assert [%{path: :closed, import: ["A-3"], restricted_held: ["A-2"]}] =
               split([closed("A-3", nil), restrict(issue("A-2", "todo"))])
    end

    test "a held epic keeps its open issues in its group" do
      assert [%{epic_key: "A-1", rewrite: ["A-2"], restricted_held: ["A-1"]}] =
               split([restrict(epic("A-1", "todo")), issue("A-2", "todo", "A-1")])
    end
  end

  describe "split/2, section 6A.4 and grouping" do
    test "Issues with no epic form the no-epic group" do
      entries =
        split([
          issue("A-2", "todo"),
          issue("A-3", "in_progress"),
          issue("B-7", "todo"),
          epic("A-1", "todo"),
          issue("A-4", "todo", "A-1")
        ])

      assert Enum.map(entries, &{&1.epic_key, &1.project}) ==
               [{"A-1", "A"}, {nil, "A"}, {nil, "B"}]

      assert %{path: :import_and_rewrite, import: ["A-3"], rewrite: ["A-2"]} =
               entry_for(entries, nil, "A")

      assert %{path: :rewrite, import: [], rewrite: ["B-7"]} = entry_for(entries, nil, "B")
      assert %{rewrite: ["A-1", "A-4"]} = entry_for(entries, "A-1")
    end

    test "A sub-task joins its story's epic" do
      entries = split([issue("A-2", "todo", "A-1"), subtask("A-3", "todo", "A-2")])

      assert [%{epic_key: "A-1", rewrite: ["A-2", "A-3"]}] = entries
    end

    test "A sub-task whose story is not staged goes to the no-epic group" do
      entries = split([subtask("A-3", "todo", "A-2")])

      assert [%{epic_key: nil, project: "A", rewrite: ["A-3"]}] = entries
    end

    test "A sub-task of a story with no epic goes to the no-epic group with its story" do
      entries = split([issue("A-2", "in_progress"), subtask("A-3", "todo", "A-2")])

      assert [%{epic_key: nil, path: :import, import: ["A-2", "A-3"]}] = entries
    end

    test "Children of an epic that is not staged form that epic's entry" do
      entries = split([issue("A-2", "todo", "A-1"), issue("A-3", "in_progress", "A-1")])

      assert [entry] = entries
      assert entry.epic_key == "A-1"
      assert entry.import == ["A-3"]
      assert entry.rewrite == ["A-2"]
    end
  end

  describe "split/2, contract" do
    test "Every key lands in exactly one list" do
      items = [
        epic("A-1", "in_progress"),
        issue("A-2", "todo", "A-1"),
        issue("A-3", "review", "A-1"),
        subtask("A-4", "todo", "A-3"),
        subtask("A-5", "todo", "A-2"),
        epic("A-10", "todo"),
        issue("A-11", "todo", "A-10"),
        issue("A-12", "done", "A-10"),
        issue("A-20", nil),
        subtask("A-21", "todo", "A-99"),
        epic("B-1", "todo"),
        issue("B-2", "todo", "B-1"),
        issue("B-3", "in_progress"),
        item("B-4", "todo", "initiative"),
        restrict(issue("B-5", "todo", "B-1")),
        restrict(issue("B-6", "in_progress"))
      ]

      keys = all_keys(split(items))

      assert length(keys) == length(items)
      assert Enum.sort(keys) == items |> Enum.map(& &1.key) |> Enum.sort()
    end

    test "An issue closed without being done is live once its status leaves Done" do
      closed = %{
        "kind" => "issue",
        "resolution" => "Won't Do",
        "status" => %{"id" => "5", "name" => "Done"}
      }

      items = [
        epic("A-1", "todo"),
        item("A-2", "done", "issue", epic_key: "A-1", parent_key: "A-1", data: closed),
        issue("A-3", "todo", "A-1")
      ]

      moved = fn key, column ->
        stored = Mapping.to_stored(%Mapping{statuses: %{key => %{"column" => column}}})
        Split.split(%{@run | mapping: stored}, items)
      end

      for entries <- [split(items), moved.("5", "Done"), moved.("9", "Review")] do
        assert [%{path: :rewrite, import: ["A-2"], rewrite: ["A-1", "A-3"]}] = entries
      end

      # Open work now, so its epic comes along as its goal.
      assert [%{path: :import_and_rewrite, import: ["A-1", "A-2"], rewrite: ["A-3"]}] =
               moved.("5", "Review")
    end

    # An issue under the epic A-1 in the status 8, which Jira calls in progress.
    defp declined(data) do
      status = %{"id" => "8", "name" => "Declined", "category" => "in_progress"}
      data = Map.merge(%{"kind" => "issue", "resolution" => "Won't Do", "status" => status}, data)
      item("A-2", "in_progress", "issue", epic_key: "A-1", parent_key: "A-1", data: data)
    end

    defp split_with(items, column) do
      stored = Mapping.to_stored(%Mapping{statuses: %{"8" => %{"column" => column}}})
      Split.split(%{@run | mapping: stored}, items)
    end

    test "An issue closed without being done stops being live once its status goes to Done" do
      for data <- [
            %{},
            %{"resolved_at" => "2026-10-05T10:00:00Z"},
            %{"resolved_at" => "2026-10-05T10:00:00Z", "transitions" => nil}
          ] do
        items = [epic("A-1", "todo"), declined(data)]

        assert [%{path: :rewrite, import: ["A-2"], rewrite: ["A-1"]}] = split_with(items, "Done")

        for entries <- [split(items), split_with(items, "Review")] do
          assert [%{path: :import, import: ["A-1", "A-2"], rewrite: []}] = entries
        end
      end

      # Work that was done is live wherever it goes.
      fixed = declined(%{"resolution" => "Fixed"})

      assert [%{path: :import, import: ["A-1", "A-2"]}] =
               split_with([epic("A-1", "todo"), fixed], "Done")
    end

    test "A resolution from before the issue was reopened does not close it" do
      reopened = fn at ->
        move = %{
          "field" => "status",
          "from" => "Done",
          "from_id" => "5",
          "from_category" => "done",
          "to" => "Declined",
          "to_id" => "8",
          "to_category" => "in_progress",
          "at" => at
        }

        declined(%{"resolved_at" => "2026-10-05T10:00:00Z", "transitions" => [move]})
      end

      later = [epic("A-1", "todo"), reopened.("2026-10-06T10:00:00Z")]
      assert [%{path: :import, import: ["A-1", "A-2"]}] = split_with(later, "Done")

      # It moved before it was resolved, so the resolution is about where it is.
      earlier = [epic("A-1", "todo"), reopened.("2026-10-04T10:00:00Z")]
      assert [%{path: :rewrite, rewrite: ["A-1"]}] = split_with(earlier, "Done")
    end

    test "A missing or unknown category counts as not started" do
      entries =
        split([
          epic("A-1", nil),
          issue("A-2", nil, "A-1"),
          issue("A-3", "indeterminate", "A-1"),
          item("A-4", "todo", nil, epic_key: "A-1", parent_key: "A-1")
        ])

      assert [entry] = entries
      assert entry.path == :rewrite
      assert entry.rewrite == ["A-1", "A-2", "A-3", "A-4"]
      assert entry.counts == %{not_started: 3, in_progress: 0, done: 0}
    end

    test "An item with no data kind is grouped by its epic_key" do
      entries = split([%StagedItem{run_id: 1, key: "A-2", status_category: "todo", data: %{}}])

      assert [%{epic_key: nil, rewrite: ["A-2"]}] = entries
    end

    test "Entries and keys are ordered by project and issue number" do
      items = [
        issue("B-2", "todo"),
        issue("A-12", "todo", "A-10"),
        issue("A-3", "todo", "A-2"),
        issue("A-9", "todo"),
        issue("A-20", "todo", "A-10"),
        issue("A-11", "todo", "A-10"),
        issue("A-100", "todo")
      ]

      entries = split(items)

      assert Enum.map(entries, &{&1.epic_key, &1.project}) ==
               [{"A-2", "A"}, {"A-10", "A"}, {nil, "A"}, {nil, "B"}]

      assert entry_for(entries, "A-10").rewrite == ["A-11", "A-12", "A-20"]
      assert entry_for(entries, nil, "A").rewrite == ["A-9", "A-100"]
      assert split(Enum.reverse(items)) == entries
    end

    test "No items give no entries" do
      assert split([]) == []
    end

    test "An item of another run raises" do
      assert_raise ArgumentError, "staged item belongs to another run", fn ->
        split([issue("A-1", "todo"), %{issue("A-2", "todo") | run_id: 2}])
      end
    end

    test "An item with no key raises" do
      assert_raise ArgumentError, "staged item has no key", fn ->
        split([%StagedItem{run_id: 1, key: nil, status_category: "todo"}])
      end
    end
  end
end
