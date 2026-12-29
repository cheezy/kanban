defmodule Kanban.Tasks.AgentName do
  @moduledoc """
  Turns an agent name from a request into text that can be stored and shown.
  `sanitize/1` always gives a name, for `claimed_by_agent` on a claim and
  `completed_by_agent` on a completion
  (`KanbanWeb.API.AgentAttribution.work_agent/2`). `clean/1` keeps a missing
  name missing, for activity events, agent sessions and the task changesets.

  A name is never rejected. Invalid UTF-8 is removed, and so are control,
  format and line-breaking characters: Unicode categories Cc (NUL, tab,
  newline, escape, DEL), Cf (bidi overrides and isolates, zero-width
  characters), Zl (U+2028) and Zp (U+2029), and the letters and marks that
  render as nothing (the Hangul fillers, the variation selectors). Those can
  reorder or hide text shown next to the name, split a log line, or make one
  name look exactly like another. The rest is cut to its first 255 code
  points, the length of the column.
  A name with nothing but spaces left counts as no name.

  The name is display metadata only. No access decision reads it.
  """

  import Ecto.Changeset, only: [update_change: 3]

  @max_length 255
  @unknown "Unknown"

  # The last group renders as nothing without being in category Cf, as in
  # Kanban.ChangesetText.visible?/1.
  @removed ~r/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}\x{034F}\x{115F}\x{1160}\x{17B4}\x{17B5}\x{180B}-\x{180F}\x{3164}\x{FE00}-\x{FE0F}\x{FFA0}\x{E0100}-\x{E01EF}]/u

  @doc """
  The storable form of `name`, `"Unknown"` when there is none.

  ## Examples

      iex> sanitize("Claude\\u0000 Opus\\n")
      "Claude Opus"

      iex> sanitize(nil)
      "Unknown"

  """
  @spec sanitize(term()) :: String.t()
  def sanitize(name), do: clean(name) || @unknown

  @doc """
  The storable form of `name`, or `nil` when there is none.

  ## Examples

      iex> clean("Claude\\u200B")
      "Claude"

      iex> clean("\\u200B")
      nil

  """
  @spec clean(term()) :: String.t() | nil
  def clean(name) when is_binary(name) do
    name
    |> String.replace_invalid("")
    |> String.replace(@removed, "")
    |> String.codepoints()
    |> Enum.take(@max_length)
    |> Enum.join()
    |> nil_if_blank()
  end

  def clean(_name), do: nil

  @doc "Cleans the changes of the agent name `fields` in `changeset` with `clean/1`."
  @spec clean_changes(Ecto.Changeset.t(), [atom()]) :: Ecto.Changeset.t()
  def clean_changes(changeset, fields),
    do: Enum.reduce(fields, changeset, &update_change(&2, &1, fn name -> clean(name) end))

  defp nil_if_blank(name), do: if(String.trim(name) == "", do: nil, else: name)
end
