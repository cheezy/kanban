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
      after a successful claim: the session key does not reach the claim, so
      all of the token's rows go, and a session still between tasks signals
      again within a minute.
    * `sweep_stale/1` deletes rows past the Silent threshold;
      `Kanban.AgentActivity.Retention` runs it from the Oban crontab.

  A row is live while its `last_signal_at` is no older than the Silent
  threshold (`Kanban.Agents.signal_thresholds/0`): a row exactly at the
  threshold is still live, as in the roster. Every query is keyed by the
  token, and the token, board and owner of a row come from the authenticated
  token, never from the signal, so one token can never create, update or end
  another token's rows.

  A board broadcast (`Kanban.Tasks.Broadcaster.broadcast_session_event/3`)
  goes out when a row is inserted, ended by a claim or swept, and never when a
  repeated signal updates one (section 15).
  """

  import Ecto.Query, only: [from: 2, where: 3]

  alias Kanban.AgentActivity.AgentSession
  alias Kanban.Agents
  alias Kanban.ApiTokens.ApiToken
  alias Kanban.Repo
  alias Kanban.Tasks.Broadcaster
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

  The token's row is locked for the write, so concurrent signals of one token
  are serialised: two first signals of one key leave one row, and the cap
  cannot be raced past.
  """
  @spec record_signal(Ecto.Schema.t(), map(), keyword()) ::
          {:ok, :inserted | :updated, AgentSession.t()}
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
      |> write_signal(changeset, attrs, cutoff(now))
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
  Another token's rows are never touched.
  """
  @spec end_for_token(Ecto.Schema.t() | integer()) :: {:ok, non_neg_integer()}
  def end_for_token(%ApiToken{id: id}), do: end_for_token(id)

  def end_for_token(token_id) when is_integer(token_id) do
    from(s in AgentSession, where: s.api_token_id == ^token_id)
    |> delete_and_broadcast(:session_ended)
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

  defp write_signal(token, changeset, attrs, cutoff) do
    Repo.transaction(fn ->
      lock_token!(token.id)

      AgentSession
      |> Repo.get_by(api_token_id: token.id, session_key: attrs["session_key"])
      |> write_session(token, changeset, attrs, cutoff)
    end)
  end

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
  defp after_write({:error, reason}), do: {:error, reason}

  defp delete_and_broadcast(query, kind) do
    {count, rows} =
      from(s in query, select: %{board_id: s.board_id, agent_name: s.agent_name})
      |> Repo.delete_all()

    Enum.each(rows, &Broadcaster.broadcast_session_event(&1.board_id, kind, &1.agent_name))
    {:ok, count}
  end

  defp live?(%AgentSession{last_signal_at: at}, cutoff), do: DateTime.compare(at, cutoff) != :lt

  defp cutoff(%DateTime{} = now) do
    %{silent_minutes: minutes} = Agents.signal_thresholds()
    DateTime.add(now, -minutes * 60, :second)
  end
end
