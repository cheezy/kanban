defmodule Kanban.Metrics.Workspace.CumulativeFlowTest do
  @moduledoc """
  When an archived task leaves the cumulative flow. The bucket rules are tested
  through `Kanban.Metrics.Workspace` in `Kanban.Metrics.WorkspaceTest`.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Metrics.Workspace.CumulativeFlow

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
