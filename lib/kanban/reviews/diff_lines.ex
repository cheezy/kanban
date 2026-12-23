defmodule Kanban.Reviews.DiffLines do
  @moduledoc """
  Reads one stored diff for `Kanban.Reviews.MobileGuard`: the lines it adds
  and deletes, whether it was cut at the per-diff cap, and whether it is
  **unreadable**, which means this reader cannot vouch for its size: it holds
  a line that has no place in a unified patch, or announces a change it does
  not show.

  A line counts when it starts with `+` or `-`, with these exceptions:

    * a `--- `/`+++ ` pair outside a hunk is a file header when a hunk
      header or a changed line follows it. A pair followed by another `--- `
      line, or by nothing, heads no change and is counted as a deleted and an
      added line. So a hunk header that states fewer lines than its hunk
      holds cannot turn the rest of the hunk into file headers;
    * inside a hunk, whose length its `@@` line gives, every `+` and `-` line
      counts, so a deleted `-- x` followed by an added `++ y` is two changes.

  A hunk ends early at any line that cannot be part of one (a line that does
  not start with a space, `+`, `-` or `\\`), such as the next file's
  `diff --git` line under a header that overstates its hunk.

  Outside a hunk only these lines are readable: a blank line, a hunk header
  that parses, a `+` or `-` line, git's own header lines in the shape git
  writes them, a "no newline" note after a changed line, the truncation marker
  and the binary placeholder. Anything else makes the diff unreadable: a
  combined (`@@@`), context or normal format diff, a `--stat` summary, a patch
  indented by its sender, a sentence. A diff in such a layout would otherwise
  count no lines at all.

  Two layouts pass that test and still hide their changes, so they are
  unreadable too:

    * a file's `diff` or `index` line, or a hunk header, with no change after
      it. A mode, rename, copy, new or deleted file, or binary line is a
      change of its own;
    * a context line that carries a word diff's `[-old-]` or `{+new+}`: a word
      diff of an indented line starts with a space, as a context line does. An
      ordinary context line can hold such marks too, a regular expression say;
      its diff is then unreadable, which errs on the side of the web.

  Lines end at `\\n`, `\\r\\n` or a lone `\\r`. Pure: it reads only its
  argument.
  """

  alias Kanban.ChangedFiles.Backfill

  @type t :: %{
          additions: non_neg_integer(),
          deletions: non_neg_integer(),
          truncated: boolean(),
          unreadable: boolean()
        }

  # The hunk state is the {old, new} lines its `@@` header says are still to
  # come; {0, 0} is outside a hunk. A context line (a leading space, or a
  # blank line some tools write for one) uses one of each.
  @outside {0, 0}

  @hunk_header ~r/\A@@ -\d+(?:,(\d+))? \+\d+(?:,(\d+))? @@/

  @line_end ~r/\r\n|\n|\r/

  # The line that opens a file: git's `diff --git`, or `diff -u` and the like.
  @file_line ~r/\Adiff -\S+ \S/

  @index_line ~r/\Aindex [0-9a-f]+(?:,[0-9a-f]+)*\.\.[0-9a-f]+(?: \d{6})?\s*\z/

  # What git writes under a file's `diff` line for a change that may have no
  # hunk of its own.
  @change_header ~r/\A(?:(?:old|new|new file|deleted file) mode \d{6}|(?:dis)?similarity index \d+%|(?:rename|copy) (?:from|to) \S.*|GIT binary patch)\s*\z/

  @doc "Reads `diff`: see the module documentation for what counts."
  @spec scan(String.t()) :: t()
  def scan(diff) when is_binary(diff) do
    lines = String.split(diff, @line_end)
    acc = walk(lines, @outside, %{adds: 0, dels: 0, unreadable: false, last: :start})

    %{
      additions: acc.adds,
      deletions: acc.dels,
      truncated: truncated?(lines),
      unreadable: acc.unreadable or unanswered?(acc.last)
    }
  end

  # `acc.last` is what the diff last announced or showed: `:start`, a file
  # (`:file`), a change git writes without a hunk (`:header`), a hunk (`:hunk`)
  # or a changed line (`:change`).
  defp walk([], _hunk, acc), do: acc

  defp walk(["--- " <> _, "+++ " <> _ | rest] = lines, @outside, acc) do
    if heads_a_change?(rest), do: walk(rest, @outside, acc), else: change(lines, @outside, acc)
  end

  defp walk([line | _rest] = lines, @outside, acc),
    do: line |> outside(acc.last) |> walk_outside(lines, acc)

  defp walk(["+" <> _ | _] = lines, hunk, acc), do: change(lines, hunk, acc)
  defp walk(["-" <> _ | _] = lines, hunk, acc), do: change(lines, hunk, acc)

  defp walk([" " <> _ = line | rest], hunk, acc) do
    unreadable = acc.unreadable or marks?(line, "[-", "-]") or marks?(line, "{+", "+}")
    walk(rest, context(hunk), %{acc | unreadable: unreadable})
  end

  defp walk(["" | rest], hunk, acc), do: walk(rest, context(hunk), acc)
  defp walk(["\\" <> _ | rest], hunk, acc), do: walk(rest, hunk, acc)

  # No other line can be part of a hunk: it ended before its header said.
  defp walk(lines, _hunk, acc), do: walk(lines, @outside, acc)

  # The walk past a line outside a hunk, by what `outside/2` made of it.
  defp walk_outside(:change, lines, acc), do: change(lines, @outside, acc)
  defp walk_outside(:skip, [_ | rest], acc), do: walk(rest, @outside, acc)
  defp walk_outside({:hunk, size}, [_ | rest], acc), do: walk(rest, size, announce(acc, :hunk))
  defp walk_outside(:file, [_ | rest], acc), do: walk(rest, @outside, announce(acc, :file))
  defp walk_outside(:header, [_ | rest], acc), do: walk(rest, @outside, %{acc | last: :header})

  defp walk_outside(:unreadable, [_ | rest], acc),
    do: walk(rest, @outside, %{acc | unreadable: true})

  # A changed line, in a hunk or outside one.
  defp change(["+" <> _ | rest], {old, new}, acc),
    do: walk(rest, {old, max(new - 1, 0)}, %{acc | adds: acc.adds + 1, last: :change})

  defp change(["-" <> _ | rest], {old, new}, acc),
    do: walk(rest, {max(old - 1, 0), new}, %{acc | dels: acc.dels + 1, last: :change})

  # A file's own hunk answers its `diff` line, if that hunk shows a change.
  defp announce(%{last: :file} = acc, :hunk), do: %{acc | last: :hunk}

  defp announce(acc, part),
    do: %{acc | last: part, unreadable: acc.unreadable or unanswered?(acc.last)}

  defp unanswered?(last), do: last in [:file, :hunk]

  # Whether `line` holds text between a word diff's marks. One search each way,
  # so a very long line of marks stays cheap.
  defp marks?(line, opening, closing) do
    case String.split(line, opening, parts: 2) do
      [_before, <<_first::utf8, rest::binary>>] -> String.contains?(rest, closing)
      _no_opening -> false
    end
  end

  defp heads_a_change?(["@@" <> _ | _]), do: true
  defp heads_a_change?(["--- " <> _ | _]), do: false
  defp heads_a_change?(["+" <> _ | _]), do: true
  defp heads_a_change?(["-" <> _ | _]), do: true
  defp heads_a_change?(_rest), do: false

  defp outside("@@" <> _ = line, _last) do
    case Regex.run(@hunk_header, line) do
      [_ | counts] -> {:hunk, {hunk_count(counts, 0), hunk_count(counts, 1)}}
      nil -> :unreadable
    end
  end

  defp outside("+" <> _, _last), do: :change
  defp outside("-" <> _, _last), do: :change
  defp outside("\\ " <> _, :change), do: :skip

  defp outside(line, last) do
    cond do
      Regex.match?(@file_line, line) -> :file
      binary?(line) -> :header
      Regex.match?(@index_line, line) -> index(last)
      Regex.match?(@change_header, line) -> change_header(last)
      placeholder?(String.trim(line)) -> :skip
      true -> :unreadable
    end
  end

  # git's `Binary files a/x and b/x differ`. No pattern: one with a wildcard on
  # each side of the "and" backtracks, and raises on a line of a few kilobytes.
  defp binary?("Binary files " <> names),
    do:
      String.contains?(names, " and ") and
        names |> String.trim_trailing() |> String.ends_with?(" differ")

  defp binary?(_line), do: false

  # An `index` line says nothing about a change, so one that opens the diff
  # still has to be followed by one.
  defp index(:start), do: :file
  defp index(_last), do: :skip

  defp change_header(last) when last in [:file, :header], do: :header
  defp change_header(_last), do: :unreadable

  defp placeholder?(text),
    do: text in ["", Backfill.truncation_marker(), Backfill.binary_placeholder()]

  defp context({old, new}), do: {max(old - 1, 0), max(new - 1, 0)}

  # A count left out of the header (`@@ -3 +3 @@`) means one line.
  defp hunk_count(counts, index) do
    case Enum.at(counts, index) do
      count when count in [nil, ""] -> 1
      count -> String.to_integer(count)
    end
  end

  # The marker is the last line that is not blank; whitespace around it does
  # not hide it.
  defp truncated?(lines) do
    last =
      lines
      |> Enum.reverse()
      |> Enum.map(&String.trim/1)
      |> Enum.find(&(&1 != ""))

    last == Backfill.truncation_marker()
  end
end
