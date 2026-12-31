defmodule Kanban.Push.GoalProgressEnding do
  @moduledoc """
  The one place a followed goal's progress (`Kanban.Push.GoalProgress`) ends.

  ## Two ways to end

  | What ended it | The device is told | How |
  | --- | --- | --- |
  | its goal was finished | the last counts, kept for four hours | `with_message/2` |
  | its goal was archived | the last counts, removed at once | `with_message/2` |
  | its goal was deleted | that it is over: no counts, no title | `with_message/2` |
  | its person lost the board | that it is over: no counts, no title | `with_message/2` |
  | it is 12 hours old | the last counts, removed at once | `with_message/2` |
  | a newer follow took its place | whichever of these its goal is | `with_message/2` |
  | the app stopped it | nothing | `quietly/2` |
  | its device was signed out or revoked | nothing | `quietly/2` |
  | its push token moved to another device | nothing | `quietly/2` |
  | Apple said its token is dead | nothing | `quietly/2` |

  `with_message/2` sets `ended_at` at once, so from then on the row is no
  follow: it is not live, no update is sent for it and it holds no place on the
  device. It keeps the token, sets `message_due_at` and queues one job
  (`Kanban.Push.GoalProgressWorker`) that sends the end message, all in one
  transaction. `close/1` then clears the token. A row whose job was lost is
  closed by `sweep/1`.

  What the end message says is decided when it is sent, never here
  (`Kanban.Push.GoalProgressSender`).

  ## The sweep

  `sweep/1` finds what no change announced: a follow that is 12 hours old, and
  one whose goal went with its board or was over before anything looked. It also
  deletes the ended rows of deleted goals, which nothing can use again.

  Rows are always locked by device and then id, so two endings that share rows
  wait for each other instead of deadlocking.
  """

  import Ecto.Query, warn: false

  alias Kanban.Push.GoalProgressFollower
  alias Kanban.Push.GoalProgressWorker
  alias Kanban.Repo
  alias Kanban.Tasks.Task

  @batch 500

  # Longer than an end message that is slowed down goes on being tried.
  @given_up_after_hours 2

  @doc """
  Ends the follows of `query` without telling their devices, and clears their
  tokens. One that is ending already loses its end message. Returns how many
  rows it changed. `query` selects from `Kanban.Push.GoalProgressFollower` and
  joins nothing.
  """
  @spec quietly(Ecto.Queryable.t(), DateTime.t()) :: non_neg_integer()
  def quietly(query, now) do
    at = DateTime.truncate(now, :second)

    ids =
      query
      |> where([f], is_nil(f.ended_at) or not is_nil(f.message_due_at))
      |> locked_ids()

    {count, _rows} =
      from(f in GoalProgressFollower,
        where: f.id in subquery(ids),
        update: [set: [ended_at: coalesce(f.ended_at, type(^at, f.ended_at))]]
      )
      |> Repo.update_all(set: cleared(at))

    count
  end

  @doc """
  Ends the follows of `query` and queues one end message for each. Returns how
  many it ended; one that ended before is left alone. Safe inside a caller's
  transaction. `query` is as `quietly/2` takes it.
  """
  @spec with_message(Ecto.Queryable.t(), DateTime.t()) :: non_neg_integer()
  def with_message(query, now) do
    at = DateTime.truncate(now, :second)
    ids = query |> where([f], is_nil(f.ended_at)) |> locked_ids()

    {:ok, count} =
      Repo.transact(fn ->
        {count, ended} =
          from(f in GoalProgressFollower, where: f.id in subquery(ids), select: f.id)
          |> Repo.update_all(
            set: [ended_at: at, message_due_at: DateTime.utc_now(), updated_at: at]
          )

        ended |> Enum.map(&GoalProgressWorker.end_job/1) |> insert_jobs()
        {:ok, count}
      end)

    count
  end

  defp insert_jobs([]), do: []
  defp insert_jobs(jobs), do: Oban.insert_all(jobs)

  @doc """
  Clears the token of `follower`, whose end message was sent or given up on,
  and deletes the row when its goal is gone. Changes nothing when the goal was
  followed again since `follower` was read.
  """
  @spec close(GoalProgressFollower.t()) :: :ok
  def close(%GoalProgressFollower{} = follower) do
    ending =
      from(f in GoalProgressFollower,
        where: f.id == ^follower.id and f.started_at == ^follower.started_at,
        where: f.ended_at == ^follower.ended_at
      )

    Repo.update_all(ending, set: cleared(DateTime.utc_now(:second)))
    ending |> of_deleted_goal() |> Repo.delete_all()
    :ok
  end

  @doc """
  Ends, with a message, every follow that is over though nothing ended it, and
  tidies up after the ones that ended.
  """
  @spec sweep(DateTime.t()) :: :ok
  def sweep(now) do
    end_overdue(now)
    give_up_unsent(now)

    from(f in GoalProgressFollower, where: not is_nil(f.ended_at) and is_nil(f.message_due_at))
    |> of_deleted_goal()
    |> Repo.delete_all()

    :ok
  end

  # The condition on `started_at` is checked again on the locked row, so a goal
  # followed again meanwhile keeps its new follow.
  defp end_overdue(now) do
    ids = now |> overdue() |> Repo.all()

    GoalProgressFollower
    |> where([f], f.id in ^ids and f.started_at < ^DateTime.truncate(now, :second))
    |> with_message(now)

    if length(ids) == @batch, do: end_overdue(now), else: :ok
  end

  defp overdue(now) do
    from(f in GoalProgressFollower,
      left_join: g in Task,
      on: g.id == f.goal_id,
      where: is_nil(f.ended_at) and f.started_at < ^DateTime.truncate(now, :second),
      where:
        f.started_at <= ^GoalProgressFollower.earliest_start(now) or is_nil(g.id) or
          g.status == :completed or not is_nil(g.archived_at),
      order_by: f.id,
      limit: @batch,
      select: f.id
    )
  end

  defp give_up_unsent(now) do
    before = DateTime.add(now, -@given_up_after_hours, :hour)

    GoalProgressFollower
    |> where([f], f.ended_at < ^before)
    |> quietly(now)
  end

  defp of_deleted_goal(query) do
    from(f in query,
      as: :follower,
      where: not exists(from(t in Task, where: t.id == parent_as(:follower).goal_id))
    )
  end

  defp locked_ids(query) do
    from(f in query, order_by: [f.device_id, f.id], select: f.id, lock: "FOR UPDATE")
  end

  defp cleared(at),
    do: [activity_token: nil, environment: nil, message_due_at: nil, updated_at: at]
end
