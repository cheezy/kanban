defmodule Kanban.Tasks.AgentName do
  @moduledoc """
  Turns an agent name from a request into text a task can store and show:
  `claimed_by_agent` on a claim and `completed_by_agent` on a completion
  (`KanbanWeb.API.AgentAttribution.work_agent/2`).

  A name is never rejected. Invalid UTF-8 is removed, and so are control,
  format and line-breaking characters: Unicode categories Cc (NUL, tab,
  newline, escape, DEL), Cf (bidi overrides and isolates, zero-width
  characters), Zl (U+2028) and Zp (U+2029). Those can reorder or hide text
  shown next to the name, or split a log line. The rest is cut to its first
  255 code points, the length of the column.
  A name with nothing left, or no name at all, is `"Unknown"`.

  The name is display metadata only. No access decision reads it.
  """

  @max_length 255
  @unknown "Unknown"

  @doc """
  The storable form of `name`.

  ## Examples

      iex> sanitize("Claude\\u0000 Opus\\n")
      "Claude Opus"

      iex> sanitize(nil)
      "Unknown"

  """
  @spec sanitize(term()) :: String.t()
  def sanitize(name) when is_binary(name) do
    name
    |> String.replace_invalid("")
    |> String.replace(~r/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/u, "")
    |> String.codepoints()
    |> Enum.take(@max_length)
    |> Enum.join()
    |> unknown_if_empty()
  end

  def sanitize(_name), do: @unknown

  defp unknown_if_empty(""), do: @unknown
  defp unknown_if_empty(name), do: name
end
