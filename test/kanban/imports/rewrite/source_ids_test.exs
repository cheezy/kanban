defmodule Kanban.Imports.Rewrite.SourceIdsTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.SourceIds

  doctest SourceIds

  defp ids(entries), do: Enum.map(entries, & &1.id)

  defp id_for(entries, text), do: Enum.find(entries, &(&1.text == text)).id

  describe "normalise/1" do
    test "Applies NFC, collapses whitespace, trims and lowercases" do
      decomposed = "Café"
      assert SourceIds.normalise("  #{decomposed}\t is\n\nOPEN now  ") == "café is open now"
    end
  end

  describe "base_id/2" do
    test "Is the prefix and the first 12 hex characters of the SHA-256 of the normalised text" do
      expected = "ac:" <> ("a user can log in" |> Rewrite.sha256_hex() |> String.slice(0, 12))

      assert SourceIds.base_id("ac:", "A user  can log in ") == expected
      assert expected =~ ~r/\Aac:[0-9a-f]{12}\z/
    end

    test "Whitespace-only differences normalise to the same id" do
      assert SourceIds.base_id("ac:", "A user can log in") ==
               SourceIds.base_id("ac:", "  A\tuser\n can   log in  ")
    end

    test "Case and Unicode composition differences normalise to the same id" do
      assert SourceIds.base_id("para:", "CAFÉ") == SourceIds.base_id("para:", "café")
    end
  end

  describe "paragraphs/1" do
    test "Splits prose on blank lines and drops empty paragraphs" do
      text = "First line\nstill first\n\n\n  \nSecond\r\n\r\nThird  \n \n"

      assert SourceIds.paragraphs(text) == ["First line\nstill first", "Second", "Third"]
    end

    test "Empty or missing prose has no paragraphs" do
      assert SourceIds.paragraphs(nil) == []
      assert SourceIds.paragraphs("") == []
      assert SourceIds.paragraphs(" \n\n \t ") == []
    end
  end

  describe "for_issue/1, section 6A.5" do
    test "Id unchanged when a line is added before it" do
      before =
        SourceIds.for_issue(%{
          acceptance_criteria: ["Users can export", "Exports are CSV"],
          checklist: ["Write docs"],
          description: "The export page.\n\nIt lists every board.",
          comments: [%{id: "10231", body: "Looks good.\n\nShip it."}]
        })

      later =
        SourceIds.for_issue(%{
          acceptance_criteria: ["Admins can export too", "Users can export", "Exports are CSV"],
          checklist: ["Add a test", "Write docs"],
          description: "A new opening paragraph.\n\nThe export page.\n\nIt lists every board.",
          comments: [
            %{id: "10230", body: "Earlier comment."},
            %{id: "10231", body: "A new first paragraph.\n\nLooks good.\n\nShip it."}
          ]
        })

      unchanged = [
        "Users can export",
        "Exports are CSV",
        "Write docs",
        "The export page.",
        "It lists every board.",
        "Looks good.",
        "Ship it."
      ]

      for text <- unchanged do
        assert id_for(before, text) == id_for(later, text)
      end
    end

    test "Id changes when its text changes" do
      before =
        SourceIds.for_issue(%{acceptance_criteria: ["Users can export", "Exports are CSV"]})

      later =
        SourceIds.for_issue(%{acceptance_criteria: ["Users can export", "Exports are JSON"]})

      assert id_for(before, "Users can export") == id_for(later, "Users can export")
      refute id_for(before, "Exports are CSV") == id_for(later, "Exports are JSON")
    end

    test "Repeated text numbered" do
      entries =
        SourceIds.for_issue(%{
          checklist: ["Review", "Deploy", "review ", "Review"],
          description: "Deploy\n\nDeploy"
        })

      review = SourceIds.base_id("checklist:", "Review")
      deploy_item = SourceIds.base_id("checklist:", "Deploy")
      deploy_para = SourceIds.base_id("para:", "Deploy")

      assert ids(entries) == [
               review,
               deploy_item,
               review <> "-2",
               review <> "-3",
               deploy_para,
               deploy_para <> "-2"
             ]

      assert entries |> ids() |> Enum.uniq() == ids(entries)
    end

    test "Paragraph ids for prose" do
      entries =
        SourceIds.for_issue(%{
          description: "The export page.\n\nIt lists every board.",
          comments: [
            %{id: "10231", body: "Looks good.\n\nShip it."},
            %{id: 10_232, body: "Ship it."},
            %{id: "10233", body: nil}
          ]
        })

      assert [
               %{id: "para:" <> _, text: "The export page."},
               %{id: "para:" <> _, text: "It lists every board."},
               %{id: "comment:10231:" <> _, text: "Looks good."},
               %{id: "comment:10231:" <> ship_1, text: "Ship it."},
               %{id: "comment:10232:" <> ship_2, text: "Ship it."}
             ] = entries

      assert ship_1 == ship_2
      assert entries |> ids() |> Enum.all?(&(&1 =~ ~r/\A(para|comment:\d+):[0-9a-f]{12}\z/))
    end

    test "Lines get ac: and checklist: ids, in the order ac, checklist, description, comments" do
      entries =
        SourceIds.for_issue(%{
          comments: [%{id: "1", body: "c"}],
          description: "d",
          checklist: ["b"],
          acceptance_criteria: ["a", "  "]
        })

      assert Enum.map(entries, & &1.text) == ["a", "b", "d", "c"]

      assert ids(entries) == [
               SourceIds.base_id("ac:", "a"),
               SourceIds.base_id("checklist:", "b"),
               SourceIds.base_id("para:", "d"),
               SourceIds.base_id("comment:1:", "c")
             ]
    end

    test "An issue with no text has no ids" do
      assert SourceIds.for_issue(%{}) == []

      assert SourceIds.for_issue(%{
               acceptance_criteria: [],
               checklist: [""],
               description: nil,
               comments: []
             }) == []
    end
  end
end
