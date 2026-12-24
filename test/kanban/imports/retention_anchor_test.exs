defmodule Kanban.Imports.RetentionAnchorTest do
  @moduledoc """
  Archived task retention counts from the import, not from the day Jira closed
  the issue (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 14.6). A board is
  written by the import, then purged through `Kanban.Archives.Retention` and
  the nightly step that calls it.
  """
  use Kanban.DataCase, async: true

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.RetentionFixtures, only: [archived_retention_fixture: 3]
  import Kanban.WorkspacesFixtures

  alias Kanban.Archives.Retention
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Writer
  alias Kanban.Metrics.Workspace.CumulativeFlow
  alias Kanban.Organizations.SecurityPolicy
  alias Kanban.Retention.ArchivedTasks
  alias Kanban.Tasks.Task

  @batch 100
  @live "PROJ-4"

  setup do
    organization = organization_fixture()
    actor = user_fixture()
    organization_member_fixture(organization, actor, :org_admin)
    workspace = org_workspace_fixture(organization)
    connection = connection_fixture(workspace, actor)

    %{
      actor: actor,
      organization: organization,
      workspace: workspace,
      connection: connection,
      closed_at: days_ago(730)
    }
  end

  # -- helpers -----------------------------------------------------------------

  defp days_ago(days), do: :second |> DateTime.utc_now() |> DateTime.add(-days, :day)

  # Imports `items` and returns the board's id.
  defp import!(context, items) do
    run =
      run_fixture(context.workspace, %{
        status: :importing,
        connection_id: context.connection.id,
        created_by_id: context.actor.id,
        scope: %{"projects" => ["PROJ"], "epics" => [], "closed_work" => "all"}
      })

    stage_full_items(run, items)
    {:ok, %{board: board}} = Writer.write_board(run, "PROJ", context.actor)
    board.id
  end

  # The board's tasks by issue key.
  defp tasks(board_id) do
    from(t in Task, join: l in TaskLink, on: l.task_id == t.id, where: l.board_id == ^board_id)
    |> select([t, l], {l.key, t})
    |> Repo.all()
    |> Map.new()
  end

  defp keys(board_id), do: board_id |> tasks() |> Map.keys() |> Enum.sort()

  # An issue Jira closed with `resolution` at `at`, a month after it was created.
  defp closed(key, resolution, at, overrides \\ []) do
    jira_item(
      key,
      [
        status: jira_status(:done),
        resolution: resolution,
        created_at: DateTime.add(at, -30, :day),
        resolved_at: at
      ] ++ overrides
    )
  end

  # Every way the import archives an issue, all closed at `at`, and one live
  # task (@live), the original of the duplicate.
  defp closed_history(at) do
    duplicate = %{
      type: :duplicates,
      direction: :outward,
      external_id: "id-" <> @live,
      external_key: @live
    }

    [
      closed("PROJ-1", "Won't Do", at),
      closed("PROJ-2", "Cancelled", at),
      closed("PROJ-3", "Duplicate", at, links: [duplicate]),
      jira_item(@live, status: jira_status(:in_progress)),
      closed("PROJ-5", "Cancelled", at, kind: :epic, source_type: "Epic"),
      closed("PROJ-6", "Won't Do", at, jira_under("PROJ-5"))
    ]
  end

  # Imports closed_history/1: the board's id, and the one time all five closed
  # tasks were archived at.
  defp import_closed_history!(context) do
    board_id = import!(context, closed_history(context.closed_at))
    archived = board_id |> tasks() |> Map.delete(@live) |> Map.values()

    assert [archived_at] = archived |> Enum.map(& &1.archived_at) |> Enum.uniq()
    assert length(archived) == 5
    {board_id, archived_at}
  end

  # -- the purge ---------------------------------------------------------------

  test "Imported old task survives purge", context do
    {board_id, _archived_at} = import_closed_history!(context)
    cutoff = days_ago(30)

    assert Retention.count_archived_before(cutoff, [board_id]) == 0
    assert Retention.purge_archived_before(cutoff, @batch, [board_id]) == {0, 1}
    assert length(keys(board_id)) == 6
  end

  test "Imported task purged after the period from import", context do
    {board_id, archived_at} = import_closed_history!(context)

    # The cutoff is the period before now: the purge starts once it has passed
    # the import time.
    assert Retention.purge_archived_before(archived_at, @batch, [board_id]) == {0, 1}

    after_import = DateTime.add(archived_at, 1, :second)
    assert Retention.count_archived_before(after_import, [board_id]) == 5
    assert Retention.purge_archived_before(after_import, @batch, [board_id]) == {5, 1}
    assert keys(board_id) == [@live]
  end

  test "completed_at keeps Jira date", context do
    before_import = DateTime.utc_now(:second)
    {board_id, archived_at} = import_closed_history!(context)

    refute DateTime.before?(archived_at, before_import)

    for {_key, task} <- board_id |> tasks() |> Map.delete(@live) do
      assert task.completed_at == context.closed_at
    end
  end

  test "An Organization with the shortest retention setting", context do
    days = SecurityPolicy.archived_task_retention_days_range().first
    archived_retention_fixture(context.organization, :days, days)
    {board_id, archived_at} = import_closed_history!(context)

    # What the nightly step removes for the Organization when it runs at `at`.
    removed = fn at ->
      assert {{_total, by_organization}, []} = ArchivedTasks.run(nil, at, @batch)
      Map.fetch!(by_organization, context.organization.id)
    end

    period_end = DateTime.add(archived_at, days, :day)
    just_after = DateTime.add(period_end, 1, :second)

    assert removed.(archived_at) == {0, 0}
    assert removed.(period_end) == {0, 0}
    assert removed.(just_after) == {5, 0}
    assert keys(board_id) == [@live]
  end

  # -- the chart that reads archived_at ----------------------------------------

  test "work closed without being done is never done in the cumulative flow", context do
    closed_at = days_ago(5)
    closed_on = DateTime.to_date(closed_at)

    items =
      for {key, resolution} <- [{"PROJ-1", "Won't Do"}, {"PROJ-2", "Duplicate"}],
          do: closed(key, resolution, closed_at)

    snapshots = CumulativeFlow.snapshots([import!(context, items)], 14, "Etc/UTC")
    {open, closed} = Enum.split_with(snapshots, &Date.before?(&1.date, closed_on))

    assert {length(open), length(closed)} == {8, 6}
    assert Enum.all?(open, &(&1.backlog == 2 and &1.done == 0))
    assert Enum.all?(closed, &(&1.backlog == 0 and &1.done == 0))
  end
end
