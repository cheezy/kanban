defmodule Kanban.Imports.Rewrite.Writer.Rows do
  @moduledoc """
  The rows a sign-off writes, inside `Kanban.Imports.Rewrite.Writer`'s
  transaction once it holds the board's column locks and identifier lock
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.7, 10.6 and 12):
  labels, the goal (none for a split epic), the tasks, their labels and
  their source links.

  The goal and every task go through `Kanban.Tasks.Task.api_create_changeset/2`,
  the changeset the draft was checked with on receipt, so only the fields an
  agent may set through the API are taken from it; the column, position,
  identifier, parent, dependencies, creator, `created_via: :import` and
  status are set here. A task is unassigned, in Backlog, and `:blocked` when
  it waits on another task (every task it can wait on is new and open).
  The goal, the tasks, the task labels and the source links each validate
  all of their rows before inserting any, with `Repo.insert_all/3` in chunks
  (`Kanban.Imports.Writer.Rows.chunk_size/0`); the board's new labels are
  created one at a time (`Kanban.Imports.Writer.Rows.insert_labels/3`),
  stopping at the first refused. The steps run one after another, so it is
  the caller's transaction that rolls the earlier ones back when a later one
  refuses.

  A draft's labels are names: each one the board already has (compared
  case-insensitively) is reused, and the others are created, gray
  (section 10.6: each board has its own copy of the labels its tasks use).

  Nothing here broadcasts, notifies, checks a WIP limit or places a goal.
  A refused row stops the step with `{:error, {:invalid_task, index, changeset}}`,
  `index` being the task's draft index or `:goal`, and the caller's
  transaction rolls everything back. The changeset can hold agent text:
  never log it.
  """

  import Ecto.Query, only: [from: 2]

  alias Ecto.Changeset
  alias Kanban.Columns.Column
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Writer.Plan
  alias Kanban.Imports.SourceLink
  alias Kanban.Imports.Writer
  alias Kanban.Labels.Label
  alias Kanban.Labels.TaskLabel
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskType

  # Set here, never taken from the draft.
  @server_keys ~w(identifier position column_id parent_id created_by_id created_by_agent
                  tasks labels dependencies)

  @typedoc "What every row of one sign-off shares."
  @type context :: %{
          column: Column.t(),
          actor_id: integer(),
          now: DateTime.t()
        }

  @typedoc "Why a row was refused: the task's draft index, or `:goal`."
  @type refusal :: {:invalid_task, non_neg_integer() | :goal, Changeset.t()}

  @doc """
  The id of each of `labels` (`%{key, name}`, from `Plan`) on the board
  `board_id`, by key: the board's own label of that name, else a new gray
  one. Returns `{:ok, %{key => label_id}}` or `{:error, refusal}`, naming the
  first task (or the goal) that uses a label that could not be created.
  """
  @spec labels(Ecto.Repo.t(), integer(), Plan.t()) ::
          {:ok, %{String.t() => integer()}} | {:error, refusal()}
  def labels(_repo, _board_id, %Plan{labels: []}), do: {:ok, %{}}

  def labels(repo, board_id, %Plan{labels: labels} = plan) do
    existing = existing_labels(repo, board_id, Enum.map(labels, & &1.key))

    repo
    |> Writer.Rows.insert_labels(board_id, missing_labels(labels, existing))
    |> merge_labels(existing, plan)
  end

  defp merge_labels({:ok, created}, existing, _plan), do: {:ok, Map.merge(existing, created)}

  defp merge_labels({:error, {:invalid_row, name, changeset}}, _existing, plan),
    do: {:error, {:invalid_task, label_owner(plan, name), changeset}}

  defp missing_labels(labels, existing) do
    for label <- labels, not Map.has_key?(existing, label.key), do: Map.put(label, :color, :gray)
  end

  defp existing_labels(repo, board_id, keys) do
    from(l in Label,
      where: l.board_id == ^board_id and fragment("lower(?)", l.name) in ^keys,
      select: {fragment("lower(?)", l.name), l.id}
    )
    |> repo.all()
    |> Map.new()
  end

  defp label_owner(%Plan{task_labels: task_labels, tasks: tasks}, name) do
    key = String.downcase(name)
    owners = [:goal | Enum.map(tasks, &elem(&1, 0))]
    Enum.find(owners, :goal, &(key in Map.get(task_labels, &1, [])))
  end

  @doc """
  Inserts the draft's goal, `attrs`, as `identifier` at `position` in the
  context's column. Returns `{:ok, goal_id}` or `{:error, refusal}`.
  """
  @spec insert_goal(Ecto.Repo.t(), map(), String.t(), integer(), context()) ::
          {:ok, integer()} | {:error, refusal()}
  def insert_goal(repo, attrs, identifier, position, context) do
    attrs = attrs |> clean() |> Map.merge(%{"type" => "goal", "dependencies" => []})

    case row(attrs, identifier, position, nil, context) do
      {:ok, row} ->
        ids = insert_all(repo, [row])
        {:ok, Map.fetch!(ids, identifier)}

      {:error, changeset} ->
        {:error, {:invalid_task, :goal, changeset}}
    end
  end

  @doc """
  Inserts the kept `tasks` (`{index, attrs}` from `Plan`) under `parent_id`,
  each with its identifier from `identifiers` and the identifiers of the
  tasks it waits on, at consecutive positions from `first_position`.
  Returns `{:ok, %{index => task_id}}` or `{:error, refusal}` before any
  insert.
  """
  @spec insert_tasks(
          Ecto.Repo.t(),
          Plan.t(),
          %{non_neg_integer() => String.t()},
          integer(),
          integer(),
          context()
        ) :: {:ok, %{non_neg_integer() => integer()}} | {:error, refusal()}
  def insert_tasks(repo, %Plan{} = plan, identifiers, parent_id, first_position, context) do
    rows =
      plan.tasks
      |> Enum.with_index(first_position)
      |> validate(&task_row(&1, plan, identifiers, parent_id, context))

    with {:ok, rows} <- rows do
      {:ok, ids_by_index(plan, identifiers, insert_all(repo, rows))}
    end
  end

  defp task_row({{index, attrs}, position}, plan, identifiers, parent_id, context) do
    attrs = task_attrs(attrs, plan.dependencies[index], identifiers)
    {index, row(attrs, identifiers[index], position, parent_id, context)}
  end

  defp ids_by_index(plan, identifiers, ids),
    do: Map.new(plan.tasks, fn {index, _attrs} -> {index, ids[identifiers[index]]} end)

  # The task's own fields, with the identifiers of the tasks it waits on.
  defp task_attrs(attrs, blockers, identifiers) do
    attrs
    |> clean()
    |> TaskType.blank_to_nil()
    |> Map.put("dependencies", Enum.map(blockers, &Map.fetch!(identifiers, &1)))
  end

  # Each entry's row from `fun`, which returns `{index, {:ok, row}}` or
  # `{index, {:error, changeset}}`, stopping at the first refused.
  defp validate(entries, fun) do
    entries
    |> Enum.reduce_while([], fn entry, rows ->
      case fun.(entry) do
        {_index, {:ok, row}} -> {:cont, [row | rows]}
        {index, {:error, changeset}} -> {:halt, {:error, {:invalid_task, index, changeset}}}
      end
    end)
    |> case do
      {:error, _refusal} = error -> error
      rows -> {:ok, Enum.reverse(rows)}
    end
  end

  defp clean(attrs), do: Map.drop(attrs, @server_keys)

  defp row(attrs, identifier, position, parent_id, context) do
    naive = context.now |> DateTime.truncate(:second) |> Writer.Rows.naive_second()

    %Task{
      column_id: context.column.id,
      created_by_id: context.actor_id,
      created_via: :import,
      status: status(attrs["dependencies"]),
      inserted_at: naive,
      updated_at: naive
    }
    |> Task.api_create_changeset(
      Map.merge(attrs, %{
        "identifier" => identifier,
        "position" => position,
        "parent_id" => parent_id
      })
    )
    |> Changeset.apply_action(:insert)
    |> case do
      {:ok, task} -> {:ok, Map.take(task, Task.__schema__(:fields) -- [:id])}
      {:error, changeset} -> {:error, changeset}
    end
  end

  defp status([_ | _]), do: :blocked
  defp status(_dependencies), do: :open

  defp insert_all(repo, rows) do
    rows
    |> Enum.chunk_every(Writer.Rows.chunk_size())
    |> Enum.reduce(%{}, fn chunk, ids ->
      {_count, inserted} = repo.insert_all(Task, chunk, returning: [:id, :identifier])
      Enum.into(inserted, ids, &{&1.identifier, &1.id})
    end)
  end

  @doc """
  Attaches the plan's labels to the goal (`goal_id`, nil when the goal is
  not new) and the tasks (`task_ids`, by draft index), with the label ids
  from `labels/3`. Returns `{:ok, count}` or `{:error, refusal}`.
  """
  @spec insert_task_labels(
          Ecto.Repo.t(),
          Plan.t(),
          integer() | nil,
          %{non_neg_integer() => integer()},
          %{String.t() => integer()},
          DateTime.t()
        ) :: {:ok, non_neg_integer()} | {:error, refusal()}
  def insert_task_labels(repo, %Plan{} = plan, goal_id, task_ids, label_ids, now) do
    naive = now |> DateTime.truncate(:second) |> Writer.Rows.naive_second()

    rows =
      plan
      |> label_pairs(owners(goal_id, task_ids), label_ids)
      |> validate(&task_label_row(&1, naive))

    with {:ok, rows} <- rows, do: {:ok, Writer.Rows.insert_counted(repo, TaskLabel, rows)}
  end

  # `{owner, {task_id, label_id}}`, the owner being the draft index or :goal,
  # so a refused pair is reported on the task it belongs to.
  defp label_pairs(plan, owners, label_ids) do
    for {owner, task_id} <- owners,
        key <- Map.get(plan.task_labels, owner, []),
        do: {owner, {task_id, Map.fetch!(label_ids, key)}}
  end

  defp task_label_row({owner, {task_id, label_id}}, now) do
    %TaskLabel{inserted_at: now, updated_at: now}
    |> TaskLabel.changeset(%{task_id: task_id, label_id: label_id})
    |> Changeset.apply_action(:insert)
    |> case do
      {:ok, row} -> {owner, {:ok, Map.take(row, TaskLabel.__schema__(:fields) -- [:id])}}
      {:error, changeset} -> {owner, {:error, changeset}}
    end
  end

  defp owners(nil, task_ids), do: task_ids
  defp owners(goal_id, task_ids), do: Map.put(task_ids, :goal, goal_id)

  @doc """
  Inserts one source link (`Kanban.Imports.SourceLink`) per Jira issue each
  task covers, for `rewrite`. `browse_url` gives an issue key's Jira page,
  or nil. Returns `{:ok, count}` or `{:error, refusal}` before any insert.
  """
  @spec insert_source_links(
          Ecto.Repo.t(),
          Plan.t(),
          Rewrite.t(),
          %{non_neg_integer() => integer()},
          (String.t() -> String.t() | nil),
          DateTime.t()
        ) :: {:ok, non_neg_integer()} | {:error, refusal()}
  def insert_source_links(repo, %Plan{} = plan, %Rewrite{} = rewrite, task_ids, browse_url, now) do
    link_context = %{
      task_ids: task_ids,
      rewrite_id: rewrite.id,
      browse_url: browse_url,
      now: DateTime.truncate(now, :second)
    }

    rows = plan |> task_links() |> validate(&link_row(&1, link_context))
    with {:ok, rows} <- rows, do: {:ok, Writer.Rows.insert_counted(repo, SourceLink, rows)}
  end

  defp task_links(%Plan{tasks: tasks, links: links}) do
    for {index, _attrs} <- tasks, link <- Map.get(links, index, []), do: {index, link}
  end

  defp link_row({index, link}, context) do
    %{task_ids: task_ids, rewrite_id: rewrite_id, browse_url: browse_url, now: now} = context
    {index, link_changes(link, Map.fetch!(task_ids, index), rewrite_id, browse_url, now)}
  end

  defp link_changes(link, task_id, rewrite_id, browse_url, now) do
    %SourceLink{task_id: task_id, rewrite_id: rewrite_id, inserted_at: now, updated_at: now}
    |> SourceLink.changeset(%{
      external_id: link.external_id,
      external_key: link.external_key,
      external_url: browse_url.(link.external_key),
      covered_lines: link.covered_lines
    })
    |> Changeset.apply_action(:insert)
    |> case do
      {:ok, row} -> {:ok, Map.take(row, SourceLink.__schema__(:fields) -- [:id])}
      {:error, changeset} -> {:error, changeset}
    end
  end
end
