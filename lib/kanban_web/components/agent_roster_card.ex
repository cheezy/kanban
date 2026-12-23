defmodule KanbanWeb.AgentRosterCard do
  @moduledoc """
  Purely presentational card for the left-roster column on the Agents view.

  Renders one agent row: a 28px avatar, the agent's name, an animated
  status dot, an optional current-task pill (only while the agent is
  `:working`), a step chip for each task the agent holds (W3271,
  `KanbanWeb.AgentStepChip`: the pill's task carries its chip inside the pill,
  every other held task gets one of its own), each held task's last hook
  outcome under its chip and a Failed marker in the header for an agent whose
  latest hook failed (W3279, `KanbanWeb.AgentHookOutcome`), one "Between tasks" card for each of the agent's live sessions
  between tasks (its `between_tasks`, W3259), capability pills, and a
  four-cell stats grid (Today / 7d / Success / Claims).

  Directly under the header, a wrapping row of signal lights
  (`KanbanWeb.SignalLight`) shows one light for each held task whose
  `current_tasks` entry carries a `signal`, with the age of its
  `last_signal_at`; each light names its task only when the agent holds more
  than one. A card with no signal shows no row. The header's Failed marker
  hides when the agent's own `signal` is `:failed`, since the light already
  says Failed; a hook that failed on a claim with no heartbeat still shows it.
  A "Stuck" marker beside the status dot shows for an agent that is stuck with
  no signal (`Kanban.Agents.Agent.legacy_stuck?/1`, an older plugin): its step
  chip already says "No live reporting", and a stuck agent with a signal reads
  as Silent through its light instead.

  All design tokens come from the `.stride-screen` cascade in
  `assets/css/app.css`. The status-dot pulse animation
  (`@keyframes sp-pulse`) is defined in that file. Every visible string is
  wrapped in `gettext/1` so the component participates in the project's
  translation pipeline.
  """
  use KanbanWeb, :html

  alias Kanban.Agents.Agent
  alias KanbanWeb.AgentHookOutcome
  alias KanbanWeb.AgentStepChip
  alias KanbanWeb.Avatar
  alias KanbanWeb.AvatarPalette
  alias KanbanWeb.SignalLight

  @doc """
  Renders one roster card.

  ## Attrs

    * `id` — the card's DOM id, which a stream item needs; `nil` by default.
    * `agent` — a `%Kanban.Agents.Agent{}` struct (or equivalent map)
      with `:name`, `:owner_key`, `:owner`, `:status`, `:current_task`,
      `:capabilities`, `:today`, `:last_7d`, `:success_rate`, and
      `:claim_count`. Optional `:current_tasks` entries with a `:signal` and
      `:last_signal_at` render signal lights; an optional `:signal`, `:stuck`
      and `:failed` decide the header's Failed and Stuck markers. The `:owner` (a `%{name, email}`-shaped map or `nil`)
      renders as a secondary line under the agent name when present. An
      optional `:via` list of subagent names (W3171) renders as a "via …"
      line under the name when non-empty.
    * `on_select` — optional LiveView event name fired when the card is
      activated. The click carries both `phx-value-agent` (the agent's
      name) and `phx-value-owner` (the non-sensitive `owner_key`), which
      together form the agent's identity (W1244) — same-named agents under
      different humans are independently selectable. When set, the card
      becomes a keyboard-operable button (role, `aria-pressed`, `tabindex`,
      focus-visible outline); when `nil` the card is purely presentational.
    * `selected?` — whether this card is the currently-selected agent;
      drives the highlighted border/background and `aria-pressed`.
    * `annotation` — optional `%{target: %{id, name}, goal: %{id, title}}` map
      (a `Kanban.Targets.goal_target/0`) naming the delivery target and goal
      of the agent's current task. When present it renders a small
      target · goal line in a neutral colour, with no target status; `nil`
      (the default) renders no annotation.
    * `now` — the time a step chip's elapsed time is measured to; `nil` (the
      default) means the time of the render. Tests pass a fixed time.
  """
  attr :id, :string, default: nil
  attr :agent, :map, required: true
  attr :on_select, :string, default: nil
  attr :selected?, :boolean, default: false
  attr :annotation, :map, default: nil
  attr :now, :any, default: nil

  def card(assigns) do
    ~H"""
    <%!-- A <div>, not an <article>: the selectable card takes role="button",
          which an <article> is not allowed to carry. --%>
    <div
      id={@id}
      data-agent-roster-card
      data-agent-name={@agent.name}
      data-agent-key={@agent.owner_key}
      data-agent-selected={to_string(@selected?)}
      role={@on_select && "button"}
      aria-pressed={@on_select && if(@selected?, do: "true", else: "false")}
      tabindex={@on_select && "0"}
      phx-click={@on_select}
      phx-value-agent={@agent.name}
      phx-value-owner={@agent.owner_key}
      class={
        "stride-screen" <>
          if(@on_select,
            do: " focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2",
            else: ""
          )
      }
      style={[
        "display: flex; flex-direction: column; gap: 10px;",
        "padding: 14px;",
        "border: 1px solid #{if @selected?, do: "var(--stride-violet)", else: "var(--line)"};",
        "border-radius: 10px;",
        "background: #{if @selected?, do: "var(--stride-violet-soft)", else: "var(--surface)"};",
        if(@on_select, do: "cursor: pointer;", else: "")
      ]}
    >
      <header style="display: flex; align-items: center; gap: 10px;">
        <Avatar.avatar
          kind={:agent}
          name={@agent.name}
          palette={AvatarPalette.for_agent(@agent.name)}
          size={28}
        />
        <div style="flex: 1; min-width: 0;">
          <div style={[
            "font-size: 13px; font-weight: 600;",
            "color: var(--ink);",
            "white-space: nowrap; overflow: hidden; text-overflow: ellipsis;"
          ]}>
            {@agent.name}
          </div>
          <div
            :if={via_label(@agent)}
            data-agent-via
            style={[
              "font-size: 11px; font-weight: 500;",
              "color: var(--ink-3);",
              "white-space: nowrap; overflow: hidden; text-overflow: ellipsis;"
            ]}
          >
            {via_label(@agent)}
          </div>
          <div
            :if={owner_label(@agent.owner)}
            data-agent-owner
            style={[
              "font-size: 11px; font-weight: 500;",
              "color: var(--ink-3);",
              "white-space: nowrap; overflow: hidden; text-overflow: ellipsis;"
            ]}
          >
            <span class="sr-only">{gettext("Operator")}</span>
            {owner_label(@agent.owner)}
          </div>
        </div>
        <AgentHookOutcome.failed_marker :if={Agent.failed_marker?(@agent)} />
        <.stuck_marker :if={Agent.legacy_stuck?(@agent)} />
        <.status_dot status={@agent.status} />
      </header>

      <div
        :if={signal_entries(@agent) != []}
        data-agent-signals
        style="display: flex; flex-wrap: wrap; align-items: center; gap: 6px; min-width: 0;"
      >
        <SignalLight.signal_light
          :for={entry <- signal_entries(@agent)}
          state={entry.signal}
          at={Map.get(entry, :last_signal_at)}
          now={@now}
          identifier={if length(held_tasks(@agent)) > 1, do: entry.identifier}
        />
      </div>

      <.target_annotation :if={@annotation} annotation={@annotation} />

      <.current_task_pill
        :if={pill_task(@agent)}
        task={@agent.current_task}
        entry={pill_entry(@agent)}
        now={@now}
      />
      <AgentHookOutcome.line :if={pill_outcome_entry(@agent)} entry={pill_outcome_entry(@agent)} />

      <div
        :for={entry <- other_entries(@agent)}
        :if={AgentStepChip.chip_state(entry) != :none or AgentHookOutcome.outcome(entry)}
        data-agent-held-task
        style="display: flex; flex-direction: column; align-items: flex-start; gap: 4px; min-width: 0;"
      >
        <AgentStepChip.chip entry={entry} now={@now} />
        <AgentHookOutcome.line entry={entry} />
      </div>

      <.between_tasks_card :for={entry <- Map.get(@agent, :between_tasks, [])} entry={entry} />

      <.capability_pills :if={@agent.capabilities != []} capabilities={@agent.capabilities} />

      <.stats_grid agent={@agent} />
    </div>
    """
  end

  attr :annotation, :map, required: true

  # The delivery target + goal of the agent's current task, in a neutral colour:
  # the target's status needs the delivery rollup, which the name does not
  # (W3181). Names are data; the aria-label is the only translated string.
  defp target_annotation(assigns) do
    ~H"""
    <div
      data-agent-target-annotation
      role="group"
      aria-label={gettext("Advancing delivery target and goal")}
      style={[
        "display: flex; align-items: center; gap: 5px; min-width: 0;",
        "padding: 3px 8px; border-radius: 6px;",
        "background: var(--surface-2);",
        "border-left: 2px solid var(--line);"
      ]}
    >
      <span style={[
        "font-size: 10.5px; font-weight: 600; color: var(--ink-2);",
        "white-space: nowrap; overflow: hidden; text-overflow: ellipsis; max-width: 45%;"
      ]}>
        {@annotation.target.name}
      </span>
      <span aria-hidden="true" style="font-size: 10px; color: var(--ink-4);">·</span>
      <span style={[
        "font-size: 10.5px; color: var(--ink-3);",
        "white-space: nowrap; overflow: hidden; text-overflow: ellipsis;"
      ]}>
        {@annotation.goal.title}
      </span>
    </div>
    """
  end

  # The agent is stuck with no light (an older plugin): the word is the signal,
  # in the blocked tokens, so colour is never the only one.
  defp stuck_marker(assigns) do
    ~H"""
    <span
      data-agent-stuck
      role="img"
      aria-label={gettext("Stuck")}
      title={gettext("Stuck")}
      style={[
        "display: inline-flex; align-items: center; flex-shrink: 0;",
        "padding: 2px 7px; border-radius: 999px;",
        "font-size: 11px; font-weight: 600;",
        "color: var(--st-blocked); background: var(--st-blocked-soft);"
      ]}
    >
      <span aria-hidden="true">{gettext("Stuck")}</span>
    </span>
    """
  end

  attr :status, :atom, required: true

  defp status_dot(assigns) do
    assigns = assign(assigns, :color, status_dot_color(assigns.status))

    ~H"""
    <span
      data-agent-status-dot
      data-agent-status={@status}
      title={status_label(@status)}
      role="img"
      aria-label={status_label(@status)}
      style={[
        "width: 8px; height: 8px; border-radius: 50%;",
        "background: #{@color};",
        "animation: sp-pulse 1.2s ease-in-out infinite;",
        "flex-shrink: 0;"
      ]}
    />
    """
  end

  attr :task, :map, required: true
  attr :entry, :map, default: nil
  attr :now, :any, default: nil

  # The task the agent is working on, with its step chip (W3271) after the
  # title when the roster carries the task's step: the pill already shows the
  # identifier, so the nested chip shows the step and time alone.
  defp current_task_pill(assigns) do
    ~H"""
    <div
      data-agent-current-task
      style={[
        "display: inline-flex; align-items: center; flex-wrap: wrap; gap: 6px;",
        "padding: 4px 8px;",
        "background: var(--st-doing-soft);",
        "color: var(--st-doing);",
        "border-radius: 999px;",
        "font-size: 11px; font-weight: 500;",
        "max-width: 100%;"
      ]}
    >
      <span style="font-weight: 600; letter-spacing: 0.02em;">{@task.identifier}</span>
      <%!-- D214: the title is separated from the identifier by weight alone, never
      opacity. An opacity here composited --st-doing to 4.82:1 while the contrast
      gate reported the underlying pair as 6.70:1 — the gate reads only app.css,
      so it cannot see a usage-site alpha and was reporting green on a ratio the
      markup degraded. --%>
      <span style="white-space: nowrap; overflow: hidden; text-overflow: ellipsis;">
        {@task.title}
      </span>
      <AgentStepChip.chip :if={@entry} entry={@entry} now={@now} nested?={true} />
    </div>
    """
  end

  attr :entry, :map, required: true

  # One live session between tasks (W3259): a card of its own on its agent's
  # row, labelled in text so colour is never the only signal. It names what the
  # session is running when the plugin reported it, and its last signal through
  # <.local_time>. The parts are separated by weight alone, never opacity (D214).
  defp between_tasks_card(assigns) do
    ~H"""
    <div
      data-agent-between-tasks
      data-activity={@entry.activity || "none"}
      role="group"
      aria-label={gettext("Between tasks")}
      style={[
        "display: flex; align-items: center; flex-wrap: wrap; gap: 4px 8px;",
        "padding: 6px 8px;",
        "background: var(--st-doing-soft);",
        "color: var(--st-doing);",
        "border-radius: 8px;",
        "font-size: 11px; font-weight: 500;",
        "max-width: 100%;"
      ]}
    >
      <span style="font-weight: 600;">{gettext("Between tasks")}</span>
      <span :if={activity_label(@entry.activity)} data-agent-between-tasks-activity>
        {activity_label(@entry.activity)}
      </span>
      <span data-agent-between-tasks-signal>
        {gettext("Last signal")}
        <.local_time value={@entry.last_signal_at} style={:time} />
      </span>
    </div>
    """
  end

  attr :capabilities, :list, required: true

  defp capability_pills(assigns) do
    ~H"""
    <ul
      data-agent-capabilities
      style="display: flex; flex-wrap: wrap; gap: 4px; list-style: none; padding: 0; margin: 0;"
    >
      <li
        :for={cap <- @capabilities}
        style={[
          "padding: 2px 7px;",
          "background: var(--stride-violet-soft);",
          "color: var(--stride-violet);",
          "border-radius: 999px;",
          "font-size: 11px; font-weight: 500;"
        ]}
      >
        {cap}
      </li>
    </ul>
    """
  end

  attr :agent, :map, required: true

  defp stats_grid(assigns) do
    ~H"""
    <dl
      data-agent-stats-grid
      class="grid grid-cols-2 gap-x-3 gap-y-2 m-0 p-0"
    >
      <.stat label={gettext("Today")} value={@agent.today} />
      <.stat label={gettext("7d")} value={@agent.last_7d} />
      <.stat label={gettext("Success")} value={format_percent(@agent.success_rate)} />
      <.stat label={gettext("Claims")} value={@agent.claim_count} />
    </dl>
    """
  end

  attr :label, :string, required: true
  attr :value, :any, required: true

  defp stat(assigns) do
    ~H"""
    <div style="display: flex; flex-direction: column; gap: 2px; min-width: 0;">
      <dt style={[
        "font-size: 10px; text-transform: uppercase; letter-spacing: 0.04em;",
        "color: var(--ink-3);",
        "overflow-wrap: anywhere;"
      ]}>
        {@label}
      </dt>
      <dd style={[
        "margin: 0;",
        "font-size: 13px; font-weight: 600;",
        "color: var(--ink);",
        "font-variant-numeric: tabular-nums;",
        "overflow-wrap: anywhere;"
      ]}>
        {@value}
      </dd>
    </div>
    """
  end

  defp status_dot_color(:working), do: "var(--st-doing)"
  defp status_dot_color(:waiting), do: "var(--ink-3)"
  defp status_dot_color(:idle), do: "var(--ink-4)"

  defp status_label(:working), do: gettext("Working")
  defp status_label(:waiting), do: gettext("Waiting for review")
  defp status_label(:idle), do: gettext("Idle")

  @doc """
  What a session between tasks is running, translated, or nil when the plugin
  did not report it. The wall's card (`KanbanWeb.WallTile`) names it the same way.
  """
  @spec activity_label(String.t() | nil) :: String.t() | nil
  def activity_label("after_review"), do: gettext("After review")
  def activity_label("after_goal"), do: gettext("After goal")
  def activity_label(_activity), do: nil

  defp format_percent(rate) when is_float(rate) or is_integer(rate) do
    "#{round(rate * 100)}%"
  end

  defp format_percent(_), do: "0%"

  # The current task the pill shows, only while the agent is working.
  defp pill_task(%{status: :working, current_task: task}) when not is_nil(task), do: task
  defp pill_task(_agent), do: nil

  # The `current_tasks` entry of the pill's task, whose chip the pill carries.
  defp pill_entry(agent) do
    case pill_task(agent) do
      nil -> nil
      task -> agent |> held_tasks() |> Enum.find(&(&1.identifier == task.identifier))
    end
  end

  # The pill's entry when it carries a hook outcome, whose line sits under the
  # pill (W3279): the pill itself does not wrap, and a failing command must.
  defp pill_outcome_entry(agent) do
    entry = pill_entry(agent)
    if entry && AgentHookOutcome.outcome(entry), do: entry
  end

  # Every other held task, each with a chip of its own (an agent holding a
  # Doing and a Review task shows two).
  defp other_entries(agent) do
    pill = pill_entry(agent)
    agent |> held_tasks() |> Enum.reject(&(&1 == pill))
  end

  # The held tasks whose entry carries a light, in the held order.
  defp signal_entries(agent), do: agent |> held_tasks() |> Enum.filter(&Map.get(&1, :signal))

  # Read with Map.get because the card also takes plain maps.
  defp held_tasks(agent), do: Map.get(agent, :current_tasks) || []

  @doc """
  The label of the human owner behind an agent, which the card and the wall's
  idle strip (`KanbanWeb.AgentsLive.Components.IdleStrip`) show: the owner's
  name, else their email, else nil, so the agent's name stands alone.
  """
  @spec owner_label(map() | nil) :: String.t() | nil
  def owner_label(%{name: name}) when is_binary(name) and name != "", do: name
  def owner_label(%{email: email}) when is_binary(email) and email != "", do: email
  def owner_label(_owner), do: nil

  # The subagents whose work the card counts (W3171), as "via a, b", or nil
  # when there are none. Read with Map.get because the card also takes plain
  # maps that carry no `via`.
  defp via_label(agent) do
    case Map.get(agent, :via, []) do
      [] -> nil
      names -> gettext("via %{name}", name: Enum.join(names, ", "))
    end
  end
end
