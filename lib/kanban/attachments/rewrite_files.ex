defmodule Kanban.Attachments.RewriteFiles do
  @moduledoc """
  Stores the source files of a Jira import's rewrites, for
  `Kanban.Attachments.store_rewrite_file/3`, whose documentation describes
  the checks and the errors. Call it through `Kanban.Attachments` only.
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

  @doc "See `Kanban.Attachments.store_rewrite_file/3`."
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
