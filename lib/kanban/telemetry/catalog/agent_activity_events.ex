defmodule Kanban.Telemetry.Catalog.AgentActivityEvents do
  @moduledoc """
  The agent activity events in `Kanban.Telemetry.Catalog`.

  `Kanban.AgentActivity` emits `agent_activity_recorded` once per accepted
  activity report (`POST /api/tasks/:id/activity`). `count` is the number of
  events the report carried. Metadata carries the event's `step` and `state`
  only: `:heartbeat` and `:none` until step events are accepted. No agent
  name, task title, command or token is ever sent. Both come from fixed atom
  sets, so both are tags. A heartbeat arrives about once a minute per working
  agent, so the event is not persisted.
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
        "The claim holder's activity report was accepted through POST /api/tasks/:id/activity. count is the number of events accepted; step is :heartbeat and state is :none until step events are accepted. No agent name, task title, command or token is sent.",
      legacy: false,
      metrics: [sum: :count],
      persist: false,
      tags: [:step, :state]
    }
  ]

  @doc "The agent activity entries, in declaration order."
  def events, do: @events
end
