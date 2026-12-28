defmodule Kanban.Imports.Workers.CleanupWorkerTest do
  use Kanban.DataCase, async: true
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures, only: [rewrite_file_fixture: 1]
  import Kanban.BoardsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.RunArchiveFixtures, only: [archive_of: 1, run_archive_fixture: 1]
  import Kanban.WorkspacesFixtures

  alias Kanban.AuditLog
  alias Kanban.Imports.Connection
  alias Kanban.Imports.Importing
  alias Kanban.Imports.Run
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Workers.AttachmentWorker
  alias Kanban.Imports.Workers.CleanupWorker
  alias Kanban.Imports.Workers.FetchWorker
  alias Kanban.Imports.Workers.ImportWorker
  alias Kanban.Imports.Workers.RewriteFileWorker
  alias Kanban.Imports.Workers.TaskFileWorker
  alias Kanban.Imports.Writer
  alias Kanban.Repo

  @now ~U[2026-12-13 04:31:00Z]

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    workspace = org_workspace_fixture(organization)
    %{organization: organization, admin: admin, workspace: workspace}
  end

  defp days_ago(days), do: DateTime.add(@now, -days, :day)

  defp run_job, do: perform_job(CleanupWorker, %{"now" => DateTime.to_iso8601(@now)})

  defp run_with_staging(workspace, attrs) do
    run = run_fixture(workspace, attrs)
    now = DateTime.utc_now(:second)

    Repo.insert_all(StagedItem, [
      %{
        run_id: run.id,
        external_id: "1",
        data: %{},
        byte_size: 2,
        inserted_at: now,
        updated_at: now
      }
    ])

    run
  end

  defp staged?(run), do: StagedItem |> where([s], s.run_id == ^run.id) |> Repo.exists?()

  describe "configuration" do
    test "runs daily from the cron plugin, beside the two-slot imports queue" do
      config = Application.fetch_env!(:kanban, Oban)
      {Oban.Plugins.Cron, cron} = List.keyfind(config[:plugins], Oban.Plugins.Cron, 0)

      assert {"31 4 * * *", CleanupWorker} in cron[:crontab]
      assert config[:queues][:imports] == 2
    end
  end

  describe "staging" do
    test "purges a run imported 14 days ago or more, and keeps a newer one", %{workspace: ws} do
      old = run_with_staging(ws, %{status: :imported, imported_at: days_ago(15)})
      at_limit = run_with_staging(ws, %{status: :imported, imported_at: days_ago(14)})
      recent = run_with_staging(ws, %{status: :imported, imported_at: days_ago(13)})

      assert :ok = run_job()

      refute staged?(old)
      refute staged?(at_limit)
      assert staged?(recent)
    end

    test "purges what failed and cancelled runs left, and keeps live runs", %{workspace: ws} do
      failed = run_with_staging(ws, %{status: :failed})
      cancelled = run_with_staging(ws, %{status: :cancelled})
      fetching = run_with_staging(ws, %{status: :fetching})
      {:ok, _job} = %{run_id: fetching.id} |> FetchWorker.new() |> Oban.insert()
      fetched = run_with_staging(ws, %{status: :fetched})

      assert :ok = run_job()

      refute staged?(failed)
      refute staged?(cancelled)
      assert staged?(fetching)
      assert staged?(fetched)
    end
  end

  describe "Jira data archives" do
    test "goes with an ended run, and outlives an imported run's staging", %{workspace: ws} do
      cancelled = run_fixture(ws, %{status: :cancelled})
      imported = run_with_staging(ws, %{status: :imported, imported_at: days_ago(400)})
      for run <- [cancelled, imported], do: run_archive_fixture(run)

      assert :ok = run_job()

      assert archive_of(cancelled) == nil
      refute staged?(imported)
      assert archive_of(imported)
    end

    test "is kept in an archived workspace until the import is undone", ctx do
      run = run_fixture(ctx.workspace, %{status: :imported, imported_at: days_ago(400)})
      run_archive_fixture(run)

      ctx.workspace |> Ecto.Changeset.change(archived_at: days_ago(100)) |> Repo.update!()

      assert :ok = run_job()
      assert archive_of(run)
    end
  end

  describe "credentials" do
    defp connection_used(workspace, admin, last_used_at, inserted_at \\ nil) do
      connection = connection_fixture(workspace, admin)

      connection
      |> Ecto.Changeset.change(
        last_used_at: last_used_at,
        inserted_at: inserted_at || connection.inserted_at
      )
      |> Repo.update!()
    end

    defp token_saved?(connection) do
      Connection
      |> where([c], c.id == ^connection.id and not is_nil(c.api_token))
      |> Repo.exists?()
    end

    test "deletes a token unused for 30 days, keeps the connection and audits it", ctx do
      idle = connection_used(ctx.workspace, ctx.admin, days_ago(31))
      used = connection_used(ctx.workspace, ctx.admin, days_ago(29))

      assert :ok = run_job()

      refute token_saved?(idle)
      assert Repo.get(Connection, idle.id)
      assert token_saved?(used)

      assert [event] = AuditLog.list_events([action: "import_connection_deleted"], order: :asc)
      assert event.metadata["connection_id"] == idle.id
      assert event.metadata["reason"] == "expired"
      assert event.metadata["workspace_id"] == ctx.workspace.id
      assert event.organization_id == ctx.organization.id
      assert event.actor_user_id == nil
      refute Map.has_key?(event.metadata, "user_id")
    end

    test "counts a never-used connection from when it was saved", ctx do
      old = connection_used(ctx.workspace, ctx.admin, nil, days_ago(40))
      new = connection_used(ctx.workspace, ctx.admin, nil, days_ago(2))

      assert :ok = run_job()

      refute token_saved?(old)
      assert token_saved?(new)
    end

    test "an expired credential is audited once", ctx do
      connection_used(ctx.workspace, ctx.admin, days_ago(31))

      assert :ok = run_job()
      assert :ok = run_job()

      assert [_once] = AuditLog.list_events([action: "import_connection_deleted"], order: :asc)
    end
  end

  describe "stranded imports" do
    defp importing_run(workspace, keys) do
      boards =
        Enum.map(keys, &%{"key" => &1, "status" => "pending", "board_id" => nil, "error" => nil})

      run_fixture(workspace, %{
        status: :importing,
        progress: %{"phase" => "boards", "boards" => boards}
      })
    end

    test "gives up a board whose job is gone and leaves one whose job waits", %{workspace: ws} do
      run = importing_run(ws, ["OPS", "STRA"])

      {:ok, _job} =
        %{run_id: run.id, container_key: "STRA"} |> ImportWorker.new() |> Oban.insert()

      assert :ok = run_job()

      assert [
               %{key: "OPS", status: :failed, error: "write_failed"},
               %{key: "STRA", status: :pending}
             ] = run |> Repo.reload!() |> Importing.board_entries()

      assert %Run{status: :importing} = Repo.reload!(run)
    end

    test "gives up a fetching run whose job is gone", %{workspace: ws} do
      run = run_with_staging(ws, %{status: :fetching})

      assert :ok = run_job()

      assert %Run{status: :failed, error: "jira_unavailable"} = Repo.reload!(run)
      refute staged?(run)
    end

    test "a run whose workspace was archived after a board was written does not stop the job",
         %{workspace: ws} do
      run = importing_run(ws, ["OPS", "STRA"])
      :importing = Importing.record(run, "OPS", {:ok, %{board: %{id: 1}}})
      run_archive_fixture(run)
      ws |> Ecto.Changeset.change(archived_at: @now) |> Repo.update!()

      assert :ok = run_job()

      assert %Run{status: :failed, error: "workspace_archived"} = Repo.reload!(run)
      assert archive_of(run) == nil
    end
  end

  describe "stranded file copies" do
    test "enqueues the copy of a rewrite left preparing", %{workspace: ws, admin: admin} do
      run = run_fixture(ws, %{status: :imported})
      stage_full_items(run, [jira_item("STRA-1")])
      board = board_fixture(admin)

      stranded = rewrite_fixture(run, board, %{inserted_at: days_ago(1), updated_at: days_ago(1)})
      recent = rewrite_fixture(run, board, %{inserted_at: @now, updated_at: @now})
      frozen = rewrite_fixture(run, board, %{status: :pending, updated_at: days_ago(1)})

      assert :ok = run_job()

      assert_enqueued(worker: RewriteFileWorker, args: %{rewrite_id: stranded.id})

      for rewrite <- [recent, frozen],
          do: refute_enqueued(worker: RewriteFileWorker, args: %{rewrite_id: rewrite.id})
    end

    test "enqueues the copy of a signed-off rewrite that still holds files", ctx do
      run = run_fixture(ctx.workspace, %{status: :imported})
      signed_off = %{status: :signed_off, signed_off_at: days_ago(1)}
      board = board_fixture(ctx.admin)
      holding = rewrite_fixture(run, board, signed_off)
      rewrite_file_fixture(holding)
      rewrite_fixture(run, board, signed_off)

      assert :ok = run_job()

      assert [%{args: %{"rewrite_id" => id}}] = all_enqueued(worker: TaskFileWorker)
      assert id == holding.id
    end

    test "enqueues the copy of a board with a file neither copied nor listed", ctx do
      connection = connection_fixture(ctx.workspace, ctx.admin)
      importing = %{status: :importing, connection_id: connection.id, created_by_id: ctx.admin.id}
      run = run_fixture(ctx.workspace, importing)

      file = %{
        external_id: "1",
        filename: "a.txt",
        url: "https://jira.example/1",
        size: 3,
        mime_type: "text/plain",
        author: nil,
        created_at: nil,
        restricted?: false,
        comment_external_id: nil
      }

      # A started story is written to a board, not left for a rewrite.
      started = [status: jira_status(:in_progress), attachments: [file]]
      stage_full_items(run, [jira_item("STRA-1", started)])
      {:ok, %{board: board}} = Writer.write_board(run, "STRA", ctx.admin)
      run |> Ecto.Changeset.change(status: :imported) |> Repo.update!()
      Repo.update_all(TaskLink, set: [inserted_at: days_ago(1)])

      assert :ok = run_job()

      assert [%{args: args}] = all_enqueued(worker: AttachmentWorker)
      assert args == %{"run_id" => run.id, "board_id" => board.id}
    end
  end
end
