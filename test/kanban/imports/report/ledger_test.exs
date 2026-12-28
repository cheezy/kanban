defmodule Kanban.Imports.Report.LedgerTest do
  @moduledoc "What is kept of a run's issues for its report once staging is purged."
  # Feature flags are global state.
  use Kanban.DataCase, async: false

  import Ecto.Query, only: [from: 2]
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Importing
  alias Kanban.Imports.Report
  alias Kanban.Imports.Report.Ledger
  alias Kanban.Imports.Run

  @at ~U[2026-10-02 09:00:00Z]

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)
    workspace = org_workspace_fixture(organization, name: "Platform")

    %{
      admin: admin,
      scope: Scope.for_user(admin),
      workspace: workspace,
      connection: connection_fixture(workspace, admin)
    }
  end

  defp token, do: "ghp_" <> String.duplicate("b", 24)

  defp file(id, name, overrides \\ []) do
    Map.merge(
      %{
        external_id: id,
        filename: name,
        url: "https://jira.example/#{id}",
        size: 3,
        mime_type: "text/plain",
        author: jira_person("Fay Filer"),
        created_at: @at,
        restricted?: false,
        comment_external_id: nil
      },
      Map.new(overrides)
    )
  end

  defp rows(run) do
    fields = [:external_id, :key, :status_category, :epic_key, :parent_key, :data]
    source = Ledger.source()

    from(i in source, where: i.run_id == ^run.id, order_by: i.key, select: map(i, ^fields))
    |> Repo.all()
  end

  defp fetched_run(ctx) do
    run =
      run_fixture(ctx.workspace, %{
        status: :fetched,
        connection_id: ctx.connection.id,
        created_by_id: ctx.admin.id,
        scope: %{"projects" => ["STRA", "OPS"], "epics" => []}
      })

    stage_full_items(run, jira_board_items())
    run
  end

  test "keeps what places an issue and its files, and no other text or person", ctx do
    run = run_fixture(ctx.workspace, %{status: :imported})

    stage_full_items(run, [
      jira_item("PAY-1",
        title: "Pay by card",
        status: jira_status(:in_progress),
        body: "Secret plan",
        assignee: jira_person("Ana Lima"),
        comments: [jira_comment("Looks good", @at)],
        attachments: [file("1", "a.txt")]
      )
    ])

    assert Ledger.write(run) == {:ok, 1}
    assert [row] = rows(run)

    assert %{key: "PAY-1", external_id: "id-PAY-1", status_category: "in_progress"} = row
    assert row.data["title"] == "Pay by card"

    assert row.data["attachments"] == [
             %{
               "external_id" => "1",
               "filename" => "a.txt",
               "url" => "https://jira.example/1",
               "restricted?" => false
             }
           ]

    dump = Jason.encode!(row.data)
    for text <- ["Secret plan", "Ana Lima", "Looks good", "Fay Filer"], do: refute(dump =~ text)
  end

  test "keeps the moves of a status without who made them", ctx do
    run = run_fixture(ctx.workspace, %{status: :imported})

    # Only an issue with a resolution in a live status is judged by its moves.
    stage_full_items(run, [
      jira_item("PAY-1",
        status: jira_status(:in_progress),
        resolution: "Won't Do",
        resolved_at: @at,
        transitions: [jira_move(:todo, :in_progress, @at)]
      )
    ])

    assert Ledger.write(run) == {:ok, 1}
    assert [%{data: %{"transitions" => [move]}}] = rows(run)
    assert %{"field" => "status", "to" => "In Progress"} = move
    refute Map.has_key?(move, "actor")
  end

  test "drops restricted and credential-shaped text", ctx do
    run = run_fixture(ctx.workspace, %{status: :imported})

    stage_full_items(run, [
      jira_item("PAY-1",
        title: "Layoffs",
        restricted?: true,
        attachments: [file("1", "layoffs.txt")]
      ),
      jira_item("PAY-2",
        title: "Rotate #{token()}",
        attachments: [
          file("2", "#{token()}.txt"),
          file("3", "secret-plan.txt", restricted?: true)
        ]
      )
    ])

    assert Ledger.write(run) == {:ok, 2}
    assert [restricted, shaped] = rows(run)

    assert restricted.data["title"] == nil
    assert restricted.data["restricted?"] == true

    # Its address says which file it is, for the bundle's list of files not copied.
    assert [%{"external_id" => "1", "filename" => nil, "url" => "https://jira.example/1"}] =
             restricted.data["attachments"]

    assert shaped.data["title"] == nil

    assert [%{"external_id" => "2", "filename" => nil}, hidden] = shaped.data["attachments"]
    assert hidden == %{"external_id" => "restricted", "url" => "", "restricted?" => true}

    dump = inspect([restricted.data, shaped.data])
    for text <- ["Layoffs", "layoffs.txt", "ghp_", "secret-plan"], do: refute(dump =~ text)
  end

  test "purge_failed/1 deletes the old lists of failed runs only", ctx do
    [failed, imported] =
      for status <- [:failed, :imported] do
        run = run_fixture(ctx.workspace, %{status: status})
        stage_items(run, [%{key: "PAY-1"}])
        {:ok, 1} = Ledger.write(run)
        run
      end

    [before, later] = for seconds <- [-60, 60], do: DateTime.add(DateTime.utc_now(), seconds)
    assert Ledger.purge_failed(before) == 0
    assert [_kept] = rows(failed)

    assert Ledger.purge_failed(later) == 1
    assert rows(failed) == []
    assert [_kept] = rows(imported)
  end

  test "writes more rows than one insert takes", ctx do
    run = run_fixture(ctx.workspace, %{status: :imported})
    stage_items(run, for(n <- 1..1_001, do: %{key: "PAY-#{n}"}))

    assert Ledger.write(run) == {:ok, 1_001}
    assert length(rows(run)) == 1_001
  end

  test "an import whose every board failed keeps the list its staging loses", ctx do
    {:ok, run} = Imports.start_import(ctx.scope, fetched_run(ctx))
    staged = Report.build(run)

    :importing = Importing.give_up(run.id, "OPS")
    assert rows(run) == []

    Importing.give_up(run.id, "STRA")
    assert %Run{status: :failed} = failed = Repo.reload!(run)

    report = Report.build(failed)
    refute report.staged?
    assert report.counted?
    assert report.total == staged.total
    assert Enum.map(report.issues, & &1.key) == Enum.map(staged.issues, & &1.key)
    assert report.counts.failed + report.counts.not_written == report.total
  end

  test "a cancelled run keeps nothing", ctx do
    run = fetched_run(ctx)
    assert {:ok, %Run{status: :cancelled} = cancelled} = Imports.cancel_run(ctx.scope, run)
    assert rows(cancelled) == []
  end

  test "undoing an import deletes it, and no other run's", ctx do
    [run, other] =
      for _run <- 1..2 do
        run =
          run_fixture(ctx.workspace, %{
            status: :imported,
            created_by_id: ctx.admin.id,
            connection_id: ctx.connection.id
          })

        stage_items(run, [%{key: "PAY-1"}])
        {:ok, 1} = Ledger.write(run)
        run
      end

    assert {:ok, %Run{status: :undone}} = Imports.undo_run(ctx.scope, run)
    assert rows(run) == []
    assert [_kept] = rows(other)
  end

  test "goes with its run", ctx do
    run = run_fixture(ctx.workspace, %{status: :imported})
    stage_items(run, [%{key: "PAY-1"}])
    {:ok, 1} = Ledger.write(run)

    Repo.delete!(run)
    assert rows(run) == []
  end
end
