defmodule KanbanWeb.SignalLight do
  @moduledoc """
  The signal light of a live claim (Live Agent View design, section 13.1): a
  small pill with an icon, the state in words and, when the time of the last
  signal is known, how long ago it was, as in "◐ Quiet · last signal 8m ago".

    * `:active` — ● Active, in the done (green) status tokens.
    * `:quiet` — ◐ Quiet, in the doing (amber) status tokens.
    * `:silent` — ○ Silent, in the grey ink tokens.
    * `:failed` — ✕ Failed, in the blocked (red) status tokens.

  The component decides nothing: the state comes from
  `Kanban.AgentActivity.Liveness.signal_state/3` through the roster's `signal`
  field, and a `nil` state (a claim with no heartbeat, as with a legacy
  plugin) renders nothing at all. The icon is a text glyph hidden from
  assistive technology; the word is always visible and the pill has an
  accessible name, so colour is never the only signal. The parts are
  separated by weight, never opacity (D214).

  The age is computed at render from `now` and moves on each roster refresh and tick.
  It is a relative duration, so it never goes through `KanbanWeb.LocalTime`;
  it comes from `KanbanWeb.TimeAgo.format_age/3`, which already says "ago" (or
  "just now"), and the translated sentence is built around that text. The
  identifier is data, rendered only through HEEx escaping.
  """
  use KanbanWeb, :html

  alias KanbanWeb.TimeAgo

  @doc """
  Renders the light for `state`, or nothing when `state` is `nil`.

  ## Attrs

    * `state` — `:active`, `:quiet`, `:silent`, `:failed` or `nil` (nothing).
    * `at` — the `DateTime` of the last signal; `nil` (the default) shows no
      age. A time later than `now` reads "just now".
    * `now` — the time the age is measured to; `nil` (the default) means
      `DateTime.utc_now/0` at render. Tests pass a fixed time.
    * `identifier` — the task the light belongs to, shown before the state
      and in the accessible name; `nil` (the default) shows none. Pass it
      only when a card shows several lights.
  """
  attr :state, :atom, default: nil
  attr :at, :any, default: nil
  attr :now, :any, default: nil
  attr :identifier, :string, default: nil

  def signal_light(%{state: nil} = assigns), do: ~H""

  def signal_light(assigns) do
    age = age_text(assigns.at, assigns.now)

    assigns =
      assign(assigns,
        label: state_label(assigns.state),
        age: age,
        name: accessible_name(assigns.state, age, assigns.identifier)
      )

    ~H"""
    <span
      data-signal-light
      data-signal={@state}
      role="img"
      aria-label={@name}
      title={@name}
      style={light_style(@state)}
    >
      <span :if={@identifier} data-signal-light-task style="font-weight: 600;">
        {@identifier}
      </span>
      <span aria-hidden="true" data-signal-light-icon>{glyph(@state)}</span>
      <span data-signal-light-label style="font-weight: 600;">{@label}</span>
      <span :if={@age} data-signal-light-age aria-hidden="true">{@age}</span>
    </span>
    """
  end

  @doc """
  The translated word for a state.
  """
  @spec state_label(:active | :quiet | :silent | :failed) :: String.t()
  def state_label(:active), do: pgettext("signal light", "Active")
  def state_label(:quiet), do: pgettext("signal light", "Quiet")
  def state_label(:silent), do: pgettext("signal light", "Silent")
  def state_label(:failed), do: pgettext("agent status", "Failed")

  @doc """
  How long ago the signal at `at` came, as in "last signal 8s ago" or "last
  signal just now", or nil with no time. `now` is the time the age is measured
  to; nil means `DateTime.utc_now/0`.
  """
  @spec age_text(DateTime.t() | nil, DateTime.t() | nil) :: String.t() | nil
  def age_text(nil, _now), do: nil

  def age_text(%DateTime{} = at, now) do
    pgettext("signal light", "last signal %{age}",
      age: TimeAgo.format_age(at, :fine, now || DateTime.utc_now())
    )
  end

  # "Quiet", "Quiet, last signal 8s ago", "W12: Quiet, last signal 8s ago".
  defp accessible_name(state, age, identifier) do
    name = state_label(state)

    name =
      if age, do: pgettext("signal light", "%{state}, %{age}", state: name, age: age), else: name

    if identifier,
      do: pgettext("signal light", "%{task}: %{state}", task: identifier, state: name),
      else: name
  end

  defp glyph(:active), do: "●"
  defp glyph(:quiet), do: "◐"
  defp glyph(:silent), do: "○"
  defp glyph(:failed), do: "✕"

  defp light_style(:active),
    do: pill_style() <> "background: var(--st-done-soft); color: var(--st-done);"

  defp light_style(:quiet),
    do: pill_style() <> "background: var(--st-doing-soft); color: var(--st-doing);"

  defp light_style(:silent),
    do: pill_style() <> "background: var(--surface-2); color: var(--ink-2);"

  defp light_style(:failed),
    do: pill_style() <> "background: var(--st-blocked-soft); color: var(--st-blocked);"

  defp pill_style do
    "display: inline-flex; align-items: center; flex-wrap: wrap; gap: 4px 5px; max-width: 100%;" <>
      "padding: 4px 8px; border-radius: 999px; font-size: 11px; font-weight: 500;"
  end
end
