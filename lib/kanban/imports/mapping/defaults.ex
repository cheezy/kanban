defmodule Kanban.Imports.Mapping.Defaults do
  @moduledoc """
  The default mapping of sections 9 and 10 of
  `docs/plans/IMPORT-FROM-JIRA-DESIGN.md`.

  `from_items/1` builds a `Kanban.Imports.Mapping` whose tables hold only the
  values the fetched items use, so the mapping page lists only values that
  occur. The single-value functions (`status_target/1`, `type_for/1`,
  `priority_for/1`, `complexity_for/2`, `label_names/2`, `label_color/1`) are
  the rules themselves, and `Kanban.Imports.Mapping.Apply` falls back to
  them for any value a mapping does not name or that the task changeset
  refuses.

  The status rules key on the category `Kanban.Imports.Item` already carries:
  the source sets `:review` for an *In Progress* status whose name holds the
  whole word review, QA, testing or verify, and never for a *To Do* or *Done*
  status. No rule ever produces Ready (section 10.3).

  Every string from Jira stays a string; none becomes an atom.
  """

  alias Kanban.ChangesetText
  alias Kanban.Imports.Item
  alias Kanban.Imports.Mapping

  @status_targets %{
    todo: %{"column" => "Backlog", "status" => "open"},
    in_progress: %{"column" => "Doing", "status" => "in_progress"},
    review: %{"column" => "Review", "status" => "in_progress"},
    done: %{"column" => "Done", "status" => "completed"}
  }

  # The status that goes with each column, whatever the Jira category.
  @column_statuses Map.new(@status_targets, fn {_category, target} ->
                     {target["column"], target["status"]}
                   end)

  @unknown_status_target %{"column" => "Backlog", "status" => "open"}

  @categories Map.keys(@status_targets)

  @priorities %{
    "highest" => "critical",
    "blocker" => "critical",
    "high" => "high",
    "critical" => "high",
    "medium" => "medium",
    "major" => "medium",
    "low" => "low",
    "lowest" => "low",
    "minor" => "low",
    "trivial" => "low"
  }

  @default_priority "medium"

  @bug_type ~r/\bbug\b/iu

  @rule_colors [{"release:", "blue"}, {"sprint:", "teal"}, {"component:", "purple"}]

  @open_sprint_states ["active", "future"]

  @label_max_length Mapping.label_max_length()

  @doc """
  The default mapping for `items`: a status, type and priority entry for
  each value found, the default complexity thresholds and rule labels, and
  the merged labels. Initiatives are skipped, since they never become tasks
  (section 10.1).
  """
  @spec from_items([Item.t()]) :: Mapping.t()
  def from_items(items) when is_list(items) do
    items = Enum.reject(items, &match?(%Item{kind: :initiative}, &1))

    # complexity and label_rules keep the struct's defaults.
    %Mapping{
      statuses: Enum.reduce(items, %{}, &put_status/2),
      types: Enum.reduce(items, %{}, &put_type/2),
      priorities: Enum.reduce(items, %{}, &put_priority/2),
      labels: default_labels(items)
    }
  end

  defp default_labels(items),
    do: labels_for(items, Mapping.default_label_rules(), fn _item -> nil end)

  @doc """
  The merged labels `items` bring (`merge_labels/1`). `column_of` gives the
  column an item lands in, which decides its `jira-status:` label, or nil for
  its status's default column.
  """
  @spec labels_for([Item.t()], map() | nil, (Item.t() -> String.t() | nil)) ::
          %{String.t() => %{String.t() => term()}}
  def labels_for(items, label_rules, column_of) when is_list(items) do
    items
    |> Enum.flat_map(&label_names(&1, label_rules, column_of.(&1)))
    |> merge_labels()
  end

  @doc """
  The key a status is mapped under: its id, or its name when it has no id.

      iex> Kanban.Imports.Mapping.Defaults.status_key(%{id: "3", name: "In Progress", category: :in_progress})
      "3"
  """
  @spec status_key(Item.status() | nil) :: String.t() | nil
  def status_key(%{id: id}) when is_binary(id) and id != "", do: id
  def status_key(%{name: name}) when is_binary(name) and name != "", do: name
  def status_key(_status), do: nil

  @doc """
  The default column and status for a status category (section 10.3). A
  missing or unknown category goes to Backlog, like *To Do* work. Ready is
  never returned.
  """
  @spec status_target(Item.category() | nil) :: %{String.t() => String.t()}
  def status_target(category) when category in @categories, do: @status_targets[category]
  def status_target(_category), do: @unknown_status_target

  @doc """
  The Stride status of a task in `column`, so that the two always agree.

      iex> Kanban.Imports.Mapping.Defaults.status_for_column("Review")
      "in_progress"
  """
  @spec status_for_column(String.t()) :: String.t()
  def status_for_column(column), do: Map.fetch!(@column_statuses, column)

  @doc "A status category as a string, or nil when it is not a known one."
  @spec category_string(Item.category() | nil) :: String.t() | nil
  def category_string(category) when category in @categories, do: Atom.to_string(category)
  def category_string(_category), do: nil

  @doc """
  The default Stride type for an item (section 10.1): an epic is a goal, a
  type whose name holds the word bug (a *Bug*, or a bug sub-task type) is a
  defect, and every other type, custom ones included, is work.
  """
  @spec type_for(Item.t()) :: String.t()
  def type_for(%Item{kind: :epic}), do: "goal"
  def type_for(%Item{source_type: type}), do: if(bug_type?(type), do: "defect", else: "work")

  @doc """
  The default Stride priority for a Jira priority name (section 10.4). No
  priority, and any name not in the default scheme, is `"medium"`.

      iex> Kanban.Imports.Mapping.Defaults.priority_for("Major")
      "medium"
      iex> Kanban.Imports.Mapping.Defaults.priority_for("Blocker")
      "critical"
  """
  @spec priority_for(String.t() | nil) :: String.t()
  def priority_for(name) when is_binary(name) do
    if String.valid?(name) do
      Map.get(@priorities, name |> String.trim() |> String.downcase(), @default_priority)
    else
      @default_priority
    end
  end

  def priority_for(_name), do: @default_priority

  @doc """
  The Stride complexity for an item (section 10.5). Epics are always large.
  Otherwise story points decide when there are any, then the original time
  estimate, against half-open ranges: below `medium_from` is small, below
  `large_from` is medium, the rest large. No estimate is small. Thresholds
  that are not numbers fall back to `Kanban.Imports.Mapping.default_complexity/0`.
  """
  @spec complexity_for(Item.t(), map() | nil) :: String.t()
  def complexity_for(%Item{kind: :epic}, _thresholds), do: "large"

  def complexity_for(%Item{estimate: points}, thresholds) when is_number(points),
    do: band(points, thresholds(thresholds, "points"))

  def complexity_for(%Item{time_estimate_seconds: seconds}, thresholds) when is_number(seconds),
    do: band(seconds, thresholds(thresholds, "seconds"))

  def complexity_for(%Item{}, _thresholds), do: "small"

  @doc """
  The label names an item brings, before merging: its own labels, then the
  rule labels (sections 9.2, 7.2 and 10.1):

    * `component: <name>` and `release: <name>` for each component and fix
      version
    * `sprint: <name>` for an active or future sprint
    * `jira-status: <name>` when the status's name is not the name of the
      column it lands in (`column`, by default the status's default column),
      so a Jira workflow with more steps than the five columns keeps them
    * `initiative: <key> <name>` on an epic under an initiative
      (`initiative_label/2`)
    * `blocked` on an issue in a status named *Blocked*, or with Jira's
      *Flagged* field set (section 13.2). Stride's own `:blocked` status is
      never taken from Jira

  A rule switched off in `label_rules` adds nothing.
  """
  @spec label_names(Item.t(), map() | nil, String.t() | nil) :: [String.t()]
  def label_names(%Item{} = item, label_rules, column \\ nil) do
    Enum.filter(item.labels || [], &is_binary/1) ++
      rule_labels(label_rules, "component", item.components) ++
      rule_labels(label_rules, "release", item.fix_versions) ++
      workflow_labels(label_rules, item, column)
  end

  defp workflow_labels(label_rules, %Item{} = item, column) do
    sprint_label(label_rules, item.sprint) ++
      jira_status_label(label_rules, item.status, column) ++
      initiative_labels(label_rules, item) ++
      blocked_label(label_rules, item)
  end

  @doc """
  The label of an epic's initiative (section 10.1): the key is always kept,
  and the name is cut, with an ellipsis, so the label fits Stride's 40
  characters.

      iex> Kanban.Imports.Mapping.Defaults.initiative_label("PLAT-7", "Platform reliability programme")
      "initiative: PLAT-7 Platform reliability…"
  """
  @spec initiative_label(String.t(), String.t() | nil) :: String.t()
  def initiative_label(key, name) when is_binary(key) do
    prefix = "initiative: " <> key

    case name do
      name when is_binary(name) and name != "" -> fit(prefix <> " ", String.trim(name))
      _ -> prefix
    end
  end

  @doc """
  The default colour of a label (section 10.6): rule labels get one colour
  per prefix, and every other label gray.

      iex> Kanban.Imports.Mapping.Defaults.label_color("release: 2.0")
      "blue"
      iex> Kanban.Imports.Mapping.Defaults.label_color("Backend")
      "gray"
  """
  @spec label_color(String.t()) :: String.t()
  def label_color(name) when is_binary(name) do
    Enum.find_value(@rule_colors, "gray", fn {prefix, color} ->
      String.starts_with?(name, prefix) && color
    end)
  end

  @doc """
  Merges label names on `Kanban.Imports.Mapping.label_key/1`, keeping the
  first spelling seen (trimmed and shortened). Each later spelling that
  differs is listed once under `"merged"`, which is what the report lists as
  repaired. A name that is blank or cannot be stored is left out.
  """
  @spec merge_labels([String.t()]) :: %{String.t() => %{String.t() => term()}}
  def merge_labels(names) when is_list(names) do
    names
    |> Enum.filter(&usable_label?/1)
    |> Enum.reduce(%{}, &merge_label/2)
  end

  @doc """
  True when a label name can be stored and shows something once it is shortened
  (`Kanban.ChangesetText.visible?/1`), as Stride requires of a label.

      iex> Kanban.Imports.Mapping.Defaults.usable_label?("Backend")
      true
      iex> Kanban.Imports.Mapping.Defaults.usable_label?("\\u200B")
      false
  """
  @spec usable_label?(term()) :: boolean()
  def usable_label?(name) do
    is_binary(name) and ChangesetText.storable?(name) and
      name |> kept_name() |> ChangesetText.visible?()
  end

  defp kept_name(name), do: name |> String.trim() |> Mapping.shorten_label()

  defp merge_label(name, labels) do
    key = Mapping.label_key(name)

    case labels do
      %{^key => entry} -> Map.put(labels, key, add_merged(entry, name))
      _ -> Map.put(labels, key, new_label(name))
    end
  end

  defp new_label(name) do
    kept = kept_name(name)
    %{"name" => kept, "color" => label_color(kept), "merged" => []}
  end

  defp add_merged(%{"name" => name} = entry, name), do: entry

  defp add_merged(%{"merged" => merged} = entry, spelling) do
    if spelling in merged, do: entry, else: %{entry | "merged" => merged ++ [spelling]}
  end

  defp put_status(%Item{status: status}, statuses) do
    case status_key(status) do
      key when is_binary(key) -> put_new_storable(statuses, key, status_entry(status))
      nil -> statuses
    end
  end

  defp status_entry(%{category: category} = status) do
    Map.merge(
      %{"name" => Map.get(status, :name), "category" => category_string(category)},
      status_target(category)
    )
  end

  defp put_type(%Item{source_type: type} = item, types) when is_binary(type),
    do: put_new_storable(types, type, type_for(item))

  defp put_type(_item, types), do: types

  defp put_priority(%Item{priority: %{name: name}}, priorities) when is_binary(name),
    do: put_new_storable(priorities, name, priority_for(name))

  defp put_priority(_item, priorities), do: priorities

  defp put_new_storable(map, key, value) do
    if ChangesetText.storable?([key, value]), do: Map.put_new(map, key, value), else: map
  end

  defp bug_type?(type) when is_binary(type),
    do: String.valid?(type) and Regex.match?(@bug_type, type)

  defp bug_type?(_type), do: false

  defp band(value, %{"medium_from" => medium}) when value < medium, do: "small"
  defp band(value, %{"large_from" => large}) when value < large, do: "medium"
  defp band(_value, _thresholds), do: "large"

  defp thresholds(%{} = thresholds, key) do
    case Map.get(thresholds, key) do
      %{"medium_from" => medium, "large_from" => large} = band
      when is_number(medium) and is_number(large) ->
        band

      _ ->
        Map.fetch!(Mapping.default_complexity(), key)
    end
  end

  defp thresholds(_thresholds, key), do: Map.fetch!(Mapping.default_complexity(), key)

  defp rule_labels(rules, rule, entries) when is_list(entries) do
    if rule_on?(rules, rule),
      do: for(%{name: name} when is_binary(name) <- entries, do: "#{rule}: #{name}"),
      else: []
  end

  defp rule_labels(_rules, _rule, _entries), do: []

  defp sprint_label(rules, %{name: name, state: state}) when is_binary(name) do
    if rule_on?(rules, "sprint") and open_sprint?(state), do: ["sprint: #{name}"], else: []
  end

  defp sprint_label(_rules, _sprint), do: []

  defp jira_status_label(rules, %{name: name} = status, column) when is_binary(name) do
    column = column || status_target(Map.get(status, :category))["column"]
    name = if String.valid?(name), do: String.trim(name), else: ""

    if rule_on?(rules, "jira-status") and name != "" and not same_name?(name, column),
      do: ["jira-status: #{name}"],
      else: []
  end

  defp jira_status_label(_rules, _status, _column), do: []

  defp same_name?(name, column) when is_binary(column),
    do: String.downcase(name) == String.downcase(column)

  defp same_name?(_name, _column), do: false

  defp initiative_labels(rules, %Item{kind: :epic, initiative: %{external_key: key} = initiative})
       when is_binary(key) do
    if rule_on?(rules, "initiative"),
      do: [initiative_label(key, Map.get(initiative, :title))],
      else: []
  end

  defp initiative_labels(_rules, _item), do: []

  defp blocked_label(rules, item) do
    if rule_on?(rules, "blocked") and (blocked_status?(item.status) or flagged?(item.fields)),
      do: ["blocked"],
      else: []
  end

  defp blocked_status?(%{name: name}), do: named?(name, "blocked")
  defp blocked_status?(_status), do: false

  # Jira's Flagged is a custom field, so its id differs from site to site and
  # only its name tells it. An issue without the flag does not carry the field.
  defp flagged?(fields) when is_map(fields),
    do: Enum.any?(fields, fn {_id, field} -> named?(field[:name], "flagged") end)

  defp flagged?(_fields), do: false

  defp named?(name, expected) when is_binary(name),
    do: String.valid?(name) and name |> String.trim() |> String.downcase() == expected

  defp named?(_name, _expected), do: false

  # Keeps `prefix` whole and cuts `name` so the result fits the label limit.
  defp fit(prefix, name) do
    room = @label_max_length - (prefix |> String.codepoints() |> length())
    codepoints = String.codepoints(name)

    cond do
      length(codepoints) <= room -> prefix <> name
      room <= 1 -> String.trim_trailing(prefix)
      true -> prefix <> cut(codepoints, room - 1) <> "…"
    end
  end

  defp cut(codepoints, count) do
    codepoints
    |> Enum.take(count)
    |> Enum.join()
    |> String.trim_trailing()
  end

  defp open_sprint?(state) when is_binary(state),
    do: String.valid?(state) and String.downcase(state) in @open_sprint_states

  defp open_sprint?(_state), do: false

  defp rule_on?(%{} = rules, rule), do: Map.get(rules, rule, true) != false
  defp rule_on?(_rules, _rule), do: true
end
