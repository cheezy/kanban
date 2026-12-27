defmodule Kanban.Imports.Workers.RewriteFileWorkerTest do
  @moduledoc """
  The copy of a rewrite's Jira files after Import, from the job through the
  stored bytes to the frozen bundle.
  """
  # Not async: tests swap the application-wide storage adapter and attachment
  # limits, and feature flags are global.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.AttachmentHookStorage, only: [use_hook_storage: 0]
  import Kanban.AttachmentsFixtures, only: [rewrite_file_fixture: 2, tiny_png: 0]
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Attachments.BlobDeletion
  alias Kanban.Attachments.Limits
  alias Kanban.Attachments.Storage.Local
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Connection
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.FileCopy
  alias Kanban.Imports.Rewrite.Freeze
  alias Kanban.Imports.RewriteFile
  alias Kanban.Imports.Sources.JiraCloud.Client
  alias Kanban.Imports.Workers.RewriteFileWorker
  alias Kanban.Imports.Writer

  @site "https://example-site.atlassian.net"
  @span [:kanban, :import, :attachments, :stop]
  @api_keys ~w(id filename content_type byte_size sha256 comment_id uploaded_at download_url)

  setup do
    use_hook_storage()
    previous = Application.fetch_env(:kanban, Limits)
    on_exit(fn -> restore_limits(previous) end)

    organization = organization_fixture()
    admin = user_fixture()
    member = organization_member_fixture(organization, admin, :org_admin)
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)
    workspace = org_workspace_fixture(organization)
    connection = connection_fixture(workspace, admin, %{site_url: @site})

    run =
      run_fixture(workspace, %{
        status: :importing,
        connection_id: connection.id,
        created_by_id: admin.id
      })

    %{admin: admin, member: member, workspace: workspace, connection: connection, run: run}
  end

  # -- helpers -----------------------------------------------------------------

  defp restore_limits({:ok, limits}), do: Application.put_env(:kanban, Limits, limits)
  defp restore_limits(:error), do: Application.delete_env(:kanban, Limits)

  defp put_limits(limits) do
    current = Application.get_env(:kanban, Limits, [])
    Application.put_env(:kanban, Limits, Keyword.merge(current, limits))
  end

  defp file(id, name, bytes, overrides \\ []) do
    Map.merge(
      %{
        external_id: id,
        filename: name,
        url: "#{@site}/rest/api/3/attachment/content/#{id}",
        size: byte_size(bytes),
        mime_type: "text/plain",
        author: nil,
        created_at: DateTime.add(~U[2026-10-01 09:00:00Z], String.to_integer(id), :minute),
        restricted?: false,
        comment_external_id: nil
      },
      Map.new(overrides)
    )
  end

  # A written board whose rewrite of the epic STRA-50 has `files` on its one
  # story, STRA-51. Import has just run, so the copy is enqueued.
  defp written(ctx, files, overrides \\ []) do
    items =
      jira_board_items() ++
        [
          jira_epic("STRA-50", jira_status(:todo)),
          jira_item("STRA-51", jira_under("STRA-50") ++ [attachments: files] ++ overrides)
        ]

    stage_full_items(ctx.run, items)
    {:ok, summary} = Writer.write_board(ctx.run, "STRA", ctx.admin)
    :ok = Freeze.after_write(ctx.run, "STRA", {:ok, summary})
    Repo.get_by!(Rewrite, run_id: ctx.run.id, group_key: "STRA-50")
  end

  # Answers each attachment id from `answers`: a binary is the file, a
  # function gets the conn, and :down is a dropped connection. Every request
  # is sent to the test.
  defp stub_files(answers) do
    test_pid = self()

    Req.Test.stub(Client, fn conn ->
      id = List.last(conn.path_info)
      conn = Plug.Conn.fetch_query_params(conn)
      send(test_pid, {:requested, id, conn.query_params})
      answers |> Map.fetch!(id) |> answer(conn)
    end)
  end

  defp answer(bytes, conn) when is_binary(bytes), do: Plug.Conn.send_resp(conn, 200, bytes)
  defp answer(status, conn) when is_integer(status), do: Plug.Conn.send_resp(conn, status, "no")
  defp answer(:down, conn), do: Req.Test.transport_error(conn, :econnrefused)
  defp answer(fun, conn), do: fun.(conn)

  defp requested(ids \\ []) do
    receive do
      {:requested, id, _params} -> requested([id | ids])
    after
      0 -> Enum.reverse(ids)
    end
  end

  defp perform(rewrite, opts \\ []) do
    perform_job(RewriteFileWorker, %{run_id: rewrite.run_id, rewrite_id: rewrite.id}, opts)
  end

  defp bundle(rewrite), do: Jason.decode!(Repo.reload!(rewrite).bundle_json)

  defp reasons(rewrite),
    do: Map.new(bundle(rewrite)["files_not_copied"], &{&1["filename"], &1["reason"]})

  defp files(rewrite),
    do: from(f in RewriteFile, where: f.rewrite_id == ^rewrite.id, order_by: f.id) |> Repo.all()

  defp demote(member), do: member |> Ecto.Changeset.change(role: :member) |> Repo.update!()

  defp sha256(bytes), do: :sha256 |> :crypto.hash(bytes) |> Base.encode16(case: :lower)

  # -- the matrix ----------------------------------------------------------------

  describe "copying" do
    test "Worker stores a file and the bundle lists it", ctx do
      png = tiny_png()

      rewrite =
        written(ctx, [
          file("10019", "shot.png", png,
            mime_type: "image/png",
            comment_external_id: "10067",
            author: %{account_id: "a", name: "Admin", email: String.upcase(ctx.admin.email)}
          )
        ])

      assert Repo.reload!(rewrite).status == :preparing

      assert_enqueued(
        worker: RewriteFileWorker,
        args: %{run_id: ctx.run.id, rewrite_id: rewrite.id}
      )

      Phoenix.PubSub.subscribe(Kanban.PubSub, "import_run:#{ctx.run.id}")
      stub_files(%{"10019" => png})

      assert :ok = perform(rewrite)

      assert [stored] = files(rewrite)
      assert stored.external_id == "10019"
      assert stored.external_key == "STRA-51"
      assert stored.comment_external_id == "10067"
      assert stored.uploaded_by_id == ctx.admin.id
      assert {:ok, chunks} = Local.stream(stored.storage_key)
      assert Enum.join(chunks) == png

      frozen = Repo.reload!(rewrite)
      assert frozen.status == :pending
      assert frozen.bundle_sha256 == Rewrite.sha256_hex(frozen.bundle_json)

      assert %{"files" => [listed], "files_not_copied" => []} = bundle(rewrite)

      assert listed == %{
               "id" => stored.id,
               "filename" => "shot.png",
               "content_type" => "image/png",
               "byte_size" => byte_size(png),
               "sha256" => sha256(png),
               "comment_id" => nil,
               "uploaded_at" => DateTime.to_iso8601(stored.uploaded_at),
               "download_url" => "/api/import_rewrites/#{rewrite.id}/files/#{stored.id}",
               "key" => "STRA-51"
             }

      # The keys of a task attachment in the API, and the Jira issue.
      assert listed |> Map.keys() |> Enum.sort() == Enum.sort(["key" | @api_keys])

      rewrite_id = rewrite.id
      assert_received {:import_rewrite_updated, %{id: ^rewrite_id}}
    end

    test "A redirect from Jira is an error", ctx do
      rewrite = written(ctx, [file("1", "a.txt", "one"), file("2", "b.txt", "two")])

      redirect = fn conn ->
        conn
        |> Plug.Conn.put_resp_header("location", "https://api.media.atlassian.com/file/1")
        |> Plug.Conn.send_resp(303, "")
      end

      stub_files(%{"1" => redirect, "2" => "two"})

      assert :ok = perform(rewrite)

      # One request for it, asking Jira not to redirect, and none after.
      assert_received {:requested, "1", %{"redirect" => "false"}}
      assert requested() == ["2"]
      assert [%{external_id: "2"}] = files(rewrite)
      assert reasons(rewrite) == %{"a.txt" => "failed"}
    end

    test "Restricted-only file skipped", ctx do
      moved = %{
        field: "attachment",
        from: nil,
        to: "secret-salaries.txt",
        from_id: nil,
        to_id: "7",
        at: ~U[2026-10-02 09:00:00Z],
        actor: nil
      }

      attach_telemetry(@span)

      rewrite =
        written(
          ctx,
          [
            file("7", "secret-salaries.txt", "hidden", restricted?: true),
            file("8", "open.txt", "open")
          ],
          transitions: [moved, %{moved | to: "open.txt", to_id: "8"}]
        )

      stub_files(%{"8" => "open"})
      assert :ok = perform(rewrite)

      assert requested() == ["8"]
      assert [%{external_id: "8"}] = files(rewrite)

      # Not even its name is in the bundle; only the count says it was there.
      refute Repo.reload!(rewrite).bundle_json =~ "secret-salaries"
      assert bundle(rewrite)["files_not_copied"] == []
      assert_received {:telemetry_event, @span, %{restricted: 1, copied: 1}, %{outcome: :frozen}}
    end

    test "a file a restricted comment on another issue links to is skipped", ctx do
      # A comment on STRA-90, which this rewrite does not hold, links to it.
      stage_full_items(ctx.run, [jira_item("STRA-90", hidden_file_ids: ["7"])])
      files = [file("7", "secret-salaries.txt", "hidden"), file("8", "open.txt", "open")]
      rewrite = written(ctx, files)

      stub_files(%{"8" => "open"})
      assert :ok = perform(rewrite)

      assert requested() == ["8"]
      refute Repo.reload!(rewrite).bundle_json =~ "secret-salaries"
      assert [%{"filename" => "open.txt"}] = bundle(rewrite)["files"]
    end

    test "Retry stores once", ctx do
      rewrite = written(ctx, [file("1", "a.txt", "one"), file("2", "b.txt", "two")])

      stub_files(%{"1" => "one", "2" => :down})
      assert {:error, :files_unavailable} = perform(rewrite, attempt: 1)
      assert requested() == ["1", "2"]
      assert Repo.reload!(rewrite).status == :preparing

      stub_files(%{"1" => "one", "2" => "two"})
      assert :ok = perform(rewrite, attempt: 2)
      assert requested() == ["2"]
      assert rewrite |> files() |> Enum.map(& &1.external_id) == ["1", "2"]
      assert Enum.map(bundle(rewrite)["files"], & &1["filename"]) == ["a.txt", "b.txt"]

      # A second job for a frozen rewrite does nothing.
      frozen = Repo.reload!(rewrite)
      assert :ok = perform(rewrite)
      assert requested() == []
      assert Repo.reload!(rewrite) == frozen
    end

    test "Leave in Jira tombstones files", ctx do
      rewrite = written(ctx, [file("1", "a.txt", "one"), file("2", "b.txt", "two")])
      stub_files(%{"1" => "one", "2" => "two"})
      assert :ok = perform(rewrite)
      keys = rewrite |> files() |> Enum.map(& &1.storage_key) |> Enum.sort()
      assert length(keys) == 2

      scope = Scope.for_user(ctx.admin)
      run = Repo.reload!(ctx.run)

      assert {:ok, %{status: :left_in_jira}} =
               Imports.leave_rewrite_in_jira(scope, run, rewrite.id, "Not needed")

      assert files(rewrite) == []

      assert from(d in BlobDeletion, where: d.storage_key in ^keys, select: d.storage_key)
             |> Repo.all()
             |> Enum.sort() == keys
    end

    test "A body larger than Jira reported is refused", ctx do
      rewrite = written(ctx, [file("1", "a.txt", "one"), file("2", "b.txt", "two")])
      stub_files(%{"1" => "one and more", "2" => "two"})

      assert :ok = perform(rewrite)

      assert [%{external_id: "2"}] = files(rewrite)
      assert reasons(rewrite) == %{"a.txt" => "too_large"}
    end
  end

  describe "files that are not copied" do
    test "a refused type, name or size sends no request and is a link with its reason", ctx do
      put_limits(max_file_bytes: 10)

      rewrite =
        written(ctx, [
          file("1", "a.txt", "one"),
          file("2", "b.zip", "zip", mime_type: "application/zip"),
          file("3", "c.txt", ""),
          file("4", "d.png", "x", mime_type: "text/plain"),
          file("5", "e.txt", "more than ten")
        ])

      stub_files(%{"1" => "one"})
      assert :ok = perform(rewrite)
      assert requested() == ["1"]

      assert reasons(rewrite) == %{
               "b.zip" => "type_not_stored",
               "c.txt" => "empty",
               "d.png" => "type_mismatch",
               "e.txt" => "too_large"
             }

      assert %{"key" => "STRA-51", "filename" => "b.zip", "url" => url} =
               hd(bundle(rewrite)["files_not_copied"])

      assert url == "#{@site}/rest/api/3/attachment/content/2"
    end

    test "contents that are not the type are refused after the download", ctx do
      rewrite = written(ctx, [file("1", "a.png", "not a png", mime_type: "image/png")])
      stub_files(%{"1" => "not a png"})

      assert :ok = perform(rewrite)
      assert reasons(rewrite) == %{"a.png" => "type_mismatch"}
      assert files(rewrite) == []
    end

    test "a file Jira refuses is left out and the others are copied", ctx do
      rewrite = written(ctx, [file("1", "a.txt", "one"), file("2", "b.txt", "two")])
      stub_files(%{"1" => 404, "2" => "two"})

      assert :ok = perform(rewrite)
      assert reasons(rewrite) == %{"a.txt" => "failed"}
      assert [%{external_id: "2"}] = files(rewrite)
    end

    test "a full quota stops at the first file that does not fit", ctx do
      put_limits(organization_quota_bytes: 4)

      rewrite =
        written(ctx, [
          file("1", "a.txt", "one"),
          file("2", "b.txt", "two"),
          file("3", "c.txt", "3")
        ])

      stub_files(%{"1" => "one", "2" => "two"})
      assert :ok = perform(rewrite)

      assert requested() == ["1", "2"]
      assert reasons(rewrite) == %{"b.txt" => "quota", "c.txt" => "quota"}
    end

    test "a refused credential stops the requests", ctx do
      rewrite = written(ctx, [file("1", "a.txt", "one"), file("2", "b.txt", "two")])
      stub_files(%{"1" => 401})

      assert :ok = perform(rewrite)
      assert requested() == ["1"]
      assert reasons(rewrite) == %{"a.txt" => "failed", "b.txt" => "failed"}
    end

    test "the files of a held-out issue are never asked for", ctx do
      token = "ghp_" <> String.duplicate("a1B2", 9)

      rewrite =
        written(ctx, [file("1", "a.txt", "one")], body: "token #{token}")

      # Nothing to copy, so Import froze it at once.
      refute_enqueued(worker: RewriteFileWorker)
      assert Repo.reload!(rewrite).status == :pending

      assert %{"held_out" => ["STRA-51"], "files" => [], "files_not_copied" => []} =
               bundle(rewrite)
    end
  end

  # Freeze enqueues no copy for such a run; a job may still reach one.
  describe "a run set to leave its files in Jira" do
    setup ctx do
      rewrite = written(ctx, [file("1", "a.txt", "one"), file("2", "b.zip", "two", size: 0)])
      ctx.run |> Ecto.Changeset.change(options: %{"files" => "link_only"}) |> Repo.update!()
      %{rewrite: rewrite}
    end

    test "asks for no file and freezes each as a link", %{rewrite: rewrite} do
      stub_files(%{"1" => "one"})

      assert :ok = perform(rewrite)
      assert requested() == []
      assert files(rewrite) == []
      assert reasons(rewrite) == %{"a.txt" => "link_only", "b.zip" => "empty"}
    end

    test "gives the same reason when the job gave up", %{rewrite: rewrite} do
      assert :ok = FileCopy.give_up(rewrite.run_id, rewrite.id)
      assert reasons(rewrite) == %{"a.txt" => "link_only", "b.zip" => "empty"}
    end
  end

  describe "trying again" do
    test "a 429 snoozes for the time Jira asked, and past 20 snoozes freezes", ctx do
      rewrite = written(ctx, [file("1", "a.txt", "one")])

      limited = fn conn ->
        conn
        |> Plug.Conn.put_resp_header("retry-after", "42")
        |> Plug.Conn.send_resp(429, "")
      end

      stub_files(%{"1" => limited})
      assert {:snooze, 42} = perform(rewrite, meta: %{"snoozed" => 19})
      assert Repo.reload!(rewrite).status == :preparing

      assert :ok = perform(rewrite, meta: %{"snoozed" => 20})
      assert reasons(rewrite) == %{"a.txt" => "failed"}
    end

    test "an attempt out of time gives its place up, and freezes when it may not wait", ctx do
      rewrite = written(ctx, [file("1", "a.txt", "one")])
      stub_files(%{"1" => "one"})
      run = &FileCopy.run(rewrite.run_id, rewrite.id, last?: false, may_snooze?: &1, pass_ms: 0)

      assert {{:snooze, 1}, :snoozed, %{copied: 0}} = run.(true)
      assert Repo.reload!(rewrite).status == :preparing

      assert {:ok, :frozen, %{failed: 1}} = run.(false)
      assert reasons(rewrite) == %{"a.txt" => "failed"}
      assert requested() == []
    end

    test "the last attempt freezes with what could not be fetched as a link", ctx do
      rewrite = written(ctx, [file("1", "a.txt", "one"), file("2", "b.txt", "two")])
      stub_files(%{"1" => 503, "2" => "two"})

      assert {:error, :files_unavailable} = perform(rewrite, attempt: 9)
      assert :ok = perform(rewrite, attempt: 10)
      assert Repo.reload!(rewrite).status == :pending
      assert reasons(rewrite) == %{"a.txt" => "failed"}
      assert Enum.map(bundle(rewrite)["files"], & &1["filename"]) == ["b.txt"]
    end

    test "three failures in a row end the attempt", ctx do
      files = for n <- 1..5, do: file("#{n}", "f#{n}.txt", "x")
      rewrite = written(ctx, files)
      stub_files(Map.new(1..5, &{"#{&1}", :down}))

      assert {:error, :files_unavailable} = perform(rewrite, attempt: 1)
      assert requested() == ["1", "2", "3"]
    end

    test "files that keep failing do not stop the later ones from being copied", ctx do
      rewrite = written(ctx, for(n <- 1..5, do: file("#{n}", "f#{n}.txt", "x")))
      stub_files(%{"1" => 503, "2" => 503, "3" => 503, "4" => "x", "5" => "x"})

      assert {:error, :files_unavailable} = perform(rewrite, attempt: 1)
      assert requested() == ["1", "2", "3"]

      # Each attempt starts one file further on, and ends with the ones passed.
      assert {:error, :files_unavailable} = perform(rewrite, attempt: 2)
      assert requested() == ["2", "3", "4", "5", "1"]

      assert :ok = perform(rewrite, attempt: 10)
      assert Enum.map(bundle(rewrite)["files"], & &1["filename"]) == ["f4.txt", "f5.txt"]
      assert rewrite |> reasons() |> Map.values() == ["failed", "failed", "failed"]
    end

    test "a file that raises does not stop the later ones from being copied", ctx do
      rewrite = written(ctx, [file("1", "a.txt", "one"), file("2", "b.txt", "two")])
      stub_files(%{"1" => fn _conn -> raise "boom" end, "2" => "two"})

      assert_raise RuntimeError, fn -> perform(rewrite, attempt: 1) end
      assert files(rewrite) == []
      assert_raise RuntimeError, fn -> perform(rewrite, attempt: 2) end
      assert [%{external_id: "2"}] = files(rewrite)
    end

    test "a body shorter than Jira reported is asked for again, and never stored", ctx do
      rewrite = written(ctx, [file("1", "a.txt", "all of it")])
      stub_files(%{"1" => "all of"})

      assert {:error, :files_unavailable} = perform(rewrite, attempt: 1)
      assert Repo.reload!(rewrite).status == :preparing

      assert :ok = perform(rewrite, attempt: 10)
      assert files(rewrite) == []
      assert reasons(rewrite) == %{"a.txt" => "failed"}
    end

    test "storage that is down is tried again", ctx do
      rewrite = written(ctx, [file("1", "a.txt", "one")])
      stub_files(%{"1" => "one"})
      Process.put(:on_put, fn _key, _source, _opts -> {:error, :unavailable} end)

      assert {:error, :files_unavailable} = perform(rewrite, attempt: 1)
      assert files(rewrite) == []
      assert Repo.reload!(rewrite).status == :preparing
    end

    test "a crash on the last attempt still freezes the bundle", ctx do
      rewrite = written(ctx, [file("1", "a.txt", "one")])
      stub_files(%{"1" => fn _conn -> raise "boom" end})

      assert_raise RuntimeError, fn -> perform(rewrite, attempt: 1) end
      assert Repo.reload!(rewrite).status == :preparing

      assert_raise RuntimeError, fn -> perform(rewrite, attempt: 10) end
      assert Repo.reload!(rewrite).status == :pending
      assert reasons(rewrite) == %{"a.txt" => "failed"}
    end
  end

  describe "two jobs for one rewrite" do
    # Runs `fun` once, when the next file has been put in storage and its row
    # is not written yet: what another job does meanwhile.
    defp meanwhile(fun) do
      Process.put(:on_put, fn key, source, opts ->
        Process.delete(:on_put)
        result = Local.put(key, source, opts)
        fun.()
        result
      end)
    end

    test "a file stored after the other froze the bundle is not held", ctx do
      rewrite = written(ctx, [file("1", "a.txt", "one"), file("2", "b.txt", "two")])
      stub_files(%{"1" => "one", "2" => "two"})
      meanwhile(fn -> assert :ok = FileCopy.give_up(rewrite.run_id, rewrite.id) end)
      attach_telemetry(@span)

      assert :ok = perform(rewrite)

      # What the rewrite holds is what its bundle lists: nothing.
      assert requested() == ["1"]
      assert files(rewrite) == []
      assert %{"files" => []} = bundle(rewrite)
      assert reasons(rewrite) == %{"a.txt" => "failed", "b.txt" => "failed"}
      assert_received {:telemetry_event, @span, %{copied: 0}, %{outcome: :skipped}}
    end

    test "the other storing the same file near the quota does not refuse the next one", ctx do
      put_limits(organization_quota_bytes: 4)
      rewrite = written(ctx, [file("1", "a.txt", "one"), file("2", "b.txt", "2")])
      stub_files(%{"1" => "one", "2" => "2"})
      meanwhile(fn -> rewrite_file_fixture(rewrite, %{external_id: "1", byte_size: 3}) end)

      assert :ok = perform(rewrite)

      assert rewrite |> files() |> Enum.map(& &1.external_id) == ["1", "2"]
      assert bundle(rewrite)["files_not_copied"] == []
    end
  end

  describe "rights and state" do
    test "a rewrite removed before the freeze is skipped, and no page is told", ctx do
      rewrite = written(ctx, [file("1", "a.txt", "one")])
      Phoenix.PubSub.subscribe(Kanban.PubSub, "import_run:#{ctx.run.id}")
      attach_telemetry(@span)

      removed = fn conn ->
        Repo.delete!(rewrite)
        Plug.Conn.send_resp(conn, 404, "")
      end

      stub_files(%{"1" => removed})
      assert :ok = perform(rewrite)

      assert_received {:telemetry_event, @span, _counts, %{outcome: :skipped}}
      refute_received {:import_rewrite_updated, _rewrite}
    end

    test "an importer who lost the role: no request, and the bundle is frozen with links", ctx do
      rewrite = written(ctx, [file("1", "a.txt", "one")])
      demote(ctx.member)
      stub_files(%{})

      assert :ok = perform(rewrite)
      assert requested() == []
      assert reasons(rewrite) == %{"a.txt" => "failed"}
    end

    test "a deleted token: the same", ctx do
      rewrite = written(ctx, [file("1", "a.txt", "one")])

      from(c in Connection, where: c.id == ^ctx.connection.id)
      |> Repo.update_all(set: [api_token: nil])

      stub_files(%{})

      assert :ok = perform(rewrite)
      assert requested() == []
      assert reasons(rewrite) == %{"a.txt" => "failed"}
    end

    test "rights are checked before every file", ctx do
      rewrite = written(ctx, [file("1", "a.txt", "one"), file("2", "b.txt", "two")])

      demoting = fn conn ->
        demote(ctx.member)
        Plug.Conn.send_resp(conn, 200, "one")
      end

      stub_files(%{"1" => demoting, "2" => "two"})
      assert :ok = perform(rewrite)
      assert requested() == ["1"]
      assert reasons(rewrite) == %{"b.txt" => "failed"}
    end

    test "nothing happens for a run that was undone, or a rewrite of another run", ctx do
      rewrite = written(ctx, [file("1", "a.txt", "one")])
      stub_files(%{})
      other = run_fixture(ctx.workspace, %{status: :imported})
      assert :ok = perform(%{rewrite | run_id: other.id})

      ctx.run |> Ecto.Changeset.change(status: :undone) |> Repo.update!()
      assert :ok = perform(rewrite)

      assert requested() == []
      assert Repo.reload!(rewrite).status == :preparing
    end

    test "a rewrite whose staging is gone stays preparing and is logged by id", ctx do
      rewrite = written(ctx, [file("1", "a.txt", "one")])
      Repo.delete_all(Kanban.Imports.StagedItem)

      log = capture_log(fn -> assert :ok = perform(rewrite) end)
      assert log =~ "rewrite #{rewrite.id} left preparing: group_missing"
      assert Repo.reload!(rewrite).status == :preparing
    end
  end

  describe "the job" do
    test "carries the ids only, and one waits per rewrite", ctx do
      rewrite = written(ctx, [file("1", "a.txt", "one")])
      assert {:ok, %Oban.Job{conflict?: true}} = RewriteFileWorker.enqueue(rewrite)

      assert [%{args: args}] = all_enqueued(worker: RewriteFileWorker)
      assert args == %{"run_id" => ctx.run.id, "rewrite_id" => rewrite.id}
    end

    test "arguments of another shape do nothing" do
      assert :ok = perform_job(RewriteFileWorker, %{run_id: "1"})
    end

    test "gives up its place well inside Lifeline's hour" do
      assert RewriteFileWorker.timeout(%Oban.Job{}) < to_timeout(hour: 1)
    end

    test "each attempt is one span of counts and ids", ctx do
      rewrite =
        written(ctx, [
          file("1", "a.txt", "one"),
          file("2", "b.txt", "two"),
          file("3", "c.zip", "zip", mime_type: "application/zip")
        ])

      attach_telemetry(@span)
      stub_files(%{"1" => "one", "2" => 404})
      assert :ok = perform(rewrite)

      assert_received {:telemetry_event, @span, measurements, metadata}
      assert %{copied: 1, bytes: 3, linked: 1, failed: 1, restricted: 0} = measurements

      assert Map.take(metadata, [:source, :run_id, :rewrite_id, :board_id, :outcome]) == %{
               source: :jira_cloud,
               run_id: ctx.run.id,
               rewrite_id: rewrite.id,
               board_id: rewrite.board_id,
               outcome: :frozen
             }

      refute inspect({measurements, metadata}) =~ "a.txt"
      refute inspect({measurements, metadata}) =~ "STRA"
    end
  end

  describe "FileCopy.requeue_stranded/1" do
    test "enqueues a rewrite left preparing for an hour, once, while its staging lasts", ctx do
      rewrite = written(ctx, [file("1", "a.txt", "one")])
      now = DateTime.utc_now(:second)
      later = DateTime.add(now, 2, :hour)

      # Its job still waits.
      assert FileCopy.requeue_stranded(later) == 0

      Repo.delete_all(Oban.Job)
      assert FileCopy.requeue_stranded(now) == 0
      assert FileCopy.requeue_stranded(later) == 1
      assert_enqueued(worker: RewriteFileWorker, args: %{rewrite_id: rewrite.id})

      Repo.delete_all(Oban.Job)
      Repo.delete_all(Kanban.Imports.StagedItem)
      assert FileCopy.requeue_stranded(later) == 0
    end

    test "enqueues one with an older bundle to return to, its staging gone", ctx do
      rewrite = written(ctx, [])
      {:ok, _} = Queries.transition_rewrite(rewrite, :preparing)
      Repo.delete_all(Kanban.Imports.StagedItem)
      later = DateTime.utc_now(:second) |> DateTime.add(2, :hour)

      assert FileCopy.requeue_stranded(later) == 1
      capture_log(fn -> assert :ok = perform(rewrite) end)
      assert Repo.reload!(rewrite).status == :pending
    end
  end
end
