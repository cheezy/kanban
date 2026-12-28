defmodule Kanban.Imports.ReportFilesTest do
  @moduledoc """
  What an import did with its Jira files: the files part of the report
  (`Kanban.Imports.Report.Files`), **Retry failed files**
  (`Kanban.Imports.Attachments.Retry`) and what **Undo import** does with the
  copies (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 13.7, 14.3 and
  21.3). Every run here goes through its real jobs.
  """
  # Not async: tests swap the application-wide storage adapter, and feature
  # flags are global.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.AttachmentHookStorage, only: [use_hook_storage: 0]
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Attachments.BlobDeletion
  alias Kanban.Attachments.Storage.Local
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.AuditLog
  alias Kanban.Boards.Board
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.AttachmentLink
  alias Kanban.Imports.Attachments.NotCopied
  alias Kanban.Imports.Attachments.Stranded
  alias Kanban.Imports.Report
  alias Kanban.Imports.Retention
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.RewriteFile
  alias Kanban.Imports.SourceLink
  alias Kanban.Imports.Sources.JiraCloud.Client
  alias Kanban.Imports.Staging
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Workers.AttachmentWorker
  alias Kanban.Imports.Workers.ImportWorker
  alias Kanban.Imports.Workers.RewriteFileWorker

  @site "https://example-site.atlassian.net"

  setup do
    use_hook_storage()

    organization = organization_fixture()
    admin = user_fixture()
    membership = organization_member_fixture(organization, admin, :org_admin)
    other_admin = user_fixture()
    organization_member_fixture(organization, other_admin, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace = org_workspace_fixture(organization)
    workspace_member_fixture(workspace, member, :member)

    for user <- [admin, other_admin, member],
        do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    %{
      membership: membership,
      workspace: workspace,
      connection: connection_fixture(workspace, admin, %{site_url: @site}),
      admin: admin,
      scope: Scope.for_user(admin),
      other_scope: Scope.for_user(other_admin),
      member_scope: Scope.for_user(member)
    }
  end

  # -- helpers -----------------------------------------------------------------

  # Oldest first by id: each is uploaded a minute after the one before.
  defp file(id, name, overrides \\ []) do
    Map.merge(
      %{
        external_id: id,
        filename: name,
        url: "#{@site}/rest/api/3/attachment/content/#{id}",
        size: 3,
        mime_type: "text/plain",
        author: nil,
        created_at: DateTime.add(~U[2026-10-01 09:00:00Z], String.to_integer(id), :minute),
        restricted?: false,
        comment_external_id: nil
      },
      Map.new(overrides)
    )
  end

  defp zip(id, name), do: file(id, name, mime_type: "application/zip")

  defp started(key, files, overrides \\ []),
    do: jira_item(key, [status: jira_status(:in_progress), attachments: files] ++ overrides)

  # A run of `items` imported through its board jobs, with the copy of the
  # files enqueued.
  defp imported(ctx, items) do
    projects = items |> Enum.map(& &1.container_ref) |> Enum.uniq()

    run =
      run_fixture(ctx.workspace, %{
        status: :fetched,
        connection_id: ctx.connection.id,
        created_by_id: ctx.admin.id,
        scope: %{"projects" => projects, "epics" => []}
      })

    stage_full_items(run, items)
    {:ok, _importing} = Imports.start_import(ctx.scope, run)

    for key <- projects,
        do: :ok = perform_job(ImportWorker, %{run_id: run.id, container_key: key})

    Repo.reload!(run)
  end

  # Answers each attachment id from `answers`: a binary is the file and an
  # integer a status. Every request is sent to the test.
  defp stub_files(answers) do
    test_pid = self()

    Req.Test.stub(Client, fn conn ->
      id = List.last(conn.path_info)
      send(test_pid, {:requested, id})

      case Map.fetch!(answers, id) do
        bytes when is_binary(bytes) -> Plug.Conn.send_resp(conn, 200, bytes)
        status -> Plug.Conn.send_resp(conn, status, "no")
      end
    end)
  end

  defp requested(ids \\ []) do
    receive do
      {:requested, id} -> requested([id | ids])
    after
      0 -> Enum.reverse(ids)
    end
  end

  defp board_id(run, key) do
    %{board_id: id} = run |> Imports.import_boards() |> Enum.find(&(&1.key == key))
    id
  end

  defp copy_files(run, key, opts \\ []),
    do: perform_job(AttachmentWorker, %{run_id: run.id, board_id: board_id(run, key)}, opts)

  defp link(run, key), do: Repo.get_by!(TaskLink, run_id: run.id, key: key)
  defp reasons(run, key), do: run |> link(key) |> NotCopied.list() |> Map.new(&{&1.id, &1.reason})
  defp files(run), do: run |> Repo.reload!() |> Report.build() |> Map.fetch!(:files)
  defp counts(run), do: for({outcome, n} <- files(run).counts, n > 0, into: %{}, do: {outcome, n})

  # The boards with a copy waiting, once the jobs enqueued before are gone.
  defp waiting_boards do
    for job <- all_enqueued(worker: AttachmentWorker), do: job.args["board_id"]
  end

  defp drop_jobs, do: Repo.delete_all(Oban.Job)

  # Undoes `run` right after this process's next query that reads `table`.
  defp undo_after_query(table, scope, run) do
    test_pid = self()
    handler_id = {__MODULE__, make_ref()}

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, %{query: query}, _config ->
        if self() == test_pid and query =~ table do
          :telemetry.detach(handler_id)
          send(test_pid, {:undone, Imports.undo_run(scope, run)})
        end
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end

  defp demote(membership),
    do: membership |> Ecto.Changeset.change(role: :member) |> Repo.update!()

  defp tombstones, do: from(d in BlobDeletion, select: d.storage_key) |> Repo.all() |> Enum.sort()

  defp stored_keys, do: from(a in TaskAttachment, select: a.storage_key) |> Repo.all()

  # -- the report --------------------------------------------------------------

  describe "the files part of the report" do
    test "Each attachment in one outcome", ctx do
      run =
        imported(ctx, [
          started("STRA-51", [
            file("1", "copied.txt"),
            file("2", "gone.txt"),
            zip("3", "old.zip"),
            file("4", "secret.txt", restricted?: true)
          ]),
          started("STRA-9", [file("5", "later.txt")]),
          started("STRA-60", [file("6", "deleted.txt")]),
          jira_epic("STRA-50", jira_status(:todo)),
          jira_item("STRA-52", jira_under("STRA-50") ++ [attachments: [file("7", "spec.txt")]])
        ])

      run |> link("STRA-60") |> then(&Repo.get!(Kanban.Tasks.Task, &1.task_id)) |> Repo.delete!()

      stub_files(%{"1" => "one", "2" => 404, "5" => 503})
      assert {:error, :files_unavailable} = copy_files(run, "STRA", attempt: 1)

      files = files(run)

      assert files.counts == %{
               copied: 1,
               linked: 1,
               failed: 1,
               waiting: 1,
               in_rewrite: 1,
               board_deleted: 0,
               not_imported: 1,
               restricted: 1
             }

      assert files.total == 7
      assert files.counts |> Map.values() |> Enum.sum() == files.total
      assert Map.keys(files.counts) |> Enum.sort() == Enum.sort(Report.Files.outcomes())

      assert files.failed == [
               %{
                 id: "2",
                 key: "STRA-51",
                 filename: "gone.txt",
                 reason: "failed",
                 url: @site <> "/rest/api/3/attachment/content/2",
                 retry?: true
               }
             ]

      assert [%{id: "3", key: "STRA-51", reason: "type_not_stored", retry?: false}] = files.linked
      assert files.retryable == 1
      # Restricted files are counted, never named.
      refute inspect(files) =~ "secret.txt"
    end

    test "a file waits while its board is being written, and is on no task if it fails", ctx do
      run =
        run_fixture(ctx.workspace, %{
          status: :importing,
          created_by_id: ctx.admin.id,
          progress: %{
            "boards" => [
              %{"key" => "STRA", "status" => "pending", "board_id" => nil, "error" => nil},
              %{"key" => "OPS", "status" => "failed", "board_id" => nil, "error" => "x"}
            ]
          }
        })

      stage_full_items(run, [
        started("STRA-1", [file("1", "a.txt")]),
        started("OPS-1", [file("2", "b.txt")])
      ])

      assert counts(run) == %{waiting: 1, not_imported: 1}
    end

    test "a file removed in Stride still counts as copied", ctx do
      run = imported(ctx, [started("STRA-1", [file("1", "a.txt")])])
      stub_files(%{"1" => "one"})
      assert :ok = copy_files(run, "STRA")
      Repo.delete_all(TaskAttachment)

      assert counts(run) == %{copied: 1}
    end

    test "a failed file of a deleted task stays listed but cannot be tried again", ctx do
      run = imported(ctx, [started("STRA-1", [file("1", "a.txt")])])
      stub_files(%{"1" => 404})
      assert :ok = copy_files(run, "STRA")
      run |> link("STRA-1") |> then(&Repo.get!(Kanban.Tasks.Task, &1.task_id)) |> Repo.delete!()

      assert %{failed: [%{id: "1", retry?: false}], retryable: 0} = files(run)
      assert Imports.retry_failed_files(ctx.scope, run) == {:ok, 0}
      assert reasons(run, "STRA-1") == %{"1" => "failed"}
    end

    test "files are listed by issue number, then by id", ctx do
      run =
        imported(ctx, [
          started("STRA-10", [zip("1", "a.zip")]),
          started("STRA-9", [zip("3", "c.zip"), zip("2", "b.zip")])
        ])

      stub_files(%{})
      assert :ok = copy_files(run, "STRA")

      assert for(file <- files(run).linked, do: {file.key, file.id}) ==
               [{"STRA-9", "2"}, {"STRA-9", "3"}, {"STRA-10", "1"}]
    end

    test "there is nothing to count without staged files", ctx do
      run = imported(ctx, [started("STRA-1", [file("1", "a.txt")]), started("STRA-2", [])])
      assert files(run).total == 1

      {:ok, _count} = Staging.purge(run)
      assert %{total: 0, linked: [], failed: [], retryable: 0} = files(run)
    end
  end

  describe "the files of a rewrite" do
    # A run with one epic to rewrite: STRA-52 has five files, one of which the
    # store refuses and one that Jira does not give, and STRA-53 another two,
    # the first restricted.
    setup ctx do
      run =
        imported(ctx, [
          started("STRA-1", []),
          jira_epic("STRA-50", jira_status(:todo)),
          jira_item(
            "STRA-52",
            jira_under("STRA-50") ++
              [
                attachments: [
                  file("1", "same.txt"),
                  zip("2", "b.zip"),
                  file("3", "same.txt"),
                  file("4", "lost.txt"),
                  file("5", "unused.txt")
                ]
              ]
          ),
          jira_item(
            "STRA-53",
            jira_under("STRA-50") ++
              [attachments: [file("6", "hidden.txt", restricted?: true), file("7", "late.txt")]]
          )
        ])

      rewrite = Repo.get_by!(Rewrite, run_id: run.id, group_key: "STRA-50")
      %{run: run, rewrite: rewrite}
    end

    defp freeze(ctx) do
      stub_files(%{"1" => "one", "3" => "3.3", "4" => 404, "5" => "5.5", "7" => "7.7"})
      ids = %{run_id: ctx.run.id, rewrite_id: ctx.rewrite.id}
      assert :ok = perform_job(RewriteFileWorker, ids)
      assert %{status: :pending} = Repo.reload!(ctx.rewrite)
    end

    defp held(ctx, external_id),
      do: Repo.get_by!(RewriteFile, rewrite_id: ctx.rewrite.id, external_id: external_id)

    defp update_rewrite(ctx, changes),
      do: ctx.rewrite |> Repo.reload!() |> Ecto.Changeset.change(changes) |> Repo.update!()

    # Signs the rewrite off as if a task had been written from each issue of
    # `keys`, all of them on one task. `cited` are the files a task uses.
    defp sign_off(ctx, keys, cited, review \\ %{}) do
      task_id = link(ctx.run, "STRA-1").task_id

      for key <- keys do
        %SourceLink{task_id: task_id, rewrite_id: ctx.rewrite.id}
        |> SourceLink.changeset(%{external_id: key, external_key: key})
        |> Repo.insert!()
      end

      cites = [%{"task_index" => 0, "files" => Enum.map(cited, & &1.id)}]

      update_rewrite(ctx,
        status: :signed_off,
        draft: %{"tasks" => [%{}], "download_results" => downloaded(cited)},
        coverage: %{"coverage_map" => %{"tasks" => cites}, "review" => review}
      )
    end

    defp downloaded(files),
      do: for(file <- files, do: %{"file_id" => file.id, "result" => "downloaded"})

    test "of an issue dropped at sign-off are on no task, unless another task uses one", ctx do
      freeze(ctx)
      dropped = %{"dropped" => [%{"key" => "STRA-52", "id" => nil, "reason" => "Done"}]}
      sign_off(ctx, ["STRA-53"], [held(ctx, "3"), held(ctx, "7")], dropped)

      # The one Jira did not give and the refused one have no task either.
      assert counts(ctx.run) == %{copied: 2, not_imported: 4, restricted: 1}
    end

    test "of an issue whose tasks were deleted are on no task", ctx do
      freeze(ctx)
      sign_off(ctx, ["STRA-52", "STRA-53"], [held(ctx, "1"), held(ctx, "7")])
      assert %{copied: 2, linked: 3, failed: 1} = counts(ctx.run)

      Kanban.Tasks.Task |> Repo.get!(link(ctx.run, "STRA-1").task_id) |> Repo.delete!()
      assert counts(ctx.run) == %{not_imported: 6, restricted: 1}

      # Until the copy finds its task gone, a file waits.
      ctx |> held("7") |> Ecto.Changeset.change(pending_task_ids: [1]) |> Repo.update!()
      assert counts(ctx.run) == %{not_imported: 5, waiting: 1, restricted: 1}
    end

    # The rewrite and its links went with the board, and a task moved to
    # another board before then still has its files.
    test "of a board deleted since are not said to be on no task", ctx do
      freeze(ctx)
      sign_off(ctx, ["STRA-52", "STRA-53"], [held(ctx, "1"), held(ctx, "7")])
      Board |> Repo.get!(ctx.rewrite.board_id) |> Repo.delete!()

      assert counts(ctx.run) == %{board_deleted: 6, restricted: 1}
    end

    test "wait for it until sign-off, with the reason of those not copied", ctx do
      assert counts(ctx.run) == %{in_rewrite: 6, restricted: 1}

      freeze(ctx)
      files = files(ctx.run)

      assert %{in_rewrite: 4, linked: 1, failed: 1, restricted: 1} =
               Map.take(files.counts, [:in_rewrite, :linked, :failed, :restricted])

      assert files.total == 7
      assert [%{id: "2", key: "STRA-52", reason: "type_not_stored"}] = files.linked
      # Its bundle is frozen, so there is nothing to retry.
      assert [%{id: "4", filename: "lost.txt", retry?: false, url: @site <> _path}] = files.failed
      assert files.retryable == 0
      assert Imports.retry_failed_files(ctx.scope, ctx.run) == {:ok, 0}
    end

    test "are copied, waiting or not used once it is signed off", ctx do
      freeze(ctx)
      [first, second, unused, late] = for id <- ["1", "3", "5", "7"], do: held(ctx, id)

      sign_off(ctx, ["STRA-52", "STRA-53"], [])
      results = downloaded([first, second, unused, late])

      update_rewrite(ctx,
        draft: %{"tasks" => [%{}, %{}], "download_results" => results},
        coverage: %{
          "coverage_map" => %{
            "tasks" => [
              %{"task_index" => 0, "files" => [second.id, late.id]},
              %{"task_index" => 1, "files" => [first.id]}
            ]
          },
          # The person left the second task out, so its file went nowhere.
          "review" => %{"left_out" => [1]}
        }
      )

      # What sign-off leaves behind: a file to copy keeps its row.
      for file <- [first, second, unused], do: Repo.delete!(file)
      late |> Ecto.Changeset.change(pending_task_ids: [1]) |> Repo.update!()

      files = files(ctx.run)

      # Two files of one name on one issue: the one the task uses is copied.
      assert for(file <- files.linked, do: {file.id, file.reason}) ==
               [{"1", "not_used"}, {"2", "type_not_stored"}, {"5", "not_used"}]

      assert files.counts == %{
               copied: 1,
               linked: 3,
               failed: 1,
               waiting: 1,
               in_rewrite: 0,
               board_deleted: 0,
               not_imported: 0,
               restricted: 1
             }
    end

    test "are on no task when the epic is left in Jira", ctx do
      freeze(ctx)
      {:ok, _left} = Imports.leave_rewrite_in_jira(ctx.scope, ctx.run, ctx.rewrite.id, "Vendor")

      assert counts(ctx.run) == %{not_imported: 6, restricted: 1}
    end

    test "a bundle that cannot be read loses no file", ctx do
      freeze(ctx)
      update_rewrite(ctx, bundle_json: "[]")

      assert counts(ctx.run) == %{not_imported: 6, restricted: 1}
    end
  end

  # -- retry ------------------------------------------------------------------

  describe "retry_failed_files/3" do
    # STRA has a copied, a failed and a refused file, OPS a copied and a
    # refused one, and ENG a failed one.
    defp with_failed(ctx) do
      run =
        imported(ctx, [
          started("STRA-51", [file("1", "a.txt"), file("2", "b.txt"), zip("3", "c.zip")]),
          started("OPS-1", [file("4", "d.txt"), zip("6", "f.zip")]),
          started("ENG-1", [file("5", "e.txt")])
        ])

      stub_files(%{"1" => "one", "2" => 404, "4" => "4.4", "5" => 404})
      for key <- ["STRA", "OPS", "ENG"], do: :ok = copy_files(run, key)
      assert Enum.sort(requested()) == ["1", "2", "4", "5"]
      drop_jobs()
      run
    end

    test "Retry re-enqueues only failed", ctx do
      run = with_failed(ctx)
      Phoenix.PubSub.subscribe(Kanban.PubSub, "import_run:#{run.id}")

      assert Imports.retry_failed_files(ctx.scope, run) == {:ok, 2}

      # One job for each board with a failed file, none for the other.
      assert Enum.sort(waiting_boards()) ==
               Enum.sort([board_id(run, "STRA"), board_id(run, "ENG")])

      assert length(all_enqueued()) == 2
      # The task says the file is missing until it is there.
      assert reasons(run, "STRA-51") == %{"2" => "failed", "3" => "type_not_stored"}
      assert %{failed: [], retryable: 0} = files(run)
      assert counts(run) == %{copied: 2, linked: 2, waiting: 2}
      assert_received {:import_run_updated, %{status: :imported}}

      # The job asks Jira for the failed file alone.
      stub_files(%{"2" => "two", "5" => 404})
      assert :ok = copy_files(run, "STRA")
      assert requested() == ["2"]
      assert_received {:import_run_updated, %{status: :imported}}
      assert :ok = copy_files(run, "ENG")

      assert Repo.aggregate(AttachmentLink, :count) == 3
      assert counts(run) == %{copied: 3, linked: 2, failed: 1}
      assert files(run).retryable == 1
      assert reasons(run, "STRA-51") == %{"3" => "type_not_stored"}
      assert reasons(run, "ENG-1") == %{"5" => "failed"}
    end

    test "a file whose staged data is purged before its job runs stays listed as failed", ctx do
      run = with_failed(ctx)
      assert {:ok, 2} = Imports.retry_failed_files(ctx.scope, run)
      {:ok, _count} = Staging.purge(run)
      stub_files(%{})

      assert :ok = copy_files(run, "STRA")
      assert requested() == []
      assert reasons(run, "STRA-51") == %{"2" => "failed", "3" => "type_not_stored"}
    end

    test "a job that gives up before asking for the file leaves it to be tried", ctx do
      run =
        imported(ctx, [
          started("STRA-1", [file("1", "a.txt")]),
          started("STRA-2", [file("2", "b.txt"), file("3", "c.txt"), file("4", "d.txt")])
        ])

      stub_files(%{"1" => 404, "2" => 503, "3" => 503, "4" => 503})
      assert {:error, :files_unavailable} = copy_files(run, "STRA", attempt: 1)
      assert reasons(run, "STRA-1") == %{"1" => "failed"}
      # The press finds the board's job waiting, and adds none.
      assert Imports.retry_failed_files(ctx.scope, run) == {:ok, 1}
      requested()

      # The last attempt starts at the second task and stops there.
      assert :ok = copy_files(run, "STRA", attempt: 10)
      assert requested() == ["2", "3", "4"]
      assert counts(run) == %{waiting: 1, failed: 3}

      # A crash on the last attempt leaves it too.
      assert :ok = Imports.Attachments.give_up(run.id, board_id(run, "STRA"))
      assert counts(run) == %{waiting: 1, failed: 3}

      drop_jobs()
      assert DateTime.utc_now() |> DateTime.add(2, :hour) |> Stranded.requeue() == 1
      stub_files(%{"1" => "one"})
      assert :ok = copy_files(run, "STRA")
      assert requested() == ["1"]
      assert counts(run) == %{copied: 1, failed: 3}
    end

    test "when the job could not ask Jira, it says why and changes nothing", ctx do
      run = with_failed(ctx)
      before = {reasons(run, "STRA-51"), reasons(run, "ENG-1")}
      demote(ctx.membership)
      workspace_member_fixture(ctx.workspace, ctx.admin, :member)

      # The run's creator still sees the workspace but may import no more,
      # though the one who asks may.
      assert Imports.retry_failed_files(ctx.other_scope, run) ==
               {:error, {:copy_refused, "not_allowed"}}

      # The creator asked for nothing, so no refusal is recorded as theirs.
      assert AuditLog.list_events([action: "import_action_refused"], order: :asc) == []

      ctx.membership
      |> Repo.reload!()
      |> Ecto.Changeset.change(role: :org_admin)
      |> Repo.update!()

      Repo.delete!(ctx.connection)

      assert Imports.retry_failed_files(ctx.other_scope, run) ==
               {:error, {:copy_refused, "connection_missing"}}

      assert {reasons(run, "STRA-51"), reasons(run, "ENG-1")} == before
      assert files(run).retryable == 2
      assert all_enqueued() == []
    end

    test "an archived workspace refuses it", ctx do
      run = with_failed(ctx)

      ctx.workspace
      |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second))
      |> Repo.update!()

      assert Imports.retry_failed_files(ctx.scope, run) == {:error, :workspace_archived}
      assert files(run).retryable == 2
      assert all_enqueued() == []
    end

    test "a second press finds nothing to retry and enqueues nothing", ctx do
      run = with_failed(ctx)
      assert {:ok, 2} = Imports.retry_failed_files(ctx.scope, run)
      Phoenix.PubSub.subscribe(Kanban.PubSub, "import_run:#{run.id}")

      assert Imports.retry_failed_files(ctx.scope, run) == {:ok, 0}
      assert length(all_enqueued()) == 2
      refute_received {:import_run_updated, _update}
    end

    test "once the import is 14 days old its files are still counted, none to be tried", ctx do
      run = with_failed(ctx)
      before = files(run)
      assert before.retryable == 2
      # One is waiting for its job when the staging goes.
      assert {:ok, 2} = Imports.retry_failed_files(ctx.scope, run)
      assert counts(run)[:waiting] == 2

      later = DateTime.add(run.imported_at, 15, :day)
      assert Retention.purge_staging(later, 14) == 3

      kept = files(run)
      assert {kept.total, kept.counts} == {before.total, before.counts}
      assert kept.linked == before.linked
      assert kept.retryable == 0
      refute Enum.any?(kept.failed, & &1.retry?)
      assert Enum.map(kept.failed, & &1.id) == Enum.map(before.failed, & &1.id)
    end

    test "leaves the failed files of an issue that is no longer staged", ctx do
      run = with_failed(ctx)
      {:ok, _count} = Staging.purge(run)

      assert Imports.retry_failed_files(ctx.scope, run) == {:ok, 0}
      assert all_enqueued() == []
      assert reasons(run, "STRA-51") == %{"2" => "failed", "3" => "type_not_stored"}
    end

    test "the files of another run stay as they are", ctx do
      run = with_failed(ctx)

      other =
        run_fixture(ctx.workspace, %{
          status: :imported,
          created_by_id: ctx.admin.id,
          connection_id: ctx.connection.id
        })

      assert Imports.retry_failed_files(ctx.scope, other) == {:ok, 0}
      assert %{"2" => "failed"} = reasons(run, "STRA-51")
      assert all_enqueued() == []
    end

    test "any org-admin may, and the role is read at call time", ctx do
      run = with_failed(ctx)

      # The run's creator, who is an org-admin no longer.
      demoted = demote(ctx.membership)
      workspace_member_fixture(ctx.workspace, ctx.admin, :member)

      assert Imports.retry_failed_files(ctx.scope, run, surface: :live_view) ==
               {:error, :forbidden}

      demoted |> Ecto.Changeset.change(role: :org_admin) |> Repo.update!()

      assert Imports.retry_failed_files(ctx.member_scope, run) == {:error, :forbidden}
      assert {:error, _unreachable} = Imports.retry_failed_files(user_scope_fixture(), run)
      assert Imports.retry_failed_files(nil, run) == {:error, :user_unavailable}

      assert %{"2" => "failed"} = reasons(run, "STRA-51")
      assert all_enqueued() == []

      assert [refused | _more] =
               AuditLog.list_events([action: "import_action_refused"], order: :asc)

      assert refused.metadata["run_id"] == run.id

      assert Imports.retry_failed_files(ctx.other_scope, run) == {:ok, 2}
    end

    test "with the flag off it is refused", ctx do
      run = with_failed(ctx)
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.admin)

      assert {:error, :not_found} = Imports.retry_failed_files(ctx.scope, run)
      assert all_enqueued() == []
    end

    test "a run that was undone, or never imported, is refused", ctx do
      run = with_failed(ctx)
      {:ok, _undone} = Imports.undo_run(ctx.scope, run)
      # The page still holds the run as it was.
      assert run.status == :imported
      assert Imports.retry_failed_files(ctx.scope, run) == {:error, :invalid_transition}

      draft = run_fixture(ctx.workspace, %{status: :draft, created_by_id: ctx.admin.id})
      assert Imports.retry_failed_files(ctx.scope, draft) == {:error, :invalid_transition}
      assert all_enqueued(worker: AttachmentWorker) == []
    end

    test "an undo that lands during the retry leaves nothing enqueued", ctx do
      run = with_failed(ctx)

      # Once the retry has seen the run imported and listed its failed files.
      undo_after_query("import_staged_items", ctx.other_scope, run)

      assert Imports.retry_failed_files(ctx.scope, run) == {:error, :stale}
      assert_received {:undone, {:ok, %{status: :undone}}}
      assert all_enqueued() == []
    end

    test "files marked with no job enqueued are found the next day", ctx do
      run = with_failed(ctx)
      # The server stopped between the two steps.
      assert run |> link("STRA-51") |> Map.fetch!(:id) |> NotCopied.retry_failed() == 1

      assert DateTime.utc_now() |> DateTime.add(2, :hour) |> Stranded.requeue() == 1
      assert waiting_boards() == [board_id(run, "STRA")]
    end
  end

  describe "NotCopied.retry_failed/1" do
    test "keeps the other data of the link, and passes over one that is gone", ctx do
      run = imported(ctx, [started("STRA-1", [file("1", "a.txt")])])
      link = link(run, "STRA-1")

      :ok =
        NotCopied.record(link.id, [
          %{id: "1", filename: "a.txt", reason: :failed},
          %{id: "2", filename: "b.zip", reason: :type_not_stored}
        ])

      link
      |> Repo.reload!()
      |> then(&Ecto.Changeset.change(&1, unmapped: Map.put(&1.unmapped, "Team", "Core")))
      |> Repo.update!()

      assert NotCopied.retry_failed(link.id) == 1
      assert %{"Team" => "Core"} = Repo.reload!(link).unmapped
      marked = for file <- link |> Repo.reload!() |> NotCopied.list(), do: {file.id, file.retry?}
      assert marked == [{"1", true}, {"2", false}]

      # Marked once only, and still marked when another file is recorded.
      assert NotCopied.retry_failed(link.id) == 0
      :ok = NotCopied.record(link.id, [%{id: "3", filename: "c.txt", reason: :empty}])
      assert [%{id: "1", retry?: true} | _rest] = link |> Repo.reload!() |> NotCopied.list()

      # What the next copy says of the file takes the mark off.
      :ok = NotCopied.record(link.id, [%{id: "1", filename: "a.txt", reason: :failed}])
      assert link |> Repo.reload!() |> NotCopied.list() |> Enum.all?(&(not &1.retry?))
      assert NotCopied.retry_failed(-1) == 0
    end
  end

  # -- undo -------------------------------------------------------------------

  describe "undo_run/3" do
    test "Undo tombstones copies", ctx do
      run =
        imported(ctx, [
          started("STRA-51", [file("1", "a.txt"), file("2", "b.txt")]),
          started("OPS-1", [file("3", "c.txt"), file("4", "d.txt")]),
          jira_epic("STRA-50", jira_status(:todo)),
          jira_item("STRA-52", jira_under("STRA-50") ++ [attachments: [file("5", "e.txt")]])
        ])

      stub_files(%{"1" => "one", "2" => "two", "3" => "3.3", "4" => 404, "5" => "5.5"})
      for key <- ["STRA", "OPS"], do: :ok = copy_files(run, key)
      rewrite = Repo.get_by!(Rewrite, run_id: run.id, group_key: "STRA-50")
      :ok = perform_job(RewriteFileWorker, %{run_id: run.id, rewrite_id: rewrite.id})

      # Three copies on tasks and the file the rewrite holds.
      copies = stored_keys() ++ [Repo.get_by!(RewriteFile, rewrite_id: rewrite.id).storage_key]
      assert length(copies) == 4
      assert tombstones() == []
      drop_jobs()

      assert {:ok, %{status: :undone}} = Imports.undo_run(ctx.scope, run)

      assert tombstones() == Enum.sort(copies)
      assert Repo.aggregate(TaskAttachment, :count) == 0
      assert Repo.aggregate(AttachmentLink, :count) == 0
      # Nothing is queued to copy them again, and the daily job finds nothing.
      assert all_enqueued() == []
      assert DateTime.utc_now() |> DateTime.add(48, :hour) |> Stranded.requeue() == 0
    end

    test "Undo while a copy job is running", ctx do
      run = imported(ctx, [started("STRA-51", [file("1", "a.txt"), file("2", "b.txt")])])
      board_id = board_id(run, "STRA")
      stub_files(%{"1" => "one", "2" => "two"})

      # The second file is in storage and its row not yet written.
      Process.put(:on_put, fn key, source, opts ->
        if stored_keys() != [] do
          Process.put(:first_copy, stored_keys())
          Process.put(:in_flight, key)
          assert {:ok, %{status: :undone}} = Imports.undo_run(ctx.scope, run)
        end

        Local.put(key, source, opts)
      end)

      assert :ok = perform_job(AttachmentWorker, %{run_id: run.id, board_id: board_id})

      assert Repo.aggregate(TaskAttachment, :count) == 0
      # The copy that was made is queued for removal, and the one refused by
      # the undo is deleted from storage at once.
      in_flight = Process.get(:in_flight)
      assert tombstones() == Process.get(:first_copy)
      assert_received {:storage_deleted, ^in_flight}
      assert Local.exists(in_flight) == {:ok, false}
      assert all_enqueued(worker: AttachmentWorker) == []

      # A job that comes later asks Jira nothing.
      assert requested() == ["1", "2"]
      assert :ok = perform_job(AttachmentWorker, %{run_id: run.id, board_id: board_id})
      assert requested() == []
    end
  end
end
