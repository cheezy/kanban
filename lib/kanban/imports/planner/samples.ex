defmodule Kanban.Imports.Planner.Samples do
  @moduledoc """
  The sample cards of the preview (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  section 18): a few of the tasks Import would write to one board, chosen so
  that every column and every type the board gets is among them.

  `pick/2` takes the first task of each type in each column, in staging
  order, a goal being a type too. That is one card for each group the board
  gets, and so at most `max_per_board/0`. An archived task, which the board
  does not show, stands for its group only when the group has nothing else.

  A sample says what `Kanban.Imports.Writer` would write, by the same rules
  as `Kanban.Imports.Writer.BoardPlan`: the column a goal's children place it
  in, the `:blocked` status, the labels merged on the board, the goal above a
  task when it is on the same board, and the identifier, since the board is
  always a new one whose identifiers start at 1. When the epic above a task
  becomes a goal on another board, the task gets no goal, and `goal_elsewhere`
  says where the goal is.

  Three things are left out on purpose. The assignee, because people are
  matched again while Import runs. The description, which can be long and can
  hold a credential. And a title or a label's name that looks like it holds a
  credential, or was cut from Jira text that does
  (`Kanban.Imports.Planner.CredentialScan`), which is nil here; the preview
  already warns about that issue.

  Pure and deterministic: Import compares the plan it builds with the one the
  page showed (`Kanban.Imports.start_import/3`), samples included. Keys,
  titles and labels are untrusted Jira text and stay strings.
  """

  alias Kanban.Imports.Item
  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Apply
  alias Kanban.Imports.Mapping.Graph
  alias Kanban.Imports.Mapping.Hierarchy
  alias Kanban.Imports.Planner.CredentialScan
  alias Kanban.Imports.Writer.History
  alias Kanban.Tasks.Identifiers

  # What a card shows of the mapped task. Never the description.
  @card_attrs [:type, :priority, :status, :needs_review, :review_status, :completed_at]

  # The order of the types in a column: the board puts goals first.
  @types [:goal, :work, :defect]

  @claimed_statuses [:in_progress, :completed]

  @typedoc """
  One sample. `attrs` holds the task's fields the card shows, with the
  `title` nil when it looks like it holds a credential, as a label's name is.
  `goal` is the goal a task is under, `goal_elsewhere` the epic's key and its
  board when that goal is on another one, and `children` a goal's live tasks on
  the board.
  """
  @type sample :: %{
          key: String.t(),
          identifier: String.t(),
          column: String.t(),
          archived?: boolean(),
          attrs: %{atom() => term()},
          labels: [%{name: String.t() | nil, color: String.t()}],
          dependencies: [String.t()],
          goal: %{identifier: String.t(), title: String.t() | nil} | nil,
          goal_elsewhere: placed_goal() | nil,
          children: %{total: non_neg_integer(), completed: non_neg_integer()} | nil
        }

  @typedoc "An epic written as a goal: its key, and the project of its board."
  @type placed_goal :: %{key: String.t(), project: String.t()}

  @typedoc "What the samples of every board need to know about the whole run."
  @type context :: %{
          by_id: %{String.t() => Item.t()},
          goal_columns: %{String.t() => String.t()},
          goals: %{String.t() => placed_goal()},
          dependencies: %{String.t() => [String.t()]},
          mapping: Mapping.t()
        }

  @type written :: {Item.t(), Apply.result()}

  @doc "The most sample cards one board gets: one for each type in each column."
  @spec max_per_board() :: pos_integer()
  def max_per_board, do: length(Mapping.columns()) * length(@types)

  @doc """
  The context of a run mapped by `Kanban.Imports.Planner.map_run/2`, given
  the function that says which board an item belongs to
  (`Kanban.Imports.Planner.board_of/1`).
  """
  @spec context(map(), (Item.t() -> String.t())) :: context()
  def context(mapped, board_of) when is_function(board_of, 1) do
    opts = [board_of: board_of, parents: mapped.parents]

    %{
      by_id: Map.new(mapped.parents ++ mapped.items, &{&1.external_id, &1}),
      goal_columns: Graph.goal_columns(mapped.items, mapped.results, opts),
      goals: placed_goals(mapped, board_of),
      dependencies: mapped.dependencies.dependencies,
      mapping: mapped.mapping
    }
  end

  # Every goal the run writes, on whichever board.
  defp placed_goals(mapped, board_of) do
    for {item, %{valid?: true, skip?: false, attrs: %{type: :goal}}} <-
          Enum.zip(mapped.items, mapped.results),
        into: %{} do
      project = Map.get(mapped.goal_boards, item.external_id) || board_of.(item)
      {item.external_id, %{key: item.external_key, project: project}}
    end
  end

  @doc """
  The samples of a board from the items `written` to it with their results,
  in staging order, `:blocked` already set
  (`Kanban.Imports.Mapping.Graph.put_blocked/2`). See the module
  documentation for which are chosen. Returned by column, then type.
  """
  @spec pick([written()], context()) :: [sample()]
  def pick(written, context) when is_list(written) do
    written = Enum.map(written, &place_goal(&1, context.goal_columns))
    board = board(written, context)

    written
    |> choose()
    |> Enum.sort_by(&order/1)
    |> Enum.map(&sample(&1, board, context))
  end

  # -- choosing ----------------------------------------------------------------

  # A goal goes in the column its children place it in, else in its own.
  defp place_goal({item, %{attrs: %{type: :goal}} = result}, goal_columns),
    do: {item, %{result | column: Map.get(goal_columns, item.external_id) || result.column}}

  defp place_goal(task, _goal_columns), do: task

  # The first of each group, live ones first and each part in staging order.
  defp choose(written) do
    written
    |> Enum.sort_by(&archived?/1)
    |> Enum.uniq_by(&order/1)
  end

  defp archived?({_item, result}), do: result.archive != nil

  defp goal?({_item, result}), do: result.attrs.type == :goal

  # A sample's group, its column and type, as their places on the board.
  defp order({_item, result}) do
    {Enum.find_index(Mapping.columns(), &(&1 == result.column)),
     Enum.find_index(@types, &(&1 == result.attrs.type))}
  end

  # -- the board ---------------------------------------------------------------

  defp board(written, context) do
    {goals, tasks} = Enum.split_with(written, &goal?/1)
    goal_ids = goal_ids(tasks, context)

    %{
      identifiers: identifiers(written),
      goals: Map.new(goals, fn {item, _result} = goal -> {item.external_id, goal} end),
      goal_ids: goal_ids,
      children: children(tasks, goal_ids),
      labels: labels(written)
    }
  end

  # The epic above each task, on this board or another.
  defp goal_ids(tasks, context) do
    Map.new(tasks, fn {item, _result} ->
      {item.external_id, Hierarchy.goal_of(item, context.by_id)}
    end)
  end

  # Each item's identifier on the new board: its number among its type.
  defp identifiers(written) do
    {identifiers, _counts} =
      Enum.map_reduce(written, %{}, fn {item, %{attrs: %{type: type}}}, counts ->
        number = Map.get(counts, type, 0) + 1
        {{item.external_id, Identifiers.identifier(type, number)}, Map.put(counts, type, number)}
      end)

    Map.new(identifiers)
  end

  # Each goal's progress, over its live tasks as the board counts them.
  defp children(tasks, goal_ids) do
    for {item, %{archive: nil} = result} <- tasks, reduce: %{} do
      children ->
        done = if result.attrs.status == :completed, do: 1, else: 0

        Map.update(
          children,
          Map.fetch!(goal_ids, item.external_id),
          %{total: 1, completed: done},
          &%{total: &1.total + 1, completed: &1.completed + done}
        )
    end
  end

  # Labels that differ only in case are one label on the board, with the first
  # name and color seen.
  defp labels(written) do
    for {_item, result} <- written, label <- result.labels, reduce: %{} do
      labels -> Map.put_new(labels, Mapping.label_key(label.name), label)
    end
  end

  # -- a sample ----------------------------------------------------------------

  defp sample({item, result} = written, board, context) do
    %{
      key: item.external_key,
      identifier: Map.fetch!(board.identifiers, item.external_id),
      column: result.column,
      archived?: archived?(written),
      attrs: attrs(written, context.mapping),
      labels: board_labels(written, board.labels),
      dependencies: dependencies(item, board, context),
      goal: goal(item, board),
      goal_elsewhere: goal_elsewhere(item, board, context.goals),
      children: progress(written, board)
    }
  end

  defp attrs({item, result} = written, mapping) do
    result.attrs
    |> Map.take(@card_attrs)
    |> Map.put(:title, title(written))
    |> put_claimed_at(item, mapping, goal?(written))
  end

  defp title({item, %{attrs: %{title: title}}}),
    do: if(CredentialScan.secret_title?(item, title), do: nil, else: title)

  # The card shows how long a finished task took from being claimed.
  defp put_claimed_at(%{status: status} = attrs, item, mapping, false)
       when status in @claimed_statuses,
       do: Map.put(attrs, :claimed_at, History.claimed_at(item, mapping))

  defp put_claimed_at(attrs, _item, _mapping, _goal?), do: attrs

  defp board_labels({item, result}, on_board) do
    result.labels
    |> Enum.uniq_by(&Mapping.label_key(&1.name))
    |> Enum.map(&board_label(&1, item, on_board))
  end

  # Both spellings are checked: the board's can come from another issue.
  defp board_label(%{name: own_name}, item, on_board) do
    label = Map.fetch!(on_board, Mapping.label_key(own_name))
    secret? = Enum.any?([own_name, label.name], &CredentialScan.secret_label?(item, &1))
    if secret?, do: %{label | name: nil}, else: label
  end

  defp dependencies(item, board, context) do
    for id <- Map.get(context.dependencies, item.external_id, []),
        identifier = Map.get(board.identifiers, id),
        do: identifier
  end

  # Only a goal on this board: a task loses one that is on another.
  defp goal(item, board) do
    goal_id = Map.get(board.goal_ids, item.external_id)

    case Map.get(board.goals, goal_id) do
      nil -> nil
      written -> %{identifier: Map.fetch!(board.identifiers, goal_id), title: title(written)}
    end
  end

  defp goal_elsewhere(item, board, goals) do
    goal_id = Map.get(board.goal_ids, item.external_id)
    if not Map.has_key?(board.goals, goal_id), do: Map.get(goals, goal_id)
  end

  defp progress({item, _result} = written, board) do
    if goal?(written),
      do: Map.get(board.children, item.external_id, %{total: 0, completed: 0})
  end
end
