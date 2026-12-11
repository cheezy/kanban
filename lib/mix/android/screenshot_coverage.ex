defmodule Mix.Android.ScreenshotCoverage do
  @moduledoc """
  Finds the states a Roborazzi screenshot test leaves unshot. Design §19.3 asks
  for every state a screen has in light and dark, each at 100% and 200% font
  scale, on the phone and on the tablet: eight images a state. A review found a
  missing one in three Android tasks, so `mix android.lessons` checks it.

  The tests here shoot through a helper, one call a test, under the test's
  `@Config(qualifiers = …)`:

      @Config(qualifiers = TABLET)
      fun tabletDarkLargestText() = capture(darkTheme = true, fontScale = LARGEST)

  A call's `darkTheme = true` makes it dark, `fontScale = LARGEST` (or `2f`)
  makes it 200%, and a qualifier that names a tablet (`TABLET`, `sw600dp`, a
  width of 600 dp or more) puts it on the tablet. The rest of the call's
  arguments, and a trailing lambda, name its state.
  """

  @call ~r/(?:^|[={]\s*)capture(?!RoboImage)\w*\((.*)$/
  @qualifiers ~r/qualifiers\s*=\s*(.+?)\)\s*$/
  @dark ~r/darkTheme\s*=\s*true\b/
  @largest ~r/fontScale\s*=\s*(?:LARGEST|2(?:\.0)?f)\b/
  @tablet ~r/TABLET|\bsw\d{3,}dp|\bw(?:[6-9]\d\d|\d{4,})dp/
  @dimensions ~r/\b(?:darkTheme|fontScale)\s*=\s*[\w.]+\s*,?/

  @combinations for dark <- [false, true],
                    largest <- [false, true],
                    tablet <- [false, true],
                    do: {dark, largest, tablet}

  @doc """
  Each state the test does not shoot in all eight forms: its first shot's
  line, the forms it lacks, and the lines of its shots. A source with no
  `captureRoboImage` has none.
  """
  @spec missing(String.t()) :: [Mix.Lessons.file_finding()]
  def missing(source) do
    if source =~ "captureRoboImage" do
      source
      |> String.split("\n")
      |> Enum.with_index(1)
      |> Enum.reduce({nil, []}, &shot/2)
      |> elem(1)
      |> Enum.reverse()
      |> Enum.group_by(& &1.state)
      |> Enum.flat_map(&gaps/1)
      |> Enum.sort()
    else
      []
    end
  end

  # Keeps the qualifiers a test's `@Config` sets until its shot reads them.
  defp shot({text, n}, {qualifiers, shots}) do
    case line_kind(text) do
      {:qualifiers, value} -> {value, shots}
      {:call, args} -> {nil, [form(n, args, qualifiers || "") | shots]}
      :other -> {qualifiers, shots}
    end
  end

  defp line_kind(text) do
    cond do
      text =~ ~r/\bfun\s+capture/ -> :other
      match = Regex.run(@qualifiers, text, capture: :all_but_first) -> {:qualifiers, hd(match)}
      match = Regex.run(@call, text, capture: :all_but_first) -> {:call, hd(match)}
      true -> :other
    end
  end

  defp form(line, args, qualifiers) do
    %{
      line: line,
      state: state(args),
      form: {args =~ @dark, args =~ @largest, qualifiers =~ @tablet}
    }
  end

  # The call's other arguments and its trailing lambda, without the paren
  # that closes the call.
  defp state(args) do
    args
    |> String.replace(@dimensions, "")
    |> drop_closing_paren()
    |> String.replace(~r/\s+/, " ")
    |> String.replace(~r/^[\s,]+|[\s,]+$/, "")
  end

  defp drop_closing_paren(args) do
    args
    |> String.graphemes()
    |> Enum.reduce({0, []}, &paren/2)
    |> elem(1)
    |> Enum.reverse()
    |> Enum.join()
  end

  defp paren(")", {0, kept}), do: {:closed, kept}
  defp paren("(", {depth, kept}) when is_integer(depth), do: {depth + 1, ["(" | kept]}
  defp paren(")", {depth, kept}) when is_integer(depth), do: {depth - 1, [")" | kept]}
  defp paren(char, {depth, kept}), do: {depth, [char | kept]}

  defp gaps({state, shots}) do
    case @combinations -- Enum.map(shots, & &1.form) do
      [] ->
        []

      absent ->
        lines = Enum.map(shots, & &1.line)
        text = "#{name(state)} has no #{Enum.map_join(absent, ", no ", &describe/1)}"
        [{Enum.min(lines), text, lines}]
    end
  end

  defp name(""), do: "the default state"
  defp name(state), do: "state `#{state}`"

  defp describe({dark, largest, tablet}) do
    theme = if dark, do: "dark", else: "light"
    scale = if largest, do: "200%", else: "100%"
    device = if tablet, do: "tablet", else: "phone"
    "#{theme} at #{scale} on the #{device}"
  end
end
