defmodule Kanban.Programs.ProgramTelemetry do
  @moduledoc """
  Emits the program telemetry events through `Kanban.Telemetry`.

  Every event is emitted only after the change it reports has been saved, so
  a refused or invalid change emits nothing. The functions take a result and
  return it unchanged, so they can sit at the end of a pipe. A change that
  saves nothing new (an edit that changes no field, assigning a target to the
  program it is already in, or unassigning a target that is in no program)
  emits nothing either.

  Creating, editing and membership changes are owner-only, so the program's
  `owner_id` is the actor. A program has no board of its own, so no event
  carries a `board_id`. Metadata carries ids and field names only. A
  program's name and description are never sent.
  """

  alias Kanban.Programs.Program
  alias Kanban.Targets.DeliveryTarget

  @edited_fields [:name, :target_date, :description]

  @doc """
  Emits `[:kanban, :program, :created]` when `result` is a saved program.
  Returns `result`.
  """
  @spec created(result) :: result when result: term()
  def created({:ok, %Program{} = program} = result) do
    Kanban.Telemetry.emit([:kanban, :program, :created], %{count: 1}, %{
      program_id: program.id,
      actor_user_id: program.owner_id
    })

    result
  end

  def created(result), do: result

  @doc """
  Emits `[:kanban, :program, :updated]` when `result` is a saved program
  whose editable fields differ from `before`. `fields` lists the changed
  field names, never their values. Returns `result`.
  """
  @spec updated(result, Program.t()) :: result when result: term()
  def updated({:ok, %Program{} = program} = result, %Program{} = before) do
    case Enum.filter(@edited_fields, &(Map.get(program, &1) != Map.get(before, &1))) do
      [] ->
        result

      fields ->
        Kanban.Telemetry.emit([:kanban, :program, :updated], %{count: 1}, %{
          program_id: program.id,
          actor_user_id: program.owner_id,
          fields: fields
        })

        result
    end
  end

  def updated(result, _before), do: result

  @doc """
  Emits `[:kanban, :program, :target_assigned]` when `result` is a target
  saved into `program`. Returns `result`.

  `Kanban.Programs.assign_target/3` calls it only after a write, never for a
  target already in the program, so that no-op emits nothing.
  """
  @spec target_assigned(result, Program.t()) :: result when result: term()
  def target_assigned({:ok, %DeliveryTarget{} = target} = result, %Program{} = program) do
    Kanban.Telemetry.emit([:kanban, :program, :target_assigned], %{count: 1}, %{
      program_id: program.id,
      target_id: target.id,
      actor_user_id: program.owner_id
    })

    result
  end

  def target_assigned(result, _program), do: result

  @doc """
  Emits `[:kanban, :program, :target_unassigned]` when `result` is a target
  saved out of `program`. Returns `result`.

  `Kanban.Programs.unassign_target/2` calls it only after a write, never for
  a target in no program, so that no-op emits nothing.
  """
  @spec target_unassigned(result, Program.t()) :: result when result: term()
  def target_unassigned(result, %Program{} = program),
    do: target_unassigned(result, program, program.owner_id)

  @doc """
  Like `target_unassigned/2`, naming `actor_user_id` as the user who removed
  the target. `Kanban.Programs.leave_program/2` passes the target's owner,
  who need not own the program.
  """
  @spec target_unassigned(result, Program.t(), integer()) :: result when result: term()
  def target_unassigned(
        {:ok, %DeliveryTarget{} = target} = result,
        %Program{} = program,
        actor_user_id
      ) do
    Kanban.Telemetry.emit([:kanban, :program, :target_unassigned], %{count: 1}, %{
      program_id: program.id,
      target_id: target.id,
      actor_user_id: actor_user_id
    })

    result
  end

  def target_unassigned(result, _program, _actor_user_id), do: result
end
