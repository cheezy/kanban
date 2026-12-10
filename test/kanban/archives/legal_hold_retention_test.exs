defmodule Kanban.Archives.LegalHoldRetentionTest do
  @moduledoc """
  Archived-task retention beside legal holds: a task on a board under an
  Organization, workspace or board hold is never selected, the existing goal
  and dependency rules still hold, a goal or original a held task names is
  kept, `count_held_before/2` and
  `ArchivedTaskCutoffs.held_count/1` count what the holds keep, and a
  refusal mid-run stops the purge with what it removed so far.

  Not async: one test adds a trigger to `tasks`, which locks the table until
  the sandbox rolls back.
  """
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Archives
  alias Kanban.Boards.Board
  alias Kanban.Organizations.ArchivedTaskCutoffs
  alias Kanban.Tasks.Task

  setup do
    user = user_fixture()
    organization = organization_fixture()
    board = user |> board_fixture() |> move_board_to_organization(organization)
    %{user: user, organization: organization, board: board, column: column_fixture(board)}
  end

  defp days_ago(days), do: :second |> DateTime.utc_now() |> DateTime.add(-days, :day)
  defp cutoff, do: days_ago(30)

  defp archived(column, days_old, attrs \\ %{}) do
    task = task_fixture(column, attrs)

    from(t in Task, where: t.id == ^task.id)
    |> Repo.update_all(set: [archived_at: days_ago(days_old)])

    task
  end

  defp exists?(task), do: Repo.get(Task, task.id) != nil

  defp hold(ctx, :organization),
    do: legal_hold_fixture(ctx.organization, ctx.user)

  defp hold(ctx, :workspace) do
    workspace_id = Repo.get!(Board, ctx.board.id).workspace_id
    legal_hold_fixture(ctx.organization, ctx.user, scope_type: :workspace, scope_id: workspace_id)
  end

  defp hold(ctx, :board),
    do: legal_hold_fixture(ctx.organization, ctx.user, scope_type: :board, scope_id: ctx.board.id)

  describe "purge_archived_before/3" do
    for scope <- [:organization, :workspace, :board] do
      test "never selects an archived task on a board under an Organization, workspace or board hold (#{scope})",
           ctx do
        task = archived(ctx.column, 60)
        hold(ctx, unquote(scope))

        assert Archives.purge_archived_before(cutoff(), 10, [ctx.board.id]) == {0, 1}
        assert exists?(task)
        assert Archives.count_held_before(cutoff(), [ctx.board.id]) == 1
      end
    end

    test "a released hold keeps nothing", ctx do
      task = archived(ctx.column, 60)
      ctx |> hold(:board) |> release_legal_hold_fixture(ctx.user)

      assert Archives.purge_archived_before(cutoff(), 10, [ctx.board.id]) == {1, 1}
      refute exists?(task)
    end

    test "a goal and a depended-on task are still kept by the existing rules beside held boards",
         ctx do
      held_column = ctx.column
      held_task = archived(held_column, 60)
      hold(ctx, :board)

      free_board = board_fixture(ctx.user)
      free_column = column_fixture(free_board)
      goal = archived(free_column, 60, %{type: :goal})
      archived(free_column, 60, %{parent_id: goal.id})
      task_fixture(free_column, %{parent_id: goal.id})
      depended_on = archived(free_column, 60)
      dependent = task_fixture(free_column)

      from(t in Task, where: t.id == ^dependent.id)
      |> Repo.update_all(set: [dependencies: [depended_on.identifier]])

      plain = archived(free_column, 60)

      assert {2, _batches} =
               Archives.purge_archived_before(cutoff(), 10, [ctx.board.id, free_board.id])

      assert exists?(held_task)
      assert exists?(goal)
      assert exists?(depended_on)
      refute exists?(plain)
    end

    test "keeps an unheld board's archived task that a held task names as its parent or duplicate original",
         ctx do
      other = ctx.user |> board_fixture() |> move_board_to_organization(ctx.organization)
      other_column = column_fixture(other)
      original = archived(other_column, 60)
      goal = archived(other_column, 60, %{type: :goal})
      unreferenced = archived(other_column, 60)
      # Archived and old itself, so the goal rule alone wouldn't keep its goal.
      held_task = archived(ctx.column, 60)

      from(t in Task, where: t.id == ^held_task.id)
      |> Repo.update_all(set: [duplicate_of_id: original.id, parent_id: goal.id])

      hold(ctx, :board)

      assert Archives.purge_archived_before(cutoff(), 10, [other.id]) == {1, 1}
      assert exists?(original)
      assert exists?(goal)
      refute exists?(unreferenced)

      # Released, the hold keeps nothing.
      [hold] = Repo.all(Kanban.LegalHolds.LegalHold)
      release_legal_hold_fixture(hold, ctx.user)
      assert Archives.purge_archived_before(cutoff(), 10, [other.id]) == {2, 1}
      refute exists?(original)
      refute exists?(goal)
    end

    test "a refusal mid-run stops the purge and returns what earlier batches removed", ctx do
      [first, refused, never] = for _ <- 1..3, do: archived(ctx.column, 60)

      Repo.query!("""
      CREATE FUNCTION w2880_refuse() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN RAISE EXCEPTION 'held' USING ERRCODE = 'KLH01'; END
      $$
      """)

      Repo.query!(
        "CREATE TRIGGER w2880_refuse BEFORE DELETE ON tasks FOR EACH ROW " <>
          "WHEN (OLD.id = #{refused.id}) EXECUTE FUNCTION w2880_refuse()"
      )

      assert Archives.purge_archived_before(cutoff(), 1, [ctx.board.id]) == {:legal_hold, 1, 2}
      refute exists?(first)
      assert exists?(refused)
      assert exists?(never)

      # The caller's transaction is still usable after the refusal.
      assert Repo.aggregate(Task, :count) > 0
    end

    test "any other database error stops the purge and returns it with what earlier batches removed",
         ctx do
      [first, task, never] = for _ <- 1..3, do: archived(ctx.column, 60)

      Repo.query!("""
      CREATE FUNCTION w2880_fail() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN RAISE EXCEPTION 'broken'; END
      $$
      """)

      Repo.query!(
        "CREATE TRIGGER w2880_fail BEFORE DELETE ON tasks FOR EACH ROW " <>
          "WHEN (OLD.id = #{task.id}) EXECUTE FUNCTION w2880_fail()"
      )

      assert {:error, 1, 2, %Postgrex.Error{postgres: %{code: :raise_exception}}} =
               Archives.purge_archived_before(cutoff(), 1, [ctx.board.id])

      refute exists?(first)
      assert exists?(task)
      assert exists?(never)

      # A failure on the first batch removed nothing.
      assert {:error, 0, 1, %Postgrex.Error{}} =
               Archives.purge_archived_before(cutoff(), 10, [ctx.board.id])

      # The caller's transaction is still usable after the failure.
      assert Repo.aggregate(Task, :count) > 0
    end
  end

  describe "count_held_before/2" do
    test "counts only held tasks past the cutoff, and 0 for no boards", ctx do
      archived(ctx.column, 60)
      archived(ctx.column, 10)
      task_fixture(ctx.column)
      free_column = ctx.user |> board_fixture() |> column_fixture()
      archived(free_column, 60)
      hold(ctx, :board)

      assert Archives.count_held_before(cutoff(), [ctx.board.id]) == 1
      assert Archives.count_held_before(cutoff(), [free_column.board_id]) == 0
      assert Archives.count_held_before(cutoff(), []) == 0
      # The release estimate still counts held tasks.
      assert Archives.count_archived_before(cutoff(), [ctx.board.id]) == 1
    end
  end

  describe "ArchivedTaskCutoffs.held_count/1" do
    test "sums the held tasks over every group's own cutoff", ctx do
      archived(ctx.column, 60)
      archived(ctx.column, 20)
      hold(ctx, :organization)

      assert ArchivedTaskCutoffs.held_count([]) == 0
      assert ArchivedTaskCutoffs.held_count([{cutoff(), [ctx.board.id]}]) == 1

      assert ArchivedTaskCutoffs.held_count([
               {cutoff(), [ctx.board.id]},
               {days_ago(15), [ctx.board.id]}
             ]) == 3
    end
  end
end
