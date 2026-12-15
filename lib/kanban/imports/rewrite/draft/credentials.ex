defmodule Kanban.Imports.Rewrite.Draft.Credentials do
  @moduledoc """
  Scans a whole rewrite draft for credential-shaped text on receipt
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.8 and 20), for
  `Kanban.Imports.Rewrite.Draft`, with the patterns of
  `Kanban.Tasks.CredentialShapes`.

  Every string in the draft is checked on its own, map keys included, at any
  depth: the walk keeps its own stack rather than recursing, so it has no
  depth limit a deeply nested value could hide behind. That covers the tasks,
  the goal fields a split epic ignores, the coverage map's reasons and the
  reviewer's findings alike.

  An error names where the value is, never the value. A path segment is a
  map key only when it is a plain lowercase name that is not itself
  credential-shaped; any other key is written `[key]`.
  """

  alias Kanban.Tasks.CredentialShapes

  @message "looks like a credential; remove it and submit the draft again"
  @task_path ~r/^goals\[0\]\.tasks\[(\d+)\]/

  @doc """
  One error per credential-shaped string or key in `params`, by path.

      iex> Kanban.Imports.Rewrite.Draft.Credentials.errors(%{"title" => "Plain text"})
      []
  """
  @spec errors(term()) :: [map()]
  def errors(params) do
    [{params, ""}]
    |> walk([])
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.map(&%{index: task_index(&1), field: &1, message: @message})
  end

  defp walk([], found), do: found

  defp walk([{value, path} | rest], found) when is_binary(value) do
    if CredentialShapes.match?(value), do: walk(rest, [path | found]), else: walk(rest, found)
  end

  defp walk([{map, path} | rest], found) when is_map(map) and not is_struct(map) do
    {children, found} =
      Enum.reduce(map, {rest, found}, fn {key, value}, {stack, found} ->
        child = child_path(path, key)
        found = if CredentialShapes.match?(key), do: [child | found], else: found
        {[{value, child} | stack], found}
      end)

    walk(children, found)
  end

  defp walk([{list, path} | rest], found) when is_list(list) do
    children =
      list
      |> Enum.with_index()
      |> Enum.reduce(rest, fn {value, position}, stack ->
        [{value, "#{path}[#{position}]"} | stack]
      end)

    walk(children, found)
  end

  defp walk([_value | rest], found), do: walk(rest, found)

  defp child_path(path, key), do: join(path, segment(key))

  defp segment(key) when is_binary(key) do
    if Regex.match?(~r/^[a-z_][a-z0-9_]{0,63}$/, key) and not CredentialShapes.match?(key),
      do: key,
      else: "[key]"
  end

  defp segment(_key), do: "[key]"

  defp join("", segment), do: segment
  defp join(path, "[key]"), do: path <> ".[key]"
  defp join(path, segment), do: path <> "." <> segment

  defp task_index(path) do
    case Regex.run(@task_path, path) do
      [_match, index] -> String.to_integer(index)
      nil -> nil
    end
  end
end
