defmodule Kanban.Agents.HeldFilesTest do
  @moduledoc """
  Tests for which tasks in Doing and Review keep their key files from other agents
  (D536): one that somebody saves as Open or Blocked does for as long as its claim runs.
  `Kanban.Tasks.AgentQueries.get_next_task/4` and the Up next card must agree.
  """
  use Kanban.DataCase

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Agents.UpNext
  alias Kanban.Columns
  alias Kanban.Tasks
  alias Kanban.Tasks.AgentQueries
  alias Kanban.Tasks.ClaimHolder
  alias Kanban.Tasks.Task

  @shared [%{file_path: "lib/kanban/shared.ex", position: 0}]

  setup do
    user = user_fixture()
    board = ai_optimized_board_fixture(user)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    ctx = %{user: user, board: board, cols: cols, scope: Scope.for_user(user)}

    first = task_fixture(cols["Ready"], %{key_files: @shared})
    second = task_fixture(cols["Ready"], %{key_files: @shared})

    {:ok, first, _hook} =
      Tasks.claim_next_task([], user, board.id, first.identifier, "Agent")

    Map.merge(ctx, %{first: first, second: second})
  end

  defp set(task, changes),
    do: task |> Repo.reload!() |> Ecto.Changeset.change(changes) |> Repo.update!()

  # Saves the status as the task form does.
  defp save(task, status) do
    {:ok, task} = task |> Repo.reload!() |> Tasks.update_task(%{status: status})
    task
  end

  # A task as a broadcast carries it.
  defp sent(task), do: Task |> Repo.get!(task.id) |> Repo.preload(:column)

  defp ago(seconds), do: :second |> DateTime.utc_now() |> DateTime.add(-seconds)

  # Whether the first task keeps its files: the second one is not handed out, and the
  # card gives the first as the reason. Both must say the same.
  defp held?(%{first: first, second: %{id: second}} = ctx) do
    next = AgentQueries.get_next_task([], ctx.board.id, ctx.user.id)
    shares = {:shares_files, Map.take(first, [:identifier, :title])}

    case {next, UpNext.read(ctx.scope)} do
      {nil, %{ready: [], blocked: [%{id: ^second, reason: ^shares}]}} -> true
      {%{id: ^second}, %{ready: [%{id: ^second}], blocked: []}} -> false
    end
  end

  for column <- ["Doing", "Review"], status <- [:blocked, :open] do
    test "a claimed task in #{column} saved as #{status} keeps its files", ctx do
      set(ctx.first, %{column_id: ctx.cols[unquote(column)].id})
      assert held?(ctx)

      save(ctx.first, unquote(status))
      assert held?(ctx)
    end

    test "a task in #{column} saved as #{status} holds no files once its claim expired", ctx do
      set(ctx.first, %{column_id: ctx.cols[unquote(column)].id})
      save(ctx.first, unquote(status))
      set(ctx.first, %{claimed_at: ago(7200), claim_expires_at: ago(60)})

      refute held?(ctx)
    end

    test "a task in #{column} that is #{status} and nobody claimed holds no files", ctx do
      set(ctx.first, %{
        column_id: ctx.cols[unquote(column)].id,
        status: unquote(status),
        claimed_at: nil,
        claim_expires_at: nil
      })

      refute held?(ctx)
    end
  end

  test "a claimed task saved as completed holds no files", ctx do
    save(ctx.first, :completed)
    refute held?(ctx)
  end

  test "a task in progress holds its files whatever its claim", ctx do
    set(ctx.first, %{claimed_at: ago(7200), claim_expires_at: ago(60)})
    assert held?(ctx)

    set(ctx.first, %{claimed_at: nil, claim_expires_at: nil})
    assert held?(ctx)
  end

  test "the second task is handed out once the first, saved as blocked, is completed", ctx do
    save(ctx.first, :blocked)
    assert held?(ctx)

    save(ctx.first, :completed)
    assert AgentQueries.get_next_task([], ctx.board.id, ctx.user.id).id == ctx.second.id

    {:ok, claimed, _hook} = Tasks.claim_next_task([], ctx.user, ctx.board.id, nil, "Another")
    assert claimed.id == ctx.second.id
  end

  test "an archived task, or one out of Doing and Review, holds no files", ctx do
    save(ctx.first, :blocked)
    archived = set(ctx.first, %{archived_at: DateTime.utc_now(:second)})
    refute held?(ctx)

    set(archived, %{archived_at: nil, column_id: ctx.cols["Backlog"].id})
    refute held?(ctx)
  end

  test "open and blocked tasks are held by the rule of ClaimHolder.live?/2", ctx do
    now = DateTime.utc_now(:second)

    for status <- [:open, :blocked, :completed],
        column <- ["Backlog", "Doing", "Review", "Done"],
        assigned_to_id <- [ctx.user.id, nil],
        claimed_at <- [ago(7200), nil],
        claim_expires_at <- [DateTime.add(now, 3600), ago(60), nil] do
      changes = %{
        status: status,
        column_id: ctx.cols[column].id,
        assigned_to_id: assigned_to_id,
        claimed_at: claimed_at,
        claim_expires_at: claim_expires_at
      }

      set(ctx.first, changes)
      on_board = &where(&1, [column: c], c.board_id == ^ctx.board.id)
      held = on_board |> AgentQueries.held_tasks() |> Enum.any?(&(&1.id == ctx.first.id))
      live = ctx.first |> sent() |> ClaimHolder.live?(now)

      assert {changes, held} == {changes, live}
    end
  end

  describe "UpNext.changed_by?/2" do
    test "a task on the card changes it when it is saved as blocked or open, and back", ctx do
      for status <- [:blocked, :open, :in_progress, :completed] do
        card = UpNext.read(ctx.scope)
        save(ctx.first, status)
        assert {status, UpNext.changed_by?(card, sent(ctx.first))} == {status, true}
      end
    end

    test "a claimed task that is not on the card changes it when it holds files again", ctx do
      save(ctx.first, :completed)
      card = UpNext.read(ctx.scope)
      refute ctx.first.id in card.task_ids

      for status <- [:open, :blocked] do
        save(ctx.first, status)
        assert {status, UpNext.changed_by?(card, sent(ctx.first))} == {status, true}
      end

      # Without a claim it holds nothing, and the card stays right.
      set(ctx.first, %{claimed_at: nil, claim_expires_at: nil})
      refute UpNext.changed_by?(card, sent(ctx.first))
    end
  end
end
