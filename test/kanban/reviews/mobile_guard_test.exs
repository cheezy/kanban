defmodule Kanban.Reviews.MobileGuardTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.DevicesFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.ChangedFiles.Backfill
  alias Kanban.Devices
  alias Kanban.Reviews.MobileGuard
  alias Kanban.Reviews.MobileLimits
  alias Kanban.Reviews.MobileReview
  alias Kanban.Reviews.RequestChanges
  alias Kanban.Tasks.Task

  # Stride's own limits, where no Organization set any.
  defp phone, do: MobileLimits.resolve(nil, :phone, false)
  defp tablet, do: MobileLimits.resolve(nil, :tablet, false)

  # A size with nothing unknown about it.
  defp counted(files, lines) do
    %{
      files: files,
      files_unknown: false,
      changed_lines: lines,
      lines_unknown: false,
      truncated: false
    }
  end

  defp check(files, lines, limits), do: files |> counted(lines) |> MobileGuard.check(limits)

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
        assert [] |> task(text) |> MobileGuard.check(phone()) == {:error, :too_large_for_phone}
        assert [] |> task(text) |> MobileGuard.check(tablet()) == :ok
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

        assert entries |> task(nil) |> MobileGuard.check(phone()) ==
                 {:error, :too_large_for_phone}

        assert entries |> task(nil) |> MobileGuard.check(tablet()) == :ok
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

        assert entries |> task(nil) |> MobileGuard.check(phone()) ==
                 {:error, :too_large_for_phone}

        assert entries |> task(nil) |> MobileGuard.check(tablet()) == :ok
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
        assert [] |> task(text) |> MobileGuard.check(phone()) == {:error, :too_large_for_phone}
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

      assert MobileGuard.check(large, phone()) == {:error, :too_large_for_phone}
      assert MobileGuard.check(large, tablet()) == :ok
      assert MobileGuard.check(large, MobileLimits.unlimited()) == :ok
      assert MobileGuard.check(small, phone()) == :ok
      large_size = MobileGuard.size(large)
      assert MobileGuard.check(large_size, phone()) == {:error, :too_large_for_phone}
    end

    test "exactly the limit is allowed" do
      limits = %{max_files: 3, max_changed_lines: 40}

      assert check(3, 40, limits) == :ok
      assert check(10, 500, phone()) == :ok
    end

    test "one line more is refused" do
      limits = %{max_files: 3, max_changed_lines: 40}

      assert check(3, 41, limits) == {:error, :too_large_for_phone}
      assert check(10, 501, phone()) == {:error, :too_large_for_phone}
    end

    test "one file more is refused" do
      limits = %{max_files: 3, max_changed_lines: 40}

      assert check(4, 40, limits) == {:error, :too_large_for_phone}
      assert check(11, 500, phone()) == {:error, :too_large_for_phone}
    end

    test "zero refuses the smallest change" do
      no_files = %{max_files: 0, max_changed_lines: nil}
      no_lines = %{max_files: nil, max_changed_lines: 0}

      assert check(0, 0, no_files) == {:error, :too_large_for_phone}
      assert check(0, 0, no_lines) == {:error, :too_large_for_phone}
      assert check(1, 1, no_files) == {:error, :too_large_for_phone}
    end

    test "each number is a limit of its own" do
      files_only = %{max_files: 3, max_changed_lines: nil}
      lines_only = %{max_files: nil, max_changed_lines: 40}

      assert check(3, 9_000, files_only) == :ok
      assert check(4, 1, files_only) == {:error, :too_large_for_phone}
      assert check(900, 40, lines_only) == :ok
      assert check(1, 41, lines_only) == {:error, :too_large_for_phone}
    end

    test "unknown files are over a limit of files and over a limit of lines" do
      unknown = %{counted(0, 0) | files_unknown: true}
      highest = %{max_files: 10_000, max_changed_lines: 1_000_000}

      assert MobileGuard.check(unknown, %{highest | max_changed_lines: nil}) ==
               {:error, :too_large_for_phone}

      assert MobileGuard.check(unknown, %{highest | max_files: nil}) ==
               {:error, :too_large_for_phone}

      assert MobileGuard.check(unknown, MobileLimits.unlimited()) == :ok
    end

    test "unknown or cut lines are over any limit of lines, and no limit of files" do
      unread = %{counted(1, 0) | lines_unknown: true}
      cut = %{counted(1, 5) | truncated: true}
      files_only = %{max_files: 5, max_changed_lines: nil}
      lines_only = %{max_files: nil, max_changed_lines: 1_000_000}

      assert MobileGuard.check(unread, lines_only) == {:error, :too_large_for_phone}
      assert MobileGuard.check(cut, lines_only) == {:error, :too_large_for_phone}
      assert MobileGuard.check(unread, files_only) == :ok
      assert MobileGuard.check(cut, files_only) == :ok
    end
  end

  describe "large_change?/2" do
    test "labels what the fixed limits call large, and what the device may not approve" do
      lower = %{max_files: 2, max_changed_lines: nil}
      higher = %{max_files: 100, max_changed_lines: 9_000}

      refute labelled_large?(2, 1, lower)
      assert labelled_large?(3, 1, lower)
      assert labelled_large?(11, 1, higher)
      refute labelled_large?(10, 500, higher)
      assert labelled_large?(11, 1, MobileLimits.unlimited())
    end

    defp labelled_large?(files, lines, limits),
      do: files |> counted(lines) |> MobileGuard.large_change?(limits)
  end

  describe "an Organization's limits" do
    setup do
      user = user_fixture()
      scope = Scope.for_user(user)
      organization = organization_fixture()
      board = user |> board_fixture() |> move_board_to_organization(organization)

      %{
        user: user,
        scope: scope,
        organization: organization,
        board: board,
        phone: device_fixture(scope, %{device_class: :phone}),
        tablet: device_fixture(scope, %{device_class: :tablet})
      }
    end

    defp allowed?(size, board, device),
      do: MobileGuard.check(size, MobileLimits.for_board(board.id, device)) == :ok

    test "a lower Organization limit refuses a phone", ctx do
      security_policy_fixture(ctx.organization, %{phone_max_files: 4, phone_max_lines: 60})

      assert allowed?(counted(4, 60), ctx.board, ctx.phone)
      refute allowed?(counted(5, 60), ctx.board, ctx.phone)
      refute allowed?(counted(4, 61), ctx.board, ctx.phone)
    end

    test "a higher limit counts for a checked phone only", ctx do
      security_policy_fixture(ctx.organization, %{phone_max_files: 40, phone_max_lines: 900})
      size = counted(40, 900)

      refute allowed?(size, ctx.board, ctx.phone)
      assert allowed?(counted(10, 500), ctx.board, ctx.phone)

      checked = check_device_fixture(ctx.phone)
      assert allowed?(size, ctx.board, checked)
      refute allowed?(counted(41, 900), ctx.board, checked)
      refute allowed?(counted(40, 901), ctx.board, checked)
    end

    test "a check from an environment this server does not take raises nothing", ctx do
      security_policy_fixture(ctx.organization, %{phone_max_files: 40, phone_max_lines: 900})
      checked = check_device_fixture(ctx.phone, :development)

      refute allowed?(counted(11, 1), ctx.board, checked)
    end

    test "a tablet limit refuses a tablet", ctx do
      security_policy_fixture(ctx.organization, %{tablet_max_files: 20, tablet_max_lines: 800})

      assert allowed?(counted(20, 800), ctx.board, ctx.tablet)
      refute allowed?(counted(21, 800), ctx.board, ctx.tablet)
      refute allowed?(counted(20, 801), ctx.board, ctx.tablet)
      # It says nothing about phones.
      assert allowed?(counted(10, 500), ctx.board, ctx.phone)
      refute allowed?(counted(11, 500), ctx.board, ctx.phone)
    end

    test "no setting keeps 10 and 500 for phones and none for tablets", ctx do
      security_policy_fixture(ctx.organization, %{hide_titles_in_notifications: true})

      assert MobileLimits.for_board(ctx.board.id, ctx.phone) == phone()
      assert MobileLimits.for_board(ctx.board.id, ctx.tablet) == tablet()
      assert allowed?(counted(10, 500), ctx.board, ctx.phone)
      refute allowed?(counted(11, 500), ctx.board, ctx.phone)
      refute allowed?(counted(10, 501), ctx.board, ctx.phone)
      assert allowed?(counted(5_000, 900_000), ctx.board, ctx.tablet)
    end

    test "zero refuses every change on that kind of device only", ctx do
      security_policy_fixture(ctx.organization, %{phone_max_files: 0})

      refute allowed?(counted(0, 0), ctx.board, ctx.phone)
      refute allowed?(counted(0, 0), ctx.board, check_device_fixture(ctx.phone))
      assert allowed?(counted(5_000, 900_000), ctx.board, ctx.tablet)
    end

    test "zero for tablets refuses the smallest change on a tablet", ctx do
      security_policy_fixture(ctx.organization, %{tablet_max_lines: 0})

      refute allowed?(counted(0, 0), ctx.board, ctx.tablet)
      refute allowed?(counted(1, 1), ctx.board, ctx.tablet)
      assert allowed?(counted(1, 1), ctx.board, ctx.phone)
    end

    test "zero still allows requesting changes", ctx do
      security_policy_fixture(ctx.organization, %{phone_max_files: 0, phone_max_lines: 0})

      {:ok, task} =
        ctx.board
        |> column_fixture(%{name: "Review"})
        |> task_fixture()
        |> Kanban.Tasks.update_task(%{needs_review: true, completed_by_agent: "Claude"})

      task
      |> Ecto.Changeset.change(review_requested_at: ~U[2026-11-18 09:30:00Z])
      |> Repo.update!()

      params = %{"review_requested_at" => "2026-11-18T09:30:00Z", "notes" => "Add a test."}

      assert {:ok, %Task{review_status: :changes_requested}} =
               RequestChanges.request_changes(ctx.scope, ctx.phone, task.id, params)
    end

    test "the task's board decides which Organization's limit counts", ctx do
      other = organization_fixture()
      # The person belongs to `other` all along: only the board's Organization counts.
      organization_member_fixture(other, ctx.user)
      security_policy_fixture(ctx.organization, %{phone_max_files: 2})
      security_policy_fixture(other, %{phone_max_files: 6})
      size = counted(5, 5)

      refute allowed?(size, ctx.board, ctx.phone)

      move_board_to_organization(ctx.board, other)
      assert allowed?(size, ctx.board, ctx.phone)
      refute allowed?(counted(7, 5), ctx.board, ctx.phone)
    end

    test "a board that moves to an Organization with a tablet limit takes it on", ctx do
      stricter = organization_fixture()
      security_policy_fixture(stricter, %{tablet_max_files: 1})
      size = counted(2, 5)

      assert allowed?(size, ctx.board, ctx.tablet)

      move_board_to_organization(ctx.board, stricter)
      refute allowed?(size, ctx.board, ctx.tablet)
    end

    test "a board that moves out of its Organization loses a raised limit", ctx do
      security_policy_fixture(ctx.organization, %{phone_max_files: 40})
      checked = check_device_fixture(ctx.phone)
      assert allowed?(counted(40, 5), ctx.board, checked)

      personal = personal_workspace_fixture(ctx.user)
      ctx.board |> Ecto.Changeset.change(workspace_id: personal.id) |> Repo.update!()

      refute allowed?(counted(11, 5), ctx.board, checked)
      assert allowed?(counted(10, 5), ctx.board, checked)
    end

    test "a board outside any Organization has the fixed limits", ctx do
      organization_member_fixture(ctx.organization, ctx.user, :org_admin)

      security_policy_fixture(ctx.organization, %{
        phone_max_files: 1,
        phone_max_lines: 1,
        tablet_max_files: 1,
        tablet_max_lines: 1
      })

      personal = personal_workspace_fixture(ctx.user)
      board = %{id: place_board_in_workspace(personal).id}

      assert MobileLimits.for_board(board.id, ctx.phone) == phone()
      assert MobileLimits.for_board(board.id, ctx.tablet) == tablet()
    end

    test "a revoked check falls back to 10 and 500", ctx do
      security_policy_fixture(ctx.organization, %{phone_max_files: 40, phone_max_lines: 900})
      checked = check_device_fixture(ctx.phone)
      assert MobileLimits.for_board(ctx.board.id, checked).max_files == 40

      unchecked = uncheck_device_fixture(checked)
      assert MobileLimits.for_board(ctx.board.id, unchecked) == phone()
    end

    test "a revoked device keeps no raised limit", ctx do
      security_policy_fixture(ctx.organization, %{phone_max_files: 40, phone_max_lines: 900})
      checked = check_device_fixture(ctx.phone)
      {:ok, _revoked} = Devices.revoke_device(ctx.scope, checked)

      revoked = Repo.reload!(checked)
      assert revoked.revoked_at
      assert MobileLimits.for_board(ctx.board.id, revoked) == phone()
    end

    test "a removed check keeps a lower limit", ctx do
      security_policy_fixture(ctx.organization, %{phone_max_files: 3, phone_max_lines: 900})
      unchecked = ctx.phone |> check_device_fixture() |> uncheck_device_fixture()

      assert %{max_files: 3, max_files_set_by: :organization} =
               limits = MobileLimits.for_board(ctx.board.id, unchecked)

      assert %{max_changed_lines: 500, max_changed_lines_set_by: :stride} = limits
      refute limits.device_checked
    end

    test "by_board/2 reads every board's policy in one query, and none for the web", ctx do
      other = organization_fixture()
      security_policy_fixture(ctx.organization, %{phone_max_files: 2})
      security_policy_fixture(other, %{phone_max_files: 6})
      elsewhere = other |> org_workspace_fixture() |> place_board_in_workspace()
      ids = [ctx.board.id, elsewhere.id, -1]

      attach_telemetry([:kanban, :repo, :query])
      limits = MobileLimits.by_board(ids, ctx.phone)

      assert_received {:telemetry_event, [:kanban, :repo, :query], _measurements, _metadata}
      refute_received {:telemetry_event, [:kanban, :repo, :query], _measurements, _metadata}

      assert limits[ctx.board.id].max_files == 2
      assert limits[elsewhere.id].max_files == 6
      assert limits[-1] == phone()

      assert MobileLimits.by_board(ids, nil) == Map.new(ids, &{&1, MobileLimits.unlimited()})
      assert MobileLimits.by_board([], ctx.phone) == %{}
      refute_received {:telemetry_event, [:kanban, :repo, :query], _measurements, _metadata}
    end

    test "a change that stored no diff has 0 lines: only a limit of zero lines refuses it" do
      no_diffs = size_of([%{"path" => "lib/a.ex"}, %{"path" => "lib/b.ex"}])

      assert MobileGuard.check(no_diffs, %{max_files: 2, max_changed_lines: 1}) == :ok

      assert MobileGuard.check(no_diffs, %{max_files: nil, max_changed_lines: 0}) ==
               {:error, :too_large_for_phone}

      assert MobileGuard.check(no_diffs, %{max_files: 1, max_changed_lines: 1}) ==
               {:error, :too_large_for_phone}
    end
  end
end
