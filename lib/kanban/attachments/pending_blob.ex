defmodule Kanban.Attachments.PendingBlob do
  @moduledoc """
  The tombstone that covers a blob between its `Storage.put` and the commit
  of the row that names it (`Kanban.Attachments.BlobDeletion`).

  A caller that stores a blob for a new row:

    1. calls `park!/1` with the new key, outside any transaction, so the
       tombstone is committed before the blob exists. It falls due in an hour,
       longer than any realistic upload;
    2. puts the blob;
    3. inserts the row and calls `release/1` in one transaction, which rolls
       the insert back when the cleanup worker has already claimed the key;
    4. calls `discard/1` when the put or the transaction failed, or, for a put
       long enough to time out, `abandon/1`.

  A process or VM that dies anywhere in between leaves the tombstone, and
  `Kanban.Attachments.BlobCleanupWorker` removes the blob after the hour.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Attachments.BlobDeletion
  alias Kanban.Attachments.Storage
  alias Kanban.Repo

  # Longer than any realistic upload, so the cleanup worker never removes a
  # blob that is still being stored.
  @grace_seconds 3_600

  @doc "Parks the tombstone of `key`, due in an hour. Call it outside a transaction."
  @spec park!(Storage.key()) :: BlobDeletion.t()
  def park!(key) do
    delete_after = DateTime.add(DateTime.utc_now(), @grace_seconds, :second)

    %BlobDeletion{}
    |> BlobDeletion.changeset(%{storage_key: key, delete_after: delete_after})
    |> Repo.insert!()
  end

  @doc """
  Removes the parked tombstone of `key`, inside the transaction that inserts
  the row naming it. `{:error, :storage_unavailable}` means the cleanup worker
  has claimed the key: the caller rolls back.
  """
  # The row commits only if the upload's own pending tombstone is still
  # untouched. The cleanup worker raises a tombstone's attempts when it
  # claims the key, before it deletes the blob, so a claimed key means the
  # blob may already be gone: the insert is rolled back and the blob
  # discarded instead of committing a row with nothing behind it. A worker
  # claim in progress holds the tombstone's row lock, so this delete waits
  # for it.
  @spec release(Storage.key()) :: :ok | {:error, :storage_unavailable}
  def release(key) do
    query = from(d in BlobDeletion, where: d.storage_key == ^key and d.attempts == 0)

    case Repo.delete_all(query) do
      {0, _rows} -> {:error, :storage_unavailable}
      {_count, _rows} -> :ok
    end
  end

  @doc """
  Deletes the blob under `key`, which no row names, and then its tombstone.
  When the blob cannot be deleted the tombstone stays, and the cleanup worker
  removes the blob after the grace period.
  """
  @spec discard(Storage.key()) :: :ok
  def discard(key) do
    case Storage.delete(key) do
      :ok -> delete_tombstone(key)
      {:error, _reason} -> :kept
    end

    :ok
  end

  @doc """
  Gives up the blob under `key` after a put that failed or timed out: deletes
  what is there now and keeps the tombstone, because a store that timed out
  may still finish the put. The cleanup worker deletes the key again after
  the grace period.
  """
  @spec abandon(Storage.key()) :: :ok
  def abandon(key) do
    _deleted_or_refused = Storage.delete(key)
    :ok
  end

  defp delete_tombstone(key) do
    query = from(d in BlobDeletion, where: d.storage_key == ^key)
    Repo.delete_all(query)
  end
end
