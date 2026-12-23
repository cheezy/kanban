defmodule Kanban.Reviews.DiffLinesTest do
  @moduledoc """
  `Kanban.Reviews.DiffLines.scan/1` on the layouts that pass for a unified
  patch and still hide their changes (found in W2864's exploratory sessions),
  beside the git shapes that look like them and are readable. The counting
  rules are tested through `Kanban.Reviews.MobileGuard`.
  """
  use ExUnit.Case, async: true

  alias Kanban.ChangedFiles.Backfill
  alias Kanban.Reviews.DiffLines

  @file_line "diff --git a/a.ex b/a.ex\n"

  describe "scan/1 on a word diff" do
    for {name, line} <- [
          {"an indented change", "   [-old-]{+new+}"},
          {"an indented removal", "    [-gone-]"},
          {"an indented addition", "  {+added+}"},
          {"a change inside an indented line", "  value [-old-]{+new+} end"},
          {"a one-letter word", "  {+é+}"}
        ] do
      # The changed pair below it leaves the marks as the only sign.
      test "#{name} is unreadable" do
        diff = "@@ -1,2 +1,2 @@\n" <> unquote(line) <> "\n-a\n+b\n"

        assert DiffLines.scan(diff).unreadable
      end
    end

    test "is unreadable beside lines that count as changes" do
      diff = "@@ -1,2 +1,2 @@\n- a list item\n   nested [-old-]{+new+}\n"

      assert %{deletions: 1, unreadable: true} = DiffLines.scan(diff)
    end

    test "marks on a changed line hide nothing, so it is readable" do
      diff = "@@ -1 +1 @@\n-  ~r/[-a-]/\n+  ~r/{+b+}/\n"

      assert %{additions: 1, deletions: 1, unreadable: false} = DiffLines.scan(diff)
    end

    test "context code that only opens or closes a mark is readable" do
      for context <- ["list[-1]", "{+1, -1}", "a -] b [- c", "[--]", "{++}", "x[-", "{+"] do
        diff = "@@ -1,2 +1,2 @@\n #{context}\n-a\n+b\n"

        refute DiffLines.scan(diff).unreadable, context
      end
    end

    test "a very long line of opening marks is read at once" do
      diff = "@@ -1,2 +1,2 @@\n " <> String.duplicate("[-{+", 200_000) <> "\n-a\n+b\n"

      {microseconds, scan} = :timer.tc(fn -> DiffLines.scan(diff) end)

      refute scan.unreadable
      assert microseconds < 2_000_000
    end
  end

  describe "scan/1 on a hunk or a file with no change" do
    test "a hunk of context alone is unreadable" do
      assert DiffLines.scan("@@ -1,2 +1,2 @@\n one\n two\n").unreadable
      assert DiffLines.scan("@@ -1,2 +1,2 @@").unreadable
    end

    test "one empty hunk among others is unreadable" do
      changed = "@@ -1 +1 @@\n-a\n+b\n"
      empty = "@@ -9 +9 @@\n same\n"

      assert DiffLines.scan(changed <> empty).unreadable
      assert DiffLines.scan(empty <> changed).unreadable
      refute DiffLines.scan(changed <> changed).unreadable
    end

    test "an empty hunk before the next file is unreadable" do
      next = @file_line <> "--- a/a.ex\n+++ b/a.ex\n@@ -1 +1 @@\n-a\n+b\n"

      assert DiffLines.scan("@@ -1 +1 @@\n same\n" <> next).unreadable
    end

    test "a file line with nothing after it, or with only an index line, is unreadable" do
      assert DiffLines.scan(@file_line).unreadable
      assert DiffLines.scan(@file_line <> "index 1111111..2222222 100644\n").unreadable
      assert DiffLines.scan("index 1111111..2222222 100644\n").unreadable
      assert DiffLines.scan(@file_line <> @file_line <> "@@ -1 +1 @@\n-a\n+b\n").unreadable
    end

    test "a file's line and headers followed by its hunk are readable" do
      for file_line <- [@file_line, "diff -Nru a/a.ex b/a.ex\n", "diff -r 1f2e a.ex\n"] do
        diff =
          file_line <> "index 1111111..2222222\n--- a/a.ex\n+++ b/a.ex\n@@ -1 +1 @@\n-a\n+b\n"

        assert %{additions: 1, deletions: 1, unreadable: false} = DiffLines.scan(diff)
      end
    end
  end

  describe "scan/1 on text that starts like a header" do
    for text <- [
          "diff omitted",
          "diff too large, see the branch",
          "index omitted",
          "index of the changed files",
          "\\ omitted",
          "\\ No newline at end of file",
          "Binary files were changed",
          "Binary files a/a.ex and b/a.ex were changed",
          "Binary files differ",
          "old mode kept",
          "new file mode to follow",
          "similarity index unknown",
          "rename from the old name to the new one",
          "copy to follow",
          "GIT binary patch"
        ] do
      test "#{inspect(text)} is unreadable" do
        assert DiffLines.scan(unquote(text)).unreadable
      end
    end

    test "it is unreadable beside a real change too" do
      hunk = "@@ -1 +1 @@\n-a\n+b\n"

      assert DiffLines.scan("diff omitted\n" <> hunk).unreadable
      assert DiffLines.scan(hunk <> "index omitted\n").unreadable
      assert DiffLines.scan(@file_line <> "\\ omitted\n" <> hunk).unreadable
    end
  end

  # A pattern with a wildcard on each side of the "and" raised on the first of
  # these, which a board member can store, and every reviewer's queue reads it.
  describe "scan/1 on long lines that start like a header" do
    for {name, start, repeated} <- [
          {"a binary line", "Binary files ", "x and "},
          {"a binary line of spaces", "Binary files a and b", " "},
          {"an index line", "index ", "0,"},
          {"a similarity line", "diff --git a b\nsimilarity index ", "1"},
          {"a file line", "diff --git ", "a "},
          {"word diff marks", "@@ -1 +1 @@\n ", "[-{+"}
        ] do
      test "#{name} of several hundred kilobytes is unreadable and raises nothing" do
        diff = unquote(start) <> String.duplicate(unquote(repeated), 100_000)

        assert DiffLines.scan(diff).unreadable
      end
    end

    test "a real binary line with a long name stays readable" do
      name = String.duplicate("a and ", 50_000)
      diff = @file_line <> "Binary files a/#{name} and b/#{name}x differ\n"

      refute DiffLines.scan(diff).unreadable
    end

    @tag timeout: 10_000
    test "many long lines take no time" do
      line = "Binary files " <> String.duplicate("x and ", 1000) <> "\n"

      assert %{unreadable: true} = line |> String.duplicate(400) |> DiffLines.scan()
    end
  end

  describe "scan/1 on a change git writes without a hunk" do
    for {name, headers} <- [
          {"an empty new file", "new file mode 100644\nindex 0000000..e69de29\n"},
          {"an empty deleted file", "deleted file mode 100644\nindex e69de29..0000000\n"},
          {"a mode change", "old mode 100644\nnew mode 100755\n"},
          {"a rename", "similarity index 100%\nrename from a.ex\nrename to lib/b c.ex\n"},
          {"a copy", "similarity index 100%\ncopy from a.ex\ncopy to b.ex\n"},
          {"a changed binary",
           "index 1111111..2222222 100644\nBinary files a/a.ex and b/a.ex differ\n"}
        ] do
      test "#{name} is readable and counts no lines" do
        assert DiffLines.scan(@file_line <> unquote(headers)) ==
                 %{additions: 0, deletions: 0, truncated: false, unreadable: false}
      end
    end

    test "CRLF line ends keep it readable" do
      diff = "diff --git a/a.ex b/a.ex\r\nold mode 100644\r\nnew mode 100755\r\n"

      refute DiffLines.scan(diff).unreadable
    end

    test "nothing, blank text and the binary placeholder are readable" do
      for diff <- ["", "\n", "  \n\t", Backfill.binary_placeholder()] do
        refute DiffLines.scan(diff).unreadable, inspect(diff)
      end
    end
  end

  test "scan/1 reads what git itself writes for a real change" do
    diff = """
    diff --git a/a.ex b/a.ex
    index 1111111..2222222 100644
    --- a/a.ex
    +++ b/a.ex
    @@ -1,3 +1,3 @@ defmodule A do
       kept
    -  old
    \\ No newline at end of file
    +  new
    \\ No newline at end of file
    """

    assert DiffLines.scan(diff) ==
             %{additions: 1, deletions: 1, truncated: false, unreadable: false}
  end
end
