defmodule Kanban.Agents.UpNextStatusTest do
  @moduledoc """
  Tests for the tasks in Ready whose status keeps every agent from taking them (D536):
  `Kanban.Agents.UpNext` lists them with that reason, and nothing hands them out.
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

  # What the task form can save on a task in Ready that no agent can then take.
  @barring [:in_progress, :completed]

  setup do
    user = user_fixture(%{name: "Dana"})
    board = ai_optimized_board_fixture(user)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    %{user: user, board: board, cols: cols, scope: Scope.for_user(user)}
  end

  defp ready(ctx, attrs \\ %{}), do: task_fixture(ctx.cols["Ready"], attrs)

  # Saves the status as the task form does.
  defp save(task, status) do
    {:ok, task} = task |> Repo.reload!() |> Tasks.update_task(%{status: status})
    task
  end

  defp set(record, changes), do: record |> Ecto.Changeset.change(changes) |> Repo.update!()

  # The card as {ready, waiting with their reasons}.
  defp card(ctx) do
    card = UpNext.read(ctx.scope)
    assert {length(card.ready), length(card.blocked)} == {card.ready_count, card.blocked_count}
    {Enum.map(card.ready, & &1.id), Enum.map(card.blocked, &{&1.id, &1.reason})}
  end

  test "up next: a Ready task saved as in progress is listed as waiting with its reason", ctx do
    task = ctx |> ready() |> save(:in_progress)
    assert card(ctx) == {[], [{task.id, :in_progress}]}
  end

  test "up next: a Ready task saved as completed is listed as waiting with its reason", ctx do
    task = ctx |> ready() |> save(:completed)
    assert card(ctx) == {[], [{task.id, :completed}]}
  end

  test "up next: it becomes ready when its status is corrected", ctx do
    task = ready(ctx)

    for status <- @barring do
      save(task, status)
      assert card(ctx) == {[], [{task.id, status}]}

      save(task, :open)
      assert card(ctx) == {[task.id], []}
    end
  end

  test "nothing hands out a Ready task saved as in progress or completed", ctx do
    task = ready(ctx)
    claim = &Tasks.claim_next_task([], ctx.user, ctx.board.id, &1, "Agent")

    for status <- @barring do
      save(task, status)

      assert AgentQueries.get_next_task([], ctx.board.id, ctx.user.id) == nil

      assert AgentQueries.get_specific_task_for_claim(
               task.identifier,
               [],
               ctx.board.id,
               ctx.user.id
             ) == nil

      assert claim.(nil) == {:error, :no_tasks_available}
      assert claim.(task.identifier) == {:error, :no_tasks_available}
      assert Repo.reload!(task).status == status
    end

    save(task, :open)
    assert {:ok, %{id: id}, _hook} = claim.(task.identifier)
    assert id == task.id
  end

  # Edge case: the task also has unfinished dependencies.
  test "up next: status and dependencies together give one row", ctx do
    first = task_fixture(ctx.cols["Backlog"], %{title: "The first"})
    task = ctx |> ready() |> set(%{dependencies: [first.identifier]})

    for status <- @barring do
      save(task, status)
      assert card(ctx) == {[], [{task.id, status}]}
    end

    # Finishing the first task frees a blocked one, so that one names it.
    task |> Repo.reload!() |> set(%{status: :blocked})
    named = {:waiting_for, %{identifier: first.identifier, title: "The first"}}
    assert card(ctx) == {[], [{task.id, named}]}
  end

  # Edge case: the task is assigned to a person.
  test "up next: a task assigned to a person says to whom beside its reason", ctx do
    ctx |> ready(%{assigned_to_id: ctx.user.id}) |> save(:in_progress)

    assert [%{reason: :in_progress, assigned_to: person}] = UpNext.read(ctx.scope).blocked
    assert person == %{name: "Dana", email: ctx.user.email}
  end

  test "up next: a person's own task keeps today's rule", ctx do
    task = ready(ctx, %{human_task: true})
    goal = ready(ctx, %{type: :goal})

    for status <- [:in_progress, :completed, :blocked] do
      for record <- [task, goal], do: record |> Repo.reload!() |> set(%{status: status})
      assert {status, card(ctx)} == {status, {[], []}}
    end
  end

  test "up next: a claim keeps today's rule while it runs and once it has expired", ctx do
    task = ready(ctx)
    now = DateTime.utc_now(:second)

    set(task, %{status: :in_progress, claim_expires_at: DateTime.add(now, 3600)})
    assert card(ctx) == {[], []}

    task |> Repo.reload!() |> set(%{claim_expires_at: DateTime.add(now, -60)})
    assert card(ctx) == {[task.id], []}
  end
end
