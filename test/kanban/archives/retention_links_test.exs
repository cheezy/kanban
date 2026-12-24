defmodule Kanban.Archives.RetentionLinksTest do
  @moduledoc """
  The purge and the tasks that point at each other
  (`Kanban.Archives.Retention.Links`): no kept task loses its goal, its
  duplicate original or a task it waits for, not even when a run stops
  between batches, and the Archive page's row states and the counts say the
  same as the purge does.

  Not async: tests set the site setting through `Application.put_env/3`.
  """
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.LegalHoldsFixtures, only: [legal_hold_fixture: 3]
  import Kanban.OrganizationsFixtures

  import Kanban.RetentionFixtures,
    only: [archive_at!: 2, depends_on!: 2, put_site_archived_days: 1]

  import Kanban.TasksFixtures

  alias Kanban.Archives
  alias Kanban.Archives.RetentionStatus
  alias Kanban.Columns
  alias Kanban.Tasks
  alias Kanban.Tasks.AgentQueries
  alias Kanban.Tasks.Task

  setup do
    put_site_archived_days(nil)
    user = user_fixture()
    organization = organization_fixture()
    board = user |> board_fixture() |> move_board_to_organization(organization)
    %{user: user, organization: organization, board: board, column: column_fixture(board)}
  end

  defp days_ago(days), do: :second |> DateTime.utc_now() |> DateTime.add(-days, :day)
  defp cutoff, do: days_ago(30)

  defp archived(column, days_old, attrs \\ %{}),
    do: column |> task_fixture(attrs) |> archive_at!(days_ago(days_old))

  defp duplicate_of!(task, original) do
    from(t in Task, where: t.id == ^task.id)
    |> Repo.update_all(set: [archive_reason: :duplicate, duplicate_of_id: original.id])

    task
  end

  defp purge(board, batch_size \\ 100),
    do: Archives.purge_archived_before(cutoff(), batch_size, [board.id])

  defp exists?(task), do: Repo.get(Task, task.id) != nil
  defp hold(ctx, board), do: legal_hold_fixture(ctx.organization, ctx.user, board_scope(board))
  defp board_scope(board), do: [scope_type: :board, scope_id: board.id]

  defp other_board(ctx) do
    board = ctx.user |> board_fixture() |> move_board_to_organization(ctx.organization)
    {board, column_fixture(board)}
  end

  # The state of `task` with a 30-day period, the purge's cutoff.
  defp state(task, board) do
    status = %RetentionStatus{board_id: board.id, days: 30}
    RetentionStatus.row_states(status, [Repo.get!(Task, task.id)])[task.id]
  end

  describe "purge_archived_before/3 keeps what a kept task points at" do
    for batch_size <- [1, 100] do
      test "the goal of a child kept for a live dependent (batch size #{batch_size})", ctx do
        goal = archived(ctx.column, 60, %{type: :goal})
        child = archived(ctx.column, 60, %{parent_id: goal.id})
        ctx.column |> task_fixture() |> depends_on!(child)

        assert purge(ctx.board, unquote(batch_size)) == {0, 1}
        assert Repo.get!(Task, child.id).parent_id == goal.id
      end
    end

    test "a chain of any length, through another board", ctx do
      {_board, other_column} = other_board(ctx)
      goal = archived(ctx.column, 60, %{type: :goal})
      elsewhere = archived(other_column, 60, %{parent_id: goal.id})
      other_column |> task_fixture() |> depends_on!(elsewhere)

      assert purge(ctx.board) == {0, 1}
      assert Repo.get!(Task, elsewhere.id).parent_id == goal.id
      assert state(goal, ctx.board) == :kept_link
    end

    test "the original of a duplicate archived after the cutoff", ctx do
      original = archived(ctx.column, 60)
      duplicate = ctx.column |> archived(5) |> duplicate_of!(original)

      assert purge(ctx.board) == {0, 1}
      assert Repo.get!(Task, duplicate.id).duplicate_of_id == original.id
    end

    test "but archived tasks that only point at each other are deleted", ctx do
      goal = archived(ctx.column, 60, %{type: :goal})
      child = archived(ctx.column, 60, %{parent_id: goal.id})
      depends_on!(goal, child)

      assert purge(ctx.board) == {2, 1}
      refute exists?(goal)
      refute exists?(child)
    end

    test "and a dependency on another board, whose identifiers are its own, keeps nothing", ctx do
      {_board, other_column} = other_board(ctx)
      task = archived(ctx.column, 60)
      other_column |> task_fixture() |> depends_on!(task)

      assert purge(ctx.board) == {1, 1}
    end
  end

  describe "purge_archived_before/3 between two batches" do
    setup ctx do
      goal = archived(ctx.column, 60, %{type: :goal})
      children = for _ <- 1..3, do: archived(ctx.column, 60, %{parent_id: goal.id})
      %{goal: goal, child_ids: Enum.map(children, & &1.id)}
    end

    defp survivors(child_ids),
      do: from(t in Task, where: t.id in ^child_ids, order_by: t.id) |> Repo.all()

    # Runs `change` once, in this process, right after the purge's first DELETE.
    # A telemetry handler that raises is only logged, so the message says it ran.
    defp after_first_batch(change) do
      owner = self()
      handler_id = "purge-between-batches-#{System.unique_integer([:positive])}"

      :ok =
        :telemetry.attach(
          handler_id,
          [:kanban, :repo, :query],
          fn _event, _measurements, %{query: query}, _config ->
            if self() == owner and String.starts_with?(query, ~s(DELETE FROM "tasks")) do
              :telemetry.detach(handler_id)
              change.()
              send(owner, :changed_between_batches)
            end
          end,
          nil
        )

      on_exit(fn -> :telemetry.detach(handler_id) end)
    end

    defp assert_survivors_have_goal(ctx) do
      survivors = survivors(ctx.child_ids)
      assert survivors != []
      assert Enum.all?(survivors, &(&1.parent_id == ctx.goal.id))
      assert exists?(ctx.goal)
    end

    test "a restored child keeps its goal", ctx do
      after_first_batch(fn ->
        [child | _rest] = survivors(ctx.child_ids)
        {:ok, _task} = Tasks.unarchive_task(child)
      end)

      assert {2, _batches} = purge(ctx.board, 1)
      assert_received :changed_between_batches
      assert_survivors_have_goal(ctx)
    end

    test "held children keep their goal", ctx do
      after_first_batch(fn -> hold(ctx, ctx.board) end)

      assert {1, 2} = purge(ctx.board, 1)
      assert_received :changed_between_batches
      assert_survivors_have_goal(ctx)
    end

    test "a goal goes with the children left, never before them", ctx do
      assert purge(ctx.board, 1) == {4, 5}
      refute exists?(ctx.goal)
      assert survivors(ctx.child_ids) == []
    end

    test "two tasks that point at each other go in one batch, over its size", ctx do
      {board, column} = other_board(ctx)
      goal = archived(column, 60, %{type: :goal})
      child = archived(column, 60, %{parent_id: goal.id})
      depends_on!(goal, child)

      assert purge(board, 1) == {2, 2}
    end
  end

  describe "a task restored after its dependency's period ended" do
    setup do
      board = ai_optimized_board_fixture(user_fixture())
      columns = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})

      # The blocker is created last, so it holds the board's highest number.
      dependent = task_fixture(columns["Ready"])
      blocker = columns["Done"] |> task_fixture() |> complete!()
      depends_on!(dependent, blocker)
      assert %Task{id: offered_id} = Tasks.get_next_task([], board.id)
      assert offered_id == dependent.id

      archive_at!(blocker, days_ago(60))
      archive_at!(dependent, days_ago(5))
      purge(board)
      {:ok, restored} = Task |> Repo.get!(dependent.id) |> Tasks.unarchive_task()

      %{ready_board: board, ready: columns["Ready"], restored: restored}
    end

    defp complete!(task) do
      task
      |> Ecto.Changeset.change(status: :completed, completed_at: days_ago(60))
      |> Repo.update!()
    end

    test "is offered to agents, and can be claimed by its identifier", ctx do
      assert %Task{id: id} = Tasks.get_next_task([], ctx.ready_board.id)
      assert id == ctx.restored.id

      assert %Task{id: ^id} =
               AgentQueries.get_specific_task_for_claim(
                 ctx.restored.identifier,
                 [],
                 ctx.ready_board.id
               )
    end

    test "does not depend on a task created after the restore", ctx do
      unrelated = task_fixture(ctx.ready)

      refute unrelated.identifier in Repo.get!(Task, ctx.restored.id).dependencies
    end
  end

  describe "a goal or original that a held board's task names" do
    setup ctx do
      {other, other_column} = other_board(ctx)
      goal = archived(other_column, 60, %{type: :goal})
      original = archived(other_column, 60)
      plain = archived(other_column, 60)

      ctx.column |> archived(60, %{parent_id: goal.id}) |> duplicate_of!(original)
      hold(ctx, ctx.board)

      %{other: other, goal: goal, original: original, plain: plain}
    end

    test "shows no deletion date, since the purge keeps it", ctx do
      assert state(ctx.goal, ctx.other) == :kept_link
      assert state(ctx.original, ctx.other) == :kept_link
      assert {:deleted_after, _date} = state(ctx.plain, ctx.other)

      assert purge(ctx.other) == {1, 1}
      assert exists?(ctx.goal)
      assert exists?(ctx.original)
    end

    test "counts as held, on its own board too", ctx do
      assert Archives.count_archived_before(cutoff(), [ctx.other.id]) == 3
      assert Archives.count_held_before(cutoff(), [ctx.other.id]) == 2
      assert Archives.count_held_before(cutoff(), [ctx.other.id, ctx.board.id]) == 3
    end
  end

  describe "RetentionStatus.row_states/2" do
    test "a task's date is that of the last archived task pointing at it, however far", ctx do
      goal = archived(ctx.column, 40, %{type: :goal})
      child = archived(ctx.column, 35, %{parent_id: goal.id})
      last = ctx.column |> archived(3) |> depends_on!(child)
      date = DateTime.add(last.archived_at, 30, :day)

      assert state(goal, ctx.board) == {:deleted_after, date}
      assert state(child, ctx.board) == {:deleted_after, date}
      assert purge(ctx.board) == {0, 1}
    end

    test "a goal and its child are kept for a live task that depends on the child", ctx do
      goal = archived(ctx.column, 60, %{type: :goal})
      child = archived(ctx.column, 60, %{parent_id: goal.id})
      ctx.column |> task_fixture() |> depends_on!(child)

      assert state(goal, ctx.board) == :kept_link
      assert state(child, ctx.board) == :kept_dependency
    end

    test "a row deleted since the page read it has its own date", ctx do
      task = archived(ctx.column, 5)
      Repo.delete!(task)
      status = %RetentionStatus{board_id: ctx.board.id, days: 30}

      assert RetentionStatus.row_states(status, [task]) ==
               %{task.id => {:deleted_after, DateTime.add(task.archived_at, 30, :day)}}
    end
  end

  describe "an original that a duplicate on another board names" do
    defp board_in(ctx, organization) do
      board = ctx.user |> board_fixture() |> move_board_to_organization(organization)
      {board, column_fixture(board)}
    end

    test "is kept for a live duplicate in the same Organization", ctx do
      {_board, other_column} = other_board(ctx)
      original = archived(ctx.column, 60)
      other_column |> task_fixture() |> duplicate_of!(original)

      assert state(original, ctx.board) == :kept_link
      assert purge(ctx.board) == {0, 1}
    end

    test "is deleted, with its goal, when the duplicate is another Organization's", ctx do
      {_board, foreign_column} = board_in(ctx, organization_fixture())
      goal = archived(ctx.column, 60, %{type: :goal})
      original = archived(ctx.column, 60, %{parent_id: goal.id})
      foreign = foreign_column |> task_fixture() |> duplicate_of!(original)

      assert {:deleted_after, _date} = state(original, ctx.board)
      assert Archives.count_archived_before(cutoff(), [ctx.board.id]) == 2
      assert purge(ctx.board) == {2, 1}
      assert Repo.get!(Task, foreign.id).duplicate_of_id == nil
    end

    test "is deleted when the duplicate is on a board outside any Organization", ctx do
      outside = ctx.user |> board_fixture() |> column_fixture()
      original = archived(ctx.column, 60)
      outside |> task_fixture() |> duplicate_of!(original)

      assert purge(ctx.board) == {1, 1}
    end

    test "is kept for a held duplicate, whose row must not change", ctx do
      organization = organization_fixture()
      {foreign_board, foreign_column} = board_in(ctx, organization)
      original = archived(ctx.column, 60)
      duplicate = foreign_column |> task_fixture() |> duplicate_of!(original)
      legal_hold_fixture(organization, ctx.user, board_scope(foreign_board))

      assert purge(ctx.board) == {0, 1}
      assert Repo.get!(Task, duplicate.id).duplicate_of_id == original.id
    end
  end
end
