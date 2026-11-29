defmodule Kanban.Programs do
  @moduledoc """
  Board-scoped reads, owner-only writes and target membership for programs.

  A `Kanban.Programs.Program` groups `Kanban.Targets.DeliveryTarget`s toward a
  dated outcome, one level above them. It contains only targets: a target
  belongs to at most one program through `delivery_targets.program_id`, and a
  program never contains a goal or another program.

  ## Visibility

  A program has no board of its own. It is visible to a caller when at least
  one of its member targets is visible, and a target is visible when it has a
  goal-type member on a board the caller can access (see `Kanban.Targets`).
  Visibility flows through boards, never through program or target
  ownership. `list_programs/1`, `list_archived_programs/1` and `get_program/2`
  apply it; the queries live in `Kanban.Programs.Queries`, built on
  `Kanban.Targets.Queries.member_target_ids_query/1`. An archived member
  target stays a member and still counts. A `nil` or userless scope applies
  no board filter, matching `Kanban.Targets`.

  ## Ownership

  Programs are owned by the user who created them. `get_owned_program/2` is
  scoped by ownership instead of visibility, so an owner can open a program
  that has no visible member yet. Every write — `update_program/3`,
  `assign_target/3` and `unassign_target/2` — re-fetches the program through
  it, so only the owner can change a program or its membership, and a caller
  who is not the owner gets `{:error, :not_found}`, which does not reveal
  that the program exists.

  ## Membership

  `assign_target/3` re-fetches the target through `Kanban.Targets.get_target/2`
  with the caller's scope, so a caller can only add a target they can see.
  Who owns the target does not matter. A target already in another program is
  refused with `{:error, :already_in_program}` rather than moved; the check and
  the write are one conditional update, so two concurrent assigns cannot both
  succeed. An archived target cannot be added, though a member that is later
  archived stays a member.

  `unassign_target/2` needs only program ownership, so the owner can remove a
  member they can no longer see; otherwise a target whose goals moved or whose
  board access was lost would be stuck in the program for good.

  ## Progress and archiving

  `list_programs_with_status/2` and `get_program_progress/3` return each
  program's progress, status and estimated completion date, pooled from the
  goals of all its visible member targets by `Kanban.Programs.Progress`. `now`
  is injected here, defaulting to `DateTime.utc_now/0`; a caller with a viewer
  timezone passes `Kanban.Timezone.local_now/1`. Each `list_programs_with_status/2`
  entry also carries `:target_count`, the number of visible member targets,
  for the boards-page Program cards.

  `archive_program/2` is owner-only and re-derives the status server-side,
  archiving only a `:complete` program. `unarchive_program/2` is owner-only
  and not gated on status.
  """

  import Ecto.Query, warn: false

  alias Kanban.Accounts.Scope
  alias Kanban.Programs.Program
  alias Kanban.Programs.ProgramTelemetry
  alias Kanban.Programs.Progress
  alias Kanban.Programs.Queries
  alias Kanban.Programs.StatusWatermark
  alias Kanban.Repo
  alias Kanban.Targets
  alias Kanban.Targets.DeliveryTarget

  @typedoc """
  One `list_programs_with_status/2` entry: a
  `t:Kanban.Programs.Progress.program_summary/0` plus `:target_count`, the
  number of the program's member targets visible to the caller, archived
  members included.
  """
  @type program_status_summary :: %{
          program: Program.t(),
          status: Targets.Status.status(),
          completed: non_neg_integer(),
          total: non_neg_integer(),
          percentage: 0..100,
          estimated_completion_date: Date.t() | nil,
          target_count: non_neg_integer()
        }

  @doc """
  Lists the active programs visible to `scope`, ordered by `target_date` then
  `id`. A program with no visible member target is not listed.
  """
  @spec list_programs(Scope.t() | nil) :: [Program.t()]
  def list_programs(scope), do: Queries.list_programs(scope)

  @doc """
  Lists the archived programs visible to `scope`, most recently archived
  first.
  """
  @spec list_archived_programs(Scope.t() | nil) :: [Program.t()]
  def list_archived_programs(scope), do: Queries.list_archived_programs(scope)

  @doc """
  Fetches a program visible to `scope` by id, archived or not.

  Returns `{:error, :not_found}` when the program is missing or has no member
  target visible to the caller, including an empty program.
  """
  @spec get_program(Scope.t() | nil, integer() | String.t()) ::
          {:ok, Program.t()} | {:error, :not_found}
  def get_program(scope, id), do: Queries.get_program(scope, id)

  @doc """
  Fetches a program the scoped user owns, by id, even when it has no member.

  Returns `{:error, :not_found}` when the program is missing, owned by
  another user, or the scope has no user.
  """
  @spec get_owned_program(Scope.t() | nil, integer() | String.t()) ::
          {:ok, Program.t()} | {:error, :not_found}
  def get_owned_program(scope, id) do
    case scope_user(scope) do
      nil ->
        {:error, :not_found}

      %{id: user_id} ->
        Program
        |> where([p], p.id == ^id and p.owner_id == ^user_id)
        |> Repo.one()
        |> case do
          nil -> {:error, :not_found}
          %Program{} = program -> {:ok, program}
        end
    end
  end

  @doc """
  Creates a program owned by the scoped user.

  `owner_id` is stamped from `scope.user.id` on the struct and never cast from
  `attrs`. Returns `{:error, :not_authorized}` when the scope has no user.
  """
  @spec create_program(Scope.t() | nil, map()) ::
          {:ok, Program.t()} | {:error, Ecto.Changeset.t()} | {:error, :not_authorized}
  def create_program(scope, attrs) do
    case scope_user(scope) do
      nil ->
        {:error, :not_authorized}

      %{id: user_id} ->
        %Program{owner_id: user_id}
        |> Program.changeset(attrs)
        |> Repo.insert()
        |> ProgramTelemetry.created()
    end
  end

  @doc """
  Updates a program's `name`, `target_date` and `description`. Owner-only.

  The program is re-fetched through `get_owned_program/2`, so a caller who
  does not own it gets `{:error, :not_found}` and nothing changes.
  """
  @spec update_program(Scope.t() | nil, Program.t(), map()) ::
          {:ok, Program.t()} | {:error, Ecto.Changeset.t()} | {:error, :not_found}
  def update_program(scope, %Program{id: id}, attrs) do
    with {:ok, program} <- get_owned_program(scope, id) do
      program
      |> Program.changeset(attrs)
      |> Repo.update()
      |> ProgramTelemetry.updated(program)
    end
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking program changes, so a form never
  builds `Program.changeset/2` directly.

  It takes the scope first, like every function here, but builds the same
  changeset for any caller: a changeset writes nothing, and the save
  (`create_program/2` or `update_program/3`) is where ownership is checked.
  `owner_id` is never cast.
  """
  @spec change_program(Scope.t() | nil, Program.t(), map()) :: Ecto.Changeset.t()
  def change_program(_scope, %Program{} = program, attrs \\ %{}) do
    Program.changeset(program, attrs)
  end

  @doc """
  Adds `target` to `program`.

  The caller must own the program and be able to see the target; otherwise
  the result is `{:error, :not_found}` and nothing changes. A target already
  in another program is refused with `{:error, :already_in_program}`, and an
  archived target with `{:error, :archived}`, matching what
  `list_assignable_targets/2` offers. Assigning a target to the program it is
  already in returns it unchanged, archived or not, because an archived
  member stays a member.
  """
  @spec assign_target(Scope.t() | nil, Program.t(), DeliveryTarget.t()) ::
          {:ok, DeliveryTarget.t()} | {:error, :not_found | :already_in_program | :archived}
  def assign_target(scope, %Program{id: program_id}, %DeliveryTarget{id: target_id}) do
    with {:ok, program} <- get_owned_program(scope, program_id),
         {:ok, target} <- Targets.get_target(scope, target_id) do
      with_program_lock(program.id, &put_target(target, &1))
    end
  end

  @doc """
  Removes `target` from its program.

  The caller must own the program the target is in; otherwise the result is
  `{:error, :not_found}` and nothing changes. The owner may remove a member
  they can no longer see — after losing access to its boards, or once its
  goals were moved, unlinked or deleted — so a membership is never stranded.
  A target that is in no program is returned unchanged when the caller can
  see it, and is `{:error, :not_found}` otherwise.
  """
  @spec unassign_target(Scope.t() | nil, DeliveryTarget.t()) ::
          {:ok, DeliveryTarget.t()} | {:error, :not_found}
  def unassign_target(scope, %DeliveryTarget{id: target_id}) do
    with {:ok, target} <- fetch_removable_target(scope, target_id) do
      clear_target(scope, target)
    end
  end

  @doc """
  Removes `target` from `program`, but only while it is a member of that
  program.

  Behaves like `unassign_target/2`, except that a target in another program,
  or in none, is `{:error, :not_found}` and nothing changes, so a form for one
  program can never take a target out of a different one.
  """
  @spec unassign_target(Scope.t() | nil, Program.t(), DeliveryTarget.t()) ::
          {:ok, DeliveryTarget.t()} | {:error, :not_found}
  def unassign_target(scope, %Program{id: program_id}, %DeliveryTarget{id: target_id}) do
    case fetch_removable_target(scope, target_id) do
      {:ok, %DeliveryTarget{program_id: ^program_id} = target} when not is_nil(program_id) ->
        clear_target(scope, target)

      _not_a_member ->
        {:error, :not_found}
    end
  end

  @doc """
  Lists the member targets of `program` that are visible to `scope`, archived
  ones included, ordered by `target_date` then `id`.
  """
  @spec list_member_targets(Scope.t() | nil, Program.t()) :: [DeliveryTarget.t()]
  def list_member_targets(scope, %Program{} = program) do
    Queries.list_member_targets(scope, program)
  end

  @doc """
  Lists every member target of `program` for its owner, ordered by
  `target_date` then `id`, including members the owner can no longer see
  (their goals were moved, deleted or are on a board the owner left), so the
  edit form can always offer to remove them. Returns `[]` when the scoped user
  does not own the program.
  """
  @spec list_removable_member_targets(Scope.t() | nil, Program.t()) :: [DeliveryTarget.t()]
  def list_removable_member_targets(scope, %Program{id: program_id}) do
    case get_owned_program(scope, program_id) do
      {:ok, program} -> Queries.list_all_member_targets(program)
      {:error, :not_found} -> []
    end
  end

  @doc """
  Lists the targets the scoped user could add to `program`: active targets
  they can see that are in no program, whoever owns them. Returns `[]` when
  the scoped user does not own the program.
  """
  @spec list_assignable_targets(Scope.t() | nil, Program.t()) :: [DeliveryTarget.t()]
  def list_assignable_targets(scope, %Program{id: program_id}) do
    case get_owned_program(scope, program_id) do
      {:ok, _program} -> Queries.list_unassigned_targets(scope)
      {:error, :not_found} -> []
    end
  end

  @doc """
  Lists the active targets the scoped user can see that are already in
  another program, each with its `:program` preloaded, so a form can show
  them as unavailable and name the program that holds them. Returns `[]` when
  the scoped user does not own `program`.
  """
  @spec list_unavailable_targets(Scope.t() | nil, Program.t()) :: [DeliveryTarget.t()]
  def list_unavailable_targets(scope, %Program{id: program_id}) do
    case get_owned_program(scope, program_id) do
      {:ok, _program} -> Queries.list_targets_in_other_programs(scope, program_id)
      {:error, :not_found} -> []
    end
  end

  @doc """
  Lists the active programs visible to `scope`, each as a
  `t:Kanban.Programs.Progress.program_summary/0`, in `list_programs/1` order.

  Progress, status and estimate are pooled over every visible member target's
  goals. The lead-time sample is fetched once for the whole list. Each entry
  also carries `:target_count`, the number of visible member targets (archived
  ones included), counted from the member rows already fetched.
  """
  @spec list_programs_with_status(Scope.t() | nil, DateTime.t()) :: [program_status_summary()]
  def list_programs_with_status(scope, now \\ DateTime.utc_now()) do
    scope
    |> list_programs()
    |> Enum.map(&{&1, list_member_targets(scope, &1)})
    |> then(&Progress.summarize_programs(scope, &1, now))
    |> Enum.map(&Map.put(&1.summary, :target_count, length(&1.targets)))
  end

  @doc """
  One `{program_id, target_id, board_id}` row per member goal of `program_ids`
  on a board `scope` can access (`Kanban.Programs.Queries.list_member_goal_boards/2`).
  """
  @spec list_member_goal_boards(Scope.t() | nil, [integer()]) ::
          [{integer(), integer(), integer()}]
  def list_member_goal_boards(scope, program_ids),
    do: Queries.list_member_goal_boards(scope, program_ids)

  @doc """
  The pooled summary of one program plus a target summary per visible member
  target.

  The id form re-checks visibility through `get_program/2` and returns
  `{:error, :not_found}` when the caller cannot see the program.
  """
  @spec get_program_progress(Scope.t() | nil, Program.t() | integer() | String.t(), DateTime.t()) ::
          Progress.program_progress() | {:error, :not_found}
  def get_program_progress(scope, program_or_id, now \\ DateTime.utc_now())

  def get_program_progress(scope, %Program{} = program, now) do
    [progress] =
      Progress.summarize_programs(scope, [{program, list_member_targets(scope, program)}], now)

    progress
  end

  def get_program_progress(scope, id, now) when is_integer(id) or is_binary(id) do
    case get_program(scope, id) do
      {:ok, program} -> get_program_progress(scope, program, now)
      {:error, :not_found} = error -> error
    end
  end

  @doc """
  Archives a program the scoped user owns, only when its status — re-derived
  here from its visible member targets' goals, never taken from the caller —
  is `:complete`.

  Returns `{:error, :not_found}` when the program is missing or owned by
  another user, checked before the status so a non-owner learns nothing, and
  `{:error, :not_complete}` otherwise. A program with no member goals derives
  `:on_track` and can never be archived. Archiving an already-archived
  program is a no-op that succeeds and keeps its original `archived_at`.
  """
  @spec archive_program(Scope.t() | nil, integer() | String.t()) ::
          {:ok, Program.t()}
          | {:error, :not_found}
          | {:error, :not_complete}
          | {:error, Ecto.Changeset.t()}
  def archive_program(scope, id) do
    with {:ok, program} <- get_owned_program(scope, id) do
      with_program_lock(program.id, &archive_owned_program(scope, &1))
    end
  end

  # Already archived: a no-op that keeps the original archived_at, so a repeat
  # call never reorders the archived list or re-runs the status gate.
  defp archive_owned_program(_scope, %Program{archived_at: %DateTime{}} = program),
    do: {:ok, program}

  defp archive_owned_program(scope, program) do
    now = DateTime.utc_now()
    members = list_member_targets(scope, program)

    case Progress.derive_program_status(scope, program, members, DateTime.to_date(now)) do
      :complete ->
        # The watermark records :complete too, as a sweep would, so a program
        # archived between sweeps never keeps an old alert that would swallow
        # the next slip after it is unarchived.
        program
        |> Program.archive_changeset(%{archived_at: now})
        |> Program.status_changeset(%{
          last_notified_status: "complete",
          status_changed_at: DateTime.truncate(now, :second)
        })
        |> Repo.update()

      _status ->
        {:error, :not_complete}
    end
  end

  @doc """
  Unarchives a program the scoped user owns, clearing `archived_at`.

  Owner-gated like `archive_program/2` but not gated on status, so a program
  that drifted out of `:complete` while archived can still be restored.
  Returns `{:error, :not_found}` when the program is missing or owned by
  another user.
  """
  @spec unarchive_program(Scope.t() | nil, integer() | String.t()) ::
          {:ok, Program.t()} | {:error, :not_found} | {:error, Ecto.Changeset.t()}
  def unarchive_program(scope, id) do
    with {:ok, program} <- get_owned_program(scope, id) do
      program
      |> Program.archive_changeset(%{archived_at: nil})
      |> Repo.update()
    end
  end

  @doc """
  Owners of every active program, for the status sweeper only. See
  `Kanban.Programs.StatusWatermark.list_active_program_owners/0`.
  """
  defdelegate list_active_program_owners(), to: StatusWatermark

  @doc """
  An owner's active programs outside `except_ids`, for the status sweeper
  only. See `Kanban.Programs.StatusWatermark.list_active_programs_owned_by/2`.
  """
  defdelegate list_active_programs_owned_by(owner, except_ids), to: StatusWatermark

  @doc """
  Records the status the status sweeper observed for a program. See
  `Kanban.Programs.StatusWatermark.record_observed_status/3`.
  """
  defdelegate record_observed_status(program, status, observed_at), to: StatusWatermark

  defp put_target(%DeliveryTarget{program_id: program_id} = target, %Program{id: program_id}) do
    {:ok, target}
  end

  defp put_target(%DeliveryTarget{archived_at: %DateTime{}}, %Program{}) do
    {:error, :archived}
  end

  defp put_target(%DeliveryTarget{} = target, %Program{} = program) do
    case Queries.put_program(target.id, program.id) do
      nil ->
        refused_assignment(target.id)

      %DeliveryTarget{} = updated ->
        ProgramTelemetry.target_assigned({:ok, updated}, program)
    end
  end

  # Why put_program/2 updated no row: the target was archived, or another
  # program took it, after it was read.
  defp refused_assignment(target_id) do
    case Repo.get(DeliveryTarget, target_id) do
      %DeliveryTarget{archived_at: %DateTime{}} -> {:error, :archived}
      _other -> {:error, :already_in_program}
    end
  end

  # Runs `fun` on the program row locked FOR UPDATE, in one transaction, so
  # assigning a target and archiving never interleave (see
  # Queries.lock_program/1).
  defp with_program_lock(program_id, fun) do
    Repo.transact(fn ->
      case Queries.lock_program(program_id) do
        nil -> {:error, :not_found}
        %Program{} = locked -> fun.(locked)
      end
    end)
  end

  # A target the caller can see, or else a member of a program they own: the
  # second lets an owner remove a member that is no longer visible to them.
  defp fetch_removable_target(scope, target_id) do
    case Targets.get_target(scope, target_id) do
      {:ok, target} -> {:ok, target}
      {:error, :not_found} -> get_owned_member_target(scope, target_id)
    end
  end

  defp get_owned_member_target(scope, target_id) do
    case scope_user(scope) do
      nil ->
        {:error, :not_found}

      %{id: user_id} ->
        from(dt in DeliveryTarget,
          join: p in Program,
          on: p.id == dt.program_id,
          where: dt.id == ^target_id and p.owner_id == ^user_id
        )
        |> Repo.one()
        |> case do
          nil -> {:error, :not_found}
          %DeliveryTarget{} = target -> {:ok, target}
        end
    end
  end

  defp clear_target(_scope, %DeliveryTarget{program_id: nil} = target), do: {:ok, target}

  defp clear_target(scope, %DeliveryTarget{} = target) do
    with {:ok, program} <- get_owned_program(scope, target.program_id) do
      case Queries.clear_program(target.id, program.id) do
        nil ->
          {:error, :not_found}

        %DeliveryTarget{} = updated ->
          ProgramTelemetry.target_unassigned({:ok, updated}, program)
      end
    end
  end

  defp scope_user(%Scope{user: %{id: _} = user}), do: user
  defp scope_user(_), do: nil
end
