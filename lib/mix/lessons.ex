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
  from `main` under the platform's folder, and every line of an untracked file.
  Code that was there before is left alone.

  A line that must break a rule says why in a comment, on the line itself or on
  the line above it:

      .lineLimit(1) // lesson-ok: a label chip's name is one short word

  Comment lines (`//`, `/*` and `*`, which Swift and Kotlin share) are not
  checked.
  """

  alias Mix.Ios

  @typedoc "A lesson: what it forbids, where, what to do instead, and its source."
  @type rule :: %{
          id: String.t(),
          pattern: Regex.t(),
          scopes: [atom()],
          message: String.t(),
          lesson: String.t()
        }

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

  @doc "Builds a rule."
  @spec rule(String.t(), Regex.t(), [atom()], String.t(), String.t()) :: rule()
  def rule(id, pattern, scopes, message, lesson) do
    %{id: id, pattern: pattern, scopes: scopes, message: message, lesson: lesson}
  end

  @doc """
  The lines of one file that break one of `platform`'s lessons. `lines` is
  `:all` or the line numbers to check, counted from 1.
  """
  @spec check_file(module(), String.t(), String.t(), :all | [pos_integer()]) :: [finding()]
  def check_file(platform, path, source, lines) do
    case platform.path_scopes(path) do
      [] ->
        []

      scopes ->
        rules = Enum.filter(platform.rules(), &applies?(&1, scopes))
        source |> numbered(lines) |> Enum.flat_map(&check_line(path, &1, rules))
    end
  end

  defp numbered(source, lines) do
    all = source |> String.split("\n") |> Enum.with_index(1)
    numbered = Enum.zip([nil | Enum.map(all, &elem(&1, 0))], all)
    wanted(numbered, lines)
  end

  defp wanted(numbered, :all), do: numbered
  defp wanted(numbered, lines), do: Enum.filter(numbered, fn {_, {_, n}} -> n in lines end)

  defp check_line(path, {previous, {text, n}}, rules) do
    if comment?(text) or allowed?(text) or allowed_above?(previous) do
      []
    else
      for rule <- rules, Regex.match?(rule.pattern, text) do
        %{path: path, line: n, text: String.trim(text), rule: rule}
      end
    end
  end

  defp applies?(rule, scopes), do: Enum.any?(rule.scopes, &(&1 in scopes))

  defp comment?(text) do
    trimmed = String.trim_leading(text)
    String.starts_with?(trimmed, ["//", "/*", "*"])
  end

  defp allowed?(text), do: text =~ ~r{//\s*lesson-ok:\s*\S}
  defp allowed_above?(nil), do: false
  defp allowed_above?(text), do: text =~ ~r{^\s*//\s*lesson-ok:\s*\S}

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

  defp source_files(platform, opts) do
    root = Ios.root(opts)

    platform.source_globs()
    |> Enum.flat_map(&(root |> Path.join(platform.dir()) |> Path.join(&1) |> Path.wildcard()))
    |> Enum.map(&Path.relative_to(&1, root))
    |> Enum.reject(&String.contains?(&1, platform.ignored()))
    |> Enum.uniq()
  end

  defp changed_files(platform, opts) do
    base = opts[:base] || "main"
    dir = platform.dir()
    diff_args = ["diff", "-U0", "--no-color", "--no-ext-diff", "--no-renames", base, "--", dir]

    with {:ok, diff} <- git(diff_args, opts),
         {:ok, untracked} <- git(["ls-files", "--others", "--exclude-standard", "--", dir], opts) do
      new = untracked |> String.split("\n", trim: true) |> Map.new(&{&1, :all})
      {:ok, diff |> added_lines() |> Map.merge(new)}
    end
  end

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
        "Fix each one, or say why it must stay with a `// lesson-ok: <reason>` comment"
    )
  end

  defp scope_note(opts),
    do: if(opts[:all], do: "", else: " added against #{opts[:base] || "main"}")
end
