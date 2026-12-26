defmodule Kanban.Imports.Mapping.Validation do
  @moduledoc """
  Whether a change made on the Mapping page may be stored
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 10.3, 10.6 and 11.4).
  Pure.

  `check/3` takes the change, the run's mapping as it is now
  (`Kanban.Imports.Mapping.Overlay.build/2`) and the `type_rules/1` of its
  issues, and answers `:ok` or every reason to refuse it. Each reason names the
  value it is about, so the page can say why. The rules are:

    * a status goes to Backlog, Doing, Review or Done, never to Ready, where an
      agent could claim the work before anyone looked at it;
    * the two levels hold: an epic type is always a goal, and only a type none
      of whose issues has a parent can become one;
    * a priority and a type are ones Stride has;
    * a label's name is one Stride can store, and no other label's. A status
      that moves to another column adds or removes its `jira-status:` label, so
      `check_labels/2` compares the labels before and after: a merge is not
      undone, and no two labels end with one name, without anyone asking.

  Every key and name comes from the browser or from Jira. They are compared as
  strings and never become atoms.
  """

  alias Kanban.ChangesetText
  alias Kanban.Imports.Item
  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Hierarchy
  alias Kanban.Labels.Label

  @label_colors Enum.map(Label.colors(), &Atom.to_string/1)

  @typedoc """
  A change to one of the mapping's tables. A key that is not sent keeps its
  value. Labels change one at a time.
  """
  @type change ::
          {:statuses, %{String.t() => String.t()}}
          | {:types, %{String.t() => String.t()}, boolean()}
          | {:priorities, %{String.t() => String.t()}}
          | {:label, String.t(), %{name: String.t(), color: String.t()}}
          | {:merge_label, String.t(), String.t()}
          | {:separate_label, String.t()}

  @typedoc """
  What an issue type can become: only a goal (an epic type), or anything but a
  goal, because its issues are sub-tasks or some have a parent, or any type.
  """
  @type type_rule :: :goal_only | :sub_task | :has_parent | :any

  @typedoc "Why a change is refused, with the name of the value it is about."
  @type reason ::
          {:ready_column, String.t()}
          | {:unknown_column, String.t()}
          | {:goal_not_allowed, String.t(), :sub_task | :has_parent}
          | {:epic_not_goal, String.t()}
          | {:unknown_type, String.t()}
          | {:unknown_priority, String.t()}
          | {:label_blank, String.t()}
          | {:label_too_long, String.t()}
          | {:label_unstorable, String.t()}
          | {:label_color, String.t()}
          | {:label_merged, String.t()}
          | {:label_taken, String.t(), String.t(), String.t()}
          | {:label_loop, String.t(), String.t()}
          | {:label_target_gone, String.t(), String.t()}
          | {:label_clash, String.t()}
          | :unknown_value

  @doc """
  What each issue type of `items` can become. `items` are the run's items as
  they were fetched, before `Kanban.Imports.Mapping.Promotion`.
  """
  @spec type_rules([Item.t()]) :: %{String.t() => type_rule()}
  def type_rules(items) when is_list(items) do
    items
    |> Enum.filter(&typed?/1)
    |> Enum.group_by(& &1.source_type)
    |> Map.new(fn {type, items} -> {type, type_rule(items)} end)
  end

  defp typed?(item), do: is_binary(item.source_type) and item.kind != :initiative

  defp type_rule(items) do
    cond do
      Enum.any?(items, &(&1.kind == :epic)) -> :goal_only
      Enum.any?(items, &(&1.kind == :subtask)) -> :sub_task
      Enum.all?(items, &Hierarchy.can_be_goal?/1) -> :any
      true -> :has_parent
    end
  end

  @doc "The Stride types a Jira type with `rule` can become."
  @spec allowed_types(type_rule()) :: [String.t()]
  def allowed_types(:goal_only), do: ["goal"]
  def allowed_types(:any), do: Mapping.types()
  def allowed_types(_no_goal), do: Mapping.types() -- ["goal"]

  @doc "The label colours a change may name, as strings."
  @spec label_colors() :: [String.t()]
  def label_colors, do: @label_colors

  @doc """
  Checks `change` against `mapping`, the run's mapping now, and the
  `type_rules/1` of its issues: `:ok`, or `{:error, reasons}` with every reason
  a table change is refused, in the order of the values' names.
  """
  @spec check(change(), Mapping.t(), %{String.t() => type_rule()}) ::
          :ok | {:error, [reason()]}
  def check({:statuses, columns}, %Mapping{statuses: statuses}, _rules) do
    check_table(columns, statuses, fn key, column ->
      check_column(column, statuses[key]["name"] || key)
    end)
  end

  def check({:types, types, stories?}, %Mapping{types: known}, rules) when is_boolean(stories?),
    do: check_table(types, known, &check_type(&2, &1, Map.get(rules, &1, :any)))

  def check({:priorities, priorities}, %Mapping{priorities: known}, _rules) do
    check_table(priorities, known, fn name, priority ->
      if priority in Mapping.priorities(), do: [], else: [{:unknown_priority, name}]
    end)
  end

  def check(change, %Mapping{labels: labels}, _rules) when is_tuple(change) do
    case check_label(change, labels) do
      [] -> :ok
      reasons -> {:error, reasons}
    end
  end

  defp check_table(changes, known, check) do
    changes
    |> Enum.sort()
    |> Enum.flat_map(fn {key, value} ->
      if is_map_key(known, key), do: check.(key, value), else: [:unknown_value]
    end)
    |> Enum.uniq()
    |> case do
      [] -> :ok
      reasons -> {:error, reasons}
    end
  end

  defp check_column(column, name) do
    cond do
      column in Mapping.columns() -> []
      ready?(column) -> [{:ready_column, name}]
      true -> [{:unknown_column, name}]
    end
  end

  defp ready?(column),
    do: is_binary(column) and String.valid?(column) and same?(column, "ready")

  defp same?(text, expected), do: text |> String.trim() |> String.downcase() == expected

  defp check_type(type, name, rule) do
    cond do
      type not in Mapping.types() -> [{:unknown_type, name}]
      type in allowed_types(rule) -> []
      rule == :goal_only -> [{:epic_not_goal, name}]
      true -> [{:goal_not_allowed, name, rule}]
    end
  end

  # -- labels ------------------------------------------------------------------

  defp check_label({:label, key, %{name: new_name, color: color}}, labels) do
    case labels do
      %{^key => %{"into" => _root, "jira_name" => name}} ->
        [{:label_merged, name}]

      %{^key => %{"name" => name}} ->
        check_name(new_name, name, key, labels) ++ check_color(color, name)

      _unknown ->
        [:unknown_value]
    end
  end

  defp check_label({:merge_label, key, into}, labels) do
    case {labels[key], labels[into]} do
      {%{} = label, %{} = other} ->
        if root(into, labels) == key,
          do: [{:label_loop, own_name(label), own_name(other)}],
          else: []

      _unknown ->
        [:unknown_value]
    end
  end

  # A label that is on its own again has its Jira name, whose merge key is `key`.
  defp check_label({:separate_label, key}, labels) do
    case labels do
      %{^key => %{"into" => _root, "jira_name" => name}} -> taken(key, key, name, labels)
      %{^key => _kept} -> []
      _unknown -> [:unknown_value]
    end
  end

  @doc """
  Checks what a change of the statuses' columns does to the labels: `before`
  and `mapping` are the run's mapping without and with it
  (`Kanban.Imports.Mapping.Overlay.build/2`). `:ok`, or `{:error, reasons}`:

    * `{:label_target_gone, name, target}` - the label `name` is merged into
      `target`, which no issue would bring any more;
    * `{:label_clash, name}` - two labels that are not merged would both be
      called `name`, and did not before.
  """
  @spec check_labels(Mapping.t(), Mapping.t()) :: :ok | {:error, [reason()]}
  def check_labels(%Mapping{labels: before}, %Mapping{labels: labels}) do
    case lost_targets(before, labels) ++ new_clashes(before, labels) do
      [] -> :ok
      reasons -> {:error, reasons}
    end
  end

  defp lost_targets(before, labels) do
    for {key, %{"into" => _root, "jira_name" => name, "name" => target}} <- Enum.sort(before),
        is_map_key(labels, key),
        not is_map_key(labels[key], "into"),
        do: {:label_target_gone, name, target}
  end

  defp new_clashes(before, labels) do
    known = clashes(before)

    for {key, name} <- labels |> clashes() |> Enum.sort(),
        not is_map_key(known, key),
        do: {:label_clash, name}
  end

  # The names that more than one label is written under, by their merge key.
  defp clashes(labels) do
    names =
      for {_key, %{"name" => name} = entry} <- labels, not is_map_key(entry, "into"), do: name

    for {key, [name, _other | _more]} <- Enum.group_by(names, &Mapping.label_key/1),
        into: %{},
        do: {key, name}
  end

  # A merged label is written under another label's name.
  defp own_name(%{"jira_name" => name}), do: name
  defp own_name(%{"name" => name}), do: name

  defp check_name(new_name, name, key, labels) do
    cond do
      not is_binary(new_name) or not ChangesetText.storable?(new_name) ->
        [{:label_unstorable, name}]

      not ChangesetText.visible?(new_name) ->
        [{:label_blank, name}]

      too_long?(new_name) ->
        [{:label_too_long, name}]

      true ->
        taken(Mapping.label_key(new_name), key, name, labels)
    end
  end

  defp too_long?(name) do
    length = name |> String.trim() |> String.codepoints() |> length()
    length > Mapping.label_max_length()
  end

  defp check_color(color, name) do
    if color in @label_colors, do: [], else: [{:label_color, name}]
  end

  # Another label that is written under the name `new_key` stands for.
  defp taken(new_key, key, name, labels) do
    labels
    |> Map.delete(key)
    |> Enum.sort()
    |> Enum.find(fn {_other_key, entry} -> written_as?(entry, new_key) end)
    |> case do
      {other_key, %{"name" => other}} -> [{:label_taken, name, other_key, other}]
      nil -> []
    end
  end

  defp written_as?(%{"into" => _root}, _key), do: false
  defp written_as?(%{"name" => name}, key), do: Mapping.label_key(name) == key

  @doc "The label that `key` is written as in `labels`: the one it was merged into, or itself."
  @spec root(String.t(), %{String.t() => map()}) :: String.t()
  def root(key, labels) do
    case labels do
      %{^key => %{"into" => root}} -> root
      _kept -> key
    end
  end
end
