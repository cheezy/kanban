defmodule Kanban.AgentActivity.Sessions do
  @moduledoc """
  Live agent sessions between tasks (`agent_sessions`, Live Agent View design
  sections 11.5 and 14.4).

  Between tasks a session holds no claim, so nothing else records that it is
  still working. Each session signals with a 64-character lowercase hex
  `session_key`, and this module keeps one row per token and key:

    * `record_signal/3` inserts the row for a new key and updates it for a
      repeated one. A token may hold at most 20 live sessions; a new key
      past that is `{:error, :too_many_sessions}` and writes nothing.
    * `list_live/2` returns the live rows on a list of boards, and
      `list_live_for_user/2` the live rows on every board a person can see,
      for the roster (`Kanban.Agents.BetweenTasks`).
    * `end_for_token/1` deletes every row of a token. The claim path calls it
      after a successful claim, and revoking or deleting the token calls it
      too: the session key does not reach the claim, so all of the token's
      rows go, and a session still between tasks signals again within a
      minute.
    * `end_for_claim/1` deletes the rows of the agent that holds a task's
      claim. A return of the task from Review to Doing calls it, by a verdict or
      by a move on the board (`Kanban.Tasks.ReturnToDoing`).
    * `end_for_owner/1` deletes every row of a person, for a revocation of
      all their tokens.
    * `sweep_stale/1` deletes rows past the Silent threshold;
      `Kanban.AgentActivity.Retention` runs it from the Oban crontab.

  A subagent and its parent are one agent here, as on the wall
  (`Kanban.Agents.Rollup.parent_name/1`): a task claimed by
  `"Claude Opus 5.5 (stride:task-runner)"` is held by `"Claude Opus 5.5"` too.

  A row is live while its `last_signal_at` is no older than the Silent
  threshold (`Kanban.Agents.signal_thresholds/0`): a row exactly at the
  threshold is still live, as in the roster. `drop_silent/2` applies the rule
  to rows already read, and `next_silent_at/1` says when it next will. Every
  query is keyed by the token, and the token, board and owner of a row come from
  the authenticated token, never from the signal, so one token can never create,
  update or end another token's rows.

  A signal from an agent that holds a live claim in Doing is not between
  tasks, so `record_signal/3` ignores it: a late signal after the agent's own
  claim, or after a review returned its task to Doing, never brings its row
  back. The check runs under the token's lock, and `end_for_token/1` and
  `end_for_claim/1` take the same lock, so a signal racing a claim either
  sees the claim or is deleted by it.

  A board broadcast (`Kanban.Tasks.Broadcaster.broadcast_session_event/3`)
  goes out when a row is inserted, ended or swept, and never when a repeated
  signal updates one (section 15). Inside `Kanban.Telemetry.AfterCommit.after_commit/1`
  the broadcasts wait for the commit.
  """

  import Ecto.Query, only: [from: 2, where: 2, where: 3]

  alias Kanban.AgentActivity.AgentSession
  alias Kanban.Agents
  alias Kanban.Agents.Rollup
  alias Kanban.ApiTokens.ApiToken
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks.Broadcaster
  alias Kanban.Tasks.Task
  alias Kanban.Telemetry.AfterCommit
  alias Kanban.Workspaces.Policy

  @max_live_sessions 20
  @signal_fields ~w(session_key agent_name activity client_plugin client_version)
  @empty_signal Map.new(@signal_fields, &{&1, nil})

  @doc "The most live sessions one token may hold."
  @spec max_live_sessions() :: pos_integer()
  def max_live_sessions, do: @max_live_sessions

  @doc """
  Records a session signal for `token`.

  `attrs` holds `session_key` and the optional `agent_name`, `activity`,
  `client_plugin` and `client_version`, with string or atom keys; an optional
  field left out is stored as nil. `opts[:now]` sets the receive time
  (default `DateTime.utc_now/0`).

  Returns `{:ok, :inserted, session}` for a new session, or for a key whose
  row was already past the Silent threshold; `{:ok, :updated, session}` for a
  repeated signal of a live session; `{:error, :too_many_sessions}` when a
  new key would give the token more than #{@max_live_sessions} live sessions;
  `{:error, :board_required}` for a token with no board; and
  `{:error, changeset}` for invalid fields. Only an insert broadcasts.

  A signal whose agent (the token's owner under the signal's `agent_name`, its
  parent's name or another subagent's of that parent) holds a live claim on a
  task in Doing on the token's board is not recorded and returns
  `{:ok, :ignored, nil}`: that agent is working, not between tasks. The row
  this token already has for the key, if any, is deleted and broadcasts
  `:session_ended`.

  The token's row is locked for the write, so concurrent signals of one token
  are serialised: two first signals of one key leave one row, and the cap
  cannot be raced past.
  """
  @spec record_signal(Ecto.Schema.t(), map(), keyword()) ::
          {:ok, :inserted | :updated, AgentSession.t()}
          | {:ok, :ignored, nil}
          | {:error, :too_many_sessions | :board_required | :token_not_found}
          | {:error, Ecto.Changeset.t()}
  def record_signal(token, attrs, opts \\ [])

  def record_signal(%ApiToken{board_id: nil}, _attrs, _opts), do: {:error, :board_required}

  def record_signal(%ApiToken{} = token, attrs, opts) do
    now = Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)
    attrs = signal_attrs(attrs, now)
    changeset = token |> new_session() |> AgentSession.changeset(attrs)

    if changeset.valid? do
      token
      |> write_signal(changeset, attrs, now)
      |> after_write()
    else
      {:error, changeset}
    end
  end

  @doc """
  Returns the live sessions on `board_ids`, most recent signal first.

  Rows past the Silent threshold, and rows of a revoked token, are left out.
  An empty list returns `[]` without a query.
  """
  @spec list_live([integer()], keyword()) :: [AgentSession.t()]
  def list_live(board_ids, opts \\ [])

  def list_live([], _opts), do: []

  def list_live(board_ids, opts) when is_list(board_ids) do
    from(s in live_query(opts), where: s.board_id in ^board_ids)
    |> Repo.all()
  end

  @doc """
  Returns the live sessions on every board the user `user_id` can see
  (`Kanban.Workspaces.Policy.accessible_board_ids/1`), most recent signal
  first, each with its `owner` preloaded. One query.

  `opts[:board_id]` narrows the result to one board, which must still be one
  the user can see; nil reads every visible board. `opts[:now]` sets the time
  the Silent threshold is measured from. Rows past the threshold, and rows of
  a revoked token, are left out, as in `list_live/2`.
  """
  @spec list_live_for_user(integer(), keyword()) :: [AgentSession.t()]
  def list_live_for_user(user_id, opts \\ []) when is_integer(user_id) do
    from(s in live_query(opts),
      join: a in subquery(Policy.accessible_board_ids(user_id)),
      on: a.board_id == s.board_id,
      join: o in assoc(s, :owner),
      preload: [owner: o]
    )
    |> on_board(Keyword.get(opts, :board_id))
    |> Repo.all()
  end

  defp live_query(opts) do
    cutoff = opts |> Keyword.get_lazy(:now, &DateTime.utc_now/0) |> cutoff()

    from(s in AgentSession,
      join: t in ApiToken,
      on: t.id == s.api_token_id,
      where: s.last_signal_at >= ^cutoff and is_nil(t.revoked_at),
      order_by: [desc: s.last_signal_at, desc: s.id]
    )
  end

  defp on_board(query, nil), do: query
  defp on_board(query, board_id), do: where(query, [s], s.board_id == ^board_id)

  @doc """
  Deletes every session row of a token, live or not, and returns
  `{:ok, count}`. Each deleted row broadcasts `:session_ended` on its board.
  Another token's rows are never touched. The token's row is locked for the
  delete, as `record_signal/3` locks it.
  """
  @spec end_for_token(Ecto.Schema.t() | integer()) :: {:ok, non_neg_integer()}
  def end_for_token(%ApiToken{id: id}), do: end_for_token(id)

  def end_for_token(token_id) when is_integer(token_id) do
    tokens = from(t in ApiToken, where: t.id == ^token_id)
    rows = from(s in AgentSession, where: s.api_token_id == ^token_id)
    locked_delete(tokens, fn -> rows end, :session_ended)
  end

  @doc """
  Deletes the session rows of the agent that holds `task`'s claim: the rows
  on the task's board, owned by the task's assignee, under its
  `claimed_by_agent`, the parent of that name or another subagent of that
  parent. Returns `{:ok, count}`, and each deleted row broadcasts
  `:session_ended`. A task with no assignee, no claiming agent or no loaded
  column ends nothing. The assignee's tokens on the board are locked for the
  delete, as `record_signal/3` locks a token.
  """
  @spec end_for_claim(Task.t()) :: {:ok, non_neg_integer()}
  def end_for_claim(%Task{
        assigned_to_id: user_id,
        claimed_by_agent: agent_name,
        column: %{board_id: board_id}
      })
      when is_integer(user_id) and is_binary(agent_name) and is_integer(board_id) do
    tokens = from(t in ApiToken, where: t.user_id == ^user_id and t.board_id == ^board_id)

    rows =
      from(s in AgentSession, where: s.board_id == ^board_id and s.owner_id == ^user_id)

    locked_delete(tokens, fn -> under_same_agent(rows, agent_name) end, :session_ended)
  end

  def end_for_claim(%Task{}), do: {:ok, 0}

  @doc """
  Deletes every session row owned by the person `user_id`, on every board,
  and returns `{:ok, count}`. Each deleted row broadcasts `:session_ended`.
  Called when all of a person's tokens are revoked.
  """
  @spec end_for_owner(integer()) :: {:ok, non_neg_integer()}
  def end_for_owner(user_id) when is_integer(user_id) do
    from(s in AgentSession, where: s.owner_id == ^user_id)
    |> delete_and_broadcast(:session_ended)
  end

  @doc """
  The time the first of `agents`' between-tasks entries passes the Silent
  threshold, one second after its `last_signal_at` plus the threshold, or nil
  when no agent has one. An open view refreshes then, so a session that goes
  quiet leaves it without waiting for the sweep.
  """
  @spec next_silent_at([map()]) :: DateTime.t() | nil
  def next_silent_at(agents) when is_list(agents) do
    agents
    |> Enum.flat_map(&Map.get(&1, :between_tasks, []))
    |> Enum.map(& &1.last_signal_at)
    |> Enum.min(DateTime, fn -> nil end)
    |> case do
      nil -> nil
      at -> silent_at(at)
    end
  end

  @doc """
  The `sessions` that are not yet silent at `now`, in their order, without a
  query: an open view works its roster out again from the sessions it read, and
  time alone makes one Silent. A session goes at the time `next_silent_at/1`
  gives for it, so at most a second after `list_live/2` would leave it out.
  """
  @spec drop_silent([AgentSession.t()], DateTime.t()) :: [AgentSession.t()]
  def drop_silent(sessions, %DateTime{} = now),
    do: Enum.filter(sessions, &DateTime.before?(now, silent_at(&1.last_signal_at)))

  defp silent_at(last_signal_at) do
    %{silent_minutes: minutes} = Agents.signal_thresholds()
    DateTime.add(last_signal_at, minutes * 60 + 1, :second)
  end

  @doc """
  Deletes every session row whose `last_signal_at` is older than the Silent
  threshold and returns `{:ok, count}`. A row exactly at the threshold is
  kept. Each deleted row broadcasts `:session_swept` on its board.
  `opts[:now]` sets the time the threshold is measured from.
  """
  @spec sweep_stale(keyword()) :: {:ok, non_neg_integer()}
  def sweep_stale(opts \\ []) do
    cutoff = opts |> Keyword.get_lazy(:now, &DateTime.utc_now/0) |> cutoff()

    from(s in AgentSession, where: s.last_signal_at < ^cutoff)
    |> delete_and_broadcast(:session_swept)
  end

  defp new_session(%ApiToken{} = token) do
    %AgentSession{api_token_id: token.id, board_id: token.board_id, owner_id: token.user_id}
  end

  defp signal_attrs(attrs, now) do
    attrs
    |> Map.new(fn {key, value} -> {to_string(key), value} end)
    |> Map.take(@signal_fields)
    |> then(&Map.merge(@empty_signal, &1))
    |> Map.put("last_signal_at", now)
  end

  defp write_signal(token, changeset, attrs, now) do
    Repo.transaction(fn ->
      lock_token!(token.id)

      # The changeset's agent name, sanitized as it is stored, never the raw
      # signal field (a NUL byte would fail the query).
      if claim_held?(token, Ecto.Changeset.get_field(changeset, :agent_name), now) do
        rows =
          from(s in AgentSession,
            where: s.api_token_id == ^token.id and s.session_key == ^attrs["session_key"]
          )

        {:ignored, delete_rows(rows)}
      else
        AgentSession
        |> Repo.get_by(api_token_id: token.id, session_key: attrs["session_key"])
        |> write_session(token, changeset, attrs, cutoff(now))
      end
    end)
  end

  # Whether the agent the signal names holds a live claim on a task in Doing on
  # the token's board: the task is assigned to the token's owner, claimed by the
  # same agent (`same_agent?/2`), and its claim has not expired. A task waiting in
  # Review is not counted, so an agent waiting for its review still shows as
  # between tasks.
  defp claim_held?(_token, nil, _now), do: false

  defp claim_held?(%ApiToken{board_id: board_id, user_id: user_id}, agent_name, now) do
    from(t in Task,
      join: c in assoc(t, :column),
      as: :column,
      where:
        c.board_id == ^board_id and t.assigned_to_id == ^user_id and
          not is_nil(t.claimed_by_agent) and t.claim_expires_at > ^now and
          is_nil(t.archived_at),
      select: t.claimed_by_agent
    )
    |> where(^Columns.name_matches(:column, ["Doing"]))
    |> Repo.all()
    |> Enum.any?(&same_agent?(&1, agent_name))
  end

  # The `rows` stored under any of the agent's names. A row that names no agent
  # is nobody's.
  defp under_same_agent(rows, agent_name) do
    ids =
      from(s in rows, where: not is_nil(s.agent_name), select: {s.id, s.agent_name})
      |> Repo.all()
      |> Enum.filter(fn {_id, name} -> same_agent?(name, agent_name) end)
      |> Enum.map(&elem(&1, 0))

    from(s in AgentSession, where: s.id in ^ids)
  end

  # A subagent and its parent are one agent, as the wall counts them.
  defp same_agent?(name, other), do: Rollup.parent_name(name) == Rollup.parent_name(other)

  defp lock_token!(token_id) do
    from(t in ApiToken, where: t.id == ^token_id, select: t.id, lock: "FOR UPDATE")
    |> Repo.one()
    |> case do
      nil -> Repo.rollback(:token_not_found)
      _id -> :ok
    end
  end

  defp write_session(nil, token, changeset, attrs, cutoff) do
    within_cap!(token, attrs, cutoff)
    {:inserted, Repo.insert!(changeset)}
  end

  defp write_session(%AgentSession{} = existing, token, _changeset, attrs, cutoff) do
    kind = if live?(existing, cutoff), do: :updated, else: :inserted
    if kind == :inserted, do: within_cap!(token, attrs, cutoff)

    {kind, existing |> AgentSession.changeset(attrs) |> Repo.update!()}
  end

  defp within_cap!(token, attrs, cutoff) do
    live_others =
      from(s in AgentSession,
        where:
          s.api_token_id == ^token.id and s.session_key != ^attrs["session_key"] and
            s.last_signal_at >= ^cutoff,
        select: count(s.id)
      )
      |> Repo.one()

    if live_others >= @max_live_sessions, do: Repo.rollback(:too_many_sessions), else: :ok
  end

  defp after_write({:ok, {:inserted, session}}) do
    Broadcaster.broadcast_session_event(session.board_id, :session_started, session.agent_name)
    {:ok, :inserted, session}
  end

  defp after_write({:ok, {:updated, session}}), do: {:ok, :updated, session}

  defp after_write({:ok, {:ignored, deleted}}) do
    {:ok, _count} = broadcast_deleted(deleted, :session_ended)
    {:ok, :ignored, nil}
  end

  defp after_write({:error, reason}), do: {:error, reason}

  defp delete_and_broadcast(query, kind) do
    query |> delete_rows() |> broadcast_deleted(kind)
  end

  # Locks the token rows `tokens` selects (in id order, so two lockers never
  # deadlock), then deletes the rows of the query `rows` returns, called under the
  # lock; the broadcasts go out after the commit.
  defp locked_delete(tokens, rows, kind) do
    {:ok, deleted} =
      Repo.transaction(fn ->
        from(t in tokens, select: t.id, order_by: t.id, lock: "FOR UPDATE") |> Repo.all()
        delete_rows(rows.())
      end)

    broadcast_deleted(deleted, kind)
  end

  defp delete_rows(query) do
    from(s in query, select: %{board_id: s.board_id, agent_name: s.agent_name})
    |> Repo.delete_all()
  end

  defp broadcast_deleted({count, rows}, kind) do
    Enum.each(rows, fn row ->
      AfterCommit.defer(fn ->
        Broadcaster.broadcast_session_event(row.board_id, kind, row.agent_name)
      end)
    end)

    {:ok, count}
  end

  defp live?(%AgentSession{last_signal_at: at}, cutoff), do: DateTime.compare(at, cutoff) != :lt

  defp cutoff(%DateTime{} = now) do
    %{silent_minutes: minutes} = Agents.signal_thresholds()
    DateTime.add(now, -minutes * 60, :second)
  end
end
