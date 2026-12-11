defmodule Mix.Lessons do
  @moduledoc """
  The engine behind `mix ios.lessons` and `mix android.lessons`: it checks an
  app's source against the lessons earlier tasks wrote into that platform's
  project skills, so a rule that a review or a test run once caught is caught
  in seconds instead, before the build.

  Each platform is a module with this behaviour (`Mix.Ios.Lessons`,
  `Mix.Android.Lessons`). It lists its lessons as rules (a pattern that the
  lesson forbids, the scopes it applies to, what to do instead and where the
  lesson is written) and maps a path to the scopes it is in.

  By default only the lines a branch adds are checked: the lines that differ
  from `main` under the platform's folder and any other folders it names, and
  every line of an untracked file. Code that was there before is left alone.

  A line that must break a rule says why in a comment, on the line itself or on
  the line above it:

      .lineLimit(1) // lesson-ok: a label chip's name is one short word

  Comment lines are not checked: `//`, `/*` and `*`, which Swift and Kotlin
  share, and `#` in an Elixir file, where the comment that keeps a line is
  `# lesson-ok: <reason>`.

  A rule matches one line (`rule/6`), a block of lines (`block_rule/5`) or the
  whole file (`file_rule/5`). A block is found in the whole file with its
  comment lines blanked, is reported at its first line, and is checked when any
  of its lines is one the branch adds. A file rule is a function of the file's
  source that returns its findings, each with the lines it covers, and a
  finding is reported when any of those lines is one the branch adds.

  A line rule can be limited to files whose source matches a pattern
  (`in_files:`, such as a file that declares a composable), and can check the
  comment lines instead of the code (`comments: true`, for a doc comment rule).
  A comment line keeps such a rule with `lesson-ok: <reason>` anywhere in it.
  """

  alias Mix.Ios

  @typedoc """
  A lesson: what it forbids, where, what to do instead, and its source. Its
  `span` says whether the pattern matches one line or a block of lines, or
  whether `check` reads the whole file.
  """
  @type rule :: %{
          id: String.t(),
          pattern: Regex.t() | nil,
          scopes: [atom()],
          message: String.t(),
          lesson: String.t(),
          span: :line | :block | :file,
          in_files: Regex.t() | nil,
          comments: boolean(),
          check: (String.t() -> [file_finding()]) | nil
        }

  @typedoc """
  A file rule's finding: the line to report it at, the text to show, and the
  lines it covers.
  """
  @type file_finding :: {pos_integer(), String.t(), Enumerable.t(pos_integer())}

  @typedoc "A line that breaks a lesson."
  @type finding :: %{path: String.t(), line: pos_integer(), text: String.t(), rule: rule()}

  @doc "The platform's name in messages, such as `iOS`."
  @callback name() :: String.t()

  @doc "The platform's folder from the repository root, such as `mobile/ios`."
  @callback dir() :: String.t()

  @doc "The wildcards under `dir/0` that `--all` checks, such as `**/*.swift`."
  @callback source_globs() :: [String.t()]

  @doc "Path fragments `--all` skips, such as build output."
  @callback ignored() :: [String.t()]

  @doc "The lessons."
  @callback rules() :: [rule()]

  @doc "The scopes a path is in; none for a file the lessons leave alone."
  @callback path_scopes(String.t()) :: [atom()]

  @doc """
  Other folders the lessons reach, each from the repository root with the
  wildcards under it that `--all` checks, such as
  `{"test/mix/tasks/android", ["**/*_test.exs"]}`.
  """
  @callback extra_sources() :: [{String.t(), [String.t()]}]

  @optional_callbacks extra_sources: 0

  @doc """
  Builds a rule whose pattern matches one line. Options:

    * `:in_files` - check only a file whose source matches this pattern
    * `:comments` - check the comment lines instead of the code, default `false`
  """
  @spec rule(String.t(), Regex.t(), [atom()], String.t(), String.t(), keyword()) :: rule()
  def rule(id, pattern, scopes, message, lesson, opts \\ []) do
    id
    |> new_rule(scopes, message, lesson, :line)
    |> Map.merge(%{
      pattern: pattern,
      in_files: opts[:in_files],
      comments: Keyword.get(opts, :comments, false)
    })
  end

  @doc """
  Builds a rule whose pattern matches a block of lines, such as a loop and the
  assertion inside it. Give the pattern the `m` modifier and start it at the
  start of a line.
  """
  @spec block_rule(String.t(), Regex.t(), [atom()], String.t(), String.t()) :: rule()
  def block_rule(id, pattern, scopes, message, lesson) do
    id |> new_rule(scopes, message, lesson, :block) |> Map.put(:pattern, pattern)
  end

  @doc """
  Builds a rule that reads the whole file: `check` takes its source and
  returns its findings, each with the lines it covers.
  """
  @spec file_rule(
          String.t(),
          (String.t() -> [file_finding()]),
          [atom()],
          String.t(),
          String.t()
        ) :: rule()
  def file_rule(id, check, scopes, message, lesson) do
    id |> new_rule(scopes, message, lesson, :file) |> Map.put(:check, check)
  end

  defp new_rule(id, scopes, message, lesson, span) do
    %{
      id: id,
      pattern: nil,
      scopes: scopes,
      message: message,
      lesson: lesson,
      span: span,
      in_files: nil,
      comments: false,
      check: nil
    }
  end

  @doc """
  The lines of one file that break one of `platform`'s lessons, in line order.
  `lines` is `:all` or the line numbers to check, counted from 1.
  """
  @spec check_file(module(), String.t(), String.t(), :all | [pos_integer()]) :: [finding()]
  def check_file(platform, path, source, lines) do
    case platform.path_scopes(path) do
      [] ->
        []

      scopes ->
        texts = String.split(source, "\n")
        file = %{path: path, source: source, texts: texts, lines: lines, language: language(path)}

        platform.rules()
        |> Enum.filter(&(applies?(&1, scopes) and in_file?(&1, source)))
        |> check_rules(file)
    end
  end

  defp in_file?(%{in_files: nil}, _source), do: true
  defp in_file?(%{in_files: pattern}, source), do: Regex.match?(pattern, source)

  defp check_rules(rules, file) do
    spans = Enum.group_by(rules, & &1.span)

    found =
      check_lines(file, Map.get(spans, :line, [])) ++
        check_blocks(file, Map.get(spans, :block, [])) ++
        check_whole(file, Map.get(spans, :file, []))

    Enum.sort_by(found, & &1.line)
  end

  defp check_lines(file, rules) do
    {comment_rules, code_rules} = Enum.split_with(rules, & &1.comments)

    [nil | file.texts]
    |> Enum.zip(Enum.with_index(file.texts, 1))
    |> Enum.filter(fn {_previous, {_text, n}} -> wanted?(n..n, file.lines) end)
    |> Enum.flat_map(&check_line(file, &1, code_rules, comment_rules))
  end

  defp wanted?(_range, :all), do: true
  defp wanted?(range, lines), do: Enum.any?(range, &(&1 in lines))

  defp check_line(file, {previous, {text, n}}, code_rules, comment_rules) do
    rules =
      if comment?(file.language, text),
        do: comment_line_rules(text, comment_rules),
        else: code_line_rules(file.language, text, previous, code_rules)

    for rule <- rules, Regex.match?(rule.pattern, text) do
      %{path: file.path, line: n, text: String.trim(text), rule: rule}
    end
  end

  # A comment line keeps its rules with a lesson-ok anywhere in it.
  defp comment_line_rules(text, rules), do: if(text =~ ~r/lesson-ok:\s*\S/, do: [], else: rules)

  defp code_line_rules(language, text, previous, rules) do
    if allowed?(language, text) or allowed_above?(language, previous), do: [], else: rules
  end

  defp check_whole(file, rules) do
    for rule <- rules,
        {line, text, covered} <- rule.check.(file.source),
        wanted?(covered, file.lines),
        not block_allowed?(file, line),
        do: %{path: file.path, line: line, text: text, rule: rule}
  end

  defp check_blocks(_file, []), do: []

  defp check_blocks(file, rules) do
    code = Enum.map_join(file.texts, "\n", &blank_comment(file.language, &1))

    for rule <- rules, first <- checked_blocks(file, rule, code) do
      text = file.texts |> Enum.at(first - 1) |> String.trim()
      %{path: file.path, line: first, text: text, rule: rule}
    end
  end

  # The first line of each block the rule's pattern matches, when one of the
  # block's lines is to be checked and no comment keeps it.
  defp checked_blocks(file, rule, code) do
    for [{start, length}] <- Regex.scan(rule.pattern, code, return: :index, capture: :first),
        first = line_at(code, start),
        wanted?(first..line_at(code, start + length), file.lines),
        not block_allowed?(file, first),
        do: first
  end

  defp blank_comment(language, text), do: if(comment?(language, text), do: "", else: text)

  defp line_at(code, offset),
    do: code |> binary_part(0, offset) |> String.split("\n") |> length()

  defp block_allowed?(file, first) do
    [above, head] = Enum.slice([nil | file.texts], first - 1, 2)
    allowed?(file.language, head) or allowed_above?(file.language, above)
  end

  defp applies?(rule, scopes), do: Enum.any?(rule.scopes, &(&1 in scopes))

  defp language(path),
    do: if(String.ends_with?(path, [".ex", ".exs"]), do: :elixir, else: :c_style)

  defp comment?(:elixir, text), do: text |> String.trim_leading() |> String.starts_with?("#")

  defp comment?(:c_style, text),
    do: text |> String.trim_leading() |> String.starts_with?(["//", "/*", "*"])

  defp allowed?(:elixir, text), do: text =~ ~r/#\s*lesson-ok:\s*\S/
  defp allowed?(:c_style, text), do: text =~ ~r{//\s*lesson-ok:\s*\S}

  defp allowed_above?(_language, nil), do: false
  defp allowed_above?(:elixir, text), do: text =~ ~r/^\s*#\s*lesson-ok:\s*\S/
  defp allowed_above?(:c_style, text), do: text =~ ~r{^\s*//\s*lesson-ok:\s*\S}

  defp mark(:elixir), do: "#"
  defp mark(:c_style), do: "//"

  @doc """
  The added line numbers of each file in a `git diff -U0` output, by path.
  A deleted file has none.
  """
  @spec added_lines(String.t()) :: %{String.t() => [pos_integer()]}
  def added_lines(diff) do
    diff
    |> String.split("\n")
    |> Enum.reduce({nil, nil, %{}}, &diff_line/2)
    |> elem(2)
    |> Map.new(fn {path, lines} -> {path, Enum.reverse(lines)} end)
  end

  defp diff_line("+++ /dev/null", {_, _, acc}), do: {nil, nil, acc}
  defp diff_line("+++ b/" <> path, {_, _, acc}), do: {path, nil, acc}
  defp diff_line("diff --git " <> _, {_, _, acc}), do: {nil, nil, acc}

  defp diff_line("@@ " <> hunk, {path, _, acc}) do
    [_, start] = Regex.run(~r/^-\S+ \+(\d+)/, hunk)
    {path, String.to_integer(start), acc}
  end

  defp diff_line("+" <> _, {path, n, acc}) when is_binary(path) and is_integer(n) do
    {path, n + 1, Map.update(acc, path, [n], &[n | &1])}
  end

  defp diff_line(_line, state), do: state

  @doc """
  Checks the lines a branch adds under the platform's folder, or with
  `all: true` every line of every source file there, and raises `Mix.Error`
  naming each broken lesson. Without git it says so and checks nothing.

  Options, with `:root` and `:find_executable` as `Mix.Ios` reads them:

    * `:base` - the branch to compare with, default `main`
    * `:all` - check every line of every source file
  """
  @spec check!(module(), keyword()) :: :ok
  def check!(platform, opts) do
    case files(platform, opts) do
      {:ok, files} ->
        files |> Enum.flat_map(&check_path(platform, &1, opts)) |> report(platform, opts)

      {:skip, reason} ->
        Mix.shell().info([:yellow, "The #{platform.name()} lessons were not checked: #{reason}"])
    end

    :ok
  end

  defp files(platform, opts) do
    if opts[:all] do
      {:ok, platform |> source_files(opts) |> Map.new(&{&1, :all})}
    else
      changed_files(platform, opts)
    end
  end

  # The platform's folder, then the other folders it names, each with its wildcards.
  defp sources(platform) do
    extra =
      if Code.ensure_loaded?(platform) and function_exported?(platform, :extra_sources, 0),
        do: platform.extra_sources(),
        else: []

    [{platform.dir(), platform.source_globs()} | extra]
  end

  defp source_files(platform, opts) do
    root = Ios.root(opts)

    platform
    |> sources()
    |> Enum.flat_map(&wildcards(root, &1))
    |> Enum.map(&Path.relative_to(&1, root))
    |> Enum.reject(&String.contains?(&1, platform.ignored()))
    |> Enum.uniq()
  end

  defp wildcards(root, {dir, globs}),
    do: Enum.flat_map(globs, &([root, dir, &1] |> Path.join() |> Path.wildcard()))

  defp changed_files(platform, opts) do
    dirs = platform |> sources() |> Enum.map(&elem(&1, 0))
    diff = ["diff", "-U0", "--no-color", "--no-ext-diff", "--no-renames", opts[:base] || "main"]
    untracked = ["ls-files", "--others", "--exclude-standard"]

    with {:ok, diff} <- git(diff ++ ["--" | dirs], opts),
         {:ok, untracked} <- git(untracked ++ ["--" | dirs], opts) do
      {:ok, diff |> added_lines() |> Map.merge(all_lines(untracked))}
    end
  end

  defp all_lines(paths), do: paths |> String.split("\n", trim: true) |> Map.new(&{&1, :all})

  defp git(args, opts) do
    find = Keyword.get(opts, :find_executable, &Ios.find_executable/1)

    if find.("git") do
      git_output(Ios.capture("git", args, Keyword.put(opts, :stderr, :discard)), args)
    else
      {:skip, "git is not installed"}
    end
  end

  defp git_output({output, 0}, _args), do: {:ok, output}

  defp git_output({_output, status}, [command | _]),
    do: {:skip, "git #{command} exited #{status}"}

  # The paths are git's own, or the source files under the platform's folder.
  # sobelow_skip ["Traversal.FileModule"]
  defp check_path(platform, {path, lines}, opts) do
    case opts |> Ios.root() |> Path.join(path) |> File.read() do
      {:ok, source} -> check_file(platform, path, source, lines)
      {:error, _} -> []
    end
  end

  defp report([], platform, _opts),
    do: Mix.shell().info([:green, "The #{platform.name()} lessons hold"])

  defp report(findings, platform, opts) do
    shell = Mix.shell()

    Enum.each(findings, fn finding ->
      shell.info([:red, "#{finding.path}:#{finding.line}: [#{finding.rule.id}] #{finding.text}"])
      shell.info("  #{finding.rule.message}. Lesson: #{finding.rule.lesson}")
    end)

    Mix.raise(
      "#{length(findings)} line(s) break an #{platform.name()} lesson#{scope_note(opts)}. " <>
        "Fix each one, or say why it must stay with a #{marks(findings)} comment"
    )
  end

  # The comment that keeps a line, in each language the findings are in.
  defp marks(findings) do
    findings
    |> Enum.map(&mark(language(&1.path)))
    |> Enum.uniq()
    |> Enum.sort(:desc)
    |> Enum.map_join(" or ", &"`#{&1} lesson-ok: <reason>`")
  end

  defp scope_note(opts),
    do: if(opts[:all], do: "", else: " added against #{opts[:base] || "main"}")
end
