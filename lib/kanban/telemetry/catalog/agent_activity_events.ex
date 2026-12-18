defmodule Kanban.Telemetry.Catalog.AgentActivityEvents do
  @moduledoc """
  The agent activity events in `Kanban.Telemetry.Catalog`.

  `Kanban.AgentActivity` emits `agent_activity_recorded` for an accepted
  activity report (`POST /api/tasks/:id/activity`), once per distinct step
  and state the report carried. `count` is the number of the report's events
  with that step and state, so a report's counts add up to its `accepted`.
  Metadata carries the `step` and `state` only: `:heartbeat` and `:none` for
  a heartbeat, else a non-hook workflow step (`:claim`, `:explorer`,
  `:planner`, `:implementation`, `:reviewer`, `:complete` or `:review_gate`)
  and its state (`:started`, `:finished`, `:failed` or `:skipped`). No agent
  name, task title, command or token is ever sent. Both come from fixed atom
  sets, so both are tags. A heartbeat arrives about once a minute per working
  agent, so the event is not persisted.

  `KanbanWeb.API.AgentActivityController` emits
  `agent_session_signal_recorded` once per recorded session signal (`POST
  /api/agent_sessions/signal`), with `count` 1; a signal ignored because its
  agent holds a claim in Doing emits nothing. Metadata carries the
  signal's `activity` only: `:after_review`, `:after_goal`, or `:none` when
  the signal names none. No session key, agent name or token is ever sent.
  It is a tag, and the event is not persisted, for the same reasons.

  `Kanban.Telemetry.Catalog` appends these entries to its own list; nothing
  else should call this module.
  """

  @events [
    %{
      name: [:kanban, :api, :agent_activity_recorded],
      kind: :event,
      domain: :api,
      measurements: [:count],
      metadata: [:step, :state],
      description:
        "The claim holder's activity report was accepted through POST /api/tasks/:id/activity. Emitted once per distinct step and state in the report; count is the number of its events with that step and state. step is :heartbeat with state :none, or a non-hook workflow step with state :started, :finished, :failed or :skipped. No agent name, task title, command or token is sent.",
      legacy: false,
      metrics: [sum: :count],
      persist: false,
      tags: [:step, :state]
    },
    %{
      name: [:kanban, :api, :agent_session_signal_recorded],
      kind: :event,
      domain: :api,
      measurements: [:count],
      metadata: [:activity],
      description:
        "A session signal was recorded through POST /api/agent_sessions/signal. A signal ignored because its agent holds a claim in Doing emits nothing. count is 1; activity is :after_review, :after_goal or :none. No session key, agent name or token is sent.",
      legacy: false,
      metrics: [sum: :count],
      persist: false,
      tags: [:activity]
    }
  ]

  @doc "The agent activity entries, in declaration order."
  def events, do: @events
end
