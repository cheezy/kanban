defmodule Kanban.Agents.LiveRosterTest do
  @moduledoc """
  The reads and roster `/agents` and an agent's own panel share, and the two
  scoped reads the panel adds (W3287).
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.AgentActivityFixtures
  import Kanban.AgentSessionsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.Agents
  alias Kanban.Agents.LivePanel
  alias Kanban.Agents.LiveRoster
  alias Kanban.Agents.Queries
  alias Kanban.Agents.TaskStep
  alias Kanban.Columns

  setup do
    owner = user_fixture()
    board = ai_optimized_board_fixture(owner)

    %{
      owner: owner,
      scope: Scope.for_user(owner),
      board: board,
      cols: board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    }
  end

  defp stranger_scope, do: Scope.for_user(user_fixture())

  defp hold(ctx, name),
    do: ctx.cols["Doing"] |> task_fixture() |> claim_task_fixture(name, ctx.owner)

  describe "fetch/2 and agents/2" do
    test "roll up subagents, add sessions between tasks and drop dormant agents", ctx do
      held = hold(ctx, "P (a)")
      activity_event_fixture(held, %{step: "planner", state: "started", reason: nil})

      ctx.owner
      |> session_token_fixture(ctx.board)
      |> live_session_fixture(%{agent_name: "S", activity: "after_goal"})

      old = DateTime.utc_now(:second) |> DateTime.add(-30, :day)

      ctx.cols["Done"]
      |> task_fixture(%{created_by_agent: "Ghost"})
      |> Ecto.Changeset.change(inserted_at: DateTime.to_naive(old), completed_at: old)
      |> Repo.update!()

      sets = LiveRoster.fetch(ctx.scope)
      assert %{step: "planner"} = sets.claims |> TaskStep.states() |> Map.fetch!(held.id)
      assert [_] = sets.sessions

      agents = LiveRoster.agents(sets, "Etc/UTC")
      assert agents |> Enum.map(& &1.name) |> Enum.sort() == ["P", "S"]
      assert %{via: ["a"], status: :working} = Enum.find(agents, &(&1.name == "P"))
    end

    test "fetch/2 reads one board when given one, and only boards the user can see", ctx do
      other_board = ai_optimized_board_fixture(ctx.owner)
      hold(ctx, "P")

      assert [_] = LiveRoster.fetch(ctx.scope, ctx.board.id).roster_tasks
      assert LiveRoster.fetch(ctx.scope, other_board.id) == LiveRoster.empty()
      assert LiveRoster.fetch(stranger_scope()) == LiveRoster.empty()
    end

    test "keep_boards/2 leaves what a read of those boards alone gives", ctx do
      other_board = ai_optimized_board_fixture(ctx.owner)
      other_cols = other_board |> Columns.list_columns() |> Map.new(&{&1.name, &1})

      for {board, cols, name} <- [{ctx.board, ctx.cols, "A"}, {other_board, other_cols, "B"}] do
        held = hold(%{ctx | cols: cols}, name)
        activity_event_fixture(held, %{step: "planner", state: "started", reason: nil})
        ctx.owner |> session_token_fixture(board) |> live_session_fixture(%{agent_name: name})
      end

      sets = LiveRoster.fetch(ctx.scope)
      one = LiveRoster.fetch(ctx.scope, ctx.board.id)
      assert map_size(sets.claims) == 2
      assert [_] = one.sessions

      assert LiveRoster.keep_boards(sets, MapSet.new([ctx.board.id])) == one
      assert LiveRoster.keep_boards(sets, MapSet.new([ctx.board.id, other_board.id])) == sets
      assert LiveRoster.keep_boards(sets, MapSet.new()) == LiveRoster.empty()
    end

    test "agents on a board outside the plan add no claim data and are not listed", ctx do
      locked = ai_optimized_board_fixture(ctx.owner)
      locked_cols = locked |> Columns.list_columns() |> Map.new(&{&1.name, &1})

      [open_task, _locked_task] =
        for {cols, name} <- [{ctx.cols, "Open"}, {locked_cols, "Locked"}] do
          held = hold(%{ctx | cols: cols}, name)
          activity_event_fixture(held, %{step: "planner", state: "started", reason: nil})
          held
        end

      # What the app roster does with the boards the plan unlocks.
      sets =
        %{LiveRoster.fetch(ctx.scope) | claims: %{}}
        |> LiveRoster.keep_boards(MapSet.new([ctx.board.id]))
        |> then(&LiveRoster.read_claims(ctx.scope, &1))

      assert Map.keys(sets.claims) == [open_task.id]
      assert [%{name: "Open"}] = LiveRoster.agents(sets, "Etc/UTC")
    end

    test "read_claims/2 gives no claim of a task the user cannot see", ctx do
      hold(ctx, "P")
      sets = LiveRoster.fetch(ctx.scope)

      assert map_size(sets.claims) == 1
      assert LiveRoster.read_claims(stranger_scope(), sets).claims == %{}
      assert LiveRoster.read_claims(ctx.scope, LiveRoster.empty()) == LiveRoster.empty()
    end

    test "empty/0 has no agents" do
      assert LiveRoster.agents(LiveRoster.empty(), "Etc/UTC") == []
    end
  end

  describe "agent/3, agents/3 and only/2" do
    # Agents whose tasks meet: subagents, a task one claims and another completes, one
    # name under two owners, a session between tasks and a failed hook.
    setup ctx do
      colleague = user_fixture()
      done = ctx.cols["Done"]
      at = DateTime.utc_now(:second)

      failing = hold(ctx, "P (a)")
      activity_event_fixture(failing, %{step: "planner", state: "started", reason: nil})

      activity_event_fixture(failing, %{
        step: "after_doing",
        state: "failed",
        attempt: 1,
        failed_command: "mix test",
        reason: nil,
        reason_code: nil
      })

      hold(ctx, "Q")
      ctx.cols["Doing"] |> task_fixture() |> claim_task_fixture("Q", colleague)

      for {creator, claimer, completer, owner} <- [
            {"P", "P (b)", "Q", ctx.owner},
            {"Q", "S", "S", ctx.owner},
            {"P", nil, "R (a)", colleague},
            {nil, nil, "R", ctx.owner}
          ] do
        done
        |> task_fixture()
        |> Ecto.Changeset.change(
          created_by_agent: creator,
          claimed_by_agent: claimer,
          completed_by_agent: completer,
          completed_by_id: owner.id,
          completed_at: at,
          status: :completed
        )
        |> Repo.update!()
      end

      for name <- ["S", "T"] do
        ctx.owner |> session_token_fixture(ctx.board) |> live_session_fixture(%{agent_name: name})
      end

      %{sets: LiveRoster.fetch(ctx.scope)}
    end

    defp identity(agent), do: {agent.name, agent.owner_key}

    test "agent/3 gives each agent exactly as agents/2 does", %{sets: sets} do
      agents = LiveRoster.agents(sets, "Etc/UTC")
      assert agents |> Enum.map(& &1.name) |> Enum.uniq() |> Enum.sort() == ~w(P Q R S T)
      assert Enum.count(agents, &(&1.name == "Q" and &1.status == :working)) == 2
      assert agents |> Enum.map(&identity/1) |> Enum.uniq() |> length() == length(agents)

      for agent <- agents,
          do: assert(LiveRoster.agent(sets, "Etc/UTC", identity(agent)) == agent)
    end

    test "agents/3 gives those agents exactly as agents/2 does, and no other", %{sets: sets} do
      agents = LiveRoster.agents(sets, "Etc/UTC")

      # Two owners of one name, one agent of another, and one that is not there.
      wanted = Enum.filter(agents, &(&1.name in ~w(Q T)))
      assert length(wanted) >= 3
      identities = [{"Nobody", "1"} | Enum.map(wanted, &identity/1)]

      some = LiveRoster.agents(sets, "Etc/UTC", identities)
      assert Enum.sort_by(some, &identity/1) == Enum.sort_by(wanted, &identity/1)
      assert LiveRoster.agents(sets, "Etc/UTC", []) == []
    end

    test "agent/3 is nil for a name or an owner the roster does not have", %{sets: sets} do
      assert LiveRoster.agent(sets, "Etc/UTC", {"Nobody", "1"}) == nil
      assert LiveRoster.agent(sets, "Etc/UTC", {"P", "nobody"}) == nil
      assert LiveRoster.agent(LiveRoster.empty(), "Etc/UTC", {"P", "1"}) == nil
    end

    test "only/2 keeps the agents' tasks, their claims and their own sessions", ctx do
      %{sets: sets} = ctx
      p = LiveRoster.only(sets, [{"P", to_string(ctx.owner.id)}])

      assert length(p.roster_tasks) == 3
      assert map_size(p.claims) == 1
      assert p.sessions == []

      s = LiveRoster.only(sets, [{"S", to_string(ctx.owner.id)}])
      assert [%{claimed_by_agent: "S"}] = s.roster_tasks
      assert s.claims == %{}
      assert [%{agent_name: "S"}] = s.sessions
    end
  end

  describe "Queries.fetch_task/2" do
    test "gives one task in the shape fetch_tasks/1 does", ctx do
      task = hold(ctx, "P")

      assert [listed] = Agents.fetch_tasks(scope: ctx.scope)
      assert Queries.fetch_task(ctx.scope, task.id) == listed
    end

    test "is nil for a goal, a missing task and one the user cannot see", ctx do
      goal = task_fixture(ctx.cols["Ready"], %{type: :goal})
      task = hold(ctx, "P")

      assert Queries.fetch_task(ctx.scope, goal.id) == nil
      assert Queries.fetch_task(ctx.scope, 0) == nil
      assert Queries.fetch_task(stranger_scope(), task.id) == nil
    end

    test "refuses a scope with no user, which the board filter would let through", ctx do
      task = hold(ctx, "P")

      for scope <- [%Scope{user: nil}, nil] do
        assert_raise FunctionClauseError, fn -> Queries.fetch_task(scope, task.id) end
      end
    end
  end

  describe "LivePanel.Queries" do
    test "details/2 and goals/2 read only what the user can see", ctx do
      goal = task_fixture(ctx.cols["Ready"], %{type: :goal, title: "G"})

      task =
        task_fixture(ctx.cols["Ready"], %{
          complexity: :small,
          key_files: [%{file_path: "lib/a.ex", note: "n", position: 0}]
        })

      ids = [goal.id, task.id]
      id = task.id
      board_id = ctx.cols["Ready"].board_id

      assert %{^id => %{board_id: ^board_id, complexity: :small, key_file_count: 1}} =
               details = LivePanel.Queries.details(ctx.scope, ids)

      assert Map.keys(details) == [task.id]

      assert LivePanel.Queries.goals(ctx.scope, ids) ==
               %{
                 goal.id => %{
                   id: goal.id,
                   board_id: board_id,
                   identifier: goal.identifier,
                   title: "G"
                 }
               }

      stranger = stranger_scope()
      assert LivePanel.Queries.details(stranger, ids) == %{}
      assert LivePanel.Queries.goals(stranger, ids) == %{}

      for read <- [&LivePanel.Queries.details/2, &LivePanel.Queries.goals/2] do
        assert_raise FunctionClauseError, fn -> read.(%Scope{user: nil}, ids) end
      end
    end

    test "details/2 counts no key files for a task with none", ctx do
      task = task_fixture(ctx.cols["Ready"])

      for key_files <- [nil, []] do
        Repo.query!("UPDATE tasks SET key_files = $1 WHERE id = $2", [key_files, task.id])

        assert %{key_file_count: 0} = LivePanel.Queries.details(ctx.scope, [task.id])[task.id]
      end
    end
  end

  describe "Agents.Queries order" do
    setup ctx do
      ids = for _ <- 1..4, do: hold(ctx, "P").id
      %{ids: ids, newest_first: Enum.reverse(ids)}
    end

    for read <- [:fetch_tasks, :fetch_current_claims] do
      test "#{read}/1 puts tasks updated in the same second newest first", ctx do
        # Touched one at a time and out of order, so neither the rows' order on
        # disk nor their insertion order is the expected one.
        [a, b, c, d] = ctx.ids
        for id <- [c, a, d, b], do: touch(id, ~N[2026-12-01 10:00:00])

        assert read_ids(unquote(read), ctx.scope) == ctx.newest_first
      end

      test "#{read}/1 puts the last updated task first whatever its id", ctx do
        for id <- ctx.ids, do: touch(id, ~N[2026-12-01 10:00:00])
        touch(hd(ctx.ids), ~N[2026-12-01 10:00:01])

        assert read_ids(unquote(read), ctx.scope) ==
                 [hd(ctx.ids) | ctx.newest_first -- [hd(ctx.ids)]]
      end
    end

    defp touch(id, at),
      do: Repo.query!("UPDATE tasks SET updated_at = $1 WHERE id = $2", [at, id])

    defp read_ids(read, scope),
      do: Kanban.Agents.Queries |> apply(read, [[scope: scope]]) |> Enum.map(& &1.id)
  end

  describe "AgentActivity.list_for_tasks/2" do
    test "groups each task's events oldest first, as list_for_task/2 reads them", ctx do
      [first, second, none] = for _ <- 1..3, do: hold(ctx, "P")
      now = DateTime.utc_now()
      later = activity_event_fixture(first, %{occurred_at: now})
      earlier = activity_event_fixture(first, %{occurred_at: DateTime.add(now, -60)})
      other = activity_event_fixture(second)

      events = AgentActivity.list_for_tasks(ctx.scope, [first.id, second.id, none.id])

      assert Map.new(events, fn {id, list} -> {id, Enum.map(list, & &1.id)} end) ==
               %{first.id => [earlier.id, later.id], second.id => [other.id]}
    end

    test "reads nothing for no tasks, no user, or a board the user cannot see", ctx do
      task = hold(ctx, "P")
      activity_event_fixture(task)

      assert AgentActivity.list_for_tasks(ctx.scope, []) == %{}
      assert AgentActivity.list_for_tasks(%Scope{user: nil}, [task.id]) == %{}
      assert AgentActivity.list_for_tasks(stranger_scope(), [task.id]) == %{}
    end
  end
end
