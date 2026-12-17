defmodule Kanban.AgentSessionsFixtures do
  @moduledoc """
  Live agent sessions between tasks (`Kanban.AgentActivity.Sessions`) for the
  roster tests: an API token for a user on a board, and a signal from it.
  """

  alias Kanban.AgentActivity.Sessions
  alias Kanban.ApiTokens

  @doc "An API token `user` owns on `board`."
  def session_token_fixture(user, board) do
    {:ok, {token, _plain}} =
      ApiTokens.create_api_token(user, board, %{name: "t#{System.unique_integer([:positive])}"})

    token
  end

  @doc """
  Records a live session for `token` and returns it. `attrs` may set
  `:agent_name`, `:activity` and `:session_key` (a fresh key by default);
  `opts[:now]` sets the signal time.
  """
  def live_session_fixture(token, attrs \\ %{}, opts \\ []) do
    attrs = Map.put_new_lazy(attrs, :session_key, &session_key/0)
    {:ok, _kind, session} = Sessions.record_signal(token, attrs, opts)
    session
  end

  @doc "A fresh 64-character lowercase hex session key."
  def session_key do
    :sha256
    |> :crypto.hash("key-#{System.unique_integer([:positive])}")
    |> Base.encode16(case: :lower)
  end

  @doc "The Silent threshold in seconds (`Kanban.Agents.signal_thresholds/0`)."
  def silent_seconds, do: Kanban.Agents.signal_thresholds().silent_minutes * 60
end
