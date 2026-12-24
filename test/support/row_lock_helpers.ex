defmodule Kanban.RowLockHelpers do
  @moduledoc """
  Reads which rows a function locks, and in which order, from the queries it
  sends. Works under the sandbox.
  """

  import Kanban.TelemetryHelpers

  @doc """
  Runs `fun` and returns `{result, locks}`, where `locks` holds the table, the
  strength and the returned ids of each `FOR UPDATE` and `FOR KEY SHARE` query
  it sent, in order.
  """
  def row_locks(fun) do
    attach_telemetry([:kanban, :repo, :query])
    result = fun.()
    {result, collect([])}
  end

  defp collect(found) do
    receive do
      {:telemetry_event, [:kanban, :repo, :query], _measurements, %{query: query} = metadata} ->
        case Regex.run(~r/FOR (?:KEY SHARE|UPDATE)$/, query) do
          [strength] -> collect([{metadata.source, strength, ids(metadata.result)} | found])
          nil -> collect(found)
        end
    after
      0 -> Enum.reverse(found)
    end
  end

  # The id is the first column of a query that returns whole rows.
  defp ids({:ok, %{rows: rows}}), do: Enum.map(rows, &hd/1)
end
