defmodule Kanban.Programs.AppProgramsTest do
  @moduledoc """
  Unit tests for `Kanban.Programs.AppPrograms`, the app's Programs list and
  Program screen (W2941). The controller tests cover the routes and the plan
  rules; these pin the rows with an injected `now`.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ProgramsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Programs
  alias Kanban.Programs.AppPrograms
  alias Kanban.Repo
  alias Kanban.Tasks
  alias KanbanWeb.API.Me.ProgramJSON

  @now ~U[2026-07-01 12:00:00Z]

  setup do
    user = user_fixture()
    board = board_fixture(user)
    doing = column_fixture(board, %{name: "Doing"})
    %{user: user, scope: Scope.for_user(user), doing: doing}
  end

  defp goal_on_target(column, target) do
    goal = task_fixture(column, %{type: :goal})
    {:ok, goal} = Tasks.update_task(goal, %{target_id: target.id})
    goal
  end

  defp completed_child!(column, goal) do
    column
    |> task_fixture(%{parent_id: goal.id})
    |> Ecto.Changeset.change(status: :completed, completed_at: ~U[2026-06-30 12:00:00Z])
    |> Repo.update!()
  end

  defp join!(target, program),
    do: target |> Ecto.Changeset.change(program_id: program.id) |> Repo.update!()

  defp archive!(struct),
    do: struct |> Ecto.Changeset.change(archived_at: DateTime.utc_now()) |> Repo.update!()

  describe "list/2" do
    test "list/2 returns status, dates, estimate, target_count, completed and total", ctx do
      mine = program_fixture(ctx.user, %{name: "Mine", target_date: ~D[2026-09-01]})
      first = delivery_target_fixture(ctx.user, %{target_date: ~D[2026-08-01]})
      second = delivery_target_fixture(ctx.user, %{target_date: ~D[2026-08-15]})
      join!(first, mine)
      join!(second, mine)
      goal = goal_on_target(ctx.doing, first)
      completed_child!(ctx.doing, goal)
      task_fixture(ctx.doing, %{parent_id: goal.id})
      goal_on_target(ctx.doing, second)

      theirs = program_fixture(user_fixture(), %{name: "Theirs", target_date: ~D[2026-10-01]})
      their_target = delivery_target_fixture(user_fixture())
      join!(their_target, theirs)
      goal_on_target(ctx.doing, their_target)

      assert [row, other] = AppPrograms.list(ctx.scope, now: @now)

      assert Map.keys(row) |> Enum.sort() ==
               ~w(completed estimated_completion_date owner program status target_count total)a

      # The JSON field names the row renders to are the documented contract.
      assert row |> ProgramJSON.program() |> Map.keys() |> Enum.sort() ==
               ~w(archived_at completed estimated_completion_date id name owner status target_count target_date total)a

      assert %{program: %{id: id}, target_count: 2, completed: 1, total: 2, owner: true} = row
      assert id == mine.id
      assert row.status in [:on_track, :at_risk, :missed, :complete]
      assert row.program.target_date == ~D[2026-09-01]

      [web | _] = Programs.list_programs_with_status(ctx.scope, @now)
      assert row.status == web.status
      assert row.estimated_completion_date == web.estimated_completion_date

      assert %{target_count: 1, owner: false} = other
      assert other.program.id == theirs.id
    end

    test "a scope with no user lists nothing" do
      assert AppPrograms.list(nil) == []
      assert AppPrograms.list(%Scope{user: nil}) == []
    end

    test "archived programs and programs with no visible member are left out", ctx do
      archived = program_fixture(ctx.user)
      target = delivery_target_fixture(ctx.user)
      join!(target, archived)
      goal_on_target(ctx.doing, target)
      archive!(archived)

      _empty = program_fixture(ctx.user)

      # A member target whose only goal is on a board the person cannot see.
      hidden = program_fixture(ctx.user)
      hidden_target = delivery_target_fixture(ctx.user)
      join!(hidden_target, hidden)
      stranger_board = board_fixture(user_fixture())
      goal_on_target(column_fixture(stranger_board), hidden_target)

      assert AppPrograms.list(ctx.scope, now: @now) == []
    end
  end

  describe "detail/3" do
    test "returns the program row and its member-target rows", ctx do
      program = program_fixture(ctx.user)
      mine = delivery_target_fixture(ctx.user, %{name: "Mine", target_date: ~D[2026-08-01]})

      theirs =
        delivery_target_fixture(user_fixture(), %{name: "Theirs", target_date: ~D[2026-08-15]})

      join!(mine, program)
      join!(theirs, program)
      goal = goal_on_target(ctx.doing, mine)
      goal_on_target(ctx.doing, mine)
      completed_child!(ctx.doing, goal)
      goal_on_target(ctx.doing, theirs)

      assert {:ok, %{program: row, targets: [first, second]}} =
               AppPrograms.detail(ctx.scope, program.id, now: @now)

      assert %{target_count: 2, completed: 1, total: 1, owner: true} = row
      assert row.program.id == program.id

      assert %{goal_count: 2, completed: 1, total: 1, owner: true} = first
      assert first.target.id == mine.id
      assert %{goal_count: 1, completed: 0, total: 0, owner: false} = second
      assert second.target.id == theirs.id
    end

    test "is owner only", ctx do
      theirs = program_fixture(user_fixture())
      target = delivery_target_fixture(ctx.user)
      join!(target, theirs)
      goal_on_target(ctx.doing, target)

      assert AppPrograms.detail(ctx.scope, theirs.id, now: @now) == {:error, :not_found}
      assert AppPrograms.detail(ctx.scope, 0, now: @now) == {:error, :not_found}
      assert AppPrograms.detail(nil, theirs.id, now: @now) == {:error, :not_found}
    end

    test "answers an archived program the person owns, and one with no members", ctx do
      archived = program_fixture(ctx.user)
      archive!(archived)
      assert {:ok, %{targets: []}} = AppPrograms.detail(ctx.scope, archived.id, now: @now)

      empty = program_fixture(ctx.user)

      assert {:ok, %{program: %{target_count: 0, completed: 0, total: 0}, targets: []}} =
               AppPrograms.detail(ctx.scope, empty.id, now: @now)
    end
  end

  describe "Programs.list_member_goal_boards/2" do
    test "one row per visible member goal, and none for an empty list", ctx do
      program = program_fixture(ctx.user)
      target = delivery_target_fixture(ctx.user)
      join!(target, program)
      goal_on_target(ctx.doing, target)
      goal_on_target(ctx.doing, target)
      goal_on_target(column_fixture(board_fixture(user_fixture())), target)

      rows = Programs.list_member_goal_boards(ctx.scope, [program.id])
      assert rows == List.duplicate({program.id, target.id, ctx.doing.board_id}, 2)
      assert Programs.list_member_goal_boards(ctx.scope, []) == []
    end
  end
end
