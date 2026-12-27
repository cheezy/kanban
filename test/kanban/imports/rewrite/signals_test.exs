defmodule Kanban.Imports.Rewrite.SignalsTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.Rewrite.Signals

  doctest Signals

  @as_of ~U[2026-12-01 12:00:00Z]

  # An issue with nothing to point out: `overrides` take one thing away.
  @complete %{
    "body" => String.duplicate("x", 100) <> "\n\n## Acceptance criteria\n\n- Exports a file",
    "updated_at" => "2026-11-30T12:00:00Z",
    "estimate" => 3,
    "time_estimate_seconds" => nil
  }

  defp issue_signals(overrides),
    do: @complete |> Map.merge(overrides) |> Signals.issue_signals(@as_of)

  # A body long enough not to be thin, with `text` on lines of its own.
  defp body(text), do: String.duplicate("word ", 30) <> "\n\n" <> text

  defp row(id, rewrite, overrides \\ %{}),
    do: Map.merge(%{id: id, epic_key: id, import: [], rewrite: rewrite}, overrides)

  describe "issue_signals/2" do
    test "a complete issue has none" do
      assert issue_signals(%{}) == []
    end

    test "an issue with nothing filled in has every signal of its own, in order" do
      assert Signals.issue_signals(%{"updated_at" => "2020-01-01T00:00:00Z"}, @as_of) ==
               [:thin_description, :no_acceptance_criteria, :stale, :no_estimate]
    end

    test "a missing, blank or short description is thin" do
      for body <- [nil, "", " \n ", "Do it"] do
        assert :thin_description in issue_signals(%{"body" => body}), inspect(body)
      end
    end

    test "a description of 100 characters is not thin, and one of 99 is, spaces around it aside" do
      refute :thin_description in issue_signals(%{"body" => String.duplicate("é", 100)})
      assert :thin_description in issue_signals(%{"body" => String.duplicate("é", 99)})
      assert :thin_description in issue_signals(%{"body" => String.duplicate("é", 99) <> "\n  "})
    end

    test "a checklist reads as acceptance criteria" do
      for text <- [
            "- [ ] Exports",
            "- [x] Exports",
            "- Group\n  - [ ] Exports",
            "> - [ ] Exports"
          ] do
        refute :no_acceptance_criteria in issue_signals(%{"body" => body(text)}), text
      end
    end

    test "an acceptance criteria heading reads as acceptance criteria" do
      for text <- [
            "# Acceptance criteria",
            "### ACCEPTANCE CRITERIA for the export",
            "## 3. Acceptance criterion",
            "**Acceptance criteria**",
            "**Acceptance criteria (draft):**",
            "Acceptance criteria:\nExports",
            "Acceptance criteria: exports a file",
            "| **Acceptance criteria** | Exports |",
            "## Definition of done",
            "## AC",
            "**AC:** exports a file",
            "AC1: exports a file"
          ] do
        refute :no_acceptance_criteria in issue_signals(%{"body" => body(text)}), text
      end
    end

    test "a heading in italics reads as acceptance criteria" do
      for text <- [
            "_Acceptance criteria_",
            "_Acceptance criteria:_ exports a file",
            "**_Acceptance criteria_**",
            "## _Acceptance criteria_",
            "## The _acceptance criteria_ of the export",
            "_AC_"
          ] do
        refute :no_acceptance_criteria in issue_signals(%{"body" => body(text)}), text
      end

      assert :no_acceptance_criteria in issue_signals(%{
               "body" => body("_Acceptance criteria_ are missing")
             })
    end

    test "a heading in a panel or a table cell reads as acceptance criteria" do
      for text <- [
            "> **Note:** ## Acceptance criteria\n>\n> - Exports a file",
            "> **Note:** **Acceptance criteria**",
            "> **Note:** Acceptance criteria:",
            "> **Note:** - [ ] Exports a file",
            "| Acceptance criteria | - Exports a file |",
            "| Acceptance criteria |\n| --- |\n| Exports a file |",
            "| Scope | ### Acceptance criteria |",
            "| - [ ] one - [x] two | x |"
          ] do
        refute :no_acceptance_criteria in issue_signals(%{"body" => body(text)}), text
      end

      assert :no_acceptance_criteria in issue_signals(%{
               "body" => body("> **Note:** Ask the team first\n\n| Scope | Exports |")
             })
    end

    test "a heading that is numbered, plural or says more reads as acceptance criteria" do
      for text <- [
            "## 1. AC",
            "## AC for the export",
            "## AC (draft)",
            "## ACs",
            "**ACs:**",
            "### AC1 - Every line",
            "AC1 - exports a file",
            "AC-1: exports a file",
            "AC #2: exports a file",
            "AC 1. exports a file",
            "✅ **Acceptance criteria**",
            "1. Acceptance criteria:",
            "1. **Acceptance criteria**",
            "Acceptance criteria (must have):",
            "Acceptance criteria for the export:",
            "Definition of Done (DoD)",
            "Acceptance criteria：exports a file"
          ] do
        refute :no_acceptance_criteria in issue_signals(%{"body" => body(text)}), text
      end

      for text <- [
            "Acceptance criteria for the export are missing",
            "AC for the server room",
            "## Accelerate",
            "**Deploy** once the acceptance criteria are met",
            "#12 needs a look"
          ] do
        assert :no_acceptance_criteria in issue_signals(%{"body" => body(text)}), text
      end
    end

    test "attached files, web addresses and table borders do not make a description" do
      for text <- [
            String.duplicate("[image: Screenshot 2026-12-01 at 10.22.33.png] (attached)\n", 4),
            String.duplicate("[file] (attached) ", 12),
            "[Spec](https://example.com/#{String.duplicate("a", 200)})",
            String.duplicate("|  |  |  |\n| --- | --- | --- |\n", 10)
          ] do
        assert :thin_description in issue_signals(%{"body" => text}), text

        refute :thin_description in issue_signals(%{
                 "body" => text <> String.duplicate("word ", 21)
               })
      end
    end

    test "a very long line of anything is read, never raised on" do
      for start <- ["ACx", "#", "######", "**", "- ", "> ", "- [", "[image: ", "> **Note:**"],
          filler <- [" ", "a ", "acx ", "> ", "| ", "1", "acceptance ", "_", "\n", "[image: "] do
        line = start <> String.duplicate(filler, 200_000) <> "x"

        assert :no_acceptance_criteria in issue_signals(%{"body" => line}),
               inspect({start, filler})
      end

      for filler <- [" ", "1", "\t"] do
        line = "AC" <> String.duplicate(filler, 200_000) <> "x"
        assert :no_acceptance_criteria in issue_signals(%{"body" => line}), inspect(filler)
      end
    end

    test "a mention in a sentence, or a word that only starts like one, does not" do
      for text <- [
            "",
            "- Exports a file",
            "We still need acceptance criteria for this.",
            "Acceptance criteria are missing here",
            "AC adapters fail",
            "AC 220V only",
            "## Accept the terms",
            "Access: everyone"
          ] do
        assert :no_acceptance_criteria in issue_signals(%{"body" => body(text)}), text
      end
    end

    test "an issue not updated for 180 days is stale, and one updated a second later is not" do
      at = DateTime.add(@as_of, -180, :day)

      assert :stale in issue_signals(%{"updated_at" => DateTime.to_iso8601(at)})

      refute :stale in issue_signals(%{
               "updated_at" => at |> DateTime.add(1, :second) |> DateTime.to_iso8601()
             })
    end

    test "an issue whose last update is missing or unreadable is not called stale" do
      for updated_at <- [nil, "yesterday", 5] do
        refute :stale in issue_signals(%{"updated_at" => updated_at}), inspect(updated_at)
      end
    end

    test "story points or a time estimate count as an estimate, zero included" do
      assert :no_estimate in issue_signals(%{"estimate" => nil})

      refute :no_estimate in issue_signals(%{"estimate" => 0})
      refute :no_estimate in issue_signals(%{"estimate" => 0.5})
      refute :no_estimate in issue_signals(%{"estimate" => nil, "time_estimate_seconds" => 3600})
    end
  end

  describe "repeated_titles/2" do
    test "finds titles of the same words in another epic, whatever their case, order or marks" do
      rows = [row("P-1", ["P-1", "P-2", "P-3"]), row("P-10", ["P-11"], %{import: ["P-10"]})]

      titles = %{
        "P-2" => "Add a login page!",
        "P-3" => "Something else",
        "P-11" => "Login page: add"
      }

      assert Signals.repeated_titles(rows, titles) == MapSet.new(["P-2", "P-11"])
    end

    test "titles that differ only in a version are not the same" do
      rows = [row("P-1", ["P-2", "P-3"]), row("P-10", ["P-11", "P-12"])]

      titles = %{
        "P-2" => "Release 1.2",
        "P-3" => "Ship 3.0.",
        "P-11" => "Release 2.1",
        "P-12" => "ship: 3.0"
      }

      assert Signals.repeated_titles(rows, titles) == MapSet.new(["P-3", "P-12"])
    end

    test "a title repeated only within one epic is not one" do
      rows = [row("P-1", ["P-2", "P-3"]), row("P-10", ["P-11"])]
      titles = %{"P-2" => "Fix login", "P-3" => "Fix login", "P-11" => "Fix logout"}

      assert Signals.repeated_titles(rows, titles) == MapSet.new()
    end

    test "titles that differ by a number or a word are not near-duplicates" do
      rows = [row("P-1", ["P-2", "P-3"]), row("P-10", ["P-11", "P-12"])]

      titles = %{
        "P-2" => "Sprint 1 clean-up",
        "P-11" => "Sprint 2 clean-up",
        "P-3" => "Export to CSV",
        "P-12" => "Export to PDF"
      }

      assert Signals.repeated_titles(rows, titles) == MapSet.new()
    end

    test "an issue with no epic and an imported one both count as elsewhere" do
      no_epic = row("no_epic:P", [], %{epic_key: nil, import: ["P-20"]})
      titles = %{"P-2" => "Fix login", "P-20" => "Fix login"}

      assert "P-2" in Signals.repeated_titles([row("P-1", ["P-2"]), no_epic], titles)
    end

    test "an epic's own title, a missing title and one with no words are left out" do
      rows = [row("P-1", ["P-1", "P-2", "P-3"]), row("P-10", ["P-10", "P-11", "P-12"])]

      titles = %{
        "P-1" => "Billing",
        "P-11" => "Billing",
        "P-2" => "???",
        "P-12" => "...",
        "P-3" => nil
      }

      assert Signals.repeated_titles(rows, titles) == MapSet.new()
    end

    test "titles in other scripts are compared too" do
      rows = [row("P-1", ["P-2"]), row("P-10", ["P-11"])]
      titles = %{"P-2" => "ログイン画面", "P-11" => "「ログイン画面」"}

      assert Signals.repeated_titles(rows, titles) == MapSet.new(["P-2", "P-11"])
    end

    test "a title of only articles is still compared" do
      rows = [row("P-1", ["P-2", "P-3"]), row("P-10", ["P-11"])]
      titles = %{"P-2" => "A", "P-3" => "The", "P-11" => "a"}

      assert Signals.repeated_titles(rows, titles) == MapSet.new(["P-2", "P-11"])
    end
  end

  describe "by_row/4" do
    test "counts each signal of a row's issues, in the order of signals/0" do
      rows = [row("P-1", ["P-1", "P-2", "P-3"]), row("P-10", ["P-11"])]

      issue_signals = %{
        "P-2" => [:no_acceptance_criteria, :no_estimate],
        "P-3" => [:thin_description, :no_estimate],
        "P-11" => [:stale]
      }

      titles = %{"P-2" => "Fix login", "P-11" => "Fix login"}

      assert Signals.by_row(rows, issue_signals, titles, %{"P-3" => 5}) == %{
               "P-1" => [
                 thin_description: 1,
                 no_acceptance_criteria: 1,
                 no_estimate: 2,
                 repeated_title: 1,
                 many_sub_tasks: 1
               ],
               "P-10" => [stale: 1, repeated_title: 1]
             }
    end

    test "an epic with no signals shows none" do
      rows = [row("P-1", ["P-2"]), row("P-10", [], %{import: ["P-11"]})]

      assert Signals.by_row(rows, %{"P-2" => []}, %{}, %{}) == %{}
    end

    test "an issue has many sub-tasks from five on, and only one to rewrite is counted" do
      rows = [row("P-1", ["P-1", "P-2", "P-3"], %{import: ["P-4"]})]
      sub_tasks = %{"P-1" => 9, "P-2" => 5, "P-3" => 4, "P-4" => 6, nil => 7}

      assert Signals.by_row(rows, %{}, %{}, sub_tasks) == %{"P-1" => [many_sub_tasks: 1]}
    end

    test "an epic that is all there is to rewrite is counted itself, but not its title" do
      rows = [row("P-1", ["P-1"], %{import: ["P-2"]}), row("P-10", ["P-11"])]
      issue_signals = %{"P-1" => [:thin_description, :no_estimate], "P-11" => []}
      titles = %{"P-1" => "Fix login", "P-11" => "Fix login"}

      assert Signals.by_row(rows, issue_signals, titles, %{}) ==
               %{"P-1" => [thin_description: 1, no_estimate: 1]}
    end

    test "an epic with one issue counts that issue, and not the epic itself" do
      rows = [row("P-1", ["P-1", "P-2"])]
      issue_signals = %{"P-1" => [:thin_description], "P-2" => [:thin_description]}

      assert Signals.by_row(rows, issue_signals, %{}, %{}) == %{"P-1" => [thin_description: 1]}
    end

    test "started and done issues are not counted, only compared by title" do
      rows = [row("P-1", ["P-2"], %{import: ["P-3"]}), row("P-10", [], %{import: ["P-11"]})]
      titles = %{"P-2" => "Fix login", "P-3" => "Fix logout", "P-11" => "Fix login"}

      assert Signals.by_row(rows, %{"P-2" => [], "P-3" => [:stale]}, titles, %{}) ==
               %{"P-1" => [repeated_title: 1]}
    end

    test "no rows give no signals" do
      assert Signals.by_row([], %{}, %{}, %{}) == %{}
    end
  end

  test "signals/0 names every signal section 6A.2 lists, and the thresholds are the design's" do
    assert Signals.signals() ==
             [
               :thin_description,
               :no_acceptance_criteria,
               :stale,
               :no_estimate,
               :repeated_title,
               :many_sub_tasks
             ]

    assert Signals.min_description_length() == 100
    assert Signals.stale_days() == 180
    assert Signals.many_sub_tasks() == 5
  end
end
