defmodule Kanban.Imports.Mapping.Overview do
  @moduledoc """
  What the Mapping page lists for a run
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 11.5): every status,
  issue type, priority and label of the issues imported directly, with the
  number of issues it is on, the value it has now and the value it had with
  nothing changed. Pure.

  Each row has an `id`, taken from its key (`row_id/1`). The page puts the id,
  never Jira's text, in element ids and form names, and `keys/2` turns the ids
  it gets back into keys. An id no row has is not a value of the run.

  The rows hold no issue, so the page can keep them. Names are untrusted Jira
  text.
  """

  alias Kanban.Imports.Item
  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Defaults
  alias Kanban.Imports.Mapping.Overlay
  alias Kanban.Imports.Mapping.Promotion
  alias Kanban.Imports.Mapping.Validation
  alias Kanban.Imports.Planner.CredentialScan

  # Hexadecimal digits of the key's hash: enough that two values of one run
  # never share an id.
  @id_length 16

  @category_order %{"todo" => 0, "in_progress" => 1, "review" => 2, "done" => 3}

  @type status_row :: %{
          id: String.t(),
          key: String.t(),
          name: String.t(),
          category: String.t() | nil,
          projects: [String.t()],
          count: non_neg_integer(),
          value: String.t(),
          default: String.t()
        }

  @type type_row :: %{
          id: String.t(),
          key: String.t(),
          name: String.t(),
          count: non_neg_integer(),
          value: String.t(),
          default: String.t(),
          rule: Validation.type_rule(),
          allowed: [String.t()]
        }

  @type priority_row :: %{
          id: String.t(),
          key: String.t(),
          name: String.t(),
          count: non_neg_integer(),
          value: String.t(),
          default: String.t()
        }

  @typedoc """
  A label. `jira_name` is its own name, `name` and `color` what is written.
  `into` is the row id of the label it was merged into, or nil, and `merged` the
  Jira names of the labels merged into this one. `secret?` and `secret_jira?` say
  that `name` and `jira_name` look like they hold a credential
  (`Kanban.Imports.Planner.CredentialScan.secret_name?/2`), so the page hides
  them. Such a name is nil in `merged`.
  """
  @type label_row :: %{
          id: String.t(),
          key: String.t(),
          jira_name: String.t(),
          name: String.t(),
          color: String.t(),
          count: non_neg_integer(),
          into: String.t() | nil,
          merged: [String.t() | nil],
          changed?: boolean(),
          secret?: boolean(),
          secret_jira?: boolean()
        }

  @type t :: %{
          items: non_neg_integer(),
          statuses: [status_row()],
          types: [type_row()],
          priorities: [priority_row()],
          labels: [label_row()],
          stories: %{on?: boolean(), count: non_neg_integer()}
        }

  @doc """
  The rows of `items`, the run's issues imported directly
  (`Kanban.Imports.Planner.imported_items/2`), under `stored`, the run's
  `mapping`.
  """
  @spec build([Item.t()], map() | nil) :: t()
  def build(items, stored) when is_list(items) do
    items = Enum.reject(items, &(&1.kind == :initiative))
    mapping = Overlay.build(items, stored)
    defaults = Overlay.defaults(items, stored)

    %{
      items: length(items),
      statuses: statuses(items, mapping, defaults),
      types: types(items, mapping, defaults),
      priorities: priorities(items, mapping, defaults),
      labels: labels(items, mapping, defaults),
      stories: %{on?: mapping.stories_as_goals, count: Promotion.count(items, mapping)}
    }
  end

  @doc "The id of the row for `key`: the start of its SHA-256, in hexadecimal."
  @spec row_id(String.t()) :: String.t()
  def row_id(key) when is_binary(key) do
    :sha256 |> :crypto.hash(key) |> Base.encode16(case: :lower) |> binary_part(0, @id_length)
  end

  @doc """
  `values`, by row id, as a map by key. `:error` when an id is not one of
  `rows`.
  """
  @spec keys(%{String.t() => term()}, [%{id: String.t(), key: String.t()}]) ::
          {:ok, %{String.t() => term()}} | :error
  def keys(values, rows) when is_map(values) do
    # A repeated id cannot happen: `values` is a map.
    known = for %{id: id, key: key} <- rows, is_map_key(values, id), do: {key, values[id]}

    if length(known) == map_size(values), do: {:ok, Map.new(known)}, else: :error
  end

  defp statuses(items, mapping, defaults) do
    by_status = Enum.group_by(items, &Defaults.status_key(&1.status))

    mapping.statuses
    |> Enum.map(&status_row(&1, defaults.statuses))
    |> Enum.map(&with_usage(&1, by_status))
    |> Enum.sort_by(&status_order/1)
  end

  defp status_row({key, entry}, defaults) do
    %{
      id: row_id(key),
      key: key,
      name: entry["name"] || key,
      category: entry["category"],
      value: entry["column"],
      default: defaults[key]["column"]
    }
  end

  defp with_usage(row, by_status) do
    items = Map.get(by_status, row.key, [])
    Map.merge(row, %{projects: projects(items), count: length(items)})
  end

  defp status_order(row),
    do: {Map.get(@category_order, row.category, -1), sort_name(row.name), row.key}

  defp projects(items) do
    items
    |> Enum.map(& &1.container_ref)
    |> Enum.filter(&is_binary/1)
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp types(items, mapping, defaults) do
    rules = Validation.type_rules(items)

    mapping.types
    |> rows(defaults.types, Enum.frequencies_by(items, & &1.source_type))
    |> Enum.map(&with_rule(&1, Map.get(rules, &1.key, :any)))
  end

  defp with_rule(row, rule),
    do: Map.merge(row, %{rule: rule, allowed: Validation.allowed_types(rule)})

  # In the order of the Jira site, where the most urgent priority comes first.
  # An atom sorts after every number, so those with no rank come last.
  defp priorities(items, mapping, defaults) do
    ranks = priority_ranks(items)

    mapping.priorities
    |> rows(defaults.priorities, Enum.frequencies_by(items, &priority_name/1))
    |> Enum.sort_by(&Map.get(ranks, &1.key, :none))
  end

  defp priority_ranks(items) do
    for %{priority: %{name: name, rank: rank}} when is_integer(rank) and rank > 0 <- items,
        into: %{},
        do: {name, rank}
  end

  defp priority_name(%{priority: %{name: name}}), do: name
  defp priority_name(_item), do: nil

  # The rows of a table that maps a name to a value, by name.
  defp rows(table, defaults, counts) do
    table
    |> Enum.map(fn {name, value} ->
      %{
        id: row_id(name),
        key: name,
        name: name,
        count: Map.get(counts, name, 0),
        value: value,
        default: defaults[name]
      }
    end)
    |> Enum.sort_by(&{sort_name(&1.name), &1.name})
  end

  defp labels(items, mapping, defaults) do
    counts = label_counts(items, mapping)
    sources = CredentialScan.secret_sources(items)
    merged = merged_names(mapping.labels, sources)

    mapping.labels
    |> Enum.map(fn label ->
      label
      |> label_row(defaults.labels)
      |> with_label_usage(counts, merged)
      |> with_secrets(sources)
    end)
    |> Enum.sort_by(&{sort_name(&1.jira_name), &1.key})
  end

  defp with_secrets(row, sources) do
    Map.merge(row, %{
      secret?: CredentialScan.secret_name?(row.name, sources),
      secret_jira?: CredentialScan.secret_name?(row.jira_name, sources)
    })
  end

  defp with_label_usage(row, counts, merged) do
    Map.merge(row, %{count: Map.get(counts, row.key, 0), merged: Map.get(merged, row.key, [])})
  end

  defp label_row({key, entry}, defaults) do
    default = defaults[key]

    %{
      id: row_id(key),
      key: key,
      jira_name: default["name"],
      name: entry["name"],
      color: entry["color"],
      into: entry["into"] && row_id(entry["into"]),
      changed?: look(entry) != look(default)
    }
  end

  defp look(entry), do: Map.take(entry, ["name", "color"])

  # The Jira names of the labels merged into each label, by its key.
  defp merged_names(labels, sources) do
    names = for {_key, %{"into" => into, "jira_name" => name}} <- labels, do: {into, name}

    names
    |> Enum.sort_by(fn {_into, name} -> sort_name(name) end)
    |> Enum.group_by(&elem(&1, 0), &shown_name(elem(&1, 1), sources))
  end

  defp shown_name(name, sources),
    do: if(CredentialScan.secret_name?(name, sources), do: nil, else: name)

  defp label_counts(items, mapping),
    do: Enum.reduce(items, %{}, &count_labels(&1, mapping, &2))

  # An issue that brings two spellings of one label has the label once.
  defp count_labels(item, mapping, counts) do
    column = get_in(mapping.statuses, [Defaults.status_key(item.status), "column"])

    item
    |> Defaults.label_names(mapping.label_rules, column)
    |> Enum.filter(&Defaults.usable_label?/1)
    |> Enum.uniq_by(&Mapping.label_key/1)
    |> Enum.reduce(counts, fn name, counts ->
      Map.update(counts, Mapping.label_key(name), 1, &(&1 + 1))
    end)
  end

  defp sort_name(name), do: String.downcase(name)
end
