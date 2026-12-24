defmodule Kanban.Imports.Writer.RowsTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures

  alias Kanban.Imports.Writer.Rows
  alias Kanban.Labels.Label
  alias Kanban.Labels.TaskLabel
  alias Kanban.Tasks.Task

  doctest Rows

  setup do
    user = user_fixture()
    board = board_fixture(user)
    column = column_fixture(board)

    %{user: user, board: board, column: column}
  end

  defp entry(key, overrides \\ %{}) do
    Map.merge(
      %{
        external_key: key,
        external_id: "id-" <> key,
        position: 0,
        created_at: ~U[2026-10-01 09:00:00Z],
        attrs: %{
          title: "Issue #{key}",
          type: :work,
          priority: :medium,
          complexity: :small,
          status: :open
        }
      },
      overrides
    )
  end

  defp context(user, identifier, dependencies \\ []),
    do: %{
      identifier: identifier,
      parent_id: nil,
      dependencies: dependencies,
      actor_id: user.id,
      assignee_id: nil,
      now: DateTime.utc_now()
    }

  describe "task_row/3" do
    test "validates the row and marks it imported, created when Jira created it",
         %{user: user, column: column} do
      assert {:ok, row} = Rows.task_row(column, entry("A-1"), context(user, "W1"))

      refute Map.has_key?(row, :id)
      assert row.column_id == column.id
      assert row.identifier == "W1"
      assert row.created_via == :import
      assert row.created_by_id == user.id
      assert row.dependencies == []
      assert row.inserted_at == ~N[2026-10-01 09:00:00]
      assert row.review_requested_at == nil
    end

    test "sets review_requested_at only for a task needing review",
         %{user: user, column: column} do
      review =
        entry("A-2", %{
          attrs: %{
            title: "In review",
            type: :work,
            priority: :medium,
            status: :in_progress,
            needs_review: true,
            review_status: "pending"
          }
        })

      assert {:ok, row} = Rows.task_row(column, review, context(user, "W2"))
      assert %DateTime{} = row.review_requested_at
      assert row.review_status == :pending
    end

    test "carries the dependencies, which the task changeset checks",
         %{user: user, column: column} do
      assert {:ok, %{dependencies: ["W1"]}} =
               Rows.task_row(column, entry("A-2"), context(user, "W2", ["W1"]))

      assert {:error, changeset} =
               Rows.task_row(column, entry("A-2"), context(user, "W2", ["W2"]))

      assert %{dependencies: ["cannot depend on itself"]} = errors_on(changeset)
    end

    test "archives a won't-do or cancelled row at the import time, a duplicate not yet",
         %{user: user, column: column} do
      completed_at = ~U[2026-11-02 10:00:00Z]
      context = %{context(user, "W1") | now: ~U[2026-12-01 08:00:00.123456Z]}

      done = fn archive ->
        attrs = Map.merge(entry("A-1").attrs, %{status: :completed, completed_at: completed_at})
        entry("A-1", %{attrs: attrs, archive: archive})
      end

      for reason <- [:wontdo, :cancelled] do
        archive = %{reason: reason, note: "Imported: Why", original_id: nil}
        assert {:ok, row} = Rows.task_row(column, done.(archive), context)
        assert {row.archived_at, row.archive_reason} == {~U[2026-12-01 08:00:00Z], reason}
        assert row.completed_at == completed_at
        assert {row.archive_note, row.archived_by_id} == {"Imported: Why", nil}
      end

      for archive <- [nil, %{reason: :duplicate, note: nil, original_id: "id-A-2"}] do
        assert {:ok, row} = Rows.task_row(column, done.(archive), context)
        assert {row.archived_at, row.archive_reason, row.archive_note} == {nil, nil, nil}
      end
    end

    test "assigns the row, completed by its assignee only when it is a task that was done",
         %{user: user, column: column} do
      context = %{context(user, "W1") | assignee_id: user.id}

      people = fn attrs, archive ->
        attrs = Map.merge(entry("A-1").attrs, attrs)

        {:ok, row} =
          Rows.task_row(column, entry("A-1", %{attrs: attrs, archive: archive}), context)

        {row.assigned_to_id, row.completed_by_id}
      end

      done = %{status: :completed, completed_at: ~U[2026-11-02 10:00:00Z]}
      wontdo = %{reason: :wontdo, note: "Imported: Won't Do", original_id: nil}

      assert people.(%{}, nil) == {user.id, nil}
      assert people.(done, nil) == {user.id, user.id}
      assert people.(done, wontdo) == {user.id, nil}
      goal = Map.put(done, :type, :goal)
      assert people.(goal, nil) == {user.id, nil}
    end

    test "returns the changeset for a row the task changeset refuses",
         %{user: user, column: column} do
      bad = put_in(entry("A-3").attrs[:title], nil)

      assert {:error, %Ecto.Changeset{} = changeset} =
               Rows.task_row(column, bad, context(user, "W3"))

      assert %{title: ["can't be blank"]} = errors_on(changeset)
    end
  end

  describe "insert_tasks/4" do
    test "inserts every row and maps identifiers to ids", %{user: user, column: column} do
      entries = [entry("A-1"), entry("A-2", %{position: 1})]
      ids = %{"A-1" => "W1", "A-2" => "W2"}

      assert {:ok, %{"W1" => id1, "W2" => id2}} =
               Rows.insert_tasks(Repo, entries, fn _ -> column end, fn e ->
                 context(user, ids[e.external_key])
               end)

      assert Repo.get!(Task, id1).identifier == "W1"
      assert Repo.get!(Task, id2).position == 1
    end

    test "inserts nothing when one row is refused", %{user: user, column: column} do
      entries = [entry("A-1"), put_in(entry("A-2", %{position: 1}).attrs[:title], nil)]

      assert {:error, {:invalid_row, "A-2", %Ecto.Changeset{}}} =
               Rows.insert_tasks(
                 Repo,
                 entries,
                 fn _ -> column end,
                 &context(user, &1.external_key)
               )

      assert Repo.aggregate(Task, :count) == 0
    end
  end

  describe "insert_labels/3" do
    test "inserts each label and maps its key to its id", %{board: board} do
      labels = [
        %{key: "backend", name: "Backend", color: "blue"},
        %{key: "urgent", name: "Urgent", color: "red"}
      ]

      assert {:ok, %{"backend" => backend, "urgent" => _}} =
               Rows.insert_labels(Repo, board.id, labels)

      assert %Label{name: "Backend", color: :blue} = Repo.get!(Label, backend)
    end

    test "stops at a label the label changeset refuses", %{board: board} do
      labels = [%{key: "x", name: String.duplicate("x", 41), color: "blue"}]

      assert {:error, {:invalid_row, _name, %Ecto.Changeset{}}} =
               Rows.insert_labels(Repo, board.id, labels)
    end
  end

  describe "insert_with_ids/3" do
    test "gives the ids in the order of the rows, over more than one chunk", %{board: board} do
      now = NaiveDateTime.utc_now(:second)
      names = for n <- 0..Rows.chunk_size(), do: "label-#{n}"

      rows =
        for name <- names,
            do: %{
              name: name,
              color: :blue,
              board_id: board.id,
              inserted_at: now,
              updated_at: now
            }

      ids = Rows.insert_with_ids(Repo, Label, rows)
      by_id = Label |> Repo.all() |> Map.new(&{&1.id, &1.name})

      assert Enum.map(ids, &by_id[&1]) == names
      assert Rows.insert_with_ids(Repo, Label, []) == []
    end
  end

  describe "insert_task_labels/3" do
    setup %{user: user, board: board, column: column} do
      {:ok, %{"W1" => task_id}} =
        Rows.insert_tasks(Repo, [entry("A-1")], fn _ -> column end, fn _ ->
          context(user, "W1")
        end)

      {:ok, %{"backend" => label_id}} =
        Rows.insert_labels(Repo, board.id, [%{key: "backend", name: "Backend", color: "blue"}])

      %{task_id: task_id, label_id: label_id}
    end

    test "attaches each label to its task", %{task_id: task_id, label_id: label_id} do
      assert {:ok, 1} = Rows.insert_task_labels(Repo, [{task_id, label_id}], DateTime.utc_now())
      assert Repo.get_by!(TaskLabel, task_id: task_id).label_id == label_id
    end

    test "inserts nothing when a pair is refused", %{task_id: task_id, label_id: label_id} do
      pairs = [{task_id, label_id}, {task_id, nil}]

      assert {:error, {:invalid_row, nil, %Ecto.Changeset{} = changeset}} =
               Rows.insert_task_labels(Repo, pairs, DateTime.utc_now())

      assert %{label_id: ["can't be blank"]} = errors_on(changeset)
      assert Repo.aggregate(TaskLabel, :count) == 0
    end
  end

  test "chunk_size/0 is 500" do
    assert Rows.chunk_size() == 500
  end

  describe "validate_each/2" do
    test "returns the rows in order" do
      entries = [%{external_key: "A-1"}, %{external_key: "A-2"}]

      assert Rows.validate_each(entries, &{:ok, &1.external_key}) == {:ok, ["A-1", "A-2"]}
    end

    test "stops at the first refused entry and names it" do
      changeset = Ecto.Changeset.change(%Task{})
      entries = [%{external_key: "A-1"}, %{external_key: "A-2"}, %{external_key: "A-3"}]

      fun = fn
        %{external_key: "A-1"} = entry -> {:ok, entry}
        %{external_key: "A-2"} -> {:error, changeset}
        _later -> flunk("validated past the refused entry")
      end

      assert Rows.validate_each(entries, fun) == {:error, {:invalid_row, "A-2", changeset}}
    end
  end
end
