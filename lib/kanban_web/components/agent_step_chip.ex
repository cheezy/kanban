defmodule KanbanWeb.AgentStepChip do
  @moduledoc """
  The step chip on a live roster card (Live Agent View design, section 23,
  Phase 7, item 22; sections 6, 19 and 21).

  One chip per task an agent holds, read from a `current_tasks` entry that
  carries the step fields `Kanban.Agents.TaskStep` adds on the `/agents`
  roster: "Implementing · 14m" for a Doing task in its implementation step,
  "Waiting for review · 2h" for a Review task, with the task's identifier
  beside it. A held Doing task whose claim has sent no heartbeat and no step
  event (`live_reporting: false`) shows "No live reporting - update the Stride
  plugin" instead (section 19). An entry built without the step fields (a
  plain map, or a roster built without step states) shows nothing.

  The elapsed time is computed at render from `now` and moves on each roster
  refresh. It is a relative duration, so it never goes through
  `KanbanWeb.LocalTime`. Every label carries text, so colour is never the only
  signal, and the parts are separated by weight, never opacity (D214). Only
  step names and durations are rendered, always through HEEx escaping.
  """
  use KanbanWeb, :html

  @minute 60
  @hour 3_600
  @day 86_400

  @doc """
  Renders the chip, or the "No live reporting" label, for one held task, or
  nothing when the entry carries no step fields.

  ## Attrs

    * `entry` — a `current_tasks` entry: `:identifier`, `:column`,
      `:claimed_at` and, on the roster, `:step`, `:step_started_at`,
      `:live_reporting` and `:waiting_since`.
    * `now` — the time the elapsed time is measured to; `nil` (the default)
      means `DateTime.utc_now/0` at render.
    * `nested?` — `true` inside the current-task pill, which already shows
      the identifier and its colours: the chip then shows neither, and keeps
      the identifier in its accessible name only.
  """
  attr :entry, :map, required: true
  attr :now, :any, default: nil
  attr :nested?, :boolean, default: false

  def chip(assigns) do
    entry = assigns.entry

    assigns =
      assign(assigns,
        state: chip_state(entry),
        label: step_label(entry.column, Map.get(entry, :step)),
        seconds: elapsed_seconds(started_at(entry), assigns.now || DateTime.utc_now())
      )

    ~H"""
    <span
      :if={@state == :chip}
      data-agent-step-chip
      data-step={Map.get(@entry, :step) || "none"}
      data-column={@entry.column}
      role="group"
      aria-label={accessible_name(@entry.identifier, @label, @seconds)}
      style={chip_style(@nested?, @entry.column)}
    >
      <span :if={!@nested?} style="font-weight: 600; letter-spacing: 0.02em;">
        {@entry.identifier}
      </span>
      <span style="font-weight: 600;">{@label}</span>
      <span :if={@seconds} aria-hidden="true">·</span>
      <span :if={@seconds} data-agent-step-time aria-hidden="true">{short_duration(@seconds)}</span>
    </span>
    <span
      :if={@state == :legacy}
      data-agent-no-live-reporting
      style={legacy_style(@nested?)}
    >
      <span :if={!@nested?} style="font-weight: 600; letter-spacing: 0.02em;">
        {@entry.identifier}
      </span>
      <span>{gettext("No live reporting - update the Stride plugin")}</span>
    </span>
    """
  end

  @doc """
  What an entry shows: `:chip`, `:legacy` for a Doing task with no live
  reporting, or `:none` for an entry built without the step fields.
  """
  @spec chip_state(map()) :: :chip | :legacy | :none
  def chip_state(%{live_reporting: false, column: :doing}), do: :legacy
  def chip_state(%{live_reporting: live}) when is_boolean(live), do: :chip
  def chip_state(_entry), do: :none

  @doc """
  The translated label of a task's current step. A Review task is always
  waiting for review; a Doing task with no known step is working. A hook step
  keeps its hook name, as the design shows it; an unknown step falls back to
  "Working".
  """
  @spec step_label(:doing | :review, String.t() | nil) :: String.t()
  def step_label(:review, _step), do: gettext("Waiting for review")
  def step_label(_column, "claim"), do: gettext("Claimed")
  def step_label(_column, "explorer"), do: gettext("Exploring")
  def step_label(_column, "planner"), do: gettext("Planning")
  def step_label(_column, "implementation"), do: gettext("Implementing")
  def step_label(_column, "reviewer"), do: gettext("Reviewing")
  def step_label(_column, "complete"), do: gettext("Completing")
  def step_label(_column, "review_gate"), do: gettext("Review gate")

  def step_label(_column, hook)
      when hook in ~w(before_doing after_doing before_review after_review),
      do: hook

  def step_label(_column, _step), do: gettext("Working")

  @doc """
  When the time in the current step started: the step's start for a Doing
  task, else its claim; when it started waiting for a Review task. `nil` when
  none is known, and the chip then shows no time.
  """
  @spec started_at(map()) :: DateTime.t() | NaiveDateTime.t() | nil
  def started_at(%{column: :review} = entry), do: Map.get(entry, :waiting_since)

  def started_at(entry),
    do: Map.get(entry, :step_started_at) || Map.get(entry, :claimed_at)

  @doc """
  Whole seconds from `from` to `now`, never negative, or `nil` when `from` is
  `nil`. A naive time is read as UTC.
  """
  @spec elapsed_seconds(DateTime.t() | NaiveDateTime.t() | nil, DateTime.t()) ::
          non_neg_integer() | nil
  def elapsed_seconds(nil, _now), do: nil

  def elapsed_seconds(%NaiveDateTime{} = from, now),
    do: elapsed_seconds(DateTime.from_naive!(from, "Etc/UTC"), now)

  def elapsed_seconds(%DateTime{} = from, now), do: max(DateTime.diff(now, from), 0)

  @doc """
  A duration in its largest whole unit, rounded down: "59s", "59m", "2h", "3d".
  """
  @spec short_duration(non_neg_integer()) :: String.t()
  def short_duration(seconds) when seconds < @minute, do: gettext("%{count}s", count: seconds)

  def short_duration(seconds) when seconds < @hour,
    do: gettext("%{count}m", count: div(seconds, @minute))

  def short_duration(seconds) when seconds < @day,
    do: gettext("%{count}h", count: div(seconds, @hour))

  def short_duration(seconds), do: gettext("%{count}d", count: div(seconds, @day))

  @doc """
  The same duration in words, for the chip's accessible name: "14 minutes".
  """
  @spec duration_words(non_neg_integer()) :: String.t()
  def duration_words(seconds) when seconds < @minute,
    do: ngettext("%{count} second", "%{count} seconds", seconds)

  def duration_words(seconds) when seconds < @hour,
    do: ngettext("%{count} minute", "%{count} minutes", div(seconds, @minute))

  def duration_words(seconds) when seconds < @day,
    do: ngettext("%{count} hour", "%{count} hours", div(seconds, @hour))

  def duration_words(seconds),
    do: ngettext("%{count} day", "%{count} days", div(seconds, @day))

  @doc """
  The chip's accessible name: the task, its step and, when known, the time in
  it in words — "W12: Implementing, 14 minutes".
  """
  @spec accessible_name(String.t(), String.t(), non_neg_integer() | nil) :: String.t()
  def accessible_name(identifier, label, nil),
    do: gettext("%{task}: %{step}", task: identifier, step: label)

  def accessible_name(identifier, label, seconds) do
    gettext("%{task}: %{step}, %{duration}",
      task: identifier,
      step: label,
      duration: duration_words(seconds)
    )
  end

  # Inside the current-task pill the chip takes the pill's colours; on its own
  # it is a pill in its column's status colours.
  defp chip_style(true, _column), do: base_style() <> "white-space: nowrap;"

  defp chip_style(false, :review),
    do: pill_style() <> "background: var(--st-review-soft); color: var(--st-review);"

  defp chip_style(false, _doing),
    do: pill_style() <> "background: var(--st-doing-soft); color: var(--st-doing);"

  defp pill_style do
    base_style() <>
      "padding: 4px 8px; border-radius: 999px; font-size: 11px; font-weight: 500;"
  end

  defp legacy_style(true), do: base_style()

  defp legacy_style(false) do
    base_style() <>
      "padding: 4px 8px; border-radius: 6px; font-size: 11px; font-weight: 500;" <>
      "background: var(--surface-2); color: var(--ink-2);"
  end

  defp base_style, do: "display: inline-flex; align-items: center; gap: 5px; max-width: 100%;"
end
