defmodule Kanban.Imports.Rewrite.FreezeTest do
  use Kanban.DataCase, async: true
  use Oban.Testing, repo: Kanban.Repo

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures, only: [rewrite_file_fixture: 2]
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Freeze
  alias Kanban.Imports.Workers.RewriteFileWorker
  alias Kanban.Imports.Writer

  # A split epic (STRA-10 started, STRA-12 not started), a rewrite-only epic
  # (STRA-50) and a not-started story with no epic (STRA-60).
  defp items do
    jira_board_items() ++
      [
        jira_epic("STRA-50", jira_status(:todo)),
        jira_item("STRA-51", jira_under("STRA-50")),
        jira_item("STRA-12", jira_under("STRA-10")),
        jira_item("STRA-60")
      ]
  end

  setup do
    organization = organization_fixture()
    actor = user_fixture()
    organization_member_fixture(organization, actor, :org_admin)
    workspace = org_workspace_fixture(organization)
    connection = connection_fixture(workspace, actor)

    run =
      run_fixture(workspace, %{
        status: :importing,
        connection_id: connection.id,
        created_by_id: actor.id
      })

    stage_full_items(run, items())
    {:ok, summary} = Writer.write_board(run, "STRA", actor)

    %{run: run, actor: actor, board: summary.board, summary: summary}
  end

  defp rewrite(run, group_key), do: Repo.get_by!(Rewrite, run_id: run.id, group_key: group_key)

  defp keys(bundle_json, section),
    do: bundle_json |> Jason.decode!() |> Map.fetch!(section) |> Enum.map(& &1["key"])

  describe "after_write/3" do
    test "Freeze moves preparing to pending", %{run: run, summary: summary} do
      assert rewrite(run, "STRA-50").status == :preparing

      assert :ok = Freeze.after_write(run, "STRA", {:ok, summary})

      for group <- ["STRA-10", "STRA-50", "no_epic:STRA"] do
        frozen = rewrite(run, group)
        assert frozen.status == :pending
        assert is_binary(frozen.bundle_json)
        assert frozen.bundle_sha256 == Rewrite.sha256_hex(frozen.bundle_json)
        assert %DateTime{} = frozen.bundle_ready_at
      end

      # The rewrite-only epic sends the epic and its story to the agent.
      assert keys(rewrite(run, "STRA-50").bundle_json, "items") == ["STRA-50", "STRA-51"]
      assert keys(rewrite(run, "STRA-50").bundle_json, "context_items") == []

      # The split epic sends its not-started story, with the started work
      # (the epic, its story and that story's sub-tasks) as context only.
      split = rewrite(run, "STRA-10").bundle_json
      assert keys(split, "items") == ["STRA-12"]
      assert "STRA-11" in keys(split, "context_items")
      assert "STRA-10" in keys(split, "context_items")

      assert keys(rewrite(run, "no_epic:STRA").bundle_json, "items") == ["STRA-60"]
    end

    test "a retried job freezes what its earlier attempt left preparing", %{run: run} do
      assert :ok = Freeze.after_write(run, "STRA", {:ok, :already_written})
      assert rewrite(run, "STRA-50").status == :pending
    end

    test "a refused write, or a board this run never wrote, freezes nothing", %{run: run} do
      assert :ok = Freeze.after_write(run, "STRA", {:error, :workspace_refused})
      assert :ok = Freeze.after_write(run, "OPS", {:ok, :already_written})
      assert rewrite(run, "STRA-50").status == :preparing
    end

    test "a frozen rewrite is not frozen again", %{run: run, board: board} do
      assert %{frozen: 3, failed: 0} = Freeze.freeze_board(run, board.id)
      first = rewrite(run, "STRA-50")

      assert %{frozen: 0, failed: 0} = Freeze.freeze_board(run, board.id)
      assert rewrite(run, "STRA-50").bundle_ready_at == first.bundle_ready_at
    end
  end

  describe "freeze/3" do
    # Runs `fun` in this process right after each query that locks a rewrite.
    defp on_lock(fun) do
      test_pid = self()
      handler_id = "on-freeze-lock-#{System.unique_integer([:positive])}"

      :telemetry.attach(
        handler_id,
        [:kanban, :repo, :query],
        fn _event, _measurements, %{query: query}, _config ->
          if self() == test_pid and query =~ ~r/"import_rewrites".*FOR NO KEY UPDATE/s, do: fun.()
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler_id) end)
    end

    test "locks the rewrite first, and lists a file stored before it had the lock", ctx do
      {run, _board} = board_with_files(ctx, [file("1", "text/plain")])
      rewrite = rewrite(run, "STRA-50")
      {:ok, group} = Freeze.load(run, rewrite)
      on_lock(fn -> rewrite_file_fixture(rewrite, %{external_id: "1"}) end)

      assert :ok = Freeze.freeze(rewrite, group, %{"1" => :failed})

      bundle = Jason.decode!(rewrite(run, "STRA-50").bundle_json)
      assert [%{"key" => "STRA-51"}] = bundle["files"]
      assert bundle["files_not_copied"] == []
    end

    test "a rewrite that has gone is :moved, and counts as nothing", ctx do
      stale = rewrite(ctx.run, "STRA-50")
      {:ok, group} = Freeze.load(ctx.run, stale)
      on_lock(fn -> Repo.delete_all(Rewrite) end)

      assert Freeze.freeze_board(ctx.run, ctx.board.id) == %{frozen: 0, copying: 0, failed: 0}
      assert Freeze.freeze(stale, group) == :moved
    end

    # STRA-50, holding a draft that says it was written from `bundle_sha256`.
    defp with_draft(ctx, attrs) do
      ctx.run
      |> rewrite("STRA-50")
      |> Ecto.Changeset.change(%{
        draft: %{"tasks" => [], "bundle_sha256" => "old"},
        draft_sha256: "kept",
        coverage: %{"review" => %{"ticks" => ["STRA-51"]}}
      })
      |> Ecto.Changeset.change(attrs)
      |> Repo.update!()
    end

    test "returns a rewrite rebuilt while drafted to drafted, stale", ctx do
      rewrite = with_draft(ctx, stale: true)
      {:ok, group} = Freeze.load(ctx.run, rewrite)

      assert :ok = Freeze.freeze(rewrite, group)

      frozen = rewrite(ctx.run, "STRA-50")
      assert %{status: :drafted, stale: true, draft_sha256: "kept"} = frozen
      assert frozen.draft == rewrite.draft
      assert frozen.bundle_sha256 == Rewrite.sha256_hex(frozen.bundle_json)
      assert frozen.coverage["report"]["uncovered"]["keys"] == ["STRA-50", "STRA-51"]
      assert frozen.coverage["review"]["ticks"] == []
    end

    test "keeps the keys that the bundles before the new one held out", ctx do
      old = Jason.encode!(%{"held_out" => ["STRA-8"]})

      rewrite =
        with_draft(ctx,
          stale: true,
          held_out_keys: ["STRA-9"],
          bundle_json: old,
          bundle_sha256: Rewrite.sha256_hex(old)
        )

      {:ok, group} = Freeze.load(ctx.run, rewrite)
      assert :ok = Freeze.freeze(rewrite, group)

      frozen = rewrite(ctx.run, "STRA-50")
      assert frozen.held_out_keys == ["STRA-9", "STRA-8"]
      refute frozen.bundle_json == old
    end

    test "returns one rebuilt while pending to pending, with its sent-back draft", ctx do
      rewrite = with_draft(ctx, send_back_note: "Split it")
      {:ok, group} = Freeze.load(ctx.run, rewrite)

      assert :ok = Freeze.freeze(rewrite, group)

      frozen = rewrite(ctx.run, "STRA-50")

      assert %{status: :pending, stale: false, draft_sha256: "kept", send_back_note: "Split it"} =
               frozen

      assert frozen.coverage["report"]["uncovered"]["keys"] == ["STRA-50", "STRA-51"]
    end

    test "reads the row under the lock, not as the caller held it", ctx do
      held = rewrite(ctx.run, "STRA-50")
      {:ok, group} = Freeze.load(ctx.run, held)
      with_draft(ctx, stale: true)

      assert :ok = Freeze.freeze(held, group)
      assert %{status: :drafted, stale: true} = rewrite(ctx.run, "STRA-50")

      # Frozen by another attempt: nothing is left to do.
      assert Freeze.freeze(held, group) == :moved
    end
  end

  describe "freeze_board/2: a rewrite with files" do
    defp file(id, mime_type) do
      %{
        external_id: id,
        filename: "file-#{id}.#{if mime_type == "text/plain", do: "txt", else: "zip"}",
        url: "https://example-site.atlassian.net/rest/api/3/attachment/content/#{id}",
        size: 3,
        mime_type: mime_type,
        author: nil,
        created_at: ~U[2026-10-01 09:00:00Z],
        restricted?: false,
        comment_external_id: nil
      }
    end

    # A second run on the same workspace, with `files` on STRA-51.
    defp board_with_files(%{run: run, actor: actor}, files) do
      run =
        run_fixture(Repo.get!(Kanban.Workspaces.Workspace, run.workspace_id), %{
          status: :importing,
          connection_id: run.connection_id,
          created_by_id: actor.id
        })

      with_files = jira_item("STRA-51", jira_under("STRA-50") ++ [attachments: files])
      stage_full_items(run, Enum.reject(items(), &(&1.external_key == "STRA-51")) ++ [with_files])
      {:ok, summary} = Writer.write_board(run, "STRA", actor)
      {run, summary.board}
    end

    test "is left preparing and its copy enqueued, never frozen before it", ctx do
      {run, board} =
        board_with_files(ctx, [file("1", "text/plain"), file("2", "application/zip")])

      assert %{frozen: 2, copying: 1, failed: 0} = Freeze.freeze_board(run, board.id)

      copying = rewrite(run, "STRA-50")
      assert copying.status == :preparing
      assert is_nil(copying.bundle_json)

      assert [job] = all_enqueued(worker: RewriteFileWorker)
      assert job.args == %{"run_id" => run.id, "rewrite_id" => copying.id}
    end

    test "is frozen at once when no file can be copied, with the reasons", ctx do
      {run, board} = board_with_files(ctx, [file("2", "application/zip")])

      assert %{frozen: 3, copying: 0, failed: 0} = Freeze.freeze_board(run, board.id)
      assert all_enqueued(worker: RewriteFileWorker) == []

      bundle = Jason.decode!(rewrite(run, "STRA-50").bundle_json)
      assert bundle["files"] == []

      assert [%{"filename" => "file-2.zip", "reason" => "type_not_stored"}] =
               bundle["files_not_copied"]
    end
  end

  describe "freeze_board/2: a file a restricted comment of another issue links to" do
    test "is not even listed as a link when no file can be copied", ctx do
      {run, board} =
        board_with_files(ctx, [file("2", "application/zip"), file("3", "application/zip")])

      stage_full_items(run, [jira_item("STRA-90", hidden_file_ids: ["2"])])
      assert %{frozen: 3, copying: 0} = Freeze.freeze_board(run, board.id)

      json = rewrite(run, "STRA-50").bundle_json
      assert [%{"filename" => "file-3.zip"}] = Jason.decode!(json)["files_not_copied"]
      refute json =~ "file-2.zip"
    end
  end

  describe "freeze_board/2: a rewrite that cannot be frozen" do
    test "stays preparing when an item to rewrite cannot be decoded", ctx do
      %{run: run, board: board} = ctx
      # Staged with only a kind and a title: Split places it, Decoder refuses it.
      stage_items(run, [%{key: "STRA-61"}])

      log =
        capture_log(fn ->
          assert %{frozen: 2, failed: 1} = Freeze.freeze_board(run, board.id)
        end)

      no_epic = rewrite(run, "no_epic:STRA")
      assert no_epic.status == :preparing
      assert is_nil(no_epic.bundle_json)
      assert log =~ "rewrite #{no_epic.id} left preparing: undecodable"
      refute log =~ "STRA-61"
    end

    test "stays preparing when its group is gone from staging", ctx do
      %{run: run, board: board} = ctx
      Repo.delete_all(Kanban.Imports.StagedItem)

      capture_log(fn ->
        assert %{frozen: 0, failed: 3} = Freeze.freeze_board(run, board.id)
      end)

      assert rewrite(run, "STRA-50").status == :preparing
    end
  end
end
