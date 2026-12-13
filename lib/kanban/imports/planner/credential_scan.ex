defmodule Kanban.Imports.Planner.CredentialScan do
  @moduledoc """
  Finds credential-shaped text in an imported item, for the preview's
  warnings (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 20).

  `scan/1` checks the item's title, its description, the text of each
  comment that is not restricted, and every text value of its custom
  fields against `Kanban.Tasks.CredentialShapes`. A warning names the issue
  and the field only. The matched value is never kept, returned or logged,
  so a warning can be shown and stored without carrying the secret.
  """

  alias Kanban.Imports.Item
  alias Kanban.Tasks.CredentialShapes

  # How deep a custom field's JSON value is walked for text.
  @max_depth 8

  @typedoc """
  One warning: the issue's key and the field that holds credential-shaped
  text. `name` is the custom field's name (or id) for `:custom`, else nil.
  """
  @type warning :: %{
          key: String.t(),
          field: :title | :description | :comments | :custom,
          name: String.t() | nil
        }

  @doc """
  The credential warnings of `item`, at most one per field, in the order
  title, description, comments, then custom fields by id.
  """
  @spec scan(Item.t()) :: [warning()]
  def scan(%Item{} = item), do: builtin_warnings(item) ++ custom_warnings(item)

  defp builtin_warnings(%Item{external_key: key} = item) do
    [
      {:title, credential?(item.title)},
      {:description, credential?(item.body)},
      {:comments, Enum.any?(item.comments, &comment_match?/1)}
    ]
    |> Enum.filter(fn {_field, found?} -> found? end)
    |> Enum.map(fn {field, _found?} -> %{key: key, field: field, name: nil} end)
  end

  defp custom_warnings(%Item{external_key: key, fields: fields}) do
    fields
    |> Enum.sort_by(fn {id, _field} -> id end)
    |> Enum.filter(fn {_id, field} -> value_match?(field.value, @max_depth) end)
    |> Enum.map(fn {id, field} -> %{key: key, field: :custom, name: field.name || id} end)
  end

  defp credential?(text), do: CredentialShapes.match?(text)

  # A restricted comment never keeps its text (section 20), so there is
  # nothing to check; its body is nil anyway.
  defp comment_match?(%{restricted?: true}), do: false
  defp comment_match?(%{body: body}), do: credential?(body)

  defp value_match?(_value, 0), do: false
  defp value_match?(value, _depth) when is_binary(value), do: credential?(value)

  defp value_match?(values, depth) when is_list(values),
    do: Enum.any?(values, &value_match?(&1, depth - 1))

  defp value_match?(map, depth) when is_map(map) and not is_struct(map),
    do: Enum.any?(map, fn {_key, value} -> value_match?(value, depth - 1) end)

  defp value_match?(_value, _depth), do: false
end
