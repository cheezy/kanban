defmodule Mix.Android.UnusedImport do
  @moduledoc """
  Finds a Kotlin import whose name, or its alias, appears nowhere else in the
  file. ktlint refuses them, but only when it runs: in W2839 about 35 reached
  the Android reviewer after a file was split, and `mix android.lessons`
  passed.

  A value read from the theme uses no import: `colorScheme.background` hid the
  unused `background` modifier from W2859's checks.
  """

  # Operator and delegate functions are called through syntax (`by`, `+`,
  # `a[i]`, destructuring), so their imports never appear by name.
  @operators ~w(getValue setValue provideDelegate plus minus times div rem rangeTo rangeUntil
                unaryPlus unaryMinus not inc dec contains get set invoke compareTo equals
                iterator next hasNext plusAssign minusAssign timesAssign divAssign remAssign)

  @import ~r/^\s*import\s+([\w.`]+?)(?:\s+as\s+(`?\w+`?))?\s*;?\s*$/

  @theme_value ~r/\b(colorScheme|typography|shapes|colors)\s*\.\s*\w+/

  @doc "Each unused import: its line, what to show, and every line of the file."
  @spec unused(String.t()) :: [Mix.Lessons.file_finding()]
  def unused(source) do
    numbered = source |> String.split("\n") |> Enum.with_index(1)
    numbered |> Enum.flat_map(&import_name/1) |> unused_in(numbered)
  end

  defp unused_in(imports, numbered) do
    rest = without_lines(numbered, MapSet.new(imports, &elem(&1, 0)))
    whole = 1..length(numbered)

    for {n, name} <- imports, not used?(rest, name) do
      {n, "the import of `#{name}` is not used in this file", whole}
    end
  end

  defp without_lines(numbered, lines) do
    numbered
    |> Enum.reject(fn {_text, n} -> n in lines end)
    |> Enum.map_join("\n", &elem(&1, 0))
    |> String.replace(@theme_value, "\\1")
  end

  defp import_name({text, n}) do
    case Regex.run(@import, text) do
      [_, path, alias_name] -> named(n, alias_name, path)
      [_, path] -> named(n, nil, path)
      nil -> []
    end
  end

  defp named(n, nil, path), do: named(n, path |> String.split(".") |> List.last(), path)

  defp named(n, name, _path) do
    name = String.trim(name, "`")
    if name in @operators or component?(name), do: [], else: [{n, name}]
  end

  defp component?(name), do: name =~ ~r/^component\d+$/

  defp used?(text, name), do: text =~ ~r/(?<![\w$])#{Regex.escape(name)}(?![\w$])/
end
