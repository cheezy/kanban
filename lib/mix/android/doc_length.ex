defmodule Mix.Android.DocLength do
  @moduledoc """
  Finds a Kotlin doc comment longer than eight lines, its `/**` and `*/`
  included. A doc gives its purpose and one rule; the long ones in the app
  were lists of what the code already says (every binding, case or callback),
  and the Android reviewer found them in W2830, W2835 and W2836.
  """

  @max_lines 8

  @doc """
  Each doc comment over #{@max_lines} lines: its first line, its length, and
  its lines.
  """
  @spec too_long(String.t()) :: [Mix.Lessons.file_finding()]
  def too_long(source) do
    source
    |> String.split("\n")
    |> Enum.with_index(1)
    |> Enum.chunk_while(nil, &doc_line/2, &finish/1)
    |> Enum.filter(&(length(&1) > @max_lines))
    |> Enum.map(fn [first | _] = lines ->
      {first, "a doc comment of #{length(lines)} lines (at most #{@max_lines})", lines}
    end)
  end

  # Collects the lines of each doc comment, from its `/**` to its `*/`.
  defp doc_line({text, n}, nil) do
    cond do
      not (text |> String.trim_leading() |> String.starts_with?("/**")) -> {:cont, nil}
      String.contains?(text, "*/") -> {:cont, [n], nil}
      true -> {:cont, [n]}
    end
  end

  defp doc_line({text, n}, lines) do
    if String.contains?(text, "*/"),
      do: {:cont, Enum.reverse([n | lines]), nil},
      else: {:cont, [n | lines]}
  end

  defp finish(nil), do: {:cont, nil}
  defp finish(lines), do: {:cont, Enum.reverse(lines), nil}
end
