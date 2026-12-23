defmodule Mix.Android.UnshotState do
  @moduledoc """
  Finds a state a screen shows while something is on its way (loading more,
  promoting, saving) that no screenshot test of its module draws.
  `Mix.Android.ScreenshotCoverage` checks the forms of a state a test shoots;
  one that is never shot has none to check, and W2863's review found two.

  Such a state is a constructor's `val …ing: Boolean = false` in a
  `*UiState.kt` that the rest of the file reads. A `*ScreenshotTest.kt` of the
  module draws it by setting it to `true`. Only the modules in which the branch
  changes one of those two kinds of file are checked. A
  `// lesson-ok: <reason>` on the flag's line, or directly above it, keeps a
  state left out on purpose.
  """

  alias Mix.Ios

  @flag ~r/^\s*(?:private |internal |public )*val (\w+ing(?:[A-Z]\w*)?): Boolean = false\b/
  @comment ~r{^\s*(?://|/\*|\*)}
  @kept ~r{//\s*lesson-ok:\s*\S}
  @changed ~r{^(mobile/android/(?:app|(?:feature|core)/\w+))/src/(?:main|test)/.+(?:UiState|ScreenshotTest)\.kt$}

  @doc """
  Raises `Mix.Error` naming each state to draw. Takes the options of
  `Mix.Lessons.check!/2`; without git there is nothing to check.
  """
  @spec check!(keyword()) :: :ok
  def check!(opts) do
    find = Keyword.get(opts, :find_executable, &Ios.find_executable/1)

    if find.("git"),
      do: opts |> modules() |> Enum.flat_map(&found(&1, opts)) |> report(),
      else: :ok
  end

  @doc """
  Each `{line, flag}` of a `*UiState.kt` source that the file reads and that
  none of the screenshot tests' sources sets to `true`.
  """
  @spec unshot(String.t(), [String.t()]) :: [{pos_integer(), String.t()}]
  def unshot(source, tests) do
    lines = String.split(source, "\n")

    lines
    |> flags()
    |> Enum.filter(fn {_line, flag} -> read?(flag, lines) and not drawn?(flag, tests) end)
  end

  # The line number and name of each flag, without those a comment keeps.
  defp flags(lines) do
    for {{line, above}, n} <- lines |> Enum.zip(["" | lines]) |> Enum.with_index(1),
        [flag] <- [Regex.run(@flag, line, capture: :all_but_first)],
        not (line =~ @kept or above =~ @kept),
        do: {n, flag}
  end

  defp drawn?(flag, tests), do: Enum.any?(tests, &(&1 =~ ~r/\b#{flag} = true\b/))

  defp read?(flag, lines) do
    Enum.any?(lines, &(&1 =~ ~r/\b#{flag}\b/ and not (&1 =~ @comment) and not (&1 =~ @flag)))
  end

  defp modules(opts) do
    diff = ["diff", "--name-only", "--no-renames", opts[:base] || "main", "--", "mobile/android"]
    untracked = ["ls-files", "--others", "--exclude-standard", "--", "mobile/android"]

    [diff, untracked]
    |> Enum.flat_map(&(&1 |> git(opts) |> String.split("\n", trim: true)))
    |> Enum.flat_map(&(Regex.run(@changed, &1, capture: :all_but_first) || []))
    |> Enum.uniq()
  end

  defp found(module, opts) do
    folder = opts |> Ios.root() |> Path.join(module)
    tests = folder |> sources("test", "*ScreenshotTest.kt") |> Enum.map(&elem(&1, 1))

    for {path, source} <- sources(folder, "main", "*UiState.kt"),
        {line, flag} <- unshot(source, tests),
        do: "#{Path.join(module, Path.relative_to(path, folder))}:#{line} #{flag}"
  end

  defp sources(folder, set, name) do
    [folder, "src", set, "**", name]
    |> Path.join()
    |> Path.wildcard()
    |> Enum.map(&{&1, File.read!(&1)})
  end

  # A folder with no `main` to compare with has no branch to check.
  defp git(args, opts) do
    case Ios.capture("git", args, Keyword.put(opts, :stderr, :discard)) do
      {output, 0} -> output
      {_output, _status} -> ""
    end
  end

  defp report([]), do: :ok

  defp report(states) do
    Enum.each(states, &Mix.shell().info([:red, "unshot state: ", &1]))

    Mix.raise(
      "#{length(states)} state(s) a screen shows have no screenshot. Shoot each in a " <>
        "*ScreenshotTest.kt of its module with the flag set to true, or say on the line above " <>
        "the flag why it needs none: // lesson-ok: <reason>"
    )
  end
end
