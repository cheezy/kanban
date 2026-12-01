defmodule Kanban.ArchivesTest do
  @moduledoc """
  Tests for `Kanban.Archives` — the read API for the workspace Archive
  view. Covers `list_archived/1` (ordering, preloads, :reason and :scope
  filtering, the legacy nil-reason-treated-as-completed rule) and
  `archive_stats/1` (the total and completed counters).
  """
  use Kanban.DataCase

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Accounts.Scope
  alias Kanban.Archives
  alias Kanban.Tasks

  setup do
    user = user_fixture()
    board = board_fixture(user)
    column = column_fixture(board)
    %{user: user, board: board, column: column}
  end

  defp archived_task!(column, attrs) do
    base = %{archived_at: DateTime.utc_now() |> DateTime.truncate(:second)}

    # :wontdo / :deferred / :cancelled reasons require an archive_note
    # at the changeset layer. Fill one in when callers don't, so the
    # tests stay focused on Archives behavior, not Task validation.
    attrs_with_note =
      case Map.get(attrs, :archive_reason) do
        reason when reason in [:wontdo, :deferred, :cancelled] ->
          Map.put_new(attrs, :archive_note, "Default test note for #{reason}")

        _ ->
          attrs
      end

    {:ok, task} =
      column
      |> task_fixture()
      |> Tasks.update_task(Map.merge(base, attrs_with_note))

    task
  end

  # A reasonless row counts as :completed only when the task completed.
  defp mark_completed!(task) do
    Kanban.Tasks.Task
    |> Ecto.Query.where([t], t.id == ^task.id)
    |> Repo.update_all(set: [status: :completed, completed_at: DateTime.utc_now(:second)])

    task
  end

  describe "list_archived/1 — base behaviour" do
    test "returns an empty list when no tasks are archived" do
      assert Archives.list_archived() == []
    end

    test "excludes non-archived tasks", %{column: column} do
      _live = task_fixture(column)
      assert Archives.list_archived() == []
    end

    test "returns archived tasks newest-first by archived_at",
         %{column: column} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      older = archived_task!(column, %{archived_at: DateTime.add(now, -3600, :second)})
      newer = archived_task!(column, %{archived_at: now})

      ids = Archives.list_archived() |> Enum.map(& &1.id)
      assert ids == [newer.id, older.id]
    end

    test "preloads :column and :archived_by", %{column: column, user: user} do
      archived_task!(column, %{archive_reason: :completed, archived_by_id: user.id})

      [task] = Archives.list_archived()
      assert %Kanban.Columns.Column{} = task.column
      assert %Kanban.Accounts.User{id: id} = task.archived_by
      assert id == user.id
    end
  end

  describe "list_archived/1 — :reason filter" do
    test "filters to a specific reason", %{column: column} do
      archived_task!(column, %{archive_reason: :completed})
      keeper = archived_task!(column, %{archive_reason: :cancelled})

      ids = Archives.list_archived(reason: :cancelled) |> Enum.map(& &1.id)
      assert ids == [keeper.id]
    end

    test "reason :completed includes reasonless rows only when the task completed",
         %{column: column} do
      explicit = archived_task!(column, %{archive_reason: :completed})
      done = column |> archived_task!(%{archive_reason: nil}) |> mark_completed!()
      _never_done = archived_task!(column, %{archive_reason: nil})
      _other = archived_task!(column, %{archive_reason: :cancelled})

      ids = Archives.list_archived(reason: :completed) |> Enum.map(& &1.id) |> Enum.sort()
      assert ids == Enum.sort([explicit.id, done.id])
    end

    test "reason nil returns every reason including legacy", %{column: column} do
      archived_task!(column, %{archive_reason: :completed})
      archived_task!(column, %{archive_reason: nil})
      archived_task!(column, %{archive_reason: :cancelled})

      assert length(Archives.list_archived()) == 3
      assert length(Archives.list_archived(reason: nil)) == 3
    end
  end

  describe "list_archived/1 — :scope filter" do
    test "excludes tasks on boards the scoped user cannot access",
         %{column: column} do
      archived_task!(column, %{archive_reason: :completed})

      other_user = user_fixture()
      other_scope = Scope.for_user(other_user)

      assert Archives.list_archived(scope: other_scope) == []
    end

    test "includes tasks on boards the scoped user owns",
         %{column: column, user: user} do
      archived_task!(column, %{archive_reason: :completed})
      scope = Scope.for_user(user)

      assert [_one] = Archives.list_archived(scope: scope)
    end

    test "scope: nil returns everything", %{column: column} do
      archived_task!(column, %{archive_reason: :completed})
      assert [_one] = Archives.list_archived(scope: nil)
    end
  end

  describe "list_archived_for_board/1" do
    test "returns only archived tasks on the given board",
         %{column: column, user: user} do
      _own = archived_task!(column, %{archive_reason: :completed})

      other = board_fixture(user_fixture())
      other_column = column_fixture(other)
      _foreign = archived_task!(other_column, %{archive_reason: :completed})

      ids = column.board_id |> Kanban.Archives.list_archived_for_board() |> Enum.map(& &1.id)
      assert length(ids) == 1
      assert _user = user
    end

    test "orders results newest-first by archived_at", %{column: column} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)
      older = archived_task!(column, %{archived_at: DateTime.add(now, -3600, :second)})
      newer = archived_task!(column, %{archived_at: now})

      ids = column.board_id |> Kanban.Archives.list_archived_for_board() |> Enum.map(& &1.id)
      assert ids == [newer.id, older.id]
    end

    test "loads :column, :assigned_to, :archived_by, :duplicate_of and :parent",
         %{column: column, user: user} do
      canonical = task_fixture(column)

      archived_task!(column, %{
        archive_reason: :duplicate,
        duplicate_of_id: canonical.id,
        archived_by_id: user.id,
        assigned_to_id: user.id
      })

      [task] = Kanban.Archives.list_archived_for_board(column.board_id)
      assert %Kanban.Columns.Column{} = task.column
      assert %Kanban.Accounts.User{id: _} = task.archived_by
      assert %Kanban.Accounts.User{id: _} = task.assigned_to
      assert %Kanban.Tasks.Task{id: canonical_id} = task.duplicate_of
      assert canonical_id == canonical.id
      # :parent is loaded but nil here (no parent goal); the assoc should
      # NOT be %Ecto.Association.NotLoaded{}.
      refute match?(%Ecto.Association.NotLoaded{}, task.parent)
    end
  end

  describe "list_archived_for_board/1 — slim rows (D486)" do
    # Production-sized payloads: a completed task carries tens of KB here.
    defp make_heavy!(task) do
      big = String.duplicate("x", 20_000)

      Kanban.Tasks.Task
      |> Ecto.Query.where([t], t.id == ^task.id)
      |> Repo.update_all(
        set: [
          description: big,
          review_report: big,
          reviewer_result: %{"report" => big},
          explorer_result: %{"summary" => big},
          changed_files: [%{"path" => "lib/a.ex", "diff" => big}],
          workflow_steps: [%{"name" => "explorer", "dispatched" => true}]
        ]
      )

      task
    end

    # Counts repo queries run by the calling process or by a process it
    # started (Ecto's parallel preload tasks carry it in $callers).
    defp count_queries(fun) do
      ref = :counters.new(1, [])
      owner = self()
      handler_id = "d486-qc-#{System.unique_integer([:positive])}"

      :telemetry.attach(
        handler_id,
        [:kanban, :repo, :query],
        fn _event, _measurements, _metadata, _config ->
          if self() == owner or owner in Process.get(:"$callers", []),
            do: :counters.add(ref, 1, 1)
        end,
        nil
      )

      try do
        fun.()
      after
        :telemetry.detach(handler_id)
      end

      :counters.get(ref, 1)
    end

    test "list_archived_for_board/1 returns the row fields and leaves the heavy fields unloaded",
         %{column: column, user: user} do
      goal = column |> task_fixture(%{type: :goal, title: "Ship it"}) |> make_heavy!()

      task =
        column
        |> archived_task!(%{
          title: "Archived row",
          archive_reason: :completed,
          parent_id: goal.id,
          assigned_to_id: user.id,
          archived_by_id: user.id
        })
        |> mark_completed!()
        |> make_heavy!()

      Kanban.Tasks.Task
      |> Ecto.Query.where([t], t.id == ^task.id)
      |> Repo.update_all(set: [time_spent_minutes: 42])

      [row] = Archives.list_archived_for_board(column.board_id)

      assert row.id == task.id
      assert row.identifier == task.identifier
      assert row.title == "Archived row"
      assert row.type == task.type
      assert row.status == :completed
      assert %DateTime{} = row.completed_at
      assert %DateTime{} = row.archived_at
      assert row.archive_reason == :completed
      assert row.time_spent_minutes == 42
      assert row.parent_id == goal.id
      assert %NaiveDateTime{} = row.inserted_at
      assert %Kanban.Accounts.User{id: user_id, email: email} = row.assigned_to
      assert user_id == user.id and email == user.email
      assert %Kanban.Accounts.User{id: ^user_id} = row.archived_by
      assert %Kanban.Columns.Column{name: name} = row.column
      assert name == column.name

      assert row.reviewer_result == nil
      assert row.review_report == nil
      assert row.explorer_result == nil
      assert row.description == nil
      assert row.changed_files == []
      assert row.workflow_steps == []
    end

    test "list_archived_for_board/1 loads the goal as a %Task{} with id, identifier and title only",
         %{column: column} do
      goal = column |> task_fixture(%{type: :goal, title: "Ship it"}) |> make_heavy!()
      canonical = column |> task_fixture(%{title: "Canonical"}) |> make_heavy!()

      archived_task!(column, %{
        parent_id: goal.id,
        archive_reason: :duplicate,
        duplicate_of_id: canonical.id
      })

      [row] = Archives.list_archived_for_board(column.board_id)

      assert %Kanban.Tasks.Task{id: goal_id, identifier: goal_identifier, title: "Ship it"} =
               row.parent

      assert goal_id == goal.id and goal_identifier == goal.identifier
      assert %NaiveDateTime{} = row.parent.inserted_at
      assert row.parent.description == nil
      assert row.parent.review_report == nil
      assert row.parent.changed_files == []

      assert %Kanban.Tasks.Task{identifier: dup_identifier, title: "Canonical"} = row.duplicate_of
      assert dup_identifier == canonical.identifier
      assert row.duplicate_of.description == nil
      assert row.duplicate_of.reviewer_result == nil
    end

    test "list_archived_for_board/1 runs a bounded number of queries",
         %{column: column, user: user} do
      other_user = user_fixture()
      archived_task!(column, %{archive_reason: :completed})

      one_row = count_queries(fn -> Archives.list_archived_for_board(column.board_id) end)

      goal = task_fixture(column, %{type: :goal})
      canonical = task_fixture(column)

      for assignee <- [user, other_user], _ <- 1..3 do
        archived_task!(column, %{
          parent_id: goal.id,
          assigned_to_id: assignee.id,
          archived_by_id: other_user.id,
          archive_reason: :duplicate,
          duplicate_of_id: canonical.id
        })
      end

      many_rows = count_queries(fn -> Archives.list_archived_for_board(column.board_id) end)

      assert one_row == 1
      assert many_rows == 1
      assert length(Archives.list_archived_for_board(column.board_id)) == 7
    end

    test "list_archived_for_board/1 still scopes to the board", %{column: column} do
      own = archived_task!(column, %{archive_reason: :completed})

      other_column = column_fixture(board_fixture(user_fixture()))
      other_goal = task_fixture(other_column, %{type: :goal})
      _foreign = archived_task!(other_column, %{parent_id: other_goal.id})

      assert [row] = Archives.list_archived_for_board(column.board_id)
      assert row.id == own.id
      assert row.parent == nil
    end

    test "a goal or duplicate on another board is never shown or exported",
         %{column: column} do
      other_column = column_fixture(board_fixture(user_fixture()))
      foreign_goal = task_fixture(other_column, %{title: "Foreign goal", type: :goal})
      foreign_dup = task_fixture(other_column, %{title: "Foreign duplicate"})
      own = archived_task!(column, %{archive_reason: :completed})

      # No user-facing path links across boards; write the links directly.
      Kanban.Tasks.Task
      |> Ecto.Query.where([t], t.id == ^own.id)
      |> Repo.update_all(set: [parent_id: foreign_goal.id, duplicate_of_id: foreign_dup.id])

      assert [row] = Archives.list_archived_for_board(column.board_id)
      assert row.id == own.id
      assert row.parent == nil
      assert row.duplicate_of == nil

      csv = Archives.export_csv_for_board(column.board_id)
      refute csv =~ "Foreign goal"
      refute csv =~ foreign_goal.identifier
    end

    test "list_archived_for_board/1 returns [] for a board with no archived tasks",
         %{column: column} do
      _live = task_fixture(column)

      assert Archives.list_archived_for_board(column.board_id) == []
      assert count_queries(fn -> Archives.list_archived_for_board(column.board_id) end) == 1
    end

    test "rows keep nil associations for a missing assignee, archiver, goal or duplicate",
         %{column: column} do
      archived_task!(column, %{archive_reason: :completed})

      [row] = Archives.list_archived_for_board(column.board_id)

      assert row.assigned_to == nil
      assert row.archived_by == nil
      assert row.parent == nil
      assert row.duplicate_of == nil
    end

    test "export_csv_for_board/1 output is unchanged", %{column: column, user: user} do
      goal = task_fixture(column, %{type: :goal, title: "=SUM(A1)"})

      archived_task!(column, %{
        title: "+formula title",
        parent_id: goal.id,
        assigned_to_id: user.id,
        archived_by_id: user.id,
        archive_reason: :wontdo,
        archive_note: "not now"
      })

      column |> archived_task!(%{title: "Plain, \"quoted\""}) |> mark_completed!()

      # The full rows the export read before D486, built the old way.
      full_rows =
        Kanban.Tasks.Task
        |> Ecto.Query.join(:inner, [t], c in assoc(t, :column))
        |> Ecto.Query.where([t, c], c.board_id == ^column.board_id and not is_nil(t.archived_at))
        |> Ecto.Query.order_by([t], desc: t.archived_at, desc: t.id)
        |> Repo.all()
        |> Repo.preload([:column, :assigned_to, :archived_by, :duplicate_of, :parent])

      csv = Archives.export_csv_for_board(column.board_id)

      assert csv == Archives.build_csv(full_rows)
      assert csv =~ "'+formula title"
      assert csv =~ "'=SUM(A1)"
    end
  end

  describe "archive_stats_for_board/1" do
    test "returns the same bucket shape as archive_stats/1 but scoped to one board",
         %{column: column} do
      archived_task!(column, %{archive_reason: :completed})
      archived_task!(column, %{archive_reason: :cancelled})

      other = board_fixture(user_fixture())
      other_column = column_fixture(other)
      archived_task!(other_column, %{archive_reason: :completed})

      stats = Kanban.Archives.archive_stats_for_board(column.board_id)

      assert stats.total == 2
      assert stats.completed == 1
    end

    test "returns the zero map for a board with no archived tasks",
         %{column: column} do
      assert Kanban.Archives.archive_stats_for_board(column.board_id) == %{
               total: 0,
               completed: 0
             }
    end
  end

  describe "effective_reason/1" do
    test "uses the archive reason when set, else whether the task completed" do
      alias Kanban.Tasks.Task

      assert Archives.effective_reason(%Task{archive_reason: :wontdo}) == :wontdo
      assert Archives.effective_reason(%Task{archive_reason: :completed}) == :completed

      assert Archives.effective_reason(%Task{completed_at: DateTime.utc_now(:second)}) ==
               :completed

      assert Archives.effective_reason(%Task{status: :completed}) == :completed
      assert Archives.effective_reason(%Task{status: :in_progress}) == :none
      assert Archives.effective_reason(%{archive_reason: nil}) == :none
    end
  end

  describe "archive_stats/1" do
    test "returns zeros for an empty archive" do
      assert Archives.archive_stats() == %{total: 0, completed: 0}
    end

    test "counts the total across every archived task regardless of reason",
         %{column: column} do
      archived_task!(column, %{archive_reason: :completed})
      archived_task!(column, %{archive_reason: :cancelled})
      archived_task!(column, %{archive_reason: nil})

      assert Archives.archive_stats().total == 3
    end

    test "buckets :completed including reasonless rows whose task completed", %{
      column: column
    } do
      archived_task!(column, %{archive_reason: :completed})
      column |> archived_task!(%{archive_reason: nil}) |> mark_completed!()
      archived_task!(column, %{archive_reason: nil})
      archived_task!(column, %{archive_reason: :cancelled})

      assert Archives.archive_stats() == %{total: 4, completed: 2}
      assert Archives.archive_stats_for_board(column.board_id) == %{total: 4, completed: 2}
    end

    test "is scope-aware", %{column: column} do
      archived_task!(column, %{archive_reason: :completed})

      other_scope = Scope.for_user(user_fixture())

      assert Archives.archive_stats(scope: other_scope) == %{total: 0, completed: 0}
    end
  end

  describe "export_csv_for_board/1" do
    @export_events [
      [:kanban, :export, :start],
      [:kanban, :export, :stop],
      [:kanban, :export, :exception]
    ]

    test "csv export emits span", %{board: board, column: column} do
      archived_task!(column, %{title: "Counted", archive_reason: :completed})
      attach_telemetry(@export_events)

      Archives.export_csv_for_board(board.id)

      assert_receive {:telemetry_event, [:kanban, :export, :start], %{system_time: _}, start_meta}

      assert %{kind: :archive_csv, format: :csv} = start_meta

      assert_receive {:telemetry_event, [:kanban, :export, :stop],
                      %{duration: duration, row_count: 1}, stop_meta}

      assert is_integer(duration) and duration >= 0
      assert Map.delete(stop_meta, :telemetry_span_context) == %{kind: :archive_csv, format: :csv}
    end

    test "failed export emits exception" do
      attach_telemetry(@export_events)

      # An id outside the bigint range fails to encode in the query, so the
      # export raises after the span has started.
      assert_raise DBConnection.EncodeError, fn ->
        Archives.export_csv_for_board(9_223_372_036_854_775_808)
      end

      assert_receive {:telemetry_event, [:kanban, :export, :exception], %{duration: _}, metadata}

      # :telemetry replaces the span's kind with the error class here; the
      # format is kept.
      assert %{kind: :error, format: :csv, reason: %DBConnection.EncodeError{}} = metadata
      refute_received {:telemetry_event, [:kanban, :export, :stop], _, _}
    end

    test "emits the header row even when the archive is empty", %{board: board} do
      csv = Archives.export_csv_for_board(board.id)

      assert csv ==
               "Identifier,Title,Type,Goal,Assignee,Archive Reason,Archived At,Archived By\r\n"
    end

    test "emits one data row per archived task with the expected columns",
         %{board: board, column: column, user: user} do
      assignee = user_fixture(%{name: "Ada Lovelace"})

      archived_task!(column, %{
        title: "Ship it",
        assigned_to_id: assignee.id,
        archived_by_id: user.id,
        archive_reason: :completed
      })

      [header, row | _] = board.id |> Archives.export_csv_for_board() |> String.split("\r\n")

      assert header ==
               "Identifier,Title,Type,Goal,Assignee,Archive Reason,Archived At,Archived By"

      assert row =~ "Ship it"
      assert row =~ "Ada Lovelace"
      assert row =~ "completed"
    end

    test "a reasonless row is completed when the task completed, blank otherwise",
         %{board: board, column: column} do
      done =
        column |> archived_task!(%{title: "Finished", archive_reason: nil}) |> mark_completed!()

      archived_task!(column, %{title: "Abandoned", archive_reason: nil})

      [_header | rows] = board.id |> Archives.export_csv_for_board() |> String.split("\r\n")

      # Columns: Identifier,Title,Type,Goal,Assignee,Reason,...
      reasons =
        rows
        |> Enum.reject(&(&1 == ""))
        |> Map.new(fn row ->
          fields = String.split(row, ",")
          {Enum.at(fields, 1), Enum.at(fields, 5)}
        end)

      assert reasons == %{done.title => "completed", "Abandoned" => ""}
    end

    test "falls back name -> email -> blank for the assignee column",
         %{board: board, column: column} do
      no_name = user_fixture(%{name: nil})
      archived_task!(column, %{title: "Email assignee", assigned_to_id: no_name.id})

      [_header, row | _] = board.id |> Archives.export_csv_for_board() |> String.split("\r\n")
      assert row =~ no_name.email
    end

    test "renders a blank assignee cell when unassigned",
         %{board: board, column: column} do
      archived_task!(column, %{title: "Nobody"})

      [_header, row | _] = board.id |> Archives.export_csv_for_board() |> String.split("\r\n")
      # Assignee is the 5th column (index 4); unassigned -> empty cell.
      assert row |> String.split(",") |> Enum.at(4) == ""
    end
  end

  describe "build_csv/1 — RFC-4180 quoting and formula-injection guard" do
    test "quotes and escapes fields containing commas, quotes, and newlines" do
      task = %Tasks.Task{
        identifier: "W1",
        title: ~s(a, "b" and\nc),
        type: :work,
        archive_reason: :completed,
        archived_at: ~U[2026-06-26 12:00:00Z]
      }

      [_header, row] = [task] |> Archives.build_csv() |> String.split("\r\n", trim: true)
      # The title field is wrapped in quotes with the embedded quote doubled.
      assert row =~ ~s("a, ""b"" and\nc")
    end

    test "neutralizes leading formula-trigger characters" do
      for trigger <- ["=", "+", "-", "@"] do
        task = %Tasks.Task{
          identifier: "W1",
          title: "#{trigger}HYPERLINK(\"http://evil\")",
          type: :work,
          archive_reason: :completed,
          archived_at: ~U[2026-06-26 12:00:00Z]
        }

        [_header, row] = [task] |> Archives.build_csv() |> String.split("\r\n", trim: true)
        # The cell is prefixed with a single quote (and RFC-4180 quoted because
        # it contains a quote), so it never executes as a formula.
        assert row =~ "'#{trigger}HYPERLINK"
      end
    end

    test "renders blank cells for an absent assignee, goal, and archiver" do
      task = %Tasks.Task{
        identifier: "W1",
        title: "Plain",
        type: :work,
        archive_reason: :completed,
        archived_at: ~U[2026-06-26 12:00:00Z],
        assigned_to: nil,
        parent: nil,
        archived_by: nil
      }

      [_header, row] = [task] |> Archives.build_csv() |> String.split("\r\n", trim: true)
      assert row == "W1,Plain,work,,,completed,2026-06-26T12:00:00Z,"
    end
  end
end
