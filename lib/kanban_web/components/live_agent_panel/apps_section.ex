defmodule KanbanWeb.LiveAgentPanel.AppsSection do
  @moduledoc """
  The body of the live agent panel's "As the apps see it" section.

  Renders the result `KanbanWeb.AgentsLive.AppsView.load/3` assigns to
  `@apps_view` — the agent's entry exactly as `GET /api/me/agents` gives it
  to the iPhone and Android apps, plus the decisions summary's
  `agents_working` — as labelled plain text, never as raw JSON. Every time
  shows in the viewer's zone through `<.local_time>`, with its UTC value
  beside it. A line above the list says which app version the entry is for. The
  labels are in the page's language. The current task's text comes from the API
  and is shown as it is, in the device's language. Of the entry, `between_tasks`,
  `signal`, `live_reporting` and the live fields of each current task (its `via`, step,
  signal, failed hook and wait) are left out, as the panel shows the live state itself,
  and so is `idle_until`, which only tells an app when to fold the agent.
  `KanbanWeb.LiveAgentPanel`
  owns the section's heading and collapse; this module owns only what the
  expanded section shows.
  """
  use KanbanWeb, :html

  alias KanbanWeb.LocalTime

  @doc """
  Renders the section body for one `apps_view` result:

    * `nil` — not loaded (no agent selected, or the section is collapsed):
      renders nothing.
    * `:plan_locked` — the plan has no app access: a one-line message.
    * `:no_entry` — the apps do not list this agent: a one-line message.
    * `{:ok, %{entry: entry, agents_working: count, app: app}}` — the app version,
      then the entry's fields and the working-agent count as labelled values.
  """
  attr :apps_view, :any, default: nil

  def body(%{apps_view: nil} = assigns), do: ~H""

  def body(%{apps_view: :plan_locked} = assigns) do
    ~H"""
    <p data-apps-view-plan-locked style={message_style()}>
      {gettext("Your plan doesn't include the Stride apps, so they show nothing for this agent.")}
    </p>
    """
  end

  def body(%{apps_view: :no_entry} = assigns) do
    ~H"""
    <p data-apps-view-no-entry style={message_style()}>
      {gettext("The Stride apps don't list this agent.")}
    </p>
    """
  end

  def body(%{apps_view: {:ok, %{entry: entry, agents_working: working, app: app}}} = assigns) do
    assigns = assign(assigns, entry: entry, agents_working: working, app: app)

    ~H"""
    <p
      data-apps-view-version
      style="margin: 0 0 8px; padding: 0 8px; font-size: 12px; color: var(--ink-2); overflow-wrap: anywhere;"
    >
      {version_text(@app)}
    </p>
    <dl
      data-apps-view-entry
      style={[
        "margin: 0; padding: 0 8px;",
        "display: grid; grid-template-columns: max-content minmax(0, 1fr);",
        "gap: 4px 12px; align-items: baseline; font-size: 12px;"
      ]}
    >
      <.field label={gettext("Name")} marker="name">{@entry.name}</.field>
      <.field label={gettext("Owner")} marker="owner">
        {owner_name(@entry.owner)}
      </.field>
      <.field label={gettext("Status")} marker="status">{status_label(@entry.status)}</.field>
      <.field label={gettext("Stuck")} marker="stuck">{yes_no(@entry.stuck)}</.field>
      <.field label={gettext("Dormant")} marker="dormant">{yes_no(@entry.dormant)}</.field>
      <.field label={gettext("Current task")} marker="current_task">
        <.task_ref :if={@entry.current_task} task={@entry.current_task} />
        <span :if={is_nil(@entry.current_task)}>{gettext("None")}</span>
      </.field>
      <.field label={gettext("Current tasks")} marker="current_tasks">
        <ul
          :if={@entry.current_tasks != []}
          style="margin: 0; padding: 0; list-style: none; display: flex; flex-direction: column; gap: 2px;"
        >
          <li :for={task <- @entry.current_tasks} data-apps-view-task>
            <.task_ref task={task} />
            <span style="color: var(--ink-3);">· {column_label(task.column)} ·</span>
            <.app_time at={task.claimed_at} />
          </li>
        </ul>
        <span :if={@entry.current_tasks == []}>{gettext("None")}</span>
      </.field>
      <.field label={gettext("Via")} marker="via">{via_text(@entry.via)}</.field>
      <.field label={gettext("Today")} marker="today">{@entry.today}</.field>
      <.field label={gettext("Last 7 days")} marker="last_7d">{@entry.last_7d}</.field>
      <.field label={gettext("Last active")} marker="last_active">
        <.app_time at={@entry.last_active_at} />
      </.field>
      <.field label={gettext("Agents working")} marker="agents_working">
        {@agents_working}
      </.field>
    </dl>
    """
  end

  # One labelled value: a muted label and a value that wraps rather than
  # overflowing the panel, so a very long name or title stays readable.
  attr :label, :string, required: true
  attr :marker, :string, required: true
  slot :inner_block, required: true

  defp field(assigns) do
    ~H"""
    <dt style="font-size: 11px; font-weight: 600; color: var(--ink-3);">{@label}</dt>
    <dd
      data-apps-view-field={@marker}
      style="margin: 0; min-width: 0; color: var(--ink); overflow-wrap: anywhere;"
    >
      {render_slot(@inner_block)}
    </dd>
    """
  end

  attr :task, :map, required: true

  defp task_ref(assigns) do
    ~H"""
    <span style="font-weight: 600; letter-spacing: 0.02em; color: var(--ink);">
      {@task.identifier}
    </span>
    <span style="color: var(--ink-2);">{@task.title}</span>
    """
  end

  # A time in the viewer's zone with its UTC value beside it, or "Never".
  attr :at, :any, default: nil

  defp app_time(%{at: nil} = assigns) do
    ~H"""
    <span>{gettext("Never")}</span>
    """
  end

  defp app_time(assigns) do
    ~H"""
    <.local_time value={@at} style={:short_datetime} />
    <span
      data-apps-view-utc
      style="color: var(--ink-3); font-variant-numeric: tabular-nums;"
    >({LocalTime.utc_iso8601(@at)})</span>
    """
  end

  defp message_style,
    do: "margin: 0; padding: 0 8px; font-size: 12px; font-style: italic; color: var(--ink-3);"

  defp version_text({:device, nil}) do
    gettext(
      "What the Stride app on your most recently used device gets. It has not said which version it is."
    )
  end

  defp version_text({:device, version}) do
    gettext(
      "What version %{version} of the Stride app gets, the one on your most recently used device.",
      version: version
    )
  end

  defp version_text({:released, version}) do
    gettext(
      "What the released Stride app, version %{version}, gets. You are not signed in to it on any device.",
      version: version
    )
  end

  defp owner_name(%{name: name}) when is_binary(name), do: name
  defp owner_name(_owner), do: gettext("None")

  defp status_label(:working), do: gettext("Working")
  defp status_label(:waiting), do: gettext("Waiting for review")
  defp status_label(:idle), do: gettext("Idle")

  defp column_label(:doing), do: gettext("Doing")
  defp column_label(:review), do: gettext("Review")

  defp yes_no(true), do: gettext("Yes")
  defp yes_no(_value), do: gettext("No")

  defp via_text([]), do: gettext("None")
  defp via_text(via), do: Enum.join(via, ", ")
end
