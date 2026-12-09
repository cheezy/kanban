defmodule Kanban.Archives.RetentionStatusTest do
  # Not async: tests set the site setting through Application.put_env/3.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.RetentionFixtures
  import Kanban.TasksFixtures

  alias Kanban.Archives
  alias Kanban.Archives.RetentionStatus

  @day 24 * 60 * 60

  setup do
    put_site_archived_days(nil)
    %{now: DateTime.utc_now(:second)}
  end

  defp ago(now, days), do: DateTime.add(now, -days * @day, :second)
  defp later(now, days), do: DateTime.add(now, days * @day, :second)

  defp org_setup(choice, days, opts \\ []) do
    organization = organization_fixture()
    archived_retention_fixture(organization, choice, days, opts)
    board = org_board_fixture(organization, Keyword.get(opts, :joined_at))
    %{organization: organization, board: board, column: column_fixture(board)}
  end

  describe "for_board/2" do
    test "a board in an Organization uses the Organization's period", %{now: now} do
      %{board: board} = org_setup(:days, 90)

      assert %RetentionStatus{days: 90, pending: nil, grace: nil} =
               RetentionStatus.for_board(board, now)
    end

    test "a board outside an Organization uses the site setting", %{now: now} do
      board = board_fixture(user_fixture())

      assert RetentionStatus.for_board(board, now).days == :infinity

      put_site_archived_days(120)

      assert %RetentionStatus{days: 120, pending: nil, grace: nil} =
               RetentionStatus.for_board(board, now)
    end

    test "an Organization with no policy row follows the site setting", %{now: now} do
      put_site_archived_days(200)
      board = org_board_fixture(organization_fixture())

      assert RetentionStatus.for_board(board, now).days == 200
    end

    test "for_board/1 reports the pending period and its date", %{now: now} do
      effective_at = later(now, 5)

      %{board: board} =
        org_setup(:days, 365, pending: {:days, 90}, effective_at: effective_at)

      assert %RetentionStatus{days: 365, pending: %{days: 90, effective_at: ^effective_at}} =
               Archives.retention_status(board)
    end

    test "a pending change to a period that deletes nothing reports no pending line", %{now: now} do
      %{board: board} =
        org_setup(:days, 30, pending: {:forever, nil}, effective_at: later(now, 5))

      assert %RetentionStatus{days: 30, pending: nil} = RetentionStatus.for_board(board, now)
    end

    test "forever keeps everything", %{now: now} do
      put_site_archived_days(30)
      %{board: board} = org_setup(:forever, nil)

      assert RetentionStatus.for_board(board, now).days == :infinity
    end

    test "a board in its join grace reports when the grace ends", %{now: now} do
      put_site_archived_days(180)
      joined_at = ago(now, 2)
      %{board: board} = org_setup(:days, 30, joined_at: joined_at)

      status = RetentionStatus.for_board(board, now)
      assert status.days == 30
      assert status.grace == %{ends_at: later(joined_at, 7), days: 180}
    end

    test "a board that joined exactly 7 days ago is out of its grace", %{now: now} do
      %{board: board} = org_setup(:days, 30, joined_at: ago(now, 7))

      assert RetentionStatus.for_board(board, now).grace == nil
    end
  end

  describe "for_organization/1" do
    test "returns the Organization's period without any grace" do
      organization = organization_fixture()
      archived_retention_fixture(organization, :days, 45)

      assert Archives.organization_retention_days(organization.id) == 45
    end

    test "is :infinity for forever and for an unset site setting" do
      forever = organization_fixture()
      archived_retention_fixture(forever, :forever, nil)

      assert Archives.organization_retention_days(forever.id) == :infinity
      assert Archives.organization_retention_days(organization_fixture().id) == :infinity
    end
  end

  describe "row_states/2" do
    test "a plain archived task is deleted after archived_at plus the period in force", %{
      now: now
    } do
      %{board: board, column: column} = org_setup(:days, 90)
      task = column |> task_fixture() |> archive_at!(ago(now, 10))

      assert RetentionStatus.row_states(board, [task]) == %{
               task.id => {:deleted_after, later(task.archived_at, 90)}
             }
    end

    test "a goal with an unarchived child is kept while a task in the goal is open", %{
      now: now
    } do
      %{board: board, column: column} = org_setup(:days, 30)
      goal = column |> task_fixture(%{type: :goal}) |> archive_at!(ago(now, 60))
      _open_child = task_fixture(column, %{parent_id: goal.id})

      assert RetentionStatus.row_states(board, [goal]) == %{goal.id => :kept_goal}
    end

    test "a task an unarchived task depends on is kept while another task depends on it", %{
      now: now
    } do
      %{board: board, column: column} = org_setup(:days, 30)
      task = column |> task_fixture() |> archive_at!(ago(now, 60))
      column |> task_fixture() |> depends_on!(task)

      assert RetentionStatus.row_states(board, [task]) == %{task.id => :kept_dependency}
    end

    test "an archived task depending on it keeps nothing", %{now: now} do
      %{board: board, column: column} = org_setup(:days, 30)
      task = column |> task_fixture() |> archive_at!(ago(now, 60))
      column |> task_fixture() |> depends_on!(task) |> archive_at!(ago(now, 1))

      assert %{} = states = RetentionStatus.row_states(board, [task])
      assert {:deleted_after, _date} = states[task.id]
    end

    test "a task on another board depending on it keeps nothing", %{now: now} do
      %{board: board, column: column} = org_setup(:days, 30)
      task = column |> task_fixture() |> archive_at!(ago(now, 60))
      other_column = column_fixture(board_fixture(user_fixture()))
      other_column |> task_fixture() |> depends_on!(task)

      assert {:deleted_after, _date} = RetentionStatus.row_states(board, [task])[task.id]
    end

    test "every row is kept forever when the period is forever or the site setting is unset", %{
      now: now
    } do
      %{board: forever_board, column: forever_column} = org_setup(:forever, nil)
      forever_task = forever_column |> task_fixture() |> archive_at!(ago(now, 400))

      assert RetentionStatus.row_states(forever_board, [forever_task]) == %{
               forever_task.id => :kept_forever
             }

      personal_board = board_fixture(user_fixture())
      personal_task = personal_board |> column_fixture() |> task_fixture() |> archive_at!(now)

      assert RetentionStatus.row_states(personal_board, [personal_task]) == %{
               personal_task.id => :kept_forever
             }
    end

    test "a board in its join grace never shows a date before the grace allows", %{now: now} do
      put_site_archived_days(180)
      joined_at = ago(now, 1)
      grace_ends_at = later(joined_at, 7)
      %{board: board, column: column} = org_setup(:days, 30, joined_at: joined_at)

      # Archived 100 days ago: past the 30 days, so it goes when the grace ends.
      old = column |> task_fixture() |> archive_at!(ago(now, 100))
      # Archived 200 days ago: past the site's 180 days, so it goes during the grace.
      older = column |> task_fixture() |> archive_at!(ago(now, 200))
      # Archived 1 day ago: its own 30 days end after the grace.
      recent = column |> task_fixture() |> archive_at!(ago(now, 1))

      states = RetentionStatus.row_states(board, [old, older, recent])

      assert states[old.id] == {:deleted_after, grace_ends_at}
      assert states[older.id] == {:deleted_after, later(older.archived_at, 180)}
      assert states[recent.id] == {:deleted_after, later(recent.archived_at, 30)}

      for {_id, {:deleted_after, date}} <- states,
          do: assert(DateTime.compare(date, later(old.archived_at, 30)) != :lt)
    end

    test "in a grace with an unset site setting nothing goes before the grace ends", %{now: now} do
      joined_at = ago(now, 3)
      %{board: board, column: column} = org_setup(:days, 30, joined_at: joined_at)
      task = column |> task_fixture() |> archive_at!(ago(now, 400))

      assert RetentionStatus.row_states(board, [task]) == %{
               task.id => {:deleted_after, later(joined_at, 7)}
             }
    end

    test "a goal whose children are all archived is deleted after the latest of their dates", %{
      now: now
    } do
      %{board: board, column: column} = org_setup(:days, 30)
      goal = column |> task_fixture(%{type: :goal}) |> archive_at!(ago(now, 20))
      early = column |> task_fixture(%{parent_id: goal.id}) |> archive_at!(ago(now, 25))
      last = column |> task_fixture(%{parent_id: goal.id}) |> archive_at!(ago(now, 2))

      states = RetentionStatus.row_states(board, [goal, early, last])

      assert states[goal.id] == {:deleted_after, later(last.archived_at, 30)}
      assert states[early.id] == {:deleted_after, later(early.archived_at, 30)}
    end

    test "a board outside an Organization uses the site setting", %{now: now} do
      put_site_archived_days(60)
      board = board_fixture(user_fixture())
      task = board |> column_fixture() |> task_fixture() |> archive_at!(ago(now, 5))

      assert RetentionStatus.row_states(board, [task]) == %{
               task.id => {:deleted_after, later(task.archived_at, 60)}
             }
    end

    test "a 3650-day period puts the date ten years ahead with the right year", %{now: now} do
      %{board: board, column: column} = org_setup(:days, 3650)
      task = column |> task_fixture() |> archive_at!(now)

      assert {:deleted_after, date} = RetentionStatus.row_states(board, [task])[task.id]
      assert date.year in [now.year + 9, now.year + 10]
      assert DateTime.diff(date, now, :day) == 3650
    end

    test "an empty page runs no query" do
      board = board_fixture(user_fixture())
      ref = attach_query_counter()

      assert RetentionStatus.row_states(%RetentionStatus{board_id: board.id, days: 30}, []) ==
               %{}

      refute_received {:query, ^ref}
    end

    test "loads the goal and dependency checks in two queries, not one per row", %{now: now} do
      %{board: board, column: column} = org_setup(:days, 30)
      status = RetentionStatus.for_board(board, now)
      rows = for _ <- 1..6, do: column |> task_fixture() |> archive_at!(ago(now, 3))

      ref = attach_query_counter()
      states = RetentionStatus.row_states(status, rows)

      assert map_size(states) == 6
      assert query_count(ref) == 2
    end
  end

  defp attach_query_counter do
    ref = make_ref()
    test_pid = self()
    handler = "retention-status-queries-#{inspect(ref)}"

    :telemetry.attach(
      handler,
      [:kanban, :repo, :query],
      fn _event, _measurements, _metadata, _config -> send(test_pid, {:query, ref}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)
    ref
  end

  defp query_count(ref, count \\ 0) do
    receive do
      {:query, ^ref} -> query_count(ref, count + 1)
    after
      0 -> count
    end
  end
end
