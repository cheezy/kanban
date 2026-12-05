defmodule Kanban.Organizations.CodeDiffPolicy do
  @moduledoc """
  The `refuse_code_diffs` Organization security policy (W2991): when an
  org-admin turns it on, Stride stores no code diff (`changed_files`) for any
  board in the Organization's workspaces, not even for a task waiting for a
  human review.

    * `Kanban.Tasks.Lifecycle.update_changed_files/2` discards every upload to
      such a board (`refusing_column_ids_query/0` is one guard of its
      `UPDATE`), with the same `discarded: true` response as a task that needs
      no review.
    * Turning the policy on clears the diffs already stored on the
      Organization's boards, including those of tasks in Review
      (`clear_organization_diffs/1`), inside the transaction that saves the
      policy (`Kanban.Organizations.SecurityPolicies.update_policy/2`).
    * The review views and the missing-diff audit read
      `refuses_code_diffs?/1` and `refusing_board_ids/1`, so a diff that is
      absent on purpose is explained instead of reported as lost.

  A board in a personal workspace belongs to no Organization, so the policy
  never applies to it. A board moved into a refusing Organization has its
  diffs cleared as it moves (`Kanban.Workspaces.BoardMoves`). Turning the policy off restores nothing: later uploads
  are stored again.

  ## Ordering against a concurrent upload

  An upload takes a `FOR SHARE` lock on its board row and then on the
  board's Organization row (`lock_organization_for_upload/1`) before its
  `UPDATE`. Turning the policy on takes a `FOR UPDATE` lock on the
  Organization row (`lock_organization/1`) before it clears, and moving a
  board takes a `FOR UPDATE` lock on the board row before it clears a board
  moved into a refusing Organization (`clear_board_diffs_if_refused/1`). An
  upload either commits before the clear, which then removes it, or waits
  and, with a new statement snapshot, sees the policy on and stores nothing.

  ## Diffs deleted, then the policy turned off

  Turning the policy off restores nothing, so a task still in Review keeps an
  empty diff. Each clear stamps `code_diffs_cleared_at` on the policy, and
  `removed_by_policy?/2` reads it so the review view and the missing-diff
  scan do not call such a diff lost in transit.
  """

  import Ecto.Query, warn: false

  alias Kanban.Boards.Board
  alias Kanban.Columns.Column
  alias Kanban.Organizations.Organization
  alias Kanban.Organizations.SecurityPolicy
  alias Kanban.Repo
  alias Kanban.Tasks.Task
  alias Kanban.Workspaces.Workspace

  @doc """
  The ids of the boards whose Organization refuses code diffs, as a query.
  A board in a personal workspace (no Organization) is never among them.
  """
  @spec refusing_board_ids_query() :: Ecto.Query.t()
  def refusing_board_ids_query do
    from(b in Board,
      join: w in Workspace,
      on: w.id == b.workspace_id,
      join: p in SecurityPolicy,
      on: p.organization_id == w.organization_id,
      where: p.refuse_code_diffs,
      select: b.id
    )
  end

  @doc """
  The ids of the columns on boards whose Organization refuses code diffs, as
  a query, for a guard in an `UPDATE` on tasks.
  """
  @spec refusing_column_ids_query() :: Ecto.Query.t()
  def refusing_column_ids_query do
    from(c in Column,
      where: c.board_id in subquery(refusing_board_ids_query()),
      select: c.id
    )
  end

  @doc """
  True when the board with `board_id` belongs to an Organization whose policy
  refuses code diffs. False for `nil`, a personal board, an Organization with
  no policy row and an Organization with the policy off.
  """
  @spec refuses_code_diffs?(integer() | nil) :: boolean()
  def refuses_code_diffs?(nil), do: false

  def refuses_code_diffs?(board_id) when is_integer(board_id) do
    refusing_board_ids_query()
    |> where([b], b.id == ^board_id)
    |> Repo.exists?()
  end

  @doc """
  The ids among `board_ids` whose Organization refuses code diffs, as a
  `MapSet`, in one query.
  """
  @spec refusing_board_ids([integer()]) :: MapSet.t(integer())
  def refusing_board_ids([]), do: MapSet.new()

  def refusing_board_ids(board_ids) when is_list(board_ids) do
    refusing_board_ids_query()
    |> where([b], b.id in ^Enum.uniq(board_ids))
    |> Repo.all()
    |> MapSet.new()
  end

  @doc """
  Locks, `FOR SHARE`, the board holding the task with `task_id` and then its
  Organization row, so an upload is ordered against turning the policy on and
  against moving the board into a refusing Organization (see the moduledoc).
  Locks only the board for a task on a personal board, and nothing for a
  missing task. Must run inside a transaction.
  """
  @spec lock_organization_for_upload(integer()) :: :ok
  def lock_organization_for_upload(task_id) when is_integer(task_id) do
    from(t in Task,
      join: c in Column,
      on: c.id == t.column_id,
      where: t.id == ^task_id,
      select: c.board_id
    )
    |> Repo.one()
    |> lock_board_and_organization()
  end

  defp lock_board_and_organization(nil), do: :ok

  defp lock_board_and_organization(board_id) do
    from(b in Board, where: b.id == ^board_id, select: b.id, lock: "FOR SHARE")
    |> Repo.one()

    from(b in Board,
      join: w in Workspace,
      on: w.id == b.workspace_id,
      where: b.id == ^board_id and not is_nil(w.organization_id),
      select: w.organization_id
    )
    |> Repo.one()
    |> lock_organization_row(:share)
  end

  @doc """
  Locks, `FOR UPDATE`, the Organization row with `organization_id`, so no
  upload to its boards runs while the policy is turned on. Must run inside a
  transaction.
  """
  @spec lock_organization(integer()) :: :ok
  def lock_organization(organization_id) when is_integer(organization_id),
    do: lock_organization_row(organization_id, :update)

  defp lock_organization_row(nil, _mode), do: :ok

  defp lock_organization_row(organization_id, :share) do
    from(o in Organization, where: o.id == ^organization_id, select: o.id, lock: "FOR SHARE")
    |> Repo.one()

    :ok
  end

  defp lock_organization_row(organization_id, :update) do
    from(o in Organization, where: o.id == ^organization_id, select: o.id, lock: "FOR UPDATE")
    |> Repo.one()

    :ok
  end

  @doc """
  Clears `changed_files` on every task on the boards of the Organization with
  `organization_id`, whatever its column or review state, and returns how
  many tasks it cleared. A `NULL` or empty diff is left alone. Never reads
  the diffs it clears. When it clears any, it stamps the policy's
  `code_diffs_cleared_at` (`diffs_cleared_at_by_board/1`).
  """
  @spec clear_organization_diffs(integer()) :: non_neg_integer()
  def clear_organization_diffs(organization_id) when is_integer(organization_id) do
    from(c in Column,
      join: b in Board,
      on: b.id == c.board_id,
      join: w in Workspace,
      on: w.id == b.workspace_id,
      where: w.organization_id == ^organization_id,
      select: c.id
    )
    |> clear_diffs_in_columns(organization_id)
  end

  @doc """
  Clears the diffs on the board with `board_id` when its Organization refuses
  code diffs, for a board just moved into such an Organization, whose diffs
  turning the policy on never saw. Returns how many tasks it cleared; `0` for
  a board whose Organization stores diffs, or that has none. Must run inside
  the transaction that moves the board.
  """
  @spec clear_board_diffs_if_refused(integer()) :: non_neg_integer()
  def clear_board_diffs_if_refused(board_id) when is_integer(board_id) do
    from(b in Board,
      join: w in Workspace,
      on: w.id == b.workspace_id,
      join: p in SecurityPolicy,
      on: p.organization_id == w.organization_id,
      where: b.id == ^board_id and p.refuse_code_diffs,
      select: w.organization_id
    )
    |> Repo.one()
    |> clear_refused_board(board_id)
  end

  defp clear_refused_board(nil, _board_id), do: 0

  defp clear_refused_board(organization_id, board_id) do
    from(c in Column, where: c.board_id == ^board_id, select: c.id)
    |> clear_diffs_in_columns(organization_id)
  end

  defp clear_diffs_in_columns(column_ids_query, organization_id) do
    {count, _} =
      from(t in Task,
        where: t.column_id in subquery(column_ids_query),
        where: not is_nil(t.changed_files) and fragment("? <> '[]'::jsonb", t.changed_files)
      )
      |> Repo.update_all(set: [changed_files: []])

    stamp_cleared(count, organization_id)
  end

  defp stamp_cleared(0, _organization_id), do: 0

  defp stamp_cleared(count, organization_id) do
    from(p in SecurityPolicy, where: p.organization_id == ^organization_id)
    |> Repo.update_all(set: [code_diffs_cleared_at: DateTime.utc_now(:second)])

    count
  end

  @doc """
  When the policy last deleted stored diffs, per board, for those among
  `board_ids` whose Organization's policy ever did, in one query. Boards
  with no such time are left out.
  """
  @spec diffs_cleared_at_by_board([integer()]) :: %{integer() => DateTime.t()}
  def diffs_cleared_at_by_board([]), do: %{}

  def diffs_cleared_at_by_board(board_ids) when is_list(board_ids) do
    from(b in Board,
      join: w in Workspace,
      on: w.id == b.workspace_id,
      join: p in SecurityPolicy,
      on: p.organization_id == w.organization_id,
      where: b.id in ^Enum.uniq(board_ids) and not is_nil(p.code_diffs_cleared_at),
      select: {b.id, p.code_diffs_cleared_at}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  True when the task entered Review (`review_requested_at`) no later than
  its board's Organization last deleted stored diffs, so an empty diff on it
  may have been deleted by the policy rather than lost in transit.
  `cleared_at_by_board` comes from `diffs_cleared_at_by_board/1`. Pure.
  """
  @spec removed_by_policy?(map(), %{integer() => DateTime.t()}) :: boolean()
  def removed_by_policy?(
        %{review_requested_at: %DateTime{} = entered, column: %{board_id: board_id}},
        cleared_at_by_board
      ) do
    case Map.fetch(cleared_at_by_board, board_id) do
      {:ok, cleared_at} -> DateTime.compare(entered, cleared_at) != :gt
      :error -> false
    end
  end

  def removed_by_policy?(_task, _cleared_at_by_board), do: false

  @doc """
  Returns `task` with its `changed_files` read again from the database when
  the policy may have deleted them after the task was loaded
  (`removed_by_policy?/2`), so a view loaded before the policy was turned on
  and off again never shows the deleted diff from memory. Any other task is
  returned unchanged, with no query. `cleared_at_by_board` comes from
  `diffs_cleared_at_by_board/1`; the one-argument form reads it for the
  task's own board.
  """
  @spec refresh_cleared_diff(map()) :: map()
  def refresh_cleared_diff(%{column: %{board_id: board_id}} = task) when is_integer(board_id),
    do: refresh_cleared_diff(task, diffs_cleared_at_by_board([board_id]))

  def refresh_cleared_diff(task), do: task

  @spec refresh_cleared_diff(map(), %{integer() => DateTime.t()}) :: map()
  def refresh_cleared_diff(%{id: id} = task, cleared_at_by_board) do
    if removed_by_policy?(task, cleared_at_by_board) do
      stored = from(t in Task, where: t.id == ^id, select: t.changed_files) |> Repo.one()
      %{task | changed_files: stored || []}
    else
      task
    end
  end

  @doc """
  The ids of the tasks that entered Review no later than their
  Organization's policy last deleted stored diffs (`removed_by_policy?/2`),
  as a query, so the missing-diff scan does not report a diff the policy
  deleted as lost.
  """
  @spec removed_by_policy_task_ids_query() :: Ecto.Query.t()
  def removed_by_policy_task_ids_query do
    from(t in Task,
      join: c in Column,
      on: c.id == t.column_id,
      join: b in Board,
      on: b.id == c.board_id,
      join: w in Workspace,
      on: w.id == b.workspace_id,
      join: p in SecurityPolicy,
      on: p.organization_id == w.organization_id,
      where: not is_nil(p.code_diffs_cleared_at),
      where: t.review_requested_at <= p.code_diffs_cleared_at,
      select: t.id
    )
  end
end
