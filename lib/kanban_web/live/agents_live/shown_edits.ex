defmodule KanbanWeb.AgentsLive.ShownEdits do
  @moduledoc """
  Whether an edit to a task changes what an Agents page shows of it (D538), decided
  without a query: the task as the edit's broadcast carries it is compared with what the
  page read before.

  `Kanban.Tasks.Broadcaster` sends an ordinary edit, such as a new title, on the board's
  topic alone, so not every edit reads every open page again. The wall
  (`KanbanWeb.AgentsLive.WallState.changed_by?/2`) and the agent's own page
  (`KanbanWeb.AgentsLive.Live`) ask here which of those edits matter to them.

  Only the tasks and the fields that show count. A new priority or description of a held
  task changes neither a tile nor the panel, so it is not an edit that shows. An
  association the broadcast did not load says nothing, so it never counts.

  Besides what is shown of one task, an agent's finished work counts in its totals and in
  the latest activity, however long ago it was. So a task an agent worked on also counts
  when an edit completes or reopens it.
  """

  alias Kanban.Agents.Claims
  alias Kanban.Agents.LivePanel
  alias Kanban.Agents.Rollup
  alias Kanban.Columns.Column
  alias Kanban.Tasks.Task

  # What a tile or a panel's card shows of a held task, or is worked out from, as the
  # roster's rows and a task both name it. Its column and its assignee are compared apart.
  @held_fields [:title, :identifier, :type, :status, :parent_id, :needs_review] ++
                 [:review_status, :archived_at, :created_by_agent, :completed_by_agent]

  # What a row of Finished today shows, or is worked out from. When the task was completed
  # changes with its status, which `WallState` follows.
  @finished_fields [:title, :identifier, :needs_review, :review_status, :completed_by_agent]

  # What the panel shows of a card's goal, and of a task the agent finished earlier.
  @goal_fields [:title, :identifier]
  @past_fields [:title, :identifier, :time_spent_minutes]

  @doc """
  Whether an edit to `task` changes the wall's tiles, the open panel, the latest activity
  or a row of Finished today. It goes by every agent of the page, so also by a task whose
  tile the chosen status hides.
  """
  @spec on_wall?(map(), Task.t()) :: boolean()
  def on_wall?(%{agent_panel: panel, board_id: board_id} = assigns, task) do
    tasks_edited?(assigns, row(assigns.task_sets, task), task) or
      tile_goal_edited?(assigns.goal_targets, task) or
      on_panel?(panel, task, board_id && [board_id])
  end

  defp tasks_edited?(%{agents: agents, finished_today: finished}, row, task) do
    held = Enum.flat_map(agents, & &1.current_tasks)

    held_edited?(held, row, task) or finished_edited?(finished, row, task) or
      completion_edited?(row, task)
  end

  # What the page read of `task`, if it did.
  defp row(%{roster_tasks: rows}, %{id: id}), do: Enum.find(rows, &(&1.id == id))

  @doc """
  Whether an edit to `task` changes `panel`: a task of one of its cards, the goal a card
  names, a task the agent finished earlier, or one it holds again and has no card for.
  Without a panel nothing does.

  `board_ids` are the boards the panel is read from, nil for every one the page hears of.
  A task on another board never gets a card, so no edit of it counts.
  """
  @spec on_panel?(LivePanel.t() | nil, Task.t(), Enumerable.t() | nil) :: boolean()
  def on_panel?(nil, _task, _board_ids), do: false

  def on_panel?(%{cards: cards, header: header, source: %{sets: sets}} = panel, task, board_ids) do
    held = Enum.map(cards, & &1.task)
    row = row(sets, task)

    held_edited?(held, row, task) or details_edited?(held, task) or
      named_edited?(panel, task) or joins?(held, header, task, board_ids) or
      (completed_by?(row, header) and completion_edited?(row, task))
  end

  defp named_edited?(%{cards: cards, last_completed: last, earlier_today: earlier}, task) do
    goals = for %{goal: %{} = goal} <- cards, do: goal

    one_edited?(goals, task, @goal_fields) or
      one_edited?(List.wrap(last) ++ earlier, task, @past_fields)
  end

  defp one_edited?(shown, task, fields),
    do: Enum.any?(shown, &(&1.id == task.id and differs?(&1, task, fields)))

  # A tile names its goal by the identifier alone.
  defp tile_goal_edited?(goal_targets, %{id: id} = task) do
    case goal_targets do
      %{^id => %{goal: goal}} -> differs?(goal, task, [:identifier])
      _no_tile_names_it -> false
    end
  end

  defp held_edited?(held, row, task) do
    one_of?(held, row) and
      (differs?(row, task, @held_fields) or moved?(row, task) or reassigned?(row, task))
  end

  defp finished_edited?(finished, row, task),
    do: one_of?(finished, row) and differs?(row, task, @finished_fields)

  defp one_of?(_shown, nil), do: false
  defp one_of?(shown, %{id: id}), do: Enum.any?(shown, &(&1.id == id))

  # The latest activity lists the move to Review of a finished task that needs one.
  defp completion_edited?(%{status: :completed} = row, task),
    do: agents_work?(row) and differs?(row, task, [:status, :needs_review])

  defp completion_edited?(%{} = row, %{status: :completed}), do: agents_work?(row)
  defp completion_edited?(_row, _task), do: false

  defp agents_work?(row), do: (row.completed_by_agent || row.claimed_by_agent) != nil

  defp completed_by?(nil, _header), do: false
  defp completed_by?(row, header), do: row |> Claims.completer() |> agent?(header)

  defp on_board?(%{column: %Column{board_id: id}}, board_ids),
    do: board_ids == nil or Enum.member?(board_ids, id)

  defp on_board?(_task_without_its_column, _board_ids), do: false

  # A claimed task assigned back to the agent's owner. The broadcast carries the
  # assignee's id, and no more of the assignee is needed to know whose agent it is.
  defp joins?(held, header, task, board_ids) do
    on_board?(task, board_ids) and not one_of?(held, task) and not deleted?(task) and
      task |> with_owner() |> Claims.claimer_identity() |> agent?(header)
  end

  defp with_owner(%{assigned_to_id: nil} = task), do: %{task | assigned_to: nil}

  defp with_owner(%{assigned_to_id: id} = task),
    do: %{task | assigned_to: %{id: id, name: nil, email: nil}}

  defp agent?(nil, _header), do: false

  defp agent?(identity, header),
    do: Rollup.rolled_identity(identity) == {header.name, header.owner_key}

  defp details_edited?(held, %{id: id, complexity: complexity, key_files: key_files}) do
    Enum.any?(held, fn card ->
      card.id == id and {card.complexity, card.key_file_count} != {complexity, length(key_files)}
    end)
  end

  # A deleted task carries the fields it had.
  defp differs?(shown, task, fields),
    do: deleted?(task) or Enum.any?(fields, &(Map.fetch!(shown, &1) != Map.fetch!(task, &1)))

  defp deleted?(task), do: Ecto.get_meta(task, :state) == :deleted

  defp moved?(%{column: %{name: shown}}, %{column: %Column{name: name}}), do: name != shown
  defp moved?(_row, _task_without_its_column), do: false

  defp reassigned?(%{assigned_to: nil}, %{assigned_to_id: id}), do: id != nil
  defp reassigned?(%{assigned_to: %{id: shown}}, %{assigned_to_id: id}), do: id != shown
end
