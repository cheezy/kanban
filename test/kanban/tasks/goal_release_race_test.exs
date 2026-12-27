defmodule Kanban.Tasks.GoalReleaseRaceTest do
  @moduledoc """
  Two tasks of one goal released at the same moment, in real, separate Postgres
  sessions that commit (D532). Each release places the goal once it has
  committed, so the later of the two sees that nothing is left in progress and
  takes the goal out of Doing.

  The sandbox never commits, so this module checks out unsandboxed connections,
  commits its rows and deletes them in `on_exit`, and is not async. It releases
  through the unclaim, which writes no audit row.
  """
  use ExUnit.Case, async: false

  import Kanban.CommittedBoards

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.Boards.Board
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns.Column
  alias Kanban.LockSessions
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Workspaces.Workspace

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    uniq = System.unique_integer([:positive])
    # Registered before the first insert, so a setup that fails part-way still
    # deletes whatever it committed.
    on_exit(fn -> delete_committed(uniq) end)

    name = committed_name(uniq)
    user = committed_user("releaser", uniq)

    workspace =
      Repo.insert!(%Workspace{name: name, slug: "goal-release-#{uniq}", personal: true})

    board = Repo.insert!(%Board{name: name, workspace_id: workspace.id})
    Repo.insert!(%BoardUser{board_id: board.id, user_id: user.id, access: :owner})

    [ready, doing] =
      for {column, position} <- [{"Ready", 0}, {"Doing", 1}],
          do: Repo.insert!(%Column{name: column, position: position, board_id: board.id})

    goal = insert_task(doing, type: :goal, status: :open)

    children =
      for position <- 1..2 do
        now = DateTime.utc_now(:second)

        insert_task(doing,
          position: position,
          parent_id: goal.id,
          status: :in_progress,
          assigned_to_id: user.id,
          claimed_at: now,
          claim_expires_at: DateTime.add(now, 3600)
        )
      end

    %{user: user, ready: ready, goal: goal, children: children}
  end

  test "unclaim: two releases at once leave the goal in the right column", ctx do
    # One release stops at its task's row holding Ready's lock and the other at
    # that lock, so they overlap whatever the scheduler does.
    holders = Enum.map(ctx.children, &LockSessions.hold(&1, "FOR UPDATE"))

    releases =
      for child <- ctx.children do
        Task.async(fn ->
          :ok = Sandbox.checkout(Repo, sandbox: false)
          Tasks.unclaim_task(child, ctx.user)
        end)
      end

    LockSessions.await_lock_waiters(2)
    Enum.each(holders, &LockSessions.release/1)

    assert [{:ok, _}, {:ok, _}] = Task.await_many(releases, 10_000)

    assert Enum.map(ctx.children, &Repo.reload!(&1).column_id) == [ctx.ready.id, ctx.ready.id]
    assert Repo.reload!(ctx.goal).column_id == ctx.ready.id
  end
end
