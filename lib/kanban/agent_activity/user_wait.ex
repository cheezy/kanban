defmodule Kanban.AgentActivity.UserWait do
  @moduledoc """
  Whether the agent that holds a task's claim has stopped to wait for its user,
  as its plugin reports it with `user_wait` events
  (`Kanban.AgentActivity.Report`). Not to be confused with a task that waits for
  its review (`Kanban.Reviews.waiting_since/1`).

  The task holds two things: what the agent waits for (`user_wait_kind`,
  `:permission` or `:question`) and since when (`user_wait_started_at`, the
  server's receive time). The text of the prompt is never accepted.

  A wait is on only for a task in Doing whose claim is held and has not expired.
  It ends when the plugin says so, and these writes clear it: a new claim, an
  unclaim or release, a completion, and any move out of Doing. A heartbeat never
  ends it, as a helper of the same agent can work on while the main one is stuck.
  Nothing writes to a task when its claim runs out, so read a wait through
  `current/2`, never from the two fields.

  ## The claim during a wait

  A waiting agent may report nothing, so the claim is kept for four hours from
  the start of the wait (`claim_end/2`). Nothing reported during the wait moves
  that end: not a heartbeat, a step or a second start. A wait that ends with the
  claim still held brings the end back to 60 minutes from then, however it ended,
  so an agent that stops soon after does not hold the task for hours.

  An end and a new start begin another wait with its own four hours. That takes
  an agent that is still running, which can keep its claim with heartbeats too;
  one that was closed sends neither.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Columns
  alias Kanban.Columns.Column
  alias Kanban.Repo
  alias Kanban.Tasks.AgentWorkflow
  alias Kanban.Tasks.ClaimHolder
  alias Kanban.Tasks.Task

  @cleared [user_wait_kind: nil, user_wait_started_at: nil]

  @type kind :: :permission | :question
  @type t :: %{kind: kind(), started_at: DateTime.t()}

  @doc "The kinds a wait can have, as a report names them."
  @spec kinds() :: [String.t()]
  def kinds, do: Keyword.values(mappings())

  @doc "The kind a report names, or nil for anything else. Input never becomes an atom."
  @spec kind(term()) :: kind() | nil
  def kind(name), do: Enum.find_value(mappings(), fn {kind, text} -> text == name && kind end)

  defp mappings, do: Ecto.Enum.mappings(Task, :user_wait_kind)

  @doc "The two fields of a task with no wait, for a write that ends a claim."
  @spec cleared() :: keyword(nil)
  def cleared, do: @cleared

  @doc """
  When a claim ends that has `wait` at `now`: four hours after the wait started,
  or 60 minutes after `now` with no wait.
  """
  @spec claim_end(t() | nil, DateTime.t()) :: DateTime.t()
  def claim_end(nil, now), do: seconds_after(now, AgentWorkflow.claim_duration_seconds())

  def claim_end(%{started_at: at}, _now),
    do: seconds_after(at, AgentWorkflow.waiting_claim_seconds())

  defp seconds_after(at, seconds),
    do: at |> DateTime.truncate(:second) |> DateTime.add(seconds, :second)

  @doc """
  What a write at `now` that ends the wait of `task` writes to it: no wait and,
  when one was on and the claim has not run out, the claim's end 60 minutes from
  then. A claim that ran out is never brought back.
  """
  @spec ended(Task.t(), DateTime.t()) :: keyword()
  def ended(%Task{} = task, now) do
    if stored(task) && task.claim_expires_at && not ClaimHolder.expired?(task, now),
      do: @cleared ++ [claim_expires_at: claim_end(nil, now)],
      else: @cleared
  end

  @doc """
  Ends the wait in `changeset`, for a write that ends the claim too. Forced, as
  the task may have been read before the wait it now has was stored.
  """
  @spec clear(Ecto.Changeset.t()) :: Ecto.Changeset.t()
  def clear(changeset), do: force(changeset, @cleared)

  defp force(changeset, fields) do
    Enum.reduce(fields, changeset, fn {field, value}, acc ->
      Ecto.Changeset.force_change(acc, field, value)
    end)
  end

  @doc """
  Ends the wait in a write that leaves the claim in place, such as a completion,
  and brings the claim's end back (`ended/2`). It is done as the changeset is
  saved, from the task locked then: the changeset's own may predate the wait.
  """
  @spec clear_on_save(Ecto.Changeset.t()) :: Ecto.Changeset.t()
  def clear_on_save(changeset),
    do: Ecto.Changeset.prepare_changes(changeset, &force(&1, ended_now(&1.data.id)))

  defp ended_now(task_id) do
    case lock(task_id) do
      nil -> @cleared
      task -> ended(task, DateTime.utc_now())
    end
  end

  @doc """
  Ends the wait in an edit that completes the task or moves it to another
  column, as `clear_on_save/1` does, so the edit reports only its own fields.
  """
  @spec clear_on_edit(Ecto.Changeset.t()) :: Ecto.Changeset.t()
  def clear_on_edit(%Ecto.Changeset{changes: changes} = changeset) do
    if changes[:status] == :completed or is_map_key(changes, :column_id),
      do: clear_on_save(changeset),
      else: changeset
  end

  @doc """
  What a move of the task `task_id` into `column` writes: nothing for Doing, and
  `ended/2` for any other. Call it in the move's transaction; it locks the task.
  """
  @spec on_move(integer(), Column.t()) :: map()
  def on_move(task_id, %Column{} = column),
    do: if(Columns.named?(column, "Doing"), do: %{}, else: task_id |> ended_now() |> Map.new())

  @doc """
  The wait that is on for `task` (with `:column` loaded) at `now`, or nil: also
  once the claim ended or ran out, or the task left Doing.
  """
  @spec current(Task.t(), DateTime.t()) :: t() | nil
  def current(%Task{column: %Column{} = column} = task, now) do
    if Columns.named?(column, "Doing") and ClaimHolder.live?(task, now), do: stored(task)
  end

  @doc """
  The task `task_id`, with its `:column`, and its wait, when the wait that
  started at `started_at` is still on at `now`. Nil once it is over, when a
  later wait has replaced it and for a task that is gone.
  """
  @spec waiting_task(integer() | nil, DateTime.t(), DateTime.t()) :: {Task.t(), t()} | nil
  def waiting_task(nil, _started_at, _now), do: nil

  def waiting_task(task_id, started_at, now) do
    with %Task{} = task <- Repo.get(Task, task_id),
         task = Repo.preload(task, :column),
         %{started_at: at} = wait <- current(task, now),
         :eq <- DateTime.compare(at, started_at) do
      {task, wait}
    else
      _over -> nil
    end
  end

  @doc "The wait in a task's or a row's two fields, or nil."
  @spec stored(%{
          required(:user_wait_kind) => kind() | nil,
          required(:user_wait_started_at) => DateTime.t() | nil,
          optional(any()) => any()
        }) :: t() | nil
  def stored(%{user_wait_kind: nil}), do: nil
  def stored(%{user_wait_kind: kind, user_wait_started_at: at}), do: %{kind: kind, started_at: at}

  @doc """
  The wait after a report's `events`, taken in order from `wait`. A second start
  keeps the first start time and takes the new kind.
  """
  @spec next(t() | nil, [map()], DateTime.t()) :: t() | nil
  def next(wait, events, now), do: Enum.reduce(events, wait, &apply_event(&1, &2, now))

  defp apply_event(%{step: "user_wait", state: "finished"}, _wait, _now), do: nil

  defp apply_event(%{step: "user_wait", kind: kind}, nil, now),
    do: %{kind: kind, started_at: DateTime.add(now, 0, :microsecond)}

  defp apply_event(%{step: "user_wait", kind: kind}, wait, _now), do: %{wait | kind: kind}
  defp apply_event(_event, wait, _now), do: wait

  @doc """
  Locks the task `task_id` and returns the fields a report's `events` write to
  it, with whether they change the wait it has. The fields hold the claim's end
  when a wait is on after them, or was on before them. Nothing to write, and no
  lock, for a report with no `user_wait` event; outside Doing the wait stays off.

  Call it in the transaction that writes the fields. The lock keeps another
  report, a move or a completion from coming between the read and that write.
  """
  @spec advance(integer(), [map()], DateTime.t()) :: {keyword(), boolean()}
  def advance(task_id, events, now) do
    with true <- Enum.any?(events, &(&1.step == "user_wait")),
         %Task{} = task <- lock(task_id) do
      # The column is read after the lock is held: joined to the locked row, it
      # would be the one from before a move this waited for.
      task = Repo.preload(task, :column)
      wait = if Columns.named?(task.column, "Doing"), do: next(current(task, now), events, now)
      {fields(wait, task, now), wait != stored(task)}
    else
      _no_wait_event_or_task -> {[], false}
    end
  end

  defp lock(task_id) do
    from(t in Task,
      where: t.id == ^task_id,
      lock: "FOR NO KEY UPDATE",
      select:
        struct(t, [
          :id,
          :column_id,
          :status,
          :assigned_to_id,
          :claimed_at,
          :claim_expires_at,
          :user_wait_kind,
          :user_wait_started_at
        ])
    )
    |> Repo.one()
  end

  defp fields(nil, task, now), do: ended(task, now)

  defp fields(%{kind: kind, started_at: at} = wait, _task, now) do
    [user_wait_kind: kind, user_wait_started_at: at, claim_expires_at: claim_end(wait, now)]
  end
end
