defmodule Kanban.Reviews.MobileGuardTest do
  use ExUnit.Case, async: true

  alias Kanban.ChangedFiles.Backfill
  alias Kanban.Reviews.MobileGuard
  alias Kanban.Reviews.MobileReview
  alias Kanban.Tasks.Task

  defp added(n), do: Enum.map_join(1..n//1, "\n", &"+line #{&1}")

  defp entry(path, diff), do: %{"path" => path, "diff" => diff, "diff_url" => nil}

  defp task(entries, actual),
    do: %Task{changed_files: entries, actual_files_changed: actual}

  defp size_of(entries, actual \\ nil), do: entries |> task(actual) |> MobileGuard.size()

  defp large?(entries, actual \\ nil), do: entries |> task(actual) |> MobileGuard.large_change?()

  defp files(n), do: Enum.map(1..n, &entry("lib/file_#{&1}.ex", "+one"))

  describe "limits" do
    test "the constants are 10 files and 500 lines" do
      assert MobileGuard.max_files() == 10
      assert MobileGuard.max_changed_lines() == 500
      assert MobileGuard.limits() == %{max_files: 10, max_changed_lines: 500}

      assert Kanban.Devices.AppPolicy.phone_limits() == %{
               phone_max_files: MobileGuard.max_files(),
               phone_max_lines: MobileGuard.max_changed_lines()
             }
    end
  end

  describe "large_change?/1" do
    test "10 files and 500 lines are allowed; 11 files or 501 lines are large" do
      ten_files = files(10)
      refute large?(ten_files)
      assert large?(files(11))

      five_hundred = [entry("a.ex", added(250)), entry("b.ex", added(250))]
      assert size_of(five_hundred).changed_lines == 500
      refute large?(five_hundred)

      five_hundred_one = [entry("a.ex", added(250)), entry("b.ex", added(251))]
      assert large?(five_hundred_one)

      both_at_limit = Enum.map(1..10, &entry("lib/f#{&1}.ex", added(50)))

      assert size_of(both_at_limit) == %{
               files: 10,
               files_unknown: false,
               changed_lines: 500,
               lines_unknown: false,
               truncated: false
             }

      refute large?(both_at_limit)
    end

    test "a diff cut at the per-diff cap is large" do
      capped = added(3) <> "\n" <> Backfill.truncation_marker() <> "\n"
      size = size_of([entry("a.ex", capped)])

      assert size == %{
               files: 1,
               files_unknown: false,
               changed_lines: 3,
               lines_unknown: false,
               truncated: true
             }

      assert large?([entry("a.ex", capped)])
      refute large?([entry("a.ex", added(3))])
    end

    test "falls back to actual_files_changed when changed_files is empty" do
      size = size_of([], "a.ex, b.ex,,  a.ex , ")

      assert size == %{
               files: 2,
               files_unknown: false,
               changed_lines: 0,
               lines_unknown: false,
               truncated: false
             }

      eleven = Enum.map_join(1..11, ",", &"f#{&1}.ex")
      assert large?([], eleven)
      refute large?([], "a.ex,b.ex")
    end

    test "a task with no files and no diffs is not large" do
      empty = %{
        files: 0,
        files_unknown: false,
        changed_lines: 0,
        lines_unknown: false,
        truncated: false
      }

      assert size_of([]) == empty
      assert MobileGuard.size(%Task{changed_files: nil, actual_files_changed: nil}) == empty
      assert size_of([], "   ") == empty
      refute large?([])
    end

    test "counts newline, semicolon and space separated actual_files_changed" do
      eleven = Enum.map(1..11, &"lib/f#{&1}.ex")

      for separator <- ["\n", ";", " ", "\r\n", "\t", " ; ", ",\n"] do
        text = Enum.join(eleven, separator)
        assert size_of([], text).files == 11, "separator #{inspect(separator)}"
        assert large?([], text)
      end

      ten = Enum.map_join(1..10, "\n", &"lib/f#{&1}.ex")
      assert size_of([], ten).files == 10
      refute large?([], ten)
    end

    test "treats a bare count in actual_files_changed as a large change on a phone" do
      for text <- ["14", "14 files", "files: 14", "(3)", "lib/a.ex and 13 more"] do
        size = size_of([], text)

        assert size.files_unknown, inspect(text)
        assert size.files == 0
        assert large?([], text)
        assert [] |> task(text) |> MobileGuard.check(:phone) == {:error, :too_large_for_phone}
        assert [] |> task(text) |> MobileGuard.check(:tablet) == :ok
      end

      # A path that merely contains digits is a path.
      refute size_of([], "lib/v2.ex, priv/2024/a.sql").files_unknown
    end

    test "counts respelled paths once, matching the review detail's file list" do
      respelled = ["lib/a.ex", "./lib/a.ex", "lib/a.ex ", "lib\\a.ex", "lib//a.ex", "lib/./a.ex"]

      entries = Enum.map(respelled, &entry(&1, "+x"))
      assert size_of(entries).files == 1

      # A free-text list may also carry a location after a path.
      listed = Enum.join(respelled ++ ["lib/a.ex:40", "lib/a.ex#L3"], ",")
      assert size_of([], listed).files == 1

      ten_and_one_respelling = files(10) ++ [entry("./lib/file_1.ex", "+one")]
      assert size_of(ten_and_one_respelling).files == 10
      refute large?(ten_and_one_respelling)

      task = task(ten_and_one_respelling, nil)
      rows = Kanban.Reviews.MobileReview.files(task)
      assert MobileGuard.size(task).files == length(rows)
    end

    test "a stored path that ends like a location is its own file" do
      for suffix <- [":", "#L"] do
        entries = Enum.map(1..11, &entry("data/t#{suffix}#{&1}", "+x"))
        task = task(entries, nil)

        assert MobileGuard.size(task).files == 11, suffix
        assert MobileGuard.large_change?(task)
        assert length(Kanban.Reviews.MobileReview.files(task)) == 11
      end
    end

    test "a stored diff with no usable path makes the files unknown" do
      for path <- ["./", ".//", "././", " ", nil] do
        entries = [entry("lib/a.ex", "+x"), entry(path, "+y")]
        size = size_of(entries)

        assert size.files_unknown, inspect(path)
        assert size.files == 0
        assert size.changed_lines == 2
        assert large?(entries)
        assert entries |> task(nil) |> MobileGuard.check(:phone) == {:error, :too_large_for_phone}
        assert entries |> task(nil) |> MobileGuard.check(:tablet) == :ok
      end
    end

    test "an entry with neither a path nor a diff does not hide actual_files_changed" do
      for junk <- [entry("./", nil), %{}, :not_a_map] do
        assert size_of([junk], "14 files").files_unknown, inspect(junk)
        assert size_of([junk], Enum.map_join(1..11, ",", &"f#{&1}.ex")).files == 11

        task = task([junk], "a.ex, b.ex")
        refute MobileGuard.stored_files?(task)
        assert MobileGuard.size(task).files == 2
        assert task |> MobileReview.files() |> length() == 2
      end

      assert [entry("a.ex", nil)] |> task(nil) |> MobileGuard.stored_files?()
    end

    test "accepts a size map" do
      refute MobileGuard.large_change?(%{
               files: 10,
               changed_lines: 500,
               lines_unknown: false,
               truncated: false
             })

      assert MobileGuard.large_change?(%{
               files: 0,
               changed_lines: 0,
               lines_unknown: false,
               truncated: true
             })

      assert MobileGuard.large_change?(%{
               files: 0,
               files_unknown: true,
               changed_lines: 0,
               lines_unknown: false,
               truncated: false
             })

      assert MobileGuard.large_change?(%{
               files: 1,
               files_unknown: false,
               changed_lines: 0,
               lines_unknown: true,
               truncated: false
             })
    end
  end

  describe "size/1 line counting" do
    test "counts added plus deleted lines and skips file headers, hunks and context" do
      diff = """
      diff --git a/a.ex b/a.ex
      --- a/a.ex
      +++ b/a.ex
      @@ -1,3 +1,3 @@
       context
      -old
      +new
      +another
      """

      assert size_of([entry("a.ex", diff)]).changed_lines == 3
    end

    test "a deleted line whose text began with \"-- \" is still counted" do
      diff = "@@ -1,2 +1,1 @@\n--- a comment\n kept\n"
      assert size_of([entry("a.ex", diff)]).changed_lines == 1
    end

    test ~s(inside a hunk a "--- " line followed by a "+++ " line is two changes, not a header) do
      diff = "--- a/a.ex\n+++ b/a.ex\n@@ -1,2 +1,2 @@\n--- old dashes\n+++ new pluses\n kept\n"
      assert size_of([entry("a.ex", diff)]).changed_lines == 2

      two_files =
        "@@ -1 +1 @@\n-a\n+b\n--- a/b.ex\n+++ b/b.ex\n@@ -3,0 +4 @@\n+c\n"

      assert size_of([entry("a.ex", two_files)]).changed_lines == 3

      # A header that leaves a count out (`@@ -1 +1 @@`) still opens a
      # one-line hunk, so the pair after it is a change, not a file header.
      one_line_hunk = "@@ -1 +1 @@\n--- old dashes\n+++ new pluses\n"
      assert size_of([entry("a.ex", one_line_hunk)]).changed_lines == 2
    end

    test "counts CRLF diffs and a concatenated multi-run patch" do
      # Two runs, each with its own header pair, which never count.
      multi_run = "--- a/a.ex\r\n+++ b/a.ex\r\n+x\r\n-y\r\n--- a/a.ex\r\n+++ b/a.ex\r\n+z\r\n"
      assert size_of([entry("a.ex", multi_run)]).changed_lines == 3

      # A CRLF hunk whose blank context line is "\r\n": read as a context
      # line it closes the hunk, so the header pair after it is skipped. Were
      # the "\r" kept, the hunk would stay open and the pair would count.
      crlf_hunk =
        "@@ -1,2 +1,2 @@\r\n\r\n-a\r\n+b\r\n--- a/b.ex\r\n+++ b/b.ex\r\n@@ -1 +1 @@\r\n-c\r\n+d\r\n"

      assert size_of([entry("a.ex", crlf_hunk)]).changed_lines == 4

      # The truncation marker on a CRLF last line still marks the diff cut.
      capped = "+x\r\n" <> Backfill.truncation_marker() <> "\r\n"
      assert size_of([entry("a.ex", capped)]).truncated

      # Lines that end in a lone carriage return are still lines.
      assert size_of([entry("a.ex", "+a\r+b\r+c")]).changed_lines == 3
    end

    test "a hunk header that understates its hunk hides no lines" do
      pairs = Enum.map_join(1..126, "\n", &"--- old #{&1}\n+++ new #{&1}")
      understated = "@@ -1 +1 @@\n" <> pairs

      assert size_of([entry("a.ex", understated)]).changed_lines == 252

      entries = [entry("a.ex", understated), entry("b.ex", understated)]
      assert size_of(entries).changed_lines == 504
      assert large?(entries)

      # A "--- "/"+++ " pair heads a change only when one follows it.
      assert size_of([entry("a.ex", "--- old 1\n+++ new 1\n--- old 2\n+++ new 2\n")]).changed_lines ==
               4

      assert size_of([entry("a.ex", "--- a/a.ex\n+++ b/a.ex\n")]).changed_lines == 2
    end

    test "a hunk header that overstates its hunk ends at the next file's diff line" do
      two_files =
        "--- a/x\n+++ b/x\n@@ -1,400 +1,400 @@\n" <>
          added(240) <>
          "\ndiff --git a/y b/y\n--- a/y\n+++ b/y\n@@ -1,240 +1,240 @@\n" <> added(240)

      entries = [entry("lib/x.ex", two_files), entry("lib/z.ex", added(20))]

      assert size_of(entries).changed_lines == 500
      refute size_of(entries).lines_unknown
      refute large?(entries)
    end

    test "a diff that is not a unified patch has unknown lines, so it is large" do
      layouts = %{
        "combined" =>
          "@@@ -1,3 -1,3 +1,303 @@@\n" <> Enum.map_join(1..300, "\n", &" +merged #{&1}"),
        "normal" => "1,2c1,2\n< old 1\n< old 2\n---\n> new 1\n> new 2",
        "context" =>
          "*** a.ex\n--- a.ex\n***************\n*** 1,2 ****\n! old 1\n--- 1,2 ----\n! new 1",
        "word diff" => "@@ -1,2 +1,2 @@\nvalue [-old-]{+new+} 1\nvalue [-old-]{+new+} 2",
        "indented" => "    @@ -0,0 +1,2 @@\n    +line 1\n    +line 2",
        "stat" => " lib/a.ex | 300 +++++\n 1 file changed, 300 insertions(+)",
        "unparsed hunk header" => "@@ lines 1-248 @@\n+x",
        "prose" => "see the pull request"
      }

      for {name, diff} <- layouts do
        entries = [entry("lib/m1.ex", diff)]
        size = size_of(entries)

        assert size.lines_unknown, name
        assert large?(entries), name
        assert entries |> task(nil) |> MobileGuard.check(:phone) == {:error, :too_large_for_phone}
        assert entries |> task(nil) |> MobileGuard.check(:tablet) == :ok
      end
    end

    test "git's own header lines, the markers and the no-newline note are readable" do
      diff = """
      diff --git a/a.ex b/b.ex
      similarity index 90%
      rename from a.ex
      rename to b.ex
      old mode 100644
      new mode 100755
      index 1111111..2222222 100644
      --- a/a.ex
      +++ b/b.ex
      @@ -1,2 +1,2 @@
       kept
      -old
      \\ No newline at end of file
      +new
      \\ No newline at end of file
      """

      size = size_of([entry("b.ex", diff), entry("c.png", Backfill.binary_placeholder())])

      assert size.changed_lines == 2
      refute size.lines_unknown

      new_file =
        "diff --git a/n.ex b/n.ex\nnew file mode 100644\nBinary files /dev/null and b/n.ex differ\n"

      refute size_of([entry("n.ex", new_file)]).lines_unknown
    end

    test "nil, binary-placeholder and non-string diffs count no lines" do
      entries = [
        entry("a.png", nil),
        entry("b.bin", Backfill.binary_placeholder()),
        %{"path" => "c.ex", "diff" => 12},
        %{"path" => "d.ex"}
      ]

      assert size_of(entries) == %{
               files: 4,
               files_unknown: false,
               changed_lines: 0,
               lines_unknown: false,
               truncated: false
             }
    end

    test "counts lines only from the stored diffs, never from actual_files_changed" do
      size = size_of([entry("a.ex", "+x")], "a.ex,b.ex,c.ex")

      assert size == %{
               files: 1,
               files_unknown: false,
               changed_lines: 1,
               lines_unknown: false,
               truncated: false
             }
    end

    test "atom-keyed entries are read too, and duplicate or blank paths count once or not at all" do
      entries = [
        %{path: "a.ex", diff: "+x\n-y"},
        %{"path" => "a.ex", "diff" => "+z"},
        %{"path" => "  ", "diff" => nil},
        %{"path" => nil, "diff" => nil},
        :not_a_map
      ]

      assert size_of(entries) == %{
               files: 1,
               files_unknown: false,
               changed_lines: 3,
               lines_unknown: false,
               truncated: false
             }
    end

    test "only a marker on the last non-empty line marks a diff truncated" do
      marker = Backfill.truncation_marker()

      refute size_of([entry("a.ex", "#{marker}\n+x")]).truncated
      assert size_of([entry("a.ex", "+x\n#{marker}\n\n")]).truncated

      for around <- ["#{marker} ", "#{marker}\t", " #{marker}", "#{marker}\r", "#{marker} \n \n"] do
        capped = added(499) <> "\n" <> around
        size = size_of([entry("a.ex", capped)])

        assert size.truncated, inspect(around)
        assert size.changed_lines == 499
        refute size.lines_unknown
        assert large?([entry("a.ex", capped)])
      end
    end
  end

  describe "diff_stats/1" do
    test "splits added and deleted lines and agrees with size/1" do
      diff = "--- a/a.ex\n+++ b/a.ex\n@@ -1,3 +1,3 @@\n ctx\n-- old\n++ new\n-gone\n"

      assert MobileGuard.diff_stats(diff) == %{additions: 1, deletions: 2, truncated: false}
      assert size_of([entry("a.ex", diff)]).changed_lines == 3
    end

    test "marks a diff cut at the cap" do
      capped = added(2) <> "\n" <> Backfill.truncation_marker()

      assert MobileGuard.diff_stats(capped) == %{additions: 2, deletions: 0, truncated: true}
    end
  end

  describe "listed_files/1 and normalize_file/1" do
    test "split on every separator, normalize and keep the first spelling's order" do
      assert MobileGuard.listed_files("b.ex\n./a.ex; b.ex:3 a.ex") == {:ok, ["b.ex", "a.ex"]}
      assert MobileGuard.listed_files("12 files") == :unknown
      assert MobileGuard.listed_files(nil) == {:ok, []}
      assert MobileGuard.listed_files(" , ;\n") == {:ok, []}
    end

    test "a count or a word that is no path makes the list unknown" do
      counts =
        ["14.", "11.", "Changed 14.", "14files", "14-files", "14/14", "1.4k files"] ++
          ["fourteen files", "eleven", "lib/a.ex +10more", "lib/"]

      for text <- counts do
        assert MobileGuard.listed_files(text) == :unknown, inspect(text)
        assert size_of([], text).files_unknown
        assert [] |> task(text) |> MobileGuard.check(:phone) == {:error, :too_large_for_phone}
      end
    end

    test "eleven paths joined by an unusual separator are never one or two files" do
      paths = Enum.map(1..11, &"lib/f#{&1}.ex")

      for separator <- ["|", "+", "\u200B", ":", "<br>", "->"] do
        text = Enum.join(paths, separator)
        assert MobileGuard.listed_files(text) == :unknown, inspect(separator)
      end

      for separator <- ["\uFF0C", "\u3001", "\\n", "\\r\\n"] do
        text = Enum.join(paths, separator)
        assert MobileGuard.listed_files(text) == {:ok, paths}, inspect(separator)
        assert large?([], text)
      end
    end

    test "list markers and quotes around a path are not files" do
      ten = Enum.map(1..10, &"lib/g#{&1}.ex")

      for marker <- ["- ", "* ", "\u2022 ", "  - "] do
        text = Enum.map_join(ten, "\n", &(marker <> &1))
        assert MobileGuard.listed_files(text) == {:ok, ten}, inspect(marker)
        refute large?([], text)
      end

      six = Enum.take(ten, 6)

      for mark <- [". ", ") "] do
        numbered =
          six |> Enum.with_index(1) |> Enum.map_join("\n", fn {p, i} -> "#{i}#{mark}#{p}" end)

        assert MobileGuard.listed_files(numbered) == {:ok, six}
      end

      assert MobileGuard.listed_files("`lib/a.ex`, 'lib/b.ex' \"mix.exs\"") ==
               {:ok, ["lib/a.ex", "lib/b.ex", "mix.exs"]}

      # Numbers that do not run from 1 are counts, not markers.
      assert MobileGuard.listed_files("14. lib/a.ex") == :unknown
      assert MobileGuard.listed_files("1. lib/a.ex\n3. lib/b.ex") == :unknown
    end

    test "a path may have no directory, an odd character or a well-known bare name" do
      text =
        "Makefile, .gitignore, mix.exs, app/[id]/page.tsx, routes/+page.svelte, Screen+Review.swift"

      assert MobileGuard.listed_files(text) ==
               {:ok,
                ~w(Makefile .gitignore mix.exs app/[id]/page.tsx routes/+page.svelte Screen+Review.swift)}
    end

    test "normalize_path/1 keeps a name that ends like a location" do
      assert MobileGuard.normalize_path(" .\\lib\\a.ex:12 ") == "lib/a.ex:12"
      assert MobileGuard.normalize_path("lib/./b//c.ex#L9/") == "lib/b/c.ex#L9"
      assert MobileGuard.normalize_path("./") == nil
      assert MobileGuard.normalize_path(".") == nil
      assert MobileGuard.normalize_path(nil) == nil
      assert MobileGuard.normalize_file(":") == nil
      assert MobileGuard.normalize_file("./#L3") == nil
    end

    test "normalize_file/1 gives one spelling per file" do
      assert MobileGuard.normalize_file(" .\\lib\\a.ex:12:3 ") == "lib/a.ex"
      assert MobileGuard.normalize_file("lib/./b//c.ex#L9") == "lib/b/c.ex"
      assert MobileGuard.normalize_file("   ") == nil
      assert MobileGuard.normalize_file(7) == nil
    end
  end

  describe "check/2" do
    test "refuses a large change only on a phone" do
      large = task(files(11), nil)
      small = task(files(1), nil)

      assert MobileGuard.check(large, :phone) == {:error, :too_large_for_phone}
      assert MobileGuard.check(large, :tablet) == :ok
      assert MobileGuard.check(large, nil) == :ok
      assert MobileGuard.check(small, :phone) == :ok
      large_size = MobileGuard.size(large)
      assert MobileGuard.check(large_size, :phone) == {:error, :too_large_for_phone}
    end
  end
end
