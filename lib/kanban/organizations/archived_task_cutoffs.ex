defmodule Kanban.Organizations.ArchivedTaskCutoffs do
  @moduledoc """
  Which archived tasks the nightly `Kanban.Retention.PurgeWorker` may delete
  on each board (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §5.2; D9,
  D11, D13).

  Every board in an Organization's workspaces, archived workspaces included,
  uses the Organization's archived task retention period in force:

    * `:site` follows the site setting `archived_task_retention_days`, and
      deletes nothing while it is unset;
    * `:forever` deletes nothing;
    * `:days` keeps archived tasks for that many days.

  An Organization with no security policy row follows the site setting. A
  board whose `organization_joined_at` is less than 7 days before the run
  is in its join grace: it uses whichever of the site setting and the
  Organization's period keeps tasks longer, so moving a board into an
  Organization with a short period never deletes its history overnight. A
  board with no `organization_joined_at` gets no grace.

  Boards outside any Organization keep the site setting
  (`outside_board_ids/0`).

  A plan is a list of `{cutoff, board_ids}` groups, one per distinct cutoff;
  boards that keep everything are left out, so an empty plan deletes nothing.
  The board scope always comes from the database, never from job args.
  """

  import Ecto.Query, warn: false

  alias Kanban.Archives
  alias Kanban.Boards.Board
  alias Kanban.Organizations.SecurityPolicy
  alias Kanban.Repo
  alias Kanban.Workspaces.Workspace

  @seconds_per_day 24 * 60 * 60
  @grace_seconds 7 * @seconds_per_day

  @typedoc "A period: its choice and, for `:days`, its days."
  @type period :: {:site | :forever | :days, pos_integer() | nil}

  @typedoc "How many days a board keeps archived tasks, or `:infinity`."
  @type days :: pos_integer() | :infinity

  @typedoc "The boards purged with one cutoff."
  @type group :: {DateTime.t(), [pos_integer()]}

  @doc """
  How many days `period` keeps archived tasks given the site setting
  `site_days` (`nil` when unset): `:infinity` for `:forever` and for `:site`
  while the site setting is unset.
  """
  @spec days_kept(period(), pos_integer() | nil) :: days()
  def days_kept({:forever, _days}, _site_days), do: :infinity
  def days_kept({:site, _days}, nil), do: :infinity
  def days_kept({:site, _days}, site_days), do: site_days
  def days_kept({:days, days}, _site_days), do: days

  @doc """
  How many days a board that joined its Organization at `joined_at` keeps
  archived tasks at `now` under the Organization's `period`: the period's
  own days, or, during the 7-day join grace, the longer of those and the
  site setting's.
  """
  @spec board_days(period(), DateTime.t() | nil, pos_integer() | nil, DateTime.t()) :: days()
  def board_days(period, joined_at, site_days, now) do
    own = days_kept(period, site_days)

    if in_grace?(joined_at, now),
      do: longer(own, days_kept({:site, nil}, site_days)),
      else: own
  end

  @doc """
  True when `joined_at` is less than 7 days before `now`. A board that
  joined exactly 7 days ago, or has no join time, is not in grace.
  """
  @spec in_grace?(DateTime.t() | nil, DateTime.t()) :: boolean()
  def in_grace?(nil, _now), do: false

  def in_grace?(%DateTime{} = joined_at, %DateTime{} = now),
    do: DateTime.compare(joined_at, DateTime.add(now, -@grace_seconds, :second)) == :gt

  defp longer(:infinity, _other), do: :infinity
  defp longer(_days, :infinity), do: :infinity
  defp longer(days, other), do: max(days, other)

  @doc """
  Groups `boards` (`{board_id, organization_joined_at}`) by the cutoff each
  gets at `now` under `period`, leaving out the boards that keep everything.
  """
  @spec cutoff_groups(
          [{pos_integer(), DateTime.t() | nil}],
          period(),
          pos_integer() | nil,
          DateTime.t()
        ) :: [group()]
  def cutoff_groups(boards, period, site_days, now) do
    boards
    |> Enum.group_by(&days_for(&1, period, site_days, now), &elem(&1, 0))
    |> Enum.reject(fn {days, _ids} -> days == :infinity end)
    |> Enum.sort()
    |> Enum.map(&to_group(&1, now))
  end

  defp days_for({_id, joined_at}, period, site_days, now),
    do: board_days(period, joined_at, site_days, now)

  defp to_group({days, ids}, now), do: {cutoff(now, days), Enum.sort(ids)}

  @doc "The cutoff `days` before `now`."
  @spec cutoff(DateTime.t(), pos_integer()) :: DateTime.t()
  def cutoff(now, days), do: DateTime.add(now, -days * @seconds_per_day, :second)

  @doc "How many archived tasks purging `groups` would delete now."
  @spec count([group()]) :: non_neg_integer()
  def count(groups) do
    Enum.reduce(groups, 0, fn {cutoff, ids}, total ->
      total + Archives.count_archived_before(cutoff, ids)
    end)
  end

  @doc """
  How many archived tasks past their cutoff in `groups` are kept because a
  legal hold covers their board (§5.2).
  """
  @spec held_count([group()]) :: non_neg_integer()
  def held_count(groups) do
    Enum.reduce(groups, 0, fn {cutoff, ids}, total ->
      total + Archives.count_held_before(cutoff, ids)
    end)
  end

  @doc """
  The plan for one Organization's boards at `now` under `period`.
  """
  @spec organization_groups(pos_integer(), period(), pos_integer() | nil, DateTime.t()) ::
          [group()]
  def organization_groups(organization_id, period, site_days, now)
      when is_integer(organization_id) do
    organization_id
    |> organization_boards()
    |> cutoff_groups(period, site_days, now)
  end

  @doc """
  Every Organization with at least one board that deletes something at
  `now`, with its plan under its period in force, ordered by id. An
  Organization with no policy row follows the site setting.
  """
  @spec organization_plans(pos_integer() | nil, DateTime.t()) :: [{pos_integer(), [group()]}]
  def organization_plans(site_days, now) do
    boards = boards_by_organization()
    periods = periods_in_force(Map.keys(boards))

    boards
    |> Enum.sort()
    |> Enum.map(&organization_plan(&1, periods, site_days, now))
    |> Enum.reject(fn {_id, groups} -> groups == [] end)
  end

  defp organization_plan({id, boards}, periods, site_days, now),
    do: {id, cutoff_groups(boards, Map.get(periods, id, {:site, nil}), site_days, now)}

  defp boards_by_organization do
    from(b in Board,
      join: w in Workspace,
      on: w.id == b.workspace_id,
      where: not is_nil(w.organization_id),
      select: {w.organization_id, {b.id, b.organization_joined_at}}
    )
    |> Repo.all()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @doc "The ids of the boards outside every Organization, which keep the site setting."
  @spec outside_board_ids() :: [pos_integer()]
  def outside_board_ids do
    from(b in Board,
      left_join: w in Workspace,
      on: w.id == b.workspace_id,
      where: is_nil(w.organization_id),
      order_by: b.id,
      select: b.id
    )
    |> Repo.all()
  end

  defp organization_boards(organization_id) do
    from(b in Board,
      join: w in Workspace,
      on: w.id == b.workspace_id,
      where: w.organization_id == ^organization_id,
      select: {b.id, b.organization_joined_at}
    )
    |> Repo.all()
  end

  defp periods_in_force([]), do: %{}

  defp periods_in_force(organization_ids) do
    from(p in SecurityPolicy,
      where: p.organization_id in ^organization_ids,
      select: {p.organization_id, {p.archived_task_retention, p.archived_task_retention_days}}
    )
    |> Repo.all()
    |> Map.new()
  end
end
