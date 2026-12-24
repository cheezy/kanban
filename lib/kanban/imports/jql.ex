defmodule Kanban.Imports.Jql do
  @moduledoc """
  JQL an importer typed, made ready to be one condition of a run's query
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 6.1).

  `Kanban.Imports.Scope.to_jql/1` puts the typed text in parentheses and adds
  the run's own rules after it. Two things could undo that: an `ORDER BY`,
  which Jira refuses inside parentheses, and a parenthesis or quote that
  closes the wrapping early, as in `project = A) OR (project = B`.
  `prepare/1` takes the `ORDER BY` off, since a fetch has its own order, and
  `closed?/1` finds the second.

  Neither reads JQL's grammar. Whether the text is a query is Jira's to say
  (`Kanban.Imports.Sources.JiraCloud.JqlCheck`), and Jira is asked about the
  text on its own, where it refuses `project = A) OR (project = B` as well.
  `closed?/1` is the check that needs no request, made again each time a
  stored scope becomes a query.
  """

  # Longer than a query anybody types, and short enough for a request.
  @max_length 10_000

  # Quoted text, a parenthesis, white space, or a run of anything else. A
  # backslash keeps the character after it from ending or starting anything.
  # The last branch takes a quote that is never closed, or a last backslash.
  @token ~r/"(?:[^"\\]++|\\.)*+"|'(?:[^'\\]++|\\.)*+'|[()]|\s++|(?:[^\s"'()\\]++|\\.)++|./su

  @typedoc """
  Why typed text cannot be a condition: there is none, there is only an
  `ORDER BY`, it is longer than `max_length/0`, or it holds bytes that are
  not text.
  """
  @type reason :: :blank | :only_order | :too_long | :unreadable

  @doc "The most characters a typed query may have, counted as code points."
  @spec max_length() :: pos_integer()
  def max_length, do: @max_length

  @doc """
  The condition in `typed`: trimmed, and without an `ORDER BY` that is
  outside quotes and parentheses, or anything after it. A line break or a tab
  is kept, any other control character is `:unreadable`. Preparing a prepared
  text gives the same text.
  """
  @spec prepare(term()) :: {:ok, String.t()} | {:error, reason()}
  def prepare(typed) when is_binary(typed) do
    cond do
      not text?(typed) -> {:error, :unreadable}
      too_long?(typed) -> {:error, :too_long}
      String.trim(typed) == "" -> {:error, :blank}
      true -> typed |> without_order_by() |> String.trim() |> present()
    end
  end

  def prepare(_not_text), do: {:error, :blank}

  @doc """
  Whether every quote and parenthesis `text` opens is closed in it, and none
  closes one it did not open. Only such a text stays inside parentheses put
  around it.
  """
  @spec closed?(String.t()) :: boolean()
  def closed?(text) when is_binary(text) do
    text
    |> tokens()
    |> Enum.reduce_while(0, fn token, depth ->
      case depth(token, depth) do
        depth when is_integer(depth) and depth >= 0 -> {:cont, depth}
        _escaped -> {:halt, :open}
      end
    end)
    |> Kernel.==(0)
  end

  defp present(""), do: {:error, :only_order}
  defp present(text), do: {:ok, text}

  defp text?(typed), do: String.valid?(typed) and not (typed =~ ~r/[^\P{Cc}\t\n\r]/u)

  # Not String.length/1: one grapheme can hold any number of code points.
  defp too_long?(typed), do: length(String.codepoints(typed)) > @max_length

  defp tokens(text), do: @token |> Regex.scan(text) |> List.flatten()

  # The depth of parentheses after `token`, nil for a quote or a backslash
  # with nothing after it to close or escape.
  defp depth("(", depth), do: depth + 1
  defp depth(")", depth), do: depth - 1
  defp depth(lone, _depth) when lone in [~s("), "'", "\\"], do: nil
  defp depth(_token, depth), do: depth

  defp without_order_by(typed), do: typed |> tokens() |> take_condition(0, [])

  defp take_condition([], _depth, taken), do: taken |> Enum.reverse() |> IO.iodata_to_binary()

  # Past a quote that is never closed nothing is known to be outside quotes, so
  # the rest is kept as it is, for Jira to refuse.
  defp take_condition(tokens, nil, taken),
    do: take_condition([], 0, Enum.reverse(tokens, taken))

  defp take_condition([token | rest] = tokens, depth, taken) do
    if depth == 0 and order_by?(tokens),
      do: take_condition([], depth, taken),
      else: take_condition(rest, depth(token, depth), [token | taken])
  end

  defp order_by?([order, space, by | _rest]) do
    String.downcase(order) == "order" and String.trim(space) == "" and
      String.downcase(by) == "by"
  end

  defp order_by?(_tokens), do: false
end
