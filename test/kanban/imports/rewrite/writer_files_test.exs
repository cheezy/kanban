defmodule Kanban.Imports.Rewrite.WriterFilesTest do
  @moduledoc """
  A rewrite's source files through sign-off: which tasks they are copied
  onto, when the sources go, and what Undo import leaves. The copy job's own
  failures are in `Kanban.Imports.Workers.TaskFileWorkerTest`.
  """
  # Not async: tests swap the application-wide storage adapter, limits and plan
  # enforcement, and feature flags are global.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.AttachmentHookStorage, only: [use_hook_storage: 0]
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Attachments.BlobDeletion
  alias Kanban.Attachments.Limits
  alias Kanban.Attachments.Storage
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Boards.Board
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Coverage
  alias Kanban.Imports.Rewrite.Draft
  alias Kanban.Imports.Rewrite.TaskFiles
  alias Kanban.Imports.RewriteFile
  alias Kanban.Imports.RunBoard
  alias Kanban.Imports.Workers.TaskFileWorker
  alias Kanban.Organizations
  alias Kanban.Tasks.Task

  @uploaded_at ~U[2026-01-05 09:30:00Z]

  setup do
    use_hook_storage()
    previous = Application.fetch_env(:kanban, Limits)
    on_exit(fn -> restore_limits(previous) end)

    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)
    workspace = org_workspace_fixture(organization)
    connection = connection_fixture(workspace, admin)

    run =
      run_fixture(workspace, %{
        status: :imported,
        created_by_id: admin.id,
        connection_id: connection.id
      })

    board = ai_optimized_board_fixture(admin, %{name: "PAY (from Jira)"})
    personal_workspace_id = board.workspace_id
    put_workspace(board, workspace.id)

    Repo.insert!(%RunBoard{
      run_id: run.id,
      board_id: board.id,
      container_key: "PAY",
      status: :written
    })

    scope =
      admin
      |> Scope.for_user()
      |> Scope.put_organization_membership(Organizations.get_membership(admin))
      |> Scope.put_workspace(workspace)

    %{
      author: user_fixture(),
      scope: scope,
      workspace: workspace,
      personal_workspace_id: personal_workspace_id,
      run: run,
      board: board,
      rewrite: drafted_rewrite_fixture(run, board)
    }
  end

  # -- helpers -------------------------------------------------------------------

  defp restore_limits({:ok, limits}), do: Application.put_env(:kanban, Limits, limits)
  defp restore_limits(:error), do: Application.delete_env(:kanban, Limits)

  defp put_limits(limits) do
    current = Application.get_env(:kanban, Limits, [])
    Application.put_env(:kanban, Limits, Keyword.merge(current, limits))
  end

  defp put_workspace(board, workspace_id) do
    {1, _} =
      from(b in Board, where: b.id == ^board.id)
      |> Repo.update_all(set: [workspace_id: workspace_id])
  end

  defp source(ctx, bytes, attrs \\ %{}) do
    defaults = %{uploaded_at: @uploaded_at, uploaded_by_id: ctx.author.id}
    stored_rewrite_file_fixture(ctx.rewrite, bytes, Map.merge(defaults, attrs))
  end

  # Stores the draft as if the bundle listed `listed`, the agent had reported
  # `results` (`{file_id, result}`), and the coverage map cited `cites` (a
  # task index to file ids), with the report worked out again as a submitted
  # draft has it (Kanban.Imports.RewriteDrafts).
  defp put_files(ctx, listed, results, cites) do
    %{draft: draft, coverage: coverage} = rewrite = Repo.reload!(ctx.rewrite)
    bundle_json = list_files(rewrite.bundle_json, listed)
    results = download_results(results)
    map = cite_files(coverage["coverage_map"], cites)

    report =
      Coverage.compute(bundle_json, %Draft{
        tasks: draft["tasks"],
        coverage_map: map,
        download_results: results
      })

    put_rewrite(rewrite,
      bundle_json: bundle_json,
      draft: Map.put(draft, "download_results", results),
      coverage: Map.merge(coverage, %{"coverage_map" => map, "report" => report})
    )
  end

  defp download_results(results),
    do: for({id, result} <- results, do: %{"file_id" => id, "result" => result})

  defp list_files(bundle_json, listed) do
    bundle_json
    |> Jason.decode!()
    |> Map.put("files", Enum.map(listed, &%{"id" => &1.id}))
    |> Jason.encode!()
  end

  defp cite_files(coverage_map, cites) do
    Map.update!(coverage_map, "tasks", fn entries ->
      Enum.map(entries, &Map.put(&1, "files", Map.get(cites, &1["task_index"], [])))
    end)
  end

  defp put_rewrite(rewrite, fields) do
    {1, _} = from(r in Rewrite, where: r.id == ^rewrite.id) |> Repo.update_all(set: fields)
    :ok
  end

  # Every file listed and downloaded, cited as `cites` says.
  defp cite(ctx, files, cites),
    do: put_files(ctx, files, Enum.map(files, &{&1.id, "downloaded"}), cites)

  defp page(ctx) do
    {:ok, page} = Imports.rewrite_page(ctx.scope, ctx.run.id, ctx.rewrite.id)
    page
  end

  # Ticks every issue and drops what no task covers, as the person would.
  defp make_signable(ctx) do
    seen = page(ctx).rewrite

    for key <- ["PAY-1", "PAY-2", "PAY-3"],
        do: {:ok, _} = Imports.tick(ctx.scope, seen, key, true)

    for {key, id} <- uncovered(page(ctx)),
        do: {:ok, _} = Imports.mark_dropped(ctx.scope, seen, key, id, "Not needed")

    seen
  end

  defp uncovered(%{coverage: %{uncovered: %{"keys" => keys, "ids" => ids}}}) do
    Enum.map(keys, &{&1, nil}) ++
      for %{"key" => key, "id" => id} <- ids, key not in keys, do: {key, id}
  end

  defp sign_off!(ctx) do
    {:ok, summary} = Imports.sign_off(ctx.scope, make_signable(ctx))
    summary
  end

  # Runs the copy sign-off enqueued.
  defp copy(ctx),
    do: perform_job(TaskFileWorker, %{run_id: ctx.run.id, rewrite_id: ctx.rewrite.id})

  defp attachments(task_id),
    do: from(a in TaskAttachment, where: a.task_id == ^task_id, order_by: a.id) |> Repo.all()

  defp bytes(%{storage_key: key}) do
    {:ok, chunks} = Storage.stream(key)
    Enum.join(chunks)
  end

  defp queued?(%{storage_key: key}),
    do: from(d in BlobDeletion, where: d.storage_key == ^key) |> Repo.exists?()

  # -- the copy ------------------------------------------------------------------

  test "File copied onto both citing tasks", ctx do
    file = source(ctx, "The rate table.", %{filename: "rates.txt"})
    cite(ctx, [file], %{0 => [file.id], 1 => [file.id]})

    %{task_ids: %{0 => charge, 1 => refund}, goal_id: goal} = sign_off!(ctx)
    assert :ok = copy(ctx)

    assert [first] = attachments(charge)
    assert [second] = attachments(refund)
    assert attachments(goal) == []

    for copy <- [first, second] do
      assert copy.filename == "rates.txt"
      assert copy.content_type == "text/plain"
      assert copy.sha256 == file.sha256
      assert copy.uploaded_by_id == ctx.author.id
      assert copy.inserted_at == DateTime.to_naive(@uploaded_at)
      assert bytes(copy) == "The rate table."
    end

    assert [first, second, file] |> Enum.uniq_by(& &1.storage_key) |> length() == 3

    # A second run of the job, such as one Lifeline rescued, adds nothing.
    assert :ok = copy(ctx)
    assert {[^first], [^second]} = {attachments(charge), attachments(refund)}
  end

  test "sign-off itself copies nothing: it enqueues one job", ctx do
    file = source(ctx, "The rate table.")
    assert_received {:storage_put, _source_key}
    cite(ctx, [file], %{0 => [file.id]})
    Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{ctx.board.id}")
    board_id = ctx.board.id

    %{task_ids: %{0 => charge}} = sign_off!(ctx)

    assert attachments(charge) == []
    refute_received {:storage_put, _key}
    assert Repo.reload!(file).pending_task_ids == [charge]
    assert_receive {Kanban.Columns, :columns_changed, ^board_id}

    assert [%{args: %{"rewrite_id" => rewrite_id}}] = all_enqueued(worker: TaskFileWorker)
    assert rewrite_id == ctx.rewrite.id

    # The job tells the board's open pages of the file, as an upload does.
    assert :ok = copy(ctx)
    assert_receive {Kanban.Attachments, :attachment_changed, %{task_id: ^charge}}
    refute_received {Kanban.Attachments, :attachment_changed, _payload}
  end

  test "a rewrite with no cited file enqueues no job, and its files go", ctx do
    file = source(ctx, "Not needed.")
    cite(ctx, [file], %{})

    # The person signing was warned that it goes.
    assert %{"type" => "file_not_cited", "file_id" => file.id} in page(ctx).coverage.warnings
    sign_off!(ctx)

    refute_enqueued(worker: TaskFileWorker)
    refute Repo.reload(file)
    assert queued?(file)
  end

  test "Source tombstoned after copy", ctx do
    file = source(ctx, "The rate table.")
    cite(ctx, [file], %{0 => [file.id], 1 => [file.id]})
    %{task_ids: %{0 => charge, 1 => refund}} = sign_off!(ctx)

    # The second copy fails: the source stays, with one task to go.
    test_pid = self()

    Process.put(:on_put, fn key, source, opts ->
      send(test_pid, :put)
      Process.put(:on_put, fn _key, _source, _opts -> {:error, :unavailable} end)
      Storage.Local.put(key, source, opts)
    end)

    [first, second] = Enum.sort([charge, refund])
    assert {:error, :files_unavailable} = copy(ctx)
    assert_received :put
    assert [%TaskAttachment{}] = attachments(first)
    assert attachments(second) == []
    assert Repo.reload!(file).pending_task_ids == [second]
    refute queued?(file)

    Process.delete(:on_put)
    assert :ok = copy(ctx)
    assert [%TaskAttachment{} = kept] = attachments(first)
    assert [%TaskAttachment{}] = attachments(second)
    refute Repo.reload(file)
    assert queued?(file)
    refute queued?(kept)
  end

  test "a file only a left-out task cites is not copied, and goes at sign-off", ctx do
    kept = source(ctx, "For the first task.")
    left = source(ctx, "For the task left out.")
    cite(ctx, [kept, left], %{0 => [kept.id], 1 => [kept.id, left.id]})

    {:ok, _} = Imports.leave_out_task(ctx.scope, page(ctx).rewrite, 1, true)
    %{task_ids: %{0 => charge} = task_ids} = sign_off!(ctx)
    assert map_size(task_ids) == 1
    assert Repo.reload!(kept).pending_task_ids == [charge]
    refute Repo.reload(left)

    assert :ok = copy(ctx)
    assert [copy] = attachments(charge)
    assert copy.sha256 == kept.sha256
  end

  # -- files the agent never read ------------------------------------------------

  test "Never-downloaded file flagged", ctx do
    read = source(ctx, "Read by the agent.")
    unread = source(ctx, "Never read.")

    put_files(
      ctx,
      [read, unread],
      [{read.id, "downloaded"}, {unread.id, "failed"}],
      %{0 => [read.id, unread.id], 1 => [unread.id]}
    )

    assert [flag] =
             Enum.filter(page(ctx).coverage.warnings, &(&1["type"] == "file_not_downloaded"))

    assert flag["file_id"] == unread.id
    assert flag["task_indexes"] == [0, 1]

    # It is a warning: the sign-off goes through, and copies the other file.
    %{task_ids: %{0 => charge, 1 => refund}} = sign_off!(ctx)
    assert :ok = copy(ctx)
    assert [copy] = attachments(charge)
    assert copy.sha256 == read.sha256
    assert attachments(refund) == []
    refute Repo.reload(unread)
    assert queued?(unread)
  end

  test "ids the rewrite does not hold are flagged and never copied", ctx do
    other = drafted_rewrite_fixture(ctx.run, ctx.board)
    foreign = stored_rewrite_file_fixture(other, "Another rewrite's file.")
    huge = 9_999_999_999_999_999_999_999
    ids = [foreign.id, huge]

    # Even with a bundle that listed them.
    put_files(
      ctx,
      [foreign, %{id: huge}],
      Enum.map(ids, &{&1, "downloaded"}),
      %{0 => ids}
    )

    %{task_ids: %{0 => charge}} = sign_off!(ctx)
    refute_enqueued(worker: TaskFileWorker)
    assert :ok = copy(ctx)

    assert attachments(charge) == []
    assert Repo.reload!(foreign).pending_task_ids == []
    refute queued?(foreign)
  end

  # -- the plan and the limits -----------------------------------------------------

  test "The board's plan no longer allows attachments at sign-off", ctx do
    file = source(ctx, "The rate table.")
    cite(ctx, [file], %{0 => [file.id]})
    seen = make_signable(ctx)

    # The board has left the Organization, whose plan allowed the files, for a
    # personal workspace.
    put_workspace(ctx.board, ctx.personal_workspace_id)
    enforce_plans()
    test_pid = self()
    Process.put(:on_stream, fn _key -> send(test_pid, :streamed) end)

    assert {:ok, %{task_ids: %{0 => charge}}} = Imports.sign_off(ctx.scope, seen)
    assert :ok = copy(ctx)

    # The tasks are written; no file is read or copied, and the source is kept.
    assert %Task{} = Repo.get(Task, charge)
    assert attachments(charge) == []
    refute_received :streamed
    assert Repo.reload!(file).pending_task_ids == [charge]
    refute queued?(file)

    # Allowed again, the rewrite's page lists it until the daily retry copies it.
    Process.delete(:on_stream)
    put_workspace(ctx.board, ctx.workspace.id)
    assert [%{filename: name, task_count: 1}] = page(ctx).waiting_files
    assert name == file.filename
    assert :ok = copy(ctx)
    assert [_copy] = attachments(charge)
    assert queued?(file)
    assert page(ctx).waiting_files == []
  end

  test "TaskFiles.waiting/1 lists a signed-off rewrite's files with tasks to go, by id", ctx do
    two = rewrite_file_fixture(ctx.rewrite, pending_task_ids: [1, 2])
    _none = rewrite_file_fixture(ctx.rewrite, pending_task_ids: [])
    one = rewrite_file_fixture(ctx.rewrite, pending_task_ids: [1])
    other = drafted_rewrite_fixture(ctx.run, ctx.board)
    rewrite_file_fixture(other, pending_task_ids: [1])

    assert TaskFiles.waiting(ctx.rewrite.id) == []

    for rewrite <- [ctx.rewrite, other], do: put_rewrite(rewrite, status: :signed_off)

    assert TaskFiles.waiting(ctx.rewrite.id) == [
             %{id: two.id, filename: two.filename, task_count: 2},
             %{id: one.id, filename: one.filename, task_count: 1}
           ]
  end

  test "a copy past the quota is refused, and its source is kept", ctx do
    file = source(ctx, "0123456789")
    cite(ctx, [file], %{0 => [file.id], 1 => [file.id]})
    %{task_ids: %{0 => charge, 1 => refund}} = sign_off!(ctx)

    # A file on two tasks counts twice.
    put_limits(organization_quota_bytes: 19)
    assert :ok = copy(ctx)
    assert {[], []} = {attachments(charge), attachments(refund)}
    assert Repo.reload!(file).pending_task_ids == Enum.sort([charge, refund])

    # Just twice is enough: the source makes room for its last copy.
    put_limits(organization_quota_bytes: 20)
    assert :ok = copy(ctx)
    assert {[_first], [_second]} = {attachments(charge), attachments(refund)}
    assert queued?(file)
  end

  # -- a refused sign-off ----------------------------------------------------------

  test "a refused sign-off deletes no file and enqueues nothing", ctx do
    file = source(ctx, "Not cited.")
    cited = source(ctx, "Cited.")
    cite(ctx, [file, cited], %{0 => [cited.id]})
    seen = make_signable(ctx)

    # A new draft since the page loaded.
    put_rewrite(ctx.rewrite, draft_sha256: "redrafted")

    assert {:error, :stale} = Imports.sign_off(ctx.scope, seen)

    assert Repo.reload!(file).pending_task_ids == []
    assert Repo.reload!(cited).pending_task_ids == []
    refute_enqueued(worker: TaskFileWorker)
  end

  # -- undo ------------------------------------------------------------------------

  describe "Undo import" do
    test "Undo tombstones copies", ctx do
      copied = source(ctx, "Copied.")
      waiting = source(ctx, "Not copied yet.")
      cite(ctx, [copied, waiting], %{0 => [copied.id], 1 => [waiting.id]})
      %{task_ids: %{0 => charge}} = sign_off!(ctx)

      # Only the first file is copied before the undo.
      waiting_key = waiting.storage_key

      Process.put(:on_stream, fn
        ^waiting_key -> {:error, :unavailable}
        key -> Storage.Local.stream(key)
      end)

      assert {:error, :files_unavailable} = copy(ctx)
      assert [copy] = attachments(charge)
      refute queued?(copy)

      # A file copied from Jira is no change made in Stride.
      assert {:ok, %{changes: %{files: 0}, confirm_name: nil}} =
               Imports.undo_preview(ctx.scope, ctx.run)

      assert {:ok, _undone} = Imports.undo_run(ctx.scope, ctx.run)

      assert Repo.all(TaskAttachment) == []
      assert Repo.all(RewriteFile) == []
      for file <- [copy, copied, waiting], do: assert(queued?(file))

      # The job left behind finds nothing to do.
      assert :ok = copy(ctx)
      assert Repo.all(TaskAttachment) == []
    end

    test "a file uploaded in Stride still asks for the board's name", ctx do
      %{task_ids: %{0 => charge}} = sign_off!(ctx)
      attachment_fixture(Repo.get!(Task, charge))

      assert {:ok, %{changes: %{files: 1}, confirm_name: "PAY (from Jira)"}} =
               Imports.undo_preview(ctx.scope, ctx.run)
    end

    test "cancels the copy", ctx do
      file = source(ctx, "The rate table.")
      cite(ctx, [file], %{0 => [file.id]})
      sign_off!(ctx)
      assert [job] = all_enqueued(worker: TaskFileWorker)

      assert {:ok, _undone} = Imports.undo_run(ctx.scope, ctx.run)
      assert Repo.reload!(job).state == "cancelled"
    end
  end
end
