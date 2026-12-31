defmodule Kanban.Push.GoalProgressQueue do
  @moduledoc """
  Decides when a followed goal's progress is sent
  (docs/plans/NATIVE-MOBILE-APPS-1.1-PLAN.md §2.2).

  ## In the request

  `tasks_changed/1` and `goals_changed/1` run where the change was made, so they
  only look up which of the goals a device follows and queue one job for each.
  They count nothing, take no row lock and never raise. A goal nobody follows
  queues nothing. Inside a transaction the job belongs to it: it runs once the
  change can be read, and a change that is rolled back takes its job along.

  `Kanban.Tasks.Broadcaster.emit_webhook/4` calls `tasks_changed/1` for every
  change it hears of. The changes it never hears of call this module themselves:
  a task blocked or unblocked by its dependencies, a claim released with its
  person's membership, a column renamed or deleted, the archiving of old completed
  tasks, the retention purge, a finished import rewrite, and a bulk change, which
  says it once for all of its tasks. A board deleted with its goals is left to the sweep
  (`Kanban.Push.GoalProgressEnding.sweep/1`).

  ## One message in 30 seconds

  That job, `queue_turns/1`, gives each of the goal's follows a turn: a time in
  `message_due_at` and a job for it. A change that comes while one waits adds
  nothing, because the counts are read when the turn comes. A turn is due
  25 seconds after the change, and never sooner than 30 seconds after the
  follow's last one, so changes in quick succession are told once, within 30
  seconds, with the newest counts.

  `take_turn/3` empties `message_due_at` before anything is counted. A change
  made while its message is being sent therefore finds nothing waiting and gets
  a turn of its own. So the column joins the changes, not Oban's uniqueness,
  which would drop the change that comes while a job runs.

  An end waits for no turn: a goal that is over ends its follows at once
  (`Kanban.Push.GoalProgressEnding.with_message/2`), and a turn still waiting
  then finds nothing to take.
  """

  import Ecto.Query, warn: false

  alias Kanban.Push.GoalProgressEnding
  alias Kanban.Push.GoalProgressFollower
  alias Kanban.Push.GoalProgressWorker
  alias Kanban.Repo
  alias Kanban.Tasks.Task

  require Logger

  # Leaves Oban a few of the 30 seconds to start the job.
  @join_seconds 25
  @seconds_between 30

  # A turn this late lost its job, so the next change queues another.
  @lost_after_minutes 10

  @doc "The least number of seconds between two messages of one follow."
  @spec seconds_between() :: pos_integer()
  def seconds_between, do: @seconds_between

  @doc """
  Queues the progress of every followed goal that one of `tasks` belongs to or
  is itself. `[]`, and tasks in no goal, make no query.
  """
  @spec tasks_changed([Task.t()]) :: :ok
  def tasks_changed(tasks) when is_list(tasks), do: tasks |> goal_ids() |> goals_changed()

  defp goal_ids(tasks), do: Enum.flat_map(tasks, &[&1.parent_id, goal_id(&1)])

  defp goal_id(%Task{type: :goal, id: id}), do: id
  defp goal_id(%Task{}), do: nil

  @doc """
  Queues the progress of the goals with `goal_ids` that a device follows. A nil
  id is ignored.
  """
  @spec goals_changed([integer() | nil]) :: :ok
  def goals_changed(goal_ids) when is_list(goal_ids) do
    goal_ids |> Enum.reject(&is_nil/1) |> Enum.uniq() |> queue_ids()
  end

  @doc """
  Queues the progress of the followed goals with a task in the column with
  `column_id`: its name decides which count its tasks belong to.
  """
  @spec column_changed(integer()) :: :ok
  def column_changed(column_id) do
    from(t in Task, where: t.column_id == ^column_id, select: t.parent_id)
    |> queue_followed("the goals in column #{column_id}")
  end

  defp queue_ids([]), do: :ok
  defp queue_ids(ids), do: queue_followed(ids, "goals #{Enum.join(ids, ", ")}")

  # The change is what counts, so progress that cannot be queued raises nothing.
  # A query the database refuses still spoils a transaction it runs in, as any
  # query of that transaction would. Only the exception's name is logged, since
  # its message can hold values.
  defp queue_followed(goals, what) do
    goals |> followed() |> Enum.map(&GoalProgressWorker.goal_job/1) |> insert_jobs()
    :ok
  rescue
    exception ->
      Logger.warning("progress of #{what} not queued: #{inspect(exception.__struct__)}")
      :ok
  end

  defp followed(goals) do
    from(f in GoalProgressFollower,
      where: is_nil(f.ended_at),
      distinct: true,
      select: f.goal_id
    )
    |> among(goals)
    |> Repo.all()
  end

  defp among(query, ids) when is_list(ids), do: where(query, [f], f.goal_id in ^ids)
  defp among(query, %Ecto.Query{} = ids), do: where(query, [f], f.goal_id in subquery(ids))

  @doc """
  Gives every follow of the goal with `goal_id` a turn, unless one waits, and
  ends them all when the goal is over.
  """
  @spec queue_turns(integer(), DateTime.t()) :: :ok
  def queue_turns(goal_id, now \\ DateTime.utc_now()) do
    follows = where(GoalProgressFollower, [f], f.goal_id == ^goal_id)

    if goal_over?(goal_id),
      do: GoalProgressEnding.with_message(follows, now),
      else: give_turns(follows, now)

    :ok
  end

  defp goal_over?(goal_id) do
    not (Task
         |> where([t], t.id == ^goal_id and t.status != :completed and is_nil(t.archived_at))
         |> Repo.exists?())
  end

  defp give_turns(follows, now) do
    due_at = DateTime.add(now, @join_seconds, :second)
    lost_at = DateTime.add(now, -@lost_after_minutes, :minute)

    ids =
      from(f in follows,
        where: is_nil(f.ended_at) and (is_nil(f.message_due_at) or f.message_due_at < ^lost_at),
        order_by: [f.device_id, f.id],
        select: f.id,
        lock: "FOR UPDATE"
      )

    {:ok, _jobs} =
      Repo.transact(fn ->
        {_count, turns} =
          from(f in GoalProgressFollower,
            where: f.id in subquery(ids),
            select: {f.id, f.message_due_at},
            update: [
              set: [
                message_due_at:
                  fragment(
                    "greatest(?, ? + make_interval(secs => ?))",
                    type(^due_at, f.message_due_at),
                    f.last_turn_at,
                    ^@seconds_between
                  )
              ]
            ]
          )
          |> Repo.update_all([])

        jobs = Enum.map(turns, fn {id, due_at} -> GoalProgressWorker.turn_job(id, due_at) end)
        {:ok, insert_jobs(jobs)}
      end)
  end

  defp insert_jobs([]), do: []
  defp insert_jobs(jobs), do: Oban.insert_all(jobs)

  @doc """
  Takes the waiting turn of the follow with `follower_id`, due by `due_by`.
  Returns `{:ok, taken_at}`, or `:none` when the follow ended, when its turn is
  due later or when another job took it.

  `again?: true` is for a job that took its turn before and failed, which finds
  none waiting.
  """
  @spec take_turn(integer(), DateTime.t(), keyword()) :: {:ok, DateTime.t()} | :none
  def take_turn(follower_id, due_by, opts \\ []) do
    taken_at = DateTime.utc_now()

    due =
      if Keyword.get(opts, :again?, false),
        do: dynamic([f], is_nil(f.message_due_at) or f.message_due_at <= ^due_by),
        else: dynamic([f], f.message_due_at <= ^due_by)

    GoalProgressFollower
    |> where([f], f.id == ^follower_id and is_nil(f.ended_at))
    |> where(^due)
    |> Repo.update_all(set: [message_due_at: nil, last_turn_at: taken_at])
    |> case do
      {1, _rows} -> {:ok, taken_at}
      {0, _rows} -> :none
    end
  end

  @doc """
  Gives the follow with `follower_id` another turn in `seconds`. Returns false
  when it ended or a later change already gave it one.
  """
  @spec put_back(integer(), pos_integer()) :: boolean()
  def put_back(follower_id, seconds) do
    due_at = DateTime.add(DateTime.utc_now(), seconds, :second)

    {count, _rows} =
      GoalProgressFollower
      |> where([f], f.id == ^follower_id and is_nil(f.ended_at) and is_nil(f.message_due_at))
      |> Repo.update_all(set: [message_due_at: due_at])

    count == 1
  end

  @doc """
  Remembers `counts` as what the device of `follower` was last sent, in the
  turn taken at `taken_at`. Returns `:stale` when the goal was followed again,
  the token replaced or another turn taken since `follower` was read. nil counts
  say that it is not known, so the next ones are sent whatever they are.
  """
  @spec record_sent(GoalProgressFollower.t(), DateTime.t(), map() | nil) :: :ok | :stale
  def record_sent(%GoalProgressFollower{} = follower, taken_at, counts) do
    GoalProgressFollower
    |> where([f], f.id == ^follower.id and f.started_at == ^follower.started_at)
    |> where([f], is_nil(f.ended_at) and f.last_turn_at == ^taken_at)
    |> with_token(follower.activity_token)
    |> Repo.update_all(set: [last_state: counts, updated_at: DateTime.utc_now(:second)])
    |> case do
      {1, _rows} -> :ok
      {0, _rows} -> :stale
    end
  end

  @doc "The rows of `query` that hold `token`, or no token when it is nil."
  @spec with_token(Ecto.Queryable.t(), String.t() | nil) :: Ecto.Query.t()
  def with_token(query, nil), do: where(query, [f], is_nil(f.activity_token))
  def with_token(query, token), do: where(query, [f], f.activity_token == ^token)
end
