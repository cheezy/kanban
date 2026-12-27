defmodule Kanban.Agents.FailedGoals do
  @moduledoc """
  The goals the Agents page shows because their after-goal step failed (W3369).

  When a goal's last task is done nobody holds anything, so a failed
  `after_goal` hook, usually the push, belongs to no agent's tile. These are the
  goals `Kanban.Tasks.AfterGoalAttempt.failed?/1` is true for: they stay here
  until a later attempt succeeds or a person closes the goal
  (`Kanban.Tasks.FailedGoalFinish`), however long that takes.

  One query reads them all, whatever their number and their boards. It takes the
  exit code and the time out of the last attempt and never reads the attempt's
  output, which can hold secrets. The failing command is the one stored with the
  attempt's hook outcome, already redacted by `Kanban.AgentActivity.Redactor`; it
  is nil when the report named none, as `PATCH /api/tasks/:id/after_goal` does not
  take one.

  ## Who a goal names

  The agent stored with the last attempt, the one **Latest activity** names for it
  (`Kanban.AgentActivity.ResultOutcomes`). When none is stored, as for an attempt
  from before the names were, it is whoever finished the goal's last task: the one
  recorded on the completion of the child completed last on the goal's own board,
  archived or not. `finished_last_task` says whether the two are the same, which
  they are not when another agent reported the attempt or finished more work since.

  A subagent goes by its parent's name (`Kanban.Agents.Rollup`). `person` is set only
  when no agent is recorded, and both are nil for a task moved to Done by hand, which
  records nobody.

  `finishing_agent/1` gives the agent that finished the last task of one goal, whose
  followers `Kanban.Notifications.FollowEvents` tells, and `last_finisher/1` the same
  as it is recorded.
  `progress/1` answers for one goal how many attempts it had and which task was last.
  """

  import Ecto.Query

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentFollows
  alias Kanban.Agents
  alias Kanban.Agents.Rollup
  alias Kanban.Columns.Column
  alias Kanban.Queries.BoardScope
  alias Kanban.Repo
  alias Kanban.Tasks.AfterGoalAttempt
  alias Kanban.Tasks.Task

  @typedoc """
  One goal. `attempts` counts every report, and `last_attempt_at` is nil when the
  last one holds no time. `last_task_id` is the goal's task completed last, and
  `agent` and `owner_name`, or `person`, are who the goal names (see above).
  """
  @type t :: %{
          id: integer(),
          identifier: String.t(),
          title: String.t(),
          board_id: integer(),
          attempts: pos_integer(),
          last_attempt_at: DateTime.t() | nil,
          failed_command: String.t() | nil,
          last_task_id: integer() | nil,
          agent: String.t() | nil,
          owner_name: String.t() | nil,
          person: String.t() | nil,
          finished_last_task: boolean()
        }

  @doc """
  The goals with a failed after-goal step on the boards `scope`'s user can see, or
  on the one of them that `board_id` names. A scope without a user sees none.
  """
  @spec list(Scope.t() | nil, integer() | nil) :: [t()]
  def list(scope, board_id \\ nil)

  def list(%Scope{user: %User{}} = scope, board_id) do
    AfterGoalAttempt.reported_query()
    |> BoardScope.apply_board_scope(scope)
    |> on_board(board_id)
    |> with_last_child()
    |> select_row()
    |> Repo.all()
    |> Enum.flat_map(&failed_goal/1)
  end

  def list(_scope, _board_id), do: []

  @doc """
  Whether a change to `task` can change `goals`, a list `list/2` returned, so that it
  has to be read again: `task` had an after-goal attempt, as a goal or before it was
  made a task, or it is a task of one of `goals` or the one completed last there,
  which a change may just have taken off its goal. When `goals` are those of one board,
  `board_id`, an attempt of a task on another board changes them only when it is one of
  them, which has left the board, or a task of one.
  """
  @spec changed_by?([t()], Task.t(), integer() | nil) :: boolean()
  def changed_by?(goals, task, board_id \\ nil)

  def changed_by?(
        goals,
        %Task{after_goal_result: %{}, column: %Column{board_id: on}} = task,
        shown
      )
      when shown not in [nil, on],
      do: listed?(goals, task)

  def changed_by?(_goals, %Task{after_goal_result: %{}}, _board_id), do: true
  def changed_by?(goals, task, _board_id), do: listed?(goals, task)

  defp listed?(goals, %Task{id: id, parent_id: parent_id}),
    do: Enum.any?(goals, &(&1.id in [id, parent_id] or &1.last_task_id == id))

  @doc """
  The identity of the agent that finished the last task of goal `goal_id`, as
  `Kanban.AgentFollows` takes it, or nil when a person or nobody is recorded. It
  applies no access rule, so the caller decides who may hear of it.
  """
  @spec finishing_agent(integer()) :: AgentFollows.identity() | nil
  def finishing_agent(goal_id), do: goal_id |> last_finisher() |> agent_identity()

  @doc """
  The name and the owner's user id of the agent that finished the last task of goal
  `goal_id`, as its completion records them, or nil when a person or nobody is
  recorded. Like `finishing_agent/1` it applies no access rule.
  """
  @spec last_finisher(integer()) :: {String.t(), integer() | nil} | nil
  def last_finisher(goal_id) do
    case last_child(goal_id) do
      %{agent: name, owner_id: owner_id} when is_binary(name) -> {name, owner_id}
      _nobody -> nil
    end
  end

  @doc """
  How far `goal` has got, as `list/2` gives it: its `attempts` and its
  `last_task_id`. `Kanban.Tasks.FailedGoalFinish` compares it with what a person
  saw. Like `finishing_agent/1` it applies no access rule.
  """
  @spec progress(Task.t()) :: %{attempts: pos_integer(), last_task_id: integer() | nil}
  def progress(%Task{id: id, after_goal_attempts: attempts}) do
    child = last_child(id)
    %{attempts: max(length(attempts || []), 1), last_task_id: child && child.id}
  end

  defp last_child(goal_id) do
    from(g in Task,
      as: :goal,
      join: c in assoc(g, :column),
      as: :column,
      where: g.id == ^goal_id
    )
    |> with_last_child()
    |> select([child: child], %{
      id: child.id,
      agent: child.agent,
      owner_id: child.completed_by_id
    })
    |> Repo.one()
  end

  defp agent_identity(nil), do: nil

  defp agent_identity({name, owner_id}) do
    owner_key = Agents.owner_key_for_owner(owner_id && %{id: owner_id})
    Rollup.rolled_identity({name, owner_key})
  end

  defp on_board(query, nil), do: query
  defp on_board(query, board_id), do: where(query, [column: c], c.board_id == ^board_id)

  # One row per goal: DISTINCT ON keeps the child completed last. A child on
  # another board never finishes the goal (`Kanban.Tasks.GoalCompletion`), and its
  # board may be one the viewer cannot see.
  defp with_last_child(query) do
    completed =
      from(t in Task,
        join: c in assoc(t, :column),
        where: t.status == :completed,
        select: %{
          id: t.id,
          parent_id: t.parent_id,
          board_id: c.board_id,
          completed_at: t.completed_at,
          agent: t.completed_by_agent,
          completed_by_id: t.completed_by_id
        }
      )

    from([goal: g, column: c] in query,
      left_join: child in subquery(completed),
      as: :child,
      on: child.parent_id == g.id and child.board_id == c.board_id,
      left_join: u in User,
      as: :finisher,
      on: u.id == child.completed_by_id,
      distinct: g.id,
      order_by: [asc: g.id, desc_nulls_last: child.completed_at, desc_nulls_last: child.id]
    )
  end

  defp select_row(query) do
    from([goal: g, column: c, child: child, finisher: u] in query,
      left_join: e in ^last_outcome(),
      on:
        e.task_id == g.id and
          e.attempt == fragment("greatest(cardinality(?), 1)", g.after_goal_attempts),
      left_join: r in User,
      on: r.id == e.owner_id,
      select: %{
        id: g.id,
        identifier: g.identifier,
        title: g.title,
        board_id: c.board_id,
        status: g.after_goal_status,
        exit_code: g.after_goal_result["exit_code"],
        reported_at: g.after_goal_result["reported_at"],
        attempts: fragment("greatest(cardinality(?), 1)", g.after_goal_attempts),
        failed_command: e.failed_command,
        last_task_id: child.id,
        finisher: %{agent: child.agent, owner_id: u.id, name: u.name, email: u.email},
        reporter: %{agent: e.agent_name, owner_id: r.id, name: r.name, email: r.email}
      }
    )
  end

  # The outcomes of failed attempts, of which the row takes the last attempt's, never
  # an earlier one's. At most one is stored for an attempt
  # (`Kanban.AgentActivity.ResultOutcomes`).
  defp last_outcome do
    from(e in ActivityEvent,
      where: e.step == "after_goal" and e.source == "result_payload" and e.state == "failed"
    )
  end

  defp failed_goal(row) do
    result = %{"exit_code" => row.exit_code, "reported_at" => row.reported_at}
    goal = %Task{type: :goal, after_goal_status: row.status, after_goal_result: result}

    case AfterGoalAttempt.last(goal) do
      %{failed: true, reported_at: at} ->
        [
          row
          |> Map.drop([:status, :exit_code, :reported_at, :finisher, :reporter])
          |> Map.put(:last_attempt_at, at)
          |> Map.merge(named(row.reporter, row.finisher))
        ]

      _not_failed ->
        []
    end
  end

  # Who the goal names: the agent of the attempt, else who finished the last task.
  defp named(%{agent: nil}, finisher),
    do: finisher |> who() |> Map.put(:finished_last_task, true)

  defp named(reporter, finisher) do
    same? = identity(reporter) == identity(finisher)
    reporter |> who() |> Map.put(:finished_last_task, same?)
  end

  defp identity(%{agent: nil}), do: nil
  defp identity(%{agent: name, owner_id: owner_id}), do: {Rollup.parent_name(name), owner_id}

  defp who(%{agent: nil} = person),
    do: %{agent: nil, owner_name: nil, person: Agents.owner_label(person)}

  defp who(%{agent: name} = owner),
    do: %{agent: Rollup.parent_name(name), owner_name: Agents.owner_label(owner), person: nil}
end
