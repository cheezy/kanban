defmodule Kanban.Imports.Report.UnmatchedPeopleTest do
  @moduledoc """
  Who the import report lists as not matched, once boards are written and
  people join or leave afterwards.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Imports.Report.UnmatchedPeople
  alias Kanban.Imports.RunBoard
  alias Kanban.Imports.Writer
  alias Kanban.Organizations.OrganizationMember

  setup do
    organization = organization_fixture()
    actor = user_fixture()
    organization_member_fixture(organization, actor, :org_admin)
    mia = user_fixture(%{email: "mia@example.com"})
    organization_member_fixture(organization, mia, :member)
    workspace = org_workspace_fixture(organization)

    run =
      run_fixture(workspace, %{
        status: :importing,
        connection_id: connection_fixture(workspace, actor).id,
        created_by_id: actor.id,
        scope: %{"projects" => ["ONE", "TWO"], "epics" => [], "closed_work" => "all"}
      })

    %{actor: actor, mia: mia, organization: organization, run: run}
  end

  defp person(name),
    do: %{jira_person(name) | email: String.downcase(name) <> "@example.com"}

  defp started(key, people),
    do: jira_item(key, [status: jira_status(:in_progress)] ++ people)

  defp write!(ctx, project) do
    {:ok, %{run_board: run_board}} = Writer.write_board(ctx.run, project, ctx.actor)
    run_board
  end

  defp join(ctx, name) do
    user = user_fixture(%{email: person(name).email})
    organization_member_fixture(ctx.organization, user)
  end

  defp names(ctx), do: ctx.run |> UnmatchedPeople.list() |> Enum.map(& &1.name)

  test "an assignee who joins after the board was written stays listed", ctx do
    stage_full_items(ctx.run, [
      started("ONE-1", assignee: person("Ann")),
      started("ONE-2", assignee: person("Mia"), reporter: person("Rob")),
      started("ONE-3", [])
    ])

    assert write!(ctx, "ONE").unassigned_ids == ["id-ONE-1"]
    assert names(ctx) == ["Ann", "Rob"]

    for name <- ["Ann", "Rob"], do: join(ctx, name)

    # Rob only reported an issue, so nothing of Rob's is missing.
    assert [%{name: "Ann", roles: [:assignee], issues: 1}] = UnmatchedPeople.list(ctx.run)
  end

  test "an assignee who was given their work and has left since is not listed", ctx do
    stage_full_items(ctx.run, [
      started("ONE-1", assignee: person("Mia"), reporter: person("Mia")),
      started("ONE-2", reporter: person("Ian"))
    ])

    organization_member = OrganizationMember |> Repo.get_by!(user_id: ctx.mia.id)
    assert write!(ctx, "ONE").unassigned_ids == []
    Repo.delete!(organization_member)

    assert names(ctx) == ["Ian"]
  end

  test "who joins between two boards is listed for the first alone", ctx do
    stage_full_items(ctx.run, [
      started("ONE-1", assignee: person("Ann")),
      started("TWO-1", assignee: person("Ann")),
      started("TWO-2", assignee: person("Ben"))
    ])

    write!(ctx, "ONE")
    for name <- ["Ann", "Ben"], do: join(ctx, name)
    assert write!(ctx, "TWO").unassigned_ids == []

    assert names(ctx) == ["Ann"]
  end

  test "somebody on no written board, or on one from before, is matched now", ctx do
    stage_full_items(ctx.run, [
      started("ONE-1", assignee: person("Ann")),
      started("TWO-1", assignee: person("Ben"))
    ])

    run_board = write!(ctx, "ONE")
    run_board |> Ecto.Changeset.change(unassigned_ids: nil) |> Repo.update!()
    assert names(ctx) == ["Ann", "Ben"]

    for name <- ["Ann", "Ben"], do: join(ctx, name)
    assert names(ctx) == []
  end

  test "another run's board says nothing about this run", ctx do
    stage_full_items(ctx.run, [started("ONE-1", assignee: person("Ann"))])
    write!(ctx, "ONE")

    other = %{ctx | run: run_fixture(Repo.preload(ctx.run, :workspace).workspace)}
    stage_full_items(other.run, [started("ONE-1", assignee: person("Ann"))])
    join(ctx, "Ann")

    assert names(ctx) == ["Ann"]
    assert names(other) == []
  end

  test "neither an address nor an account id is given out or kept", ctx do
    stage_full_items(ctx.run, [started("ONE-1", assignee: person("Ann"))])
    run_board = write!(ctx, "ONE")

    kept = inspect({UnmatchedPeople.list(ctx.run), Repo.get!(RunBoard, run_board.id)})
    assert kept =~ "id-ONE-1"
    refute kept =~ "ann@example.com"
    refute kept =~ "acc-Ann"
  end
end
