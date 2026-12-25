defmodule Kanban.Telemetry.Catalog.AgentActivityEvents do
  @moduledoc """
  The agent activity events in `Kanban.Telemetry.Catalog`.

  `Kanban.AgentActivity` emits `agent_activity_recorded` for an accepted
  activity report (`POST /api/tasks/:id/activity`), once per distinct step
  and state the report carried. `count` is the number of the report's events
  with that step and state, so a report's counts add up to its `accepted`.
  Metadata carries the `step` and `state` only: `:heartbeat` and `:none` for
  a heartbeat, `:user_wait` with `:started` or `:finished` for a wait for the
  user (never its kind), else a workflow step (`:claim`, `:before_doing`,
  `:explorer`, `:planner`, `:implementation`, `:reviewer`, `:after_doing`,
  `:complete`, `:before_review`, `:review_gate` or `:after_review`) and its
  state (`:started`, `:finished`, `:failed` or `:skipped`). No agent name,
  task title, command or token is ever sent. Both come from fixed atom sets, so
  both are tags. A heartbeat arrives about once a minute per working agent,
  so the event is not persisted.

  `Kanban.AgentActivity.ReportTelemetry` also emits `hook_outcome_recorded`
  for each hook step event in an accepted report whose state is `finished`
  or `failed`, with `count` 1 and `duration_ms` when the agent sent one.
  Metadata carries the `hook`, its `status` (`:passed`, `:failed` or
  `:timed_out`) and `source` (`:live`), all from fixed atom sets, so all are
  tags. `Kanban.AgentActivity.ResultOutcomes` emits it too, with `source`
  `:result_payload`, for each hook outcome it stores from the `*_result`
  payload of a claim, complete, mark_reviewed or after_goal request; its
  `hook` may also be `:after_goal`. The failing command and reason are never
  sent; they are stored only after redaction. It fires on every hook run, so
  it is not persisted.

  `KanbanWeb.API.AgentActivityController` emits
  `agent_session_signal_recorded` once per recorded session signal (`POST
  /api/agent_sessions/signal`), with `count` 1; a signal ignored because its
  agent holds a claim in Doing emits nothing. Metadata carries the
  signal's `activity` only: `:after_review`, `:after_goal`, or `:none` when
  the signal names none. No session key, agent name or token is ever sent.
  It is a tag, and the event is not persisted, for the same reasons.

  `Kanban.AgentActivity.Retention` emits `retention_swept` once per run (every
  five minutes), with `events`, the `agent_activity_events` rows it deleted
  (0 when `retention_days` is invalid), and `sessions`, the `agent_sessions`
  rows past the Silent threshold it deleted. It has no metadata: no board id,
  agent name or task id is ever sent. It runs every five minutes, so it is not
  persisted.

  `Kanban.AgentActivity.Redactor.audit/2` emits `redacted` once per kind a
  redacting call removed, with `count` 1. Metadata carries the `kind` only, an
  atom from the fixed `Kanban.AgentActivity.Redactor.kinds/0` set, so it is a
  tag. No text, command, task id or agent name is ever sent; the task id goes
  only to the matching `agent_activity_credential_redacted` audit event. It
  can fire on every failing command, so it is not persisted.

  `panel_opened` is emitted with `count` 1 when the live agent panel has opened
  for a viewer: by `KanbanWeb.AgentsLive.Live` as `:page` or `:replay`, on the
  connected mount only, and by `KanbanWeb.AgentsLive` as `:inline`, once per
  selection that opens a panel. Metadata carries the `view` only, so it is a
  tag. No agent name, owner, task id, title or command is ever sent.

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
        "The claim holder's activity report was accepted through POST /api/tasks/:id/activity. Emitted once per distinct step and state in the report; count is the number of its events with that step and state. step is :heartbeat with state :none, :user_wait with state :started or :finished when the agent starts or stops waiting for its user, or a workflow step (hook steps included) with state :started, :finished, :failed or :skipped. No agent name, task title, command or token is sent.",
      legacy: false,
      metrics: [sum: :count],
      persist: false,
      tags: [:step, :state]
    },
    %{
      name: [:kanban, :api, :hook_outcome_recorded],
      kind: :event,
      domain: :api,
      measurements: [:count, :duration_ms],
      metadata: [:hook, :status, :source],
      description:
        "A hook outcome was stored. Emitted with source :live once per hook step event with state finished or failed accepted through POST /api/tasks/:id/activity (a started or skipped hook event emits none), and with source :result_payload once per outcome stored from the *_result payload of a claim, complete, mark_reviewed or after_goal request. count is 1 and duration_ms is the hook's run time when the agent sent one. hook is :before_doing, :after_doing, :before_review, :after_review or, from a result payload only, :after_goal; status is :passed, :failed or :timed_out. No command, reason, output, agent name or task title is sent.",
      legacy: false,
      metrics: [sum: :count, summary: :duration_ms],
      persist: false,
      tags: [:hook, :status, :source]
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
    },
    %{
      name: [:kanban, :agent_activity, :retention_swept],
      kind: :event,
      domain: :agent_activity,
      measurements: [:events, :sessions],
      metadata: [],
      description:
        "The agent activity retention job finished a run. events is the number of agent_activity_events rows deleted (0 when retention_days is invalid); sessions is the number of agent_sessions rows past the Silent threshold deleted. No board id, agent name or task id is sent.",
      legacy: false,
      metrics: [sum: :events, sum: :sessions],
      persist: false
    },
    %{
      name: [:kanban, :agent_activity, :redacted],
      kind: :event,
      domain: :agent_activity,
      measurements: [:count],
      metadata: [:kind],
      description:
        "Kanban.AgentActivity.Redactor redacted a credential from an agent's activity reason or failing command. Emitted once per redacted kind per call; count is 1 and kind is a Kanban.Tasks.CredentialShapes kind or :secret_assignment. No text, command, task id or agent name is sent.",
      legacy: false,
      metrics: [sum: :count],
      persist: false,
      tags: [:kind]
    },
    %{
      name: [:kanban, :agents_live, :panel_opened],
      kind: :event,
      domain: :agents_live,
      measurements: [:count],
      metadata: [:view],
      description:
        "A viewer opened the live agent panel. count is 1; view is :page for the full page or :replay for an earlier task, each emitted once per connected mount that found it, or :inline for the panel on /agents, emitted once per selection that opens one. No agent name, owner, task id, title or command is sent.",
      legacy: false,
      metrics: [sum: :count],
      persist: false,
      tags: [:view]
    },
    %{
      name: [:kanban, :agents_live, :action_taken],
      kind: :event,
      domain: :agents_live,
      measurements: [:count],
      metadata: [:action, :result],
      description:
        "A viewer took an action from the live agent panel, or marked a goal as finished on its tile on /agents. count is 1; action is :release, :comment, :follow, :unfollow or :finish_goal, and result is :ok or :refused. No agent name, owner, task id or title is sent.",
      legacy: false,
      metrics: [sum: :count],
      persist: false,
      tags: [:action, :result]
    }
  ]

  @doc "The agent activity entries, in declaration order."
  def events, do: @events
end
