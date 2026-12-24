defmodule Kanban.Imports.Sources.JiraCloud.Normalize.MentionsTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.HiddenFiles
  alias Kanban.Imports.Sources.JiraCloud.Normalize.Mentions

  defp marks(text, opts \\ []),
    do: Mentions.marks([text], Keyword.get(opts, :shown, []), Keyword.get(opts, :own, []))

  defp names?(text, name, opts \\ []), do: HiddenFiles.mark(:name, name) in marks(text, opts)

  describe "marks/3 of file names" do
    test "a name anywhere in a line, whatever is around it" do
      for text <- [
            "zqother.txt",
            "See ZQOTHER.TXT.",
            "(zqother.txt)",
            "ann:zqother.txt, please",
            "https://x.atlassian.net/files/zqother.txt?x=1",
            "first line\nzqother.txt\nlast line",
            "最新のzqother.txtを確認"
          ] do
        assert {text, true} == {text, names?(text, "zqother.txt")}
      end
    end

    test "a name of several words, or with dots, dashes and digits" do
      assert names?("Ann, open the Q3 2026 - pay (v1.2).xlsx now", "q3 2026 - pay (v1.2).xlsx")
      assert names?("see backup.tar.gz", "backup.tar.gz")
      assert names?("a file.7z", "file.7z")
      assert names?("the .env file", ".env")
      assert names?("給与.xlsx", "給与.xlsx")
      assert names?("résumé.pdf", "résumé.pdf")
    end

    test "a name after a dash, dots or an underscore that is no part of it" do
      for text <- [
            "The numbers—zqother.txt—are wrong",
            "The numbers –zqother.txt",
            "The numbers--zqother.txt",
            "See…zqother.txt",
            "See...zqother.txt",
            "-zqother.txt",
            "See _zqother.txt_ first"
          ] do
        assert {text, true} == {text, names?(text, "zqother.txt")}
      end

      # Read as part of the name too.
      assert names?("See Q3—pay.txt", "q3-pay.txt")
      assert names?("See Q3...pay.txt", "q3...pay.txt")
    end

    test "not a part of a longer name, nor a line without an extension" do
      refute names?("old_other.txt", "other.txt")
      refute names?("log-2026.txt", "2026.txt")
      refute names?("Paid the q3\nreport.txt", "q3 report.txt")
      refute names?("other.txtx", "other.txt")
      assert marks("Version 1.2 is out. Thanks.") == []
    end

    test "a name of the issue's own files is left to that issue" do
      refute names?("See image.png", "image.png", own: ["image.png"])
      assert names?("See image.png", "image.png", own: ["other.png", nil])
    end

    test "Jira's link to another issue's file counts even then" do
      own = [own: ["image.png"]]
      assert names?("[STRA-2^image.png]", "image.png", own)
      assert names?("[STRA-2^Image.png|thumbnail]", "image.png", own)
      refute names?("[^image.png]", "image.png", own)
    end

    test "a file shown counts by its whole name, with an extension or not" do
      assert names?("", "scan", shown: ["scan", nil])
      refute names?("", "scan", shown: ["scan"], own: ["scan"])
    end

    test "a name is looked for from the nearest 40 places before its extension" do
      words = fn count -> Enum.map_join(1..count, " ", &"w#{rem(&1, 10)}") end
      assert names?("x y " <> words.(39) <> ".txt", "y " <> words.(39) <> ".txt")
      refute names?("x y " <> words.(39) <> ".txt", "x y " <> words.(39) <> ".txt")
    end
  end

  describe "marks/3 of long text" do
    test "a name can have the 255 characters Jira allows, and no more is looked at" do
      longest = String.duplicate("給", 251) <> ".txt"
      assert names?(longest, longest)

      dotted = String.duplicate("a.", 16_000)
      assert length(marks(dotted)) == 509
    end
  end

  describe "marks/3 of numbers and archives" do
    test "a number of five digits or more that stands by itself" do
      number = HiddenFiles.mark(:number, "770021")
      assert number in marks("attachment 770021 on STRA-2")
      assert number in marks("#770021.")

      for text <- ["1770021", "x770021", "https://x.io/browse/A-1?focusedCommentId=770021"],
          do: refute(number in marks(text))

      assert marks("Paid 2026 of 9999") == []
    end

    test "the issue whose files are linked to as one archive" do
      issue = HiddenFiles.mark(:issue, "50002")
      assert issue in marks("https://x.atlassian.net/secure/attachmentzip/50002.zip")
      assert issue in marks("https://x.atlassian.net/secure/attachmentzip/unzip/50002/7%5B0%5D/")
      refute issue in marks("https://x.atlassian.net/secure/attachment/50002/a.zip")
    end

    test "text that is empty or not valid raises nothing" do
      assert Mentions.marks([], [], []) == []
      assert marks("\n\r\n") == []
      assert is_list(marks(<<255, 254, ".txt">>))
    end
  end
end
