defmodule Kanban.Tasks.CompletionAnnouncement do
  @moduledoc """
  Whether an agent's completion has been announced to the agent's followers,
  so that each real completion is announced once
  (`Kanban.Tasks.AgentWorkflow.Completion`).

  `completion_announced_at` is the record: a time once the task's last
  completion was announced, and nil while none was or the last one still has
  to be. A completion for new work sets it as it moves the task to Review, or
  clears it when the task goes on to Done, where that move sets it. Before W3414
  the two moves were saved apart, so a task that failed on its way to Done can
  still be in Review with nil here. Completing it again, or a person finishing it
  instead (`announce_finished/1`), then tells the followers.

  A task completed before the column existed counts as never announced, so
  completing it again while it waits in Review tells its followers once more.
  So does finishing it, if `completion_reported_at` was already stored then.

  The time is stored with the move it belongs to; the notification is sent
  after the commit.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Columns
  alias Kanban.Notifications.Events
  alias Kanban.Repo
  alias Kanban.Tasks.Task
  alias Kanban.Telemetry.AfterCommit

  @decided_by [
    :id,
    :assigned_to_id,
    :completed_by_id,
    :review_status,
    :claimed_at,
    :returned_to_doing_at,
    :review_requested_at,
    :completion_reported_at,
    :completion_announced_at
  ]

  @doc """
  True when completing `task` now only repeats or corrects a completion its
  followers already heard about: that one was announced, and the task still
  waits in Review for it, with no verdict and not taken up again since. Needs
  the `:column` loaded.
  """
  @spec completion_announced?(Task.t()) :: boolean()
  def completion_announced?(%Task{completion_announced_at: nil}), do: false

  def completion_announced?(%Task{} = task) do
    task.review_status in [nil, :pending] and Columns.named?(task.column, "Review") and
      not taken_up_since_completion?(task)
  end

  @doc """
  True when the task was claimed, returned to Doing, or moved into Review from
  another column after its agent last reported it complete, or is now assigned
  to someone other than the person whose agent did.

  Two of those times hold whole seconds. For a task in Review none is missed in
  the same second as the completion: its way back into Review set a
  `review_requested_at` later than the completion's
  (`Kanban.Tasks.ReviewStamp`). `announce_finished/1` asks about a task in Done,
  where a claim in that second counts as older than the completion.
  """
  @spec taken_up_since_completion?(Task.t()) :: boolean()
  def taken_up_since_completion?(%Task{completion_reported_at: %DateTime{} = reported_at} = task) do
    task.assigned_to_id != task.completed_by_id or
      [task.claimed_at, task.returned_to_doing_at, task.review_requested_at]
      |> Enum.reject(&is_nil/1)
      |> Enum.any?(&DateTime.after?(&1, reported_at))
  end

  @doc """
  `completion_announced?/1` for the task's row as it is now, in the column
  `task` was read in. Call it holding the row's lock
  (`Kanban.Tasks.AgentWorkflow.Support.claim_unchanged_under_lock?/1`), which
  also makes sure the task is still in that column.
  """
  @spec announced_under_lock?(Task.t()) :: boolean()
  def announced_under_lock?(%Task{id: id, column: column}) do
    query = from t in Task, where: t.id == ^id, select: struct(t, ^@decided_by)
    current = Repo.one!(query)
    completion_announced?(%{current | column: column})
  end

  @doc """
  Records that the task's completion is being announced and returns the time,
  or nil when it already was. Of two calls at once, one gets the time.
  """
  @spec stamp(Task.t()) :: DateTime.t() | nil
  def stamp(%Task{id: id}) do
    now = DateTime.utc_now()
    unannounced = from t in Task, where: t.id == ^id and is_nil(t.completion_announced_at)

    case Repo.update_all(unannounced, set: [completion_announced_at: now]) do
      {1, _} -> now
      {0, _} -> nil
    end
  end

  @doc """
  Announces the completion of a task a person just finished, by a move to Done,
  a review or `mark_done`, when its agent completed it but never reached Done
  itself, as no retry can follow. Does nothing for a completion already
  announced, or a task taken up again since. Call it after the write: inside
  `Kanban.Telemetry.AfterCommit.after_commit/1` it waits for the commit.
  """
  @spec announce_finished(Task.t()) :: :ok
  def announce_finished(
        %Task{completion_announced_at: nil, completion_reported_at: %DateTime{}} = task
      ) do
    if taken_up_since_completion?(task),
      do: :ok,
      else: AfterCommit.defer(fn -> announce(task, stamp(task)) end)
  end

  def announce_finished(%Task{}), do: :ok

  @doc """
  Tells the followers of `task`'s agent about the completion recorded at
  `announced_at`, or nobody when that is nil. Call it after the commit.
  """
  @spec announce(Task.t(), DateTime.t() | nil) :: :ok
  def announce(%Task{}, nil), do: :ok

  def announce(%Task{} = task, announced_at),
    do: Events.agent_task_completed(%{task | completion_announced_at: announced_at})
end
