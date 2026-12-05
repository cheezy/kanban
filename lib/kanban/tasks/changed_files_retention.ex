defmodule Kanban.Tasks.ChangedFilesRetention do
  @moduledoc """
  The rule for how long a task keeps its uploaded diff (`changed_files`).

  A diff exists only to support a human review, so a task keeps it only while
  that review can still happen (W2985, W2986, W2987). It is cleared when:

    * `needs_review` is switched from `true` to `false`
      (`on_review_dropped/1`);
    * the task moves into a Done-stage column by any path — a board drag, a
      bulk move, an API completion, an approved review or the after-goal grace
      worker (`for_stage/1` for `update_all` writes, `clear/1` for
      changeset writes), or an edit that sets `column_id` directly
      (`on_move_to_done/1`);
    * the task is archived (`on_archive/1`, plus an explicit
      `changed_files: []` in the bulk `update_all` archive).

  A move between columns that are not Done never clears the diff, so a task
  still waiting in Review keeps it. The clearing always runs inside the write
  that makes the transition, so a write that fails or rolls back keeps the
  diff. The rule lives here in Elixir, not in a database trigger, so every
  writer that applies it is visible from its call sites.
  """

  alias Ecto.Changeset
  alias Kanban.Columns.Column
  alias Kanban.Columns.Stage
  alias Kanban.Repo
  alias Kanban.Reviews

  @doc """
  Clears `changed_files` on `changeset` unconditionally.

  Uses `force_change/3` because a `[]` equal to the loaded struct's value would
  otherwise be dropped from the changeset, leaving in place a diff uploaded
  after the struct was loaded.
  """
  @spec clear(Changeset.t()) :: Changeset.t()
  def clear(%Changeset{} = changeset), do: Changeset.force_change(changeset, :changed_files, [])

  @doc """
  Clears `changed_files` when the changeset switches `needs_review` to `false`.

  `cast/4` records only a real change, so `false -> true` and an unchanged
  flag leave the diff alone.
  """
  @spec on_review_dropped(Changeset.t()) :: Changeset.t()
  def on_review_dropped(%Changeset{} = changeset) do
    case Changeset.fetch_change(changeset, :needs_review) do
      {:ok, false} -> clear(changeset)
      _ -> changeset
    end
  end

  @doc """
  Clears `changed_files` when the changeset archives the task, that is sets
  `archived_at` to a non-nil value. Unarchiving keeps the field as it is.
  """
  @spec on_archive(Changeset.t()) :: Changeset.t()
  def on_archive(%Changeset{} = changeset) do
    case Changeset.fetch_change(changeset, :archived_at) do
      {:ok, archived_at} when not is_nil(archived_at) -> clear(changeset)
      _ -> changeset
    end
  end

  @doc """
  Clears `changed_files` when the changeset moves the task into a Done-stage
  column by changing `column_id` directly, as an edit save may, instead of
  going through `Kanban.Tasks.Positioning`. An invalid changeset is returned
  as it is, without reading the column, since it is never written.
  """
  @spec on_move_to_done(Changeset.t()) :: Changeset.t()
  def on_move_to_done(%Changeset{valid?: false} = changeset), do: changeset

  def on_move_to_done(%Changeset{} = changeset) do
    with {:ok, column_id} when not is_nil(column_id) <-
           Changeset.fetch_change(changeset, :column_id),
         %Column{} = column <- Repo.get(Column, column_id),
         :done <- Stage.for_column(column) do
      clear(changeset)
    else
      _ -> changeset
    end
  end

  @doc """
  The ids of the Done-stage columns on the board of the task with `task_id`,
  by the `Kanban.Columns.Stage` rule. Empty when the task does not exist.
  """
  @spec done_column_ids(integer()) :: [integer()]
  def done_column_ids(task_id) do
    import Ecto.Query

    from(c in Column,
      join: own in Column,
      on: own.board_id == c.board_id,
      join: t in Kanban.Tasks.Task,
      on: t.column_id == own.id,
      where: t.id == ^task_id,
      select: {c.id, c.name}
    )
    |> Repo.all()
    |> Enum.filter(fn {_id, name} -> Stage.known_stage(name) == :done end)
    |> Enum.map(fn {id, _name} -> id end)
  end

  @doc """
  True when `task`'s diff may be handed out, that is only while the task waits
  in Review for a human decision (W2988): `Kanban.Reviews.pending_review?/1`
  holds (`needs_review` is `true`, the task is not archived, its
  `review_status` is `nil` or `:pending` and its column is named Review) and
  the task is not `:completed`.

  Every other task gets nothing: one still in Doing, one sent back for
  changes, a decided or Done task, and a Done task that still holds a diff
  from before the clearing rules existed, which stays hidden until cleanup
  runs. Pure and fail-closed: an unloaded column is never read, so it never
  qualifies.
  """
  @spec servable?(map()) :: boolean()
  def servable?(task), do: Reviews.pending_review?(task) and Map.get(task, :status) != :completed

  @doc """
  The tasks for which `servable?/1` holds, as a query: its SQL form, built on
  `Kanban.Reviews.pending_review_query/1`. `Kanban.Tasks.ChangedFilesPurge`
  clears the diff of every task outside it.
  """
  @spec servable_query() :: Ecto.Query.t()
  def servable_query do
    import Ecto.Query

    Kanban.Tasks.Task
    |> Reviews.pending_review_query()
    |> where([t], t.status != :completed)
  end

  @doc """
  `task`'s `changed_files` when `servable?/1` holds, else `[]`. The task API
  (`KanbanWeb.API.TaskJSON`) renders the diff through this, so no response
  hands out a diff once the review is over, even to the task's owner (W2988).
  """
  @spec servable_changed_files(map()) :: list()
  def servable_changed_files(task) do
    if servable?(task), do: task.changed_files || [], else: []
  end

  @doc """
  The extra `update_all` fields for a task moving into a column of `stage`
  (see `Kanban.Columns.Stage`): `%{changed_files: []}` for `:done`, and
  nothing for every other stage.
  """
  @spec for_stage(atom()) :: map()
  def for_stage(:done), do: %{changed_files: []}
  def for_stage(_stage), do: %{}
end
