defmodule Kanban.Imports.ArchiveTest do
  @moduledoc """
  The Jira data archive from the fetch job that writes it to the undo that
  deletes it. Jira answers with the recorded two-page search, 12 issues.
  """

  # Feature flags, the storage root and the storage adapter are global state.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query
  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.AttachmentHookStorage, only: [use_hook_storage: 0]
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.RunArchiveFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Attachments.BlobCleanupWorker
  alias Kanban.Attachments.BlobDeletion
  alias Kanban.Attachments.Storage
  alias Kanban.Attachments.Storage.Local
  alias Kanban.Attachments.Usage
  alias Kanban.AuditLog
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Archive
  alias Kanban.Imports.Connection
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Retention
  alias Kanban.Imports.Run
  alias Kanban.Imports.RunArchive
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.Staging
  alias Kanban.Imports.Workers.FetchWorker
  alias Kanban.JiraFixtures
  alias Kanban.JiraStub
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Organizations.OrgWorkspaces

  @moduletag :tmp_dir

  @site "https://example-site.atlassian.net"

  setup :archive_storage

  setup do
    use_hook_storage()
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace = org_workspace_fixture(organization, name: "Platform")
    workspace_member_fixture(workspace, member, :member)

    for user <- [admin, member], do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    connection = connection_fixture(workspace, admin, site_url: @site)

    run =
      run_fixture(workspace, %{
        status: :fetching,
        connection_id: connection.id,
        created_by_id: admin.id,
        scope: %{"projects" => ["STRA", "STRB"], "epics" => []}
      })

    %{
      organization: organization,
      admin: admin,
      member: member,
      workspace: workspace,
      connection: connection,
      run: run
    }
  end

  # -- helpers -----------------------------------------------------------------

  defp perform(run, opts \\ []), do: perform_job(FetchWorker, %{run_id: run.id}, opts)

  defp fetched(run) do
    JiraStub.stub_fetch()
    :ok = perform(run)
    %Run{status: :fetched} = Repo.reload!(run)
  end

  # What Jira answered, by issue id, in the order it was fetched.
  defp jira_ids do
    ids =
      for page <- ["search_jql_page_1", "search_jql_last_page"],
          issue <- JiraFixtures.load!(page)["issues"],
          do: issue["id"]

    Enum.sort(ids)
  end

  defp ids(archive),
    do: archive |> archive_items() |> Enum.map(& &1["external_id"]) |> Enum.sort()

  defp cancel(ctx, run), do: ctx.admin |> Scope.for_user() |> Fetch.cancel_run(run)
  defp undo(user, run), do: user |> Scope.for_user() |> Imports.undo_run(run)

  defp staged_count(run),
    do: StagedItem |> where([s], s.run_id == ^run.id) |> Repo.aggregate(:count)

  defp with_status(run, status),
    do: run |> Ecto.Changeset.change(status: status) |> Repo.update!()

  # What a page holds: the user, their membership and the current workspace.
  defp page_scope(user, workspace) do
    user
    |> Scope.for_user()
    |> Scope.put_organization_membership(Kanban.Organizations.get_membership(user))
    |> Scope.put_workspace(workspace)
  end

  defp refusals, do: AuditLog.list_events([action: "import_action_refused"], order: :asc)

  defp stored_files, do: Local.root() |> Path.join("**") |> Path.wildcard() |> files()
  # A scratch directory's name starts with a dot.
  defp scratch(ctx), do: ctx.export_dir |> Path.join("**") |> Path.wildcard(match_dot: true)
  defp files(paths), do: Enum.filter(paths, &File.regular?/1)

  defp tombstones, do: BlobDeletion |> select([d], d.storage_key) |> Repo.all()

  defp fail_put(fun \\ fn _key, _source, _opts -> {:error, :storage_unavailable} end),
    do: Process.put(:on_put, fun)

  # -- writing -----------------------------------------------------------------

  describe "the end of a fetch" do
    test "Archive holds every item", ctx do
      run = fetched(ctx.run)

      assert %RunArchive{} = archive = archive_of(run)
      assert length(jira_ids()) == 12
      assert ids(archive) == jira_ids()
      assert archive.item_count == 12

      bytes = archive_bytes(archive)
      assert archive.byte_size == byte_size(bytes)
      assert archive.sha256 == sha256(bytes)
      assert archive.storage_key =~ ~r/\Aimports\/#{run.id}\/[0-9a-f-]{36}\z/
      assert archive |> archive_text() |> String.ends_with?("\n")
    end

    test "each line is the issue as it was staged, but for what is hidden", ctx do
      run = fetched(ctx.run)
      row = StagedItem |> where([s], s.run_id == ^run.id) |> first(:id) |> Repo.one!()

      internal = [
        "hidden_file_ids",
        "hidden_file_marks",
        "comments",
        "attachments",
        "transitions"
      ]

      [line | _rest] = run |> archive_of() |> archive_items()

      assert line["external_id"] == row.external_id
      assert line["title"] == row.data["title"]
      assert Map.drop(line, internal) == Map.drop(row.data, internal)
    end

    test "leaves no scratch file and no tombstone, and puts the file with its own deadline",
         ctx do
      test_pid = self()

      fail_put(fn key, source, opts ->
        send(test_pid, {:put_opts, opts, scratch(ctx)})
        Local.put(key, source, opts)
      end)

      fetched(ctx.run)

      assert_received {:put_opts, opts, [_dir, _file]}
      assert opts[:content_type] == "application/gzip"
      assert opts[:request_timeout] == to_timeout(minute: 5)
      assert scratch(ctx) == []
      assert tombstones() == []
      assert length(stored_files()) == 1
    end

    test "a job that resumes archives the pages of the first attempt too, once each", ctx do
      token = JiraFixtures.load!("search_jql_page_1")["nextPageToken"]
      JiraStub.stub_fetch(%{{:search, token} => {503, %{}}})
      assert {:error, {:http_status, 503}} = perform(ctx.run)
      assert archive_of(ctx.run) == nil

      archive = ctx.run |> fetched() |> archive_of()

      assert ids(archive) == jira_ids()
    end

    test "a fetch that found nothing still gets its archive", ctx do
      page = %{JiraFixtures.load!("search_jql_last_page") | "issues" => []}
      JiraStub.stub_pages(%{nil => page})

      assert :ok = perform(ctx.run)

      assert %RunArchive{item_count: 0} = archive = archive_of(ctx.run)
      assert archive_text(archive) == ""
    end

    test "never holds the credential or its account", ctx do
      connection = Repo.get!(Connection, ctx.connection.id)
      text = ctx.run |> fetched() |> archive_of() |> archive_text()

      assert text =~ "STRA-1"
      refute text =~ connection.api_token
      refute text =~ connection.email
      refute text =~ Base.encode64("#{connection.email}:#{connection.api_token}")
    end

    test "leaves out what a restricted comment hides, on another issue too", ctx do
      hidden_file = %{
        external_id: "51",
        filename: "salaries.xlsx",
        mime_type: "text/plain",
        size: 3,
        content_url: @site <> "/51",
        created_at: ~U[2026-11-01 10:00:00Z],
        author: nil,
        restricted?: false
      }

      points_at_it = jira_item("STRA-1", hidden_file_ids: ["51"])
      holds_it = jira_item("STRA-2", attachments: [hidden_file])
      stage_full_items(ctx.run, [points_at_it, holds_it])

      assert {:ok, _run} =
               Archive.store(ctx.run, fn -> Queries.transition_run(ctx.run, :fetched) end)

      archive = archive_of(ctx.run)
      refute archive_text(archive) =~ "salaries"
      refute archive_text(archive) =~ "hidden_file"
      assert [_first, %{"attachments" => attachments}] = archive_items(archive)
      assert attachments == [%{"restricted?" => true}]
    end

    test "the comments of a restricted issue that is not imported hide nothing on others", ctx do
      recorded = JiraFixtures.load!("search_jql_last_page")
      [first, second | _rest] = recorded["issues"]
      url = @site <> "/secure/attachment/20051/plan.png"
      secret = %{"id" => "1", "visibility" => %{"type" => "role"}, "body" => url}
      file = %{"id" => "20051", "filename" => "plan.png", "size" => 3}

      skipped =
        put_fields(first, %{
          "issuerestriction" => %{"issuerestrictions" => %{"projectrole" => [%{"id" => "1"}]}},
          "comment" => %{"total" => 1, "comments" => [secret]}
        })

      kept = put_fields(second, %{"attachment" => [file]})

      JiraStub.stub_pages(%{nil => %{recorded | "issues" => [skipped, kept]}})
      assert :ok = perform(ctx.run)

      # As in Jira, where whoever sees the other issue sees its file.
      assert [%{"attachments" => [%{"filename" => "plan.png"}]} = line] =
               ctx.run |> archive_of() |> archive_items()

      assert line["external_id"] == second["id"]
    end
  end

  defp put_fields(issue, fields), do: Map.update!(issue, "fields", &Map.merge(&1, fields))

  # -- cancelling --------------------------------------------------------------

  describe "cancel" do
    test "A fetch cancelled midway leaves no archive", ctx do
      token = JiraFixtures.load!("search_jql_page_1")["nextPageToken"]

      cancel_then_answer = fn _payload ->
        {:ok, _run} = cancel(ctx, Repo.reload!(ctx.run))
        JiraFixtures.load!("search_jql_last_page")
      end

      JiraStub.stub_fetch(%{{:search, token} => cancel_then_answer})

      assert :ok = perform(ctx.run)

      assert Repo.reload!(ctx.run).status == :cancelled
      assert archive_of(ctx.run) == nil
      refute_received {:storage_put, _key}
      assert stored_files() == []
    end

    test "a cancel while the file is stored leaves neither a row nor a file", ctx do
      fail_put(fn key, source, opts ->
        {:ok, _run} = cancel(ctx, Repo.reload!(ctx.run))
        Local.put(key, source, opts)
      end)

      JiraStub.stub_fetch()
      assert :ok = perform(ctx.run)

      assert Repo.reload!(ctx.run).status == :cancelled
      assert archive_of(ctx.run) == nil
      assert_received {:storage_put, key}
      assert_received {:storage_deleted, ^key}
      assert stored_files() == []
      assert tombstones() == []
    end

    test "cancelling a fetched run deletes its archive", ctx do
      run = fetched(ctx.run)
      %{storage_key: key} = archive_of(run)

      assert {:ok, _run} = cancel(ctx, run)

      assert archive_of(run) == nil
      assert tombstones() == [key]
    end
  end

  # -- failing -----------------------------------------------------------------

  describe "a file that cannot be written or stored" do
    test "leaves the run fetching for a retry, which asks Jira for nothing", ctx do
      fail_put()
      JiraStub.stub_fetch()

      assert {:error, :archive_unavailable} = perform(ctx.run)

      assert %Run{status: :fetching, error: nil} = Repo.reload!(ctx.run)
      assert archive_of(ctx.run) == nil
      assert staged_count(ctx.run) == 12
      assert scratch(ctx) == []

      _ = JiraStub.requests()
      Process.delete(:on_put)
      assert :ok = perform(ctx.run, attempt: 2)

      assert JiraStub.requests() == []
      assert Repo.reload!(ctx.run).status == :fetched
      assert ctx.run |> archive_of() |> ids() == jira_ids()
    end

    test "a put the store finishes after it timed out here is still removed", ctx do
      stage_items(ctx.run, [%{key: "STRA-1"}])
      fail_put()
      move = fn -> Queries.transition_run(ctx.run, :fetched) end
      assert Archive.store(ctx.run, move) == {:error, :archive_unavailable}

      assert [key] = tombstones()
      :ok = Local.put(key, {:binary, "late"}, [])
      due = DateTime.add(DateTime.utc_now(), -1, :minute)
      Repo.update_all(BlobDeletion, set: [delete_after: due])
      assert :ok = perform_job(BlobCleanupWorker, %{})

      assert stored_files() == []
      assert tombstones() == []
    end

    test "gets tries of its own once Jira's errors have used up the job's", ctx do
      fail_put()
      JiraStub.stub_fetch()

      assert :ok = perform(ctx.run, attempt: 10)

      assert %Run{status: :fetching, error: nil} = Repo.reload!(ctx.run)
      assert staged_count(ctx.run) == 12
      args = %{"run_id" => ctx.run.id, "archive" => true}
      assert [%{args: ^args}] = all_enqueued(worker: FetchWorker)

      Process.delete(:on_put)
      assert :ok = perform_job(FetchWorker, args)
      assert Repo.reload!(ctx.run).status == :fetched
      assert ctx.run |> archive_of() |> ids() == jira_ids()
    end

    test "fails the run as archive_failed on the last of those", ctx do
      stage_items(ctx.run, [%{key: "STRA-1"}])
      run = ctx.run |> Ecto.Changeset.change(progress: %{"pages" => 1}) |> Repo.update!()
      fail_put()

      assert :ok = perform_job(FetchWorker, %{run_id: run.id, archive: true}, attempt: 10)

      assert %Run{status: :failed, error: "archive_failed"} = Repo.reload!(ctx.run)
      assert archive_of(ctx.run) == nil
      assert staged_count(ctx.run) == 0
      assert all_enqueued(worker: FetchWorker) == []
    end

    test "is stored on a retry even when the Jira connection is gone by then", ctx do
      fail_put()
      JiraStub.stub_fetch()
      assert {:error, :archive_unavailable} = perform(ctx.run)

      Repo.delete!(ctx.connection)
      Process.delete(:on_put)
      assert :ok = perform(ctx.run, attempt: 2)

      assert Repo.reload!(ctx.run).status == :fetched
      assert ctx.run |> archive_of() |> ids() == jira_ids()
    end

    test "a job that raises there on its last attempt fails the run as archive_failed", ctx do
      # Every page is staged, and one row holds JSON that is no issue.
      stage_items(ctx.run, [%{key: "STRA-1"}])
      Repo.query!("UPDATE import_staged_items SET data = '[1]' WHERE run_id = $1", [ctx.run.id])

      run =
        ctx.run
        |> Ecto.Changeset.change(progress: %{"done" => 1, "total" => 1, "pages" => 1})
        |> Repo.update!()

      assert_raise ArgumentError, fn -> perform(run, attempt: 10) end

      assert %Run{status: :failed, error: "archive_failed"} = Repo.reload!(ctx.run)
    end

    test "a scratch directory that cannot be made is tried again and logs no path", ctx do
      File.write!(ctx.export_dir, "a file in the way")
      JiraStub.stub_fetch()

      log = capture_log(fn -> assert {:error, :archive_unavailable} = perform(ctx.run) end)

      assert log =~ "Jira data archive of run #{ctx.run.id} not written"
      refute log =~ ctx.export_dir
      refute_received {:storage_put, _key}
    end

    test "a key the cleanup worker has claimed is given up, and the move rolled back", ctx do
      fail_put(fn key, source, opts ->
        BlobDeletion |> where([d], d.storage_key == ^key) |> Repo.update_all(set: [attempts: 1])
        Local.put(key, source, opts)
      end)

      JiraStub.stub_fetch()
      assert {:error, :archive_unavailable} = perform(ctx.run)

      assert Repo.reload!(ctx.run).status == :fetching
      assert archive_of(ctx.run) == nil
      assert stored_files() == []
    end

    test "a page staged after the file was written is not left out: the job tries again", ctx do
      stage_items(ctx.run, [%{external_id: "1", key: "STRA-1"}])

      fail_put(fn key, source, opts ->
        stage_items(ctx.run, [%{external_id: "2", key: "STRA-2"}])
        Local.put(key, source, opts)
      end)

      move = fn -> Queries.transition_run(ctx.run, :fetched) end
      assert Archive.store(ctx.run, move) == {:error, :archive_unavailable}

      assert Repo.reload!(ctx.run).status == :fetching
      assert archive_of(ctx.run) == nil
      assert stored_files() == []

      Process.delete(:on_put)
      assert {:ok, %Run{status: :fetched}} = Archive.store(ctx.run, move)
      assert archive_of(ctx.run).item_count == 2
    end

    test "nor is an issue staged again with a text of the same length", ctx do
      stage = fn title ->
        row = "STRA-1" |> jira_item(title: title) |> Staging.item_row()
        {:ok, _bytes} = Staging.upsert_page(ctx.run, [row])
      end

      stage.("Pay 100")

      fail_put(fn key, source, opts ->
        stage.("Pay 900")
        Local.put(key, source, opts)
      end)

      move = fn -> Queries.transition_run(ctx.run, :fetched) end
      assert Archive.store(ctx.run, move) == {:error, :archive_unavailable}

      Process.delete(:on_put)
      assert {:ok, %Run{status: :fetched}} = Archive.store(ctx.run, move)
      assert [%{"title" => "Pay 900"}] = ctx.run |> archive_of() |> archive_items()
    end

    test "of two attempts that overlap, the later one discards only its own file", ctx do
      run = fetched(ctx.run)
      archive = archive_of(run)

      assert Archive.store(run, fn -> {:error, :stale} end) == {:error, :stale}
      assert Archive.store(run, fn -> {:ok, run} end) == {:error, :archive_unavailable}

      assert archive_of(run) == archive
      assert length(archive_items(archive)) == 12
      assert length(stored_files()) == 1
    end
  end

  # -- keeping -----------------------------------------------------------------

  describe "how long it is kept" do
    test "Survives staging purge", ctx do
      run = fetched(ctx.run)
      archive = archive_of(run)

      run
      |> Ecto.Changeset.change(status: :imported, imported_at: ~U[2026-01-01 00:00:00Z])
      |> Repo.update!()

      assert :second |> DateTime.utc_now() |> Retention.purge_staging(14) == 12
      assert staged_count(run) == 0
      assert Retention.purge_archives() == 0

      assert archive_of(run) == archive
      assert ids(archive) == jira_ids()
    end

    test "the purge of a run's own staging leaves it too", ctx do
      run = fetched(ctx.run)
      assert {:ok, 12} = Staging.purge(run)

      assert run |> archive_of() |> ids() |> length() == 12
    end

    test "Undo deletes it", ctx do
      run = ctx.run |> fetched() |> with_status(:imported)
      %{storage_key: key} = archive_of(run)

      assert {:ok, %Run{status: :undone}} = undo(ctx.admin, run)

      assert archive_of(run) == nil
      assert tombstones() == [key]
      assert Storage.exists(key) == {:ok, true}

      assert :ok = perform_job(BlobCleanupWorker, %{})
      assert Storage.exists(key) == {:ok, false}
      assert stored_files() == []
    end

    test "an undo refused to a member keeps it", ctx do
      run = ctx.run |> fetched() |> with_status(:imported)

      assert {:error, _refused} = undo(ctx.member, run)

      assert %RunArchive{} = archive_of(run)
      assert tombstones() == []
    end

    test "the sweep takes those of failed, cancelled and undone runs only", ctx do
      runs =
        for status <- Ecto.Enum.values(Run, :status), into: %{} do
          run = run_fixture(ctx.workspace, %{status: status})
          run_archive_fixture(run)
          {status, run}
        end

      assert Retention.purge_archives() == 3

      kept = for {status, run} <- runs, archive_of(run), do: status
      assert Enum.sort(kept) == [:draft, :fetched, :fetching, :imported, :importing]
      assert length(tombstones()) == 3
    end

    # Documented in docs/imports.md: nobody can open the run any more, so the
    # import is to be cancelled first.
    test "archiving the workspace of a fetched run keeps it", ctx do
      run = fetched(ctx.run)
      assert {:ok, _archived} = OrgWorkspaces.archive_workspace(ctx.admin, ctx.workspace.id)

      assert Retention.purge_archives() == 0
      assert run |> archive_of() |> ids() |> length() == 12
    end

    test "deleting the run queues the file, whatever deletes it", ctx do
      %{storage_key: key} = run_archive_fixture(ctx.run)

      Run |> where([r], r.id == ^ctx.run.id) |> Repo.delete_all()

      assert Repo.aggregate(RunArchive, :count) == 0
      assert tombstones() == [key]
    end

    test "a stale tombstone never removes the file of a live row", ctx do
      %{storage_key: key} = archive = stored_archive_fixture(ctx.run)
      due = DateTime.add(DateTime.utc_now(), -1, :minute)
      Repo.insert!(%BlobDeletion{storage_key: key, delete_after: due})

      assert :ok = perform_job(BlobCleanupWorker, %{})

      assert archive_items(archive) == [%{"external_id" => "10001"}]
      assert tombstones() == []
    end
  end

  # -- quota -------------------------------------------------------------------

  describe "storage usage" do
    test "counts in the Organization of the run's workspace, and on no board", ctx do
      sibling = org_workspace_fixture(ctx.organization, name: "Other")
      run_archive_fixture(ctx.run, %{byte_size: 100})
      run_archive_fixture(run_fixture(sibling), %{byte_size: 23})
      elsewhere = organization_fixture()
      run_archive_fixture(run_fixture(org_workspace_fixture(elsewhere)), %{byte_size: 7})
      board = Kanban.BoardsFixtures.board_fixture(ctx.admin)

      assert Usage.bytes_used({:organization, ctx.organization.id}) === 123
      assert Usage.bytes_used({:organization, elsewhere.id}) === 7
      assert Usage.bytes_used({:board, board.id}) === 0
    end

    test "a full quota does not refuse it", ctx do
      previous = Application.get_env(:kanban, Kanban.Attachments.Limits)
      limits = Keyword.put(previous || [], :organization_quota_bytes, 1)
      Application.put_env(:kanban, Kanban.Attachments.Limits, limits)

      on_exit(fn ->
        if previous,
          do: Application.put_env(:kanban, Kanban.Attachments.Limits, previous),
          else: Application.delete_env(:kanban, Kanban.Attachments.Limits)
      end)

      scope = {:organization, ctx.organization.id}
      run_archive_fixture(run_fixture(ctx.workspace), %{byte_size: 10})
      assert Usage.check_quota(scope, 1) == {:error, :quota_exceeded}

      assert %RunArchive{byte_size: size} = ctx.run |> fetched() |> archive_of()
      assert Usage.bytes_used(scope) == size + 10
    end
  end

  # -- who may have it -----------------------------------------------------------

  describe "fetch_for_download/2" do
    setup ctx do
      %{archive: run_archive_fixture(with_status(ctx.run, :imported))}
    end

    test "gives an org-admin the archive, whoever started the import", ctx do
      other = user_fixture()
      organization_member_fixture(ctx.organization, other, :org_admin)
      :ok = FeatureFlags.enable_for_user(:jira_import, other)
      scope = page_scope(other, ctx.workspace)

      assert {:ok, access} = Archive.fetch_for_download(scope, ctx.run.id)

      assert access.archive == ctx.archive
      assert access.user.id == other.id
      assert access.workspace.id == ctx.workspace.id
      assert refusals() == []
    end

    test "Member refused", ctx do
      scope = page_scope(ctx.member, ctx.workspace)

      assert Archive.fetch_for_download(scope, ctx.run.id) == {:error, :not_found}

      assert [refusal] = refusals()
      assert refusal.metadata["user_id"] == ctx.member.id
      assert refusal.metadata["run_id"] == ctx.run.id
      assert refusal.metadata["surface"] == "controller"
    end

    test "the run's creator is refused once they are no longer an org-admin", ctx do
      # The scope is as the page got it, before the demotion.
      scope = page_scope(ctx.admin, ctx.workspace)
      workspace_member_fixture(ctx.workspace, ctx.admin, :member)

      from(m in OrganizationMember, where: m.user_id == ^ctx.admin.id)
      |> Repo.update_all(set: [role: :member])

      assert Archive.fetch_for_download(scope, ctx.run.id) == {:error, :not_found}
      assert [%{metadata: %{"action" => "view"}}] = refusals()
    end

    test "is not found for a run of another workspace or Organization", ctx do
      sibling = org_workspace_fixture(ctx.organization, name: "Other")
      elsewhere = org_workspace_fixture(organization_fixture())

      for workspace <- [sibling, elsewhere] do
        run = run_fixture(workspace, %{status: :imported})
        run_archive_fixture(run)

        scope = page_scope(ctx.admin, ctx.workspace)

        assert Archive.fetch_for_download(scope, run.id) == {:error, :not_found}
      end
    end

    test "is not found once the run has ended, should its row still be there", ctx do
      scope = page_scope(ctx.admin, ctx.workspace)

      for status <- [:failed, :cancelled, :undone] do
        with_status(ctx.run, status)
        assert Archive.fetch_for_download(scope, ctx.run.id) == {:error, :not_found}
      end

      with_status(ctx.run, :importing)
      assert {:ok, _access} = Archive.fetch_for_download(scope, ctx.run.id)
    end

    test "is not found with the flag off, signed out, or for a run without one", ctx do
      scope = page_scope(ctx.admin, ctx.workspace)
      older = run_fixture(ctx.workspace, %{status: :imported})

      assert Archive.fetch_for_download(scope, older.id) == {:error, :not_found}
      assert Archive.fetch_for_download(nil, ctx.run.id) == {:error, :not_found}

      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.admin)
      assert Archive.fetch_for_download(scope, ctx.run.id) == {:error, :not_found}
    end
  end
end
