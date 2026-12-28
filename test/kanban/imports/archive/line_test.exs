defmodule Kanban.Imports.Archive.LineTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.Archive.Line
  alias Kanban.Imports.HiddenFiles

  @marker %{"restricted?" => true}
  @none MapSet.new()

  defp file(id, name, overrides \\ %{}) do
    Map.merge(
      %{"external_id" => id, "filename" => name, "size" => 10, "restricted?" => false},
      overrides
    )
  end

  defp comment(id, body, restricted?),
    do: %{
      "external_id" => id,
      "body" => body,
      "restricted?" => restricted?,
      "author" => %{"name" => "Ana"}
    }

  defp file_change(from_id, to_id, from, to),
    do: %{
      "field" => "Attachment",
      "from_id" => from_id,
      "to_id" => to_id,
      "from" => from,
      "to" => to
    }

  test "an issue with nothing hidden is kept as it was staged" do
    data = %{
      "external_id" => "10001",
      "key" => "STRA-1",
      "title" => "Éclair\nwith a line break",
      "reporter" => %{"email" => "ana@example.com", "account_id" => "acc-1"},
      "comments" => [comment("1", "Seen", false)],
      "attachments" => [file("50", "shot.png")],
      "transitions" => [
        %{"field" => "status", "from" => "To Do", "to" => "Done"},
        file_change(nil, "50", nil, "shot.png")
      ]
    }

    assert Line.build("10001", data, @none) == data
  end

  test "an issue without a key, comments, files or changelog is kept" do
    data = %{"external_id" => "10001", "key" => nil, "comments" => nil}

    assert Line.build("10001", data, @none) == data
  end

  test "a restricted comment is only counted" do
    seen = comment("1", "Seen", false)
    data = %{"comments" => [seen, comment("2", nil, true)]}

    assert Line.build("1", data, @none) == %{"comments" => [seen, @marker]}
  end

  test "a comment or a file that does not say it is visible counts as restricted" do
    data = %{
      "comments" => [
        "1" |> comment("Unknown", false) |> Map.delete("restricted?"),
        comment("2", "Null", nil)
      ],
      "attachments" => [
        "50" |> file("a.txt") |> Map.delete("restricted?"),
        file(nil, "b.txt"),
        "c.txt"
      ]
    }

    assert Line.build("1", data, @none) == %{
             "comments" => [@marker, @marker],
             "attachments" => [@marker, @marker, @marker]
           }
  end

  test "a restricted file's name is nowhere on the line, the changelog included" do
    data = %{
      "attachments" => [file("50", "shot.png"), file("51", "salaries.xlsx", @marker)],
      "transitions" => [
        file_change(nil, "50", nil, "shot.png"),
        file_change(nil, "51", nil, "salaries.xlsx"),
        file_change("51", nil, "salaries.xlsx", nil),
        # Jira says which file by name only: nothing shows it is a visible one.
        file_change(nil, nil, nil, "salaries.xlsx"),
        # A replaced file: one visible id is not enough.
        file_change("51", "50", "salaries.xlsx", "shot.png")
      ],
      "hidden_file_ids" => ["51"],
      "hidden_file_marks" => ["salaries.xlsx"]
    }

    line = Line.build("10001", data, @none)

    refute Jason.encode!(line) =~ "salaries"
    assert line["attachments"] == [file("50", "shot.png"), @marker]
    assert [%{"to_id" => "50", "from_id" => nil}] = line["transitions"]
    refute Map.has_key?(line, "hidden_file_ids")
    refute Map.has_key?(line, "hidden_file_marks")
  end

  test "the changelog's field name is matched whatever its case and spaces" do
    change = %{file_change(nil, "51", nil, "salaries.xlsx") | "field" => " ATTACHMENT "}

    assert Line.build("1", %{"transitions" => [change]}, @none) == %{"transitions" => []}
  end

  test "a file another issue's restricted comment points at is hidden here" do
    hidden = MapSet.new(["50", HiddenFiles.mark(:number, "51")])

    data = %{
      "attachments" => [
        file("50", "shot.png"),
        file("51", "salaries.xlsx"),
        file("52", "plan.png")
      ],
      "transitions" => [file_change(nil, "51", nil, "salaries.xlsx")]
    }

    assert Line.build("10001", data, hidden) == %{
             "attachments" => [@marker, @marker, file("52", "plan.png")],
             "transitions" => []
           }
  end

  test "a change of a comment is only counted: Jira logs its text, not whether it was visible" do
    removed = %{"field" => " Comment ", "from_id" => "499", "from" => "Salaries", "to" => nil}
    renamed = %{"field" => "summary", "from" => "Comment", "to" => "Comments"}

    assert Line.build("1", %{"transitions" => [removed, renamed]}, @none) ==
             %{"transitions" => [@marker, renamed]}
  end

  test "a restricted worklog is only counted, and an open one kept whole" do
    open = %{"id" => "1", "author" => %{"displayName" => "Ana"}, "timeSpent" => "1h"}
    to_a_role = Map.put(open, "visibility", %{"type" => "role", "value" => "Managers"})
    internal = Map.put(open, "jsdPublic", false)
    public = Map.put(open, "jsdPublic", true)

    fields = fn worklogs ->
      %{"worklog" => %{"name" => "Log work", "value" => %{"worklogs" => worklogs, "total" => 4}}}
    end

    data = %{"fields" => fields.([open, to_a_role, internal, public])}

    assert Line.build("1", data, @none) ==
             %{"fields" => fields.([open, @marker, @marker, public])}
  end

  test "changes of logged time are only counted where a worklog is hidden, or not sent" do
    open = %{"id" => "1", "timeSpent" => "1h"}
    restricted = Map.put(open, "visibility", %{"type" => "role", "value" => "Managers"})

    time =
      for field <- ["WorklogId", "timespent", "timeestimate"],
          do: %{"field" => field, "actor" => %{"name" => "Ana"}, "from" => nil, "to" => "3600"}

    renamed = %{"field" => "summary", "from" => "a", "to" => "b"}

    transitions = fn value ->
      data = %{
        "fields" => %{"worklog" => %{"name" => "Log work", "value" => value}},
        "transitions" => [renamed | time]
      }

      Line.build("1", data, @none)["transitions"]
    end

    marked = [renamed, @marker, @marker, @marker]

    assert transitions.(%{"worklogs" => [open], "total" => 1}) == [renamed | time]
    assert transitions.(%{"worklogs" => [open, restricted], "total" => 2}) == marked
    assert transitions.(%{"worklogs" => [open], "total" => 21}) == marked
    assert transitions.("unknown") == marked

    assert Line.build("1", %{"transitions" => time}, @none) == %{"transitions" => time}
  end

  test "the epic's own parent gets the same rules" do
    initiative = %{
      "external_id" => "777",
      "title" => "Initiative",
      "comments" => [comment("9", "Board only", true)],
      "hidden_file_ids" => ["51"]
    }

    assert Line.build("1", %{"initiative" => initiative}, @none)["initiative"] == %{
             "external_id" => "777",
             "title" => "Initiative",
             "comments" => [@marker]
           }
  end
end
