defmodule Kanban.Tasks.ClaimRelease do
  @moduledoc """
  Returns a user's claimed tasks to the Ready column when they lose the
  ability to work them: a board removal or a downgrade that ends their write
  access (`Kanban.Boards.MembershipChanges`), leaving a workspace or an
  Organization (`Kanban.Workspaces.MembershipCascade`), and deleting their own
  account (`Kanban.Accounts.AccountDeletion`), all decided 2026-10-20.

  A claimed task is one the user holds in progress through a claim that has
  not been completed: `status` `:in_progress`, `claimed_at` set and
  `completed_at` empty, unarchived. Without this it would stay in Doing,
  assigned to nobody once the caller clears the assignee, and neither its
  board's owner nor an agent could unclaim or claim it until the claim
  expired. Each one is moved as `Kanban.Tasks.unclaim_task/3` moves it:
  unclaimed and unassigned, with `claimed_by_agent`, `last_signal_at` and the
  agent's wait for its user (`Kanban.AgentActivity.UserWait`) cleared, at the end
  of its board's Ready column, with the move recorded in its task history. A completion a review refused is cleared too
  (`Kanban.Tasks.Reopening.give_up/1`). The status differs in one case: it is
  always `:open` here, where an unclaim writes `:blocked` while a task it depends
  on is unfinished. The claim query checks the dependencies itself, so such an
  open task still cannot be claimed.
  A task on a board with no Ready column is left where it is, for the caller
  to unassign.

  Run it inside the caller's transaction, before the caller clears the user's
  remaining assignments. Every caller broadcasts
  `{Kanban.Boards, :members_changed, board_id}` after commit, which makes open
  board pages reload their tasks. For each released task it re-places the parent
  goal, as an unclaim does
  (`Kanban.Tasks.LockedGoalPlacement.place_after_release/1`), which announces a
  goal that moves, and sends one `:release` agent event
  (`Kanban.Tasks.Broadcaster.broadcast_agent_event/3`), so `/agents` and the
  `me:agents` channel stop showing the agent as working. Both are passed to
  `Kanban.Telemetry.AfterCommit.defer/2`, so they wait for the commit when the
  caller wraps its transaction in `AfterCommit.after_commit/1`. No
  `task_unclaimed` notification or webhook is emitted, because the user did
  not unclaim.
  """

  import Ecto.Query, warn: false

  alias Kanban.AgentActivity.UserWait
  alias Kanban.Columns
  alias Kanban.Push.GoalProgressQueue
  alias Kanban.Repo
  alias Kanban.Tasks.Broadcaster
  alias Kanban.Tasks.ColumnLocks
  alias Kanban.Tasks.History
  alias Kanban.Tasks.LockedGoalPlacement
  alias Kanban.Tasks.Positioning
  alias Kanban.Tasks.Reopening
  alias Kanban.Tasks.Task
  alias Kanban.Telemetry.AfterCommit

  @doc """
  Releases `user_id`'s claimed tasks on the boards named by `boards`: a list
  of board ids, a query selecting board ids, or `:all` for every board.

  Returns the released tasks, in id order.

  ## Examples

      iex> release(user.id, [board.id])
      [%Task{status: :open, assigned_to_id: nil}]

  """
  @spec release(integer(), [integer()] | Ecto.Query.t() | :all) :: [Task.t()]
  def release(_user_id, []), do: []

  def release(user_id, boards) when is_integer(user_id) do
    claimed = user_id |> claimed_query() |> on_boards(boards) |> Repo.all()
    ready_columns = lock_ready_columns(claimed)

    Enum.flat_map(claimed, &release_task(&1, ready_columns))
  end

  # All of them up front, in id order: two people with claimed tasks on the
  # same boards could otherwise each hold the column the other needs next.
  defp lock_ready_columns(claimed) do
    ready_columns =
      claimed
      |> Enum.map(fn {_task, column} -> column.board_id end)
      |> Enum.uniq()
      |> Map.new(&{&1, ready_column(&1)})

    ColumnLocks.lock(for %{id: id} <- Map.values(ready_columns), do: id)
    ready_columns
  end

  defp claimed_query(user_id) do
    from(t in Task,
      join: c in assoc(t, :column),
      as: :column,
      where: t.assigned_to_id == ^user_id and t.status == :in_progress,
      where: not is_nil(t.claimed_at) and is_nil(t.completed_at) and is_nil(t.archived_at),
      order_by: t.id,
      select: {t, c}
    )
  end

  defp on_boards(query, :all), do: query

  defp on_boards(query, board_ids) when is_list(board_ids),
    do: where(query, [column: c], c.board_id in ^board_ids)

  defp on_boards(query, %Ecto.Query{} = board_ids),
    do: where(query, [column: c], c.board_id in subquery(board_ids))

  defp release_task({task, column}, ready_columns) do
    case ready_columns[column.board_id] do
      nil -> []
      ready -> [move_to_ready(task, column, ready)]
    end
  end

  # The board's Ready column, matched as `Kanban.Columns.named?/2` matches a
  # name (case and surrounding whitespace ignored), as the unclaim path finds it.
  defp ready_column(board_id), do: Columns.get_column_by_name(board_id, "Ready")

  # The move back to Ready is recorded, as an unclaim records it and as the
  # claim recorded the move to Doing.
  defp move_to_ready(task, column, ready) do
    released =
      task
      |> Ecto.Changeset.change(Reopening.give_up(task))
      |> Ecto.Changeset.change(%{
        status: :open,
        claimed_at: nil,
        claim_expires_at: nil,
        claimed_by_agent: nil,
        last_signal_at: nil,
        assigned_to_id: nil,
        column_id: ready.id,
        position: Positioning.get_next_position_locked(ready)
      })
      |> UserWait.clear()
      |> Repo.update!()

    History.record_move(released, column, ready)

    # `task` is the row before the release cleared it, so the event names the
    # agent that held the claim.
    AfterCommit.defer(fn ->
      LockedGoalPlacement.place_after_release(released)
      Broadcaster.broadcast_agent_event(task, :task_released, column.board_id)
      GoalProgressQueue.tasks_changed([released])
    end)

    released
  end
end
