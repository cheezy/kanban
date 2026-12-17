defmodule Mix.Android.BorderPadding do
  @moduledoc """
  Finds a Kotlin `.border(<w>, …)` whose next `.padding(` in the same Modifier
  chain neither is `.padding(<w>)` nor mentions `<w>`. The design's boxes are
  border-box (`.app *`), so a bordered box pads by the board's padding plus the
  border width; a padding that leaves the width out draws the content one
  border too close to the edge (W2832, W3039).

  The chain runs on across `{ … }` lambda blocks such as `clearAndSetSemantics { }`;
  a border with no `.padding(` after it in its chain is left alone.
  """

  @doc """
  The `.border(` calls that break the rule: the line of the call, its text and
  the lines from the call to the `.padding(` it is checked against.
  """
  @spec unpadded(String.t()) :: [Mix.Lessons.file_finding()]
  def unpadded(source) do
    code = blank_comments(source)
    texts = String.split(source, "\n")

    ~r/\.border\(/
    |> Regex.scan(code, return: :index)
    |> Enum.flat_map(fn [{start, length}] -> finding(code, texts, start, start + length) end)
  end

  defp finding(code, texts, start, args_offset) do
    case chain_padding(code, args_offset) do
      {width, padding_at, padding} ->
        if mentions?(padding, width), do: [], else: [located(code, texts, start, padding_at)]

      nil ->
        []
    end
  end

  defp located(code, texts, start, padding_at) do
    first = line_at(code, start)

    {first, texts |> Enum.at(first - 1) |> String.trim(),
     Enum.to_list(first..line_at(code, padding_at))}
  end

  # The border's width, the offset of the next `.padding(` in its chain and its
  # arguments; nil when the chain has none.
  defp chain_padding(code, offset) do
    rest = binary_part(code, offset, byte_size(code) - offset)

    with {:ok, width, after_border} <- border_width(rest),
         {:ok, padding, padding_rest} <- next_padding(after_border) do
      {width, byte_size(code) - byte_size(padding_rest), padding}
    else
      _ -> nil
    end
  end

  defp border_width(text) do
    with {:ok, args, rest} <- group(text, ?(, ?)) do
      case width(args) do
        "" -> :error
        width -> {:ok, width, rest}
      end
    end
  end

  # Walks the chain after a call: a `{ … }` block or a `.name(…)` call goes by,
  # `.padding(…)` is the answer, and anything else ends the chain.
  defp next_padding(text) do
    case String.trim_leading(text) do
      "{" <> rest -> skip_group(rest, ?{, ?})
      "?." <> rest -> next_call(rest)
      "." <> rest -> next_call(rest)
      _ -> :none
    end
  end

  defp skip_group(text, open, close) do
    case group(text, open, close) do
      {:ok, _inside, rest} -> next_padding(rest)
      :error -> :none
    end
  end

  # A call after a dot: `.name(…)`, `.name { … }` or `.name(…) { … }`.
  defp next_call(text) do
    case Regex.run(~r/^(\w+)(.*)$/s, text, capture: :all_but_first) do
      [name, after_name] -> call(name, after_name, text)
      nil -> :none
    end
  end

  defp call("padding", "(" <> args_text, text) do
    case group(args_text, ?(, ?)) do
      {:ok, args, _rest} -> {:ok, args, text}
      :error -> :none
    end
  end

  defp call(_name, "(" <> args_text, _text), do: skip_group(args_text, ?(, ?))
  defp call(_name, after_name, _text), do: next_padding(after_name)

  # The text inside a group whose opening delimiter was just read, and the
  # text after its closing one.
  defp group(text, open, close) do
    with {:ok, size} <- close_index(text, open, close, 1, 0) do
      inside = binary_part(text, 0, size)
      {:ok, inside, binary_part(text, size + 1, byte_size(text) - size - 1)}
    end
  end

  defp close_index(<<>>, _open, _close, _depth, _size), do: :error
  defp close_index(<<close, _::binary>>, _open, close, 1, size), do: {:ok, size}

  defp close_index(<<close, rest::binary>>, open, close, depth, size),
    do: close_index(rest, open, close, depth - 1, size + 1)

  defp close_index(<<open, rest::binary>>, open, close, depth, size),
    do: close_index(rest, open, close, depth + 1, size + 1)

  defp close_index(<<_, rest::binary>>, open, close, depth, size),
    do: close_index(rest, open, close, depth, size + 1)

  # The border's width: its first argument, or the first of a `BorderStroke(…)`.
  defp width(args) do
    args
    |> first_argument()
    |> String.replace(~r/^(?:width\s*=\s*|border\s*=\s*)/, "")
    |> unwrap_stroke()
    |> String.replace(~r/^width\s*=\s*/, "")
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
  end

  defp unwrap_stroke(argument) do
    case Regex.run(~r/^\s*BorderStroke\((.*)\)\s*$/s, argument) do
      [_, inside] -> first_argument(inside)
      nil -> argument
    end
  end

  defp first_argument(args), do: args |> first_argument(0, []) |> String.trim()

  defp first_argument(<<>>, _depth, acc), do: to_text(acc)
  defp first_argument(<<?,, _::binary>>, 0, acc), do: to_text(acc)

  defp first_argument(<<c, rest::binary>>, depth, acc) when c in [?(, ?[, ?{],
    do: first_argument(rest, depth + 1, [c | acc])

  defp first_argument(<<c, rest::binary>>, depth, acc) when c in [?), ?], ?}],
    do: first_argument(rest, depth - 1, [c | acc])

  defp first_argument(<<c, rest::binary>>, depth, acc), do: first_argument(rest, depth, [c | acc])

  defp to_text(acc), do: acc |> Enum.reverse() |> :binary.list_to_bin()

  # The padding names the width as a whole word or expression, so `1.dp` is
  # not found in `11.dp` or `0.1.dp`.
  defp mentions?(padding, width) do
    pattern = Regex.compile!(boundary(width) <> Regex.escape(width) <> "(?!\\w)")
    Regex.match?(pattern, padding)
  end

  defp boundary(<<digit, _::binary>>) when digit in ?0..?9, do: "(?<![\\w.])"
  defp boundary(_width), do: "(?<!\\w)"

  defp blank_comments(source) do
    source
    |> then(&Regex.replace(~r{/\*.*?\*/}s, &1, fn comment -> blank(comment) end))
    |> then(&Regex.replace(~r{//[^\n]*}, &1, fn comment -> blank(comment) end))
  end

  defp blank(text), do: Regex.replace(~r/[^\n]/, text, " ")

  defp line_at(code, offset),
    do: code |> binary_part(0, offset) |> String.split("\n") |> length()
end
