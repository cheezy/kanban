defmodule Kanban.Mobile.AndroidTextWrappingTest do
  @moduledoc """
  Holds every text the Android app draws to `TextStyle.wrapping()`, so a long
  German word at 200% breaks with a hyphen and Japanese breaks where a phrase
  ends. A code, a count and a file path are drawn as they are.
  """

  use ExUnit.Case, async: true

  @android Path.expand("../../../mobile/android", __DIR__)

  # What is drawn as it comes: codes, paths, diff lines, counts and initials.
  @exact_styles ~w(code keyCap detailMono valueMono goalCode boardBadge segmentCount tileCount fileTitle)

  # Texts that are no words: the marks between them, a count, and the name Stride.
  @exact_texts ["BULLET", "MIDDOT", "numbers.format(", "R.string.app_name", ".initials("]

  test "every text the app draws wraps with a hyphen" do
    # The widget is Glance, whose texts take no hyphenation.
    unwrapped =
      for {path, source} <- sources(),
          not String.starts_with?(path, "widget/"),
          call <- unwrapped_texts(source),
          do: "#{path}: #{call}"

    assert unwrapped == []
  end

  test "no screen fades with an opacity, which no contrast check sees" do
    faded = for {path, source} <- sources(), faded?(source), do: path

    assert faded == []
  end

  for fade <- [
        "Modifier.alpha(0.6f)",
        "colors.ink.copy(alpha = 0.6f)",
        "Modifier.graphicsLayer(alpha = DISABLED)",
        "Modifier.graphicsLayer { alpha = 0.6f }"
      ] do
    @fade fade

    test "#{fade} is a fade" do
      assert faded?(@fade)
    end
  end

  test "a colour of its own is no fade" do
    refute faded?("Text(title, color = StrideTheme.colors.ink3)")
  end

  test "a text with a plain style is named" do
    assert unwrapped_texts("Text(text = title, style = MaterialTheme.typography.bodyLarge)") ==
             ["text = title, style = MaterialTheme.typography.bodyLarge"]
  end

  test "a text with no style is named" do
    assert unwrapped_texts("title = { Text(stringResource(title)) }") == ["stringResource(title)"]
  end

  test "a BasicText with a plain style is named" do
    assert unwrapped_texts("BasicText(text, style = StrideTextStyles.cardBody)") ==
             ["text, style = StrideTextStyles.cardBody"]
  end

  test "a text that wraps passes" do
    assert unwrapped_texts("Text(title, style = StrideTextStyles.cardBody.wrapping())") == []
  end

  test "a text whose style is a value that wraps passes" do
    source = """
    val style = StrideTextStyles.cardBody.wrapping()
    Text(goal.board, color = ink, style = style)
    """

    assert unwrapped_texts(source) == []
  end

  test "a text whose style is a value that does not wrap is named" do
    source = """
    val style = StrideTextStyles.cardBody
    Text(goal.board, style = style)
    """

    assert unwrapped_texts(source) == ["goal.board, style = style"]
  end

  for style <- @exact_styles do
    @style style

    test "a text in #{style} is drawn as it is" do
      assert unwrapped_texts("Text(value, style = StrideTextStyles.#{@style})") == []
    end
  end

  test "a style that only starts like a code's is named" do
    assert unwrapped_texts("Text(value, style = StrideTextStyles.codeNote)") ==
             ["value, style = StrideTextStyles.codeNote"]
  end

  test "a function whose name ends in Text is no text of its own" do
    assert unwrapped_texts("NowText(title)\nmodel.Text(title)") == []
  end

  defp sources do
    for pattern <- ["*/src/main/**/*.kt", "*/*/src/main/**/*.kt"],
        path <- @android |> Path.join(pattern) |> Path.wildcard(),
        do: {Path.relative_to(path, @android), File.read!(path)}
  end

  defp faded?(source), do: source =~ ~r/\.alpha\(|\balpha = /

  # The arguments, on one line, of each Text or BasicText call that neither
  # wraps nor draws a value as it is.
  defp unwrapped_texts(source) do
    for [{start, length}] <- Regex.scan(~r/(?<![\w.])(?:Basic)?Text\(/, source, return: :index),
        from = start + length,
        call = source |> binary_part(from, byte_size(source) - from) |> arguments(1, []),
        not (wraps?(call, source) or exact?(call)),
        do: call |> String.split() |> Enum.join(" ")
  end

  defp arguments(<<?), _rest::binary>>, 1, read), do: read |> Enum.reverse() |> List.to_string()

  defp arguments(<<char::utf8, rest::binary>>, depth, read),
    do: arguments(rest, depth + step(char), [char | read])

  defp step(?(), do: 1
  defp step(?)), do: -1
  defp step(_char), do: 0

  defp wraps?(call, source) do
    case Regex.run(~r/style = (\w+)\s*(?:,|$)/, call, capture: :all_but_first) do
      [name] -> source =~ ~r/val #{name}\b[^\n]*=[^\n]*\.wrapping\(\)/
      nil -> call =~ ".wrapping()"
    end
  end

  defp exact?(call) do
    call =~ ~r/StrideTextStyles\.(?:#{Enum.join(@exact_styles, "|")})\b/ or
      Enum.any?(@exact_texts, &String.contains?(call, &1))
  end
end
