defmodule Kanban.Agents.AppAgents do
  @moduledoc """
  The app's Agents tab (`GET /api/me/agents`, W2761,
  docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md §6.10, §7.10). Called as
  `Kanban.Agents.list_agents_for_app/2`.

  It returns two lists:

    * `agents` — the roster `/agents` shows by default: `Kanban.Agents.Roster`
      over the same task set (`Kanban.Agents.fetch_tasks/1`, the person's
      boards, every time range) with the live claims merged in as `/agents`
      merges them (`Kanban.Agents.merge_current_claims/2`), less the tasks
      on boards the plan does not
      unlock (`Kanban.Plans.unlocked_board_ids/1`), as the app's other
      cross-board lists leave them out (design §7.10, "Plans on cross-board
      lists"). Like `/agents`, it rolls each subagent up under its parent
      agent, whose `via` names it (`Kanban.Agents.list_rolled_up_agents_from/2`,
      W3171), and leaves out dormant agents
      (`Kanban.Agents.displayed_roster/1`). An agent that works on two
      boards is one agent, as on `/agents`. The live sessions between tasks
      on those boards are merged in as `/agents` merges them
      (`Kanban.Agents.BetweenTasks`). Goals are built from every task,
      so a goal a subagent is working on still appears.
      An archived task left in Doing or Review does not make its agent
      working, waiting or stuck, and is not its current task; it still counts
      toward the agent's completed counts and last activity (the roster's
      "Archived tasks" rule);
    * `goals` — the open goals that have an agent on them now: the parents of
      the roster's unarchived tasks in Doing or Review, when the goal is
      neither archived nor completed and sits on one of those same boards.
      An archived task left in Doing or Review does not keep its goal on the
      list. With them, the goals whose after-goal step failed, which usually
      have no agent on them any more (D553): the goals `/agents` shows under
      Needs you (`Kanban.Agents.failed_goals/2`), less those on a board the
      plan does not unlock. Each goal once, newest first.

  A goal's `counts` are its own tasks only. The goal tree counts
  (`Kanban.Tasks.Goals.get_task_tree/2`) include the goal itself
  (`total = 1 + children`), so they are not used. `total` and `completed`
  count the goal's tasks as the `/agents` goal rows do (D124): a live task
  counts, an archived completed task counts as done work, and an archived
  task that was not completed is removed work and counts in neither. `doing`,
  `review` and `blocked` count the live tasks in the Doing and Review
  columns, and with the blocked status. A goal with no tasks has every count
  at 0. The rule lives in `Kanban.Tasks.GoalCounts`, which the app's Goals
  list and Goal screen share. `hook_failed` is `Kanban.Tasks.AfterGoalAttempt.failed?/1`.
  `task_ids` are the goal's tasks, archived ones included, for `goals_changed_by?/2`; the
  answer leaves them out.

  Every query here is scoped to the boards the person can already see.
  """

  import Ecto.Query, warn: false

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Agents
  alias Kanban.Agents.Agent
  alias Kanban.Agents.BetweenTasks
  alias Kanban.Plans
  alias Kanban.Repo
  alias Kanban.Tasks.AfterGoalAttempt
  alias Kanban.Tasks.GoalCounts
  alias Kanban.Tasks.Task

  @type goal_entry :: %{
          goal: Task.t(),
          board_id: integer(),
          counts: GoalCounts.counts(),
          hook_failed: boolean(),
          task_ids: [integer()]
        }

  @type t :: %{agents: [Agent.t()], goals: [goal_entry()]}

  @doc """
  The person's agents and their goals (see the module doc), as `t:t/0`. Options:
  `:timezone` (default `"Etc/UTC"`), the zone the roster's "today" and "last
  7 days" counts are taken in, as `/agents` takes them in the viewer's, and
  `:max_tasks` and `:max_per_rule`, the caps on the tasks it reads
  (`Kanban.Agents.ShownTasks`). A live claim the task fetch leaves out still counts:
  the claims are read separately and merged in.

  A scope with no user sees no agents: the task fetch is only ever made for a
  person.
  """
  @spec overview(Scope.t() | nil, keyword()) :: t()
  def overview(scope, opts \\ [])

  def overview(%Scope{user: %User{}} = scope, opts) do
    {tasks, agents} = roster(scope, opts)

    %{agents: agents, goals: goals(tasks, failed_goals(scope))}
  end

  def overview(_scope, _opts), do: %{agents: [], goals: []}

  @doc """
  Whether a change to `task` can change `goals`, the goals `overview/2` listed, so that
  they have to be read again: `task` had an after-goal attempt, as a goal or before it was
  made a task, or it is one of `goals`' tasks, which a change may just have taken off its
  goal (D553).
  """
  @spec goals_changed_by?([goal_entry()], Task.t()) :: boolean()
  def goals_changed_by?(_goals, %Task{after_goal_result: %{}}), do: true

  def goals_changed_by?(goals, %Task{id: id, parent_id: parent_id}),
    do: Enum.any?(goals, &(&1.goal.id == parent_id or id in &1.task_ids))

  @doc """
  The Working count for the app's Agents tab: the roster `overview/2` returns,
  counted by `Kanban.Agents.working_count_from/1`. Each task an agent holds in
  Doing counts one (so an agent with two counts two, and the number can exceed
  the agents listed), each live session between tasks counts one, a task in
  Review counts nothing, and a board the plan does not unlock counts nowhere.
  The decisions summary's `agents_working` is this number. Takes the same
  options as `overview/2`; a scope with no user counts 0.
  """
  @spec working_count(Scope.t() | nil, keyword()) :: non_neg_integer()
  def working_count(scope, opts \\ [])

  def working_count(%Scope{user: %User{}} = scope, opts) do
    {_tasks, agents} = roster(scope, opts)
    Agents.working_count_from(agents)
  end

  def working_count(_scope, _opts), do: 0

  @doc """
  The plan check for the app's Agents tab: the person's plan must hold
  `:mobile_app` (design §10). `GET /api/me/agents` answers with it, and the
  live agent panel's view of what the apps receive (`KanbanWeb.AgentsLive.AppsView`)
  asks it too, so the panel never shows what the API would refuse. `opts`
  carries the `:surface` the refusal telemetry is tagged with.
  """
  @spec check_plan(Scope.t() | nil, [{:surface, Plans.surface()}]) ::
          :ok | {:error, {:plan_required, :mobile_app}}
  def check_plan(scope, opts), do: Plans.check_user(scope, :mobile_app, opts)

  # The one task set and roster both app surfaces read: the person's tasks,
  # with the live claims merged as `/agents` merges them, less every task on a
  # board the plan does not unlock. Claims are merged before the plan filter,
  # so a claim on a locked board is dropped with the rest of that board.
  # The live sessions between tasks (`Kanban.Agents.BetweenTasks`) are read
  # for the same boards and dropped on a locked board with its tasks, then
  # merged before dormant agents are left out, so an agent with a live
  # session is shown and counted.
  defp roster(scope, opts) do
    timezone = Keyword.get(opts, :timezone) || "Etc/UTC"
    claims = Agents.fetch_current_claims(scope: scope)
    sessions = BetweenTasks.fetch(scope: scope)

    tasks =
      [scope: scope, timezone: timezone]
      |> Keyword.merge(Keyword.take(opts, [:max_tasks, :max_per_rule]))
      |> Agents.fetch_tasks()
      |> Agents.merge_current_claims(claims)

    {tasks, sessions} = on_unlocked_boards(tasks, sessions)

    agents =
      tasks
      |> Agents.list_rolled_up_agents_from(timezone)
      |> BetweenTasks.merge(sessions)
      |> Agents.displayed_roster()

    {tasks, agents}
  end

  defp on_unlocked_boards([], []), do: {[], []}

  defp on_unlocked_boards(tasks, sessions) do
    unlocked =
      (tasks ++ sessions)
      |> Enum.map(& &1.board_id)
      |> Enum.uniq()
      |> Plans.unlocked_board_ids(:mobile_app)

    on_unlocked = &MapSet.member?(unlocked, &1.board_id)
    {Enum.filter(tasks, on_unlocked), Enum.filter(sessions, on_unlocked)}
  end

  defp failed_goals(scope) do
    failed = Agents.failed_goals(scope)
    unlocked = failed |> board_ids() |> Plans.unlocked_board_ids(:mobile_app)

    Enum.filter(failed, &MapSet.member?(unlocked, &1.board_id))
  end

  defp goals(tasks, failed) do
    case {goal_ids(tasks), Enum.map(failed, & &1.id)} do
      {[], []} -> []
      {held, failed} -> held |> listed_goals(board_ids(tasks), failed) |> with_counts()
    end
  end

  # The goals the roster's agents hold a live task under in Doing or Review.
  # An archived task left in either column is no agent on its goal now.
  defp goal_ids(tasks) do
    tasks
    |> Enum.filter(&(agent_task?(&1) and active?(&1) and live_child?(&1)))
    |> Enum.map(& &1.parent_id)
    |> Enum.uniq()
  end

  defp agent_task?(task),
    do:
      not is_nil(
        task.created_by_agent || task.completed_by_agent || Map.get(task, :claimed_by_agent)
      )

  defp active?(task), do: Agents.doing?(task) or Agents.in_review?(task)

  defp live_child?(task), do: Agents.unarchived?(task) and not is_nil(task.parent_id)

  defp board_ids(on_boards), do: on_boards |> Enum.map(& &1.board_id) |> Enum.uniq()

  # A goal an agent holds a task under must be open and on one of the boards
  # the roster was read from, so a parent on any other board never appears.
  # The failed goals are listed as the web page's own query gave them.
  defp listed_goals(held_ids, board_ids, failed_ids) do
    from(g in Task,
      join: c in assoc(g, :column),
      where: g.type == :goal and is_nil(g.archived_at),
      where:
        g.id in ^failed_ids or
          (g.id in ^held_ids and c.board_id in ^board_ids and g.status != :completed),
      order_by: [desc: g.inserted_at, desc: g.id],
      preload: [column: c]
    )
    |> Repo.all()
  end

  defp with_counts([]), do: []

  defp with_counts(goals) do
    children = goals |> Enum.map(& &1.id) |> GoalCounts.children_by_goal()

    Enum.map(goals, fn goal ->
      tasks = Map.get(children, goal.id, [])

      %{
        goal: goal,
        board_id: goal.column.board_id,
        counts: GoalCounts.counts(tasks),
        hook_failed: AfterGoalAttempt.failed?(goal),
        task_ids: Enum.map(tasks, & &1.id)
      }
    end)
  end
end
