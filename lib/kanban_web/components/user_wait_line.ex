defmodule KanbanWeb.UserWaitLine do
  @moduledoc """
  The line of a task whose agent waits for its user, on a wall tile
  (`KanbanWeb.WallTile`) and on the task's card in the agent's details
  (`KanbanWeb.LiveAgentPanel`): what the agent waits for, how long ago the wait
  started, and that the answer is given where the agent runs, as in "Needs
  permission · 4m ago".

  The wait is the one of `Kanban.AgentActivity.Liveness.user_wait/2`: a kind and a
  start time. The server never gets the prompt itself, so the line says nothing
  that suggests it knows what was asked. A kind this version does not know shows
  the time alone.
  """
  use KanbanWeb, :html

  alias KanbanWeb.SignalLight
  alias KanbanWeb.TimeAgo

  @doc """
  Renders the line for `wait`, or nothing when it is nil.

  ## Attrs

    * `wait` - `%{kind: kind, started_at: time}`, or nil.
    * `now` - the time the age is measured to; `nil` (the default) means
      `DateTime.utc_now/0` at render.
    * `light?` - whether the Waiting for you light comes first, for a place that
      does not show it already.
  """
  attr :wait, :map, required: true
  attr :now, :any, default: nil
  attr :light?, :boolean, default: false

  def line(%{wait: nil} = assigns), do: ~H""

  def line(assigns) do
    assigns =
      assign(assigns,
        reason: reason(assigns.wait.kind),
        age: age(assigns.wait.started_at, assigns.now)
      )

    ~H"""
    <div
      data-user-wait
      style={[
        "display: flex; flex-wrap: wrap; align-items: center; gap: 2px 8px; min-width: 0;",
        "font-size: 12px; overflow-wrap: anywhere;"
      ]}
    >
      <SignalLight.signal_light :if={@light?} state={:waiting_for_you} />
      <span
        :if={@reason || @age}
        style="display: inline-flex; flex-wrap: wrap; gap: 0 4px; min-width: 0; color: var(--ink-2);"
      >
        <span :if={@reason} data-user-wait-reason style="font-weight: 600;">{@reason}</span>
        <span :if={@reason && @age} aria-hidden="true">·</span>
        <span :if={@age} data-user-wait-age style="font-weight: 500;">{@age}</span>
      </span>
      <span data-user-wait-hint style="font-weight: 500; color: var(--ink-3);">
        {gettext("Answer where the agent runs.")}
      </span>
    </div>
    """
  end

  @doc "What a wait of `kind` is for, translated, or nil for a kind this version does not know."
  @spec reason(atom()) :: String.t() | nil
  def reason(:permission), do: pgettext("agent wait", "Needs permission")
  def reason(:question), do: pgettext("agent wait", "Asked a question")
  def reason(_kind), do: nil

  defp age(nil, _now), do: nil
  defp age(at, now), do: TimeAgo.format_age(at, :coarse, now || DateTime.utc_now())
end
