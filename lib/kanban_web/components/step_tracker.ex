defmodule KanbanWeb.StepTracker do
  @moduledoc """
  The workflow steps of one claim (Live Agent View design, sections 7.3 and
  16.1), from the `steps` of a `Kanban.Agents.LivePanel` card
  (`Kanban.AgentActivity.Steps.Step`).

  Each step shows its state as an icon and a word, so colour is never the only
  signal, and its duration. A running step shows when it started and the time
  elapsed at render; nothing counts it up in the browser. A skipped or failed
  step shows its reason, which an agent wrote: it is rendered as plain text
  through HEEx escaping only, never `raw/1`, Markdown or links.

  In the full list the running step also stands out: a tinted box with a solid
  border, a larger name and its word as a filled badge. Every step has the same
  box, so the highlight moves none of them.

  `step_label/1`, `duration/1`, `reason_text/1` and `state_icon/1` are shared
  with `KanbanWeb.HooksList` and `KanbanWeb.ActivityLog`, which show the same
  steps. The component runs no query.
  """
  use KanbanWeb, :html

  alias Kanban.AgentActivity.ActivityEvent

  @second 1_000
  @minute 60
  @hour 3_600
  @day 86_400

  @hook_steps ActivityEvent.hook_steps() ++ ActivityEvent.result_steps()

  @doc """
  Renders the tracker, or one line when there are no steps.

  ## Attrs

    * `steps` - the card's `steps`, in workflow order.
    * `needs_review` - the task's `needs_review`; the review gate is left out
      unless it is true.
    * `now` - the time a running step's elapsed time is measured to; `nil`
      means `DateTime.utc_now/0` at render.
    * `variant` - `:full` (the default) lists each step with its timing and
      reason; `:strip` is the compact row of the wall tile (see `strip/1`).
  """
  attr :steps, :list, required: true
  attr :needs_review, :boolean, default: false
  attr :now, :any, default: nil
  attr :variant, :atom, default: :full, values: [:full, :strip]

  def step_tracker(%{variant: :strip} = assigns) do
    ~H"""
    <.strip steps={@steps} />
    """
  end

  def step_tracker(assigns) do
    assigns =
      assign(assigns,
        steps: visible_steps(assigns.steps, assigns.needs_review),
        now: assigns.now || DateTime.utc_now()
      )

    ~H"""
    <p :if={@steps == []} data-step-tracker-empty style={empty_style()}>
      {gettext("No steps recorded yet.")}
    </p>
    <ol
      :if={@steps != []}
      data-step-tracker
      aria-label={gettext("Workflow steps")}
      style={[
        "list-style: none; margin: 0 -9px; padding: 0;",
        "display: flex; flex-wrap: wrap; gap: 2px 6px;"
      ]}
    >
      <li
        :for={step <- @steps}
        data-step={step.name}
        data-status={step.status}
        aria-current={step.status == :current && "step"}
        style={item_style(step.status, reason(step))}
      >
        <span data-step-name style={name_style(step.status)}>{step_label(step.name)}</span>
        <span style="display: inline-flex; align-items: center; gap: 4px; min-height: 20px; max-width: 100%;">
          <.state_icon state={step.status} />
          <span data-step-state style={word_style(step.status)}>{status_label(step.status)}</span>
        </span>
        <.timing step={step} now={@now} />
        <span
          :if={reason(step)}
          data-step-reason
          style="font-size: 11px; color: var(--ink-2); max-width: 100%;"
        >{reason(step)}</span>
      </li>
    </ol>
    """
  end

  # The compact strip of the wall tile: one segment per step of the claim, from
  # `Kanban.Agents.Wall` (`%{name, status}` maps, claim to complete). Every
  # segment has a bar, an icon and text, so no state reads by colour alone. The
  # step that is running or has failed names itself; the others name themselves
  # to a screen reader, and the list's own label spells out all of them, as the
  # tile's tooltip does (`strip_summary/1`).
  attr :steps, :list, required: true

  defp strip(assigns) do
    assigns = assign(assigns, :summary, strip_summary(assigns.steps))

    ~H"""
    <p :if={@steps == []} data-step-tracker-empty style={empty_style()}>
      {gettext("No steps recorded yet.")}
    </p>
    <ol
      :if={@steps != []}
      data-step-tracker
      data-variant="strip"
      aria-label={gettext("Workflow steps: %{steps}", steps: @summary)}
      style="list-style: none; margin: 0; padding: 0; display: flex; gap: 4px; min-width: 0;"
    >
      <li
        :for={step <- @steps}
        data-step={step.name}
        data-status={step.status}
        aria-current={step.status == :current && "step"}
        style="flex: 1 1 0; min-width: 0; display: flex; flex-direction: column; align-items: center; gap: 2px;"
      >
        <span aria-hidden="true" data-step-bar style={bar_style(step.status)}></span>
        <.state_icon state={step.status} />
        <span
          data-step-name
          class={step.status not in [:current, :failed] && "sr-only"}
          style="max-width: 100%; font-size: 11px; font-weight: 600; color: var(--ink); white-space: nowrap; overflow: hidden; text-overflow: ellipsis;"
        >
          {if step.status in [:current, :failed], do: strip_label(step.name), else: strip_text(step)}
        </span>
        <span
          :if={step.status in [:current, :failed]}
          data-step-state
          style={state_style(step.status)}
        >
          {status_label(step.status)}
        </span>
      </li>
    </ol>
    """
  end

  defp strip_text(step),
    do:
      gettext("%{step}: %{state}", step: strip_label(step.name), state: status_label(step.status))

  @doc "Every step of a strip with its state, in one line of text."
  @spec strip_summary([%{name: String.t(), status: atom()}]) :: String.t()
  def strip_summary(steps), do: steps |> Enum.map_join(", ", &strip_text/1)

  # A filled bar for a step that ran, a dashed outline for one that did not.
  defp bar_style(state) do
    base = "display: block; width: 100%; height: 4px; border-radius: 2px; box-sizing: border-box;"

    case state do
      :done -> base <> " background: var(--st-done);"
      :current -> base <> " background: var(--st-doing);"
      :failed -> base <> " background: var(--st-blocked);"
      :skipped -> base <> " border: 1px dashed var(--ink-3);"
      _pending -> base <> " border: 1px solid var(--line);"
    end
  end

  attr :step, :map, required: true
  attr :now, :any, required: true

  defp timing(%{step: %{status: :current}} = assigns) do
    ~H"""
    <.running_time started_at={@step.started_at} now={@now} />
    """
  end

  defp timing(%{step: %{status: status}} = assigns) when status in [:done, :failed] do
    ~H"""
    <span data-step-duration style={time_style()}>{duration(length_ms(@step)) || "—"}</span>
    """
  end

  defp timing(assigns), do: ~H""

  # A review gate closed from the task's own columns has no reported duration,
  # only its two times.
  defp length_ms(%{duration_ms: nil, started_at: %DateTime{} = from, ended_at: %DateTime{} = to}),
    do: DateTime.diff(to, from, :millisecond)

  defp length_ms(step), do: step.duration_ms

  @doc """
  Renders when something running started and the time elapsed at render, or
  nothing when its start is not known.
  """
  attr :started_at, :any, required: true
  attr :now, :any, required: true

  def running_time(assigns) do
    ~H"""
    <span :if={@started_at} data-running-time style={time_style()}>
      {gettext("Started")} <.local_time value={@started_at} style={:time} /> ·
      <span data-elapsed>{elapsed(@started_at, @now)}</span>
    </span>
    """
  end

  @doc """
  Renders the decorative icon of a state, always beside that state's word.
  Takes the statuses of a step, of a hook run and of an event.
  """
  attr :state, :atom, required: true

  def state_icon(assigns) do
    ~H"""
    <span
      data-state-icon={@state}
      aria-hidden="true"
      style={"display: inline-flex; flex-shrink: 0; color: #{icon_color(@state)};"}
    >
      <.icon
        name={icon_name(@state)}
        class={icon_class(@state)}
      />
    </span>
    """
  end

  @doc "The inline style of a state's word."
  @spec state_style(atom()) :: String.t()
  def state_style(state) when state in [:failed, :timed_out],
    do: "font-size: 11px; font-weight: 600; color: var(--st-blocked);"

  def state_style(_state), do: "font-size: 11px; font-weight: 500; color: var(--ink-2);"

  @doc "The inline style of a duration or a time."
  @spec time_style() :: String.t()
  def time_style do
    "font-family: var(--font-mono); font-size: 11px; color: var(--ink-2); " <>
      "font-variant-numeric: tabular-nums;"
  end

  @doc "The inline style of the line shown when there is nothing to list."
  @spec empty_style() :: String.t()
  def empty_style, do: "margin: 0; font-size: 12px; color: var(--ink-2);"

  @doc """
  The translated name of a step. A hook keeps its own name, as on the step chip
  (`KanbanWeb.AgentStepChip`), and so does a name this version does not know.
  """
  @spec step_label(String.t()) :: String.t()
  def step_label("claim"), do: pgettext("workflow step", "Claim")
  def step_label("explorer"), do: pgettext("workflow step", "Explore")
  def step_label("planner"), do: pgettext("workflow step", "Plan")
  def step_label("implementation"), do: pgettext("workflow step", "Implement")
  def step_label("reviewer"), do: pgettext("workflow step", "Review")
  def step_label("complete"), do: pgettext("workflow step", "Complete")
  def step_label("review_gate"), do: pgettext("workflow step", "Review gate")
  def step_label(name), do: name

  @doc """
  The translated name of a segment of the wall's strip, whose names
  (`Kanban.Agents.Wall`) are the steps' short names: `explore` is `explorer`
  here. A hook keeps its own name.
  """
  @spec strip_label(String.t()) :: String.t()
  def strip_label("explore"), do: step_label("explorer")
  def strip_label("plan"), do: step_label("planner")
  def strip_label("implement"), do: step_label("implementation")
  def strip_label("review"), do: step_label("reviewer")
  def strip_label(name), do: step_label(name)

  @doc "Whether a step is one of the hooks, rather than a step of the agent's own."
  @spec hook_step?(String.t()) :: boolean()
  def hook_step?(name), do: name in @hook_steps

  @doc """
  A duration in its two largest units, rounded down: "41s", "3m 12s",
  "10h 5m", "2d 3h", and "<1s" below a second. `nil` when it is not known. An
  agent reports 0 for a hook it could not time (D242), so 0 is not known too.
  """
  @spec duration(integer() | nil) :: String.t() | nil
  def duration(ms) when is_integer(ms) and ms > 0, do: ms |> div(@second) |> seconds_label()
  def duration(_ms), do: nil

  defp seconds_label(0), do: gettext("<1s")
  defp seconds_label(s) when s < @minute, do: gettext("%{count}s", count: s)

  defp seconds_label(s) when s < @hour,
    do: gettext("%{minutes}m %{seconds}s", minutes: div(s, @minute), seconds: rem(s, @minute))

  defp seconds_label(s) when s < @day do
    gettext("%{hours}h %{minutes}m",
      hours: div(s, @hour),
      minutes: s |> rem(@hour) |> div(@minute)
    )
  end

  defp seconds_label(s),
    do: gettext("%{days}d %{hours}h", days: div(s, @day), hours: s |> rem(@day) |> div(@hour))

  @doc """
  The time from `started_at` to `now`, as `duration/1` shows it. A start in
  the future, from a clock that runs ahead, shows as under a second.
  """
  @spec elapsed(DateTime.t(), DateTime.t()) :: String.t()
  def elapsed(started_at, now),
    do: now |> DateTime.diff(started_at, :millisecond) |> max(1) |> duration()

  @doc """
  Why a step or an event ended as it did, as the agent wrote it, or its reason
  code when it gave no text. `timed_out` is a state of its own, not a reason.
  """
  @spec reason_text(map()) :: String.t() | nil
  def reason_text(%{reason: reason, reason_code: code}),
    do: present(reason) || (code != "timed_out" && present(code)) || nil

  defp present(text) when is_binary(text), do: if(String.trim(text) != "", do: text)
  defp present(_none), do: nil

  defp reason(%{status: status} = step) when status in [:skipped, :failed], do: reason_text(step)
  defp reason(_step), do: nil

  defp visible_steps(steps, true), do: steps
  defp visible_steps(steps, false), do: Enum.reject(steps, &(&1.name == "review_gate"))

  @doc "The translated word of a step's status."
  @spec status_label(atom()) :: String.t()
  def status_label(:done), do: gettext("Done")
  def status_label(:current), do: gettext("Running")
  def status_label(:skipped), do: gettext("Skipped")
  def status_label(:failed), do: gettext("Failed")
  def status_label(:pending), do: gettext("Not reached")

  defp icon_name(state) when state in [:done, :passed], do: "hero-check-circle"
  defp icon_name(state) when state in [:current, :running], do: "hero-play-circle"
  defp icon_name(:failed), do: "hero-x-circle"
  defp icon_name(:timed_out), do: "hero-clock"
  defp icon_name(:skipped), do: "hero-minus-circle"
  defp icon_name(:no_result), do: "hero-question-mark-circle"
  defp icon_name(:pending), do: "hero-ellipsis-horizontal-circle"

  defp icon_class(state) when state in [:current, :running],
    do: "size-4 motion-safe:animate-pulse"

  defp icon_class(_state), do: "size-4"

  defp icon_color(state) when state in [:done, :passed], do: "var(--st-done)"
  defp icon_color(state) when state in [:current, :running], do: "var(--st-doing)"
  defp icon_color(state) when state in [:failed, :timed_out], do: "var(--st-blocked)"
  defp icon_color(_state), do: "var(--ink-3)"

  # Every step has the same box and the running one only colours it in, so the
  # highlight moves nothing. The list's negative side margin takes back the box's
  # padding and border, which keeps the text in line with the heading above it.
  # Two steps fit side by side in a 300px panel, and a step with a reason, which
  # needs room to read, takes the width of two.
  defp item_style(status, reason) do
    basis = if reason, do: "278px", else: "136px"

    "flex: 0 1 #{basis}; box-sizing: border-box; min-width: 0; max-width: 100%; " <>
      "overflow-wrap: anywhere; display: flex; flex-direction: column; " <>
      "align-items: flex-start; gap: 3px; padding: 6px 8px; border-radius: 8px; " <>
      highlight_style(status)
  end

  defp highlight_style(:current),
    do: "border: 1px solid var(--st-doing); background: var(--st-doing-soft);"

  defp highlight_style(_status), do: "border: 1px solid transparent;"

  # Both sizes share a line height, so what follows the name lines up in a row.
  defp name_style(:current),
    do: "font-size: 14px; font-weight: 700; line-height: 20px; color: var(--ink);"

  defp name_style(_status),
    do: "font-size: 12px; font-weight: 600; line-height: 20px; color: var(--ink);"

  defp word_style(:current) do
    "font-size: 11px; font-weight: 600; line-height: 18px; padding: 0 8px; " <>
      "border-radius: 999px; background: var(--st-doing); color: var(--st-doing-soft);"
  end

  defp word_style(status), do: state_style(status)
end
