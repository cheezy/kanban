defmodule Kanban.Imports.Text.Adf.Table do
  @moduledoc false
  # Lays out a converted table as text (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  # Appendix B). It takes rows of already converted cells, each
  # `%{text: String.t(), colspan: pos_integer(), rowspan: pos_integer()}`, and
  # never sees the document itself.
  #
  # A merged cell's text is repeated in every column and row it spans. The
  # first row is the header. A table of at most ten columns is a Markdown
  # table; a wider one is one line per row with its cells separated by ` | `.
  #
  # Spans come from untrusted Jira data, and repeating merged cells can make
  # the text far larger than the document. Before laying the grid out, the
  # largest text it could produce is estimated; over `@max_expanded_bytes` the
  # table is written one line per row with each cell once, which keeps every
  # cell's text at the size it arrived.

  @max_markdown_columns 10
  @max_expanded_bytes 1_000_000

  @type cell :: %{text: String.t(), colspan: pos_integer(), rowspan: pos_integer()}

  @doc "Renders rows of cells, or `nil` for a table with no cells."
  @spec render([[cell()]]) :: String.t() | nil
  def render(rows) do
    if expanded_bytes(rows) > @max_expanded_bytes, do: flat(rows), else: laid_out(rows)
  end

  @doc false
  @spec max_expanded_bytes() :: pos_integer()
  def max_expanded_bytes, do: @max_expanded_bytes

  # An upper bound on the grid's text: every cell repeated over its spans,
  # plus a separator for every slot of a grid as wide as it could get. A row
  # holds its own cells plus the cells spanning into it from above, so no row
  # is wider than the widest row's spans plus every rowspanning cell's.
  defp expanded_bytes(rows) do
    cells = List.flatten(rows)
    repeated_text(cells) + 3 * length(rows) * width_bound(rows, cells)
  end

  defp repeated_text(cells) do
    Enum.reduce(cells, 0, fn cell, sum ->
      sum + byte_size(cell.text) * cell.colspan * cell.rowspan
    end)
  end

  defp width_bound(rows, cells) do
    widest = rows |> Enum.map(&row_span/1) |> Enum.max(fn -> 0 end)
    widest + (cells |> Enum.filter(&(&1.rowspan > 1)) |> row_span())
  end

  defp row_span(cells), do: Enum.reduce(cells, 0, &(&1.colspan + &2))

  defp flat(rows) do
    rows
    |> Enum.map(fn cells -> Enum.map_join(cells, " | ", & &1.text) end)
    |> Enum.reject(&(&1 == ""))
    |> nil_if_empty()
  end

  defp nil_if_empty([]), do: nil
  defp nil_if_empty(lines), do: Enum.join(lines, "\n")

  defp laid_out(rows) do
    grid = grid(rows)
    width = grid |> Enum.map(&length/1) |> Enum.max(fn -> 0 end)

    if width == 0 do
      nil
    else
      grid
      |> Enum.reject(&(&1 == []))
      |> Enum.map(&pad(&1, width))
      |> layout(width)
    end
  end

  defp layout(rows, width) when width > @max_markdown_columns do
    Enum.map_join(rows, "\n", &Enum.join(&1, " | "))
  end

  defp layout([header | body], width) do
    separator = List.duplicate("---", width)
    Enum.map_join([header, separator | body], "\n", &markdown_row/1)
  end

  defp markdown_row(cells), do: "| " <> Enum.join(cells, " | ") <> " |"

  defp pad(row, width), do: row ++ List.duplicate("", width - length(row))

  defp grid(rows) do
    {grid, _pending} =
      rows
      |> Enum.with_index()
      |> Enum.map_reduce(%{}, fn {cells, index}, pending -> place_row(cells, index, pending) end)

    grid
  end

  # `pending` maps a row index to the cells rows above have spanned into it,
  # `%{column => text}`. A row starts with its own entry, and each of its cells
  # takes the first column left free.
  defp place_row(cells, index, pending) do
    {row, pending} = Map.pop(pending, index, %{})
    {row, pending, _next} = Enum.reduce(cells, {row, pending, 0}, &place_cell(&1, index, &2))
    {to_list(row), pending}
  end

  defp place_cell(%{text: text, colspan: colspan, rowspan: rowspan}, index, {row, pending, from}) do
    column = free_column(row, from)
    columns = column..(column + colspan - 1)//1
    rows_below = (index + 1)..(index + rowspan - 1)//1
    {fill(row, columns, text), spread(pending, rows_below, columns, text), column + colspan}
  end

  defp fill(row, columns, text), do: Enum.reduce(columns, row, &Map.put(&2, &1, text))

  defp spread(pending, rows_below, columns, text) do
    Enum.reduce(rows_below, pending, fn below, pending ->
      Map.update(pending, below, fill(%{}, columns, text), &fill(&1, columns, text))
    end)
  end

  defp free_column(row, column) do
    if Map.has_key?(row, column), do: free_column(row, column + 1), else: column
  end

  defp to_list(row) when map_size(row) == 0, do: []

  defp to_list(row) do
    last = row |> Map.keys() |> Enum.max()
    Enum.map(0..last, &Map.get(row, &1, ""))
  end
end
