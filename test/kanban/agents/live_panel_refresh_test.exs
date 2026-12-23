defmodule Kanban.Agents.LivePanelRefreshTest do
  @moduledoc """
  `LivePanel.refresh/1` (W3297): a panel moved on to the present from what it
  has read, without a query.
  """
  # Not async: the query counter is a global telemetry handler.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Agents.LivePanel
  alias Kanban.Agents.LiveRoster
  alias Kanban.Columns
  alias Kanban.Tasks
  alias Kanban.Tasks.Task

  @agent "Claude Opus 5.5"

  setup do
    owner = user_fixture()
    board = ai_optimized_board_fixture(owner)
    ready = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))
    task = task_fixture(ready)
    {:ok, task, _} = Tasks.claim_next_task([], owner, board.id, task.identifier, @agent)
    claimed = :second |> DateTime.utc_now() |> DateTime.add(-3, :hour)

    Task
    |> where([t], t.id == ^task.id)
    |> Repo.update_all(set: [claimed_at: claimed, last_signal_at: DateTime.utc_now()])

    {:ok, panel} = owner |> Scope.for_user() |> LivePanel.build({@agent, to_string(owner.id)})
    %{panel: panel, task: task}
  end

  defp ready_column(board_id) do
    %Kanban.Boards.Board{id: board_id}
    |> Columns.list_columns()
    |> Enum.find(&(&1.name == "Ready"))
  end

  # The panel as it looks `minutes` later, with nothing new read.
  defp later(panel, minutes) do
    update_in(panel.source.sets.roster_tasks, fn tasks ->
      Enum.map(tasks, &%{&1 | last_signal_at: DateTime.add(&1.last_signal_at, -minutes, :minute)})
    end)
  end

  defp count_queries(fun) do
    ref = :counters.new(1, [])
    id = "w3297-panel-#{System.unique_integer([:positive])}"
    count = fn _event, _measurements, _metadata, _config -> :counters.add(ref, 1, 1) end
    :telemetry.attach(id, [:kanban, :repo, :query], count, nil)

    try do
      {fun.(), :counters.get(ref, 1)}
    after
      :telemetry.detach(id)
    end
  end

  test "moves the light on as time passes, without a query", %{panel: panel} do
    assert panel.header.signal == :active

    assert {%{header: %{signal: :quiet}}, 0} =
             count_queries(fn -> panel |> later(3) |> LivePanel.refresh() end)

    assert {%{header: %{signal: :silent}}, 0} =
             count_queries(fn -> panel |> later(31) |> LivePanel.refresh() end)
  end

  test "keeps the cards and what was read", %{panel: panel, task: task} do
    refreshed = LivePanel.refresh(panel)

    assert [card] = refreshed.cards
    assert card.task.id == task.id
    assert refreshed.source == panel.source
  end

  test "keeps the panel of an agent that has left the roster", %{panel: panel} do
    gone = put_in(panel.source.sets, LiveRoster.empty())

    assert LivePanel.refresh(gone) == gone
  end

  describe "release/2" do
    test "leaves an agent not working, and refresh/1 does not bring the card back", %{
      panel: panel,
      task: task
    } do
      {released, 0} = count_queries(fn -> LivePanel.release(panel, task.id) end)

      assert released.cards == []
      assert released.released
      assert %{status: :idle, signal: nil, last_signal_at: nil, via: []} = released.header
      assert released.header.name == @agent
      assert LivePanel.refresh(released) == released
    end

    test "changes nothing for a task it has no card for", %{panel: panel, task: task} do
      assert LivePanel.release(panel, task.id + 1) == panel
    end

    test "keeps the other cards", %{panel: panel, task: task} do
      [card] = panel.cards
      other = put_in(card.task.id, task.id + 1)

      released = LivePanel.release(%{panel | cards: [card, other]}, task.id)

      assert released.cards == [other]
      assert released.header == panel.header
    end

    test "does not build the released card again beside a kept one", %{task: task} do
      owner_id = Repo.get!(Task, task.id).assigned_to_id
      owner = Repo.get!(Kanban.Accounts.User, owner_id)
      column = Repo.get!(Kanban.Columns.Column, task.column_id)
      next = column.board_id |> ready_column() |> task_fixture()

      {:ok, next, _} =
        Tasks.claim_next_task([], owner, column.board_id, next.identifier, @agent)

      {:ok, panel} =
        owner |> Scope.for_user() |> LivePanel.build({@agent, to_string(owner.id)})

      refreshed = panel |> LivePanel.release(task.id) |> LivePanel.refresh()

      assert [card] = refreshed.cards
      assert card.task.id == next.id
    end
  end

  describe "not_working/1" do
    test "takes every task off the panel, also one that had no card", %{panel: panel} do
      [card] = panel.cards
      finished = %{panel | cards: [], last_completed: card.task, earlier_today: [card.task]}

      for before <- [panel, finished] do
        {gone, 0} = count_queries(fn -> LivePanel.not_working(before) end)

        assert %{cards: [], last_completed: nil, earlier_today: [], released: true} = gone
        assert %{status: :idle, signal: nil, name: @agent} = gone.header
        assert LivePanel.refresh(gone) == gone
      end
    end
  end

  describe "parse_task_id/1" do
    test "takes an id a bigint column can hold, as an integer or its digits" do
      assert LivePanel.parse_task_id(7) == {:ok, 7}
      assert LivePanel.parse_task_id("7") == {:ok, 7}
    end

    test "refuses anything else" do
      for id <- [nil, "", "abc", "7a", "-1", "0", 0, -1, "99999999999999999999", [7], %{}] do
        assert LivePanel.parse_task_id(id) == :error, inspect(id)
      end
    end
  end
end
