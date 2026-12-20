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
end
