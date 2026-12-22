defmodule Kanban.AgentFollows do
  @moduledoc """
  The agents a user follows (Live Agent View design, section 9).

  An agent is `{name, owner_key}`, its identity in `Kanban.Agents.Agent`: two
  people's agents with one name are two agents. A subagent rolls up to its
  parent (`Kanban.Agents.Rollup`), so every function here reads a subagent's
  identity as its parent's.

  A follow stores no board, since an agent spans boards. `follow/2` checks
  that the user can see the agent, by the rule `/agents/live/:agent_key` uses
  (`Kanban.Agents.LivePanel.build/3`): a dormant agent cannot be followed, one
  between tasks can. A follow outlives the access it was made with, and can
  always be removed.

  Follows are live view data, so neither the workspace export nor the account
  export holds them (section 16.4).
  """
  import Ecto.Query

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.AgentFollows.AgentFollow
  alias Kanban.Agents.LivePanel
  alias Kanban.Agents.Rollup
  alias Kanban.Repo

  @max_follows 100

  @type identity :: {name :: String.t(), owner_key :: String.t()}

  @doc "The most agents one user can follow."
  @spec max_follows() :: pos_integer()
  def max_follows, do: @max_follows

  @doc """
  Follows the agent `identity` for the scope's user. Following an agent twice
  changes nothing.

  Returns `{:error, :not_found}` for an agent the user cannot see, whether or
  not it exists, and for an identity no agent can have. Returns
  `{:error, :too_many_follows}` when the user already follows
  `max_follows/0` other agents.
  """
  @spec follow(Scope.t(), identity()) :: :ok | {:error, :not_found | :too_many_follows}
  def follow(%Scope{user: %User{id: user_id}} = scope, identity) do
    with {:ok, rolled} <- normalize(identity),
         {:ok, _panel} <- LivePanel.build(scope, rolled),
         {:ok, _follow} <- Repo.transact(fn -> insert_within_cap(user_id, rolled) end) do
      :ok
    else
      {:error, :too_many_follows} -> {:error, :too_many_follows}
      _refused -> {:error, :not_found}
    end
  end

  @doc """
  Stops following `identity`. It needs no sight of the agent, so a follow can
  be removed after the access it was made with is gone.
  """
  @spec unfollow(Scope.t(), identity()) :: :ok
  def unfollow(%Scope{user: %User{id: user_id}}, identity) do
    with {:ok, rolled} <- normalize(identity) do
      user_id |> follow_query(rolled) |> Repo.delete_all()
    end

    :ok
  end

  @doc "Whether the scope's user follows `identity`."
  @spec following?(Scope.t(), identity()) :: boolean()
  def following?(%Scope{user: %User{id: user_id}}, identity) do
    case normalize(identity) do
      {:ok, rolled} -> user_id |> follow_query(rolled) |> Repo.exists?()
      :error -> false
    end
  end

  @doc "The scope user's follows, by agent name and then owner key."
  @spec list_for_user(Scope.t()) :: [AgentFollow.t()]
  def list_for_user(%Scope{user: %User{id: user_id}}) do
    AgentFollow
    |> where([f], f.user_id == ^user_id)
    |> order_by([f], [f.agent_name, f.owner_key])
    |> Repo.all()
  end

  @doc """
  The ids of the users following `identity`, in one query.

  It applies no access rule: a user who has since lost sight of the agent is
  still listed. A sender must drop such users itself, as
  `Kanban.Notifications` drops those who are not members of an event's board.
  """
  @spec followers_of(identity()) :: [integer()]
  def followers_of(identity) do
    case normalize(identity) do
      {:ok, {name, owner_key}} ->
        AgentFollow
        |> where([f], f.agent_name == ^name and f.owner_key == ^owner_key)
        |> order_by([f], f.user_id)
        |> select([f], f.user_id)
        |> Repo.all()

      :error ->
        []
    end
  end

  # The identity follows are stored and read under, or `:error` for one no row
  # can hold, so such text never reaches a query. `Rollup` reads the name as
  # UTF-8, so it comes after the changeset's checks.
  defp normalize({name, owner_key}) do
    changeset =
      AgentFollow.changeset(%AgentFollow{user_id: 0}, %{
        agent_name: name,
        owner_key: owner_key
      })

    if changeset.valid?,
      do: {:ok, Rollup.rolled_identity({name, owner_key})},
      else: :error
  end

  defp normalize(_identity), do: :error

  defp follow_query(user_id, {name, owner_key}) do
    where(
      AgentFollow,
      [f],
      f.user_id == ^user_id and f.agent_name == ^name and f.owner_key == ^owner_key
    )
  end

  # The lock on the user's row serialises that user's follows, so two new ones
  # cannot both take the last place under the cap. An existing follow is
  # returned before the cap, so following again at the cap still succeeds.
  defp insert_within_cap(user_id, {name, owner_key} = identity) do
    lock_user(user_id)

    with nil <- user_id |> follow_query(identity) |> Repo.one(),
         true <- count_for(user_id) < @max_follows do
      %AgentFollow{user_id: user_id}
      |> AgentFollow.changeset(%{agent_name: name, owner_key: owner_key})
      |> Repo.insert(
        on_conflict: :nothing,
        conflict_target: [:user_id, :agent_name, :owner_key]
      )
    else
      %AgentFollow{} = follow -> {:ok, follow}
      false -> {:error, :too_many_follows}
    end
  end

  defp lock_user(user_id) do
    User
    |> where([u], u.id == ^user_id)
    |> select([u], u.id)
    |> lock("FOR NO KEY UPDATE")
    |> Repo.one()
  end

  defp count_for(user_id) do
    AgentFollow |> where([f], f.user_id == ^user_id) |> Repo.aggregate(:count)
  end
end
