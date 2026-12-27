defmodule Kanban.Imports.Writer.AssigneesTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Boards.BoardUser
  alias Kanban.Imports.Run
  alias Kanban.Imports.RunBoard
  alias Kanban.Imports.Writer.Assignees
  alias Kanban.Imports.Writer.BoardPlan
  alias Kanban.Organizations.OrganizationMember

  doctest Assignees

  setup do
    organization = organization_fixture()
    importer = user_fixture()
    organization_member_fixture(organization, importer, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)

    %{importer: importer, member: member, workspace: org_workspace_fixture(organization)}
  end

  defp jira_user(name, email), do: %{jira_person(name) | email: email}

  defp entry(key, assignee),
    do: %{external_id: "id-" <> key, external_key: key, assignee: assignee}

  defp plan(goals, tasks),
    do: struct(BoardPlan, container_key: "PROJ", goals: goals, tasks: tasks)

  defp user_ids(matches), do: matches |> Enum.map(& &1.user_id) |> Enum.sort()

  describe "match/3" do
    test "matches the assignees of goals and tasks, each person once", ctx do
      importer = jira_user("Ian", ctx.importer.email)

      plan =
        plan([entry("PROJ-1", jira_user("Mia", ctx.member.email))], [
          entry("PROJ-2", importer),
          entry("PROJ-3", importer),
          entry("PROJ-4", jira_person("Hidden")),
          entry("PROJ-5", nil)
        ])

      matches = Assignees.match(plan, %Run{workspace_id: ctx.workspace.id}, ctx.importer)
      assert user_ids(matches) == Enum.sort([ctx.importer.id, ctx.member.id])
    end

    test "matches nobody when the workspace is gone", ctx do
      plan = plan([], [entry("PROJ-1", jira_user("Mia", ctx.member.email))])

      assert Assignees.match(plan, %Run{workspace_id: -1}, ctx.importer) == []
    end
  end

  describe "add_to_board/4" do
    test "adds those who still pass and names only them", ctx do
      board = Kanban.BoardsFixtures.board_fixture(ctx.importer)
      board = board |> Ecto.Changeset.change(workspace_id: ctx.workspace.id) |> Repo.update!()

      plan =
        plan([], [
          entry("PROJ-1", jira_user("Mia", ctx.member.email)),
          entry("PROJ-2", jira_user("Ian", ctx.importer.email))
        ])

      matches = Assignees.match(plan, %Run{workspace_id: ctx.workspace.id}, ctx.importer)

      # Mia leaves the Organization between the match and the write.
      OrganizationMember |> Repo.get_by!(user_id: ctx.member.id) |> Repo.delete!()

      assert {:ok, {:ok, user_ids}} =
               Repo.transact(fn ->
                 {:ok, Assignees.add_to_board(Repo, board.id, matches, ctx.importer.id)}
               end)

      assert user_ids == %{"acc-Ian" => ctx.importer.id}
      refute Repo.get_by(BoardUser, board_id: board.id, user_id: ctx.member.id)
    end
  end

  describe "record_unassigned/4" do
    test "keeps the issues whose Jira assignee is assigned nothing", ctx do
      run = run_fixture(ctx.workspace)
      board = Kanban.BoardsFixtures.board_fixture(ctx.importer)

      run_board =
        %RunBoard{run_id: run.id, board_id: board.id}
        |> RunBoard.changeset(%{container_key: "PROJ", status: :written})
        |> Repo.insert!()

      entries = [
        entry("PROJ-1", jira_person("Mia")),
        entry("PROJ-2", jira_person("Ian")),
        entry("PROJ-3", nil)
      ]

      user_ids = %{"acc-Ian" => ctx.importer.id}
      assert {:ok, recorded} = Assignees.record_unassigned(Repo, run_board, entries, user_ids)
      assert recorded.unassigned_ids == ["id-PROJ-1"]
      assert Repo.reload!(run_board).unassigned_ids == ["id-PROJ-1"]
    end
  end
end
