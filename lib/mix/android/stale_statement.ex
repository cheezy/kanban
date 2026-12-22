defmodule Mix.Android.StaleStatement do
  @moduledoc """
  Finds a number a branch changed in one document that another still states. A
  value written in two places has to change in both, and the copy is what a
  review finds: W2825 left an API level behind, W2855 a count of colours.

  A statement is a number word with its plural noun (`three colours`), or four
  words of one sentence with a figure among them. Only the documents and
  modules in `@paths` are compared. A copy that is right to stay is named, with
  its reason, in `.stride/.stale-<task>.md`.
  """

  alias Mix.Android.BehaviourMatrix
  alias Mix.Ios

  @paths ~w(docs/android-*.md docs/ios-*.md docs/push-*.md
            docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md mobile/*.md
            lib/kanban/mobile/*.ex lib/kanban/push/*.ex lib/mix/tasks/mobile*.ex)

  @number_words ~w(two three four five six seven eight nine ten eleven twelve)
  @word ~r/[\p{L}\p{N}]+(?:[.'’_\/-][\p{L}\p{N}]+)*/u
  @figure ~r/\A\d+(?:\.\d+)*\z/
  @run 4

  @doc """
  Raises `Mix.Error` naming each file that still states what the branch took
  out of another. Takes the options of `Mix.Lessons.check!/2`.
  """
  @spec check!(keyword()) :: :ok
  def check!(opts) do
    with {:ok, branch} <- BehaviourMatrix.branch(opts),
         {diff, 0} <- git(["diff", "-U0", "--no-renames", opts[:base] || "main"], opts) do
      found = leftovers(diff, fn -> documents(opts) end)
      report(found -- kept(Ios.root(opts), branch), branch)
    else
      _no_git -> :ok
    end
  end

  @doc """
  Each `{path, statement}` a file still holds after `diff` took the statement
  out of another file. `documents` gives the files as `{path, source}`.
  """
  @spec leftovers(String.t(), (-> [{String.t(), String.t()}])) :: [{String.t(), String.t()}]
  def leftovers(diff, documents) do
    case diff |> changes() |> gone() do
      [] -> []
      gone -> documents.() |> Enum.flat_map(&held(&1, gone)) |> Enum.uniq()
    end
  end

  # What each file lost that the branch states nowhere else in its new lines.
  defp gone(files) do
    added = Enum.flat_map(files, fn {_path, _removed, added} -> statements(added) end)
    for {path, removed, _added} <- files, statement <- lost(removed, added), do: {path, statement}
  end

  defp lost(removed, added),
    do: removed |> statements() |> Enum.uniq() |> Enum.reject(&(&1 in added))

  @doc "The statements of a text that carry a number, in lower case without markup."
  @spec statements(String.t()) :: [String.t()]
  def statements(text) do
    text |> sentences() |> Enum.flat_map(&(counts(&1) ++ runs(&1)))
  end

  defp counts(words) do
    for [number, noun] <- Enum.chunk_every(words, 2, 1, :discard),
        number in @number_words and noun =~ ~r/[^s]s\z/,
        do: "#{number} #{noun}"
  end

  defp runs(words) do
    for run <- Enum.chunk_every(words, @run, 1, :discard),
        Enum.any?(run, &(&1 =~ @figure)),
        do: Enum.join(run, " ")
  end

  defp sentences(text) do
    text
    |> String.downcase()
    |> String.split(~r/[.;:!?|](?=\s|\z)/u)
    |> Enum.map(&(@word |> Regex.scan(&1) |> List.flatten()))
  end

  defp held({path, source}, gone) do
    text = source |> sentences() |> Enum.map_join("|", &" #{Enum.join(&1, " ")} ")

    for {from, statement} <- gone,
        from != path,
        String.contains?(text, " #{statement} "),
        do: {path, statement}
  end

  # Each compared file of the diff, with the text it lost and the text it gained.
  defp changes(diff) do
    for "a/" <> file <- String.split(diff, ~r/^diff --git /m, trim: true),
        path = file |> String.split(" b/", parts: 2) |> hd(),
        compared?(path) do
      lines = file |> String.split(~r/^@@/m) |> tl() |> Enum.flat_map(&hunk_lines/1)
      {path, text(lines, "-"), text(lines, "+")}
    end
  end

  # The rest of a hunk's `@@` line may quote code, so it is left out.
  defp hunk_lines(hunk), do: hunk |> String.split("\n") |> tl()

  defp text(lines, sign) do
    lines
    |> Enum.filter(&String.starts_with?(&1, sign))
    |> Enum.map_join("\n", &String.slice(&1, 1..-1//1))
  end

  # A listed file the branch deleted is not there to read.
  defp documents(opts) do
    {listing, _status} = git(["ls-files", "--cached", "--others", "--exclude-standard"], opts)

    for path <- String.split(listing, "\n", trim: true),
        compared?(path),
        {:ok, source} <- [opts |> Ios.root() |> Path.join(path) |> File.read()],
        do: {path, source}
  end

  defp compared?(path), do: Enum.any?(@paths, &(path =~ pattern(&1)))

  defp pattern(glob),
    do: Regex.compile!("\\A" <> (glob |> Regex.escape() |> String.replace("\\*", ".*")) <> "\\z")

  # `- <file>: "<statement>": <why it stays>`
  defp kept(root, branch) do
    case root |> Path.join(".stride/.stale-#{branch}.md") |> File.read() do
      {:ok, note} ->
        ~r/^- (\S+): "([^"]+)": \S/m
        |> Regex.scan(note, capture: :all_but_first)
        |> Enum.map(&List.to_tuple/1)

      {:error, _reason} ->
        []
    end
  end

  defp git(args, opts), do: Ios.capture("git", args, Keyword.put(opts, :stderr, :discard))

  defp report([], _branch), do: :ok

  defp report(leftovers, branch) do
    for {path, statement} <- leftovers,
        do: Mix.shell().info([:red, "still stated: ", ~s(#{path}: "#{statement}")])

    Mix.raise(
      "#{length(leftovers)} statement(s) the branch changed in one file are still in another. " <>
        "Change each copy, or keep it with a line in .stride/.stale-#{branch}.md: " <>
        ~s(- <file>: "<statement>": <why it stays>)
    )
  end
end
