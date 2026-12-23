defmodule Mix.Android.SavedState do
  @moduledoc """
  Finds a feature's class that is given a `SavedStateHandle` and that Sign in
  never clears. The handle outlives the process, so what the class saved for
  one person can open for the next: W3038's first review found the notes of a
  change request kept that way.

  Sign in reaches a class through its own `override fun forget()`, or through
  the `forget()` of a class that takes it as a constructor parameter and calls
  it there, as `ReviewSessions` does.

  A `// lesson-ok: <reason>` on the class's line, or directly above it, keeps it.
  """

  alias Mix.Ios

  @features "mobile/android/feature/*/src/main/**/*.kt"
  @callers [@features, "mobile/android/app/src/main/**/*.kt"]
  # A top-level class and its constructor's parameters, nested parentheses included.
  @class ~r/^(?:[a-z]+ )*class (\w+)[^({]*(\((?:[^()]++|(?2))*+\))/m
  @handle ~r/:\s*SavedStateHandle\b/
  @forget ~r/\boverride\s+fun\s+forget\(\).*?(?=\n    \}|\z)/s
  @kept ~r{//\s*lesson-ok:\s*\S}

  @doc "Raises `Mix.Error` naming each class under `opts[:root]` that Sign in never clears."
  @spec check!(keyword()) :: :ok
  def check!(opts) do
    root = Ios.root(opts)
    callers = read(root, @callers)

    root
    |> read([@features])
    |> uncleared(callers)
    |> report()
  end

  @doc """
  The `path:line` of each class in `features` that holds a handle and that
  neither its own `forget()` nor one in `callers` clears. Both map a path to
  its Kotlin source.
  """
  @spec uncleared(%{String.t() => String.t()}, %{String.t() => String.t()}) :: [String.t()]
  def uncleared(features, callers) do
    forgetting = forgetting(callers)

    features
    |> Enum.flat_map(&classes/1)
    |> Enum.filter(&(holds_handle?(&1) and !cleared?(&1, forgetting)))
    |> Enum.map(&"#{&1.path}:#{&1.line}")
  end

  defp forgetting(callers),
    do: callers |> Enum.flat_map(&classes/1) |> Enum.filter(& &1.forget)

  defp holds_handle?(class), do: class.parameters =~ @handle and !class.forget and !class.kept

  defp cleared?(class, forgetting), do: Enum.any?(forgetting, &clears?(&1, class.name))

  defp classes({path, source}) do
    @class
    |> Regex.scan(source, return: :index)
    |> Enum.map(&class(path, source, &1))
  end

  defp class(path, source, [{start, length}, name, parameters]) do
    line = line(source, start)

    %{
      path: path,
      line: line,
      name: slice(source, name),
      parameters: slice(source, parameters),
      forget: source |> body(start + length) |> forget(),
      kept: kept?(source, line)
    }
  end

  defp line(source, start),
    do: source |> binary_part(0, start) |> String.split("\n") |> length()

  defp slice(source, {start, length}), do: binary_part(source, start, length)

  # A top-level class ends at the first brace in the first column.
  defp body(source, from) do
    source
    |> binary_part(from, byte_size(source) - from)
    |> String.split("\n}", parts: 2)
    |> hd()
  end

  defp forget(body) do
    case Regex.run(@forget, body) do
      [forget] -> forget
      nil -> nil
    end
  end

  # The parameter has to be used in forget(), not only taken.
  defp clears?(caller, name) do
    ~r/\b(\w+)\s*:\s*#{name}\b/
    |> Regex.scan(caller.parameters, capture: :all_but_first)
    |> Enum.any?(fn [parameter] -> caller.forget =~ ~r/\b#{parameter}\??\.\w/ end)
  end

  defp kept?(source, line) do
    source
    |> String.split("\n")
    |> Enum.slice(max(line - 2, 0)..(line - 1))
    |> Enum.any?(&(&1 =~ @kept))
  end

  defp read(root, globs) do
    for glob <- globs, path <- root |> Path.join(glob) |> Path.wildcard(), into: %{} do
      {Path.relative_to(path, root), File.read!(path)}
    end
  end

  defp report([]), do: :ok

  defp report(places) do
    Enum.each(places, &Mix.shell().info([:red, "saved state: ", &1]))

    Mix.raise(
      "#{length(places)} class(es) take a SavedStateHandle that Sign in never clears, so what they " <>
        "saved can open for the next person. Give the class `override fun forget()` from its " <>
        "feature's session interface, or clear it in the forget() of a class that takes it, as " <>
        "ReviewSessions does, and test it. Keep a class that saves nothing of the person's with a " <>
        "`// lesson-ok: <reason>` comment above it."
    )
  end
end
