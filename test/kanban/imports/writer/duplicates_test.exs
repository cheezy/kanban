defmodule Kanban.Imports.Writer.DuplicatesTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Imports.Run
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Writer.BoardPlan
  alias Kanban.Imports.Writer.Duplicates
  alias Kanban.Tasks.Task

  @completed ~U[2026-11-02 10:00:00Z]
  @imported ~U[2026-12-01 09:00:00Z]

  setup do
    organization = organization_fixture()
    user = user_fixture()
    organization_member_fixture(organization, user, :org_admin)
    workspace = org_workspace_fixture(organization)
    board = board_fixture(user, %{name: "Payments"})
    column = column_fixture(board)

    %{user: user, workspace: workspace, board: board, column: column}
  end

  defp entry(key, archive),
    do: %{external_id: "id-" <> key, external_key: key, archive: archive}

  defp wontdo(original_id),
    do: %{reason: :wontdo, note: "Imported: duplicate of PAY-12", original_id: original_id}

  defp duplicate(original_id),
    do: %{reason: :duplicate, note: nil, original_id: original_id}

  defp plan(goals, tasks),
    do: struct(BoardPlan, container_key: "PROJ", goals: goals, tasks: tasks)

  defp notes(plan), do: Enum.map(plan.goals ++ plan.tasks, &(&1.archive && &1.archive.note))

  defp link!(run, board, task, external_id) do
    Repo.insert!(%TaskLink{
      task_id: task.id,
      board_id: board.id,
      run_id: run.id,
      source: :jira_cloud,
      source_site: "https://acme.atlassian.net",
      external_id: external_id,
      key: "PAY-12"
    })
  end

  describe "name_originals/2" do
    test "names the task and board of an original this run has written", context do
      run = run_fixture(context.workspace, %{created_by_id: context.user.id})
      task = task_fixture(context.column)
      link!(run, context.board, task, "id-PAY-12")

      plan =
        plan(
          [entry("PROJ-1", wontdo("id-PAY-12"))],
          [
            entry("PROJ-2", wontdo("id-PAY-12")),
            entry("PROJ-3", wontdo("id-PAY-99")),
            entry("PROJ-4", wontdo(nil)),
            entry("PROJ-5", duplicate("id-PAY-12")),
            entry("PROJ-6", nil)
          ]
        )

      named = "Imported: duplicate of PAY-12 (#{task.identifier} on Payments)"
      key_only = "Imported: duplicate of PAY-12"

      assert plan |> Duplicates.name_originals(run) |> notes() ==
               [named, named, key_only, key_only, nil, nil]
    end

    test "does not name a task another run wrote", context do
      run = run_fixture(context.workspace, %{created_by_id: context.user.id})
      other = run_fixture(context.workspace, %{created_by_id: context.user.id})
      link!(other, context.board, task_fixture(context.column), "id-PAY-12")

      plan = plan([], [entry("PROJ-1", wontdo("id-PAY-12"))])

      assert Duplicates.name_originals(plan, run) == plan
    end

    test "leaves a plan with no such duplicate as it is" do
      plan = plan([], [entry("PROJ-1", nil), entry("PROJ-2", wontdo(nil))])

      assert Duplicates.name_originals(plan, %Run{id: 0}) == plan
    end
  end

  describe "archive_duplicates/4" do
    test "archives each duplicate at the import time, keeping updated_at", context do
      written = ~N[2026-12-01 08:00:00]
      original = task_fixture(context.column)

      task =
        context.column
        |> task_fixture()
        |> Ecto.Changeset.change(
          status: :completed,
          completed_at: @completed,
          updated_at: written
        )
        |> Repo.update!()

      ids = %{"id-PROJ-1" => task.id, "id-PROJ-2" => original.id}
      entries = [entry("PROJ-1", duplicate("id-PROJ-2")), entry("PROJ-2", nil)]

      assert Duplicates.archive_duplicates(Repo, entries, ids, @imported) == {:ok, 1}

      archived = Repo.get!(Task, task.id)
      assert {archived.archived_at, archived.archive_reason} == {@imported, :duplicate}
      assert archived.completed_at == @completed
      assert {archived.duplicate_of_id, archived.archived_by_id} == {original.id, nil}
      assert archived.updated_at == written
      assert Repo.get!(Task, original.id).archived_at == nil
    end

    test "names the first entry refused", context do
      task = task_fixture(context.column)
      ids = %{"id-PROJ-1" => task.id}
      entries = [entry("PROJ-1", duplicate("id-PROJ-1"))]

      assert {:error, {:invalid_row, "PROJ-1", changeset}} =
               Duplicates.archive_duplicates(Repo, entries, ids, @imported)

      assert %{duplicate_of_id: ["must not reference the task itself"]} = errors_on(changeset)
    end

    test "does nothing when no entry is a duplicate on this board" do
      entries = [entry("PROJ-1", nil), entry("PROJ-2", wontdo("id-PAY-12"))]

      assert Duplicates.archive_duplicates(Repo, entries, %{}, @imported) == {:ok, 0}
    end
  end
end
