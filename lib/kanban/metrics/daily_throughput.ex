defmodule Kanban.Metrics.DailyThroughput do
  @moduledoc """
  One row of the `board_daily_throughputs` rollup: how many non-goal tasks on
  a board were completed on one UTC calendar day.

  Rows are written only by `Kanban.Metrics.Throughput.refresh_days/2` and
  `Kanban.Metrics.Throughput.refresh_boards/3`, which rebuild a window of days
  from the tasks table, and are read through
  `Kanban.Metrics.Throughput.daily_counts_by_board/3`. A day with no
  completions has no row, so the table grows with active board-days rather
  than with calendar days. Rows are deleted with their board.
  """
  use Ecto.Schema

  schema "board_daily_throughputs" do
    belongs_to :board, Kanban.Boards.Board
    field :day, :date
    field :completed_count, :integer

    timestamps(type: :utc_datetime)
  end
end
