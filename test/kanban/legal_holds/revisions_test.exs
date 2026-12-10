defmodule Kanban.LegalHolds.RevisionsTest do
  @moduledoc """
  The revision triggers and the guard on `legal_hold_revisions` (W2879,
  design §6.5, §7.2 and §7.3), driven through the contexts and through direct
  statements.

  Every hold here lives in the sandbox transaction and is rolled back. In the
  sandbox a transaction-local `kanban.current_user_id` lasts until the test
  ends (its transactions are savepoints), so `clear_actor/0` empties it
  before any assertion that the actor is unknown.
  """
  # async: false: the released-hold fixture and TRUNCATE take table locks held
  # until the sandbox rolls back.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.LabelsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts
  alias Kanban.Accounts.Scope
  alias Kanban.Labels
  alias Kanban.LegalHolds.Revision
  alias Kanban.LegalHolds.Revisions
  alias Kanban.Tasks
  alias Kanban.Tasks.ClaimRelease
  alias Kanban.Tasks.Comments
  alias Kanban.Tasks.Task

  setup do
    user = user_fixture()
    board = board_fixture(user)
    column = column_fixture(board)
    task = task_fixture(column, %{description: "First description"})
    %{board: board, organization: organization, hold: hold} = held_board_fixture(board, user)

    %{
      user: user,
      scope: Scope.for_user(user),
      board: board,
      column: column,
      task: task,
      organization: organization,
      hold: hold
    }
  end

  test "editing a held task's title writes one task revision with the earlier title only",
       %{user: user, board: board, task: task, hold: hold} do
    [revision] =
      revisions_during(fn ->
        {:ok, _} = Tasks.update_task(task, %{title: "Second title", position: 900}, actor: user)
      end)

    assert revision.entity_type == :task
    assert revision.entity_id == task.id
    assert revision.task_id == task.id
    assert revision.board_id == board.id
    assert revision.hold_ids == [hold.id]
    assert revision.before == %{"title" => task.title}

    # Writing the same value back changes nothing kept.
    assert revisions_during(fn ->
             Repo.query!(
               "UPDATE tasks SET title = title, description = description WHERE id = $1",
               [
                 task.id
               ]
             )
           end) == []

    # A large description edit stores that one column, not the whole row.
    large = String.duplicate("A long description. ", 2_000)
    Repo.query!("UPDATE tasks SET description = $2 WHERE id = $1", [task.id, large])

    [revision] =
      revisions_during(fn ->
        current = Repo.get!(Task, task.id)
        {:ok, _} = Tasks.update_task(current, %{description: "Short"})
      end)

    assert revision.before == %{"description" => large}
  end

  test "editing a held comment writes one comment revision with the earlier content",
       %{scope: scope, task: task} do
    {:ok, comment} = Comments.create_comment(scope, task, %{"content" => "First words"})

    [revision] =
      revisions_during(fn ->
        {:ok, _} = Comments.update_comment(scope, comment, %{"content" => "Second words"})
      end)

    assert revision.entity_type == :comment
    assert revision.entity_id == comment.id
    assert revision.task_id == task.id
    assert revision.before == %{"content" => "First words"}
  end

  test "unarchiving a held task keeps archived_at, archive_reason, archive_note, archived_by_id and duplicate_of_id",
       %{user: user, column: column, task: task} do
    original = task_fixture(column)

    Repo.query!(
      """
      UPDATE tasks SET archived_at = now(), archive_reason = 'duplicate', archive_note = 'Same work',
                       archived_by_id = $2, duplicate_of_id = $3
       WHERE id = $1
      """,
      [task.id, user.id, original.id]
    )

    archived = Repo.get!(Task, task.id)

    [revision] =
      revisions_during(fn -> {:ok, _} = Tasks.unarchive_task(archived) end)

    assert revision.entity_type == :task

    assert revision.before == %{
             "archived_at" => NaiveDateTime.to_iso8601(archived.archived_at),
             "archive_reason" => "duplicate",
             "archive_note" => "Same work",
             "archived_by_id" => user.id,
             "duplicate_of_id" => original.id
           }
  end

  test "removing a label from a held task keeps the label id and name, and renaming a carried label keeps its old name",
       %{scope: scope, board: board, task: task} do
    kept = label_fixture(board, %{name: "Kept"})
    removed = label_fixture(board, %{name: "Removed"})
    unused = label_fixture(board, %{name: "Unused"})

    assert revisions_during(fn ->
             {:ok, _} = Labels.set_task_labels(scope, task, [kept.id, removed.id])
           end) == []

    [revision] =
      revisions_during(fn ->
        {:ok, _} = Labels.set_task_labels(scope, task, [kept.id])
      end)

    assert revision.entity_type == :task_label
    assert revision.task_id == task.id
    assert revision.before == %{"label_id" => removed.id, "name" => "Removed"}

    # Saving the same labels again removes nothing.
    assert revisions_during(fn ->
             {:ok, _} = Labels.set_task_labels(scope, task, [kept.id])
           end) == []

    [revision] =
      revisions_during(fn ->
        {:ok, _} = Labels.update_label(scope, kept, %{name: "Renamed"})
      end)

    assert revision.entity_type == :label
    assert revision.entity_id == kept.id
    assert revision.task_id == nil
    assert revision.board_id == board.id
    assert revision.before == %{"name" => "Kept"}

    # A label no task carries keeps nothing when renamed.
    assert revisions_during(fn ->
             {:ok, _} = Labels.update_label(scope, unused, %{name: "Still unused"})
           end) == []
  end

  test "position, move, claim and assignment updates write no revision, but clearing an assignment does",
       %{user: user, board: board, task: task} do
    other = user_fixture()
    ready = column_fixture(board, %{name: "Ready"})
    doing = column_fixture(board, %{name: "Doing"})

    assert revisions_during(fn ->
             {:ok, task} = Tasks.update_task(task, %{position: 500})
             {:ok, _} = Tasks.move_task(task, ready, 0)
           end) == []

    # A claim: assigned, in progress, claimed, and moved to Doing.
    assert revisions_during(fn ->
             task = Repo.get!(Task, task.id)
             now = DateTime.utc_now(:second)

             task
             |> Ecto.Changeset.change(%{
               status: :in_progress,
               claimed_at: now,
               claim_expires_at: DateTime.add(now, 3600),
               assigned_to_id: user.id,
               column_id: doing.id,
               position: 0
             })
             |> Repo.update!()
           end) == []

    # Reassigning from one user to another.
    assert revisions_during(fn ->
             Repo.query!("UPDATE tasks SET assigned_to_id = $2 WHERE id = $1", [task.id, other.id])

             Repo.query!("UPDATE tasks SET assigned_to_id = $2 WHERE id = $1", [task.id, user.id])
           end) == []

    # The claim release clears the claim, the assignee, the column and the
    # position together: only the cleared assignee is kept.
    [revision] = revisions_during(fn -> [_] = ClaimRelease.release(user.id, [board.id]) end)

    assert revision.before == %{"assigned_to_id" => user.id}
    assert Repo.get!(Task, task.id).column_id == ready.id
  end

  test "deleting an account keeps all nine cleared author columns as revisions",
       %{scope: scope, task: task} do
    author = user_fixture()
    admin = admin_fixture()
    {:ok, comment} = Comments.create_comment(scope, task, %{"content" => "Authored"})
    attachment = attachment_fixture(task, uploaded_by: author)

    %{rows: [[history_id]]} =
      Repo.query!(
        "INSERT INTO task_history (type, task_id, from_user_id, to_user_id, inserted_at) " <>
          "VALUES ('assignment', $1, $2, $2, now()) RETURNING id",
        [task.id, author.id]
      )

    Repo.query!(
      """
      UPDATE tasks SET created_by_id = $2, completed_by_id = $2, reviewed_by_id = $2,
                       archived_by_id = $2, assigned_to_id = $2
       WHERE id = $1
      """,
      [task.id, author.id]
    )

    Repo.query!("UPDATE task_comments SET author_user_id = $2 WHERE id = $1", [
      comment.id,
      author.id
    ])

    revisions = revisions_during(fn -> {:ok, _} = Accounts.delete_user(author, admin) end)

    kept =
      for revision <- revisions, {column_name, value} <- revision.before do
        {revision.entity_type, revision.entity_id, column_name, value}
      end

    assert Enum.sort(kept) ==
             Enum.sort([
               {:task, task.id, "created_by_id", author.id},
               {:task, task.id, "completed_by_id", author.id},
               {:task, task.id, "reviewed_by_id", author.id},
               {:task, task.id, "archived_by_id", author.id},
               {:task, task.id, "assigned_to_id", author.id},
               {:comment, comment.id, "author_user_id", author.id},
               {:history, history_id, "from_user_id", author.id},
               {:history, history_id, "to_user_id", author.id},
               {:attachment, attachment.id, "uploaded_by_id", author.id}
             ])

    # A comment edited after its author is gone still keeps its content.
    [revision] =
      revisions_during(fn ->
        Repo.query!("UPDATE task_comments SET content = 'Edited' WHERE id = $1", [comment.id])
      end)

    assert revision.before == %{"content" => "Authored"}
  end

  test "nothing is written on an unheld board", %{user: user} do
    column = user |> board_fixture() |> column_fixture()
    unheld = task_fixture(column)

    released_board = board_fixture(user)
    released_column = column_fixture(released_board)
    released_task = task_fixture(released_column)
    %{hold: hold} = held_board_fixture(released_board, user)
    release_legal_hold_fixture(hold, user)

    assert revisions_during(fn ->
             {:ok, _} = Tasks.update_task(unheld, %{title: "Changed"})
             {:ok, _} = Tasks.update_task(released_task, %{title: "Changed too"})
           end) == []
  end

  test "hold_ids records every active hold covering the board when the revision is written",
       %{user: user, board: board, task: task, organization: org, hold: board_hold} do
    workspace_hold =
      legal_hold_fixture(org, user, scope_type: :workspace, scope_id: board.workspace_id)

    org_hold = legal_hold_fixture(org, user)

    released_legal_hold_fixture(org, user, scope_type: :board, scope_id: board.id)

    [revision] =
      revisions_during(fn -> {:ok, _} = Tasks.update_task(task, %{title: "Changed"}) end)

    assert revision.hold_ids == Enum.sort([board_hold.id, workspace_hold.id, org_hold.id])
  end

  test "a bulk archive by update_all writes one revision per changed held row",
       %{board: board, column: column, task: task} do
    second = task_fixture(column)
    recent = task_fixture(column)
    long_ago = :second |> DateTime.utc_now() |> DateTime.add(-40, :day)

    Repo.query!(
      "UPDATE tasks SET status = 'completed', completed_at = $2 WHERE id = ANY($1)",
      [[task.id, second.id], long_ago]
    )

    Repo.query!("UPDATE tasks SET status = 'completed', completed_at = now() WHERE id = $1", [
      recent.id
    ])

    revisions =
      revisions_during(fn ->
        {:ok, 2} = Tasks.bulk_archive_completed_tasks_older_than(board.id, 30)
      end)

    assert revisions |> Enum.map(& &1.entity_id) |> Enum.sort() == Enum.sort([task.id, second.id])

    for revision <- revisions do
      assert revision.before["archived_at"] == nil
      assert Map.has_key?(revision.before, "archived_at")
      assert Map.has_key?(revision.before, "archive_reason")
      refute Map.has_key?(revision.before, "updated_at")
    end
  end

  test "changed_by_id is the actor inside a context that knows them and null otherwise",
       %{user: user, scope: scope, board: board, column: column, task: task} do
    label = label_fixture(board, %{name: "Before"})
    {:ok, _} = Labels.set_task_labels(scope, task, [label.id])
    {:ok, comment} = Comments.create_comment(scope, task, %{"content" => "First"})
    goal = task_fixture(column, %{type: :goal})
    Repo.query!("UPDATE tasks SET assigned_to_id = $2 WHERE id = $1", [goal.id, user.id])
    goal = Repo.get!(Task, goal.id)

    # The setting is emptied before each step, so no step's actor can leak
    # into the next one's revision.
    steps = [
      {:task, fn -> Tasks.update_task(task, %{title: "By actor"}, actor: user) end},
      {:task, fn -> Tasks.update_task(goal, %{assigned_to_id: nil}, actor: user) end},
      {:comment, fn -> Comments.update_comment(scope, comment, %{"content" => "Second"}) end},
      {:label, fn -> Labels.update_label(scope, label, %{name: "After"}) end},
      {:task_label, fn -> Labels.set_task_labels(scope, task, []) end}
    ]

    for {entity_type, step} <- steps do
      clear_actor()
      [revision] = revisions_during(fn -> {:ok, _} = step.() end)
      assert revision.entity_type == entity_type
      assert revision.changed_by_id == user.id
    end

    # update_task/3 without :actor records null even after an earlier step
    # in this transaction named one.
    [unknown] =
      revisions_during(fn ->
        current = Repo.get!(Task, task.id)
        {:ok, _} = Tasks.update_task(current, %{title: "No actor"})
      end)

    assert unknown.changed_by_id == nil

    clear_actor()

    [unknown] =
      revisions_during(fn ->
        Task
        |> Repo.get!(task.id)
        |> Ecto.Changeset.change(title: "No actor either")
        |> Repo.update!()
      end)

    assert unknown.changed_by_id == nil
  end

  test "changed_by_id reads null, and the edit succeeds, when the setting reads back as an empty string after an earlier transaction",
       %{user: user, task: task} do
    {:ok, _} = Tasks.update_task(task, %{title: "By actor"}, actor: user)

    # What a pooled connection reads after an earlier transaction set it.
    clear_actor()
    assert %{rows: [[""]]} = Repo.query!("SELECT current_setting('kanban.current_user_id', true)")

    [revision] =
      revisions_during(fn ->
        Repo.query!("UPDATE tasks SET title = 'Plain update' WHERE id = $1", [task.id])
      end)

    assert revision.changed_by_id == nil
    assert revision.before == %{"title" => "By actor"}
    assert Repo.get!(Task, task.id).title == "Plain update"
  end

  test "refuses changing a revision, truncating legal_hold_revisions, and deleting a revision while a hold it was kept for is active",
       %{task: task, hold: hold} do
    [revision] =
      revisions_during(fn -> {:ok, _} = Tasks.update_task(task, %{title: "Changed"}) end)

    for {sql, params} <- [
          {"UPDATE legal_hold_revisions SET before = '{}' WHERE id = $1", [revision.id]},
          {"UPDATE legal_hold_revisions SET hold_ids = '{}' WHERE id = $1", [revision.id]},
          {"DELETE FROM legal_hold_revisions WHERE id = $1", [revision.id]},
          {"TRUNCATE legal_hold_revisions", []}
        ] do
      message = refused(sql, params)
      assert message =~ "legal hold:"
      assert message =~ "legal_hold_revisions"
      refute message =~ hold.matter_name
      refute message =~ Integer.to_string(hold.id)
    end

    # The task delete that would cascade to the revision is refused too.
    refused("DELETE FROM tasks WHERE id = $1", [task.id])
    assert Repo.get!(Revision, revision.id).before == %{"title" => task.title}
  end

  test "allows deleting a revision once every hold it was kept for is released",
       %{user: user, board: board, task: task, organization: org, hold: hold} do
    workspace_hold =
      legal_hold_fixture(org, user, scope_type: :workspace, scope_id: board.workspace_id)

    [revision] =
      revisions_during(fn -> {:ok, _} = Tasks.update_task(task, %{title: "Changed"}) end)

    assert revision.hold_ids == Enum.sort([hold.id, workspace_hold.id])

    release_legal_hold_fixture(hold, user)
    refused("DELETE FROM legal_hold_revisions WHERE id = $1", [revision.id])

    release_legal_hold_fixture(workspace_hold, user)

    assert {:ok, %{num_rows: 1}} =
             attempt("DELETE FROM legal_hold_revisions WHERE id = $1", [revision.id])

    # Truncating is refused while a hold is active anywhere, even one that
    # covers no revision.
    legal_hold_fixture(org, user)
    refused("TRUNCATE legal_hold_revisions")
  end

  test "count_for_hold/1 counts the revisions that name a hold",
       %{user: user, task: task, organization: org, hold: hold} do
    empty_hold = legal_hold_fixture(org, user, scope_type: :board, scope_id: -1)

    assert Revisions.count_for_hold(hold) == 0

    {:ok, task} = Tasks.update_task(task, %{title: "Once"})
    {:ok, _} = Tasks.update_task(task, %{title: "Twice"})

    assert Revisions.count_for_hold(hold) == 2
    assert Revisions.count_for_hold(hold.id) == 2
    assert Revisions.count_for_hold(empty_hold) == 0
  end

  test "moving a held task into or out of Done (completed_at) writes no revision",
       %{task: task} do
    assert revisions_during(fn ->
             Repo.query!("UPDATE tasks SET completed_at = now() WHERE id = $1", [task.id])
             Repo.query!("UPDATE tasks SET completed_at = NULL WHERE id = $1", [task.id])
           end) == []
  end

  describe "a hold placed after an edit" do
    setup %{user: user, board: board, task: task, organization: org, hold: hold} do
      [revision] =
        revisions_during(fn -> {:ok, _} = Tasks.update_task(task, %{title: "Changed"}) end)

      assert revision.hold_ids == [hold.id]
      later = legal_hold_fixture(org, user, scope_type: :board, scope_id: board.id)
      %{revision: revision, later: later}
    end

    test "keep_for_hold/2 adds the later hold to the board's revisions once, and counts it",
         %{organization: org, revision: revision, hold: hold, later: later} do
      assert Revisions.count_for_hold(later) == 0
      assert Revisions.keep_for_hold(org.id, later) == 1
      assert Revisions.keep_for_hold(org.id, later) == 0

      assert Repo.get!(Revision, revision.id).hold_ids == [hold.id, later.id]
      assert Revisions.count_for_hold(later) == 1
    end

    test "keep_for_hold/2 leaves revisions on boards the hold doesn't cover",
         %{user: user, organization: org, revision: revision, hold: hold} do
      elsewhere = legal_hold_fixture(org, user, scope_type: :board, scope_id: -1)

      assert Revisions.keep_for_hold(org.id, elsewhere) == 0
      assert Repo.get!(Revision, revision.id).hold_ids == [hold.id]
    end

    test "releasing the first hold leaves the revision kept: the purge and a raw delete leave it",
         %{user: user, revision: revision, hold: hold} do
      released_at = :second |> DateTime.utc_now() |> DateTime.add(-40, :day)
      release_legal_hold_fixture(hold, user, released_at)

      assert Revisions.purge_released(DateTime.utc_now(), 100) == 0
      refused("DELETE FROM legal_hold_revisions WHERE id = $1", [revision.id])
      assert Repo.get(Revision, revision.id)
    end

    test "the revisions guard allows only adding hold ids",
         %{revision: revision, later: later} do
      assert {:ok, %{num_rows: 1}} =
               attempt(
                 "UPDATE legal_hold_revisions SET hold_ids = hold_ids || $2::bigint WHERE id = $1",
                 [revision.id, later.id]
               )

      refused(
        "UPDATE legal_hold_revisions SET hold_ids = hold_ids || $2::bigint, before = '{}' WHERE id = $1",
        [revision.id, later.id + 1]
      )

      refused("UPDATE legal_hold_revisions SET hold_ids = $2 WHERE id = $1", [
        revision.id,
        [later.id]
      ])
    end
  end

  # Empties the actor setting, as a pooled connection reads it after an
  # earlier transaction set it locally.
  defp clear_actor,
    do: Repo.query!("SELECT set_config('kanban.current_user_id', '', true)")

  # The revisions written while `fun` runs, oldest first.
  defp revisions_during(fun) do
    last = Revision |> select([r], coalesce(max(r.id), 0)) |> Repo.one()
    fun.()
    Revision |> where([r], r.id > ^last) |> order_by([r], r.id) |> Repo.all()
  end

  # Each statement runs in its own savepoint, so a refusal does not abort the
  # sandbox transaction for the statements after it.
  defp attempt(sql, params), do: Repo.transact(fn -> Repo.query(sql, params) end)

  defp refused(sql, params \\ []) do
    assert {:error, %Postgrex.Error{postgres: %{pg_code: "KLH01", message: message}}} =
             attempt(sql, params),
           "expected #{sql} to be refused by a legal-hold guard"

    message
  end
end
