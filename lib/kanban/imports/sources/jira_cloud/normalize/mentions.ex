defmodule Kanban.Imports.Sources.JiraCloud.Normalize.Mentions do
  @moduledoc """
  What a restricted Jira comment may name on another issue, as the marks
  `Kanban.Imports.HiddenFiles` compares the run's files with.

  The names of the other issues' files are not known yet when a comment is
  read, so everything in it that could be one is marked:

    * each run of characters that ends in a file extension, from every place
      before it on the line where a name may start. "See the Q3 report.xlsx"
      marks `report.xlsx`, `q3 report.xlsx`, `the q3 report.xlsx` and the
      whole. A long dash or an ellipsis is read both as part of a name and as
      the end of what comes before it;
    * each number of five digits or more that stands by itself, as Jira's
      attachment numbers do. Those in a link are left alone: a link's own
      attachment number is read as such, and its other numbers are ids of
      issues and comments;
    * the issue whose files a link asks for as one archive.

  A name some file of the comment's own issue has is taken to mean that file,
  so an internal note on one issue's `image.png` does not hide every
  `image.png` of the run. The exception is Jira's `[KEY-1^image.png]`, which
  says whose file it is.

  Everything here is untrusted Jira text; see
  `Kanban.Imports.Sources.JiraCloud.Normalize.Files`.
  """

  alias Kanban.Imports.FileName
  alias Kanban.Imports.HiddenFiles

  # How many places of each kind before an extension a name is looked for from:
  # more than the words of a long name.
  @max_starts 40

  # The 255 characters a file's name can have, at four bytes each.
  @max_name_bytes 1_020

  # Up to ten Latin letters and digits, one of them a letter.
  @extension ~r/\.(?=[0-9]*[a-z])[a-z0-9]{1,10}(?![a-z0-9])/u

  # A name starts at the start of a line, or after a space or a mark that is
  # not commonly inside a name. Some scripts write no spaces, so it can also
  # start after any letter that is not a plain Latin one; those are counted
  # apart, since a long name in such a script holds many.
  @word_start ~r/(?<![a-z0-9._-]|[^\x00-\x7F])\S/u
  @letter_start ~r/(?<=[^\x00-\x7F])\S/u

  # A dash, dot or underscore can be inside a name, but not where a word
  # starts: "-pay.txt" in a typed list, or "_pay.txt_". Counted apart too.
  @marked_start ~r/(?<![a-z0-9._-]|[^\x00-\x7F])[._-]+\K(?=\S)/u

  # What ends a clause and is typed with no space around it: a long dash, an
  # ellipsis, and the two dashes or dots they are typed as. Folding a name
  # makes a plain dash or dots of them, so it is looked for before that.
  @break ~r/[\x{2012}-\x{2015}\x{2026}]|-{2,}|\.{2,}/u

  @number ~r/(?<![a-z0-9])[0-9]{5,}(?![a-z0-9])/u
  @link ~r{[a-z][a-z0-9+.-]*://\S+}u
  @archive ~r{/attachmentzip/(?:unzip/)?([0-9]+)}u
  @other_issues_file ~r/\[[a-z][a-z0-9_]*-[0-9]+\^([^\]|]+)/u

  @doc """
  The marks of a document given as `strings`, each a way it may be read, and
  `shown`, the folded names of the files it shows. `own` are the folded names
  of the files of its own issue.
  """
  @spec marks([String.t()], [String.t() | nil], [String.t() | nil]) :: [String.t()]
  def marks(strings, shown, own) do
    lines = strings |> Enum.flat_map(&lines/1) |> Enum.uniq()

    (marked(shown ++ Enum.flat_map(lines, &names/1), own) ++
       numbers(lines) ++ others(lines) ++ archives(lines))
    |> Enum.uniq()
  end

  # The names of the issue's own files are left out.
  defp marked(names, own) do
    own = MapSet.new(own)
    names |> Enum.reject(&(&1 in own)) |> marked_as(:name)
  end

  defp numbers(lines) do
    lines
    |> Enum.map(&String.replace(&1, @link, " "))
    |> captures(@number)
    |> marked_as(:number)
  end

  defp others(lines),
    do: lines |> captures(@other_issues_file) |> Enum.map(&FileName.fold/1) |> marked_as(:name)

  defp archives(lines), do: lines |> captures(@archive) |> marked_as(:issue)

  defp marked_as(values, kind),
    do: for(value <- Enum.uniq(values), value != nil, do: HiddenFiles.mark(kind, value))

  # The last capture, which is the whole match when the pattern has no group.
  defp captures(lines, pattern) do
    for line <- lines, match <- Regex.scan(pattern, line), do: List.last(match)
  end

  # No file's name holds a line break. A line with a clause break is read as it
  # is, since a name can hold one, and with a space in the place of each.
  defp lines(string) do
    for line <- String.split(string, ["\n", "\r"]),
        line = String.replace_invalid(line, ""),
        reading <- Enum.uniq([line, String.replace(line, @break, " ")]),
        folded = FileName.fold(reading),
        do: folded
  end

  defp names(line) do
    case ends(line) do
      [] ->
        []

      ends ->
        Enum.flat_map(
          [@word_start, @letter_start, @marked_start],
          &names(line, ends, starts(line, &1))
        )
    end
  end

  # One walk along the line, with the nearest starts behind it: each extension
  # gives at most @max_starts names, none longer than a file's name can be, so
  # the cost grows with the length of the line and no faster.
  defp names(line, ends, starts) do
    {names, _starts} =
      (ends ++ starts)
      |> Enum.sort()
      |> Enum.reduce({[], []}, &step(&1, &2, line))

    names
  end

  defp step({at, :start}, {names, starts}, _line),
    do: {names, Enum.take([at | starts], @max_starts)}

  # A start too far back stays too far for every end that follows.
  defp step({stop, :end}, {names, starts}, line) do
    starts = Enum.take_while(starts, &(stop - &1 <= @max_name_bytes))
    found = Enum.map(starts, &binary_part(line, &1, stop - &1))
    {found ++ names, starts}
  end

  # Byte offsets. An end sorts before a start at the same place.
  defp ends(line) do
    for [{at, length}] <- Regex.scan(@extension, line, return: :index), do: {at + length, :end}
  end

  defp starts(line, pattern) do
    for [{at, _length}] <- Regex.scan(pattern, line, return: :index), do: {at, :start}
  end
end
