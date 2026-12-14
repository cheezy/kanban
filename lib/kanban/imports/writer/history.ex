defmodule Kanban.Imports.Writer.History do
  @moduledoc """
  The task history and `claimed_at` of one imported issue, worked out from
  its Jira changelog, and the history rows written inside
  `Kanban.Imports.Writer`'s transaction (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  sections 13.2, 14.4 and 14.6, decisions 20 and 23).

  `events/3` reads the changelog (`Kanban.Imports.Item` `transitions`,
  oldest first) and gives:

    * a `:creation` event at the Jira creation time;
    * a `:move` for each status change **that crosses a Stride column**, the
      columns being the ones the run's mapping gives each status, as
      `Kanban.Imports.Mapping.Apply` maps an issue's current status; a status
      the mapping does not name (no imported issue sits in it now) maps to
      Backlog, the column Apply gives a status in no known category;
    * a `:priority_change` for each priority change whose old and new values
      map to **different** Stride priorities.

  Goals get no `:move`, because a goal's column follows its children, not
  its Jira status. Assignments are not written: they need the people
  matching of section 15. A change with no time is not written.

  Every row is written as Stride writes history today, with **no actor**
  (decision 20): `from_user_id` and `to_user_id` stay nil and
  `task_history` has no actor column. Each row's `inserted_at` is the Jira
  time, put on the struct before the changeset, which does not cast it
  (section 14.6).

  `claimed_at/2` is the time of the first move into an *In Progress*-category
  status (`:in_progress`, or `:review`, which the source sets for an *In
  Progress* status named for review), or nil when the issue never moved into
  one (decision 23). No `claim_expires_at` is ever derived: a person working
  on an issue holds an assignment, not an agent's claim.

  Jira text stays a string: a changelog field is only compared with the
  literals `"status"` and `"priority"`.
  """

  alias Ecto.Changeset
  alias Kanban.Imports.Item
  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Defaults
  alias Kanban.Imports.Writer.Rows
  alias Kanban.Tasks.TaskHistory

  @categories [:todo, :in_progress, :review, :done]
  @in_progress_categories ["in_progress", "review"]

  @typedoc "One history row to write, before it has a task id."
  @type event :: %{
          required(:type) => :creation | :move | :priority_change,
          required(:at) => DateTime.t() | nil,
          optional(:from_column) => String.t(),
          optional(:to_column) => String.t(),
          optional(:from_priority) => String.t(),
          optional(:to_priority) => String.t()
        }

  @doc """
  The history events of `item` under `mapping`, oldest first: its creation,
  then its column moves (none for a goal, `goal?` true) and priority
  changes. See the module documentation for the rules.
  """
  @spec events(Item.t(), Mapping.t(), boolean()) :: [event()]
  def events(%Item{} = item, %Mapping{} = mapping, goal?) when is_boolean(goal?) do
    changes = Enum.flat_map(item.transitions || [], &change_event(&1, mapping, goal?))
    [%{type: :creation, at: item.created_at} | changes]
  end

  defp change_event(%{at: nil}, _mapping, _goal?), do: []

  defp change_event(%{field: "status"} = change, mapping, false) do
    from = column(mapping, change.from_id, change.from)
    to = column(mapping, change.to_id, change.to)

    if from == to,
      do: [],
      else: [%{type: :move, at: change.at, from_column: from, to_column: to}]
  end

  defp change_event(%{field: "priority"} = change, mapping, _goal?) do
    from = priority(mapping, change.from)
    to = priority(mapping, change.to)

    if from == to,
      do: [],
      else: [%{type: :priority_change, at: change.at, from_priority: from, to_priority: to}]
  end

  defp change_event(_change, _mapping, _goal?), do: []

  @doc """
  The Stride column `mapping` gives the Jira status `id` (or, with no id,
  `name`): the column the mapping names when an import may write to it,
  else the default column of the status's category, else Backlog.
  """
  @spec column(Mapping.t(), String.t() | nil, String.t() | nil) :: String.t()
  def column(%Mapping{} = mapping, id, name) do
    entry = status_entry(mapping, id, name)
    column = entry["column"]

    if column in Mapping.columns(),
      do: column,
      else: entry |> category() |> Defaults.status_target() |> Map.fetch!("column")
  end

  defp status_entry(%Mapping{statuses: statuses}, id, name) when is_map(statuses) do
    case Map.get(statuses, Defaults.status_key(%{id: id, name: name})) do
      %{} = entry -> entry
      _none -> %{}
    end
  end

  defp status_entry(_mapping, _id, _name), do: %{}

  # The category atom of a mapping entry, from a fixed list: Jira text never
  # becomes an atom.
  defp category(%{"category" => category}),
    do: Enum.find(@categories, &(Defaults.category_string(&1) == category))

  defp category(_entry), do: nil

  # The Stride priority of the Jira priority `name`, as Apply maps an
  # issue's current priority.
  defp priority(%Mapping{priorities: priorities}, name) when is_map(priorities) do
    case is_binary(name) && Map.get(priorities, name) do
      value when is_binary(value) -> value
      _none -> Defaults.priority_for(name)
    end
  end

  defp priority(_mapping, name), do: Defaults.priority_for(name)

  @doc """
  When `item` was first moved into an *In Progress*-category status, under
  `mapping`, truncated to the second; nil when it never was. A status the
  mapping does not name is not counted.
  """
  @spec claimed_at(Item.t(), Mapping.t()) :: DateTime.t() | nil
  def claimed_at(%Item{} = item, %Mapping{} = mapping) do
    (item.transitions || [])
    |> Enum.filter(&moved_into_progress?(&1, mapping))
    |> Enum.map(& &1.at)
    |> Enum.min(DateTime, fn -> nil end)
    |> truncate()
  end

  defp moved_into_progress?(%{field: "status", at: %DateTime{}} = change, mapping),
    do: status_entry(mapping, change.to_id, change.to)["category"] in @in_progress_categories

  defp moved_into_progress?(_change, _mapping), do: false

  defp truncate(nil), do: nil
  defp truncate(%DateTime{} = at), do: DateTime.truncate(at, :second)

  @doc """
  Writes the `history` events of every goal and task `entry`: `task_ids`
  maps an entry's `external_id` to its task's id, and `now` is the time of
  a creation Jira gave no time for. Every row is validated by
  `Kanban.Tasks.TaskHistory.changeset/2` before any is inserted.

  Returns `{:ok, count}`, or `{:error, {:invalid_row, external_key, changeset}}`.
  """
  @spec insert_history(Ecto.Repo.t(), [map()], %{String.t() => integer()}, DateTime.t()) ::
          {:ok, non_neg_integer()} | {:error, {:invalid_row, String.t(), Changeset.t()}}
  def insert_history(repo, entries, task_ids, %DateTime{} = now) do
    events =
      for entry <- entries,
          event <- entry.history,
          do: %{
            external_key: entry.external_key,
            task_id: task_ids[entry.external_id],
            event: event
          }

    with {:ok, rows} <- Rows.validate_each(events, &history_row(&1, now)) do
      {:ok, Rows.insert_counted(repo, TaskHistory, rows)}
    end
  end

  defp history_row(%{task_id: task_id, event: event}, now) do
    {at, fields} = Map.pop(event, :at)

    %TaskHistory{inserted_at: Rows.naive_second(at || now)}
    |> TaskHistory.changeset(Map.put(fields, :task_id, task_id))
    |> Changeset.apply_action(:insert)
    |> insertable()
  end

  defp insertable({:ok, row}), do: {:ok, Map.take(row, TaskHistory.__schema__(:fields) -- [:id])}
  defp insertable({:error, _changeset} = error), do: error
end
