defmodule Kanban.Reviews.DiffLines do
  @moduledoc """
  Reads one stored diff for `Kanban.Reviews.MobileGuard`: the lines it adds
  and deletes, whether it was cut at the per-diff cap, and whether it is
  **unreadable**, which means it holds a line this reader cannot place in a
  unified patch, so its true size is unknown.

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
  that parses, a `+` or `-` line, git's own header lines (`diff `, `index `,
  the mode, rename, copy and similarity lines, `Binary files `), the "no
  newline" note, the truncation marker and the binary placeholder. Anything
  else makes the diff unreadable: a combined (`@@@`), context or normal
  format diff, a word diff, a `--stat` summary, a patch indented by its
  sender. A diff in such a layout would otherwise count no lines at all.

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

  # What git writes between a file's `diff` line and its first hunk.
  @git_headers [
    "diff ",
    "index ",
    "old mode ",
    "new mode ",
    "new file mode ",
    "deleted file mode ",
    "similarity index ",
    "dissimilarity index ",
    "rename from ",
    "rename to ",
    "copy from ",
    "copy to ",
    "Binary files ",
    "GIT binary patch",
    "\\ "
  ]

  @doc "Reads `diff`: see the module documentation for what counts."
  @spec scan(String.t()) :: t()
  def scan(diff) when is_binary(diff) do
    lines = String.split(diff, @line_end)
    {additions, deletions, unreadable} = walk(lines, @outside, {0, 0, false})

    %{
      additions: additions,
      deletions: deletions,
      truncated: truncated?(lines),
      unreadable: unreadable
    }
  end

  # The acc is {added, deleted, unreadable}.
  defp walk([], _hunk, acc), do: acc

  defp walk(["--- " <> _, "+++ " <> _ | rest] = lines, @outside, acc) do
    if heads_a_change?(rest), do: walk(rest, @outside, acc), else: change(lines, acc)
  end

  defp walk([line | rest] = lines, @outside, acc) do
    case outside(line) do
      {:hunk, size} -> walk(rest, size, acc)
      :change -> change(lines, acc)
      :skip -> walk(rest, @outside, acc)
      :unreadable -> walk(rest, @outside, put_elem(acc, 2, true))
    end
  end

  defp walk(["+" <> _ | rest], {old, new}, {adds, dels, unreadable}),
    do: walk(rest, {old, max(new - 1, 0)}, {adds + 1, dels, unreadable})

  defp walk(["-" <> _ | rest], {old, new}, {adds, dels, unreadable}),
    do: walk(rest, {max(old - 1, 0), new}, {adds, dels + 1, unreadable})

  defp walk([" " <> _ | rest], hunk, acc), do: walk(rest, context(hunk), acc)
  defp walk(["" | rest], hunk, acc), do: walk(rest, context(hunk), acc)
  defp walk(["\\" <> _ | rest], hunk, acc), do: walk(rest, hunk, acc)

  # No other line can be part of a hunk: it ended before its header said.
  defp walk(lines, _hunk, acc), do: walk(lines, @outside, acc)

  # A changed line outside a hunk.
  defp change(["+" <> _ | rest], {adds, dels, unreadable}),
    do: walk(rest, @outside, {adds + 1, dels, unreadable})

  defp change(["-" <> _ | rest], {adds, dels, unreadable}),
    do: walk(rest, @outside, {adds, dels + 1, unreadable})

  defp heads_a_change?(["@@" <> _ | _]), do: true
  defp heads_a_change?(["--- " <> _ | _]), do: false
  defp heads_a_change?(["+" <> _ | _]), do: true
  defp heads_a_change?(["-" <> _ | _]), do: true
  defp heads_a_change?(_rest), do: false

  defp outside("@@" <> _ = line) do
    case Regex.run(@hunk_header, line) do
      [_ | counts] -> {:hunk, {hunk_count(counts, 0), hunk_count(counts, 1)}}
      nil -> :unreadable
    end
  end

  defp outside("+" <> _), do: :change
  defp outside("-" <> _), do: :change

  defp outside(line) do
    if String.starts_with?(line, @git_headers) or placeholder?(String.trim(line)),
      do: :skip,
      else: :unreadable
  end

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
