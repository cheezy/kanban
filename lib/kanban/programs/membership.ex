defmodule Kanban.Programs.Membership do
  @moduledoc """
  Which targets are in which program, and who may change that.

  `Kanban.Programs` delegates its membership functions here, so this module
  holds the rules and `Kanban.Programs` stays the one public API.

  ## Adding a target

  `assign_target/3` needs three things of the caller:

    1. they own the program (`Kanban.Programs.get_owned_program/2`);
    2. they can see the target (`Kanban.Targets.get_target/2`);
    3. they may change the target: they own it, or they can write (`:owner`
       or `:modify` access) to a board one of its goals is on.

  The third rule matches goal assignment, which needs write access to the
  goal's board. Without it anyone who can only read a board could pin a
  colleague's target into their own program, where its owner could neither
  remove it nor add it to a program of theirs. `list_assignable_targets/2`
  offers only targets that pass all three, so the form never shows an Add
  button that would be refused. A refused caller who can see the target gets
  `{:error, :not_authorized}`.

  A target already in another program is refused with
  `{:error, :already_in_program}` rather than moved; the check and the write
  are one conditional update. An archived target cannot be added, though a
  member archived later stays a member. Assigning and archiving take the
  program row lock first (`with_program_lock/2`), so an archive never judges a
  program complete while an unfinished target is joining it.

  ## Removing a target

  The program's owner can remove any member, including one they can no longer
  see, so a membership is never stranded (`unassign_target/2,3`). The
  target's owner can take their own target out of whatever program holds it
  (`leave_program/2`), so a membership can never be imposed on them.

  ## The edit form's member list

  `list_removable_member_targets/2` lists every member for the program's
  owner. A member they can no longer see comes back with only its `id` and
  `program_id`, and `name` and `target_date` left `nil`, so the form can offer
  to remove it without showing its current name or date.
  """

  import Ecto.Query, warn: false

  alias Kanban.Accounts.Scope
  alias Kanban.Programs
  alias Kanban.Programs.Program
  alias Kanban.Programs.ProgramTelemetry
  alias Kanban.Programs.Queries
  alias Kanban.Repo
  alias Kanban.Targets
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Workspaces.Policy

  @write_access [:owner, :modify]

  @doc "See `Kanban.Programs.assign_target/3`."
  @spec assign_target(Scope.t() | nil, Program.t(), DeliveryTarget.t()) ::
          {:ok, DeliveryTarget.t()}
          | {:error, :not_found | :not_authorized | :already_in_program | :archived}
  def assign_target(scope, %Program{id: program_id}, %DeliveryTarget{id: target_id}) do
    with {:ok, program} <- Programs.get_owned_program(scope, program_id),
         {:ok, target} <- Targets.get_target(scope, target_id),
         :ok <- authorize_change(scope, target) do
      with_program_lock(program.id, &put_target(target, &1))
    end
  end

  @doc "See `Kanban.Programs.unassign_target/2`."
  @spec unassign_target(Scope.t() | nil, DeliveryTarget.t()) ::
          {:ok, DeliveryTarget.t()} | {:error, :not_found}
  def unassign_target(scope, %DeliveryTarget{id: target_id}) do
    with {:ok, target} <- fetch_removable_target(scope, target_id) do
      clear_target(scope, target)
    end
  end

  @doc "See `Kanban.Programs.unassign_target/3`."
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

  @doc "See `Kanban.Programs.leave_program/2`."
  @spec leave_program(Scope.t() | nil, integer() | String.t()) ::
          {:ok, DeliveryTarget.t()} | {:error, :not_found}
  def leave_program(scope, target_id) do
    with {:ok, target} <- Targets.get_owned_target(scope, target_id) do
      release_target(target)
    end
  end

  @doc "See `Kanban.Programs.list_removable_member_targets/2`."
  @spec list_removable_member_targets(Scope.t() | nil, Program.t()) :: [DeliveryTarget.t()]
  def list_removable_member_targets(scope, %Program{id: program_id}) do
    case Programs.get_owned_program(scope, program_id) do
      {:ok, program} -> Queries.list_owner_member_targets(scope, program)
      {:error, :not_found} -> []
    end
  end

  @doc "See `Kanban.Programs.list_assignable_targets/2`."
  @spec list_assignable_targets(Scope.t() | nil, Program.t()) :: [DeliveryTarget.t()]
  def list_assignable_targets(scope, %Program{id: program_id}) do
    case Programs.get_owned_program(scope, program_id) do
      {:ok, _program} ->
        targets = Queries.list_unassigned_targets(scope)
        changeable = changeable_target_ids(scope, targets)
        Enum.filter(targets, &MapSet.member?(changeable, &1.id))

      {:error, :not_found} ->
        []
    end
  end

  @doc "See `Kanban.Programs.list_unavailable_targets/2`."
  @spec list_unavailable_targets(Scope.t() | nil, Program.t()) :: [DeliveryTarget.t()]
  def list_unavailable_targets(scope, %Program{id: program_id}) do
    case Programs.get_owned_program(scope, program_id) do
      {:ok, _program} -> Queries.list_targets_in_other_programs(scope, program_id)
      {:error, :not_found} -> []
    end
  end

  @doc """
  Runs `fun` on program `program_id`'s row locked `FOR UPDATE`, in one
  transaction, so assigning a target and archiving never interleave (see
  `Kanban.Programs.Queries.lock_program/1`). Returns `{:error, :not_found}`
  when the program is gone.
  """
  @spec with_program_lock(integer(), (Program.t() -> result)) :: result | {:error, :not_found}
        when result: term()
  def with_program_lock(program_id, fun) do
    Repo.transact(fn ->
      case Queries.lock_program(program_id) do
        nil -> {:error, :not_found}
        %Program{} = locked -> fun.(locked)
      end
    end)
  end

  @doc """
  The ids of the `targets` the scoped user may change: those they own, and
  those with a goal on a board they can write to. Two queries whatever the
  number of targets. An empty list or a userless scope gives an empty set.
  """
  @spec changeable_target_ids(Scope.t() | nil, [DeliveryTarget.t()]) :: MapSet.t(integer())
  def changeable_target_ids(scope, targets) do
    case scope_user(scope) do
      nil -> MapSet.new()
      user -> owned_or_writable_ids(user, targets)
    end
  end

  defp owned_or_writable_ids(user, targets) do
    {owned, others} = Enum.split_with(targets, &(&1.owner_id == user.id))
    owned_ids = Enum.map(owned, & &1.id)

    others
    |> Enum.map(& &1.id)
    |> writable_target_ids(user)
    |> Enum.concat(owned_ids)
    |> MapSet.new()
  end

  # The targets among `target_ids` with a goal on a board `user` can write to.
  defp writable_target_ids(target_ids, user) do
    goal_boards = Queries.list_target_goal_boards(target_ids)
    access = board_accesses(goal_boards, user)

    for {target_id, board_id} <- goal_boards,
        Map.get(access, board_id) in @write_access,
        do: target_id
  end

  defp board_accesses(goal_boards, user) do
    goal_boards
    |> Enum.map(fn {_target_id, board_id} -> board_id end)
    |> Enum.uniq()
    |> Policy.effective_board_accesses(user)
  end

  defp authorize_change(scope, %DeliveryTarget{id: id} = target) do
    changeable = changeable_target_ids(scope, [target])
    if MapSet.member?(changeable, id), do: :ok, else: {:error, :not_authorized}
  end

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
    with {:ok, program} <- Programs.get_owned_program(scope, target.program_id) do
      case Queries.clear_program(target.id, program.id) do
        nil ->
          {:error, :not_found}

        %DeliveryTarget{} = updated ->
          ProgramTelemetry.target_unassigned({:ok, updated}, program)
      end
    end
  end

  # The target's owner takes it out of its program, whoever owns the program.
  # A target that already left (or was never in one) is returned unchanged.
  defp release_target(%DeliveryTarget{program_id: nil} = target), do: {:ok, target}

  defp release_target(%DeliveryTarget{program_id: program_id} = target) do
    case Queries.clear_program(target.id, program_id) do
      # Another call moved or removed it first; report where it is now.
      nil -> current_target(target.id)
      %DeliveryTarget{} = updated -> report_release(updated, program_id, target.owner_id)
    end
  end

  defp current_target(target_id) do
    case Repo.get(DeliveryTarget, target_id) do
      nil -> {:error, :not_found}
      %DeliveryTarget{} = current -> {:ok, current}
    end
  end

  defp report_release(updated, program_id, actor_user_id) do
    case Repo.get(Program, program_id) do
      nil ->
        {:ok, updated}

      %Program{} = program ->
        ProgramTelemetry.target_unassigned({:ok, updated}, program, actor_user_id)
    end
  end

  defp scope_user(%Scope{user: %{id: _} = user}), do: user
  defp scope_user(_), do: nil
end
