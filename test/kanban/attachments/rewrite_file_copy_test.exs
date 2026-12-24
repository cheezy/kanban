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
  alias Kanban.Attachments.Storage.Local
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Imports.RewriteFile
  alias Kanban.Workspaces.Workspace

  @uploaded [:kanban, :attachment, :uploaded]
  @refused [:kanban, :attachment, :upload_refused]
  @feature_refused [:kanban, :plan, :feature_refused]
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

  # Runs `fun` once, when the next file has been put in storage and its row is
  # not written yet: what another job does meanwhile.
  defp meanwhile(fun) do
    Process.put(:on_put, fn key, bytes, opts ->
      Process.delete(:on_put)
      result = Local.put(key, bytes, opts)
      fun.()
      result
    end)
  end

  defp copied_meanwhile(file, task) do
    meanwhile(fn -> assert {:ok, _copy} = Attachments.copy_rewrite_file(file, task.id) end)
  end

  # From now on, `Process.put(:after_query, {n, fun})` runs `fun` once, right
  # after the test's `n`th query.
  defp count_queries do
    id = "rewrite-file-copy-queries-#{System.unique_integer([:positive])}"
    :ok = :telemetry.attach(id, [:kanban, :repo, :query], &__MODULE__.count_query/4, self())
    on_exit(fn -> :telemetry.detach(id) end)
  end

  @doc false
  def count_query(_event, _measurements, _metadata, test_pid) do
    if self() == test_pid, do: run_after_query(Process.delete(:after_query))
  end

  defp run_after_query(nil), do: :ok
  defp run_after_query({1, fun}), do: fun.()
  defp run_after_query({n, fun}), do: Process.put(:after_query, {n - 1, fun})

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
    copied_meanwhile(file, ctx.task)

    assert {:error, :already_copied} = Attachments.copy_rewrite_file(file, ctx.task.id)
    assert [%TaskAttachment{storage_key: kept}] = Repo.all(TaskAttachment)
    assert Repo.reload!(file).pending_task_ids == [-1]
    assert_received {:storage_deleted, discarded}
    assert discarded != kept
    refute queued(discarded)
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

  describe "a second copy of a file already on its task" do
    # Both copies read the file while it was pending: `file` is stale after the
    # first one.
    setup do
      attach_telemetry(@refused)
      :ok
    end

    test "is copied, not refused, when the first one filled the task", ctx do
      # Another task still waits for the file, so it is there both times.
      file = source(ctx, [ctx.task.id, -1])
      put_limits(max_files_per_task: 1)
      assert {:ok, copy} = Attachments.copy_rewrite_file(file, ctx.task.id)

      assert {:error, :already_copied} = Attachments.copy_rewrite_file(file, ctx.task.id)
      assert Repo.all(TaskAttachment) == [copy]
      assert Repo.reload!(file).pending_task_ids == [-1]
      refute_received {:telemetry_event, @refused, _measurements, _metadata}
    end

    test "is copied when the first one filled the task and deleted the source", ctx do
      put_limits(max_files_per_task: 1)
      assert {:ok, copy} = Attachments.copy_rewrite_file(ctx.source, ctx.task.id)
      refute Repo.reload(ctx.source)

      assert {:error, :already_copied} = Attachments.copy_rewrite_file(ctx.source, ctx.task.id)
      assert Repo.all(TaskAttachment) == [copy]
      refute_received {:telemetry_event, @refused, _measurements, _metadata}
    end

    test "is copied when the first one fills the task while this one is stored", ctx do
      put_limits(max_files_per_task: 1)

      # The first copy commits after this one's checks before the store, so
      # only the count inside the insert transaction finds the task full.
      copied_meanwhile(ctx.source, ctx.task)

      assert {:error, :already_copied} = Attachments.copy_rewrite_file(ctx.source, ctx.task.id)
      assert [%TaskAttachment{storage_key: kept}] = Repo.all(TaskAttachment)
      assert_received {:storage_deleted, discarded}
      assert discarded != kept
      refute queued(discarded)
      refute_received {:telemetry_event, @refused, _measurements, _metadata}
    end

    test "is copied also when the Organization is past its quota by now", ctx do
      file = source(ctx, [ctx.task.id, -1])
      assert {:ok, copy} = Attachments.copy_rewrite_file(file, ctx.task.id)
      put_limits(organization_quota_bytes: 1)

      assert {:error, :already_copied} = Attachments.copy_rewrite_file(file, ctx.task.id)
      assert Repo.all(TaskAttachment) == [copy]
      refute_received {:telemetry_event, @refused, _measurements, _metadata}
    end

    test "is copied when the source's stored file is cleaned up by now", ctx do
      assert {:ok, copy} = Attachments.copy_rewrite_file(ctx.source, ctx.task.id)
      :ok = Storage.delete(ctx.source.storage_key)

      assert {:error, :already_copied} = Attachments.copy_rewrite_file(ctx.source, ctx.task.id)
      assert Repo.all(TaskAttachment) == [copy]
    end

    test "is copied when the source's stored file goes just before it is read", ctx do
      Process.put(:on_stream, fn _key ->
        Process.delete(:on_stream)
        assert {:ok, _copy} = Attachments.copy_rewrite_file(ctx.source, ctx.task.id)
        {:error, :not_found}
      end)

      assert {:error, :already_copied} = Attachments.copy_rewrite_file(ctx.source, ctx.task.id)
      assert Repo.aggregate(TaskAttachment, :count) == 1
    end

    test "is copied, and no plan refusal, when the board lost its plan by now", ctx do
      assert {:ok, copy} = Attachments.copy_rewrite_file(ctx.source, ctx.task.id)
      attach_telemetry(@feature_refused)
      enforce_plans()

      assert {:error, :already_copied} = Attachments.copy_rewrite_file(ctx.source, ctx.task.id)
      assert Repo.all(TaskAttachment) == [copy]
      refute_received {:telemetry_event, @feature_refused, _measurements, _metadata}
    end

    test "is copied, and no refusal, when the store fails while the first one commits", ctx do
      Process.put(:on_put, fn _key, _bytes, _opts ->
        Process.delete(:on_put)
        assert {:ok, _copy} = Attachments.copy_rewrite_file(ctx.source, ctx.task.id)
        {:error, :unavailable}
      end)

      assert {:error, :already_copied} = Attachments.copy_rewrite_file(ctx.source, ctx.task.id)
      assert Repo.aggregate(TaskAttachment, :count) == 1
      refute_received {:telemetry_event, @refused, _measurements, _metadata}
    end
  end

  test "a copy with room is not refused, whenever the file's other copy commits", ctx do
    attach_telemetry(@refused)
    other = task_fixture(Repo.get!(Kanban.Columns.Column, ctx.task.column_id))
    Repo.delete!(ctx.source)
    # Room for the source and one copy of it. The last copy takes the source's.
    put_limits(organization_quota_bytes: byte_size(@bytes) * 2)

    count_queries()

    # The other copy commits after any query this one makes before the store,
    # or else while it is stored.
    for n <- 1..12 do
      file = source(ctx, [ctx.task.id, other.id])

      copy_other = fn ->
        Process.delete(:on_put)
        send(self(), {:other_copy, Attachments.copy_rewrite_file(file, other.id)})
      end

      meanwhile(fn -> if Process.delete(:after_query), do: copy_other.() end)
      Process.put(:after_query, {n, copy_other})

      result = Attachments.copy_rewrite_file(file, ctx.task.id)
      assert match?({:ok, _copy}, result), "after query #{n}: #{inspect(result)}"
      assert_received {:other_copy, {:ok, _copy}}
      refute Repo.reload(file)
      Repo.delete_all(TaskAttachment)
    end

    refute_received {:telemetry_event, @refused, _measurements, _metadata}
  end

  test "a store that fails for a file still pending is refused, and retried", ctx do
    attach_telemetry(@refused)
    Process.put(:on_put, fn _key, _bytes, _opts -> {:error, :unavailable} end)

    assert {:error, :storage_unavailable} = Attachments.copy_rewrite_file(ctx.source, ctx.task.id)
    nothing_copied(ctx)
    assert_received {:telemetry_event, @refused, %{count: 1}, %{reason: :storage_unavailable}}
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
      attach_telemetry(@refused)
      attachment_fixture(ctx.task)
      put_limits(max_files_per_task: 1)

      assert {:error, :too_many_files} = Attachments.copy_rewrite_file(ctx.source, ctx.task.id)
      assert Repo.reload!(ctx.source).pending_task_ids == [ctx.task.id]
      assert_received {:telemetry_event, @refused, %{count: 1}, %{reason: :too_many_files}}
    end

    test "is not made on a task another file fills while this one is stored", ctx do
      put_limits(max_files_per_task: 1)
      other = source(ctx, [ctx.task.id])

      meanwhile(fn ->
        assert {:ok, _copy} = Attachments.copy_rewrite_file(other, ctx.task.id)
      end)

      assert {:error, :too_many_files} = Attachments.copy_rewrite_file(ctx.source, ctx.task.id)
      assert Repo.aggregate(TaskAttachment, :count) == 1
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
