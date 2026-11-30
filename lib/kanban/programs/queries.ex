defmodule Kanban.Programs.Queries do
  @moduledoc """
  Board-scoped Ecto reads for programs and their member targets.

  A `Kanban.Programs.Program` has no board of its own. It relates to boards
  only through its member `Kanban.Targets.DeliveryTarget`s, which in turn
  relate to boards only through their goal-type tasks. A program is therefore
  visible to a caller when at least one of its member targets is visible, and
  target visibility is taken from `Kanban.Targets.Queries.member_target_ids_query/1`
  rather than restated here, so both rules stay defined once.

  The owner always sees their own programs, even one with no visible member
  target (a new program, or one whose goals were all deleted or moved), so a
  program can never become unreachable to the one person who can edit it.

  A member target's `archived_at` is not a visibility filter: an archived
  target stays a member and still makes its program visible.

  A `nil` scope (or `%Scope{user: nil}`) means "no board filter", matching
  `Kanban.Targets.Queries`.

  **The owner-scoped reads deliberately do not live here.**
  `Kanban.Programs.get_owned_program/2` filters on `owner_id` and stays in
  `Kanban.Programs` with the ownership checks, the same split
  `Kanban.Targets` makes.
  """

  import Ecto.Query, warn: false

  alias Kanban.Accounts.Scope
  alias Kanban.Programs.Program
  alias Kanban.Queries.BoardScope
  alias Kanban.Repo
  alias Kanban.Targets
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Tasks.Task

  @doc """
  Lists the active programs visible to `scope`, ordered by `target_date`
  ascending then `id` ascending.
  """
  @spec list_programs(Scope.t() | nil) :: [Program.t()]
  def list_programs(scope) do
    Program
    |> where_visible(scope)
    |> where([p], is_nil(p.archived_at))
    |> order_by([p], asc: p.target_date, asc: p.id)
    |> Repo.all()
  end

  @doc """
  Lists the archived programs visible to `scope`, most recently archived
  first, tie-broken by `id` descending.
  """
  @spec list_archived_programs(Scope.t() | nil) :: [Program.t()]
  def list_archived_programs(scope) do
    Program
    |> where_visible(scope)
    |> where([p], not is_nil(p.archived_at))
    |> order_by([p], desc: p.archived_at, desc: p.id)
    |> Repo.all()
  end

  @doc """
  Fetches program `id` when it is visible to `scope`, archived or not.
  """
  @spec get_program(Scope.t() | nil, integer() | String.t()) ::
          {:ok, Program.t()} | {:error, :not_found}
  def get_program(scope, id) do
    Program
    |> where([p], p.id == ^id)
    |> where_visible(scope)
    |> Repo.one()
    |> case do
      nil -> {:error, :not_found}
      %Program{} = program -> {:ok, program}
    end
  end

  @doc """
  Lists the member targets of `program` that are visible to `scope`,
  archived ones included, ordered by `target_date` then `id`.
  """
  @spec list_member_targets(Scope.t() | nil, Program.t()) :: [DeliveryTarget.t()]
  def list_member_targets(scope, %Program{id: program_id}) do
    DeliveryTarget
    |> where([dt], dt.program_id == ^program_id)
    |> where([dt], dt.id in subquery(Targets.Queries.member_target_ids_query(scope)))
    |> order_by([dt], asc: dt.target_date, asc: dt.id)
    |> Repo.all()
  end

  @doc """
  Lists every member target of `program` for its owner: the members visible
  to `scope` in full, ordered by `target_date` then `id`, then the members
  they can no longer see, by `id`, with only `id` and `program_id` loaded so
  their current name and date are never read. Callers check ownership first.
  """
  @spec list_owner_member_targets(Scope.t() | nil, Program.t()) :: [DeliveryTarget.t()]
  def list_owner_member_targets(scope, %Program{} = program) do
    visible = list_member_targets(scope, program)
    visible_ids = Enum.map(visible, & &1.id)

    hidden =
      DeliveryTarget
      |> where([dt], dt.program_id == ^program.id and dt.id not in ^visible_ids)
      |> order_by([dt], asc: dt.id)
      |> select([dt], struct(dt, [:id, :program_id]))
      |> Repo.all()

    visible ++ hidden
  end

  @doc """
  One `{target_id, board_id}` row per goal of the targets `target_ids`,
  archived goals included, whatever board it is on. Callers decide what the
  boards allow; an empty list runs no query.
  """
  @spec list_target_goal_boards([integer()]) :: [{integer(), integer()}]
  def list_target_goal_boards([]), do: []

  def list_target_goal_boards(target_ids) when is_list(target_ids) do
    Task
    |> where([t], t.type == :goal and t.target_id in ^target_ids)
    |> join(:inner, [t], c in assoc(t, :column))
    |> select([t, c], {t.target_id, c.board_id})
    |> distinct(true)
    |> Repo.all()
  end

  @doc """
  Lists the active targets visible to `scope` that are in no program, ordered
  by `target_date` then `id`, whoever owns them. `Kanban.Programs.Membership`
  keeps only the ones the caller may change.
  """
  @spec list_unassigned_targets(Scope.t() | nil) :: [DeliveryTarget.t()]
  def list_unassigned_targets(scope) do
    DeliveryTarget
    |> where([dt], is_nil(dt.program_id) and is_nil(dt.archived_at))
    |> where([dt], dt.id in subquery(Targets.Queries.member_target_ids_query(scope)))
    |> order_by([dt], asc: dt.target_date, asc: dt.id)
    |> Repo.all()
  end

  @doc """
  Lists the active targets visible to `scope` that are in a program other
  than `program_id`, each with its `:program` preloaded, ordered by
  `target_date` then `id`. These are the targets a program form shows as
  unavailable, naming the program that holds them.
  """
  @spec list_targets_in_other_programs(Scope.t() | nil, integer()) :: [DeliveryTarget.t()]
  def list_targets_in_other_programs(scope, program_id) do
    DeliveryTarget
    |> where([dt], not is_nil(dt.program_id) and dt.program_id != ^program_id)
    |> where([dt], is_nil(dt.archived_at))
    |> where([dt], dt.id in subquery(Targets.Queries.member_target_ids_query(scope)))
    |> order_by([dt], asc: dt.target_date, asc: dt.id)
    |> preload(:program)
    |> Repo.all()
  end

  @doc """
  Points target `target_id` at program `program_id`, but only while the
  target is active and in no program, or already in that one. Returns the
  updated target, or `nil` when the target is in another program, was
  archived, or is gone.

  The check and the write are one conditional `UPDATE`, so two concurrent
  calls for one target cannot both move it: Postgres re-checks the `WHERE`
  once it holds the row lock, and the loser updates no row.
  """
  @spec put_program(integer(), integer()) :: DeliveryTarget.t() | nil
  def put_program(target_id, program_id) do
    DeliveryTarget
    |> where([dt], dt.id == ^target_id)
    |> where([dt], is_nil(dt.program_id) or dt.program_id == ^program_id)
    |> where([dt], is_nil(dt.archived_at))
    |> select([dt], dt)
    |> Repo.update_all(set: [program_id: program_id, updated_at: DateTime.utc_now()])
    |> single_row()
  end

  @doc """
  Locks program `program_id`'s row `FOR UPDATE` and returns it, or `nil` when
  it is gone. Must run inside a transaction. Assigning a target and archiving
  take this lock first, so an archive can never judge the program complete
  while an unfinished target is joining it.
  """
  @spec lock_program(integer()) :: Program.t() | nil
  def lock_program(program_id) do
    Program
    |> where([p], p.id == ^program_id)
    |> lock("FOR UPDATE")
    |> Repo.one()
  end

  @doc """
  Clears target `target_id`'s program, but only while it is still in program
  `program_id`. Returns the updated target, or `nil` when it had already left.
  """
  @spec clear_program(integer(), integer()) :: DeliveryTarget.t() | nil
  def clear_program(target_id, program_id) do
    DeliveryTarget
    |> where([dt], dt.id == ^target_id and dt.program_id == ^program_id)
    |> select([dt], dt)
    |> Repo.update_all(set: [program_id: nil, updated_at: DateTime.utc_now()])
    |> single_row()
  end

  @doc """
  One `{program_id, target_id, board_id}` row per member goal of the programs
  `program_ids` on a board `scope` can access, archived goals and archived
  member targets included, as `list_member_targets/2` counts them. The app
  API (`Kanban.Programs.AppPrograms`) reads the board ids to leave out work
  on boards outside the plan. An empty list runs no query.
  """
  @spec list_member_goal_boards(Scope.t() | nil, [integer()]) ::
          [{integer(), integer(), integer()}]
  def list_member_goal_boards(_scope, []), do: []

  def list_member_goal_boards(scope, program_ids) when is_list(program_ids) do
    # BoardScope's joins are positional ([t, c]), so it is applied first and
    # every later binding is named.
    Task
    |> where([t], t.type == :goal)
    |> BoardScope.apply_board_scope_with_column_join(scope)
    |> join(:inner, [t], dt in DeliveryTarget, as: :member, on: dt.id == t.target_id)
    |> join(:inner, [t], col in assoc(t, :column), as: :goal_column)
    |> where([member: dt], dt.program_id in ^program_ids)
    |> select([member: dt, goal_column: col], {dt.program_id, dt.id, col.board_id})
    |> Repo.all()
  end

  defp single_row({1, [%DeliveryTarget{} = target]}), do: target
  defp single_row({0, _}), do: nil

  # Visible = owned by the caller, or holding a member target they can see.
  defp where_visible(query, %Scope{user: %{id: user_id}} = scope) do
    where(
      query,
      [p],
      p.owner_id == ^user_id or p.id in subquery(visible_program_ids_query(scope))
    )
  end

  defp where_visible(query, scope) do
    where(query, [p], p.id in subquery(visible_program_ids_query(scope)))
  end

  # Distinct program ids that have at least one member target visible to the
  # caller. Used as a subquery, so it cannot fan out the outer Program query.
  defp visible_program_ids_query(scope) do
    DeliveryTarget
    |> where([dt], not is_nil(dt.program_id))
    |> where([dt], dt.id in subquery(Targets.Queries.member_target_ids_query(scope)))
    |> select([dt], dt.program_id)
  end
end
