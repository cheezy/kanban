defmodule Kanban.Imports.Writer.Duplicates do
  @moduledoc """
  The two parts of an imported duplicate that need another task to be
  written first (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 13.2).
  `Kanban.Imports.Mapping.Closed` has already decided how each is archived.

    * A duplicate whose original is on **the same board** is inserted live and
      archived by `archive_duplicates/4` once both have an id, inside
      `Kanban.Imports.Writer`'s transaction.
    * A duplicate whose original is on **another board** is archived as won't
      do with a note. `name_originals/2` adds the original's task to that
      note when this run has already written its board. The boards of a run
      are written in any order, and a note is not changed later, so a
      duplicate written first names the Jira key alone.

  The archive goes through `Kanban.Tasks.Task.archive_changeset/2` and a
  plain update, never `Kanban.Tasks.Archiving`, which broadcasts, sends
  telemetry and archives a goal's children.
  """

  import Ecto.Query, only: [from: 2]

  alias Ecto.Changeset
  alias Kanban.Boards.Board
  alias Kanban.Columns.Column
  alias Kanban.Imports.Run
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Writer.BoardPlan
  alias Kanban.Repo
  alias Kanban.Tasks.Task

  @doc """
  `plan` with the note of each duplicate whose original is a task on another
  board `run` has already written ended by that task and its board: *Imported:
  duplicate of PAY-12 (W12 on Payments)*.
  """
  @spec name_originals(BoardPlan.t(), Run.t()) :: BoardPlan.t()
  def name_originals(%BoardPlan{} = plan, %Run{} = run) do
    originals = (plan.goals ++ plan.tasks) |> other_originals() |> written_originals(run)
    name = fn entries -> Enum.map(entries, &name_original(&1, originals)) end

    %{plan | goals: name.(plan.goals), tasks: name.(plan.tasks)}
  end

  defp other_originals(entries) do
    for %{archive: %{reason: :wontdo, original_id: id}} <- entries, is_binary(id), do: id
  end

  defp written_originals([], _run), do: %{}

  defp written_originals(external_ids, %Run{id: run_id}) do
    from(l in TaskLink,
      join: t in Task,
      on: t.id == l.task_id,
      join: c in Column,
      on: c.id == t.column_id,
      join: b in Board,
      on: b.id == c.board_id,
      where: l.run_id == ^run_id and l.external_id in ^external_ids,
      select: {l.external_id, {t.identifier, b.name}}
    )
    |> Repo.all()
    |> Map.new()
  end

  defp name_original(%{archive: %{reason: :wontdo, original_id: id} = archive} = entry, originals)
       when is_map_key(originals, id) do
    {identifier, board} = Map.fetch!(originals, id)
    %{entry | archive: %{archive | note: "#{archive.note} (#{identifier} on #{board})"}}
  end

  defp name_original(entry, _originals), do: entry

  @doc """
  Archives the task of each entry that duplicates another on this board, at
  `now`, the import time (section 14.6). `task_ids` maps an entry's
  `external_id` to its task's id.

  Returns `{:ok, count}`, or `{:error, {:invalid_row, external_key,
  changeset}}` for the first one refused.
  """
  @spec archive_duplicates(
          Ecto.Repo.t(),
          [BoardPlan.entry()],
          %{String.t() => integer()},
          DateTime.t()
        ) :: {:ok, non_neg_integer()} | {:error, {:invalid_row, String.t(), Changeset.t()}}
  def archive_duplicates(repo, entries, task_ids, %DateTime{} = now) when is_list(entries) do
    duplicates = same_board(entries, task_ids)
    tasks = load_tasks(repo, duplicates)

    Enum.reduce_while(duplicates, {:ok, 0}, fn {key, id, original_id}, {:ok, count} ->
      changeset = tasks |> Map.fetch!(id) |> archive_changeset(original_id, now)
      changeset |> repo.update() |> next(key, count)
    end)
  end

  defp next({:ok, _archived}, _key, count), do: {:cont, {:ok, count + 1}}

  defp next({:error, changeset}, key, _count),
    do: {:halt, {:error, {:invalid_row, key, changeset}}}

  # The key, the task id and the original's task id of each such duplicate.
  defp same_board(entries, task_ids) do
    for %{archive: %{reason: :duplicate} = archive} = entry <- entries do
      {entry.external_key, Map.fetch!(task_ids, entry.external_id),
       Map.fetch!(task_ids, archive.original_id)}
    end
  end

  defp load_tasks(_repo, []), do: %{}

  defp load_tasks(repo, duplicates) do
    ids = for {_key, id, _original_id} <- duplicates, do: id
    from(t in Task, where: t.id in ^ids) |> repo.all() |> Map.new(&{&1.id, &1})
  end

  # The update keeps the time the task was written: a later one would count
  # as an edit made in Stride (`Kanban.Imports.Undo.Changes`).
  defp archive_changeset(task, original_id, now) do
    task
    |> Task.archive_changeset(%{
      archived_at: now,
      archive_reason: :duplicate,
      duplicate_of_id: original_id
    })
    |> Changeset.force_change(:updated_at, task.updated_at)
  end
end
