defmodule KanbanWeb.API.NextTaskExclude do
  @moduledoc """
  The `exclude` query parameter of `GET /api/tasks/next` (W3322).

  An agent that holds a task it cannot finish yet (waiting on an outside
  merge, failed, blocked in review) names it in `exclude` so `/next`, and its
  `wait=N` long poll, offer the task after it instead of the same one again.

  `exclude` only changes what `/next` offers. It is not a lock: an excluded
  task stays claimable by anyone, and the claim endpoint never reads it.

  `parse/1` runs once per request, before any query and before a long poll
  takes a waiting slot, so a bad value is a 422 at once. The parsed list is a
  plain list of identifiers that `Kanban.Tasks.AgentQueries.get_next_task/4`
  binds as a query parameter, never interpolated into SQL. The query is
  already scoped to the token's board, so an identifier only ever skips a
  task on that board: an unknown one changes nothing, and a task on another
  board is never affected or revealed.

  Over HTTP, Plug's query parser refuses invalid UTF-8 with a 400 before
  this module runs; the encoding and NUL checks in `parse/1` keep the
  function safe for any other caller.
  """

  @max_identifiers 50
  @identifier ~r/\A[A-Za-z]{1,10}[0-9]{1,10}\z/

  @doc "The most distinct identifiers one `exclude` may name."
  @spec max_identifiers() :: pos_integer()
  def max_identifiers, do: @max_identifiers

  @doc """
  Parses the `exclude` query parameter.

  `nil` (absent) is `{:ok, []}`. A string is split on commas; each entry is
  trimmed, empty entries are dropped (so `""`, `" "` and a trailing comma are
  fine), and every remaining entry must be 1 to 10 letters followed by 1 to
  10 digits, such as `W19`. Entries are upcased and de-duplicated, and at most
  `max_identifiers/0` may remain. Anything else — a malformed entry, invalid
  UTF-8, a NUL byte, too many identifiers, or a list or map from
  `exclude[]=...` — is `{:error, :invalid_exclude}`.
  """
  @spec parse(term()) :: {:ok, [String.t()]} | {:error, :invalid_exclude}
  def parse(nil), do: {:ok, []}

  def parse(raw) when is_binary(raw) do
    with :ok <- check_encoding(raw),
         {:ok, entries} <- split_entries(raw) do
      check_count(entries)
    end
  end

  def parse(_raw), do: {:error, :invalid_exclude}

  @doc """
  Parses `exclude` from a request: `value` is `params["exclude"]` and
  `query_string` the raw query. Plug keeps only the last of repeated keys,
  so `exclude=W1&exclude=W2` would silently drop `W1`; a query naming
  `exclude` (or `exclude[...]`) more than once is
  `{:error, :invalid_exclude}` instead. Otherwise the same as `parse/1`.
  """
  @spec parse_request(String.t(), term()) :: {:ok, [String.t()]} | {:error, :invalid_exclude}
  def parse_request(query_string, value) when is_binary(query_string) do
    if repeated_key?(query_string), do: {:error, :invalid_exclude}, else: parse(value)
  end

  defp repeated_key?(query_string) do
    query_string |> URI.query_decoder() |> Enum.count(&exclude_key?/1) > 1
  end

  defp exclude_key?({"exclude", _value}), do: true
  defp exclude_key?({"exclude[" <> _rest, _value}), do: true
  defp exclude_key?(_pair), do: false

  # Postgres rejects invalid UTF-8 and NUL bytes in a text parameter.
  defp check_encoding(raw) do
    if String.valid?(raw) and not String.contains?(raw, <<0>>),
      do: :ok,
      else: {:error, :invalid_exclude}
  end

  # The pattern is checked before upcasing, so every entry is ASCII and
  # String.upcase/1 cannot change its length.
  defp split_entries(raw) do
    entries = raw |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))

    if Enum.all?(entries, &Regex.match?(@identifier, &1)),
      do: {:ok, entries |> Enum.map(&String.upcase/1) |> Enum.uniq()},
      else: {:error, :invalid_exclude}
  end

  defp check_count(identifiers) when length(identifiers) <= @max_identifiers,
    do: {:ok, identifiers}

  defp check_count(_identifiers), do: {:error, :invalid_exclude}
end
