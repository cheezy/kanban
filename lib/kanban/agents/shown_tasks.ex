defmodule Kanban.Agents.ShownTasks do
  @moduledoc """
  Which tasks `Kanban.Agents.Queries.fetch_tasks/1` loads: what the Agents page must
  always show, each by its own rule, and beside it the most recently updated tasks,
  up to a cap, as history (D527).

  The history alone is not enough. A bulk archive, import or move sets `updated_at`
  on every task it touches, so on a large board it can fill the cap and push out what
  was finished today. The rules read the times that work itself writes, which such a
  change leaves alone:

    * **Held now**: the unarchived tasks in Doing or Review that name an agent.
    * **Finished**: `completed_at` in the last 8 days, which holds the viewer's
      today and the last 7 days of every agent's counts in any time zone.
    * **Today's other counts**: created, claimed or approved in the last 26 hours.
    * **Each agent's latest task** on each board, by the rule of
      `Kanban.Agents.task_recency/1`, for as long as an idle agent can be shown
      (`idle_days/0`).

  The windows are only wide enough for every time zone. What counts as today is still
  decided by `Kanban.Agents.Metrics` in the viewer's own zone.

  ## The load stays limited

  Every rule has its own cap, so none can push out another, and its own window or
  column with an index, so none reads the whole history. The last two rules use the
  index on `(column_id, last_touched)`, whose expression is the one in `touched/0`:
  change both together. A cap keeps the newest rows of its rule.
  """

  import Ecto.Query, warn: false

  alias Kanban.Columns

  @history_cap 5000
  @rule_cap 5000

  @finished_days 8
  # The longest local day has 25 hours, and the page reads its clock beside the load.
  @today_hours 26
  @idle_days 14

  @doc """
  The days after its last activity in which an idle agent is still shown. An agent
  idle for longer is dormant (`Kanban.Agents.Roster`).
  """
  @spec idle_days() :: pos_integer()
  def idle_days, do: @idle_days

  @doc """
  The ids to load, each once, as a query of `%{id: id}` rows. `visible` holds the tasks
  the viewer may see, with the bindings `:task` and `:column`: every rule reads from it,
  so its board access rule is the one of each.

  `opts` takes `:max_tasks`, the cap of the history, and `:max_per_rule`, the cap of
  each rule. Both default to 5,000.
  """
  @spec ids(Ecto.Query.t(), keyword()) :: Ecto.Query.t()
  def ids(visible, opts) do
    visible
    |> rules(Keyword.get(opts, :max_per_rule, @rule_cap))
    |> Enum.map(&ids_of/1)
    |> Enum.reduce(history(visible, opts), &union(&2, ^&1))
  end

  defp rules(visible, cap) do
    idle_since = ago(@idle_days, :day)

    [
      held(visible, cap),
      finished(visible, ago(@finished_days, :day), cap),
      today(visible, ago(@today_hours, :hour), cap),
      latest_of_agents(visible, :created_by_agent, :created_by_id, idle_since, cap),
      latest_of_agents(visible, :completed_by_agent, :completed_by_id, idle_since, cap)
    ]
  end

  defp ago(amount, unit), do: NaiveDateTime.add(NaiveDateTime.utc_now(), -amount, unit)

  # A limited query can only be part of a union as a subquery.
  defp ids_of(limited), do: from(r in subquery(limited), select: %{id: r.id})

  defp history(visible, opts) do
    visible
    |> order_by([task: t], desc: t.updated_at, desc: t.id)
    |> limit(^Keyword.get(opts, :max_tasks, @history_cap))
    |> select([task: t], %{id: t.id})
    |> ids_of()
  end

  # A task no agent claimed is held by the agent that created or completed it
  # (`Kanban.Agents.Claims.holds?/2`). The claimed ones come first.
  defp held(visible, cap) do
    visible
    |> where(^Columns.name_matches(:column, ["Doing", "Review"]))
    |> where([task: t], is_nil(t.archived_at))
    |> where(
      [task: t],
      not is_nil(t.claimed_by_agent) or not is_nil(t.created_by_agent) or
        not is_nil(t.completed_by_agent)
    )
    |> order_by([task: t], desc: not is_nil(t.claimed_by_agent), desc: t.updated_at, desc: t.id)
    |> limit(^cap)
    |> select([task: t], %{id: t.id})
  end

  defp finished(visible, since, cap) do
    visible
    |> where([task: t], t.completed_at >= type(^since, :naive_datetime))
    |> order_by([task: t], desc: t.completed_at, desc: t.id)
    |> limit(^cap)
    |> select([task: t], %{id: t.id})
  end

  defp today(visible, since, cap) do
    visible
    |> where(^touched_since(since))
    |> where(
      [task: t],
      t.inserted_at >= type(^since, :naive_datetime) or
        t.claimed_at >= type(^since, :naive_datetime) or
        (t.review_status == :approved and t.reviewed_at >= type(^since, :naive_datetime))
    )
    |> order_by(^[desc: touched(), desc: dynamic([task: t], t.id)])
    |> limit(^cap)
    |> select([task: t], %{id: t.id})
  end

  # An agent is a name under a person (`Kanban.Agents.Roster`), once on the side that
  # created tasks and once on the side that completed them. One row a board, because a
  # reader may count one board or leave some out. The claimer of a held task is in
  # held/2.
  defp latest_of_agents(visible, name, owner_id, since, cap) do
    latest =
      visible
      |> where([task: t], not is_nil(field(t, ^name)))
      |> where(^touched_since(since))
      |> distinct([task: t, column: c], [c.board_id, field(t, ^name), field(t, ^owner_id)])
      |> order_by(^[desc: recency(), desc: dynamic([task: t], t.id)])
      |> select([task: t], %{id: t.id})
      |> select_merge(^%{at: recency()})

    from(l in subquery(latest), order_by: [desc: l.at, desc: l.id], limit: ^cap)
  end

  defp touched_since(since),
    do: dynamic(^touched() >= type(^since, :naive_datetime))

  # The last time anything was done to a task that a rule reads: never before its
  # recency/0, so a window on it leaves out no row a rule needs.
  defp touched do
    dynamic(
      [task: t],
      fragment(
        "GREATEST(?, ?, ?, ?, ?, ?)",
        t.inserted_at,
        t.completed_at,
        t.claimed_at,
        t.last_signal_at,
        t.reviewed_at,
        t.returned_to_doing_at
      )
    )
  end

  # `Kanban.Agents.task_recency/1` in SQL. GREATEST leaves out a missing time.
  defp recency do
    dynamic(
      [task: t],
      fragment(
        "COALESCE(GREATEST(?, ?, ?, ?, ?), ?)",
        t.completed_at,
        t.claimed_at,
        t.last_signal_at,
        t.reviewed_at,
        t.returned_to_doing_at,
        t.inserted_at
      )
    )
  end
end
