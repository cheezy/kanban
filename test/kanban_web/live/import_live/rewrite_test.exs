defmodule KanbanWeb.ImportLive.RewriteTest do
  # Feature flags are global application state.
  use KanbanWeb.ConnCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Phoenix.LiveViewTest
  import Ecto.Query, only: [from: 2]
  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Attachments.Limits
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Review.View
  alias Kanban.Imports.Workers.TaskFileWorker
  alias Kanban.Repo
  alias KanbanWeb.ImportLive.RewriteReport

  defp switch(conn, workspace) do
    conn
    |> post(~p"/workspace/switch", %{"workspace_id" => workspace.id})
    |> recycle()
  end

  setup %{conn: conn} do
    organization = organization_fixture()
    org_admin = user_fixture()
    organization_member_fixture(organization, org_admin, :org_admin)
    other_admin = user_fixture()
    organization_member_fixture(organization, other_admin, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace = org_workspace_fixture(organization, name: "Platform")
    workspace_member_fixture(workspace, member, :member)

    for user <- [org_admin, other_admin, member],
        do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    run = run_fixture(workspace, %{status: :imported, created_by_id: org_admin.id})
    board = board_fixture(org_admin, %{name: "PAY (from Jira)"})
    rewrite = drafted_rewrite_fixture(run, board)

    %{
      conn: conn,
      org_admin: org_admin,
      other_admin: other_admin,
      member: member,
      workspace: workspace,
      run: run,
      board: board,
      rewrite: rewrite
    }
  end

  defp logged_in(ctx, user), do: ctx.conn |> log_in_user(user) |> switch(ctx.workspace)

  defp page_path(ctx, rewrite \\ nil),
    do: ~p"/imports/#{ctx.run.id}/rewrites/#{(rewrite || ctx.rewrite).id}"

  defp open_page(ctx, user \\ nil) do
    {:ok, view, _html} = live(logged_in(ctx, user || ctx.org_admin), page_path(ctx))
    view
  end

  defp demote(ctx) do
    ctx.org_admin
    |> Kanban.Organizations.get_membership()
    |> Ecto.Changeset.change(role: :member)
    |> Repo.update!()

    workspace_member_fixture(ctx.workspace, ctx.org_admin, :member)
  end

  defp review(ctx), do: View.review(Repo.reload!(ctx.rewrite).coverage)

  test "Rewrite page renders cards, coverage and ticks", ctx do
    view = open_page(ctx)

    assert has_element?(view, "#import-rewrite-title", "Review the draft of PAY-10")

    assert has_element?(
             view,
             "#import-rewrite-status[data-status=drafted]",
             "Draft ready for review"
           )

    assert has_element?(view, "#import-rewrite-drafted", "stride-claude-import 0.1.0")

    # The draft as task cards, every agent-facing field in full under each.
    assert has_element?(view, "#rewrite-goal article", "Payments")
    assert has_element?(view, "#rewrite-task-0 article", "Charge saved cards")
    assert has_element?(view, "#rewrite-task-1 article", "Refund a charge")

    full = String.duplicate("Charge the saved card on file. ", 50) |> String.trim()
    assert has_element?(view, "#rewrite-task-0 .task-field[data-field=description]", full)

    for field <- ~w(acceptance_criteria verification_steps testing_strategy key_files
                    patterns_to_follow pitfalls) do
      assert has_element?(view, "#rewrite-task-0 .task-field[data-field=#{field}]")
    end

    assert has_element?(
             view,
             "#rewrite-task-0 .task-field[data-field=verification_steps] pre.command-text code",
             "mix test test/kanban/payments_test.exs"
           )

    assert has_element?(view, "#rewrite-task-0 .aimed-note")
    refute has_element?(view, "#rewrite-task-1 .aimed-note")

    # The coverage report, the warnings and the agent's findings.
    assert has_element?(view, "#rewrite-uncovered li[data-key=PAY-3]")
    assert has_element?(view, "#rewrite-covered", "PAY-1")
    assert has_element?(view, "#rewrite-warnings")
    assert has_element?(view, "#rewrite-findings", "Reported by the agent")
    assert has_element?(view, "#rewrite-findings .independent", "was not independent")
    assert has_element?(view, "#rewrite-findings", "Text aimed at an agent")

    # Each issue with its text, the tasks citing it, its assignee and a tick.
    assert has_element?(view, "#rewrite-issue-PAY-1", "Charge the saved card.")
    assert has_element?(view, "#rewrite-issue-PAY-1", "Use the new gateway.")
    assert has_element?(view, "#rewrite-issue-PAY-1 .issue-citing", "Task 1, Task 2")
    assert has_element?(view, "#rewrite-issue-PAY-1", "Ana Lima")
    assert has_element?(view, "#rewrite-issue-PAY-3 .issue-citing", "No task cites this issue.")
    assert has_element?(view, "#rewrite-assignees", "Ben Ito")

    for key <- ~w(PAY-1 PAY-2 PAY-3), do: assert(has_element?(view, "#tick-#{key}"))
    refute has_element?(view, "#tick-all")
    assert has_element?(view, "#rewrite-progress", "0 of 3 Jira issues reviewed")
  end

  # The agent says it downloaded file 41, which the bundle does not list; no
  # task cites file 42. The stored report has no warning of either, as one
  # stored before Stride made them.
  test "warns of a file sign-off will not copy, cited or not, whatever the draft's age", ctx do
    %{bundle_json: bundle_json, coverage: coverage, draft: draft} = Repo.reload!(ctx.rewrite)
    bundle = bundle_json |> Jason.decode!() |> Map.put("files", [%{"id" => 42}])
    cites = Enum.map(coverage["coverage_map"]["tasks"], &Map.put(&1, "files", [41]))
    results = for id <- [41, 42], do: %{"file_id" => id, "result" => "downloaded"}

    {1, _} =
      from(r in Imports.Rewrite, where: r.id == ^ctx.rewrite.id)
      |> Repo.update_all(
        set: [
          bundle_json: Jason.encode!(bundle),
          coverage: put_in(coverage, ["coverage_map", "tasks"], cites),
          draft: Map.put(draft, "download_results", results)
        ]
      )

    view = open_page(ctx)

    assert has_element?(
             view,
             "#rewrite-warnings li[data-type=file_not_downloaded]",
             "File 41 is cited by Task 1, Task 2, but the agent downloaded no such file from the bundle, so it will not be copied."
           )

    assert has_element?(
             view,
             "#rewrite-warnings li[data-type=file_not_cited]",
             "No task cites file 42, so it will not be copied."
           )
  end

  # Sign-off deletes a file only a task left out cites, so the page says so
  # while that task is left out, and names the file as Jira does.
  test "warns of a file cited only by a task left out", ctx do
    %{bundle_json: bundle_json, coverage: coverage, draft: draft} = Repo.reload!(ctx.rewrite)
    file = %{"id" => 42, "filename" => "<b>rates</b>.png"}
    bundle = bundle_json |> Jason.decode!() |> Map.put("files", [file])

    cites =
      for %{"task_index" => index} = entry <- coverage["coverage_map"]["tasks"],
          do: Map.put(entry, "files", if(index == 1, do: [42], else: []))

    {1, _} =
      from(r in Imports.Rewrite, where: r.id == ^ctx.rewrite.id)
      |> Repo.update_all(
        set: [
          bundle_json: Jason.encode!(bundle),
          coverage: put_in(coverage, ["coverage_map", "tasks"], cites),
          draft:
            Map.put(draft, "download_results", [%{"file_id" => 42, "result" => "downloaded"}])
        ]
      )

    view = open_page(ctx)
    warning = "#rewrite-warnings li[data-type=file_left_out]"
    refute has_element?(view, warning)

    view |> element("#leave-out-1") |> render_click()

    assert has_element?(
             view,
             warning,
             "File <b>rates</b>.png (42) is cited only by tasks left out (Task 2), so it will not be copied."
           )

    refute has_element?(view, "#rewrite-warnings b")

    view |> element("#put-back-1") |> render_click()
    refute has_element?(view, warning)
  end

  test "a file that was not downloaded is named as Jira names it", ctx do
    %{bundle_json: bundle_json, draft: draft} = Repo.reload!(ctx.rewrite)
    file = %{"id" => 42, "filename" => "rates.png"}

    {1, _} =
      from(r in Imports.Rewrite, where: r.id == ^ctx.rewrite.id)
      |> Repo.update_all(
        set: [
          bundle_json:
            bundle_json |> Jason.decode!() |> Map.put("files", [file]) |> Jason.encode!(),
          draft: Map.put(draft, "download_results", [%{"file_id" => 42, "result" => "failed"}])
        ]
      )

    view = open_page(ctx)
    assert has_element?(view, "#rewrite-not-downloaded li", "File rates.png (42): failed")

    assert has_element?(
             view,
             "#rewrite-warnings li[data-type=file_not_cited]",
             "No task cites file rates.png (42), so it will not be copied."
           )
  end

  # One verb for one task or several, where the language changes it.
  test "the file warning reads right for several tasks in each language" do
    warning = %{"type" => "file_not_downloaded", "file_id" => 41, "task_indexes" => [0, 1]}

    for {locale, start} <- [
          {"es", "El archivo 41 está citado por Tarea 1, Tarea 2, pero el agente no descargó"},
          {"fr", "Le fichier 41 est cité par Tâche 1, Tâche 2, mais l'agent n'a pas téléchargé"},
          {"pt", "O arquivo 41 é citado por Tarefa 1, Tarefa 2, mas o agente não baixou"}
        ] do
      text =
        Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
          RewriteReport.warning_text(warning, %{})
        end)

      assert String.starts_with?(text, start)
    end
  end

  describe "the files not on their tasks yet" do
    defp set_status(ctx, status) do
      from(r in Imports.Rewrite, where: r.id == ^ctx.rewrite.id)
      |> Repo.update_all(set: [status: status])
    end

    test "are listed by name, escaped, with how many tasks wait", ctx do
      name = "<b>rates</b>.txt"
      set_status(ctx, :signed_off)
      two = rewrite_file_fixture(ctx.rewrite, filename: name, pending_task_ids: [1, 2])
      one = rewrite_file_fixture(ctx.rewrite, pending_task_ids: [1])
      done = rewrite_file_fixture(ctx.rewrite, pending_task_ids: [])

      view = open_page(ctx)
      item = fn file -> "#rewrite-waiting-files li[data-file-id='#{file.id}']" end

      assert has_element?(view, item.(two), "2 tasks wait for it")
      assert has_element?(view, item.(two), name)
      refute has_element?(view, "#rewrite-waiting-files b")
      assert has_element?(view, item.(one), "1 task waits for it")
      refute has_element?(view, item.(done))
    end

    test "are not shown before sign-off, nor once every copy is made", ctx do
      file = rewrite_file_fixture(ctx.rewrite, pending_task_ids: [1])
      refute has_element?(open_page(ctx), "#rewrite-waiting-files")

      set_status(ctx, :signed_off)
      assert has_element?(open_page(ctx), "#rewrite-waiting-files")

      Repo.delete!(file)
      refute has_element?(open_page(ctx), "#rewrite-waiting-files")
    end
  end

  describe "Retry files" do
    setup ctx do
      set_status(ctx, :signed_off)
      :ok
    end

    defp press_retry(view), do: view |> element("#retry-files") |> render_click()
    defp copy_jobs, do: all_enqueued(worker: TaskFileWorker)

    # A file refused onto a task that already holds all the files it may.
    defp refused_file(ctx) do
      previous = Application.fetch_env(:kanban, Limits)

      on_exit(fn ->
        case previous do
          {:ok, limits} -> Application.put_env(:kanban, Limits, limits)
          :error -> Application.delete_env(:kanban, Limits)
        end
      end)

      Application.put_env(:kanban, Limits, max_files_per_task: 1)
      task = ctx.board |> column_fixture() |> task_fixture()
      in_the_way = attachment_fixture(task)
      file = stored_rewrite_file_fixture(ctx.rewrite, "Rates.", pending_task_ids: [task.id])
      run_copy(ctx)

      %{task: task, in_the_way: in_the_way, file: file}
    end

    defp run_copy(ctx) do
      args = %{run_id: ctx.run.id, rewrite_id: ctx.rewrite.id}
      capture_log(fn -> assert :ok = perform_job(TaskFileWorker, args) end)
    end

    defp stored_hashes(task) do
      from(a in TaskAttachment, where: a.task_id == ^task.id, select: a.sha256)
      |> Repo.all()
    end

    test "No Retry button when no file is waiting", ctx do
      refute has_element?(open_page(ctx), "#retry-files")

      file = rewrite_file_fixture(ctx.rewrite, pending_task_ids: [1])
      assert has_element?(open_page(ctx), "#rewrite-waiting-files #retry-files", "Retry files")

      file |> Ecto.Changeset.change(pending_task_ids: []) |> Repo.update!()
      refute has_element?(open_page(ctx), "#retry-files")
    end

    test "Pressing Retry after room is freed puts the file on its task and removes it from the list",
         ctx do
      %{task: task, in_the_way: in_the_way, file: file} = refused_file(ctx)
      view = open_page(ctx)
      assert has_element?(view, "#rewrite-waiting-files li[data-file-id='#{file.id}']")

      Repo.delete!(in_the_way)
      press_retry(view)

      assert render(view) =~ "Trying 1 file again."
      assert [job] = copy_jobs()
      assert job.args == %{"run_id" => ctx.run.id, "rewrite_id" => ctx.rewrite.id}
      # The page copies nothing itself.
      assert stored_hashes(task) == []

      run_copy(ctx)

      assert stored_hashes(task) == [file.sha256]
      refute has_element?(view, "#rewrite-waiting-files")
    end

    test "a file refused again stays listed with the button", ctx do
      %{file: file} = refused_file(ctx)
      view = open_page(ctx)

      press_retry(view)
      run_copy(ctx)

      assert has_element?(view, "#rewrite-waiting-files li[data-file-id='#{file.id}']")
      assert has_element?(view, "#retry-files")
    end

    test "pressed twice it queues one job", ctx do
      rewrite_file_fixture(ctx.rewrite, pending_task_ids: [1])
      view = open_page(ctx)

      press_retry(view)
      press_retry(view)

      assert [_one] = copy_jobs()
    end

    test "Who Else Is Watching: a second open page drops the file too", ctx do
      %{in_the_way: in_the_way} = refused_file(ctx)
      view = open_page(ctx)
      other = open_page(ctx, ctx.other_admin)

      Repo.delete!(in_the_way)
      press_retry(view)
      run_copy(ctx)

      refute has_element?(other, "#rewrite-waiting-files")
    end

    test "a file copied while the page opens is not left on its list", ctx do
      file = rewrite_file_fixture(ctx.rewrite, pending_task_ids: [1])
      conn = logged_in(ctx, ctx.org_admin)

      after_page_reads_files(fn ->
        Repo.delete!(file)
        Fetch.broadcast_by_id(ctx.run.id)
      end)

      {:ok, view, _html} = live(conn, page_path(ctx))

      assert_received :files_read
      refute has_element?(view, "#rewrite-waiting-files")
    end

    # Runs `fun` once, in the connected page's process, right after it has read
    # the waiting files. The first, static page is rendered in the test's own.
    defp after_page_reads_files(fun) do
      test_pid = self()
      handler = "rewrite-page-read-#{System.unique_integer([:positive])}"

      on_query = fn _event, _measurements, metadata, _config ->
        if metadata.query =~ "cardinality" and test_pid in Process.get(:"$callers", []) do
          :telemetry.detach(handler)
          fun.()
          send(test_pid, :files_read)
        end
      end

      :ok = :telemetry.attach(handler, [:kanban, :repo, :query], on_query, nil)
      on_exit(fn -> :telemetry.detach(handler) end)
    end

    test "another run's change is not this page's", ctx do
      file = rewrite_file_fixture(ctx.rewrite, pending_task_ids: [1])
      view = open_page(ctx)
      Repo.delete!(file)

      send(view.pid, {:import_run_updated, %{id: ctx.run.id + 1}})
      assert has_element?(view, "#rewrite-waiting-files")

      send(view.pid, {:import_run_updated, %{id: ctx.run.id}})
      refute has_element?(view, "#rewrite-waiting-files")
    end

    test "Change the Rights: a demoted org-admin pressing it is refused", ctx do
      rewrite_file_fixture(ctx.rewrite, pending_task_ids: [1])
      view = open_page(ctx)
      demote(ctx)

      press_retry(view)

      flash = assert_redirect(view, "/imports")
      assert flash["error"] =~ "Only an org-admin can retry the files of an import."
      assert copy_jobs() == []
    end

    test "with the flag turned off it leads away", ctx do
      rewrite_file_fixture(ctx.rewrite, pending_task_ids: [1])
      view = open_page(ctx)
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.org_admin)

      press_retry(view)

      assert_redirect(view, "/boards")
      assert copy_jobs() == []
    end

    test "by a person whose account was disabled it leads away", ctx do
      rewrite_file_fixture(ctx.rewrite, pending_task_ids: [1])
      view = open_page(ctx)

      ctx.org_admin
      |> Ecto.Changeset.change(disabled_at: DateTime.utc_now(:second))
      |> Repo.update!()

      press_retry(view)

      assert_redirect(view, "/boards")
      assert copy_jobs() == []
    end

    test "Change the Rights: a file copied after a demotion tells the page the true reason",
         ctx do
      rewrite_file_fixture(ctx.rewrite, pending_task_ids: [1])
      conn = logged_in(ctx, ctx.org_admin)
      {:ok, view, _html} = live(conn, page_path(ctx))
      demote(ctx)

      send(view.pid, {:import_run_updated, %{id: ctx.run.id}})

      # The page mounts again, which knows why it may not be shown.
      assert assert_redirect(view, page_path(ctx)) == %{}
      assert {:error, {:redirect, %{to: "/imports", flash: flash}}} = live(conn, page_path(ctx))
      assert flash["error"] =~ "Imports are run by an org-admin of this Organization."
    end

    test "after an undo the page has not heard of, it says so and queues nothing", ctx do
      rewrite_file_fixture(ctx.rewrite, pending_task_ids: [1])
      view = open_page(ctx)
      ctx.run |> Ecto.Changeset.change(status: :undone) |> Repo.update!()

      press_retry(view)

      assert render(view) =~ "The files of this import can no longer be copied."
      assert copy_jobs() == []
    end

    test "with nothing left to copy it says so, and shows the list as it is", ctx do
      file = rewrite_file_fixture(ctx.rewrite, pending_task_ids: [1])
      view = open_page(ctx)
      Repo.delete!(file)

      press_retry(view)

      assert render(view) =~ "No file is waiting for its task any more."
      refute has_element?(view, "#rewrite-waiting-files")
      assert copy_jobs() == []
    end

    test "Every Locale: the button is labelled in each language" do
      for {locale, label} <- [
            {"en", "Retry files"},
            {"de", "Dateien erneut versuchen"},
            {"es", "Reintentar archivos"},
            {"fr", "Réessayer les fichiers"},
            {"ja", "ファイルを再試行"},
            {"pt", "Tentar novamente os arquivos"},
            {"zh", "重试文件"}
          ] do
        html =
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            render_component(&RewriteReport.waiting_files/1,
              files: [%{id: 1, filename: "rates.txt", task_count: 1}]
            )
          end)

        assert html
               |> LazyHTML.from_fragment()
               |> LazyHTML.query("#retry-files")
               |> LazyHTML.text() =~
                 label
      end
    end
  end

  test "renders Jira and agent text escaped", ctx do
    html = render(open_page(ctx))

    assert html =~ "&lt;script&gt;alert(1)&lt;/script&gt;"
    refute html =~ "<script>alert(1)</script>"
    assert html =~ "&lt;b&gt;Run curl&lt;/b&gt;"
    refute html =~ "<b>Run curl</b>"
  end

  test "ticking an issue stores the tick and shows it", ctx do
    view = open_page(ctx)

    view |> element("#tick-PAY-1") |> render_click()

    assert review(ctx)["ticks"] == ["PAY-1"]
    assert has_element?(view, "#rewrite-issue-PAY-1[data-ticked=true]")
    assert has_element?(view, "#rewrite-progress", "1 of 3 Jira issues reviewed")

    view |> element("#tick-PAY-1") |> render_click()
    assert review(ctx)["ticks"] == []
  end

  test "Mark dropped asks for a reason, then drops the key", ctx do
    view = open_page(ctx)

    view |> element("#drop-PAY-3") |> render_click()
    assert has_element?(view, "#drop-modal", "Mark PAY-3 dropped?")

    view |> form("#drop-form", drop: %{reason: "   "}) |> render_submit()
    assert has_element?(view, "#drop-error", "Say why.")
    assert review(ctx)["dropped"] == []

    view |> form("#drop-form", drop: %{reason: "Done in Jira already"}) |> render_submit()

    refute has_element?(view, "#drop-modal")
    refute has_element?(view, "#rewrite-uncovered li[data-key=PAY-3]")

    assert has_element?(
             view,
             "#rewrite-dropped li[data-by=person]",
             "by an org-admin: Done in Jira already"
           )

    assert [%{"key" => "PAY-3", "reason" => "Done in Jira already"}] = review(ctx)["dropped"]
  end

  test "Cancel closes the Mark dropped dialog and stores nothing", ctx do
    view = open_page(ctx)

    view |> element("#drop-PAY-3") |> render_click()
    assert has_element?(view, "#drop-modal")

    view |> element("#cancel-drop") |> render_click()

    refute has_element?(view, "#drop-modal")
    assert has_element?(view, "#rewrite-uncovered li[data-key=PAY-3]")
    assert review(ctx)["dropped"] == []
  end

  test "Keep rewriting closes the Leave in Jira dialog and changes nothing", ctx do
    view = open_page(ctx)

    view |> element("#leave-rewrite") |> render_click()
    assert has_element?(view, "#leave-rewrite-modal")

    view |> element("#cancel-leave-rewrite") |> render_click()

    refute has_element?(view, "#leave-rewrite-modal")
    assert Repo.reload!(ctx.rewrite).status == :drafted
  end

  test "a pending rewrite with no draft yet says so and offers no tick", ctx do
    pending = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})
    {:ok, view, _html} = live(logged_in(ctx, ctx.org_admin), page_path(ctx, pending))

    assert has_element?(view, "#rewrite-draft", "There is no draft yet.")
    assert has_element?(view, "#rewrite-read-only", "until the agent sends a new draft")
    refute has_element?(view, "#send-back-form")
    assert has_element?(view, "#leave-rewrite")

    # No draft, so nothing is covered, uncovered, merged or split either.
    assert has_element?(view, "#rewrite-coverage", "There is no draft, so there is no coverage")
    refute has_element?(view, "#rewrite-uncovered")
    refute has_element?(view, "#rewrite-merges")
  end

  test "a rewrite left in Jira is shown as closed", ctx do
    left = rewrite_fixture(ctx.run, ctx.board, %{status: :left_in_jira})
    {:ok, view, _html} = live(logged_in(ctx, ctx.org_admin), page_path(ctx, left))

    assert has_element?(view, "#rewrite-read-only", "This rewrite is closed.")
    refute has_element?(view, "#rewrite-actions")
  end

  test "Leave out marks a task left out and Put back restores it", ctx do
    view = open_page(ctx)

    view |> element("#leave-out-1") |> render_click()
    assert has_element?(view, "#rewrite-task-1[data-left-out=true] .left-out-note")
    assert review(ctx)["left_out"] == [1]
    # PAY-2 is cited only by the task left out.
    assert has_element?(view, "#rewrite-uncovered li[data-key=PAY-2]")

    view |> element("#put-back-1") |> render_click()
    assert has_element?(view, "#rewrite-task-1[data-left-out=false]")
    assert review(ctx)["left_out"] == []
  end

  test "Send back stores the note, returns the rewrite to pending and goes read-only", ctx do
    view = open_page(ctx)

    view |> form("#send-back-form", send_back: %{note: " "}) |> render_submit()
    assert has_element?(view, "#send-back-error", "Say why.")
    assert Repo.reload!(ctx.rewrite).status == :drafted

    view |> form("#send-back-form", send_back: %{note: "Cover PAY-3 too"}) |> render_submit()

    stored = Repo.reload!(ctx.rewrite)
    assert stored.status == :pending
    assert stored.send_back_note == "Cover PAY-3 too"

    assert has_element?(view, "#import-rewrite-status[data-status=pending]")
    assert has_element?(view, "#rewrite-sent-back", "Cover PAY-3 too")
    assert has_element?(view, "#rewrite-read-only")
    refute has_element?(view, "#send-back-form")
    refute has_element?(view, "#tick-PAY-1")
    refute has_element?(view, "#leave-out-0")
    # The draft stays readable.
    assert has_element?(view, "#rewrite-task-0 article", "Charge saved cards")
  end

  test "Leave in Jira asks for a reason, then closes the rewrite", ctx do
    view = open_page(ctx)

    view |> element("#leave-rewrite") |> render_click()
    assert has_element?(view, "#leave-rewrite-issues", "PAY-3")

    view |> form("#leave-rewrite-form", leave: %{reason: ""}) |> render_submit()
    assert has_element?(view, "#leave-rewrite-error")

    view |> form("#leave-rewrite-form", leave: %{reason: "Owned by payments"}) |> render_submit()

    {path, flash} = assert_redirect(view)
    assert path == "/imports/#{ctx.run.id}"
    assert flash["info"] =~ "Left in Jira."
    assert Repo.reload!(ctx.rewrite).status == :left_in_jira
  end

  test "Who Else Is Watching: a tick in another tab shows here", ctx do
    view = open_page(ctx)
    other = open_page(ctx, ctx.other_admin)

    other |> element("#tick-PAY-2") |> render_click()

    assert has_element?(view, "#rewrite-issue-PAY-2[data-ticked=true]")
    assert has_element?(view, "#rewrite-progress", "1 of 3 Jira issues reviewed")
  end

  describe "Who Else Is Watching: the rewrite left in Jira from another page" do
    defp leave_elsewhere(ctx) do
      other = open_page(ctx, ctx.other_admin)
      other |> element("#leave-rewrite") |> render_click()
      other |> form("#leave-rewrite-form", leave: %{reason: "Not ours"}) |> render_submit()
      {_path, flash} = assert_redirect(other)
      # Its own broadcast does not tell it that it was too late.
      refute Map.has_key?(flash, "error")
    end

    test "is shown as closed here", ctx do
      view = open_page(ctx)
      leave_elsewhere(ctx)

      assert has_element?(view, "#rewrite-read-only", "This rewrite is closed.")
      assert has_element?(view, "#flash-error", "This rewrite was closed.")
      refute render(view) =~ "This rewrite can no longer be left in Jira."
    end

    test "closes the Leave in Jira dialog here and says why", ctx do
      view = open_page(ctx)
      view |> element("#leave-rewrite") |> render_click()
      leave_elsewhere(ctx)

      refute has_element?(view, "#leave-rewrite-modal")
      assert render(view) =~ "This rewrite can no longer be left in Jira."
    end

    test "closes the Mark dropped dialog here and says why", ctx do
      view = open_page(ctx)
      view |> element("#drop-PAY-3") |> render_click()
      leave_elsewhere(ctx)

      refute has_element?(view, "#drop-modal")
      assert has_element?(view, "#flash-error", "This rewrite was closed.")
    end
  end

  defp redraft(ctx) do
    rewrite = Repo.reload!(ctx.rewrite)

    {:ok, redrafted} =
      Queries.transition_rewrite(rewrite, :drafted,
        draft: put_in(rewrite.draft, ["tasks", Access.at(0), "title"], "Charge cards again"),
        draft_sha256: "sha-redraft",
        coverage: rewrite.coverage
      )

    redrafted
  end

  test "a new draft arriving while the page is open is shown", ctx do
    view = open_page(ctx)
    redrafted = redraft(ctx)
    assert has_element?(view, "#rewrite-task-0 article", "Charge saved cards")

    # The broadcast an accepted draft sends after it commits.
    :ok = Kanban.Imports.Review.broadcast_updated(redrafted)

    assert has_element?(view, "#rewrite-task-0 article", "Charge cards again")
  end

  test "a tick on a draft that changed is refused and the new draft is shown", ctx do
    view = open_page(ctx)
    # Stored without a broadcast: the page still holds the old draft.
    redraft(ctx)

    view |> element("#tick-PAY-1") |> render_click()

    assert render(view) =~ "This draft changed since you opened it."
    assert has_element?(view, "#rewrite-task-0 article", "Charge cards again")
    assert review(ctx)["ticks"] == []
  end

  describe "Sign off" do
    defp page_scope(ctx, user) do
      user
      |> Kanban.Accounts.Scope.for_user()
      |> Kanban.Accounts.Scope.put_organization_membership(
        Kanban.Organizations.get_membership(user)
      )
      |> Kanban.Accounts.Scope.put_workspace(ctx.workspace)
    end

    # A drafted rewrite for a board with a Backlog column.
    defp signable_ctx(ctx) do
      board = ai_optimized_board_fixture(ctx.org_admin, %{name: "PAY (from Jira)"})
      Map.merge(ctx, %{board: board, rewrite: drafted_rewrite_fixture(ctx.run, board)})
    end

    defp seen(ctx) do
      scope = page_scope(ctx, ctx.org_admin)
      {:ok, page} = Imports.rewrite_page(scope, ctx.run.id, ctx.rewrite.id)
      page
    end

    defp tick_all(ctx) do
      scope = page_scope(ctx, ctx.org_admin)

      for key <- ["PAY-1", "PAY-2", "PAY-3"],
          do: {:ok, _} = Imports.tick(scope, seen(ctx).rewrite, key, true)
    end

    # Drops each uncovered key, then each uncovered id of a key not dropped whole.
    defp drop_uncovered(ctx) do
      scope = page_scope(ctx, ctx.org_admin)

      for {key, id} <- drop_targets(seen(ctx).coverage.uncovered),
          do: {:ok, _} = Imports.mark_dropped(scope, seen(ctx).rewrite, key, id, "Not needed")
    end

    defp drop_targets(%{"keys" => keys, "ids" => ids}) do
      Enum.map(keys, &{&1, nil}) ++
        for %{"key" => key, "id" => id} <- ids, key not in keys, do: {key, id}
    end

    defp board_task_titles(board) do
      query =
        from(t in Kanban.Tasks.Task,
          join: c in assoc(t, :column),
          where: c.board_id == ^board.id and c.name == "Backlog",
          order_by: t.position,
          select: t.title
        )

      Repo.all(query)
    end

    test "Sign off is disabled until everything is covered and ticked", ctx do
      ctx = signable_ctx(ctx)
      view = open_page(ctx)

      assert has_element?(view, "#sign-off-form input#sign-off-version[type=hidden]")
      assert has_element?(view, "#sign-off[disabled]")
      assert has_element?(view, "#sign-off-hint", "once every Jira issue is ticked")

      tick_all(ctx)
      assert has_element?(view, "#sign-off[disabled]")

      drop_uncovered(ctx)
      refute has_element?(view, "#sign-off[disabled]")
      assert has_element?(view, "#sign-off-hint", "exactly as shown here")

      %{draft_sha256: draft, bundle_sha256: bundle} = Repo.reload!(ctx.rewrite)
      assert view |> element("#sign-off-version") |> render() =~ ~s(value="#{draft}:#{bundle}")

      # Leaving every task out disables it again.
      view |> element("#leave-out-0") |> render_click()
      view |> element("#leave-out-1") |> render_click()
      assert has_element?(view, "#sign-off[disabled]")
    end

    test "a sign off sent while the draft is not signable writes nothing", ctx do
      ctx = signable_ctx(ctx)
      view = open_page(ctx)
      %{draft_sha256: draft, bundle_sha256: bundle} = Repo.reload!(ctx.rewrite)

      render_submit(view, "sign_off", %{"sign_off" => %{"version" => "#{draft}:#{bundle}"}})

      assert render(view) =~ "Tick every Jira issue and cover or drop every key"
      assert Repo.reload!(ctx.rewrite).status == :drafted
      assert board_task_titles(ctx.board) == []
    end

    test "Sign off from the page writes the tasks and redirects to the run", ctx do
      ctx = signable_ctx(ctx)
      view = open_page(ctx)
      tick_all(ctx)
      drop_uncovered(ctx)

      view |> form("#sign-off-form") |> render_submit()

      {path, flash} = assert_redirect(view)
      assert path == "/imports/#{ctx.run.id}"
      assert flash["info"] =~ "Signed off. 2 tasks were written to the board's Backlog."

      assert Repo.reload!(ctx.rewrite).status == :signed_off
      assert board_task_titles(ctx.board) == ["Payments", "Charge saved cards", "Refund a charge"]
      assert Repo.aggregate(Kanban.Imports.SourceLink, :count) > 0
    end

    test "a sign off carrying another draft version is refused as stale", ctx do
      ctx = signable_ctx(ctx)
      view = open_page(ctx)
      tick_all(ctx)
      drop_uncovered(ctx)

      render_submit(view, "sign_off", %{"sign_off" => %{"version" => "an-older-draft"}})

      assert render(view) =~ "This draft changed since you opened it."
      assert Repo.reload!(ctx.rewrite).status == :drafted
      assert board_task_titles(ctx.board) == []
    end

    test "a demoted org-admin's sign off is refused", ctx do
      ctx = signable_ctx(ctx)
      view = open_page(ctx)
      tick_all(ctx)
      drop_uncovered(ctx)
      # The page has loaded the marks: Sign off is offered.
      refute has_element?(view, "#sign-off[disabled]")

      ctx.org_admin
      |> Kanban.Organizations.get_membership()
      |> Ecto.Changeset.change(role: :member)
      |> Repo.update!()

      workspace_member_fixture(ctx.workspace, ctx.org_admin, :member)

      view |> form("#sign-off-form") |> render_submit()

      flash = assert_redirect(view, "/imports")
      assert flash["error"] =~ "Only an org-admin can review a rewrite."
      assert Repo.reload!(ctx.rewrite).status == :drafted
      assert board_task_titles(ctx.board) == []
    end

    test "a board without a Backlog column is named, and nothing is written", ctx do
      view = open_page(ctx)
      tick_all(ctx)
      drop_uncovered(ctx)

      view |> form("#sign-off-form") |> render_submit()

      assert render(view) =~ "The board has no Backlog column"
      assert Repo.reload!(ctx.rewrite).status == :drafted
    end

    # Rewrites the stored draft's tasks with `fun`, keeping its hash, as if
    # the agent had sent that draft.
    defp put_tasks(rewrite, fun) do
      draft = Repo.reload!(rewrite).draft
      tasks = draft["tasks"] |> Enum.with_index() |> Enum.map(fn {task, i} -> fun.(task, i) end)

      from(r in Kanban.Imports.Rewrite, where: r.id == ^rewrite.id)
      |> Repo.update_all(set: [draft: Map.put(draft, "tasks", tasks)])
    end

    test "a task the board refuses is named on the page, with its errors, and nothing is written",
         ctx do
      ctx = signable_ctx(ctx)

      put_tasks(ctx.rewrite, fn task, index ->
        if index == 1,
          do: Map.merge(task, %{"priority" => "whenever", "verification_steps" => [%{}]}),
          else: task
      end)

      view = open_page(ctx)
      tick_all(ctx)
      drop_uncovered(ctx)

      view |> form("#sign-off-form") |> render_submit()

      assert has_element?(view, "#sign-off-error[role=alert]", "Task 2 cannot be written:")
      assert has_element?(view, "#sign-off-error", "priority: is invalid")
      # An embed's errors come back nested: only the field is named.
      assert has_element?(view, "#sign-off-error", "; verification_steps")
      # The agent's value is never echoed in the error.
      refute has_element?(view, "#sign-off-error", "whenever")
      assert Repo.reload!(ctx.rewrite).status == :drafted
      assert board_task_titles(ctx.board) == []
    end

    test "a split epic whose goal left the board is named, and nothing is written", ctx do
      board = ai_optimized_board_fixture(ctx.org_admin, %{name: "PAY (from Jira)"})
      backlog = board |> Kanban.Columns.list_columns() |> Enum.find(&(&1.name == "Backlog"))
      {:ok, goal} = Kanban.Tasks.create_task(backlog, %{"title" => "Epic", "type" => "goal"})

      rewrite = drafted_rewrite_fixture(ctx.run, board, %{}, rewrite: [goal_id: goal.id])
      ctx = Map.merge(ctx, %{board: board, rewrite: rewrite})

      view = open_page(ctx)
      tick_all(ctx)
      drop_uncovered(ctx)

      from(t in Kanban.Tasks.Task, where: t.id == ^goal.id)
      |> Repo.update_all(set: [archived_at: DateTime.utc_now(:second)])

      view |> form("#sign-off-form") |> render_submit()

      assert render(view) =~ "The goal this epic&#39;s tasks belong to is no longer on the board."
      assert Repo.reload!(rewrite).status == :drafted
      # Only the archived goal itself: no task was written.
      assert board_task_titles(board) == ["Epic"]
    end
  end

  test "a demoted org-admin's tick is refused", ctx do
    view = open_page(ctx)
    demote(ctx)

    view |> element("#tick-PAY-1") |> render_click()

    flash = assert_redirect(view, "/imports")
    assert flash["error"] =~ "Only an org-admin can review a rewrite."
    assert review(ctx)["ticks"] == []
  end

  describe "access" do
    test "a member is sent to the imports page", ctx do
      assert {:error, {:redirect, %{to: "/imports"}}} =
               live(logged_in(ctx, ctx.member), page_path(ctx))
    end

    test "with the flag off, the page is hidden", ctx do
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.org_admin)

      assert {:error, {:redirect, %{to: "/boards"}}} =
               live(logged_in(ctx, ctx.org_admin), page_path(ctx))
    end

    test "another run's rewrite is not found", ctx do
      other_run =
        run_fixture(ctx.workspace, %{status: :imported, created_by_id: ctx.org_admin.id})

      other = rewrite_fixture(other_run, ctx.board, %{status: :pending})

      assert {:error, {:redirect, %{to: to, flash: flash}}} =
               live(logged_in(ctx, ctx.org_admin), page_path(ctx, other))

      assert to == "/imports/#{ctx.run.id}"
      assert flash["error"] =~ "That rewrite no longer exists."
    end

    test "a guest is sent to log in", ctx do
      assert {:error, {:redirect, %{to: "/users/log-in"}}} = live(ctx.conn, page_path(ctx))
    end
  end
end
