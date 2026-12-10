defmodule Kanban.Telemetry.Catalog.TargetEvents do
  @moduledoc """
  The delivery target and program events in `Kanban.Telemetry.Catalog`.

  They are emitted by `Kanban.Targets.TargetTelemetry` and
  `Kanban.Programs.ProgramTelemetry` once the change they report has been
  saved, so a refused, invalid or no-op change emits nothing. The one
  exception is `forecast_computed`, emitted by `Kanban.Forecasts` each time
  it stores a recomputed forecast.
  `status_changed` fires only when the stored status watermark actually
  changes, never on every hourly sweep.

  A delivery target spans boards and has no `board_id` of its own, so only
  the goal assignment events carry one: the goal's board. A program has no
  board either, and its events carry none. Metadata carries ids, field names
  and status atoms only. A target's or program's name and description are
  never sent, because telemetry handlers may forward events to tools
  outside the app. `Kanban.Telemetry.Catalog` appends these entries to its
  own list; nothing else should call this module.
  """

  @events [
    %{
      name: [:kanban, :target, :created],
      kind: :event,
      domain: :target,
      measurements: [:count],
      metadata: [:target_id, :actor_user_id],
      description: "A user created a delivery target. actor_user_id is its owner.",
      legacy: false,
      metrics: [counter: :count],
      persist: false
    },
    %{
      name: [:kanban, :target, :updated],
      kind: :event,
      domain: :target,
      measurements: [:count],
      metadata: [:target_id, :actor_user_id, :fields],
      description:
        "A target's owner changed it. fields lists the changed field names, never their values; saving no change emits nothing.",
      legacy: false,
      metrics: [counter: :count],
      persist: false
    },
    %{
      name: [:kanban, :target, :archived],
      kind: :event,
      domain: :target,
      measurements: [:count],
      metadata: [:target_id, :actor_user_id],
      description: "A target's owner archived an active, complete target.",
      legacy: false,
      metrics: [counter: :count],
      persist: false
    },
    %{
      name: [:kanban, :target, :unarchived],
      kind: :event,
      domain: :target,
      measurements: [:count],
      metadata: [:target_id, :actor_user_id],
      description: "A target's owner restored an archived target.",
      legacy: false,
      metrics: [counter: :count],
      persist: false
    },
    %{
      name: [:kanban, :target, :goal_assigned],
      kind: :event,
      domain: :target,
      measurements: [:count],
      metadata: [:target_id, :goal_id, :board_id, :actor_user_id],
      description:
        "A goal was attached to a target. board_id is the goal's board; assigning the target a goal already has emits nothing.",
      legacy: false,
      metrics: [counter: :count],
      persist: false
    },
    %{
      name: [:kanban, :target, :goal_unassigned],
      kind: :event,
      domain: :target,
      measurements: [:count],
      metadata: [:target_id, :goal_id, :board_id, :actor_user_id],
      description:
        "A goal was detached from its target. target_id is the target it left; a goal with no target emits nothing.",
      legacy: false,
      metrics: [counter: :count],
      persist: false
    },
    %{
      name: [:kanban, :target, :status_changed],
      kind: :event,
      domain: :target,
      measurements: [:count],
      metadata: [:target_id, :from_status, :to_status],
      description:
        "The status sweep recorded a new delivery status for a target. from_status is nil on the first observation; both are :on_track, :at_risk, :missed or :complete.",
      legacy: false,
      metrics: [counter: :count],
      persist: false
    },
    %{
      name: [:kanban, :target, :dependency_added],
      kind: :event,
      domain: :target,
      measurements: [:count],
      metadata: [:target_id, :predecessor_id, :actor_user_id],
      description:
        "A target's owner made it depend on another target. target_id is the dependent, predecessor_id the target it waits for; a refused add emits nothing.",
      legacy: false,
      metrics: [counter: :count],
      persist: false
    },
    %{
      name: [:kanban, :target, :dependency_removed],
      kind: :event,
      domain: :target,
      measurements: [:count],
      metadata: [:target_id, :predecessor_id, :actor_user_id],
      description:
        "A target's owner removed one of its dependencies. target_id is the dependent, predecessor_id the target it no longer waits for; removing a missing edge emits nothing.",
      legacy: false,
      metrics: [counter: :count],
      persist: false
    },
    %{
      name: [:kanban, :program, :created],
      kind: :event,
      domain: :program,
      measurements: [:count],
      metadata: [:program_id, :actor_user_id],
      description: "A user created a program. actor_user_id is its owner.",
      legacy: false,
      metrics: [counter: :count],
      persist: false
    },
    %{
      name: [:kanban, :program, :updated],
      kind: :event,
      domain: :program,
      measurements: [:count],
      metadata: [:program_id, :actor_user_id, :fields],
      description:
        "A program's owner changed it. fields lists the changed field names, never their values; saving no change emits nothing.",
      legacy: false,
      metrics: [counter: :count],
      persist: false
    },
    %{
      name: [:kanban, :program, :target_assigned],
      kind: :event,
      domain: :program,
      measurements: [:count],
      metadata: [:program_id, :target_id, :actor_user_id],
      description:
        "A program's owner added a target to it. Assigning a target to the program it is already in emits nothing.",
      legacy: false,
      metrics: [counter: :count],
      persist: false
    },
    %{
      name: [:kanban, :program, :target_unassigned],
      kind: :event,
      domain: :program,
      measurements: [:count],
      metadata: [:program_id, :target_id, :actor_user_id],
      description:
        "A target left a program: its program's owner removed it, or its own owner took it out. actor_user_id is whoever removed it; program_id is the program it left; a target in no program emits nothing.",
      legacy: false,
      metrics: [counter: :count],
      persist: false
    },
    %{
      name: [:kanban, :target, :forecast_computed],
      kind: :event,
      domain: :target,
      measurements: [:count, :duration_ms, :trials],
      metadata: [:target_id, :program_id, :outcome],
      description:
        "Kanban.Forecasts stored a target's or program's Monte Carlo forecast. A target's forecast carries its target_id and its program_id (nil when in no program); a program's carries program_id and a nil target_id. outcome is :forecast, :beyond_horizon, :nothing_remaining or :no_throughput; trials is 0 when nothing was simulated. Deleting the row of a missing or archived subject emits nothing.",
      legacy: false,
      metrics: [counter: :count, summary: :duration_ms],
      persist: false
    }
  ]

  @doc """
  Returns the delivery target and program entries, in declaration order.
  """
  @spec events() :: [Kanban.Telemetry.Catalog.entry()]
  def events, do: @events
end
