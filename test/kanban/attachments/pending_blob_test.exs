defmodule Kanban.Attachments.PendingBlobTest do
  # The storage adapter is global state.
  use Kanban.DataCase, async: false

  import Ecto.Query
  import Kanban.AttachmentHookStorage, only: [use_hook_storage: 0]
  import Kanban.RunArchiveFixtures, only: [archive_storage: 1]

  alias Kanban.Attachments.BlobDeletion
  alias Kanban.Attachments.PendingBlob
  alias Kanban.Attachments.Storage

  @moduletag :tmp_dir

  setup :archive_storage

  setup do
    use_hook_storage()
    %{key: "imports/1/#{Ecto.UUID.generate()}"}
  end

  defp tombstone(key), do: Repo.get_by(BlobDeletion, storage_key: key)

  test "park!/1 queues the key for removal in an hour", %{key: key} do
    assert %BlobDeletion{storage_key: ^key, attempts: 0} = PendingBlob.park!(key)

    seconds = DateTime.diff(tombstone(key).delete_after, DateTime.utc_now(), :second)
    assert_in_delta seconds, 3_600, 5
  end

  test "release/1 removes the tombstone of that key only", %{key: key} do
    PendingBlob.park!(key)
    PendingBlob.park!(key <> "-other")

    assert PendingBlob.release(key) == :ok

    assert tombstone(key) == nil
    assert tombstone(key <> "-other")
  end

  test "release/1 refuses a key the cleanup worker claimed, and one never parked", %{key: key} do
    PendingBlob.park!(key)
    BlobDeletion |> where([d], d.storage_key == ^key) |> Repo.update_all(set: [attempts: 1])

    assert PendingBlob.release(key) == {:error, :storage_unavailable}
    assert tombstone(key)
    assert PendingBlob.release("imports/1/never") == {:error, :storage_unavailable}
  end

  test "discard/1 deletes the blob, then its tombstone", %{key: key} do
    PendingBlob.park!(key)
    :ok = Storage.put(key, {:binary, "bytes"})

    assert PendingBlob.discard(key) == :ok

    assert Storage.exists(key) == {:ok, false}
    assert tombstone(key) == nil
  end

  test "discard/1 keeps the tombstone when the blob cannot be deleted", %{key: key} do
    PendingBlob.park!(key)
    Process.put(:delete_result, {:error, :storage_unavailable})

    assert PendingBlob.discard(key) == :ok

    assert tombstone(key)
  end

  test "abandon/1 deletes what is there and keeps the tombstone for what may follow", %{key: key} do
    PendingBlob.park!(key)
    :ok = Storage.put(key, {:binary, "bytes"})

    assert PendingBlob.abandon(key) == :ok

    assert Storage.exists(key) == {:ok, false}
    assert %BlobDeletion{attempts: 0} = tombstone(key)

    Process.put(:delete_result, {:error, :storage_unavailable})
    assert PendingBlob.abandon(key) == :ok
    assert tombstone(key)
  end
end
