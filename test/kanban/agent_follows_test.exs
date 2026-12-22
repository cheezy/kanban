defmodule Kanban.AgentFollowsTest do
  @moduledoc """
  The agents a user follows (W3306): what may be followed, the cap, and the
  identity rows are kept under.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.AgentSessionsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts
  alias Kanban.Accounts.Scope
  alias Kanban.AgentFollows
  alias Kanban.AgentFollows.AgentFollow
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns
  alias Kanban.Tasks
  alias Kanban.Tasks.Task

  @agent "Claude Opus 5.5"

  setup do
    owner = user_fixture()
    {board, ready} = board_with_ready(owner)

    %{
      owner: owner,
      scope: Scope.for_user(owner),
      board: board,
      ready: ready,
      id: {@agent, to_string(owner.id)}
    }
  end

  defp board_with_ready(owner) do
    board = ai_optimized_board_fixture(owner)
    {board, board |> Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))}
  end

  # A claimed task is what makes `agent` visible to the board's members.
  defp claim(ctx, agent \\ @agent) do
    task = task_fixture(ctx.ready)

    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], ctx.owner, ctx.board.id, task.identifier, agent)

    claimed
  end

  # An agent of someone else's, on a board `ctx.owner` is not a member of.
  defp foreign_agent(agent) do
    other = user_fixture()
    {board, ready} = board_with_ready(other)
    claim(%{owner: other, board: board, ready: ready}, agent)

    %{owner: other, board: board, id: {agent, to_string(other.id)}}
  end

  defp give_access(user, board),
    do: Repo.insert!(%BoardUser{board_id: board.id, user_id: user.id, access: :read_only})

  defp insert_follow(user, {name, owner_key}),
    do: Repo.insert!(%AgentFollow{user_id: user.id, agent_name: name, owner_key: owner_key})

  defp fill_follows(user, count) do
    now = DateTime.utc_now()

    rows =
      for n <- 1..count do
        %{user_id: user.id, agent_name: "Bot #{n}", owner_key: "none", inserted_at: now}
      end

    {^count, _} = Repo.insert_all(AgentFollow, rows)
  end

  defp followed(scope),
    do: scope |> AgentFollows.list_for_user() |> Enum.map(&{&1.agent_name, &1.owner_key})

  test "AgentFollows follow and unfollow are idempotent", ctx do
    claim(ctx)

    refute AgentFollows.following?(ctx.scope, ctx.id)
    assert AgentFollows.follow(ctx.scope, ctx.id) == :ok
    assert AgentFollows.follow(ctx.scope, ctx.id) == :ok
    assert AgentFollows.following?(ctx.scope, ctx.id)
    assert followed(ctx.scope) == [ctx.id]

    assert AgentFollows.unfollow(ctx.scope, ctx.id) == :ok
    assert AgentFollows.unfollow(ctx.scope, ctx.id) == :ok
    refute AgentFollows.following?(ctx.scope, ctx.id)
    assert followed(ctx.scope) == []
  end

  test "AgentFollows refuses an agent the member cannot see", ctx do
    hidden = foreign_agent("Hidden Bot")

    assert AgentFollows.follow(ctx.scope, hidden.id) == {:error, :not_found}

    assert AgentFollows.follow(ctx.scope, {"No Such Bot", elem(hidden.id, 1)}) ==
             {:error, :not_found}

    assert followed(ctx.scope) == []

    give_access(ctx.owner, hidden.board)
    assert AgentFollows.follow(ctx.scope, hidden.id) == :ok
  end

  test "a follow outlives lost access, and can still be removed", ctx do
    hidden = foreign_agent("Hidden Bot")
    access = give_access(ctx.owner, hidden.board)
    :ok = AgentFollows.follow(ctx.scope, hidden.id)

    Repo.delete!(access)

    assert AgentFollows.follow(ctx.scope, hidden.id) == {:error, :not_found}
    assert AgentFollows.following?(ctx.scope, hidden.id)
    assert AgentFollows.unfollow(ctx.scope, hidden.id) == :ok
    assert followed(ctx.scope) == []
  end

  test "an agent between tasks can be followed", ctx do
    ctx.owner
    |> session_token_fixture(ctx.board)
    |> live_session_fixture(%{agent_name: @agent, activity: "after_goal"})

    assert AgentFollows.follow(ctx.scope, ctx.id) == :ok
  end

  test "work with no owner is followed under the none key", ctx do
    task = task_fixture(ctx.ready)

    Task
    |> where([t], t.id == ^task.id)
    |> Repo.update_all(
      set: [
        status: :completed,
        completed_at: DateTime.utc_now(:second),
        completed_by_agent: @agent,
        completed_by_id: nil,
        assigned_to_id: nil
      ]
    )

    assert AgentFollows.follow(ctx.scope, {@agent, "none"}) == :ok
    assert AgentFollows.follow(ctx.scope, ctx.id) == {:error, :not_found}
    assert followed(ctx.scope) == [{@agent, "none"}]
  end

  test "two owners' agents with one name are followed apart", ctx do
    claim(ctx)
    other = foreign_agent(@agent)
    give_access(ctx.owner, other.board)

    :ok = AgentFollows.follow(ctx.scope, ctx.id)

    refute AgentFollows.following?(ctx.scope, other.id)
    assert AgentFollows.followers_of(other.id) == []

    :ok = AgentFollows.follow(ctx.scope, other.id)
    :ok = AgentFollows.unfollow(ctx.scope, ctx.id)

    assert followed(ctx.scope) == [other.id]
  end

  test "AgentFollows stores a subagent follow under its base name", ctx do
    claim(ctx, "#{@agent} (stride:task-runner)")
    sub = {"#{@agent} (stride:task-explorer)", to_string(ctx.owner.id)}

    assert AgentFollows.follow(ctx.scope, sub) == :ok

    assert followed(ctx.scope) == [ctx.id]
    assert AgentFollows.following?(ctx.scope, sub)
    assert AgentFollows.following?(ctx.scope, ctx.id)
    assert AgentFollows.followers_of(sub) == [ctx.owner.id]

    assert AgentFollows.unfollow(ctx.scope, sub) == :ok
    assert followed(ctx.scope) == []
  end

  test "AgentFollows refuses the 101st follow", ctx do
    claim(ctx)
    claim(ctx, "Codex")
    fill_follows(ctx.owner, AgentFollows.max_follows() - 1)

    assert AgentFollows.max_follows() == 100
    assert AgentFollows.follow(ctx.scope, ctx.id) == :ok

    assert AgentFollows.follow(ctx.scope, {"Codex", elem(ctx.id, 1)}) ==
             {:error, :too_many_follows}

    assert length(followed(ctx.scope)) == 100

    # Following again what is already followed is not a new follow.
    assert AgentFollows.follow(ctx.scope, ctx.id) == :ok
  end

  test "the cap counts one user's follows only", ctx do
    claim(ctx)
    fill_follows(user_fixture(), AgentFollows.max_follows())

    assert AgentFollows.follow(ctx.scope, ctx.id) == :ok
  end

  test "AgentFollows follow with an empty agent name is refused", ctx do
    for name <- ["", "   "] do
      identity = {name, elem(ctx.id, 1)}

      assert AgentFollows.follow(ctx.scope, identity) == {:error, :not_found}
      assert followed(ctx.scope) == []

      # Even a blank row written past the context is never read back by name.
      row = insert_follow(ctx.owner, identity)
      refute AgentFollows.following?(ctx.scope, identity)
      assert AgentFollows.followers_of(identity) == []
      Repo.delete!(row)
    end
  end

  test "a name of 255 characters is followed and a longer one is refused", ctx do
    name = String.duplicate("é", 255)
    claim(ctx, name)

    assert AgentFollows.follow(ctx.scope, {name, elem(ctx.id, 1)}) == :ok
    assert followed(ctx.scope) == [{name, elem(ctx.id, 1)}]

    # Its base name is a visible agent's, but no agent has so long a name.
    claim(ctx, "Bot")
    long = "Bot (" <> String.duplicate("x", 255) <> ")"

    assert AgentFollows.follow(ctx.scope, {long, elem(ctx.id, 1)}) == {:error, :not_found}
  end

  test "an identity no agent can have reaches no query and raises nothing", ctx do
    key = elem(ctx.id, 1)

    bad = [
      {<<"bad", 0>>, key},
      {<<"bad", 0xFF>>, key},
      {@agent, <<"1", 0>>},
      {@agent, "01"},
      {@agent, "abc"},
      {@agent, ""},
      {nil, key},
      {@agent, nil},
      {42, key},
      {@agent, 42},
      @agent,
      nil
    ]

    for identity <- bad do
      assert AgentFollows.follow(ctx.scope, identity) == {:error, :not_found}
      assert AgentFollows.unfollow(ctx.scope, identity) == :ok
      refute AgentFollows.following?(ctx.scope, identity)
      assert AgentFollows.followers_of(identity) == []
    end
  end

  test "AgentFollows followers_of returns followers of one identity", ctx do
    second = user_fixture()

    insert_follow(second, ctx.id)
    insert_follow(ctx.owner, ctx.id)
    insert_follow(user_fixture(), {@agent, "none"})
    insert_follow(user_fixture(), {"Codex", elem(ctx.id, 1)})

    assert AgentFollows.followers_of(ctx.id) == Enum.sort([ctx.owner.id, second.id])
  end

  test "list_for_user returns only the user's follows, by name then owner", ctx do
    insert_follow(ctx.owner, {"Zed", "none"})
    insert_follow(ctx.owner, {"Ada", "none"})
    insert_follow(ctx.owner, {"Ada", "1"})
    insert_follow(user_fixture(), {"Other", "none"})

    assert followed(ctx.scope) == [{"Ada", "1"}, {"Ada", "none"}, {"Zed", "none"}]
  end

  # The sandbox gives both callers one connection, so they run one at a time.
  test "Two concurrent follows of one agent by one user leave one row", ctx do
    claim(ctx)

    results =
      1..2
      |> Enum.map(fn _ -> Elixir.Task.async(fn -> AgentFollows.follow(ctx.scope, ctx.id) end) end)
      |> Elixir.Task.await_many(30_000)

    assert results == [:ok, :ok]
    assert followed(ctx.scope) == [ctx.id]
  end

  test "Deleting a user removes their follows", ctx do
    leaver = user_fixture()
    insert_follow(leaver, ctx.id)
    insert_follow(ctx.owner, ctx.id)

    assert {:ok, _user} = Accounts.delete_user(leaver, admin_fixture())

    assert AgentFollows.followers_of(ctx.id) == [ctx.owner.id]
    assert Repo.aggregate(AgentFollow, :count) == 1
  end
end
