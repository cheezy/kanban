defmodule Kanban.Imports.Planner.CredentialScan do
  @moduledoc """
  Finds credential-shaped text in an imported item, for the preview's
  warnings (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 20).

  `scan/2` checks the item's title, its description, the text of each
  comment that is not restricted, the labels its task gets, and every text
  value of its custom fields against `Kanban.Tasks.CredentialShapes`. A
  warning names the issue and the field only. The matched value is never
  kept, returned or logged, so a warning can be shown and stored without
  carrying the secret.

  Import shortens a long title and a long label, which can cut a credential in
  two and leave a part that no longer has its shape. `secret_title?/2` and
  `secret_label?/2` therefore check Jira's whole text too. The preview's sample
  cards (`Kanban.Imports.Planner.Samples`) hide what they find.
  """

  alias Kanban.Imports.Item
  alias Kanban.Imports.Mapping
  alias Kanban.Tasks.CredentialShapes

  # How deep a custom field's JSON value is walked for text.
  @max_depth 8

  @typedoc """
  One warning: the issue's key and the field that holds credential-shaped
  text. `name` is the custom field's name (or id) for `:custom`, else nil.
  """
  @type warning :: %{
          key: String.t(),
          field: :title | :description | :comments | :labels | :custom,
          name: String.t() | nil
        }

  # How much of a Jira name's start tells that a label was made from it. A
  # rule label (`initiative: <key> <name>`) can have little room for more.
  @label_start 8

  @doc """
  The credential warnings of `item`, whose task gets the labels named
  `label_names`: at most one per field, in the order title, description,
  comments, labels, then custom fields by id.
  """
  @spec scan(Item.t(), [String.t()]) :: [warning()]
  def scan(%Item{} = item, label_names \\ []) when is_list(label_names),
    do: builtin_warnings(item, label_names) ++ custom_warnings(item)

  @doc """
  True when `title`, the title `item`'s task gets, looks like it holds a
  credential, or was cut from a Jira title that does.
  """
  @spec secret_title?(Item.t(), String.t() | nil) :: boolean()
  def secret_title?(%Item{} = item, title), do: credential?(title) or credential?(item.title)

  @doc """
  True when `name`, a label `item`'s task gets, looks like it holds a
  credential, or was cut from a Jira name that does: of a label, component,
  version, sprint, status or initiative.
  """
  @spec secret_label?(Item.t(), String.t()) :: boolean()
  def secret_label?(%Item{} = item, name) when is_binary(name),
    do: credential?(name) or item |> label_sources() |> Enum.any?(&made_from?(name, &1))

  # Compared as the mapping compares labels: a label takes the first spelling in
  # the run, which can be another issue's, in another case.
  defp made_from?(name, source) do
    credential?(source) and
      name |> Mapping.label_key() |> String.contains?(start_key(source))
  end

  defp start_key(source),
    do: source |> String.trim() |> String.slice(0, @label_start) |> Mapping.label_key()

  # The Jira names a label can be made of (`Kanban.Imports.Mapping.Defaults`).
  defp label_sources(%Item{} = item) do
    [item.labels, item.components, item.fix_versions, item.status, item.sprint, item.initiative]
    |> Enum.flat_map(&List.wrap/1)
    |> Enum.map(&source_name/1)
    |> Enum.filter(&is_binary/1)
  end

  defp source_name(%{name: name}), do: name
  defp source_name(%{title: title}), do: title
  defp source_name(label), do: label

  # Every name at once first: an issue can have a hundred labels, and hardly
  # any holds a credential.
  defp labels_match?(_item, []), do: false

  defp labels_match?(item, names) do
    credential?(Enum.join(names ++ label_sources(item), "\n")) and
      Enum.any?(names, &secret_label?(item, &1))
  end

  defp builtin_warnings(%Item{external_key: key} = item, label_names) do
    [
      {:title, credential?(item.title)},
      {:description, credential?(item.body)},
      {:comments, Enum.any?(item.comments, &comment_match?/1)},
      {:labels, labels_match?(item, label_names)}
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
