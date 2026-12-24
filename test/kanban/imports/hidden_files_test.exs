defmodule Kanban.Imports.HiddenFilesTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.HiddenFiles

  @file_on_issue %{external_id: "770021", filename: "Straße.txt"}

  defp hidden?(hidden), do: HiddenFiles.hidden?(@file_on_issue, "50002", MapSet.new(hidden))

  describe "hidden?/3" do
    test "a linked id, the number, the name and the issue each hide a file" do
      assert hidden?(["770021"])
      assert hidden?([HiddenFiles.mark(:number, "770021")])
      assert hidden?([HiddenFiles.mark(:name, "strasse.txt")])
      assert hidden?([HiddenFiles.mark(:issue, "50002")])
    end

    test "another file's do not, nor does a value of another kind" do
      refute hidden?([])

      refute hidden?([
               "50002",
               HiddenFiles.mark(:number, "50002"),
               HiddenFiles.mark(:issue, "770021"),
               HiddenFiles.mark(:name, "other.txt"),
               "strasse.txt"
             ])
    end

    test "a file with no name is still found by its number" do
      file = %{external_id: "7", filename: nil}
      refute HiddenFiles.hidden?(file, "1", MapSet.new([HiddenFiles.mark(:name, "")]))
      assert HiddenFiles.hidden?(file, "1", MapSet.new(["7"]))
    end
  end

  describe "mark/2" do
    test "is short, always the same, and does not show the value" do
      mark = HiddenFiles.mark(:name, "secret-salaries.txt")
      assert mark == HiddenFiles.mark(:name, "secret-salaries.txt")
      assert mark =~ ~r/\A:[A-Za-z0-9_-]{16}\z/
    end
  end
end
