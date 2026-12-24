defmodule Kanban.Archives.RetentionStatus do
  @moduledoc """
  What a board's Archive page says about how long its archived tasks are
  kept (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §5.4, §10.3; D9, D11,
  D13, D14). Reached through `Kanban.Archives.retention_status/1`,
  `Kanban.Archives.retention_row_states/2` and
  `Kanban.Archives.organization_retention_days/1`.

  `for_board/2` reports the board's period in force, which the nightly
  `Kanban.Retention.PurgeWorker` applies through
  `Kanban.Organizations.ArchivedTaskCutoffs`:

    * a board in an Organization uses the Organization's period (`:site`
      follows the site setting `archived_task_retention_days`, `:forever`
      keeps everything, `:days` keeps that many days); an Organization with
      no policy row follows the site setting;
    * a board outside every Organization uses the site setting (D9);
    * a board that joined its Organization less than 7 days ago is in its
      join grace and keeps whichever of the site setting and the period is
      longer until the grace ends (D11).

  `days` is the period without the grace, so the sentence a person reads
  ("deleted N days after they are archived") is right for anything archived
  now; the grace only moves the dates of rows archived before the move.

  `row_states/2` gives each archived row one state, mirroring the keep rules
  of `Kanban.Archives.Retention`:

    * `:kept_goal` — a task with a child that is not archived;
    * `:kept_dependency` — a task that an unarchived task on the same board
      lists in its `dependencies`;
    * `:kept_link` — a task that another kept task points at in some other
      way: an unarchived duplicate of it, a task on a board under a legal
      hold, or an archived task that is itself kept;
    * `:kept_forever` — nothing is deleted on this board;
    * `{:deleted_after, datetime}` — the moment `archived_at` plus the
      period is reached; the nightly run deletes the task the first night
      after, which can be later the same day. A task that archived tasks
      point at (its children, its duplicates and the tasks that depend on it,
      through a chain of any length) is deleted with the last of them, so its
      date comes from the latest `archived_at` among it and them. In the join
      grace no date is earlier than the grace allows.

  The checks are two queries for the whole page, never one per row. A row of
  a held board shows On hold instead of its state, which the Archive page
  decides. Nothing here is part of the API or the task JSON (D14).
  """

  import Ecto.Query, warn: false

  alias Kanban.Archives.Retention.Links
  alias Kanban.Boards.Board
  alias Kanban.Columns.Column
  alias Kanban.Organizations.ArchivedTaskCutoffs
  alias Kanban.Organizations.ArchivedTaskRetention
  alias Kanban.Organizations.SecurityPolicies
  alias Kanban.Repo
  alias Kanban.Tasks.Task
  alias Kanban.Workspaces.Workspace

  @seconds_per_day 24 * 60 * 60
  @grace_seconds 7 * @seconds_per_day

  @typedoc "How many days archived tasks are kept, or `:infinity`."
  @type days :: pos_integer() | :infinity

  @typedoc "A row's retention state."
  @type row_state ::
          {:deleted_after, DateTime.t()}
          | :kept_goal
          | :kept_dependency
          | :kept_link
          | :kept_forever

  @type t :: %__MODULE__{
          board_id: pos_integer(),
          days: days(),
          pending: nil | %{days: pos_integer(), effective_at: DateTime.t()},
          grace: nil | %{ends_at: DateTime.t(), days: days()}
        }

  @enforce_keys [:board_id, :days]
  defstruct [:board_id, :days, pending: nil, grace: nil]

  @doc """
  The retention status of `board` at `now`: its period in force (`days`),
  the Organization's waiting change, if any, and the join grace while the
  board is in it.
  """
  @spec for_board(Board.t(), DateTime.t()) :: t()
  def for_board(%Board{} = board, now \\ DateTime.utc_now()) do
    site_days = ArchivedTaskRetention.site_archived_task_retention_days()

    case organization_id(board) do
      nil -> %__MODULE__{board_id: board.id, days: site_kept(site_days)}
      organization_id -> organization_status(board, organization_id, site_days, now)
    end
  end

  @doc """
  How many days the Organization keeps archived tasks under its period in
  force, without any join grace, or `:infinity`.
  """
  @spec for_organization(pos_integer()) :: days()
  def for_organization(organization_id) when is_integer(organization_id) do
    organization_id
    |> SecurityPolicies.policy_for_organization()
    |> in_force()
    |> ArchivedTaskCutoffs.days_kept(ArchivedTaskRetention.site_archived_task_retention_days())
  end

  @doc """
  Maps each archived task in `rows` (needing `:id`, `:identifier` and
  `:archived_at`) to its `t:row_state/0`. `board_or_status` is the board or
  its `for_board/2` status. An empty list runs no query.
  """
  @spec row_states(Board.t() | t(), [Task.t() | map()]) :: %{pos_integer() => row_state()}
  def row_states(board_or_status, rows)

  def row_states(_board_or_status, []), do: %{}

  def row_states(%Board{} = board, rows), do: row_states(for_board(board), rows)

  def row_states(%__MODULE__{} = status, rows) do
    links = rows |> Enum.map(& &1.id) |> links_by_row(status.board_id)
    depended_on = depended_on(status.board_id, rows)

    Map.new(rows, fn row -> {row.id, row_state(row, status, links[row.id], depended_on)} end)
  end

  # A row deleted since the page read it has no links, and its own date.
  defp row_state(row, status, nil, depended_on) do
    links = %{open_child?: false, kept?: false, latest: row.archived_at}
    row_state(row, status, links, depended_on)
  end

  defp row_state(row, status, links, depended_on) do
    cond do
      links.open_child? -> :kept_goal
      MapSet.member?(depended_on, row.identifier) -> :kept_dependency
      links.kept? -> :kept_link
      status.days == :infinity -> :kept_forever
      true -> deleted_after(links.latest, status)
    end
  end

  defp deleted_after(archived_at, %__MODULE__{days: days, grace: nil}),
    do: {:deleted_after, add_days(archived_at, days)}

  # In the join grace the purge keeps the longer period until the grace
  # ends, then the period in force; the task goes at whichever comes first.
  defp deleted_after(archived_at, %__MODULE__{days: days, grace: grace}) do
    after_grace = later(add_days(archived_at, days), grace.ends_at)

    case grace.days do
      :infinity -> {:deleted_after, after_grace}
      grace_days -> {:deleted_after, earlier(add_days(archived_at, grace_days), after_grace)}
    end
  end

  defp add_days(%DateTime{} = datetime, days),
    do: DateTime.add(datetime, days * @seconds_per_day, :second)

  defp later(a, b), do: if(DateTime.compare(a, b) == :lt, do: b, else: a)
  defp earlier(a, b), do: if(DateTime.compare(a, b) == :gt, do: b, else: a)

  # --- period ----------------------------------------------------------------

  defp organization_id(%Board{workspace_id: workspace_id}) do
    from(w in Workspace, where: w.id == ^workspace_id, select: w.organization_id)
    |> Repo.one()
  end

  defp organization_status(board, organization_id, site_days, now) do
    policy = SecurityPolicies.policy_for_organization(organization_id)
    period = in_force(policy)

    %__MODULE__{
      board_id: board.id,
      days: ArchivedTaskCutoffs.days_kept(period, site_days),
      pending: pending(policy, site_days),
      grace: grace(board.organization_joined_at, period, site_days, now)
    }
  end

  defp site_kept(site_days), do: ArchivedTaskCutoffs.days_kept({:site, nil}, site_days)

  defp in_force(policy),
    do: {policy.archived_task_retention, policy.archived_task_retention_days}

  defp pending(%{pending_archived_task_retention: nil}, _site_days), do: nil

  defp pending(policy, site_days) do
    period = {policy.pending_archived_task_retention, policy.pending_archived_task_retention_days}

    case ArchivedTaskCutoffs.days_kept(period, site_days) do
      :infinity -> nil
      days -> %{days: days, effective_at: policy.archived_task_retention_effective_at}
    end
  end

  defp grace(joined_at, period, site_days, now) do
    if ArchivedTaskCutoffs.in_grace?(joined_at, now) do
      %{
        ends_at: DateTime.add(joined_at, @grace_seconds, :second),
        days: ArchivedTaskCutoffs.board_days(period, joined_at, site_days, now)
      }
    end
  end

  # --- page queries ----------------------------------------------------------

  # What the tasks pointing at each row, directly or through a chain, say
  # about it: whether a child is open, whether any of them is kept (not
  # archived, or on a board under a legal hold), and the latest archived_at
  # among them and the row.
  defp links_by_row(ids, board_id) do
    from(l in subquery(Links.referrers_of(ids, board_id)),
      join: t in Task,
      on: t.id == l.id,
      group_by: l.row_id,
      select:
        {l.row_id,
         %{
           open_child?:
             fragment("bool_or(? = ? AND ? IS NULL)", t.parent_id, l.row_id, t.archived_at)
             |> coalesce(false),
           kept?: fragment("bool_or(?)", l.kept),
           latest: max(t.archived_at)
         }}
    )
    |> Repo.all()
    |> Map.new()
  end

  # The identifiers among `rows` that an unarchived task on the board lists
  # in its dependencies.
  defp depended_on(board_id, rows) do
    identifiers = rows |> Enum.map(& &1.identifier) |> Enum.reject(&is_nil/1)

    from(d in Task,
      join: c in Column,
      on: c.id == d.column_id,
      where: c.board_id == ^board_id and is_nil(d.archived_at),
      where: fragment("? && ?::varchar[]", d.dependencies, ^identifiers),
      select: d.dependencies
    )
    |> Repo.all()
    |> List.flatten()
    |> MapSet.new()
    |> MapSet.intersection(MapSet.new(identifiers))
  end
end
