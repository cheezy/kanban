defmodule Kanban.CSV do
  @moduledoc """
  Spreadsheet-safe CSV encoding shared by every CSV export in the app
  (`Kanban.Archives`, `Kanban.AuditLog` and `Kanban.Imports.Report.Export`).

  Every cell is converted with `to_string/1`, neutralised against spreadsheet
  formula injection (OWASP "CSV injection", `neutralize_formula/1`), wherever in
  the cell a spreadsheet could start one, and then RFC-4180 quoted. Rows are
  joined with CRLF, as RFC 4180 specifies. Keeping the encoder in one place
  means a fix to the neutralisation reaches every export at once.

  A trigger after a comma inside a cell is left as it is: the cell is quoted, so
  only an import told to ignore quotes splits there, and a `'` after every such
  comma would spoil ordinary text ("a, -b").
  """

  # A cell beginning with one of these is evaluated as a formula by Excel,
  # LibreOffice and Google Sheets. The last four are the full-width forms of the
  # first four, which a spreadsheet set to Chinese, Japanese or Korean reads as
  # those.
  @formula_triggers [?=, ?+, ?-, ?@, ?\t, ?\r, ?\n, ?＝, ?＋, ?－, ?＠]

  # What a spreadsheet may split a line on besides the comma.
  @separators [";", "|", "\t", "\r", "\n"]

  # Blank and invisible characters: controls, spaces of every width, zero-width
  # and direction marks, the soft hyphen, the byte order mark, fillers, variation
  # selectors and tags.
  defguardp is_unseen(char)
            when char in 0x00..0x20 or char in 0x7F..0xA0 or char in 0x2000..0x200F or
                   char in 0x2028..0x202F or char in 0x205F..0x206F or char in 0xFFF9..0xFFFB or
                   char in 0x180B..0x180F or char in 0xFE00..0xFE0F or char in 0xE0000..0xE0FFF or
                   char in [0xAD, 0x34F, 0x61C, 0x115F, 0x1160, 0x1680, 0x17B4, 0x17B5] or
                   char in [0x2800, 0x3000, 0x3164, 0xFEFF, 0xFFA0]

  @doc """
  Encodes a list of rows (each a list of cells) into a CSV binary. Rows are
  separated by CRLF; there is no trailing line break.
  """
  @spec encode([[term()]]) :: binary()
  def encode(rows) when is_list(rows), do: Enum.map_join(rows, "\r\n", &encode_row/1)

  @doc """
  Encodes one row (a list of cells) into a CSV line without a line terminator.
  """
  @spec encode_row([term()]) :: binary()
  def encode_row(fields) when is_list(fields), do: Enum.map_join(fields, ",", &encode_field/1)

  @doc """
  Encodes one cell: `nil` becomes an empty cell, anything else goes through
  `to_string/1`, `neutralize_formula/1` and RFC-4180 quoting.
  """
  @spec encode_field(term()) :: binary()
  def encode_field(nil), do: ""

  def encode_field(value) do
    value
    |> to_string()
    |> neutralize_formula()
    |> rfc4180_quote()
  end

  @doc """
  OWASP CSV-injection guard: a cell beginning with a formula trigger
  (`=`, `+`, `-`, `@`, their full-width forms, tab, carriage return or line
  feed) is prefixed with a single quote so spreadsheet applications treat it as
  inert text. So is one with only blank or invisible characters before the
  trigger, since an import that trims its cells would bring the trigger to the
  front.

  A single quote also goes before a trigger that follows a semicolon, a
  vertical bar, a tab or a line break inside the cell. A spreadsheet that splits
  on one of those, as Excel does on semicolons in German, French, Spanish and
  Portuguese, would start a cell of its own there, whatever the quoting.
  """
  @spec neutralize_formula(binary()) :: binary()
  def neutralize_formula(field) when is_binary(field) do
    [first | rest] = Regex.split(~r/[;|\t\r\n]/, field, include_captures: true)
    lead = if formula?(field), do: "'", else: ""

    lead <> first <> Enum.map_join(rest, &neutralize_piece/1)
  end

  defp neutralize_piece(separator) when separator in @separators, do: separator

  # Without its quotes, which that spreadsheet reads as its own cell's.
  defp neutralize_piece(piece),
    do: if(piece |> String.replace("\"", "") |> formula?(), do: "'" <> piece, else: piece)

  # Matched by codepoint, not with a unicode regex, which raises on a cell that
  # is not valid UTF-8.
  defp formula?(<<first::utf8, _rest::binary>>) when first in @formula_triggers, do: true
  defp formula?(<<first::utf8, rest::binary>>) when is_unseen(first), do: formula?(rest)
  defp formula?(_text_empty_or_not_utf8), do: false

  # RFC-4180: quote fields containing a comma, double-quote, CR, or LF, and
  # escape embedded double-quotes by doubling them. A semicolon and a tab are
  # quoted too, for a spreadsheet that splits on those as well as on commas.
  defp rfc4180_quote(field) do
    if String.contains?(field, [",", "\"", "\n", "\r", ";", "\t"]) do
      ~s("#{String.replace(field, "\"", "\"\"")}")
    else
      field
    end
  end
end
