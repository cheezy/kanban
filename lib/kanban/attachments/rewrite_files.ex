defmodule Kanban.Attachments.RewriteFiles do
  @moduledoc """
  Stores the source files of a Jira import's rewrites. Call it through
  `Kanban.Attachments.store_rewrite_file/3` only.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Attachments
  alias Kanban.Attachments.Pipeline
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.RewriteFile
  alias Kanban.Plans
  alias Kanban.Repo

  @typedoc """
  What Jira says of a source file: the attachment's id and its issue's key,
  the one comment that embeds it if any, the matched author's user id and the
  upload time. The Jira text is untrusted.
  """
  @type source :: %{
          required(:external_id) => String.t(),
          required(:external_key) => String.t(),
          optional(:comment_external_id) => String.t() | nil,
          optional(:uploaded_by_id) => integer() | nil,
          optional(:uploaded_at) => DateTime.t() | nil
        }

  @type error ::
          :not_found
          | :rewrite_closed
          | :unreadable
          | {:plan_required, :attachments}
          | Attachments.refusal()
          | Ecto.Changeset.t()

  @doc """
  Stores a source file for `rewrite`: a copy of one of its issues' Jira
  attachments, which the rewrite holds until its tasks exist
  (`Kanban.Imports.RewriteFile`). `source` is what Jira says of it
  (`t:source/0`).

  `upload` is as for `Kanban.Attachments.create_attachment/4`, and the file
  passes the same checks: the allow-list, the contents against the type
  (never the Jira name or content type alone), the size limit and the quota
  it counts against while it is held. There is no per-task count, because it
  is on no task yet.

  It takes no scope and checks no rights: the caller must be an import job
  whose import is already authorized (`Kanban.Imports.Policy`). Never call it
  from a request, or inside a transaction, which would keep the pending
  tombstone that protects the blob from being committed before the blob is.

  Errors are those of `Kanban.Attachments.create_attachment/4` without
  `:unauthorized` and `:too_many_files`, and `:rewrite_closed` once the
  rewrite's bundle is frozen (any status but `preparing`). `:not_found` means
  the rewrite or the uploader is gone. `:storage_unavailable`, also returned
  while another session has the rewrite, its board or the uploader locked,
  may be retried. A file the rewrite already holds is a changeset with an
  error on `:external_id`. A refused or failed store leaves no row.
  """
  @spec store(Rewrite.t(), Attachments.upload(), source()) ::
          {:ok, RewriteFile.t()} | {:error, error()}
  def store(%Rewrite{id: rewrite_id}, upload, source)
      when is_integer(rewrite_id) and is_map(source) do
    with {:ok, board_id} <- open_board_id(rewrite_id),
         :ok <- Plans.check_board(board_id, :attachments, surface: :context),
         {:ok, base} <- base(rewrite_id, source) do
      base
      |> Pipeline.create(board_id, upload, source: :rewrite)
      |> held_or_full(rewrite_id, source)
    end
  end

  def store(_rewrite, _upload, _source), do: {:error, :not_found}

  # Read again rather than taken from the caller's struct, and only these two
  # columns: a rewrite's bundle and draft can be large. The status is checked
  # once more under the row's lock, before the insert.
  defp open_board_id(rewrite_id) do
    from(r in Rewrite, where: r.id == ^rewrite_id, select: {r.board_id, r.status})
    |> Repo.one()
    |> case do
      nil ->
        {:error, :not_found}

      {board_id, status} ->
        if Rewrite.takes_files?(status), do: {:ok, board_id}, else: {:error, :rewrite_closed}
    end
  end

  # Another store of the same file may have finished first and taken the last
  # of the quota: the file is held then, and the quota says nothing about the
  # next one.
  defp held_or_full({:error, :quota_exceeded} = full, rewrite_id, source) do
    with {:ok, _still_new} <- base(rewrite_id, source), do: full
  end

  defp held_or_full(result, _rewrite_id, _source), do: result

  # A file the rewrite already holds is refused here, before the file is read:
  # left to the unique index at the insert, a retry would first be judged as a
  # new file, and refused for the quota its own first copy fills. The index
  # still settles two copies stored at the same time.
  defp base(rewrite_id, source) do
    %RewriteFile{rewrite_id: rewrite_id, uploaded_by_id: Map.get(source, :uploaded_by_id)}
    |> RewriteFile.source_changeset(Map.delete(source, :uploaded_by_id))
    |> Ecto.Changeset.unsafe_validate_unique([:rewrite_id, :external_id], Repo,
      error_key: :external_id
    )
    |> Ecto.Changeset.apply_action(:insert)
  end
end
