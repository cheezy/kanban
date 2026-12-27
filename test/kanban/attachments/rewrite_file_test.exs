defmodule Kanban.Attachments.RewriteFileTest do
  @moduledoc """
  The source files a Jira rewrite holds: `Kanban.Attachments.store_rewrite_file/3`,
  their count in the quota, and the cleanup of their blobs.
  """
  # Not async: tests swap the application-wide storage adapter, attachment
  # limits and plan enforcement.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.AttachmentHookStorage, only: [use_hook_storage: 0]
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ImportsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Attachments
  alias Kanban.Attachments.BlobCleanupWorker
  alias Kanban.Attachments.BlobDeletion
  alias Kanban.Attachments.Limits
  alias Kanban.Attachments.Storage
  alias Kanban.Attachments.Storage.Local
  alias Kanban.Attachments.Usage
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.RewriteFile
  alias Kanban.Workspaces.Workspace

  @moduletag :tmp_dir

  @uploaded [:kanban, :attachment, :uploaded]
  @refused [:kanban, :attachment, :upload_refused]
  @feature_refused [:kanban, :plan, :feature_refused]

  setup do
    use_hook_storage()
    previous = Application.fetch_env(:kanban, Limits)
    on_exit(fn -> restore_limits(previous) end)

    owner = user_fixture()
    organization = organization_fixture()
    board = owner |> board_fixture() |> move_board_to_organization(organization)
    workspace = Repo.get!(Workspace, board.workspace_id)
    run = run_fixture(workspace, status: :imported)

    %{
      owner: owner,
      organization: organization,
      board: board,
      run: run,
      rewrite: rewrite_fixture(run, board)
    }
  end

  defp restore_limits({:ok, limits}), do: Application.put_env(:kanban, Limits, limits)
  defp restore_limits(:error), do: Application.delete_env(:kanban, Limits)

  defp put_limits(limits) do
    current = Application.get_env(:kanban, Limits, [])
    Application.put_env(:kanban, Limits, Keyword.merge(current, limits))
  end

  defp upload(ctx, name, bytes, content_type) do
    path = Path.join(ctx.tmp_dir, "#{System.unique_integer([:positive])}")
    File.write!(path, bytes)
    %{path: path, filename: name, content_type: content_type}
  end

  defp text(ctx, bytes), do: upload(ctx, "notes.txt", bytes, "text/plain")

  defp source(overrides \\ %{}) do
    id = "#{System.unique_integer([:positive])}"
    Map.merge(%{external_id: id, external_key: "PAY-1"}, Map.new(overrides))
  end

  defp store(ctx, upload, source \\ source()),
    do: Attachments.store_rewrite_file(ctx.rewrite, upload, source)

  defp blob_exists?(key) do
    {:ok, exists?} = Storage.exists(key)
    exists?
  end

  defp tombstones(key),
    do: BlobDeletion |> where([d], d.storage_key == ^key) |> Repo.all()

  defp file_count, do: Repo.aggregate(RewriteFile, :count)

  defp refute_stored do
    refute_received {:storage_put, _key}
    assert file_count() == 0
  end

  # Runs `fun` once the blob is stored and before the row is inserted, which
  # is where another process can get in between.
  defp after_put(fun) do
    Process.put(:on_put, fn key, source, opts ->
      result = Local.put(key, source, opts)
      fun.(key)
      result
    end)
  end

  # The blob was stored, then discarded with its tombstone, and no row kept.
  defp assert_discarded do
    assert_received {:storage_put, key}
    refute blob_exists?(key)
    assert tombstones(key) == []
    refute Repo.get_by(RewriteFile, storage_key: key)
  end

  test "store_rewrite_file/3 stores an allowed image", ctx do
    png = tiny_png()
    uploaded_at = ~U[2026-03-04 05:06:07Z]

    source =
      source(
        external_id: "10042",
        external_key: "PAY-7",
        comment_external_id: "501",
        uploaded_by_id: ctx.owner.id,
        uploaded_at: uploaded_at
      )

    assert {:ok, %RewriteFile{} = file} =
             store(ctx, upload(ctx, "../design.png", png, "image/png"), source)

    assert Repo.get!(RewriteFile, file.id) == file
    assert file.rewrite_id == ctx.rewrite.id
    assert file.external_id == "10042"
    assert file.external_key == "PAY-7"
    assert file.comment_external_id == "501"
    assert file.uploaded_by_id == ctx.owner.id
    assert file.uploaded_at == uploaded_at
    assert file.filename == "design.png"
    assert file.content_type == "image/png"
    assert file.byte_size == byte_size(png)
    assert file.sha256 == sha256_hex(png)
    assert String.starts_with?(file.storage_key, "boards/#{ctx.board.id}/")

    assert blob_exists?(file.storage_key)
    assert tombstones(file.storage_key) == []
  end

  test "store_rewrite_file/3 refuses a disguised executable", ctx do
    attach_telemetry(@refused)
    exe = "MZ" <> <<0x90, 0, 3, 0, 0, 0>> <> "binary"

    assert {:error, :type_mismatch} = store(ctx, upload(ctx, "logo.png", exe, "image/png"))
    assert_received {:telemetry_event, @refused, %{count: 1}, %{reason: :type_mismatch}}

    assert {:error, :type_mismatch} = store(ctx, upload(ctx, "readme.txt", exe, "text/plain"))

    assert {:error, :type_not_allowed} =
             store(ctx, upload(ctx, "tool.exe", exe, "application/x-msdownload"))

    refute_stored()
  end

  test "Quota exceeded is refused", ctx do
    put_limits(organization_quota_bytes: 100)
    task = ctx.board |> column_fixture() |> task_fixture()
    attachment_fixture(task, %{byte_size: 50})
    rewrite_file_fixture(ctx.rewrite, %{byte_size: 40})

    assert {:error, :quota_exceeded} = store(ctx, text(ctx, "eleven char"))
    refute_received {:storage_put, _key}

    assert {:ok, _file} = store(ctx, text(ctx, "ten chars!"))
    assert Usage.bytes_used({:organization, ctx.organization.id}) == 100
    assert {:error, :quota_exceeded} = store(ctx, text(ctx, "x"))
  end

  test "Usage counts rewrite files", ctx do
    task = ctx.board |> column_fixture() |> task_fixture()
    attachment_fixture(task, %{byte_size: 100})
    rewrite_file_fixture(ctx.rewrite, %{byte_size: 20})
    rewrite_file_fixture(ctx.rewrite, %{byte_size: 3})

    sibling = ctx.owner |> board_fixture() |> move_board_to_organization(ctx.organization)
    rewrite_file_fixture(rewrite_fixture(ctx.run, sibling), %{byte_size: 4_000})

    assert Usage.bytes_used({:board, ctx.board.id}) === 123
    assert Usage.bytes_used({:board, sibling.id}) === 4_000
    assert Usage.bytes_used({:organization, ctx.organization.id}) === 4_123
    assert Usage.bytes_used({:organization, organization_fixture().id}) === 0
  end

  test "Cleanup keeps a live source file's blob", ctx do
    {:ok, file} = store(ctx, text(ctx, "still needed"))
    due = DateTime.add(DateTime.utc_now(), -1, :minute)
    Repo.insert!(%BlobDeletion{storage_key: file.storage_key, delete_after: due})

    assert :ok = perform_job(BlobCleanupWorker, %{})

    refute_received {:storage_deleted, _key}
    assert blob_exists?(file.storage_key)
    assert tombstones(file.storage_key) == []

    # Once the row is gone, the trigger queues the key again.
    Repo.delete!(file)
    assert :ok = perform_job(BlobCleanupWorker, %{})
    refute blob_exists?(file.storage_key)
    assert tombstones(file.storage_key) == []
  end

  describe "store_rewrite_file/3 limits" do
    test "stores a file exactly at the size limit and refuses one byte more", ctx do
      put_limits(max_file_bytes: 64)

      assert {:ok, %RewriteFile{byte_size: 64}} = store(ctx, text(ctx, String.duplicate("a", 64)))
      assert_received {:storage_put, _key}

      assert {:error, :too_large} = store(ctx, text(ctx, String.duplicate("a", 65)))
      refute_received {:storage_put, _key}
    end

    test "refuses an empty and an unreadable file", ctx do
      assert {:error, :empty} = store(ctx, text(ctx, ""))

      missing = %{path: Path.join(ctx.tmp_dir, "absent"), filename: "a.txt", content_type: nil}
      assert {:error, :unreadable} = store(ctx, missing)
      assert {:error, :unreadable} = store(ctx, %{})
      refute_stored()
    end

    test "has no per-task count", ctx do
      put_limits(max_files_per_task: 1)

      assert {:ok, _file} = store(ctx, text(ctx, "one"))
      assert {:ok, _file} = store(ctx, text(ctx, "two"))
    end

    test "refuses a free board while plans are enforced", ctx do
      attach_telemetry(@feature_refused)
      enforce_plans()
      personal = board_fixture(ctx.owner)
      rewrite = rewrite_fixture(ctx.run, personal)

      assert {:error, {:plan_required, :attachments}} =
               Attachments.store_rewrite_file(rewrite, text(ctx, "hello"), source())

      assert_received {:telemetry_event, @feature_refused, _, %{feature: :attachments}}
      refute_stored()
    end
  end

  describe "store_rewrite_file/3 and its rewrite" do
    test "stores while preparing and refuses once the bundle is frozen", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, status: :preparing)
      assert {:ok, _file} = Attachments.store_rewrite_file(rewrite, text(ctx, "hello"), source())
      assert_received {:storage_put, _key}

      for status <- Rewrite.statuses() -- [:preparing] do
        rewrite = rewrite_fixture(ctx.run, ctx.board, status: status)

        assert {:error, :rewrite_closed} =
                 Attachments.store_rewrite_file(rewrite, text(ctx, "hello"), source())
      end

      refute_received {:storage_put, _key}
    end

    test "reads the rewrite again rather than trusting the caller's struct", ctx do
      stale = ctx.rewrite
      other = board_fixture(ctx.owner)
      forged = %{stale | board_id: other.id}

      assert {:ok, file} =
               Attachments.store_rewrite_file(forged, text(ctx, "hello"), source())

      assert String.starts_with?(file.storage_key, "boards/#{ctx.board.id}/")

      Repo.delete!(stale)

      assert {:error, :not_found} =
               Attachments.store_rewrite_file(stale, text(ctx, "hello"), source())

      assert {:error, :not_found} =
               Attachments.store_rewrite_file(%Rewrite{}, text(ctx, "hello"), source())

      assert {:error, :not_found} = Attachments.store_rewrite_file(nil, %{}, source())
    end

    test "refuses Jira text it cannot store, before storing anything", ctx do
      for {field, value} <- [
            external_id: nil,
            external_key: nil,
            external_id: "10" <> <<0>>,
            external_key: String.duplicate("K", 256),
            comment_external_id: "5" <> <<0>>
          ] do
        assert {:error, %Ecto.Changeset{} = changeset} =
                 store(ctx, text(ctx, "hello"), source([{field, value}]))

        assert changeset |> errors_on() |> Map.keys() == [field]
      end

      refute_stored()
    end

    test "refuses a file name that cannot be used", ctx do
      assert {:error, %Ecto.Changeset{} = changeset} =
               store(ctx, upload(ctx, "..", "hello", "text/plain"))

      assert %{filename: _message} = errors_on(changeset)
      refute_stored()
    end

    test "never holds the same Jira attachment twice", ctx do
      source = source()
      assert {:ok, file} = store(ctx, text(ctx, "first"), source)
      assert_received {:storage_put, _key}

      # Refused before anything is stored, whatever the retried file is.
      for bytes <- ["first", ""] do
        assert {:error, %Ecto.Changeset{} = changeset} = store(ctx, text(ctx, bytes), source)
        assert errors_on(changeset) == %{external_id: ["has already been taken"]}
      end

      refute_received {:storage_put, _key}
      assert blob_exists?(file.storage_key)

      # Another rewrite may hold its own copy.
      other = rewrite_fixture(ctx.run, ctx.board)
      assert {:ok, _copy} = Attachments.store_rewrite_file(other, text(ctx, "first"), source)
    end

    test "names a held file, not the quota, when its first copy filled the quota", ctx do
      put_limits(organization_quota_bytes: 5)
      attach_telemetry(@refused)
      source = source()
      assert {:ok, _file} = store(ctx, text(ctx, "first"), source)

      assert {:error, %Ecto.Changeset{} = changeset} = store(ctx, text(ctx, "first"), source)
      assert errors_on(changeset) == %{external_id: ["has already been taken"]}
      refute_received {:telemetry_event, @refused, _measurements, _metadata}
    end

    test "refuses an uploader who is gone", ctx do
      assert {:error, :not_found} =
               store(ctx, text(ctx, "hello"), source(uploaded_by_id: -1))

      assert_discarded()
    end
  end

  describe "store_rewrite_file/3 when something changes after the blob is stored" do
    test "refuses when the cleanup worker has claimed the key", ctx do
      after_put(fn key ->
        BlobDeletion |> where([d], d.storage_key == ^key) |> Repo.update_all(set: [attempts: 1])
      end)

      assert {:error, :storage_unavailable} = store(ctx, text(ctx, "hello"))
      assert_discarded()
    end

    test "refuses when the rewrite's bundle was frozen", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, status: :preparing)

      after_put(fn _key ->
        {:ok, _frozen} =
          Queries.transition_rewrite(rewrite, :pending, bundle_json: "{}", mapping_version: 0)
      end)

      assert {:error, :rewrite_closed} =
               Attachments.store_rewrite_file(rewrite, text(ctx, "hello"), source())

      assert_discarded()
    end

    test "refuses when the board, and the rewrite with it, was deleted", ctx do
      after_put(fn _key -> Repo.delete!(ctx.board) end)

      assert {:error, :not_found} = store(ctx, text(ctx, "hello"))
      assert_discarded()
    end

    test "refuses when only the rewrite was deleted", ctx do
      after_put(fn _key -> Repo.delete!(ctx.rewrite) end)

      assert {:error, :not_found} = store(ctx, text(ctx, "hello"))
      assert_discarded()
    end

    test "refuses when another file took the last of the quota", ctx do
      put_limits(organization_quota_bytes: 100)
      after_put(fn _key -> rewrite_file_fixture(ctx.rewrite, %{byte_size: 96}) end)

      assert {:error, :quota_exceeded} = store(ctx, text(ctx, "hello"))
      assert_discarded()
    end

    test "refuses when another store of the same Jira attachment finished first", ctx do
      source = source()

      after_put(fn _key ->
        rewrite_file_fixture(ctx.rewrite, %{external_id: source.external_id})
      end)

      assert {:error, %Ecto.Changeset{} = changeset} = store(ctx, text(ctx, "hello"), source)
      assert errors_on(changeset) == %{external_id: ["has already been taken"]}
      assert_discarded()
      assert file_count() == 1
    end

    test "names a held file, not the quota, when that other store filled the quota", ctx do
      put_limits(organization_quota_bytes: 100)
      source = source()

      after_put(fn _key ->
        rewrite_file_fixture(ctx.rewrite, %{external_id: source.external_id, byte_size: 96})
      end)

      assert {:error, %Ecto.Changeset{} = changeset} = store(ctx, text(ctx, "hello"), source)
      assert errors_on(changeset) == %{external_id: ["has already been taken"]}
      assert_discarded()
    end

    test "refuses when storage refuses the blob", ctx do
      Process.put(:on_put, fn _key, _source, _opts -> {:error, :storage_unavailable} end)

      assert {:error, :storage_unavailable} = store(ctx, text(ctx, "hello"))
      assert_discarded()
    end
  end

  describe "telemetry" do
    test "a stored file emits uploaded with the rewrite and never its name or author", ctx do
      attach_telemetry(@uploaded)
      file = upload(ctx, "secret-plan.txt", "contents\n", "text/plain")

      assert {:ok, _file} = store(ctx, file, source(uploaded_by_id: ctx.owner.id))

      assert_received {:telemetry_event, @uploaded, %{count: 1, byte_size: 9}, metadata}

      assert metadata == %{
               rewrite_id: ctx.rewrite.id,
               board_id: ctx.board.id,
               source: :rewrite
             }
    end

    test "a refused file emits upload_refused with its reason", ctx do
      attach_telemetry(@refused)

      assert {:error, :empty} = store(ctx, text(ctx, ""))

      assert_received {:telemetry_event, @refused, %{count: 1}, metadata}

      assert metadata == %{
               reason: :empty,
               rewrite_id: ctx.rewrite.id,
               board_id: ctx.board.id,
               source: :rewrite
             }
    end
  end

  describe "deleting a source file" do
    test "queues its blob once, whichever path deletes it", ctx do
      paths = [
        {"the row", fn file, _rewrite, _run, _board -> Repo.delete!(file) end},
        {"the rewrite", fn _file, rewrite, _run, _board -> Repo.delete!(rewrite) end},
        {"the run", fn _file, _rewrite, run, _board -> Repo.delete!(run) end},
        {"the board", fn _file, _rewrite, _run, board -> Repo.delete!(board) end}
      ]

      for {path, delete} <- paths do
        workspace = Repo.get!(Workspace, ctx.board.workspace_id)
        run = run_fixture(workspace, status: :imported)
        board = board_fixture(ctx.owner)
        rewrite = rewrite_fixture(run, board)
        file = rewrite_file_fixture(rewrite)
        kept = rewrite_file_fixture(ctx.rewrite)

        delete.(file, rewrite, run, board)

        refute Repo.get(RewriteFile, file.id), path
        assert [%BlobDeletion{attempts: 0}] = tombstones(file.storage_key), path
        assert Repo.get(RewriteFile, kept.id), path
        assert tombstones(kept.storage_key) == [], path
      end
    end

    test "deleting its uploader keeps the file", ctx do
      author = user_fixture()
      file = rewrite_file_fixture(ctx.rewrite, %{uploaded_by_id: author.id})

      Repo.delete!(author)

      assert Repo.get!(RewriteFile, file.id).uploaded_by_id == nil
      assert tombstones(file.storage_key) == []
    end
  end

  describe "Usage and source files" do
    test "check_board_move/2 counts the files of the board's rewrites", ctx do
      put_limits(organization_quota_bytes: 100)
      personal = board_fixture(ctx.owner)
      rewrite_file_fixture(rewrite_fixture(ctx.run, personal), %{byte_size: 30})
      rewrite_file_fixture(ctx.rewrite, %{byte_size: 80})

      assert {:ok, {:error, {:quota_exceeded, sizes}}} =
               Repo.transact(fn ->
                 {:ok, Usage.check_board_move(personal.id, ctx.organization.id)}
               end)

      assert sizes == %{board_bytes: 30, available_bytes: 20, shortfall_bytes: 10}
    end

    test "held_bytes/1 leaves them out, since a hold does not keep them", ctx do
      rewrite_file_fixture(ctx.rewrite, %{byte_size: 30})
      legal_hold_fixture(ctx.organization, ctx.owner, scope_type: :board, scope_id: ctx.board.id)

      assert Usage.held_bytes({:organization, ctx.organization.id}) === 0
      assert Usage.bytes_used({:organization, ctx.organization.id}) === 30
    end

    test "check_quota/2 allows an exact fit", ctx do
      put_limits(organization_quota_bytes: 100)
      rewrite_file_fixture(ctx.rewrite, %{byte_size: 60})
      scope = Usage.quota_scope(ctx.board.id)

      assert Usage.check_quota(scope, 40) == :ok
      assert Usage.check_quota(scope, 41) == {:error, :quota_exceeded}
    end
  end
end
