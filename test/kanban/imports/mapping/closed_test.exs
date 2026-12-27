defmodule Kanban.Imports.Mapping.ClosedTest do
  # Pure functions over hand-built items: no Repo, so any insert would fail.
  use ExUnit.Case, async: true

  import Kanban.ImportsFixtures

  alias Kanban.Imports.Mapping.Closed

  doctest Closed

  defp closed(key, resolution, overrides \\ []),
    do: jira_item(key, [status: jira_status(:done), resolution: resolution] ++ overrides)

  defp closed_epic(key, resolution),
    do: jira_epic(key, jira_status(:done), resolution: resolution)

  defp result(item, overrides \\ %{}) do
    status = if item.status.category == :done, do: :completed, else: :in_progress

    Map.merge(
      %{
        external_id: item.external_id,
        skip?: false,
        valid?: true,
        attrs: %{status: status},
        archive: nil
      },
      overrides
    )
  end

  defp results(items), do: Enum.map(items, &result/1)

  defp closed_keys(items, rows \\ [], parents \\ []),
    do: items |> Closed.closed_ids(results(items), rows, parents) |> keys()

  defp keys(ids), do: ids |> Enum.map(&String.replace_prefix(&1, "id-", "")) |> Enum.sort()

  defp duplicates(key),
    do: [
      links: [
        %{type: :duplicates, direction: :outward, external_id: "id-#{key}", external_key: key}
      ]
    ]

  describe "reason/1" do
    test "names each resolution of work that was not done" do
      for {resolution, reason} <- %{
            "Won't Do" => :wontdo,
            "Won't Fix" => :wontdo,
            "Declined" => :wontdo,
            "Cannot Reproduce" => :wontdo,
            "Cancelled" => :cancelled,
            "Canceled" => :cancelled,
            "Duplicate" => :duplicate
          } do
        assert reason_of(resolution) == reason
      end
    end

    test "ignores case, spaces and a typographic apostrophe" do
      assert reason_of("  WON'T DO ") == :wontdo
      assert reason_of("Won’t Fix") == :wontdo
    end

    test "is nil for work that was done, an unknown resolution, and none" do
      for resolution <- ["Done", "Fixed", "Resolved", "Won't", "", nil] do
        assert reason_of(resolution) == nil
      end
    end

    defp reason_of(resolution), do: "PROJ-1" |> closed(resolution) |> Closed.reason()
  end

  describe "closed_ids/4" do
    test "holds the issues closed without being done" do
      items = [closed("PROJ-1", "Won't Do"), closed("PROJ-2", "Done"), closed("PROJ-3", nil)]

      assert closed_keys(items) == ["PROJ-1"]
    end

    test "ignores a resolution left on a reopened issue, and one that is not written" do
      reopened = jira_item("PROJ-1", status: jira_status(:in_progress), resolution: "Won't Do")
      skipped = closed("PROJ-2", "Won't Do")
      invalid = closed("PROJ-3", "Won't Do")
      items = [reopened, skipped, invalid]

      results = [
        result(reopened),
        result(skipped, %{skip?: true}),
        result(invalid, %{valid?: false})
      ]

      assert Closed.closed_ids(items, results, [], []) == MapSet.new()
    end

    test "a resolution from before the work was finished says nothing about it" do
      resolved_at = ~U[2026-10-05 10:00:00Z]
      finished_at = ~U[2026-10-06 10:00:00Z]
      overrides = [resolution: "Won't Do", resolved_at: resolved_at]

      # In a status the mapping counts as Done, and Jira does not.
      reopened = jira_item("PROJ-1", [status: jira_status(:in_progress)] ++ overrides)
      # Still done in Jira, so its resolution holds.
      done = jira_item("PROJ-2", [status: jira_status(:done)] ++ overrides)

      closed_ids = fn completed_at ->
        attrs = %{status: :completed, completed_at: completed_at}
        items = [reopened, done]

        items
        |> Closed.closed_ids(Enum.map(items, &result(&1, %{attrs: attrs})), [], [])
        |> keys()
      end

      assert closed_ids.(finished_at) == ["PROJ-2"]
      assert closed_ids.(resolved_at) == ["PROJ-1", "PROJ-2"]
    end

    test "an epic counts when nothing alive is under it" do
      epic = closed_epic("PROJ-1", "Cancelled")

      assert closed_keys([epic]) == ["PROJ-1"]

      assert closed_keys([epic, closed("PROJ-2", "Won't Do", jira_under("PROJ-1"))]) ==
               ["PROJ-1", "PROJ-2"]
    end

    test "an epic with an open or a done child does not count" do
      epic = closed_epic("PROJ-1", "Cancelled")
      open = jira_item("PROJ-2", [status: jira_status(:in_progress)] ++ jira_under("PROJ-1"))
      done = closed("PROJ-3", "Done", jira_under("PROJ-1"))

      assert closed_keys([epic, open]) == []
      assert closed_keys([epic, done]) == []
    end

    test "finds a live sub-task through a story that is not imported" do
      epic = closed_epic("PROJ-1", "Cancelled")
      # Jira left out the kind of the story's parent.
      story = jira_item("PROJ-2", jira_under("PROJ-1", nil))
      subtask = closed("PROJ-3", "Done", jira_subtask_of("PROJ-2"))

      assert closed_keys([epic, subtask], [], [story]) == []
      # Without the story nothing leads to the epic.
      assert closed_keys([epic, subtask]) == ["PROJ-1"]
    end

    test "an epic with not-started work, rewritten, left in Jira or held, does not count" do
      items = [closed_epic("PROJ-1", "Cancelled")]
      row = %{epic_key: "PROJ-1", rewrite: [], restricted_held: []}

      assert closed_keys(items, [%{row | rewrite: ["PROJ-2"]}]) == []
      assert closed_keys(items, [%{row | restricted_held: ["PROJ-2"]}]) == []
      assert closed_keys(items, [row]) == ["PROJ-1"]
      assert closed_keys(items, [%{row | epic_key: nil, rewrite: ["PROJ-9"]}]) == ["PROJ-1"]
    end
  end

  describe "leave_out/3" do
    test "takes the items and their results out together, in order" do
      [one, two, three] = items = for n <- 1..3, do: closed("PROJ-#{n}", nil)
      [first, _second, third] = results = results(items)

      assert Closed.leave_out(items, results, MapSet.new(["id-PROJ-2"])) ==
               {[one, three], [first, third], [two]}
    end
  end

  describe "put_archive/4" do
    defp archives(items, ids, opts \\ [board_of: & &1.container_ref]) do
      items
      |> Closed.put_archive(results(items), MapSet.new(ids, &"id-#{&1}"), opts)
      |> Map.new(&{String.replace_prefix(&1.external_id, "id-", ""), &1.archive})
    end

    test "notes the resolution as Jira spells it, and only on the given items" do
      items = [
        closed("PROJ-1", " Won't Fix "),
        closed("PROJ-2", "Cancelled"),
        closed("PROJ-3", "Won't Do")
      ]

      assert archives(items, ["PROJ-1", "PROJ-2"]) == %{
               "PROJ-1" => %{reason: :wontdo, note: "Imported: Won't Fix", original_id: nil},
               "PROJ-2" => %{reason: :cancelled, note: "Imported: Cancelled", original_id: nil},
               "PROJ-3" => nil
             }
    end

    test "a duplicate of an item on the same board points at it" do
      items = [closed("PROJ-1", "Duplicate", duplicates("PROJ-2")), closed("PROJ-2", nil)]

      assert archives(items, ["PROJ-1"])["PROJ-1"] ==
               %{reason: :duplicate, note: nil, original_id: "id-PROJ-2"}
    end

    test "asks board_of for the boards" do
      items = [closed("PROJ-1", "Duplicate", duplicates("OPS-2")), closed("OPS-2", nil)]

      assert %{reason: :wontdo, note: "Imported: duplicate of OPS-2", original_id: "id-OPS-2"} =
               archives(items, ["PROJ-1"])["PROJ-1"]

      assert %{reason: :duplicate} =
               archives(items, ["PROJ-1"], board_of: fn _item -> "one" end)["PROJ-1"]
    end

    test "a key that is not an issue key never reaches the note" do
      link = %{type: :duplicates, direction: :outward, external_id: "9", external_key: "<b>x</b>"}
      items = [closed("PROJ-1", "Duplicate", links: [link]), closed("PROJ-2", "Duplicate")]

      assert %{"PROJ-1" => %{note: "Imported: Duplicate"}, "PROJ-2" => %{note: note}} =
               archives(items, ["PROJ-1", "PROJ-2"])

      assert note == "Imported: Duplicate"
    end
  end
end
