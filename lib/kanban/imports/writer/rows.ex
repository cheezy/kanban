defmodule Kanban.Imports.Writer.Rows do
  @moduledoc """
  The labels, goals, tasks and task labels of one imported board, written
  inside `Kanban.Imports.Writer`'s transaction
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 13.1, 14.6 and 16.3).

  Every row goes through its changeset before anything is inserted, and
  the first row a changeset refuses stops the step with
  `{:error, {:invalid_row, key, changeset}}`, so the caller's transaction
  rolls the whole board back. Goals, tasks and task labels are then
  inserted with `Repo.insert_all/3` in chunks of 500.

  Nothing here broadcasts, notifies, checks a WIP limit or places a goal:
  labels are inserted through `Kanban.Labels.Label.changeset/2` rather than
  `Kanban.Labels`, and dependencies and blocked status are set on the rows
  before insert rather than through `Kanban.Tasks.Dependencies`.
  """

  alias Ecto.Changeset
  alias Kanban.Columns.Column
  alias Kanban.Labels.Label
  alias Kanban.Labels.TaskLabel
  alias Kanban.Tasks.Task

  @chunk_size 500

  @typedoc "What a goal or task row needs besides its plan entry."
  @type context :: %{
          identifier: String.t(),
          parent_id: integer() | nil,
          dependencies: [String.t()],
          actor_id: integer(),
          assignee_id: integer() | nil,
          now: DateTime.t()
        }

  @doc "The number of rows each `insert_all` writes at most."
  @spec chunk_size() :: pos_integer()
  def chunk_size, do: @chunk_size

  @doc """
  A UTC `at` as the naive time, to the second, that a row's `inserted_at`
  holds (section 14.6).

      iex> Kanban.Imports.Writer.Rows.naive_second(~U[2026-10-02 10:00:00.123456Z])
      ~N[2026-10-02 10:00:00]
  """
  @spec naive_second(DateTime.t()) :: NaiveDateTime.t()
  def naive_second(%DateTime{} = at),
    do: at |> DateTime.to_naive() |> NaiveDateTime.truncate(:second)

  @doc """
  The row to insert for a goal or task `entry` of
  `Kanban.Imports.Writer.BoardPlan` in `column`, validated by
  `Kanban.Tasks.Task.changeset/2`. Returns `{:ok, row}` with every schema
  field but `id`, or `{:error, changeset}`.

  The task is created by the importing user with `created_via: :import`,
  and created when Jira created it (section 14.6), with the `dependencies`
  the context names (identifiers pre-generated for the whole board), so the
  changeset checks them too.
  A task in Review gets `review_requested_at` = `now`, the import time, so
  the review queue does not show it as overdue (section 13.1); no review
  decision is created.

  It is assigned to the context's `assignee_id`, or to nobody. A task that was
  done was completed by that person too (section 13.2); a goal, and an issue
  closed without being done, was completed by nobody.

  An entry whose `archive` (`t:Kanban.Imports.Mapping.Closed.archive/0`) is
  won't do or cancelled is inserted archived at `now`, the import time, so the
  archived task retention period starts at the import; `completed_at` keeps
  Jira's date (section 14.6). It is archived by nobody, as the import's history
  names no actor either. A `:duplicate` is inserted live: its original may have
  no id yet (`Kanban.Imports.Writer.Duplicates`).
  """
  @spec task_row(Column.t(), map(), context()) :: {:ok, map()} | {:error, Changeset.t()}
  def task_row(%Column{} = column, entry, %{now: now} = context) do
    now = DateTime.truncate(now, :second)

    column
    |> task_struct(entry, now)
    |> Task.changeset(task_attrs(entry, %{context | now: now}))
    |> Changeset.apply_action(:insert)
    |> case do
      {:ok, task} -> {:ok, Map.take(task, Task.__schema__(:fields) -- [:id])}
      {:error, changeset} -> {:error, changeset}
    end
  end

  # What the task changeset does not cast: the column, the Jira creation
  # time and the time it entered the review queue.
  defp task_struct(column, entry, now) do
    %Task{
      column_id: column.id,
      inserted_at: naive_second(entry.created_at || now),
      updated_at: DateTime.to_naive(now),
      review_requested_at: if(entry.attrs[:needs_review], do: now)
    }
  end

  defp task_attrs(entry, context) do
    entry.attrs
    |> Map.merge(%{
      position: entry.position,
      identifier: context.identifier,
      parent_id: context.parent_id,
      created_by_id: context.actor_id,
      created_via: :import,
      dependencies: context.dependencies,
      assigned_to_id: context.assignee_id,
      completed_by_id: if(done?(entry), do: context.assignee_id)
    })
    |> Map.merge(archive_attrs(entry, context.now))
  end

  defp done?(%{attrs: %{type: :goal}}), do: false
  defp done?(%{archive: %{}}), do: false
  defp done?(%{attrs: %{status: status}}), do: status == :completed

  # Never Jira's date: the retention purge counts from archived_at, so an old
  # one would delete the task on the first sweep after the import.
  defp archive_attrs(%{archive: %{reason: reason, note: note}}, now) when reason != :duplicate,
    do: %{archived_at: now, archive_reason: reason, archive_note: note}

  defp archive_attrs(_entry, _now), do: %{}

  @doc """
  Builds a row for each of `entries` with `fun`, which returns `{:ok, row}`
  or `{:error, changeset}`, stopping at the first refused. Returns
  `{:ok, rows}` in order, or `{:error, {:invalid_row, external_key, changeset}}`.
  """
  @spec validate_each([map()], (map() -> {:ok, map()} | {:error, Changeset.t()})) ::
          {:ok, [map()]} | {:error, {:invalid_row, String.t(), Changeset.t()}}
  def validate_each(entries, fun) do
    entries
    |> Enum.reduce_while([], fn entry, rows ->
      case fun.(entry) do
        {:ok, row} -> {:cont, [row | rows]}
        {:error, cs} -> {:halt, {:error, {:invalid_row, entry.external_key, cs}}}
      end
    end)
    |> case do
      {:error, _reason} = error -> error
      rows -> {:ok, Enum.reverse(rows)}
    end
  end

  @doc """
  Inserts the board's `labels` (`%{key, name, color}`), each through
  `Kanban.Labels.Label.changeset/2`. Returns `{:ok, %{key => label_id}}`,
  or `{:error, {:invalid_row, name, changeset}}` for the first one refused.
  """
  @spec insert_labels(Ecto.Repo.t(), integer(), [map()]) ::
          {:ok, %{String.t() => integer()}} | {:error, {:invalid_row, String.t(), Changeset.t()}}
  def insert_labels(repo, board_id, labels) do
    Enum.reduce_while(labels, {:ok, %{}}, fn label, {:ok, ids} ->
      %Label{board_id: board_id}
      |> Label.changeset(%{name: label.name, color: label.color})
      |> repo.insert()
      |> case do
        {:ok, inserted} -> {:cont, {:ok, Map.put(ids, label.key, inserted.id)}}
        {:error, changeset} -> {:halt, {:error, {:invalid_row, label.name, changeset}}}
      end
    end)
  end

  @doc """
  Validates every goal or task `entry` with `task_row/3`, then inserts them
  all in chunks. `column_of` gives an entry's column, `context_of` its
  `t:context/0`. Returns `{:ok, %{identifier => id}}`, or
  `{:error, {:invalid_row, external_key, changeset}}` before any insert.
  """
  @spec insert_tasks(Ecto.Repo.t(), [map()], (map() -> Column.t()), (map() -> context())) ::
          {:ok, %{String.t() => integer()}}
          | {:error, {:invalid_row, String.t(), Changeset.t()}}
  def insert_tasks(repo, entries, column_of, context_of) do
    with {:ok, rows} <-
           validate_each(entries, &task_row(column_of.(&1), &1, context_of.(&1))) do
      {:ok, insert_all(repo, rows)}
    end
  end

  defp insert_all(repo, rows) do
    rows
    |> Enum.chunk_every(@chunk_size)
    |> Enum.reduce(%{}, fn chunk, ids ->
      {_count, inserted} = repo.insert_all(Task, chunk, returning: [:id, :identifier])
      Enum.into(inserted, ids, &{&1.identifier, &1.id})
    end)
  end

  @doc """
  Attaches labels to tasks: `pairs` are `{task_id, label_id}`, each validated
  by `Kanban.Labels.TaskLabel.changeset/2` before any is inserted. Returns
  `{:ok, count}`, or `{:error, {:invalid_row, nil, changeset}}`.
  """
  @spec insert_task_labels(Ecto.Repo.t(), [{integer(), integer()}], DateTime.t()) ::
          {:ok, non_neg_integer()} | {:error, {:invalid_row, nil, Changeset.t()}}
  def insert_task_labels(repo, pairs, now) do
    now = now |> DateTime.to_naive() |> NaiveDateTime.truncate(:second)

    entries = Enum.map(pairs, &%{external_key: nil, pair: &1})

    with {:ok, rows} <- validate_each(entries, &task_label_row(&1.pair, now)) do
      {:ok, insert_counted(repo, TaskLabel, rows)}
    end
  end

  @doc """
  Inserts `rows` of `schema`, already validated, in chunks. Returns the
  number inserted.
  """
  @spec insert_counted(Ecto.Repo.t(), module(), [map()]) :: non_neg_integer()
  def insert_counted(repo, schema, rows) do
    rows
    |> Enum.chunk_every(@chunk_size)
    |> Enum.reduce(0, fn chunk, total ->
      {count, _} = repo.insert_all(schema, chunk)
      total + count
    end)
  end

  @doc """
  Inserts `rows` of `schema`, already validated, in chunks. Returns their
  ids, in the order of `rows`.
  """
  @spec insert_with_ids(Ecto.Repo.t(), module(), [map()]) :: [integer()]
  def insert_with_ids(repo, schema, rows) do
    rows
    |> Enum.chunk_every(@chunk_size)
    |> Enum.flat_map(fn chunk ->
      {_count, inserted} = repo.insert_all(schema, chunk, returning: [:id])
      Enum.map(inserted, & &1.id)
    end)
  end

  defp task_label_row({task_id, label_id}, now) do
    %TaskLabel{inserted_at: now, updated_at: now}
    |> TaskLabel.changeset(%{task_id: task_id, label_id: label_id})
    |> Changeset.apply_action(:insert)
    |> case do
      {:ok, row} -> {:ok, Map.take(row, TaskLabel.__schema__(:fields) -- [:id])}
      {:error, changeset} -> {:error, changeset}
    end
  end
end
