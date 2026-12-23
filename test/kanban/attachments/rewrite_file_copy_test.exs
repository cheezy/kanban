defmodule Kanban.Attachments.RewriteFileCopyTest do
  @moduledoc """
  `Kanban.Attachments.copy_rewrite_file/2`: one source file onto one task.
  """
  # Not async: tests swap the application-wide storage adapter, attachment
  # limits and plan enforcement.
  use Kanban.DataCase, async: false

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.AttachmentHookStorage, only: [use_hook_storage: 0]
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ImportsFixtures
  import Kanban.PlansHelpers
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Accounts.User
  alias Kanban.Attachments
  alias Kanban.Attachments.BlobDeletion
  alias Kanban.Attachments.Limits
  alias Kanban.Attachments.Storage
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Imports.RewriteFile
  alias Kanban.Workspaces.Workspace

  @uploaded [:kanban, :attachment, :uploaded]
  @refused [:kanban, :attachment, :upload_refused]
  @bytes "The rate table."

  setup do
    use_hook_storage()
    previous = Application.fetch_env(:kanban, Limits)
    on_exit(fn -> restore_limits(previous) end)

    board = board_fixture(user_fixture())
    run = run_fixture(Repo.get!(Workspace, board.workspace_id), status: :imported)
    task = board |> column_fixture() |> task_fixture()

    ctx = %{
      author: user_fixture(),
      board: board,
      task: task,
      rewrite: rewrite_fixture(run, board, status: :signed_off)
    }

    file = source(ctx, [task.id])
    assert_received {:storage_put, _source}
    Map.put(ctx, :source, file)
  end

  defp restore_limits({:ok, limits}), do: Application.put_env(:kanban, Limits, limits)
  defp restore_limits(:error), do: Application.delete_env(:kanban, Limits)

  defp put_limits(limits) do
    current = Application.get_env(:kanban, Limits, [])
    Application.put_env(:kanban, Limits, Keyword.merge(current, limits))
  end

  defp source(ctx, task_ids, attrs \\ %{}) do
    stored_rewrite_file_fixture(
      ctx.rewrite,
      @bytes,
      Map.merge(
        %{
          uploaded_by_id: ctx.author.id,
          uploaded_at: ~U[2026-01-05 09:30:00Z],
          pending_task_ids: task_ids
        },
        attrs
      )
    )
  end

  defp stream(chunks), do: Process.put(:on_stream, fn _key -> {:ok, chunks} end)
  defp queued(key), do: Repo.get_by(BlobDeletion, storage_key: key)

  defp set_pending(file, task_ids) do
    from(f in RewriteFile, where: f.id == ^file.id)
    |> Repo.update_all(set: [pending_task_ids: task_ids])
  end

  defp subscribe(board_id), do: Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{board_id}")

  # No attachment, the source as it was, and no blob left without a tombstone.
  defp nothing_copied(ctx) do
    assert Repo.all(TaskAttachment) == []
    assert Repo.reload!(ctx.source).pending_task_ids == [ctx.task.id]
    refute queued(ctx.source.storage_key)
  end

  test "stores an attachment and deletes the source with its last copy", ctx do
    assert {:ok, %TaskAttachment{} = copy} =
             Attachments.copy_rewrite_file(ctx.source, ctx.task.id)

    assert copy.task_id == ctx.task.id
    assert copy.comment_id == nil
    assert copy.uploaded_by_id == ctx.author.id
    assert copy.inserted_at == ~N[2026-01-05 09:30:00]
    assert {:ok, chunks} = Storage.stream(copy.storage_key)
    assert Enum.join(chunks) == @bytes
    refute queued(copy.storage_key)

    refute Repo.reload(ctx.source)
    assert queued(ctx.source.storage_key)
  end

  test "keeps the source while another task is pending", ctx do
    other = task_fixture(Repo.get!(Kanban.Columns.Column, ctx.task.column_id))
    file = source(ctx, [ctx.task.id, other.id])

    assert {:ok, _copy} = Attachments.copy_rewrite_file(file, ctx.task.id)
    assert Repo.reload!(file).pending_task_ids == [other.id]
    refute queued(file.storage_key)
  end

  test "tells the board the task is on, as an upload does, and only of a copy made", ctx do
    elsewhere = user_fixture() |> board_fixture()
    moved = elsewhere |> column_fixture() |> task_fixture()
    set_pending(ctx.source, [moved.id])
    subscribe(elsewhere.id)
    subscribe(ctx.board.id)

    put_limits(organization_quota_bytes: 1)
    assert {:error, :quota_exceeded} = Attachments.copy_rewrite_file(ctx.source, moved.id)
    refute_received {Attachments, :attachment_changed, _payload}

    put_limits(organization_quota_bytes: 1_000)
    assert {:ok, _copy} = Attachments.copy_rewrite_file(ctx.source, moved.id)
    assert_received {Attachments, :attachment_changed, payload}
    assert payload == %{task_id: moved.id, board_id: elsewhere.id}
    refute_received {Attachments, :attachment_changed, _payload}
  end

  test "dates a file Jira gave no time by when Stride copied it from Jira", ctx do
    file = source(ctx, [ctx.task.id], %{uploaded_at: nil, inserted_at: ~U[2026-02-01 08:00:00Z]})

    assert {:ok, %{inserted_at: ~N[2026-02-01 08:00:00]}} =
             Attachments.copy_rewrite_file(file, ctx.task.id)
  end

  test "a task no longer pending gets no second copy, and the new blob goes", ctx do
    # The same job run twice at once: both read the file while it was pending.
    # Another task still waits for it, so the file is there both times.
    file = source(ctx, [ctx.task.id, -1])
    assert_received {:storage_put, _source}
    assert {:ok, copy} = Attachments.copy_rewrite_file(file, ctx.task.id)
    assert_received {:storage_put, _copy}

    assert {:error, :already_copied} = Attachments.copy_rewrite_file(file, ctx.task.id)
    assert Repo.all(TaskAttachment) == [copy]
    assert Repo.reload!(file).pending_task_ids == [-1]
    assert_received {:storage_put, second}
    assert_received {:storage_deleted, ^second}
    refute queued(second)
  end

  test "a second copy of the last task at a full quota says it is copied, and refuses nothing",
       ctx do
    # Both read the file while it was pending; the first one filled the quota.
    attach_telemetry(@refused)
    put_limits(organization_quota_bytes: byte_size(@bytes))
    assert {:ok, copy} = Attachments.copy_rewrite_file(ctx.source, ctx.task.id)

    assert {:error, :already_copied} = Attachments.copy_rewrite_file(ctx.source, ctx.task.id)
    assert Repo.all(TaskAttachment) == [copy]
    refute_received {:telemetry_event, @refused, _measurements, _metadata}
  end

  test "a deleted task is taken out of the file", ctx do
    gone = -1
    file = source(ctx, [gone, ctx.task.id])

    assert {:error, :task_deleted} = Attachments.copy_rewrite_file(file, gone)
    assert Repo.reload!(file).pending_task_ids == [ctx.task.id]
  end

  describe "a stored file that cannot be read whole" do
    test "is retried when the store refuses it", ctx do
      Process.put(:on_stream, fn _key -> {:error, :unavailable} end)

      assert {:error, :storage_unavailable} =
               Attachments.copy_rewrite_file(ctx.source, ctx.task.id)

      nothing_copied(ctx)
    end

    test "is retried when the store fails partway, by a raise or an exit", ctx do
      for fail <- [fn -> raise File.Error, reason: :eio end, fn -> exit(:timeout) end] do
        stream(Stream.map(["The rate", :fail], &if(&1 == :fail, do: fail.(), else: &1)))

        assert {:error, :storage_unavailable} =
                 Attachments.copy_rewrite_file(ctx.source, ctx.task.id)
      end

      nothing_copied(ctx)
    end

    test "is never stored short, long or as other bytes", ctx do
      other = String.duplicate("x", byte_size(@bytes))

      for chunks <- [["The rate"], [@bytes, "!"], [other], []] do
        stream(chunks)

        assert {:error, :storage_unavailable} =
                 Attachments.copy_rewrite_file(ctx.source, ctx.task.id)
      end

      nothing_copied(ctx)
    end

    test "is read no further than its recorded size", ctx do
      test_pid = self()
      stream(Stream.map([@bytes, "!", "more"], &tap(&1, fn chunk -> send(test_pid, chunk) end)))

      assert {:error, :storage_unavailable} =
               Attachments.copy_rewrite_file(ctx.source, ctx.task.id)

      assert_received "!"
      refute_received "more"
    end
  end

  describe "a copy the board refuses" do
    test "is not made on a board whose plan has no attachments, and nothing is read", ctx do
      enforce_plans()
      test_pid = self()
      Process.put(:on_stream, fn _key -> send(test_pid, :streamed) end)

      assert {:error, {:plan_required, :attachments}} =
               Attachments.copy_rewrite_file(ctx.source, ctx.task.id)

      refute_received :streamed
      nothing_copied(ctx)
    end

    test "is not made past the quota, which the source is part of until its last copy", ctx do
      other = task_fixture(Repo.get!(Kanban.Columns.Column, ctx.task.column_id))
      set_pending(ctx.source, [ctx.task.id, other.id])
      size = byte_size(@bytes)

      # The first of two copies needs room beside the source.
      put_limits(organization_quota_bytes: size * 2 - 1)
      assert {:error, :quota_exceeded} = Attachments.copy_rewrite_file(ctx.source, ctx.task.id)
      assert Repo.all(TaskAttachment) == []

      # The last one takes the source's own: two files are left, as cited.
      put_limits(organization_quota_bytes: size * 2)
      assert {:ok, _copy} = Attachments.copy_rewrite_file(ctx.source, ctx.task.id)
      assert {:ok, _copy} = Attachments.copy_rewrite_file(ctx.source, other.id)
      refute Repo.reload(ctx.source)
    end

    test "is not made while the Organization is past its quota, the last one included", ctx do
      put_limits(organization_quota_bytes: byte_size(@bytes) - 1)
      assert {:error, :quota_exceeded} = Attachments.copy_rewrite_file(ctx.source, ctx.task.id)
      nothing_copied(ctx)
    end

    test "takes nothing from a source another quota counts", ctx do
      elsewhere = user_fixture() |> board_fixture() |> column_fixture() |> task_fixture()
      set_pending(ctx.source, [elsewhere.id])

      put_limits(organization_quota_bytes: byte_size(@bytes) - 1)
      assert {:error, :quota_exceeded} = Attachments.copy_rewrite_file(ctx.source, elsewhere.id)
      assert Repo.reload!(ctx.source).pending_task_ids == [elsewhere.id]
    end

    test "is not made on a task that holds its share of files", ctx do
      attachment_fixture(ctx.task)
      put_limits(max_files_per_task: 1)

      assert {:error, :too_many_files} = Attachments.copy_rewrite_file(ctx.source, ctx.task.id)
      assert Repo.reload!(ctx.source).pending_task_ids == [ctx.task.id]
    end
  end

  test "an uploader deleted meanwhile is retried, then the copy has none", ctx do
    {1, _} = from(u in User, where: u.id == ^ctx.author.id) |> Repo.delete_all()

    assert {:error, :not_found} = Attachments.copy_rewrite_file(ctx.source, ctx.task.id)

    assert {:ok, %{uploaded_by_id: nil}} =
             ctx.source |> Repo.reload!() |> Attachments.copy_rewrite_file(ctx.task.id)
  end

  describe "telemetry" do
    test "a copy emits uploaded with source :import and no user", ctx do
      attach_telemetry(@uploaded)
      {:ok, copy} = Attachments.copy_rewrite_file(ctx.source, ctx.task.id)

      assert_receive {:telemetry_event, @uploaded, %{count: 1, byte_size: size}, metadata}
      assert size == byte_size(@bytes)

      assert metadata == %{
               attachment_id: copy.id,
               task_id: ctx.task.id,
               comment_id: nil,
               board_id: ctx.board.id,
               source: :import
             }
    end

    test "a refused copy emits upload_refused with no user", ctx do
      attach_telemetry(@refused)
      put_limits(organization_quota_bytes: 1)
      {:error, :quota_exceeded} = Attachments.copy_rewrite_file(ctx.source, ctx.task.id)

      assert_receive {:telemetry_event, @refused, %{count: 1}, metadata}

      assert metadata == %{
               reason: :quota_exceeded,
               source: :import,
               task_id: ctx.task.id,
               board_id: ctx.board.id
             }
    end
  end
end
