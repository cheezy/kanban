defmodule Kanban.Tasks.ColumnGoals do
  @moduledoc """
  The goals of one page of a column, for the app's Boards tab (W3031).

  `Kanban.Tasks.Queries.list_column_page/3` lists a column's work and defect
  cards. Each card names its goal by `parent_id`, and this module lists those
  goals beside the page so the app can draw a goal card above its tasks: one
  entry per goal that parents at least one task on the page, in the order its
  first task appears, with only its `id`, `identifier`, `title`, `done` and
  `total`.

  The counts follow the web board's goal card
  (`KanbanWeb.BoardLive.Goals.compute_goal_progress/2`), narrowed to the
  card types the app lists:

    * `total` counts the goal's live (unarchived) work and defect children on
      the board, in any column.
    * `done` counts those of them whose status is `:completed`.

  An archived child counts in neither. This deliberately differs from
  `Kanban.Tasks.GoalCounts`, which keeps archived completed children for the
  goal's own Done/Total.

  A goal that is archived, or that sits on another board, is never listed,
  though its tasks keep their `parent_id`. The caller passes the board of a
  column it has already authorized, and every lookup here is scoped to that
  board, so a goal is never read by id alone.

  Loading costs one query whatever the number of goals, and none when no task
  on the page has a goal: the counts are a grouped subquery joined to the
  goals, never a query per goal.
  """

  import Ecto.Query, warn: false

  alias Kanban.Repo
  alias Kanban.Tasks.Task

  @type goal :: %{
          id: integer(),
          identifier: String.t(),
          title: String.t(),
          done: non_neg_integer(),
          total: non_neg_integer()
        }

  @doc """
  The goals of `tasks` on the board `board_id`, in the order their first task
  appears in `tasks`. Returns `[]` without a query when no task has a goal.
  """
  @spec for_page([Task.t()], integer()) :: [goal()]
  def for_page(tasks, board_id) when is_list(tasks) and is_integer(board_id) do
    case parent_ids(tasks) do
      [] -> []
      parent_ids -> parent_ids |> load_goals(board_id) |> in_page_order(parent_ids)
    end
  end

  defp parent_ids(tasks) do
    tasks
    |> Enum.map(& &1.parent_id)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  defp load_goals(parent_ids, board_id) do
    counts =
      from(c in Task,
        join: cc in assoc(c, :column),
        where: c.parent_id in ^parent_ids and cc.board_id == ^board_id,
        where: c.type in [:work, :defect] and is_nil(c.archived_at),
        group_by: c.parent_id,
        select: %{
          parent_id: c.parent_id,
          total: count(c.id),
          done: filter(count(c.id), c.status == :completed)
        }
      )

    from(g in Task,
      join: gc in assoc(g, :column),
      left_join: s in subquery(counts),
      on: s.parent_id == g.id,
      where: g.id in ^parent_ids and g.type == :goal and is_nil(g.archived_at),
      where: gc.board_id == ^board_id,
      select: %{
        id: g.id,
        identifier: g.identifier,
        title: g.title,
        done: coalesce(s.done, 0),
        total: coalesce(s.total, 0)
      }
    )
    |> Repo.all()
  end

  defp in_page_order(goals, parent_ids) do
    index = parent_ids |> Enum.with_index() |> Map.new()
    Enum.sort_by(goals, &Map.fetch!(index, &1.id))
  end
end
