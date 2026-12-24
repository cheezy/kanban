defmodule Kanban.Imports.Sources.JiraCloud.JqlCheck do
  @moduledoc """
  Asks Jira whether typed JQL is a query it can read
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 6.1), for
  `Kanban.Imports.Scoping`.

  `POST /rest/api/3/jql/parse` answers `200` whatever it was sent, with the
  errors of each query, so Jira's own words can be shown under the box. Jira
  reads the text as it will be wrapped (`Kanban.Imports.Jql.prepare/1`), but
  on its own, without the parentheses: text that is only a query once they
  are around it, such as `project = A) OR (project = B`, is refused here. The
  text as typed goes with it when the two differ, so a mistake in an
  `ORDER BY` that will not be used is still told.

  Jira ignores `Accept-Language` unless `X-Force-Accept-Language` is sent
  too, so both name the importer's locale. A language Jira does not have
  comes back in the site's own.

  A message is Jira's text and may repeat the query. It is shown to the
  person who typed it, as plain text, and is never logged or stored. A long
  one is cut in the middle, since Jira quotes what it refuses first and says
  why last; "…" stands for what is left out, whole messages included.
  """

  alias Kanban.Imports.Connection
  alias Kanban.Imports.Jql
  alias Kanban.Imports.Sources.JiraCloud.Client

  @path "/rest/api/3/jql/parse"

  @max_messages 5
  @max_message_length 500

  @locale ~r/\A[a-z]{2,3}(?:[_-][A-Za-z0-9]{2,8})*\z/

  @typedoc """
  Why typed JQL cannot be used: `Kanban.Imports.Jql.prepare/1` refused it, or
  Jira did, with its messages (none when it did not say why).
  """
  @type refusal :: {:jql, Jql.reason() | {:refused, [String.t()]}}

  @doc """
  Whether Jira can read `typed` as the condition of a query, with its messages
  in the language of `locale` (a Stride locale such as `"de"`).

  Returns `{:ok, warnings}`; a warning, such as a project the site does not
  have, does not mean Jira would run the query. Returns `{:error, {:jql,
  reason}}` for text that cannot be used (nothing is sent when Stride can tell)
  and `{:error, reason}` for a `Client` error.
  """
  @spec check(Connection.t(), term(), String.t()) ::
          {:ok, [String.t()]} | {:error, refusal() | Client.error()}
  def check(%Connection{} = conn, typed, locale) do
    case Jql.prepare(typed) do
      {:ok, condition} -> parse(conn, Enum.uniq([condition, String.trim(typed)]), locale)
      {:error, reason} -> {:error, {:jql, reason}}
    end
  end

  defp parse(conn, queries, locale) do
    opts = [params: [validation: "strict"], headers: language(locale)]

    case Client.post(conn, @path, %{"queries" => queries}, opts) do
      {:ok, %{"queries" => parsed}} when length(parsed) == length(queries) -> read(parsed)
      {:ok, _other} -> {:error, :invalid_response}
      {:error, {:http_status, 400}} -> refused([])
      {:error, _reason} = error -> error
    end
  end

  defp read(parsed) do
    cond do
      not Enum.all?(parsed, &is_map/1) -> {:error, :invalid_response}
      Enum.any?(parsed, &errors?/1) -> parsed |> messages("errors") |> refused()
      true -> read_condition(parsed)
    end
  end

  # The first is the condition; it must be one, and nothing more.
  defp read_condition([condition | _typed] = parsed) do
    if condition?(condition["structure"]),
      do: {:ok, messages(parsed, "warnings")},
      else: refused([])
  end

  defp errors?(%{"errors" => errors}) when errors not in [nil, []], do: true
  defp errors?(_parsed), do: false

  defp condition?(%{"where" => where} = structure) when is_map(where),
    do: is_nil(structure["orderBy"])

  defp condition?(_structure), do: false

  defp refused(messages), do: {:error, {:jql, {:refused, messages}}}

  defp messages(parsed, key) do
    parsed
    |> Enum.flat_map(&List.wrap(&1[key]))
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&shown/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> at_most()
  end

  defp at_most(messages) do
    case Enum.split(messages, @max_messages) do
      {shown, []} -> shown
      {shown, _more} -> shown ++ ["…"]
    end
  end

  defp shown(message) do
    message
    |> String.replace(~r/[\p{Cc}\p{Cf}\s]+/u, " ")
    |> String.trim()
    |> shortened()
  end

  defp shortened(message) do
    half = div(@max_message_length, 2)

    if String.length(message) > @max_message_length,
      do: String.slice(message, 0, half) <> " … " <> String.slice(message, -half, half),
      else: message
  end

  defp language(locale) do
    if Regex.match?(@locale, locale),
      do: [{"accept-language", accept_language(locale)}, {"x-force-accept-language", "true"}],
      else: []
  end

  # Stride's Portuguese is Brazil's and its Chinese is simplified; Jira names
  # both by country.
  defp accept_language("pt"), do: "pt-BR, pt;q=0.9"
  defp accept_language("zh"), do: "zh-CN, zh;q=0.9"
  defp accept_language(locale), do: String.replace(locale, "_", "-")
end
