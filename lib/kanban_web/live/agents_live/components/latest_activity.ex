defmodule KanbanWeb.AgentsLive.Components.LatestActivity do
  @moduledoc """
  The Latest activity panel of the wall at `/agents?view=wall` (Live Agent View
  design, section 8): what the viewer's agents did last, newest first, from
  `Kanban.Agents.latest_activity/3`, which orders and caps the list.

  An entry has its local time, the agent, and one sentence that names the task.
  A step or hook event is worded as `KanbanWeb.ActivityLog` words it, with the
  task added, and shows how long it took when that is known. A claim, a move to
  Review and a completion have a sentence of their own. A failed or timed-out
  hook shows its failing command on a line below.

  The agent's name and the failing command are text an agent sent. Both are
  rendered through HEEx escaping only, never `raw/1`, Markdown or links, and no
  hook output is shown. The panel is not a live region: it would announce every
  step of every agent. Entries are keyed, so a new one sends only its own row.
  Pure, no DB access.
  """
  use KanbanWeb, :html

  import KanbanWeb.HooksList, only: [failing_command: 1]

  alias KanbanWeb.ActivityLog
  alias KanbanWeb.StepTracker

  attr :entries, :list, required: true, doc: "`Kanban.Agents.latest_activity/3`"

  def latest_activity(assigns) do
    ~H"""
    <section
      data-wall-latest-activity
      aria-labelledby="wall-latest-activity-title"
      style={[
        "background: var(--surface); border: 1px solid var(--line);",
        "border-radius: 10px; padding: 14px 16px;"
      ]}
    >
      <h2
        id="wall-latest-activity-title"
        style="margin: 0 0 6px; font-size: 13px; font-weight: 600; color: var(--ink);"
      >
        {gettext("Latest activity")}
      </h2>
      <p :if={@entries == []} data-latest-activity-empty style={StepTracker.empty_style()}>
        {gettext("No activity yet.")}
      </p>
      <ol :if={@entries != []} style="list-style: none; margin: 0; padding: 0; min-width: 0;">
        <.entry :for={entry <- @entries} :key={entry.id} entry={entry} state={state(entry)} />
      </ol>
    </section>
    """
  end

  attr :entry, :map, required: true
  attr :state, :atom, required: true

  defp entry(assigns) do
    ~H"""
    <li
      data-latest-entry={@state}
      style={[
        "display: flex; flex-wrap: wrap; align-items: baseline; gap: 2px 8px;",
        "min-width: 0; padding: 5px 0; font-size: 12px; overflow-wrap: anywhere;"
      ]}
    >
      <span data-entry-time style={StepTracker.time_style()}>
        <.local_time value={@entry.at} style={:short_datetime} />
      </span>
      <span data-entry-agent style="min-width: 0; font-weight: 500; color: var(--ink);">
        {@entry.name}
      </span>
      <span style="display: flex; flex: 1 0 100%; flex-wrap: wrap; align-items: baseline; gap: 2px 8px; min-width: 0; max-width: 100%;">
        <span data-entry-text style="min-width: 0; color: var(--ink-2);">
          {text(@state, @entry)}
        </span>
        <span
          :if={StepTracker.duration(@entry.duration_ms)}
          data-entry-duration
          style={["white-space: nowrap;", StepTracker.time_style()]}
        >
          {StepTracker.duration(@entry.duration_ms)}
        </span>
      </span>
      <.failing_command :if={@state in [:failed, :timed_out]} command={@entry.failed_command} />
    </li>
    """
  end

  defp state(%{kind: :event} = entry), do: ActivityLog.event_state(entry)
  defp state(%{kind: moment}), do: moment

  # The verbs of an event are the activity log's (`KanbanWeb.ActivityLog`), in
  # every locale.
  defp text(:claim, %{identifier: task}), do: gettext("Claimed %{identifier}", identifier: task)

  defp text(:review, %{identifier: task}),
    do: gettext("Moved %{identifier} to Review", identifier: task)

  defp text(:complete, %{identifier: task}),
    do: gettext("Completed %{identifier}", identifier: task)

  defp text(state, %{identifier: task} = entry),
    do: event_text(state, ActivityLog.event_name(entry), task)

  defp event_text(:running, name, task),
    do: gettext("%{step} started on %{identifier}", step: name, identifier: task)

  defp event_text(:done, name, task),
    do: gettext("%{step} finished on %{identifier}", step: name, identifier: task)

  defp event_text(:passed, name, task),
    do: gettext("%{hook} passed on %{identifier}", hook: name, identifier: task)

  defp event_text(:timed_out, name, task),
    do: gettext("%{hook} timed out on %{identifier}", hook: name, identifier: task)

  defp event_text(:failed, name, task),
    do: gettext("%{hook} failed on %{identifier}", hook: name, identifier: task)
end
