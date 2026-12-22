defmodule Mix.Android.UnusedPublic do
  @moduledoc """
  Finds a `public` Kotlin declaration of a module that no production code uses
  once the branch is done. A module's `public` hides dead code from ktlint and
  the compiler, and a test that still calls it keeps it looking alive: W2856
  moved the one caller of `DecisionPush.ofPush` and left the function and its
  tests, which the task review found.

  Only a declaration on a line the branch adds, or one a line it removes
  called, is looked up. A member of an `object` or a companion is looked up as
  `Owner.name`, and any other by its name, so a name shared with something in
  use passes.
  """

  alias Mix.Ios

  # Where a declaration is checked: the modules another module can use.
  @declares ~r{^mobile/android/(?!app/|build-logic/).+/src/main/.+\.kt$}
  @generated ~r{/DesignTokens\.kt$}

  # What counts as a use: every variant's own code and what its manifest names.
  @production ~r{^mobile/android/(?!build-logic/).+/src/(?!test(?!Fixtures)|androidTest)[^/]+/(?:.+\.kt|AndroidManifest\.xml)$}

  # An operator is called through its sign, so its name is not looked up.
  @declaration ~r/^\s*(?:@\S+\s+)*public\s+(?:(?:abstract|annotation|const|data|enum|final|fun|infix|inline|lateinit|open|sealed|suspend|tailrec|value)\s+)*(?:class|interface|object|fun|val|var|typealias)\s+(?:<[^>]*>\s*)?(?:[\w.<>?*, ]+\.)?`?(\w+)`?/

  @companion ~r/\bcompanion\s+object\b/
  @object ~r/\bobject\s+(\w+)/
  @type_name ~r/\b(?:class|interface|object)\s+(\w+)/

  @comment ~r{^\s*(?://|/\*|\*)}
  @import ~r/^\s*import\s/
  @lesson_ok ~r{//\s*lesson-ok:\s*\S}

  # An implementation is no use of what it overrides.
  @override ~r/\boverride\s+(?:\w+\s+)*?(?:fun|val|var)\s+`?\w+`?/

  @doc """
  Raises `Mix.Error` naming each declaration to delete. Takes the options of
  `Mix.Lessons.check!/2`; without git there is nothing to check.
  """
  @spec check!(keyword()) :: :ok
  def check!(opts) do
    find = Keyword.get(opts, :find_executable, &Ios.find_executable/1)
    if find.("git"), do: opts |> found() |> report(), else: :ok
  end

  defp found(opts) do
    diff =
      git(["diff", "-U0", "--no-renames", opts[:base] || "main", "--", "mobile/android"], opts)

    untracked =
      paths(["ls-files", "--others", "--exclude-standard", "--", "mobile/android"], opts)

    added = diff |> Mix.Lessons.added_lines() |> Map.merge(Map.new(untracked, &{&1, :all}))

    if added == %{} and diff == "",
      do: [],
      else: opts |> sources(untracked) |> unused(added, removed(diff))
  end

  @doc """
  Each `{path, line, name}` of a public declaration in `sources`, a map of
  source by path, that no production code uses. `added` holds the lines the
  branch adds by path (`:all` for a new file), and `removed` the text of the
  lines it takes out of production code.
  """
  @spec unused(%{String.t() => String.t()}, map(), String.t()) ::
          [{String.t(), pos_integer(), String.t()}]
  def unused(sources, added, removed) do
    uses = for {path, source} <- sources, path =~ @production, do: {path, text(source)}

    for declaration <- touched(sources, added, removed),
        not used?(declaration, uses),
        do: {declaration.path, declaration.line, shown(declaration)}
  end

  defp touched(sources, added, removed) do
    for {path, source} <- sources,
        declares?(path),
        declaration <- declarations(path, source),
        touched?(declaration, Map.get(added, path, []), removed),
        do: declaration
  end

  defp declares?(path), do: path =~ @declares and not (path =~ @generated)

  defp touched?(_declaration, :all, _removed), do: true
  defp touched?(%{line: line} = d, lines, removed), do: line in lines or removed =~ pattern(d)

  # ---------------------------------------------------------------- the declarations

  defp declarations(path, source) do
    lines = String.split(source, "\n")

    for {text, index} <- Enum.with_index(lines),
        name = captured(@declaration, text),
        above = lines |> Enum.take(index) |> Enum.reverse(),
        not excused?([text | above]),
        do: %{path: path, line: index + 1, name: name, text: text, owner: owner(text, above)}
  end

  defp excused?(lines), do: lines |> Enum.take(2) |> Enum.any?(&(&1 =~ @lesson_ok))

  # The object a member is read through: its own name, or the class of a companion.
  defp owner(text, above) do
    case outer(text, above) do
      nil -> nil
      {line, rest} -> owner_name(line, rest)
    end
  end

  defp owner_name(line, above) do
    cond do
      line =~ @companion -> class_of(line, above)
      line =~ @object -> captured(@object, line)
      true -> nil
    end
  end

  # A class whose constructor spans lines closes it at the class's own indent.
  defp class_of(text, above) do
    case outer(text, above) do
      nil -> nil
      {line, rest} -> captured(@type_name, line) || class_of(text, rest)
    end
  end

  # The nearest line above that is indented less, and the lines above it.
  defp outer(text, above) do
    depth = indent(text)

    case Enum.drop_while(above, &(String.trim(&1) == "" or indent(&1) >= depth)) do
      [] -> nil
      [line | rest] -> {line, rest}
    end
  end

  defp indent(line), do: ~r/^\s*/ |> Regex.run(line) |> hd() |> String.length()

  defp captured(pattern, line) do
    case Regex.run(pattern, line) do
      [_, name] -> name
      nil -> nil
    end
  end

  # ---------------------------------------------------------------- the uses

  # The code of a file and its imports, apart: an import alone uses no name.
  defp text(source) do
    {imports, code} =
      source
      |> String.split("\n")
      |> Enum.reject(&(&1 =~ @comment))
      |> Enum.split_with(&(&1 =~ @import))

    %{code: code |> Enum.join("\n") |> String.replace(@override, ""), imports: imports}
  end

  defp used?(%{path: path} = declaration, uses) do
    Enum.any?(uses, fn
      {^path, text} -> used_at_home?(declaration, text.code)
      {_other, text} -> used_in?(declaration, text)
    end)
  end

  defp used_at_home?(%{name: name, text: text}, code),
    do: code |> String.replace(text, "", global: false) |> String.match?(word(name))

  defp used_in?(%{owner: nil} = declaration, text), do: text.code =~ pattern(declaration)

  defp used_in?(declaration, text),
    do: Enum.any?([text.code | text.imports], &(&1 =~ pattern(declaration)))

  defp pattern(%{owner: nil, name: name}), do: word(name)
  defp pattern(%{owner: owner, name: name}), do: word("#{owner}(?:\\.Companion)?\\??\\.#{name}")

  defp word(name), do: Regex.compile!("(?<![\\w$])#{name}(?!\\w)")

  defp shown(%{owner: nil, name: name}), do: name
  defp shown(%{owner: owner, name: name}), do: "#{owner}.#{name}"

  # ---------------------------------------------------------------- the branch

  defp removed(diff) do
    diff
    |> String.split(~r/^diff --git a\//m, trim: true)
    |> Enum.filter(&(&1 |> String.split(" b/", parts: 2) |> hd() =~ @production))
    |> Enum.flat_map(&removed_lines/1)
    |> Enum.reject(&(&1 =~ @comment or &1 =~ @import))
    |> Enum.join("\n")
  end

  defp removed_lines(file) do
    hunks = file |> String.split(~r/^@@/m) |> tl()
    for hunk <- hunks, "-" <> line <- String.split(hunk, "\n"), do: line
  end

  defp sources(opts, untracked) do
    for path <- paths(["ls-files", "--", "mobile/android"], opts) ++ untracked,
        path =~ @production,
        {:ok, source} <- [opts |> Ios.root() |> Path.join(path) |> File.read()],
        into: %{},
        do: {path, source}
  end

  defp paths(args, opts), do: args |> git(opts) |> String.split("\n", trim: true)

  # A folder with no `main` to compare with has no branch to check.
  defp git(args, opts) do
    case Ios.capture("git", args, Keyword.put(opts, :stderr, :discard)) do
      {output, 0} -> output
      {_output, _status} -> ""
    end
  end

  defp report([]), do: :ok

  defp report(unused) do
    for {path, line, name} <- unused,
        do: Mix.shell().info([:red, "unused: ", "#{path}:#{line} #{name}"])

    Mix.raise(
      "#{length(unused)} public declaration(s) no production code uses. Delete each, with the " <>
        "tests that only call it, or say on the line above why it stays: // lesson-ok: <reason>"
    )
  end
end
