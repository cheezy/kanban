defmodule Kanban.LegalHolds.DatabaseGuardsCostTest do
  @moduledoc """
  The cost of the legal-hold delete guards on a large board (W2876, design
  §7.2): deleting an unheld board of 10,000 tasks, each with a history row,
  with the guards firing takes no more than about three times as long as the
  same delete with them disabled. Tagged `:legal_hold_cost` so it can be run
  on its own; it is not excluded by default.
  """
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.OrganizationsFixtures

  @moduletag :legal_hold_cost
  @moduletag timeout: 180_000

  @tasks 10_000
  @columns 5
  @guarded ~w(boards columns tasks task_comments task_attachments task_history labels task_labels)

  test "deleting a 10,000-task board with the guards costs at most about three times the baseline" do
    user = user_fixture()
    board = user |> board_fixture() |> move_board_to_organization(organization_fixture())
    columns = for _ <- 1..@columns, do: column_fixture(board)
    now = DateTime.utc_now(:second)

    0..(@tasks - 1)
    |> Enum.map(fn n ->
      %{
        title: "Task #{n}",
        position: div(n, @columns) + 1000,
        column_id: Enum.at(columns, rem(n, @columns)).id,
        inserted_at: now,
        updated_at: now
      }
    end)
    |> Enum.chunk_every(2_000)
    |> Enum.each(&Repo.insert_all("tasks", &1))

    Repo.query!(
      """
      INSERT INTO task_history (type, task_id, inserted_at)
      SELECT 'creation', t.id, now() FROM tasks t JOIN columns c ON c.id = t.column_id
      WHERE c.board_id = $1
      """,
      [board.id]
    )

    # Refresh the planner's statistics for what was just loaded, as autovacuum
    # does on a live database. Without it the plans the guard functions cache
    # can come from a test database whose statistics say these tables are
    # empty, and scan every row for each cascaded one.
    Enum.each(~w(tasks columns task_history), &Repo.query!("ANALYZE #{&1}"))

    # Warm both paths once, then take the fastest of five alternating runs.
    measure(board.id, false)
    measure(board.id, true)

    {guarded, baseline} =
      Enum.reduce(1..5, {:infinity, :infinity}, fn _, {g, b} ->
        {min(g, measure(board.id, false)), min(b, measure(board.id, true))}
      end)

    ratio = guarded / max(baseline, 1)

    assert ratio <= 3.0,
           "guarded delete took #{guarded}us, baseline #{baseline}us (#{Float.round(ratio, 2)}x)"
  end

  # Times one board delete inside a savepoint that is rolled back, so the same
  # board (and, when disabled, the trigger state) is restored for the next run.
  # DISABLE TRIGGER USER leaves the foreign keys' cascade triggers on.
  defp measure(board_id, disable?) do
    {:error, micros} =
      Repo.transact(fn ->
        if disable?,
          do: Enum.each(@guarded, &Repo.query!("ALTER TABLE #{&1} DISABLE TRIGGER USER"))

        {micros, %{num_rows: 1}} =
          :timer.tc(fn -> Repo.query!("DELETE FROM boards WHERE id = $1", [board_id]) end)

        Repo.rollback(micros)
      end)

    micros
  end
end
