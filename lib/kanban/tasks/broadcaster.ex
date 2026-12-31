defmodule Kanban.Tasks.Broadcaster do
  @moduledoc """
  PubSub broadcasting for task changes.

  Broadcasts task events to board-specific PubSub topics so LiveViews
  can react to real-time updates. All broadcast tuples use the
  `Kanban.Tasks` atom to maintain the existing LiveView contract.
  """

  alias Kanban.AgentActivity.ActivityPayload
  alias Kanban.Agents.Claims
  alias Kanban.Agents.NameChanges
  alias Kanban.Columns.Column
  alias Kanban.Push.GoalProgressQueue
  alias Kanban.Repo
  alias Kanban.Tasks.Task
  alias Kanban.Webhooks.Events

  require Logger

  @doc """
  Broadcasts a task change event to the board's PubSub topic.

  The broadcast tuple uses `Kanban.Tasks` (not this module) to maintain
  compatibility with existing LiveView pattern matches.

  It also emits the matching webhook event (`emit_webhook/4`) unless
  `opts[:webhook]` is `false`: bulk actions pass it because they emit per
  task themselves, single label edits (`Kanban.Labels`) because labels are
  not in the payload, and goal repositioning because it can run inside the
  moving task's transaction.

  The agents topic hears `event` too when it has a kind
  (`broadcast_agent_event/3`). `opts[:agent_event]` names another event for
  that topic alone: archiving, unarchiving, deleting or moving a task passes
  `:claimed_task_changed`. `opts[:claim_of]` is the task before a change that
  may have cleared its claim or moved it (`broadcast_held_change/3`).
  """
  def broadcast_task_change(%Task{} = task, event, opts \\ []) do
    task_with_column = Repo.preload(task, [:column, :created_by, :completed_by, :reviewed_by])
    column = task_with_column.column

    if column do
      column_with_board = Repo.preload(column, :board)
      board_id = column_with_board.board.id

      Logger.info("Broadcasting #{event} for task #{task.id} to board:#{board_id}")

      Phoenix.PubSub.broadcast(
        Kanban.PubSub,
        "board:#{board_id}",
        {Kanban.Tasks, event, task_with_column}
      )

      tell_agents_topic(task_with_column, event, board_id, opts)

      emit_webhook(task_with_column, event, board_id, opts)

      Kanban.Telemetry.emit(
        [:kanban, :pubsub, :broadcast],
        %{count: 1},
        %{event: event, task_id: task.id, board_id: board_id}
      )
    else
      Logger.warning("Cannot broadcast #{event} for task #{task.id} - no column found")
    end
  end

  defp tell_agents_topic(task, event, board_id, opts) do
    case Keyword.get(opts, :agent_event, event) do
      :claimed_task_changed ->
        broadcast_held_change(task, Keyword.get(opts, :claim_of, task), board_id)

      agent_event ->
        broadcast_agent_event(task, agent_event, board_id)
    end
  end

  @doc """
  Emits the webhook event for a task change (`Kanban.Webhooks.Events`)
  unless `opts[:webhook]` is `false`. Besides `broadcast_task_change/3`, the
  callers are the direct broadcasts in `Kanban.Tasks.AgentWorkflow.Claiming`,
  `Kanban.Tasks.AgentWorkflow.Completion`, `Kanban.Tasks.AgentWorkflow.Review`
  and `Kanban.Tasks.AgentWorkflow.Support`, review decisions in
  `Kanban.Reviews` and `Kanban.Tasks.BulkActions`; the changes
  that emit nothing are listed in the `Kanban.Webhooks.Events` moduledoc.
  Call it after the change has committed. Never raises.

  Most changes of a task come through here, so it is also where the progress of
  the goal it belongs to is queued for the devices that follow it
  (`Kanban.Push.GoalProgressQueue.tasks_changed/1`, whose moduledoc lists the
  changes that do not), whatever `opts[:webhook]` says. `opts[:goal_progress]` is
  `false` for a change that queues it once for many tasks itself, or that cannot
  change a goal's counts.
  """
  def emit_webhook(%Task{} = task, event, board_id, opts \\ []) do
    if Keyword.get(opts, :goal_progress, true), do: GoalProgressQueue.tasks_changed([task])
    if Keyword.get(opts, :webhook, true), do: Events.emit(board_id, event, task), else: :ok
  end

  @doc """
  Broadcasts an agent-surface event to the board-scoped `"agents:\#{board_id}"`
  PubSub topic.

  Maps the task `event` atom to the agent-feed `kind` and emits
  `{:agent_event, payload}` so AgentsLive refreshes live — but only for viewers
  scoped to `board_id`. Each `/agents` viewer subscribes to `"agents:\#{id}"` for
  every board they can access, so a task change on one board no longer redrives
  the heavy /agents load for every viewer of every other board (D125 — the
  previous single global `"agents"` topic broadcast to all viewers on every task
  change across all boards). Completion paths that broadcast only to the board
  topic call this directly to also notify the agents feed, without
  re-broadcasting to the board. So do an unclaim (`:task_unclaimed`) and the
  claim releases in `Kanban.Tasks.ClaimRelease` and `Kanban.Tasks.MoveToBacklog`
  (`:task_released`), which pass the task as it was before its claim was
  cleared, so the event names the agent that held it. `Kanban.AgentActivity`
  sends `:task_step_recorded` (kind `:step`) once for an activity report that
  stored a workflow step event, after it commits; never for a heartbeat. The
  apps' channel refreshes on it; `/agents` uses `broadcast_agent_activity/1`.
  It sends `:user_wait_changed` (kind `:user_wait`) when a report started, ended
  or changed the agent's wait for its user (`Kanban.AgentActivity.UserWait`), and
  `:agent_heard` (kind `:heard`) for a heartbeat that is the first signal of its claim or
  ends a Quiet or a Silent. The apps' channel refreshes on that one, and so does an agent's own
  page while it shows what the apps are sent; `/agents` does not.

  `:claimed_task_changed` (kind `:change`) says that a claimed task was
  archived, unarchived, deleted, moved to another column by hand, sent back to
  Doing by a review, edited in its assignee, review setting, status or goal
  (`broadcast_task_update/3`, D540), or blocked or unblocked by its dependencies
  (`Kanban.Tasks.Dependencies`). Each can add it to or take it off what an agent
  is shown to hold, start a new round of its work, or change who must act on it. It is
  sent only for a task with a claim recorded, for one with an agent's completion from
  before it was reopened (`Kanban.Tasks.Reopening` clears that claim, D525), or for one
  an agent is shown to hold without a claim (`Kanban.Agents.Claims.held_unclaimed?/1`).
  An edit of any other field, such as the title, sends nothing here, or every edit
  would reload every open agent page.

  `:goal_status_changed` (kind `:change`) says that an edit gave a goal a new status,
  which can take it off the apps' list of open goals.
  """
  def broadcast_agent_event(
        %Task{claimed_at: nil, claimed_by_agent: nil, completion_summary: nil} = task,
        :claimed_task_changed,
        board_id
      ) do
    if held_unclaimed?(task),
      do: send_agent_event(task, :claimed_task_changed, board_id),
      else: :ok
  end

  def broadcast_agent_event(%Task{} = task, event, board_id),
    do: send_agent_event(task, event, board_id)

  @doc """
  Sends `:claimed_task_changed` for a change of `before` into `task`, when either was held:
  a move can take an unclaimed task out of what an agent is shown to hold, and a reopening
  clears the claim, which the event still names.
  """
  @spec broadcast_held_change(Task.t(), Task.t(), integer()) :: :ok | {:error, term()}
  def broadcast_held_change(%Task{} = task, %Task{} = before, board_id) do
    task = with_claim_of(task, before)

    if task.claimed_by_agent == nil and held_unclaimed?(before),
      do: send_agent_event(task, :claimed_task_changed, board_id),
      else: broadcast_agent_event(task, :claimed_task_changed, board_id)
  end

  # The column is read only for work of an agent, and when the loaded one is another.
  defp held_unclaimed?(task),
    do: Claims.agents_work?(task) and task |> with_column() |> Claims.held_unclaimed?()

  defp with_column(%Task{column: %Column{id: id}, column_id: id} = task), do: task
  defp with_column(%Task{} = task), do: Repo.preload(task, :column, force: true)

  defp send_agent_event(task, event, board_id) do
    case agent_event_kind(event) do
      nil ->
        :ok

      kind ->
        payload = %{
          kind: kind,
          task_id: task.id,
          board_id: board_id,
          agent_name: agent_actor(task, kind),
          at: timestamp_for(task, kind)
        }

        Phoenix.PubSub.broadcast(Kanban.PubSub, "agents:#{board_id}", {:agent_event, payload})
    end
  end

  # `task` with the claim `before` had, when the change cleared its own, so that the
  # event about a reopened task still names the agent that held it.
  defp with_claim_of(%Task{claimed_at: nil, claimed_by_agent: nil} = task, before),
    do: %{task | claimed_at: before.claimed_at, claimed_by_agent: before.claimed_by_agent}

  defp with_claim_of(task, _before), do: task

  @doc """
  Broadcasts one stored activity event to the board-scoped
  `"agents:\#{board_id}"` topic as `{:agent_activity, payload}`
  (`Kanban.AgentActivity.ActivityPayload`), so the live agent pages update the
  one card and panel it concerns without a read. Call it after the event's
  transaction has committed.
  """
  @spec broadcast_agent_activity(ActivityPayload.t()) :: :ok | {:error, term()}
  def broadcast_agent_activity(%{board_id: board_id} = payload),
    do: Phoenix.PubSub.broadcast(Kanban.PubSub, "agents:#{board_id}", {:agent_activity, payload})

  @doc """
  Broadcasts a between-tasks session change to the board-scoped
  `"agents:\#{board_id}"` topic, as `{:agent_event, payload}` with the same
  keys as `broadcast_agent_event/3` and a nil `task_id`.

  `kind` is `:session_started` (a session row was inserted),
  `:session_ended` (a claim by the token ended it) or `:session_swept` (the
  retention worker deleted it past the Silent threshold). A repeated signal
  that only updates a row never calls this: a signal a minute per session
  would re-render every open `/agents` page (Live Agent View design,
  section 15). The payload never carries the session key.
  """
  @spec broadcast_session_event(integer(), atom(), String.t() | nil) :: :ok | {:error, term()}
  def broadcast_session_event(board_id, kind, agent_name)
      when kind in [:session_started, :session_ended, :session_swept] do
    payload = %{
      kind: kind,
      task_id: nil,
      board_id: board_id,
      agent_name: agent_name,
      at: DateTime.utc_now()
    }

    Phoenix.PubSub.broadcast(Kanban.PubSub, "agents:#{board_id}", {:agent_event, payload})
  end

  @doc """
  Tells the open `/agents` pages which tasks one bulk action changed, as
  `{:tasks_changed, tasks}` on the board's `"agents:\#{board_id}"` topic, so that they can
  see whether the Up next card has to be read again, and an open goal page whether one of
  its tasks is among them. The board's own topic hears of the
  last task only (`Kanban.Tasks.BulkActions`), which is enough when it is the only one:
  fewer than two tasks send nothing. The apps' `me:agents` channel reads it for the tasks
  of the goals it lists (D553); their `me:inbox` channel ignores it.
  """
  @spec broadcast_tasks_changed([Task.t()]) :: :ok | {:error, term()}
  def broadcast_tasks_changed([_first, _second | _rest] = tasks) do
    [%{column: %Column{board_id: board_id}} | _rest] = tasks = Repo.preload(tasks, :column)
    Phoenix.PubSub.broadcast(Kanban.PubSub, "agents:#{board_id}", {:tasks_changed, tasks})
  end

  def broadcast_tasks_changed(_tasks), do: :ok

  @doc """
  Tells the open `/agents` pages that the tasks of `column` have a new order, as
  `{:tasks_reordered, column}` on the board's `"agents:\#{board_id}"` topic. Nothing else
  announces a drag inside a column. The apps' channels ignore this message.
  """
  @spec broadcast_tasks_reordered(Column.t()) :: :ok | {:error, term()}
  def broadcast_tasks_reordered(%Column{board_id: board_id} = column),
    do: Phoenix.PubSub.broadcast(Kanban.PubSub, "agents:#{board_id}", {:tasks_reordered, column})

  defp agent_event_kind(:task_created), do: :create
  defp agent_event_kind(:task_claimed), do: :claim
  defp agent_event_kind(:task_completed), do: :complete
  defp agent_event_kind(:task_reviewed), do: :review
  defp agent_event_kind(:task_unclaimed), do: :unclaim
  defp agent_event_kind(:task_released), do: :release
  defp agent_event_kind(:task_step_recorded), do: :step
  defp agent_event_kind(:claimed_task_changed), do: :change
  defp agent_event_kind(:goal_status_changed), do: :change
  defp agent_event_kind(:user_wait_changed), do: :user_wait
  defp agent_event_kind(:agent_heard), do: :heard
  defp agent_event_kind(_), do: nil

  # The agent that claimed the task. A claim made before claimed_by_agent was
  # recorded falls back to the agent that created the task. An unclaim or a
  # release passes the task as it was before the claim was cleared.
  defp agent_actor(task, kind)
       when kind in [:claim, :unclaim, :release, :step, :change, :user_wait, :heard],
       do: task.claimed_by_agent || task.created_by_agent

  defp agent_actor(task, :complete), do: task.completed_by_agent
  # Review events reuse `completed_by_agent` because the agent surface tracks
  # AI actors; the human reviewer lives on `reviewed_by_id` and is rendered
  # elsewhere.
  defp agent_actor(task, :review), do: task.completed_by_agent
  defp agent_actor(task, _), do: task.created_by_agent

  defp timestamp_for(task, :claim), do: task.claimed_at || DateTime.utc_now()
  defp timestamp_for(task, :complete), do: task.completed_at || DateTime.utc_now()
  defp timestamp_for(task, :review), do: task.reviewed_at || DateTime.utc_now()

  defp timestamp_for(%{inserted_at: %NaiveDateTime{} = ndt}, :create) do
    DateTime.from_naive!(ndt, "Etc/UTC")
  end

  defp timestamp_for(_task, _kind), do: DateTime.utc_now()

  @doc """
  Broadcasts a specific event based on changeset changes.

  Inspects the changeset to determine the appropriate event type
  (status change, claim, completion, review, or generic update).

  A changeset with no changes still broadcasts, so open boards refresh, but
  emits no webhook: saving the task form unedited, or with only its labels
  changed (they are saved separately), changed nothing a receiver can see.
  `opts` are passed to `broadcast_task_change/3`.

  An update that the agents topic would not hear of by itself goes there as
  `:claimed_task_changed` when it changed a claimed task's assignee, review
  setting, status or goal (`broadcast_agent_event/3`), and as `:goal_status_changed`
  when it changed a goal's status. A goal's new target is reported too
  (`Kanban.Agents.NameChanges`). When the task left a goal, that goal's progress is
  queued as well as the new one's (`emit_webhook/4`).
  """
  def broadcast_task_update(%Task{} = task, %Ecto.Changeset{} = changeset, opts \\ []) do
    opts = if changeset.changes == %{}, do: Keyword.put(opts, :webhook, false), else: opts
    event = classify_task_update_event(changeset)
    broadcast_task_change(task, event, held_change_opts(event, changeset) ++ opts)
    if is_map_key(changeset.changes, :target_id), do: broadcast_new_target(task)

    if is_map_key(changeset.changes, :parent_id),
      do: GoalProgressQueue.goals_changed([changeset.data.parent_id])

    :ok
  end

  defp broadcast_new_target(task) do
    case Repo.preload(task, :column) do
      %{column: %Column{board_id: board_id}} -> NameChanges.goal_retargeted(board_id)
      _task_without_a_column -> :ok
    end
  end

  @held_change_fields [:assigned_to_id, :needs_review, :status, :parent_id]

  defp held_change_opts(:task_status_changed, %{data: %Task{type: :goal}}),
    do: [agent_event: :goal_status_changed]

  defp held_change_opts(event, %{changes: changes, data: before}) do
    if agent_event_kind(event) == nil and Enum.any?(@held_change_fields, &is_map_key(changes, &1)),
      do: [agent_event: :claimed_task_changed, claim_of: before],
      else: []
  end

  defp classify_task_update_event(changeset) do
    cond do
      Map.has_key?(changeset.changes, :status) -> :task_status_changed
      Map.has_key?(changeset.changes, :claimed_at) -> :task_claimed
      Map.has_key?(changeset.changes, :completed_at) -> :task_completed
      Map.has_key?(changeset.changes, :review_status) -> :task_reviewed
      true -> :task_updated
    end
  end
end
