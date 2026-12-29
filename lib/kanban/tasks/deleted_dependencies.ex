defmodule Kanban.Tasks.DeletedDependencies do
  @moduledoc """
  Takes the identifiers of deleted tasks out of archived tasks' dependencies (D586).

  A delete is refused while a live task depends on what it deletes, but an archived
  one does not count. Restored later, that task would wait for a task that is gone,
  or for an unrelated new one that was given the same identifier.
  """

  import Ecto.Query, warn: false

  alias Kanban.Repo
  alias Kanban.Tasks.Dependencies
  alias Kanban.Tasks.Task

  @doc """
  Drops `identifiers`, just deleted from the board `board_id`, from its archived
  tasks. Call it in the transaction of the delete, before a new task can be given one
  of them.
  """
  @spec drop_from_archived([String.t()], integer()) :: :ok
  def drop_from_archived(identifiers, board_id) do
    from(t in Task,
      join: c in assoc(t, :column),
      where: c.board_id == ^board_id and not is_nil(t.archived_at),
      where: fragment("? && ?::varchar[]", t.dependencies, ^identifiers),
      order_by: t.id,
      preload: [column: c]
    )
    |> Repo.all()
    |> Enum.each(&(&1 |> Ecto.Changeset.change() |> drop(identifiers) |> Repo.update!()))
  end

  @doc """
  Drops the dependencies that name no task on the board from the changeset of a task
  about to be restored: those deleted before `drop_from_archived/2` existed, or by the
  retention purge.
  """
  @spec drop_missing(Ecto.Changeset.t()) :: Ecto.Changeset.t()
  def drop_missing(%Ecto.Changeset{data: task} = changeset) do
    case Dependencies.missing_on_board(task.dependencies || [], task.column_id) do
      [] -> changeset
      missing -> drop(changeset, missing)
    end
  end

  # A blocked task that waits for nothing unfinished any more is unblocked with it,
  # since no completion would do that later.
  defp drop(%Ecto.Changeset{data: task} = changeset, identifiers) do
    task = Repo.preload(task, :column)
    dependencies = Enum.reject(task.dependencies, &(&1 in identifiers))

    Ecto.Changeset.change(changeset,
      dependencies: dependencies,
      status: Dependencies.status_under(task, dependencies)
    )
  end
end
