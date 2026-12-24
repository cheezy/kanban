defmodule Kanban.Imports.Workers.AttachmentWorkerTest do
  @moduledoc """
  The copy of an imported board's Jira files onto its tasks, from the job
  through the stored bytes to the import attachment link or the recorded
  reason (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 14.3).
  """
  # Not async: tests swap the application-wide storage adapter, attachment
  # limits and plan enforcement, and feature flags are global.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.AttachmentHookStorage, only: [use_hook_storage: 0]
  import Kanban.AttachmentsFixtures, only: [attachment_fixture: 2, tiny_png: 0]
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Attachments.Limits
  alias Kanban.Attachments.Storage.Local
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Boards.Board
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.AttachmentLink
  alias Kanban.Imports.Attachments.NotCopied
  alias Kanban.Imports.Attachments.Stranded
  alias Kanban.Imports.Connection
  alias Kanban.Imports.HiddenFiles
  alias Kanban.Imports.Sources.JiraCloud.Client
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Workers.AttachmentWorker
  alias Kanban.Imports.Writer
  alias Kanban.Tasks.Task
  alias Kanban.Workspaces

  @site "https://example-site.atlassian.net"
  @span [:kanban, :import, :attachments, :stop]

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

  # Oldest first by id: each is uploaded a minute after the one before.
  defp file(id, name, bytes, overrides \\ []) do
    Map.merge(
      %{
        external_id: id,
        filename: name,
        url: "https://attacker.example/#{id}",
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

  # A written board with one started story per entry of `files_by_key`, which
  # has those files. Returns the board's id.
  defp written(ctx, files_by_key, overrides \\ [])

  defp written(ctx, [%{} | _] = files, overrides),
    do: written(ctx, [{"STRA-51", files}], overrides)

  defp written(ctx, files_by_key, overrides) do
    doing = [status: jira_status(:in_progress)]

    items =
      for {key, files} <- files_by_key,
          do: jira_item(key, doing ++ [attachments: files] ++ overrides)

    stage_full_items(ctx.run, items)
    {:ok, %{board: board} = summary} = Writer.write_board(ctx.run, "STRA", ctx.admin)
    :ok = Imports.Attachments.after_write(ctx.run, "STRA", {:ok, summary})
    board.id
  end

  # Answers each attachment id from `answers`: a binary is the file, an
  # integer a status, a function gets the conn, and :down is a dropped
  # connection. Every request is sent to the test.
  defp stub_files(answers) do
    test_pid = self()

    Req.Test.stub(Client, fn conn ->
      id = List.last(conn.path_info)
      conn = Plug.Conn.fetch_query_params(conn)
      send(test_pid, {:requested, id, conn})
      answers |> Map.fetch!(id) |> answer(conn)
    end)
  end

  defp answer(bytes, conn) when is_binary(bytes), do: Plug.Conn.send_resp(conn, 200, bytes)
  defp answer(status, conn) when is_integer(status), do: Plug.Conn.send_resp(conn, status, "no")
  defp answer(:down, conn), do: Req.Test.transport_error(conn, :econnrefused)
  defp answer(fun, conn), do: fun.(conn)

  defp requested(ids \\ []) do
    receive do
      {:requested, id, _conn} -> requested([id | ids])
    after
      0 -> Enum.reverse(ids)
    end
  end

  defp perform(ctx, board_id, opts \\ []),
    do: perform_job(AttachmentWorker, %{run_id: ctx.run.id, board_id: board_id}, opts)

  defp link(ctx, key \\ "STRA-51"), do: Repo.get_by!(TaskLink, run_id: ctx.run.id, key: key)

  defp files(ctx, key \\ "STRA-51") do
    task_id = link(ctx, key).task_id
    from(a in TaskAttachment, where: a.task_id == ^task_id, order_by: a.id) |> Repo.all()
  end

  defp names(ctx, key \\ "STRA-51"), do: ctx |> files(key) |> Enum.map(& &1.filename)

  defp reasons(ctx, key \\ "STRA-51"),
    do: ctx |> link(key) |> NotCopied.list() |> Map.new(&{&1.filename, &1.reason})

  defp attachment_links, do: from(l in AttachmentLink, order_by: l.id) |> Repo.all()

  # What the daily job enqueues again `hours` after the board is written.
  defp requeued(hours), do: DateTime.utc_now() |> DateTime.add(hours, :hour) |> Stranded.requeue()

  defp demote(member), do: member |> Ecto.Changeset.change(role: :member) |> Repo.update!()

  defp redirect(conn) do
    conn
    |> Plug.Conn.put_resp_header("location", "https://api.media.atlassian.com/file/1")
    |> Plug.Conn.send_resp(303, "")
  end

  # Runs `fun` once, when the next file has been put in storage and its row
  # is not written yet: what another session does meanwhile.
  defp meanwhile(fun) do
    Process.put(:on_put, fn key, source, opts ->
      Process.delete(:on_put)
      result = Local.put(key, source, opts)
      fun.()
      result
    end)
  end

  # -- the matrix ----------------------------------------------------------------

  describe "copying" do
    test "Allowed file copied", ctx do
      png = tiny_png()

      board_id =
        written(ctx, [
          file("10019", "shot.png", png,
            mime_type: "image/png",
            created_at: ~U[2025-03-04 05:06:07.891Z],
            author: %{account_id: "a", name: "Admin", email: String.upcase(ctx.admin.email)}
          )
        ])

      assert_enqueued(
        worker: AttachmentWorker,
        args: %{run_id: ctx.run.id, board_id: board_id}
      )

      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{board_id}")
      stub_files(%{"10019" => png})

      assert :ok = perform(ctx, board_id)

      # Over the pinned connection, to the connection's own site, never the
      # address in the file's data.
      assert_received {:requested, "10019", %{host: "93.184.216.34"} = conn}
      assert Plug.Conn.get_req_header(conn, "host") == ["example-site.atlassian.net"]
      assert conn.request_path == "/rest/api/3/attachment/content/10019"
      assert conn.query_params == %{"redirect" => "false"}

      assert [stored] = files(ctx)
      assert stored.filename == "shot.png"
      assert stored.content_type == "image/png"
      assert stored.uploaded_by_id == ctx.admin.id
      assert stored.inserted_at == ~N[2025-03-04 05:06:07]
      assert stored.comment_id == nil
      assert {:ok, chunks} = Local.stream(stored.storage_key)
      assert Enum.join(chunks) == png

      # The link row.
      task_id = link(ctx).task_id
      run_id = ctx.run.id

      assert [
               %AttachmentLink{
                 task_id: ^task_id,
                 board_id: ^board_id,
                 run_id: ^run_id,
                 comment_id: nil,
                 source_site: @site,
                 external_id: "10019",
                 deleted_in_stride_at: nil
               } = row
             ] = attachment_links()

      assert row.task_attachment_id == stored.id
      assert reasons(ctx) == %{}

      assert_received {Kanban.Columns, :columns_changed, ^board_id}
      refute_received {Kanban.Attachments, :attachment_changed, _ids}
    end

    test "Plan without attachments leaves links", ctx do
      zip = file("2", "b.zip", "zip", mime_type: "application/zip")
      board_id = written(ctx, [file("1", "a.txt", "one"), zip])
      personal = Workspaces.get_personal_workspace(ctx.admin)

      {1, _} =
        from(b in Board, where: b.id == ^board_id)
        |> Repo.update_all(set: [workspace_id: personal.id])

      enforce_plans()
      stub_files(%{})
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{board_id}")

      assert :ok = perform(ctx, board_id)

      assert requested() == []
      assert files(ctx) == []
      assert reasons(ctx) == %{"a.txt" => "plan", "b.zip" => "type_not_stored"}
      refute_received {Kanban.Columns, :columns_changed, _board_id}
    end

    test "Disguised file refused", ctx do
      board_id =
        written(ctx, [
          file("1", "evil.png", "MZ not an image", mime_type: "image/png"),
          file("2", "b.txt", "two")
        ])

      stub_files(%{"1" => "MZ not an image", "2" => "two"})

      assert :ok = perform(ctx, board_id)

      assert names(ctx) == ["b.txt"]
      assert reasons(ctx) == %{"evil.png" => "type_mismatch"}
      assert [%{external_id: "2"}] = attachment_links()
    end

    test "Per-task limit reached", ctx do
      put_limits(max_files_per_task: 2)
      later = for id <- ["3", "4", "2", "1"], do: file(id, "f#{id}.txt", "x")
      board_id = written(ctx, [{"STRA-51", later}, {"STRA-52", [file("5", "f5.txt", "x")]}])

      stub_files(Map.new(1..5, &{to_string(&1), "x"}))
      assert :ok = perform(ctx, board_id)

      # The oldest are copied, and the rest are not even asked for. Another
      # task has room of its own.
      assert names(ctx) == ["f1.txt", "f2.txt"]
      assert reasons(ctx) == %{"f3.txt" => "too_many_files", "f4.txt" => "too_many_files"}
      assert names(ctx, "STRA-52") == ["f5.txt"]
      assert Enum.sort(requested()) == ["1", "2", "5"]
    end

    test "Retry copies once", ctx do
      board_id = written(ctx, [file("1", "a.txt", "one"), file("2", "b.txt", "two")])
      stub_files(%{"1" => "one", "2" => 503})

      assert {:error, :files_unavailable} = perform(ctx, board_id, attempt: 1)
      assert names(ctx) == ["a.txt"]
      # A file that may still come is not listed yet.
      assert reasons(ctx) == %{}
      assert requested() == ["1", "2"]

      stub_files(%{"1" => "one", "2" => "two"})
      assert :ok = perform(ctx, board_id, attempt: 2)
      assert requested() == ["2"]
      assert names(ctx) == ["a.txt", "b.txt"]

      assert :ok = perform(ctx, board_id, attempt: 3)
      assert requested() == []
      assert length(attachment_links()) == 2
    end

    test "Redirect is an error", ctx do
      board_id = written(ctx, [file("1", "a.txt", "one"), file("2", "b.txt", "two")])
      stub_files(%{"1" => &redirect/1, "2" => "two"})

      assert :ok = perform(ctx, board_id)

      # One request for it, and none after.
      assert requested() == ["1", "2"]
      assert names(ctx) == ["b.txt"]
      assert reasons(ctx) == %{"a.txt" => "failed"}
    end

    test "a site that resolves to a private address is sent nothing", ctx do
      ctx.connection
      |> Ecto.Changeset.change(site_url: "https://internal-site.atlassian.net")
      |> Repo.update!()

      board_id = written(ctx, [file("1", "a.txt", "one")])
      stub_files(%{})

      assert :ok = perform(ctx, board_id, attempt: 10)
      assert requested() == []
      assert files(ctx) == []
      assert reasons(ctx) == %{"a.txt" => "failed"}
    end
  end

  describe "the rules" do
    test "A body larger than Jira reported is refused", ctx do
      board_id = written(ctx, [file("1", "a.txt", "one"), file("2", "b.txt", "two")])
      stub_files(%{"1" => "one and much more", "2" => "two"})

      assert :ok = perform(ctx, board_id)

      assert names(ctx) == ["b.txt"]
      assert reasons(ctx) == %{"a.txt" => "too_large"}
    end

    test "a refused type, name or size sends no request and leaves its reason", ctx do
      board_id =
        written(ctx, [
          file("1", "a.zip", "x", mime_type: "application/zip"),
          file("2", "..", "x"),
          file("3", "c.txt", ""),
          file("4", "d.txt", "x", size: Limits.max_file_bytes() + 1),
          file("5", "e.png", "x")
        ])

      stub_files(%{})
      assert :ok = perform(ctx, board_id)

      assert requested() == []

      assert reasons(ctx) == %{
               "a.zip" => "type_not_stored",
               nil => "bad_name",
               "c.txt" => "empty",
               "d.txt" => "too_large",
               "e.png" => "type_mismatch"
             }
    end

    test "a full quota stops the copying on every task", ctx do
      put_limits(organization_quota_bytes: 4)

      board_id =
        written(ctx, [
          {"STRA-51", [file("1", "a.txt", "one"), file("2", "b.txt", "two")]},
          {"STRA-52", [file("3", "c.txt", "3")]}
        ])

      stub_files(%{"1" => "one", "2" => "two", "3" => "3"})
      assert :ok = perform(ctx, board_id)

      assert requested() == ["1", "2"]
      assert names(ctx) == ["a.txt"]
      assert reasons(ctx) == %{"b.txt" => "quota"}
      assert reasons(ctx, "STRA-52") == %{"c.txt" => "quota"}
    end

    test "a restricted file is neither copied nor listed, only counted", ctx do
      attach_telemetry(@span)

      board_id =
        written(ctx, [
          file("7", "secret-salaries.txt", "hidden", restricted?: true),
          file("8", "open.txt", "open")
        ])

      stub_files(%{"8" => "open"})
      assert :ok = perform(ctx, board_id)

      assert requested() == ["8"]
      assert names(ctx) == ["open.txt"]
      refute inspect(link(ctx).unmapped) =~ "secret-salaries"
      assert_received {:telemetry_event, @span, %{restricted: 1, copied: 1}, %{outcome: :settled}}
    end

    test "a file a restricted comment on another issue links to is left out", ctx do
      stage_full_items(ctx.run, [jira_item("STRA-90", hidden_file_ids: ["7"])])
      board_id = written(ctx, [file("7", "secret.txt", "hidden"), file("8", "open.txt", "open")])
      stub_files(%{"8" => "open"})

      assert :ok = perform(ctx, board_id)
      assert requested() == ["8"]
      assert reasons(ctx) == %{}
    end

    test "so is one it names, embeds or links to with its issue's others", ctx do
      hidden_issue = "STRA-52"

      marks = [
        HiddenFiles.mark(:name, "secret.txt"),
        HiddenFiles.mark(:number, "70008"),
        HiddenFiles.mark(:issue, jira_item(hidden_issue).external_id)
      ]

      stage_full_items(ctx.run, [jira_item("STRA-90", hidden_file_marks: marks)])

      board_id =
        written(ctx, [
          {"STRA-51",
           [
             file("70007", "Secret.txt", "hidden"),
             file("70008", "b.txt", "hidden"),
             file("70009", "open.txt", "open")
           ]},
          {hidden_issue, [file("70010", "c.txt", "hidden")]}
        ])

      stub_files(%{"70009" => "open"})
      assert :ok = perform(ctx, board_id)
      assert requested() == ["70009"]
      assert reasons(ctx) == %{}
    end

    test "an uploader outside the workspace is left off the file", ctx do
      author = %{account_id: "x", name: "X", email: "stranger@example.com"}
      board_id = written(ctx, [file("1", "a.txt", "one", author: author, created_at: nil)])
      stub_files(%{"1" => "one"})

      assert :ok = perform(ctx, board_id)
      assert [%{uploaded_by_id: nil, inserted_at: %NaiveDateTime{}}] = files(ctx)
    end
  end

  describe "waiting and trying again" do
    test "a 429 snoozes for the time Jira asked, and past 200 snoozes is retried", ctx do
      board_id = written(ctx, [file("1", "a.txt", "one"), file("2", "b.txt", "two")])

      limited = fn conn ->
        conn |> Plug.Conn.put_resp_header("retry-after", "7") |> Plug.Conn.send_resp(429, "")
      end

      stub_files(%{"1" => "one", "2" => limited})
      attach_telemetry(@span)

      assert {:snooze, 7} = perform(ctx, board_id)
      assert names(ctx) == ["a.txt"]
      assert_received {:telemetry_event, @span, %{copied: 1}, %{outcome: :snoozed}}

      assert {:snooze, 7} = perform(ctx, board_id, meta: %{"snoozed" => 199})

      assert {:error, :files_unavailable} = perform(ctx, board_id, meta: %{"snoozed" => 200})
      assert reasons(ctx) == %{}
    end

    test "an attempt out of time gives its place up", ctx do
      board_id = written(ctx, [file("1", "a.txt", "one")])
      stub_files(%{})

      assert {{:snooze, 1}, :snoozed, %{copied: 0}} =
               Imports.Attachments.run(ctx.run.id, board_id, may_snooze?: true, pass_ms: 0)

      assert requested() == []
    end

    test "the last attempt records what could not be fetched as failed", ctx do
      board_id = written(ctx, [file("1", "a.txt", "one"), file("2", "b.txt", "two")])
      stub_files(%{"1" => :down, "2" => "two"})

      assert :ok = perform(ctx, board_id, attempt: 10)
      assert names(ctx) == ["b.txt"]
      assert reasons(ctx) == %{"a.txt" => "failed"}

      # Settled: a later job asks for nothing.
      assert requested() == ["1", "2"]
      assert :ok = perform(ctx, board_id)
      assert requested() == []
    end

    test "three failures in a row end the attempt, and the next starts one task on", ctx do
      tasks = for n <- 1..5, do: {"STRA-5#{n}", [file("#{n}", "f#{n}.txt", "x")]}
      board_id = written(ctx, tasks)
      stub_files(%{"1" => 503, "2" => 503, "3" => 503, "4" => "x", "5" => "x"})

      assert {:error, :files_unavailable} = perform(ctx, board_id, attempt: 1)
      assert requested() == ["1", "2", "3"]

      assert {:error, :files_unavailable} = perform(ctx, board_id, attempt: 2)
      assert requested() == ["2", "3", "4", "5", "1"]

      assert :ok = perform(ctx, board_id, attempt: 10)
      assert reasons(ctx, "STRA-51") == %{"f1.txt" => "failed"}
      assert names(ctx, "STRA-54") == ["f4.txt"]
    end

    test "a long row of failing tasks does not keep the later ones from being tried", ctx do
      tasks = for n <- 1..17, do: {"STRA-#{100 + n}", [file("#{n}", "f#{n}.txt", "x")]}
      board_id = written(ctx, tasks)
      stub_files(Map.new(1..17, &{"#{&1}", if(&1 <= 12, do: 503, else: "x")}))

      for attempt <- 1..9,
          do: assert({:error, :files_unavailable} = perform(ctx, board_id, attempt: attempt))

      assert :ok = perform(ctx, board_id, attempt: 10)

      for n <- 13..17, do: assert(names(ctx, "STRA-#{100 + n}") == ["f#{n}.txt"])

      for n <- 1..12,
          do: assert(reasons(ctx, "STRA-#{100 + n}") == %{"f#{n}.txt" => "failed"})
    end

    test "a full quota leaves an older file that failed its next attempt", ctx do
      put_limits(organization_quota_bytes: 10)
      big = String.duplicate("b", 20)

      board_id =
        written(ctx, [
          {"STRA-51", [file("1", "old.txt", "old"), file("2", "big.txt", big)]},
          {"STRA-52", [file("3", "new.txt", "n")]}
        ])

      stub_files(%{"1" => 503, "2" => big})
      assert {:error, :files_unavailable} = perform(ctx, board_id, attempt: 1)
      assert requested() == ["1", "2"]
      assert reasons(ctx) == %{"big.txt" => "quota"}
      assert reasons(ctx, "STRA-52") == %{"new.txt" => "quota"}

      stub_files(%{"1" => "old"})
      assert :ok = perform(ctx, board_id, attempt: 2)
      assert names(ctx) == ["old.txt"]
      assert reasons(ctx) == %{"big.txt" => "quota"}
    end

    test "a full quota does not settle the older tasks an attempt started after", ctx do
      put_limits(organization_quota_bytes: 10)
      big = String.duplicate("b", 20)

      board_id =
        written(ctx, [
          {"STRA-51", [file("1", "old.txt", "old")]},
          {"STRA-52", [file("2", "big.txt", big)]},
          {"STRA-53", [file("3", "new.txt", "n")]}
        ])

      stub_files(%{"1" => "old", "2" => big})
      assert :ok = perform(ctx, board_id, attempt: 2)

      assert requested() == ["2", "1"]
      assert names(ctx) == ["old.txt"]
      assert reasons(ctx, "STRA-52") == %{"big.txt" => "quota"}
      assert reasons(ctx, "STRA-53") == %{"new.txt" => "quota"}
    end

    test "a file to be tried again keeps its place on the task", ctx do
      put_limits(max_files_per_task: 1)
      board_id = written(ctx, [file("1", "old.txt", "old"), file("2", "new.txt", "new")])
      stub_files(%{"1" => 503, "2" => "new"})

      assert {:error, :files_unavailable} = perform(ctx, board_id, attempt: 1)
      assert requested() == ["1"]
      assert files(ctx) == []

      stub_files(%{"1" => "old", "2" => "new"})
      assert :ok = perform(ctx, board_id, attempt: 2)
      assert names(ctx) == ["old.txt"]
      assert reasons(ctx) == %{"new.txt" => "too_many_files"}
    end

    test "on the last attempt a file that failed gives its place to a later one", ctx do
      put_limits(max_files_per_task: 1)
      board_id = written(ctx, [file("1", "old.txt", "old"), file("2", "new.txt", "new")])
      stub_files(%{"1" => 503, "2" => "new"})

      assert :ok = perform(ctx, board_id, attempt: 10)
      assert names(ctx) == ["new.txt"]
      assert reasons(ctx) == %{"old.txt" => "failed"}
    end

    test "a body shorter than Jira reported is asked for again, and never stored", ctx do
      board_id = written(ctx, [file("1", "a.txt", "all of it")])
      stub_files(%{"1" => "all of"})

      assert {:error, :files_unavailable} = perform(ctx, board_id)
      assert files(ctx) == []
    end

    test "storage that is down is tried again, and leaves no link", ctx do
      board_id = written(ctx, [file("1", "a.txt", "one")])
      stub_files(%{"1" => "one"})
      Process.put(:on_put, fn _key, _source, _opts -> {:error, :unavailable} end)

      assert {:error, :files_unavailable} = perform(ctx, board_id)
      assert files(ctx) == []
      assert attachment_links() == []
    end

    test "a crash on the last attempt records what is left as failed", ctx do
      board_id = written(ctx, [file("1", "a.txt", "one")])
      stub_files(%{"1" => fn _conn -> raise "boom" end})
      Phoenix.PubSub.subscribe(Kanban.PubSub, "import_run:#{ctx.run.id}")

      assert_raise RuntimeError, fn -> perform(ctx, board_id, attempt: 1) end
      assert reasons(ctx) == %{}
      refute_received {:import_run_updated, _update}

      assert_raise RuntimeError, fn -> perform(ctx, board_id, attempt: 10) end
      assert reasons(ctx) == %{"a.txt" => "failed"}
      # An open run page counts it as failed.
      run_id = ctx.run.id
      assert_received {:import_run_updated, %{id: ^run_id}}
    end
  end

  describe "what others do meanwhile" do
    test "a file removed in Stride is not copied again", ctx do
      board_id = written(ctx, [file("1", "a.txt", "one")])
      stub_files(%{"1" => "one"})
      assert :ok = perform(ctx, board_id)
      assert requested() == ["1"]

      ctx |> files() |> Enum.each(&Repo.delete!/1)
      assert [%{task_attachment_id: nil, deleted_in_stride_at: %DateTime{}}] = attachment_links()

      assert :ok = perform(ctx, board_id)
      assert requested() == []
      assert files(ctx) == []
      assert reasons(ctx) == %{}
    end

    defp stored_by_another_job(ctx, external_id) do
      link = link(ctx)
      attachment = Task |> Repo.get!(link.task_id) |> attachment_fixture(%{})

      %AttachmentLink{
        task_attachment_id: attachment.id,
        task_id: link.task_id,
        board_id: link.board_id
      }
      |> AttachmentLink.changeset(%{source_site: @site, external_id: external_id})
      |> Repo.insert!()
    end

    test "another job storing the same file: one copy, and no reason", ctx do
      put_limits(max_files_per_task: 1)
      board_id = written(ctx, [file("1", "a.txt", "one")])
      stub_files(%{"1" => "one"})
      meanwhile(fn -> stored_by_another_job(ctx, "1") end)

      assert {:ok, :settled, %{copied: 0, failed: 0, linked: 0}} =
               Imports.Attachments.run(ctx.run.id, board_id, [])

      assert length(files(ctx)) == 1
      assert reasons(ctx) == %{}
    end

    test "another job filling the task: only the file it did not store is a link", ctx do
      put_limits(max_files_per_task: 2)

      board_id =
        written(ctx, [
          file("1", "a.txt", "one"),
          file("2", "b.txt", "two"),
          file("3", "c.txt", "3")
        ])

      stub_files(%{"1" => "one"})
      meanwhile(fn -> for id <- ["1", "2"], do: stored_by_another_job(ctx, id) end)

      assert {:ok, :settled, %{copied: 0, failed: 0, linked: 1}} =
               Imports.Attachments.run(ctx.run.id, board_id, [])

      assert requested() == ["1"]
      assert reasons(ctx) == %{"c.txt" => "too_many_files"}
    end

    test "a file another job has just stored is not asked for", ctx do
      board_id = written(ctx, for(id <- ["1", "2", "3"], do: file(id, "f#{id}.txt", "x")))
      # Jira would fail for it, which says nothing about a file the task has.
      stub_files(%{"1" => "x", "2" => 503, "3" => "x"})
      meanwhile(fn -> stored_by_another_job(ctx, "2") end)

      assert {:ok, :settled, %{copied: 2, failed: 0, linked: 0}} =
               Imports.Attachments.run(ctx.run.id, board_id, [])

      assert requested() == ["1", "3"]
      assert reasons(ctx) == %{}
    end

    test "a file that failed here and was stored by another job is not counted", ctx do
      board_id = written(ctx, for(id <- ["1", "2", "3"], do: file(id, "f#{id}.txt", "x")))
      stub_files(%{"1" => 404, "2" => "x", "3" => 404})
      meanwhile(fn -> stored_by_another_job(ctx, "1") end)

      assert {:ok, :settled, %{copied: 1, failed: 1, linked: 0}} =
               Imports.Attachments.run(ctx.run.id, board_id, [])

      assert reasons(ctx) == %{"f3.txt" => "failed"}
    end

    test "a file whose task's import link is gone by then is not counted", ctx do
      board_id = written(ctx, [file("1", "a.txt", "one"), file("2", "b.zip", "zip")])
      stub_files(%{"1" => "one"})
      link = link(ctx)
      meanwhile(fn -> Repo.delete!(link) end)

      assert {:ok, :settled, %{linked: 0, failed: 0}} =
               Imports.Attachments.run(ctx.run.id, board_id, [])
    end

    test "a file another job gave up on is not listed once it is stored", ctx do
      board_id = written(ctx, [file("1", "a.txt", "one"), file("2", "b.txt", "two")])
      stub_files(%{"1" => "one", "2" => fn _conn -> raise "boom" end})
      meanwhile(fn -> Imports.Attachments.give_up(ctx.run.id, board_id) end)

      # The job dies before the end of the task, and nothing comes after it.
      assert_raise RuntimeError, fn -> perform(ctx, board_id, attempt: 1) end

      assert names(ctx) == ["a.txt"]
      assert reasons(ctx) == %{"b.txt" => "failed"}
    end

    test "a task deleted during the copy is passed over", ctx do
      board_id =
        written(ctx, [
          {"STRA-51", [file("1", "a.txt", "one"), file("2", "b.txt", "two")]},
          {"STRA-52", [file("3", "c.txt", "3")]}
        ])

      task_id = link(ctx).task_id

      deleting = fn conn ->
        from(t in Task, where: t.id == ^task_id) |> Repo.delete_all()
        Plug.Conn.send_resp(conn, 200, "one")
      end

      stub_files(%{"1" => deleting, "2" => "two", "3" => "3"})
      perform(ctx, board_id)

      assert requested() == ["1", "3"]
      assert names(ctx, "STRA-52") == ["c.txt"]
    end

    test "an undo during the copy stops it and stores nothing", ctx do
      board_id = written(ctx, [file("1", "a.txt", "one"), file("2", "b.txt", "two")])
      stub_files(%{"1" => "one", "2" => "two"})
      attach_telemetry(@span)

      meanwhile(fn ->
        ctx.run |> Ecto.Changeset.change(status: :undone) |> Repo.update!()
      end)

      assert :ok = perform(ctx, board_id)
      assert requested() == ["1"]
      assert files(ctx) == []
      assert reasons(ctx) == %{}
      assert_received {:telemetry_event, @span, %{copied: 0}, %{outcome: :skipped}}
    end
  end

  describe "rights and state" do
    test "an importer who lost the role: no request, and the files stay links", ctx do
      board_id = written(ctx, [file("1", "a.txt", "one")])
      demote(ctx.member)
      stub_files(%{})

      assert :ok = perform(ctx, board_id)
      assert requested() == []
      assert reasons(ctx) == %{"a.txt" => "failed"}
    end

    test "a deleted token: the same", ctx do
      board_id = written(ctx, [file("1", "a.txt", "one")])

      from(c in Connection, where: c.id == ^ctx.connection.id)
      |> Repo.update_all(set: [api_token: nil])

      stub_files(%{})

      assert :ok = perform(ctx, board_id)
      assert requested() == []
      assert reasons(ctx) == %{"a.txt" => "failed"}
    end

    test "a credential Jira refuses stops the requests", ctx do
      board_id = written(ctx, [file("1", "a.txt", "one"), file("2", "b.txt", "two")])
      stub_files(%{"1" => 401, "2" => "two"})

      assert :ok = perform(ctx, board_id)
      assert requested() == ["1"]
      assert reasons(ctx) == %{"a.txt" => "failed", "b.txt" => "failed"}
    end

    test "rights are checked before every file", ctx do
      board_id = written(ctx, [file("1", "a.txt", "one"), file("2", "b.txt", "two")])

      demoting = fn conn ->
        demote(ctx.member)
        Plug.Conn.send_resp(conn, 200, "one")
      end

      stub_files(%{"1" => demoting, "2" => "two"})
      assert :ok = perform(ctx, board_id)
      assert requested() == ["1"]
      assert names(ctx) == ["a.txt"]
      assert reasons(ctx) == %{"b.txt" => "failed"}
    end

    test "nothing happens for an undone run, another run or purged staging", ctx do
      board_id = written(ctx, [file("1", "a.txt", "one")])
      stub_files(%{})
      other = run_fixture(ctx.workspace, %{status: :imported})
      assert :ok = perform(%{ctx | run: other}, board_id)

      undone = ctx.run |> Ecto.Changeset.change(status: :undone) |> Repo.update!()
      assert :ok = perform(ctx, board_id)
      assert :ok = Imports.Attachments.give_up(ctx.run.id, board_id)

      undone |> Ecto.Changeset.change(status: :imported) |> Repo.update!()
      Repo.delete_all(StagedItem)
      assert :ok = perform(ctx, board_id)

      assert requested() == []
      assert reasons(ctx) == %{}
    end
  end

  describe "the job" do
    test "carries the ids only, and one waits per board", ctx do
      board_id = written(ctx, [file("1", "a.txt", "one")])
      assert {:ok, %{conflict?: true}} = AttachmentWorker.enqueue(ctx.run.id, board_id)
      assert {:ok, %{conflict?: false}} = AttachmentWorker.enqueue(ctx.run.id, board_id + 1)

      assert [_other, %{args: args, queue: "imports", max_attempts: 10}] =
               all_enqueued(worker: AttachmentWorker)

      assert args == %{"run_id" => ctx.run.id, "board_id" => board_id}
    end

    test "is enqueued again by a retry whose board is written", ctx do
      _board_id = written(ctx, [file("1", "a.txt", "one")])
      Repo.delete_all(Oban.Job)

      assert :ok = Imports.Attachments.after_write(ctx.run, "STRA", {:ok, :already_written})
      assert [_job] = all_enqueued(worker: AttachmentWorker)
    end

    test "is not enqueued for a board with no files or no board", ctx do
      _board_id = written(ctx, [{"STRA-51", []}])
      assert :ok = Imports.Attachments.after_write(ctx.run, "OTHER", {:ok, :already_written})
      assert :ok = Imports.Attachments.after_write(ctx.run, "STRA", {:error, :failed})

      assert all_enqueued(worker: AttachmentWorker) == []
    end

    test "a copy killed on its last attempt is enqueued again until its files are settled", ctx do
      restricted = file("3", "secret.txt", "s", restricted?: true)
      others = [file("1", "a.txt", "one"), file("2", "b.zip", "zip"), restricted]
      board_id = written(ctx, [{"STRA-51", others}, {"STRA-52", [file("4", "d.txt", "four")]}])

      # The job still waits.
      assert requeued(2) == 0

      Repo.delete_all(Oban.Job)
      # Its board may still be in its first hour.
      assert requeued(0) == 0
      assert all_enqueued(worker: AttachmentWorker) == []

      # One job for the board, whatever the number of its tasks.
      assert requeued(2) == 1

      assert [%{args: %{"board_id" => ^board_id}}] = all_enqueued(worker: AttachmentWorker)

      stub_files(%{"1" => "one", "4" => 503})
      assert {:error, :files_unavailable} = perform(ctx, board_id, attempt: 1)
      Repo.delete_all(Oban.Job)
      assert requeued(2) == 1

      # Copied, refused and restricted files leave nothing to do.
      stub_files(%{"4" => "four"})
      assert :ok = perform(ctx, board_id)
      Repo.delete_all(Oban.Job)
      assert requeued(2) == 0
    end

    test "the files of a run that failed or was undone are not enqueued again", ctx do
      _board_id = written(ctx, [file("1", "a.txt", "one")])
      Repo.delete_all(Oban.Job)

      for status <- [:undone, :failed, :cancelled] do
        ctx.run |> Ecto.Changeset.change(status: status) |> Repo.update!()
        assert requeued(2) == 0
      end

      ctx.run |> Repo.reload!() |> Ecto.Changeset.change(status: :imported) |> Repo.update!()
      assert requeued(2) == 1
    end

    test "unsettled? looks only at the tasks it is given", ctx do
      board_id =
        written(ctx, [
          {"STRA-51", [file("1", "a.txt", "one")]},
          {"STRA-52", [file("2", "b.txt", "two")]},
          {"STRA-53", [file("3", "c.txt", "three", restricted?: true)]}
        ])

      stub_files(%{"1" => "one", "2" => 503})
      assert {:error, :files_unavailable} = perform(ctx, board_id, attempt: 1)

      unsettled? = &Imports.Attachments.unsettled?(ctx.run, [link(ctx, &1).id])
      refute unsettled?.("STRA-51")
      assert unsettled?.("STRA-52")
      refute unsettled?.("STRA-53")
      refute Imports.Attachments.unsettled?(ctx.run, [-1])
    end

    test "arguments of another shape do nothing" do
      assert :ok = AttachmentWorker.perform(%Oban.Job{args: %{"run_id" => "x"}})
    end

    test "gives up its place well inside Lifeline's hour" do
      assert AttachmentWorker.timeout(%Oban.Job{}) == to_timeout(minute: 30)
    end

    test "each attempt is one span of counts and ids", ctx do
      board_id =
        written(ctx, [
          file("1", "a.txt", "one"),
          file("2", "b.zip", "zip"),
          file("3", "c.txt", "3")
        ])

      stub_files(%{"1" => "one", "3" => 404})
      attach_telemetry(@span)
      run_id = ctx.run.id

      assert :ok = perform(ctx, board_id)

      assert_received {:telemetry_event, @span, measurements, metadata}

      assert %{copied: 1, bytes: 3, linked: 1, failed: 1, restricted: 0, duration: _} =
               measurements

      assert %{source: :jira_cloud, run_id: ^run_id, board_id: ^board_id, outcome: :settled} =
               metadata

      refute inspect(metadata) =~ "a.txt"
      refute_received {:telemetry_event, @span, _measurements, _metadata}
    end
  end
end
