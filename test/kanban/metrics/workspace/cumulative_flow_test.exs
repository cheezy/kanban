defmodule Kanban.Metrics.Workspace.CumulativeFlowTest do
  @moduledoc """
  That each task is in one band a day, and when an archived task leaves the
  cumulative flow. The other bucket rules are tested through
  `Kanban.Metrics.Workspace` in `Kanban.Metrics.WorkspaceTest`.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Columns
  alias Kanban.Metrics.Workspace.CumulativeFlow
  alias Kanban.Tasks

  setup do
    board = user_fixture() |> board_fixture()
    %{board: board, column: column_fixture(board)}
  end

  defp days_ago(days), do: :second |> DateTime.utc_now() |> DateTime.add(-days, :day)

  # A task created 10 days ago, completed 5 days ago and archived yesterday.
  defp archived_task!(column, fields) do
    column
    |> task_fixture()
    |> Ecto.Changeset.change(
      Map.merge(
        %{
          inserted_at: 10 |> days_ago() |> DateTime.to_naive(),
          claimed_at: days_ago(8),
          completed_at: days_ago(5),
          archived_at: days_ago(1)
        },
        fields
      )
    )
    |> Repo.update!()
  end

  # The board's counts `days` days ago, as `{backlog, doing, done}`.
  defp counts(board, days) do
    date = days |> days_ago() |> DateTime.to_date()

    [board.id]
    |> CumulativeFlow.snapshots(14, "Etc/UTC")
    |> Enum.find(&(&1.date == date))
    |> then(&{&1.backlog, &1.doing, &1.done})
  end

  # A live task created 10 days ago.
  defp live_task!(column, fields) do
    created = 10 |> days_ago() |> DateTime.to_naive()

    column
    |> task_fixture()
    |> Ecto.Changeset.change(Map.put(fields, :inserted_at, created))
    |> Repo.update!()
  end

  # The board's snapshot `days` days ago, without its date.
  defp bands(board, days) do
    date = days |> days_ago() |> DateTime.to_date()

    [board.id]
    |> CumulativeFlow.snapshots(14, "Etc/UTC")
    |> Enum.find(&(&1.date == date))
    |> Map.delete(:date)
  end

  defp only(band),
    do: Map.replace!(%{backlog: 0, ready: 0, doing: 0, review: 0, done: 0}, band, 1)

  describe "snapshots/4 counts a task in exactly one band each day" do
    test "a claimed task was in the backlog on the days before its claim",
         %{board: board, column: column} do
      live_task!(column, %{claimed_at: days_ago(5)})

      for day <- 10..6//-1, do: assert({day, bands(board, day)} == {day, only(:backlog)})
      for day <- 5..0//-1, do: assert({day, bands(board, day)} == {day, only(:doing)})
    end

    test "work completed without a claim leaves the backlog the day it is done",
         %{board: board, column: column} do
      live_task!(column, %{claimed_at: nil, completed_at: days_ago(5), needs_review: false})

      for day <- 10..6//-1, do: assert({day, bands(board, day)} == {day, only(:backlog)})
      for day <- 5..0//-1, do: assert({day, bands(board, day)} == {day, only(:done)})
    end

    test "work completed without a claim before the window is done all through it",
         %{board: board, column: column} do
      live_task!(column, %{
        claimed_at: nil,
        completed_at: days_ago(30),
        needs_review: false
      })

      for day <- 9..0//-1, do: assert({day, bands(board, day)} == {day, only(:done)})
    end

    test "a task a reviewer sent back is in progress, not done",
         %{board: board, column: column} do
      live_task!(column, %{
        claimed_at: days_ago(8),
        needs_review: true,
        reviewed_at: days_ago(3),
        completed_at: nil
      })

      for day <- 8..0//-1, do: assert({day, bands(board, day)} == {day, only(:doing)})
    end

    test "a new Stride task moved from Backlog to Done is counted once" do
      board = ai_optimized_board_fixture(user_fixture())
      columns = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
      task = task_fixture(columns["Backlog"])

      assert {:ok, _task} = Tasks.move_task(task, columns["Done"], 0)
      assert bands(board, 0) == only(:done)
    end
  end

  describe "snapshots/4 with archived tasks" do
    test "an import's task closed without being done leaves the day Jira closed it",
         %{board: board, column: column} do
      for reason <- [:wontdo, :cancelled, :duplicate], claimed_at <- [days_ago(8), nil] do
        archived_task!(column, %{
          created_via: :import,
          archive_reason: reason,
          claimed_at: claimed_at
        })
      end

      assert counts(board, 6) == {3, 3, 0}
      assert counts(board, 5) == {0, 0, 0}
      assert counts(board, 0) == {0, 0, 0}
    end

    test "an imported task archived in Stride counts as done until its archive day",
         %{board: board, column: column} do
      for reason <- [nil, :completed],
          do: archived_task!(column, %{created_via: :import, archive_reason: reason})

      assert counts(board, 5) == {0, 0, 2}
      assert counts(board, 2) == {0, 0, 2}
      assert counts(board, 1) == {0, 0, 0}
    end

    test "a Stride task archived as won't do counts as done until its archive day",
         %{board: board, column: column} do
      archived_task!(column, %{created_via: nil, archive_reason: :wontdo})

      assert counts(board, 2) == {0, 0, 1}
      assert counts(board, 1) == {0, 0, 0}
    end
  end
end
