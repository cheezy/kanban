defmodule KanbanWeb.ActivityLog do
  @moduledoc """
  The events of one claim of one task (Live Agent View design, section 7.5),
  from the `log` of a `Kanban.Agents.LivePanel` card.

  Every step and hook event is one row, oldest first as the card gives them,
  so the newest is at the bottom. Each row has its local time, an icon, what
  happened in words and, when known, how long it took. Heartbeats are not
  stored as events, so there are none here. Rows are keyed by the event, so an
  event added to an open log sends only its own row.

  A reason and a failing command are text an agent sent. Both are rendered
  through HEEx escaping only, never `raw/1`, Markdown or links, and no hook
  output is shown. The component runs no query.
  """
  use KanbanWeb, :html

  import KanbanWeb.HooksList, only: [failing_command: 1]
  import KanbanWeb.StepTracker, only: [state_icon: 1]

  alias KanbanWeb.AgentHookOutcome
  alias KanbanWeb.StepTracker

  @doc """
  Renders the log, or one line when there are no events.

  ## Attrs

    * `events` - the card's `log`, oldest first.
  """
  attr :events, :list, required: true

  def activity_log(assigns) do
    ~H"""
    <p :if={@events == []} data-activity-log-empty style={StepTracker.empty_style()}>
      {gettext("No activity yet.")}
    </p>
    <ol
      :if={@events != []}
      data-activity-log
      aria-label={gettext("Activity log")}
      style="list-style: none; margin: 0; padding: 0; min-width: 0;"
    >
      <.row :for={event <- @events} :key={event.id} event={event} state={event_state(event)} />
    </ol>
    """
  end

  attr :event, :map, required: true
  attr :state, :atom, required: true

  defp row(assigns) do
    ~H"""
    <li
      data-activity-event={@event.step}
      data-state={@state}
      style={[
        "display: flex; flex-wrap: wrap; align-items: center; gap: 2px 8px;",
        "min-width: 0; padding: 4px 0; font-size: 12px; overflow-wrap: anywhere;"
      ]}
    >
      <span data-event-time style={StepTracker.time_style()}>
        <.local_time value={@event.occurred_at} style={:short_datetime} />
      </span>
      <span style="display: flex; flex: 1 1 170px; align-items: center; gap: 8px; min-width: 0;">
        <.state_icon state={@state} />
        <span data-event-text style="color: var(--ink); min-width: 0;">
          {event_text(@state, event_name(@event))}
        </span>
        <span
          :if={StepTracker.duration(@event.duration_ms)}
          data-event-duration
          style={["white-space: nowrap;", StepTracker.time_style()]}
        >
          {StepTracker.duration(@event.duration_ms)}
        </span>
      </span>
      <span
        :if={StepTracker.reason_text(@event)}
        data-event-reason
        style="flex: 1 0 100%; color: var(--ink-2); min-width: 0; max-width: 100%;"
      >{StepTracker.reason_text(@event)}</span>
      <.failing_command command={@event.failed_command} />
    </li>
    """
  end

  @doc """
  What an event reports: `:running` for a start, `:done` for a step that
  finished and `:passed` for a hook that did, `:timed_out`, `:failed` or
  `:skipped`.
  """
  @spec event_state(map()) :: :running | :done | :passed | :timed_out | :failed | :skipped
  def event_state(%{state: "started"}), do: :running

  def event_state(%{state: "finished", step: step}),
    do: if(StepTracker.hook_step?(step), do: :passed, else: :done)

  def event_state(%{state: "failed", reason_code: "timed_out"}), do: :timed_out
  def event_state(%{state: "failed"}), do: :failed
  def event_state(%{state: "skipped"}), do: :skipped

  @doc "What an event is about: a hook with its attempt, a step by its translated name."
  @spec event_name(map()) :: String.t()
  def event_name(%{step: step, attempt: attempt}) do
    if StepTracker.hook_step?(step),
      do: AgentHookOutcome.hook_ref(%{hook: step, attempt: attempt}),
      else: StepTracker.step_label(step)
  end

  defp event_text(:running, name), do: gettext("%{step} started", step: name)
  defp event_text(:done, name), do: gettext("%{step} finished", step: name)
  defp event_text(:passed, name), do: gettext("%{hook} passed", hook: name)
  defp event_text(:timed_out, name), do: gettext("%{hook} timed out", hook: name)
  defp event_text(:failed, name), do: gettext("%{hook} failed", hook: name)
  defp event_text(:skipped, name), do: gettext("%{hook} skipped", hook: name)
end
