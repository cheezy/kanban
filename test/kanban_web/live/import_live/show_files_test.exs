defmodule KanbanWeb.ImportLive.ShowFilesTest do
  @moduledoc """
  The files part of the run page's report and **Retry failed files**.
  """
  # Feature flags and the storage adapter are global application state.
  use KanbanWeb.ConnCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.AttachmentHookStorage, only: [use_hook_storage: 0]
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Attachments.NotCopied
  alias Kanban.Imports.Report.Files
  alias Kanban.Imports.Sources.JiraCloud.Client
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Workers.AttachmentWorker
  alias Kanban.Imports.Workers.ImportWorker
  alias Kanban.Repo
  alias KanbanWeb.ImportLive.FileReasons
  alias KanbanWeb.ImportLive.FilesSection

  @site "https://example-site.atlassian.net"

  setup %{conn: conn} do
    use_hook_storage()
    organization = organization_fixture()
    org_admin = user_fixture()
    membership = organization_member_fixture(organization, org_admin, :org_admin)
    workspace = org_workspace_fixture(organization, name: "Platform")
    :ok = FeatureFlags.enable_for_user(:jira_import, org_admin)
    connection = connection_fixture(workspace, org_admin, %{site_url: @site})

    run =
      run_fixture(workspace, %{
        status: :fetched,
        connection_id: connection.id,
        created_by_id: org_admin.id,
        scope: %{"projects" => ["STRA"], "epics" => []}
      })

    stage_full_items(run, [
      jira_item("STRA-51",
        status: jira_status(:in_progress),
        attachments: [file("1", "a.txt"), file("2", "b.txt"), file("3", "<b>c</b>.zip")]
      )
    ])

    scope = Scope.for_user(org_admin)
    {:ok, _importing} = Imports.start_import(scope, run)
    :ok = perform_job(ImportWorker, %{run_id: run.id, container_key: "STRA"})
    run = Repo.reload!(run)
    [%{board_id: board_id}] = Imports.import_boards(run)

    %{
      conn: conn,
      org_admin: org_admin,
      membership: membership,
      workspace: workspace,
      scope: scope,
      run: run,
      board_id: board_id
    }
  end

  defp file(id, name) do
    %{
      external_id: id,
      filename: name,
      url: "#{@site}/rest/api/3/attachment/content/#{id}",
      size: 3,
      mime_type: if(String.ends_with?(name, ".zip"), do: "application/zip", else: "text/plain"),
      author: nil,
      created_at: ~U[2026-10-01 09:00:00Z],
      restricted?: false,
      comment_external_id: nil
    }
  end

  defp copy_files(ctx, answers) do
    Req.Test.stub(Client, fn conn ->
      case Map.fetch!(answers, List.last(conn.path_info)) do
        bytes when is_binary(bytes) -> Plug.Conn.send_resp(conn, 200, bytes)
        status -> Plug.Conn.send_resp(conn, status, "no")
      end
    end)

    :ok = perform_job(AttachmentWorker, %{run_id: ctx.run.id, board_id: ctx.board_id})
  end

  defp open_page(ctx) do
    conn =
      ctx.conn
      |> log_in_user(ctx.org_admin)
      |> post(~p"/workspace/switch", %{"workspace_id" => ctx.workspace.id})
      |> recycle()

    {:ok, view, _html} = live(conn, ~p"/imports/#{ctx.run.id}")
    view
  end

  defp count(view, outcome, count),
    do: has_element?(view, "#import-report-files-#{outcome}[data-count='#{count}']")

  defp failed_ids(ctx) do
    link = Repo.get_by!(TaskLink, run_id: ctx.run.id, key: "STRA-51")
    for %{id: id, reason: "failed"} <- NotCopied.list(link), do: id
  end

  describe "Retry failed files" do
    test "Run page retries failed files", ctx do
      view = open_page(ctx)
      assert has_element?(view, "#import-report-files[data-total='3']", "3 Jira files")
      assert count(view, :waiting, 3)
      refute has_element?(view, "#retry-failed-files")

      # The page follows the copy as it goes, without a reload.
      copy_files(ctx, %{"1" => "one", "2" => 404})
      assert count(view, :copied, 1)
      assert count(view, :failed, 1)
      assert count(view, :linked, 1)
      refute count(view, :waiting, 3)

      assert has_element?(view, "#import-report-failed-files li[data-reason=failed]", "STRA-51")

      assert has_element?(
               view,
               "#import-report-failed-files a[href='#{@site}/rest/api/3/attachment/content/2'][rel='noopener noreferrer']",
               "b.txt"
             )

      assert has_element?(
               view,
               "#import-report-linked-files li[data-reason=type_not_stored]",
               "This file type is not allowed."
             )

      Repo.delete_all(Oban.Job)
      view |> element("#retry-failed-files", "Retry failed files") |> render_click()

      assert render(view) =~ "Trying 1 file again."
      assert count(view, :waiting, 1)
      refute has_element?(view, "#import-report-failed-files")
      refute has_element?(view, "#retry-failed-files")

      assert_enqueued(
        worker: AttachmentWorker,
        args: %{run_id: ctx.run.id, board_id: ctx.board_id}
      )

      copy_files(ctx, %{"2" => "two"})
      assert count(view, :copied, 2)
      refute has_element?(view, "#import-report-files-failed")
    end

    test "Change the Rights: a demoted org-admin pressing it is refused", ctx do
      copy_files(ctx, %{"1" => "one", "2" => 404})
      view = open_page(ctx)
      Repo.delete_all(Oban.Job)
      ctx.membership |> Ecto.Changeset.change(role: :member) |> Repo.update!()
      workspace_member_fixture(ctx.workspace, ctx.org_admin, :member)

      view |> element("#retry-failed-files") |> render_click()

      flash = assert_redirect(view, "/imports")
      assert flash["error"] =~ "Only an org-admin can retry the files of an import."
      assert failed_ids(ctx) == ["2"]
      assert all_enqueued(worker: AttachmentWorker) == []
    end

    test "with the flag turned off it leads away", ctx do
      copy_files(ctx, %{"1" => "one", "2" => 404})
      view = open_page(ctx)
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.org_admin)

      view |> element("#retry-failed-files") |> render_click()

      assert_redirect(view, "/boards")
      assert failed_ids(ctx) == ["2"]
    end

    test "a run undone before the page heard of it is shown as it is", ctx do
      copy_files(ctx, %{"1" => "one", "2" => 404})
      view = open_page(ctx)
      # Without the broadcast an undo sends.
      ctx.run |> Ecto.Changeset.change(status: :undone) |> Repo.update!()

      view |> element("#retry-failed-files") |> render_click()

      assert render(view) =~ "The files of this import can no longer be copied."
      assert has_element?(view, "#import-run-state[data-status=undone]")
      refute has_element?(view, "#import-report")
    end

    test "a press with nothing left to retry says so, and shows the files as they are", ctx do
      copy_files(ctx, %{"1" => "one", "2" => 404})
      view = open_page(ctx)
      # Someone else's retry, before its broadcast.
      link = Repo.get_by!(TaskLink, run_id: ctx.run.id, key: "STRA-51")
      assert NotCopied.retry_failed(link.id) == 1

      view |> element("#retry-failed-files") |> render_click()

      assert render(view) =~ "No failed file can be tried again."
      refute has_element?(view, "#retry-failed-files")
      assert count(view, :waiting, 1)
    end

    test "when Jira could not be asked it says why, and the files stay failed", ctx do
      copy_files(ctx, %{"1" => "one", "2" => 404})
      view = open_page(ctx)
      Repo.delete_all(Oban.Job)
      connection = Repo.get!(Kanban.Imports.Connection, ctx.run.connection_id)
      Repo.delete!(connection)

      view |> element("#retry-failed-files") |> render_click()

      assert render(view) =~ "This import&#39;s Jira connection was deleted."
      assert count(view, :failed, 1)
      assert has_element?(view, "#retry-failed-files")

      ctx.workspace
      |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second))
      |> Repo.update!()

      view |> element("#retry-failed-files") |> render_click()

      assert render(view) =~ "This workspace is archived."
      assert failed_ids(ctx) == ["2"]
      assert all_enqueued(worker: AttachmentWorker) == []
    end
  end

  describe "FilesSection.files/1" do
    defp entry(n, overrides \\ %{}) do
      Map.merge(
        %{
          id: "#{n}",
          key: "STRA-1",
          filename: "f#{n}.txt",
          reason: "failed",
          url: nil,
          retry?: true
        },
        overrides
      )
    end

    defp render_files(changes, retry? \\ true) do
      counts = Map.new(Files.outcomes(), &{&1, 0})
      files = %{total: 1, counts: counts, linked: [], failed: [], retryable: 0}
      render_component(&FilesSection.files/1, files: Map.merge(files, changes), retry?: retry?)
    end

    test "the button shows only while a failed file can be tried again" do
      failed = %{failed: [entry(1)], retryable: 1}

      assert render_files(failed) =~ "retry-failed-files"
      refute render_files(failed, false) =~ "retry-failed-files"
      refute render_files(%{failed | retryable: 0}) =~ "retry-failed-files"
    end

    test "files that wait come with a note on what they wait for" do
      counts = Map.new(Files.outcomes(), &{&1, 0})

      assert render_files(%{counts: %{counts | waiting: 1}}) =~ "is tried again every day"
      refute render_files(%{counts: %{counts | copied: 1}}) =~ "is tried again every day"
    end

    test "a long list is cut and says how many more there are" do
      html = render_files(%{linked: for(n <- 1..203, do: entry(n, %{reason: "link_only"}))})

      assert html =~ "f200.txt"
      refute html =~ "f201.txt"
      assert html =~ "and 3 more"
    end

    test "a name is escaped, and one that cannot be shown is replaced" do
      html =
        render_files(%{failed: [entry(1, %{filename: "<img>.txt"}), entry(2, %{filename: nil})]})

      assert html =~ "&lt;img&gt;.txt"
      refute html =~ "<img>"
      assert html =~ "unnamed file"
      refute html =~ "<a"
    end

    test "every outcome has a label of its own" do
      labels = Enum.map(Files.outcomes(), &FilesSection.outcome_label/1)
      assert labels == Enum.uniq(labels)
    end
  end

  describe "FileReasons.message/1" do
    test "every reason has a sentence of its own" do
      codes = ~w(bad_name empty type_not_stored type_mismatch too_large too_many_files link_only
        plan quota not_used failed)

      messages = Enum.map(codes, &FileReasons.message/1)
      assert messages == Enum.uniq(messages)
      assert FileReasons.message("anything else") == FileReasons.message("failed")
    end
  end
end
