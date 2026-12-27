defmodule KanbanWeb.AgentsLive.Components.WallStats do
  @moduledoc """
  The two stat cards of the wall at `/agents` (Live Agent View design,
  section 8), between the title row and the status pills.

  The fleet card counts first what Needs you, the number of tiles in that group for
  all statuses (`Kanban.Agents.needs_you_count/2`), then Working, Waiting, Idle,
  Silent and Failed hook, and Stuck when it is above 0.
  The first four of those have a caption that says what the number means. The
  caption of Working says how many of them are between
  tasks and is left out at 0; the one of Silent takes its minutes from
  `Kanban.Agents.signal_thresholds/0`. The Today card counts the tasks created,
  claimed, completed and approved in the viewer's own day.

  The other numbers come from
  `KanbanWeb.AgentsLive.DataLoader.count_assigns/3`. Every count has its label,
  so none is told by colour alone. The cards sit side by side and stack when there
  is no room for both, and the Today card has two columns on a phone. Pure, no DB
  access.
  """
  use KanbanWeb, :html

  alias Kanban.Agents
  alias KanbanWeb.SignalLight

  attr :fleet_health, :map, required: true, doc: "`Kanban.Agents.fleet_health_from/1`"
  attr :needs_you_count, :integer, required: true, doc: "the tiles under Needs you"
  attr :between_tasks_count, :integer, required: true, doc: "how many Working are between tasks"
  attr :stats, :map, required: true, doc: "`Kanban.Agents.header_stats_from/2`"

  def wall_stats(assigns) do
    ~H"""
    <div data-wall-stats style="display: flex; flex-wrap: wrap; gap: 12px;">
      <section
        data-wall-fleet
        aria-labelledby="wall-fleet-label"
        style={["flex: 2 1 520px;", card_style()]}
      >
        <h2 id="wall-fleet-label" class="sr-only">{gettext("Fleet")}</h2>
        <%!-- Aligned at the top, so a count with no caption keeps its number in line. --%>
        <dl style={[
          "display: flex; flex-wrap: wrap; align-items: flex-start; gap: 12px 28px;",
          "margin: 0;"
        ]}>
          <.stat
            marker="needs_you"
            label={gettext("Needs you")}
            value={@needs_you_count}
            tone={if @needs_you_count > 0, do: "var(--st-blocked)"}
          />
          <.stat
            marker="working"
            label={gettext("Working")}
            value={@fleet_health.working}
            caption={between_tasks_caption(@between_tasks_count)}
          />
          <.stat
            marker="waiting"
            label={gettext("Waiting")}
            value={@fleet_health.waiting}
            caption={gettext("on review")}
          />
          <.stat
            marker="idle"
            label={gettext("Idle")}
            value={@fleet_health.idle}
            caption={gettext("no task")}
          />
          <.stat
            marker="silent"
            label={SignalLight.state_label(:silent)}
            value={@fleet_health.silent}
            caption={
              gettext("over %{minutes} min", minutes: Agents.signal_thresholds().silent_minutes)
            }
            tone="var(--ink-2)"
          />
          <.stat
            marker="failed_hook"
            label={gettext("Failed hook")}
            value={@fleet_health.failed_hook}
            tone="var(--st-blocked)"
          />
          <.stat
            :if={@fleet_health.stuck > 0}
            marker="stuck"
            label={gettext("Stuck")}
            value={@fleet_health.stuck}
            tone="var(--st-blocked)"
          />
        </dl>
      </section>

      <section
        data-wall-today
        aria-labelledby="wall-today-label"
        style={["flex: 1 1 360px;", card_style()]}
      >
        <%!-- Before the numbers, so a jump to the heading does not land past them. The
              caption below says the same to the eye. --%>
        <h2 id="wall-today-label" class="sr-only">{gettext("Today")}</h2>
        <%!-- From the `sm` breakpoint a column is never narrower than its label,
              so a long one makes the card wrap below the fleet card instead. --%>
        <dl
          class="grid grid-cols-2 sm:grid-cols-[repeat(4,minmax(max-content,1fr))]"
          style="gap: 10px; margin: 0;"
        >
          <.stat
            marker="created_today"
            label={pgettext("wall today", "Created")}
            value={@stats.created_today}
            size="22px"
          />
          <.stat
            marker="claimed_today"
            label={pgettext("wall today", "Claimed")}
            value={@stats.claimed_today}
            size="22px"
          />
          <.stat
            marker="completed_today"
            label={pgettext("wall today", "Completed")}
            value={@stats.completed_today}
            size="22px"
          />
          <.stat
            marker="approved_today"
            label={pgettext("wall today", "Approved")}
            value={@stats.approved_today}
            size="22px"
          />
        </dl>
        <p aria-hidden="true" style="margin: 10px 0 0; font-size: 11.5px; color: var(--ink-3);">
          {gettext("Today")}
        </p>
      </section>
    </div>
    """
  end

  attr :marker, :string, required: true
  attr :label, :string, required: true
  attr :value, :integer, required: true
  attr :caption, :string, default: nil
  attr :size, :string, default: "26px"
  attr :tone, :string, default: nil, doc: "the colour of the label and the number"

  defp stat(assigns) do
    ~H"""
    <div data-wall-stat={@marker}>
      <dt style={[
        "margin: 0; font-family: var(--font-mono); font-size: 10.5px;",
        "text-transform: uppercase; letter-spacing: 0.04em;",
        "color: #{@tone || "var(--ink-3)"};"
      ]}>
        {@label}
      </dt>
      <dd
        data-wall-stat-value
        style={[
          "margin: 0; font-size: #{@size}; font-weight: 600; line-height: 1.45;",
          "letter-spacing: -0.02em; font-variant-numeric: tabular-nums;",
          "color: #{@tone || "var(--ink)"};"
        ]}
      >
        {@value}
      </dd>
      <dd
        :if={@caption}
        data-wall-stat-caption
        style="margin: 0; font-size: 11.5px; color: var(--ink-3);"
      >
        {@caption}
      </dd>
    </div>
    """
  end

  defp between_tasks_caption(0), do: nil
  defp between_tasks_caption(count), do: gettext("of which %{count} between tasks", count: count)

  defp card_style do
    [
      "background: var(--surface); border: 1px solid var(--line);",
      "border-radius: 10px; padding: 14px 16px;"
    ]
  end
end
