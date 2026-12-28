defmodule Kanban.Archives do
  @moduledoc """
  Read-only context for the workspace Archive view.

  A task is "archived" when its `:archived_at` field is set. The
  `:archive_reason` field categorizes why. A task archived without a reason
  (archiving from the board, single or in bulk, and legacy rows) counts as
  `:completed` only when it actually completed — `completed_at` is set or its
  status is `:completed`; otherwise its effective reason is `:none`. See
  `effective_reason/1`, which the stats, filters, rows and CSV export share.

  All public functions are scope-aware: when a `Kanban.Accounts.Scope`
  is passed, results are filtered to tasks on boards the scoped user has
  effective access to — a `Kanban.Boards.BoardUser` row, or derived org-admin
  access through `Kanban.Workspaces.Policy`. When `nil`, the full set is
  returned.

  This module is read-only by design — writes (archive, unarchive) live
  on `Kanban.Tasks.Archiving` and `Kanban.Tasks.BulkActions`. Mirrors
  the structure of `Kanban.Agents` and `Kanban.Reviews`. The one exception
  is the retention purge, `purge_archived_before/3`, which only delegates to
  `Kanban.Archives.Retention`; the daily `Kanban.Retention.PurgeWorker` is
  its only caller.
  """

  import Ecto.Query, warn: false

  alias Kanban.CSV
  alias Kanban.Queries.BoardScope
  alias Kanban.Repo
  alias Kanban.Tasks.Task

  @doc """
  Permanently deletes the archived tasks on `board_ids` archived before
  `cutoff`, `batch_size` at a time, returning `{tasks_removed, batches_run}`.
  See `Kanban.Archives.Retention`.
  """
  defdelegate purge_archived_before(cutoff, batch_size, board_ids), to: Kanban.Archives.Retention

  @doc "See `Kanban.Archives.Retention.count_archived_before/2`."
  defdelegate count_archived_before(cutoff, board_ids), to: Kanban.Archives.Retention

  @doc "See `Kanban.Archives.Retention.count_held_before/2`."
  defdelegate count_held_before(cutoff, board_ids), to: Kanban.Archives.Retention

  @doc """
  How long `board`'s archived tasks are kept now: the period in force, a
  waiting change and the join grace. See `Kanban.Archives.RetentionStatus.for_board/2`.
  """
  @spec retention_status(Kanban.Boards.Board.t()) :: Kanban.Archives.RetentionStatus.t()
  def retention_status(board), do: Kanban.Archives.RetentionStatus.for_board(board)

  @doc "Each archived row's retention state. See `Kanban.Archives.RetentionStatus.row_states/2`."
  defdelegate retention_row_states(status, rows),
    to: Kanban.Archives.RetentionStatus,
    as: :row_states

  @doc """
  How many days an Organization keeps archived tasks, or `:infinity`. See
  `Kanban.Archives.RetentionStatus.for_organization/1`.
  """
  defdelegate organization_retention_days(organization_id),
    to: Kanban.Archives.RetentionStatus,
    as: :for_organization

  @doc """
  Returns the list of archived tasks, newest first.

  `:column` and `:archived_by` are preloaded so callers can render the
  board chip and the "archived by" avatar without N+1 lookups.

  ## Options

    * `:reason` — one of `:completed`, `:duplicate`, `:wontdo`,
      `:deferred`, `:cancelled`. Filters the result to rows whose
      effective reason (`effective_reason/1`) matches. `nil` (the default)
      returns every reason.
    * `:scope` — a `Kanban.Accounts.Scope.t/0`. Limits results to tasks
      on boards the scoped user is a member of. When `nil`, all archived
      tasks are returned.
  """
  @spec list_archived(keyword()) :: [Task.t()]
  def list_archived(opts \\ []) do
    Task
    |> archived_query()
    |> apply_reason(Keyword.get(opts, :reason))
    |> BoardScope.apply_board_scope(Keyword.get(opts, :scope))
    |> order_by([t], desc: t.archived_at)
    |> preload([:column, :archived_by])
    |> Repo.all()
  end

  # The fields the archive page, its filters, the goal grouping and the CSV
  # export read, and nothing else. A completed task can carry tens of KB of
  # reviewer_result, review_report and changed_files, so loading whole rows
  # made a large board's archive time out (D486). Fields left out come back
  # as struct defaults, so every field effective_reason/1, the grouping and
  # the filters read must stay listed here.
  @row_fields [
    :id,
    :identifier,
    :title,
    :type,
    :status,
    :parent_id,
    :column_id,
    :assigned_to_id,
    :archived_by_id,
    :duplicate_of_id,
    :inserted_at,
    :completed_at,
    :time_spent_minutes,
    :archived_at,
    :archive_reason,
    :archive_note
  ]
  @user_fields [:id, :name, :email]
  @related_task_fields [:id, :identifier, :title, :type, :inserted_at]

  @doc """
  Board-scoped variant of `list_archived/1` used by `KanbanWeb.ArchiveLive`
  and the archive CSV export.

  Returns `%Task{}` structs holding only the fields `KanbanWeb.ArchiveRow`,
  the archive filters, `Kanban.Tasks.group_rows_by_goal/1` and
  `build_csv/1` read, with slim `:column`, `:assigned_to`, `:archived_by`,
  `:duplicate_of` and `:parent` associations — so the LiveView never has to
  touch Ecto / `Repo.preload` directly. Heavy fields such as
  `reviewer_result`, `review_report`, `changed_files` and `description`
  are never loaded, and everything comes back in one joined query whatever
  the row count.

  Results are ordered newest first.
  """
  @spec list_archived_for_board(integer()) :: [Task.t()]
  def list_archived_for_board(board_id) when is_integer(board_id) do
    Task
    |> archived_query()
    |> where([_t, column: c], c.board_id == ^board_id)
    |> join(:left, [t], a in assoc(t, :assigned_to), as: :assigned_to)
    |> join(:left, [t], ab in assoc(t, :archived_by), as: :archived_by)
    # A goal or duplicate on another board is left out, never shown (D486).
    |> join(:left, [t], d in Task,
      on:
        d.id == t.duplicate_of_id and
          fragment("? IN (SELECT id FROM columns WHERE board_id = ?)", d.column_id, ^board_id),
      as: :duplicate_of
    )
    |> join(:left, [t], p in Task,
      on:
        p.id == t.parent_id and
          fragment("? IN (SELECT id FROM columns WHERE board_id = ?)", p.column_id, ^board_id),
      as: :parent
    )
    |> order_by([t], desc: t.archived_at, desc: t.id)
    |> preload([column: c, assigned_to: a, archived_by: ab, duplicate_of: d, parent: p],
      column: c,
      assigned_to: a,
      archived_by: ab,
      duplicate_of: d,
      parent: p
    )
    |> select(
      [t],
      struct(
        t,
        ^(@row_fields ++
            [
              column: [:id, :name, :board_id],
              assigned_to: @user_fields,
              archived_by: @user_fields,
              duplicate_of: @related_task_fields,
              parent: @related_task_fields
            ])
      )
    )
    |> Repo.all()
  end

  @csv_headers ~w(Identifier Title Type Goal Assignee)a ++
                 ["Archive Reason", "Archived At", "Archived By"]

  @doc """
  Builds a CSV export (RFC-4180) of every archived task on the given board.

  Reuses `list_archived_for_board/1`, so the export reads the same slim
  rows as the Archive page.
  The first line is a header row; one data row follows per archived task
  with the columns: Identifier, Title, Type, Goal (parent title),
  Assignee, Archive Reason, Archived At, Archived By.

  Every field is RFC-4180 quoted/escaped and neutralized against CSV
  formula injection by the shared `Kanban.CSV` encoder: a single quote goes
  before text a spreadsheet would run as a formula, at the start of the field
  and after a separator or line break inside it
  (`Kanban.CSV.neutralize_formula/1`).

  Runs inside the `[:kanban, :export]` telemetry span with
  `kind: :archive_csv`, measuring the number of archived tasks exported as
  `row_count`. A failed export emits the span's exception event and re-raises.
  """
  @spec export_csv_for_board(integer()) :: binary()
  def export_csv_for_board(board_id) when is_integer(board_id) do
    Kanban.Telemetry.span([:kanban, :export], %{kind: :archive_csv, format: :csv}, fn ->
      rows = list_archived_for_board(board_id)
      {build_csv(rows), %{row_count: length(rows)}, %{kind: :archive_csv, format: :csv}}
    end)
  end

  @doc """
  Encodes a list of archived `Task` structs into an RFC-4180 CSV string.

  Split out from `export_csv_for_board/1` so the encoding (quoting and
  formula-injection neutralization) is unit-testable without the database.
  """
  @spec build_csv([Task.t()]) :: binary()
  def build_csv(rows) when is_list(rows) do
    header = Enum.map(@csv_headers, &to_string/1)

    [header | Enum.map(rows, &csv_row_fields/1)]
    |> CSV.encode()
    |> Kernel.<>("\r\n")
  end

  @doc """
  The reason an archived task is shown and counted under: its
  `archive_reason` when set; otherwise `:completed` when the task actually
  completed (`completed_at` set or status `:completed`), and `:none` when it
  never did — such as a card archived from Review.

  ## Examples

      iex> effective_reason(%Task{archive_reason: :wontdo})
      :wontdo

      iex> effective_reason(%Task{archive_reason: nil, status: :in_progress})
      :none

  """
  @spec effective_reason(map()) :: atom()
  def effective_reason(%{archive_reason: reason}) when not is_nil(reason), do: reason
  def effective_reason(%{completed_at: %DateTime{}}), do: :completed
  def effective_reason(%{status: :completed}), do: :completed
  def effective_reason(_task), do: :none

  @doc """
  Returns archive counters for the header band of the Archive view.

  Buckets:

    * `:total` — every archived task in the scope
    * `:completed` — tasks whose effective reason is `:completed`
      (`effective_reason/1`)

  ## Options

    * `:scope` — see `list_archived/1`.
  """
  @spec archive_stats(keyword()) :: %{
          total: non_neg_integer(),
          completed: non_neg_integer()
        }
  def archive_stats(opts \\ []) do
    rows =
      Task
      |> archived_query()
      |> BoardScope.apply_board_scope(Keyword.get(opts, :scope))
      |> select([t], %{
        archive_reason: t.archive_reason,
        completed_at: t.completed_at,
        status: t.status
      })
      |> Repo.all()

    build_stats(rows)
  end

  @doc """
  Board-scoped variant of `archive_stats/1`. Returns the same map shape
  as `archive_stats/1` but counts only tasks archived on the given
  board, so the strip totals stay consistent with the per-board row
  list returned by `list_archived_for_board/1`.
  """
  @spec archive_stats_for_board(integer()) :: %{
          total: non_neg_integer(),
          completed: non_neg_integer()
        }
  def archive_stats_for_board(board_id) when is_integer(board_id) do
    rows =
      Task
      |> archived_query()
      |> where([_t, column: c], c.board_id == ^board_id)
      |> select([t], %{
        archive_reason: t.archive_reason,
        completed_at: t.completed_at,
        status: t.status
      })
      |> Repo.all()

    build_stats(rows)
  end

  defp build_stats(rows) do
    %{
      total: length(rows),
      completed: count_completed(rows)
    }
  end

  # --- Query helpers --------------------------------------------------------

  defp archived_query(query) do
    from(t in query,
      join: c in assoc(t, :column),
      as: :column,
      where: not is_nil(t.archived_at)
    )
  end

  defp apply_reason(query, nil), do: query

  # Mirrors effective_reason/1: a reasonless row is :completed only when the
  # task completed.
  defp apply_reason(query, :completed) do
    where(
      query,
      [t],
      t.archive_reason == :completed or
        (is_nil(t.archive_reason) and (not is_nil(t.completed_at) or t.status == :completed))
    )
  end

  defp apply_reason(query, reason) when is_atom(reason) do
    where(query, [t], t.archive_reason == ^reason)
  end

  # --- archive_stats helpers ------------------------------------------------

  defp count_completed(rows), do: Enum.count(rows, &(effective_reason(&1) == :completed))

  # --- CSV export helpers ---------------------------------------------------

  defp csv_row_fields(task) do
    [
      task.identifier,
      task.title,
      to_string(task.type),
      csv_goal_title(task),
      csv_user_label(task.assigned_to),
      csv_reason(effective_reason(task)),
      csv_archived_at(task.archived_at),
      csv_user_label(task.archived_by)
    ]
  end

  defp csv_goal_title(%{parent: %{title: title}}) when is_binary(title), do: title
  defp csv_goal_title(_), do: ""

  # Mirrors KanbanWeb.ArchiveRow.user_name/1 (name -> email), but renders a
  # blank cell rather than "?" for an absent user in the export.
  defp csv_user_label(%{name: name}) when is_binary(name) and name != "", do: name
  defp csv_user_label(%{email: email}) when is_binary(email), do: email
  defp csv_user_label(_), do: ""

  # The same bucketing as the Archive view; a task archived without a reason
  # that never completed has a blank cell.
  defp csv_reason(:none), do: ""
  defp csv_reason(reason), do: to_string(reason)

  defp csv_archived_at(%DateTime{} = at), do: DateTime.to_iso8601(at)
  defp csv_archived_at(_), do: ""
end
