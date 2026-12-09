defmodule Kanban.Workspaces.Export.Writer.HoldFiles do
  @moduledoc """
  The rows of a legal hold's two export files (W2883,
  `docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` sections 8 and 11.2), read
  by `Kanban.Workspaces.Export.Writer` inside its snapshot transaction.

    * `legal_hold.json` holds this hold only, with its release requests and
      their notes (`hold_row/2`). The hold's reason is never selected, so it
      is never decrypted, and no other hold is read.
    * `legal_hold_revisions.json` holds the revisions on the exported boards
      that were kept for this hold (`revisions_query/2`). `hold_ids` is never
      selected, so no other hold's id leaves in the archive.

  `write/4` writes both through the Writer's own row helpers. The rows go
  through `Kanban.Workspaces.Export.Serializer`'s field
  allow-lists as every other entity does. Nothing here checks who is asking:
  the Writer runs for an export row only an org-admin's request created.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.LegalHolds.LegalHold
  alias Kanban.LegalHolds.ReleaseRequest
  alias Kanban.LegalHolds.Revision
  alias Kanban.Repo
  alias Kanban.Workspaces.Export.Serializer
  alias Kanban.Workspaces.Export.Writer
  alias Kanban.Workspaces.Workspace

  @doc """
  Inside the Writer's snapshot transaction: for a hold's export job, writes
  `legal_hold.json` and `legal_hold_revisions.json` and returns their counts
  and `user_ids` with the users they name added; for an ordinary export,
  nothing. A hold the workspace's Organization does not have rolls the
  snapshot back as `:export_failed`.
  """
  @spec write(String.t(), {Workspace.t(), map()}, [pos_integer()], MapSet.t()) ::
          {%{atom() => non_neg_integer()}, MapSet.t()}
  def write(_tmp_dir, {_workspace, %{legal_hold_id: nil}}, _board_ids, user_ids),
    do: {%{}, user_ids}

  def write(tmp_dir, {workspace, %{legal_hold_id: hold_id}}, board_ids, user_ids) do
    case hold_row(hold_id, workspace.organization_id) do
      nil ->
        Repo.rollback(:export_failed)

      hold ->
        Writer.write_rows!(tmp_dir, :legal_hold, [hold])
        user_ids = hold |> user_ids() |> Enum.reduce(user_ids, &MapSet.put(&2, &1))
        {count, user_ids} = write_revisions(tmp_dir, hold_id, board_ids, user_ids)
        {%{legal_hold: 1, legal_hold_revisions: count}, user_ids}
    end
  end

  defp write_revisions(tmp_dir, hold_id, board_ids, user_ids) do
    path = Path.join(tmp_dir, Serializer.file_name(:legal_hold_revisions))

    Writer.open_array!(path, fn io ->
      hold_id
      |> revisions_query(board_ids)
      |> Repo.stream(max_rows: Writer.max_rows())
      |> Enum.reduce({0, user_ids}, fn row, {count, ids} ->
        Writer.write_row!(io, :legal_hold_revisions, row, count)
        {count + 1, MapSet.put(ids, row.changed_by_id)}
      end)
    end)
  end

  @doc """
  The hold `hold_id` of the Organization `organization_id`, without its
  reason, with its release requests oldest first under `:release_requests`,
  or nil when the Organization has no such hold (or `organization_id` is nil,
  as for a personal workspace).
  """
  @spec hold_row(pos_integer(), pos_integer() | nil) :: map() | nil
  def hold_row(_hold_id, nil), do: nil

  def hold_row(hold_id, organization_id) when is_integer(hold_id) do
    fields = LegalHold.__schema__(:fields) -- [:reason]

    from(h in LegalHold,
      where: h.id == ^hold_id and h.organization_id == ^organization_id,
      select: struct(h, ^fields)
    )
    |> Repo.one()
    |> with_requests()
  end

  defp with_requests(nil), do: nil

  defp with_requests(%LegalHold{} = hold) do
    requests =
      from(r in ReleaseRequest,
        where: r.legal_hold_id == ^hold.id,
        order_by: [asc: r.requested_at, asc: r.id]
      )
      |> Repo.all()

    hold |> Map.from_struct() |> Map.put(:release_requests, requests)
  end

  @doc """
  The revisions kept for `hold_id` on `board_ids`, oldest first, as maps of
  the archive's allow-listed fields only — never `hold_ids`. For
  `Repo.stream/2`.
  """
  @spec revisions_query(pos_integer(), [pos_integer()]) :: Ecto.Query.t()
  def revisions_query(hold_id, board_ids) when is_integer(hold_id) and is_list(board_ids) do
    fields = Serializer.fields(:legal_hold_revisions)

    from(r in Revision,
      where: r.board_id in ^board_ids,
      where: fragment("? @> ?::bigint[]", r.hold_ids, ^[hold_id]),
      order_by: r.id,
      select: map(r, ^fields)
    )
  end

  @doc """
  The users a hold row names — who placed it and who asked for or cancelled
  each release — so the archive's `users.json` can say who they are.
  """
  @spec user_ids(map()) :: [pos_integer() | nil]
  def user_ids(%{placed_by_id: placed_by_id, release_requests: requests}) do
    [placed_by_id | Enum.flat_map(requests, &[&1.requested_by_id, &1.cancelled_by_id])]
  end
end
