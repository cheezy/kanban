defmodule Kanban.Agents.Queries do
  @moduledoc """
  The scoped task fetch and projection behind `Kanban.Agents`. Extracted from
  `Kanban.Agents` (W1738) to keep that context under the module-size guideline.

  This module owns the five board-scoped, goal-excluded projected reads —
  `fetch_tasks/1` (the shared roster/events/header set),
  `fetch_current_claims/1` (the tasks agents hold now, with a cap of its own),
  `fetch_task/2` (one task, for `Kanban.Agents.LivePanel`),
  `fetch_signals/2` (the last signals of some tasks) and
  `fetch_target_bridged_tasks/1` (the delivery-rollup bridge
  set) — along with the board query helpers. Which tasks `fetch_tasks/1` loads is
  decided in `Kanban.Agents.ShownTasks`.

  `Kanban.Agents` re-exports the set reads via thin delegates, so callers keep using the
  `Kanban.Agents` public API unchanged. The reads return lightweight projected
  maps (never `%Task{}` structs); see `fetch_tasks/1` for the projection contract
  the derivation modules and shared helpers consume.
  """

  import Ecto.Query, warn: false

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Agents.ShownTasks
  alias Kanban.Columns
  alias Kanban.Columns.Column
  alias Kanban.Queries.BoardScope
  alias Kanban.Repo
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim

  @doc false
  # Exposed (not part of the documented API) so the derivation sibling modules
  # share the single scoped task fetch. Returns the visible, goal-excluded task
  # set as lightweight projected maps — NOT `%Task{}` structs — carrying only the
  # small scalar fields the derivation modules read, plus a nested `column` map
  # and `created_by`/`completed_by`/`assigned_to` as an owner map (or nil),
  # resolved via joins
  # in the one query rather than `Repo.preload`. The heavy JSONB/text columns
  # (changed_files, review_report, explorer_result, description, ...) are never
  # transferred. `board_id` (the column's) lets a caller split one fetch by
  # board, as `Kanban.Agents.Idle` does. `archived_at` lets a caller leave out
  # an archived task, as `Kanban.Agents.AppAgents` does for its goals and
  # `Kanban.Agents.Roster` does for an agent's status, stuck flag and current
  # task. The
  # reshaped maps are shape-compatible with the preloaded structs
  # `fetch_target_bridged_tasks/1` still returns, so every shared helper and
  # derivation module consumes both without change.
  #
  # Options:
  #   * `:scope`      - `Kanban.Accounts.Scope` for board-membership scoping (as before)
  #   * `:board_id`   - integer board id to restrict the fetch to one board, or
  #                     `nil` (default) for every board the scope allows
  #   * `:max_tasks`, `:max_per_rule` - the caps of `Kanban.Agents.ShownTasks`
  #                     (default 5000 each; tests lower them)
  # Which tasks: what the page must always show, whatever was updated since, and
  # the most recently updated tasks up to a cap (`Kanban.Agents.ShownTasks`). Every
  # part is bounded, so the load can never be an unbounded full-history read (the
  # D122 statement timeout). Each task comes once, the last updated first, then by
  # id because `updated_at` has one-second precision and tied rows would otherwise
  # come back in any order. ONE query.
  def fetch_tasks(opts) do
    shown =
      opts
      |> visible_task_query()
      |> filter_by_board(Keyword.get(opts, :board_id))
      |> ShownTasks.ids(opts)

    opts
    |> scoped_task_query()
    |> join(:inner, [t], s in subquery(shown), on: s.id == t.id)
    |> order_by([t], desc: t.updated_at, desc: t.id)
    |> select_projection()
    |> Repo.all()
    |> Enum.map(&reshape_fetched_task/1)
  end

  # Hard ceiling on the current-claims read. Live claims are a handful per
  # agent, so this never truncates a real workspace; it only keeps the read
  # bounded (the D122 no-unbounded-read rule) without tying it to the window
  # cap of `fetch_tasks/1`.
  @current_claims_cap 1000

  @doc false
  # The tasks an agent holds right now: unarchived, non-goal tasks in a Doing
  # or Review column with a non-nil `claimed_by_agent`, in the same projected
  # shape as `fetch_tasks/1`, so an agent working one shows as working (W3170).
  # `fetch_tasks/1` loads the held tasks itself since D527, so at the default caps
  # this adds only a task claimed between the two reads. Scoped like `fetch_tasks/1`
  # (`:scope` through `BoardScope`, optional `:board_id`), in ONE query.
  def fetch_current_claims(opts) do
    opts
    |> scoped_task_query()
    |> filter_by_board(Keyword.get(opts, :board_id))
    |> where(^Columns.name_matches(:column, ["Doing", "Review"]))
    |> where([t], not is_nil(t.claimed_by_agent) and is_nil(t.archived_at))
    |> order_by([t], desc: t.updated_at, desc: t.id)
    |> limit(^@current_claims_cap)
    |> select_projection()
    |> Repo.all()
    |> Enum.map(&reshape_fetched_task/1)
  end

  @doc false
  # One task by id in the shape of `fetch_tasks/1`, whatever its age or state,
  # or nil when it is missing, a goal, or on a board the scope's user cannot
  # see. The caller must pass a scope with a user: a nil scope is unscoped.
  def fetch_task(%Scope{user: %User{}} = scope, id) when is_integer(id) do
    [scope: scope]
    |> scoped_task_query()
    |> where([t], t.id == ^id)
    |> select_projection()
    |> Repo.one()
    |> case do
      nil -> nil
      row -> reshape_fetched_task(row)
    end
  end

  @doc false
  # The last signal, claim expiry and wait for the user of the tasks `ids`, by task id, in
  # the shape a report's broadcast carries (`Kanban.AgentActivity.ActivityPayload`), for
  # `Kanban.Agents.LatestSignals`. A task that is missing, on a board the scope's user
  # cannot see, or without a signal is left out. ONE query, by primary key.
  def fetch_signals(%Scope{user: %User{}} = scope, ids) when is_list(ids) do
    [scope: scope]
    |> visible_task_query()
    |> where([t], t.id in ^ids and not is_nil(t.last_signal_at))
    |> select(
      [t],
      {t.id, t.last_signal_at, t.claim_expires_at, t.user_wait_kind, t.user_wait_started_at}
    )
    |> Repo.all()
    |> Map.new(fn {id, at, expires_at, kind, started_at} ->
      wait = kind && %{kind: kind, started_at: started_at}
      {id, %{last_signal_at: at, claim_expires_at: expires_at, user_wait: wait}}
    end)
  end

  # The one board access rule of every read here: the tasks, goals left out, on the
  # boards the scope may see, with one unconditional column join under the :column
  # binding, which the scope filter reuses.
  defp visible_task_query(opts) do
    from(t in Task, as: :task)
    |> where([t], t.type != ^:goal)
    |> join(:inner, [t], c in assoc(t, :column), as: :column)
    |> BoardScope.apply_board_scope(Keyword.get(opts, :scope))
  end

  # The base the projected reads share: the visible tasks plus a left join per owner
  # association, so the column name and every owner resolve in a SINGLE query
  # — no Repo.preload and no per-association batch.
  defp scoped_task_query(opts) do
    opts
    |> visible_task_query()
    |> join(:left, [t], cb in assoc(t, :created_by), as: :created_by)
    |> join(:left, [t], cpb in assoc(t, :completed_by), as: :completed_by)
    |> join(:left, [t], at in assoc(t, :assigned_to), as: :assigned_to)
  end

  # The projection: only the small scalar fields the derivation modules read,
  # with each owner as flat fields that reshape_fetched_task/1 turns back into
  # an owner map or nil. `claimed_by_agent` and `last_signal_at` (W3167) carry
  # the claimer and its last signal; `assigned_to` is the claimer's owner.
  # `claim_recorded_at` is the latest claim to the microsecond, from the claim
  # history, as `claimed_at` holds whole seconds: nil for a task never claimed.
  # It outlives the claim, so read it only with a `claimed_at` of its second.
  # In the select and not a join, so it is looked up only for the rows loaded.
  defp select_projection(query) do
    latest_claim =
      from(c in TaskClaim, where: c.task_id == parent_as(:task).id, select: max(c.claimed_at))

    select(
      query,
      [t, column: c, created_by: cb, completed_by: cpb, assigned_to: at],
      %{
        id: t.id,
        identifier: t.identifier,
        title: t.title,
        type: t.type,
        status: t.status,
        parent_id: t.parent_id,
        claimed_at: t.claimed_at,
        claim_recorded_at: subquery(latest_claim),
        claim_expires_at: t.claim_expires_at,
        completed_at: t.completed_at,
        reviewed_at: t.reviewed_at,
        review_requested_at: t.review_requested_at,
        returned_to_doing_at: t.returned_to_doing_at,
        archived_at: t.archived_at,
        inserted_at: t.inserted_at,
        updated_at: t.updated_at,
        created_by_agent: t.created_by_agent,
        completed_by_agent: t.completed_by_agent,
        claimed_by_agent: t.claimed_by_agent,
        last_signal_at: t.last_signal_at,
        user_wait_kind: t.user_wait_kind,
        user_wait_started_at: t.user_wait_started_at,
        review_status: t.review_status,
        needs_review: t.needs_review,
        time_spent_minutes: t.time_spent_minutes,
        column_name: c.name,
        board_id: c.board_id,
        created_by_id: cb.id,
        created_by_name: cb.name,
        created_by_email: cb.email,
        completed_by_id: cpb.id,
        completed_by_name: cpb.name,
        completed_by_email: cpb.email,
        assigned_to_id: at.id,
        assigned_to_name: at.name,
        assigned_to_email: at.email
      }
    )
  end

  # Reshapes a projected row back into the struct-like shape the derivation
  # modules and shared helpers already consume: a nested `column` map (matched by
  # in_column?/2) and `created_by`/`completed_by` as an owner map or genuine nil,
  # so to_owner_map/1 keeps working. Reconstructing nil for an absent owner is why
  # the projection selects flat owner fields rather than a nested map — a
  # left-joined nested map yields an all-nil map, not nil.
  defp reshape_fetched_task(row) do
    row
    |> Map.put(:column, %{name: row.column_name})
    |> Map.update!(:claim_recorded_at, &utc_or_nil/1)
    |> Map.put(
      :created_by,
      owner_or_nil(row.created_by_id, row.created_by_name, row.created_by_email)
    )
    |> Map.put(
      :completed_by,
      owner_or_nil(row.completed_by_id, row.completed_by_name, row.completed_by_email)
    )
    |> Map.put(
      :assigned_to,
      owner_or_nil(row.assigned_to_id, row.assigned_to_name, row.assigned_to_email)
    )
    |> Map.drop([
      :column_name,
      :assigned_to_id,
      :assigned_to_name,
      :assigned_to_email,
      :created_by_id,
      :created_by_name,
      :created_by_email,
      :completed_by_id,
      :completed_by_name,
      :completed_by_email
    ])
  end

  # A subquery in a select loses its field's type and comes back with no zone.
  defp utc_or_nil(nil), do: nil
  defp utc_or_nil(%NaiveDateTime{} = at), do: DateTime.from_naive!(at, "Etc/UTC")

  defp owner_or_nil(nil, _name, _email), do: nil
  defp owner_or_nil(id, name, email), do: %{id: id, name: name, email: email}

  @doc false
  # The board-scoped, goal-excluded task set restricted to tasks whose parent
  # goal is assigned to a delivery target — the minimal set the
  # `Kanban.Targets.DeliveryRollup` bridge (agent -> parent goal -> target)
  # needs.
  #
  # Why this exists (D122): `fetch_tasks/1` with no window fetches the ENTIRE
  # board-scoped task history (the `:all_time` no-op branch of `apply_window`).
  # At production row counts that unbounded full-history scan exceeded the
  # database `statement_timeout` and crashed the /agents load from
  # `DeliveryRollup.fetch_bridged_tasks/1`. The rollup never needs history that
  # cannot reach a target, so this bounds the fetch by RELEVANCE rather than by
  # time: every task that can contribute a `{goal_id, target_id}` bridge pair
  # has a parent goal with a non-nil `target_id`, and this returns exactly that
  # set. Nothing the bridge or stall attribution needs is dropped, regardless of
  # how old a task is — unlike a trailing time window, which would silently drop
  # long-dormant-but-still-attributed agents. Agents whose work never reaches a
  # target are intentionally excluded (see `DeliveryRollup`'s moduledoc).
  #
  # Board scoping only needs to filter the child task: a parent goal shares its
  # children's board, so a board-scoped child set implies accessible parents.
  # Like `fetch_tasks/1` (W1733) this projects into lightweight maps rather than
  # loading full `%Task{}` structs and preloading four associations — the parent
  # goal, both owner users, and the column are all joined and projected in the
  # SINGLE query. The reshaped maps carry the same fields as `fetch_tasks/1`
  # (`archived_at` included, so the roster built from this set skips an archived
  # task for status and stuck exactly as the /agents roster does, and the
  # claimer fields, so it attributes current work to the claimer too), plus a
  # `parent: %{id, target_id}` map — the only two goal fields `DeliveryRollup`'s
  # bridge reads (W1735). The heavy JSONB/text columns of both the task and its
  # parent goal are never transferred.
  def fetch_target_bridged_tasks(opts) do
    opts
    |> scoped_task_query()
    |> join(:inner, [t], parent in assoc(t, :parent), as: :parent)
    |> where([parent: parent], not is_nil(parent.target_id))
    |> select_projection()
    |> select_merge([parent: p], %{parent_goal_id: p.id, parent_target_id: p.target_id})
    |> Repo.all()
    |> Enum.map(&reshape_bridged_task/1)
  end

  # Reshapes a projected bridged-task row: the same struct-like shape as
  # reshape_fetched_task/1 (nested column + owner-map-or-nil) plus a nested
  # `parent: %{id, target_id}` — the two goal fields DeliveryRollup's task_bridge/1
  # reads. The parent target_id is never nil here (the query filters on it).
  defp reshape_bridged_task(row) do
    row
    |> reshape_fetched_task()
    |> Map.put(:parent, %{id: row.parent_goal_id, target_id: row.parent_target_id})
    |> Map.drop([:parent_goal_id, :parent_target_id])
  end

  # Restrict to one board via a column-id subquery. Referencing only the Task
  # binding keeps this composable with BoardScope's joins regardless of their
  # positions; when scope is present a board the user cannot access intersects
  # to the empty set, so no cross-tenant tasks leak.
  defp filter_by_board(query, board_id) when is_integer(board_id) do
    board_columns = from(c in Column, where: c.board_id == ^board_id, select: c.id)
    where(query, [t], t.column_id in subquery(board_columns))
  end

  defp filter_by_board(query, _board_id), do: query
end
