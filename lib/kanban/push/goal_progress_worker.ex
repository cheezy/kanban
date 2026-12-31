defmodule Kanban.Push.GoalProgressWorker do
  @moduledoc """
  The jobs that send a followed goal's progress. They run on the `:push` queue
  and hold ids only, never a token, a title or a count:

    * `goal_id` - one of the goal's tasks changed: give its follows a turn, or
      end them (`Kanban.Push.GoalProgressQueue.queue_turns/2`);
    * `follower_id` - the follow's turn: send its goal's counts
      (`Kanban.Push.GoalProgressSender.send_update/2`);
    * `ended_follower_id` - the follow ended: send its end message
      (`Kanban.Push.GoalProgressSender.send_end/1`);
    * nothing - the sweep, every five minutes
      (`Kanban.Push.GoalProgressEnding.sweep/1`).

  ## Slow-downs

  When Apple or Google says that messages come too fast, or is unavailable, the
  job waits 30 seconds, then twice as long each time, at most ten minutes,
  and counts again when it wakes. After 8 waits, about 45 minutes, an update is
  given up until the goal changes again, and a follow that ended is closed
  without its message. An update gives way when a later change queued a turn
  meanwhile.
  """
  use Oban.Worker, queue: :push, max_attempts: 5

  alias Kanban.Push.GoalProgressEnding
  alias Kanban.Push.GoalProgressQueue
  alias Kanban.Push.GoalProgressSender

  @max_snoozes 8
  @longest_snooze 600

  @doc "The job for a change among the tasks of the goal with `goal_id`."
  @spec goal_job(integer()) :: Oban.Job.changeset()
  def goal_job(goal_id), do: new(%{goal_id: goal_id})

  @doc "The job for the turn of the follow with `follower_id`, due at `due_at`."
  @spec turn_job(integer(), DateTime.t()) :: Oban.Job.changeset()
  def turn_job(follower_id, due_at), do: new(%{follower_id: follower_id}, scheduled_at: due_at)

  @doc "The job for the end message of the follow with `follower_id`."
  @spec end_job(integer()) :: Oban.Job.changeset()
  def end_job(follower_id), do: new(%{ended_follower_id: follower_id})

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"goal_id" => id}}), do: GoalProgressQueue.queue_turns(id)

  def perform(%Oban.Job{args: %{"follower_id" => id}} = job) do
    now = DateTime.utc_now()

    case GoalProgressQueue.take_turn(id, latest(now, job.scheduled_at), again?: job.attempt > 1) do
      {:ok, taken_at} -> id |> GoalProgressSender.send_update(taken_at) |> after_update(id, job)
      :none -> :ok
    end
  end

  def perform(%Oban.Job{args: %{"ended_follower_id" => id}} = job) do
    case GoalProgressSender.send_end(id) do
      :ok -> :ok
      {:slow_down, follower} -> snooze_or(job, fn -> GoalProgressEnding.close(follower) end)
    end
  end

  def perform(%Oban.Job{args: args}) when args == %{},
    do: GoalProgressEnding.sweep(DateTime.utc_now())

  defp after_update(:ok, _id, _job), do: :ok

  defp after_update(:again, id, job) do
    if snoozes(job) < @max_snoozes and GoalProgressQueue.put_back(id, wait(job)),
      do: {:snooze, wait(job)},
      else: :ok
  end

  defp snooze_or(job, give_up),
    do: if(snoozes(job) < @max_snoozes, do: {:snooze, wait(job)}, else: give_up.())

  # Oban counts the snoozes itself, and a snooze uses up no attempt.
  defp snoozes(%Oban.Job{meta: meta}), do: Map.get(meta, "snoozed", 0)

  defp wait(job),
    do: min(GoalProgressQueue.seconds_between() * 2 ** snoozes(job), @longest_snooze)

  # A job is never early, but its own clock may be behind the database's.
  defp latest(now, %DateTime{} = scheduled_at), do: Enum.max([now, scheduled_at], DateTime)
end
