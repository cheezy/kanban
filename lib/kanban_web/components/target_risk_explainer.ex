defmodule KanbanWeb.TargetRiskExplainer do
  @moduledoc """
  Explainer that turns "a target is at risk" into a concrete reason. It
  renders in two places: at the top of the Agents view, for every target, and
  on a target's own page (`KanbanWeb.TargetLive.Show`), for that one target
  under a singular heading (`heading={:target}`). For each **at-risk**
  delivery target it lists the
  target's stalled member goals and, under each goal, the stuck or dormant
  agents that are stalling it — tying a named agent stall to the named target
  it endangers. A stuck agent reads "Silent" when it has a signal (it had
  heartbeats and went quiet) and "Stuck" when it has none (an older plugin,
  `Kanban.Agents.Agent.legacy_stuck?/1`).

  It binds the `:targets` list from `Kanban.Targets.DeliveryRollup.build/2` on
  the Agents view, or the one entry `Kanban.Targets.DeliveryRollup.build_target/3`
  returns on the target page, consuming the per-goal `stalled_details` breakdown the rollup derives; it runs
  no queries of its own, so every target, goal, and agent already reflects only
  what the caller can access. Every at-risk target gets a reason: stalled work,
  an estimate past its target date, or — when there is no estimate — the
  calendar-lag fallback `Kanban.Targets.Status` uses (D495). Behind
  `:target_dependencies`, a slipped target whose estimate a predecessor moved
  also says which predecessor it waits on, from the resolved `waiting_on` the
  LiveView passes in, naming it only when the viewer can see it (W3164). The
  component as a whole renders nothing when nothing is at risk.

  Like the sibling Agents components it uses ONLY Stride custom-property tokens
  (`var(--surface)`, `var(--ink)`, `var(--ink-2)`, `var(--ink-3)`,
  `var(--line)`, `var(--st-*)`) — no daisyUI classes and no hardcoded colors —
  so it stays legible in both light and dark mode, and every string flows
  through `gettext/1`. Agent identity (avatar + name) mirrors
  `KanbanWeb.AgentRosterCard`.
  """
  use KanbanWeb, :html

  alias Kanban.Agents.Agent
  alias Kanban.Targets.Status
  alias KanbanWeb.Avatar
  alias KanbanWeb.AvatarPalette
  alias KanbanWeb.SignalLight

  @doc """
  Renders the at-risk target explainer.

  ## Attrs

    * `targets` — the `:targets` list from `Kanban.Targets.DeliveryRollup.build/2`,
      or a one-entry list from `Kanban.Targets.DeliveryRollup.build_target/3`.
      Required. An entry is shown when its `:status` is `:at_risk` AND there is
      a reason to give: stalled goals, an `:estimated_completion_date` past the
      target date, or no estimate at all (the calendar-lag fallback, D495).
      Since D495 an at-risk entry always has one of the last two, because the
      estimate, when there is one, is the sole at-risk signal. The component as
      a whole renders nothing when nothing qualifies.
  """
  attr :targets, :list, required: true

  attr :heading, :atom,
    default: :targets,
    values: [:targets, :target],
    doc: "`:targets` for the Agents view's plural heading, `:target` for one target's own page."

  attr :reassignable_goal_ids, :any,
    default: nil,
    doc:
      "MapSet of goal ids the viewer may intervene on; Reassign/Reprioritize controls render for each."

  attr :on_reassign, :string,
    default: nil,
    doc: "handle_event name pushed (with phx-value-goal-id) when a Reassign control is clicked."

  attr :on_reprioritize, :string,
    default: nil,
    doc:
      "handle_event name pushed (with phx-value-goal-id) when a Reprioritize control is clicked."

  attr :waiting_on, :map,
    default: %{},
    doc:
      "Resolved Kanban.Targets.AppDependencies.waiting_on/0 maps keyed by target id; the name is nil for a predecessor the viewer cannot see (W3164)."

  attr :dependencies?, :boolean,
    default: false,
    doc: "Whether :target_dependencies is on for the viewer; gates the predecessor-late reason."

  def target_risk_explainer(assigns) do
    assigns = assign(assigns, :at_risk, Enum.filter(assigns.targets, &explainable?/1))

    ~H"""
    <section
      :if={@at_risk != []}
      data-target-risk-explainer
      class="stride-screen agents-risk-band"
      style={[
        "display: flex; flex-direction: column; gap: 12px;",
        "padding-left: 24px; padding-right: 24px;",
        "border-bottom: 1px solid var(--line);",
        "background: var(--surface);"
      ]}
    >
      <h2 style={[
        "margin: 0;",
        "font-size: 11px; font-weight: 600;",
        "text-transform: uppercase; letter-spacing: 0.08em;",
        "color: var(--ink-3);"
      ]}>
        {heading(@heading)}
      </h2>

      <.target_card
        :for={entry <- @at_risk}
        entry={entry}
        reassignable_goal_ids={@reassignable_goal_ids}
        on_reassign={@on_reassign}
        on_reprioritize={@on_reprioritize}
        waiting_on={if(@dependencies?, do: Map.get(@waiting_on, entry.target.id))}
      />
    </section>
    """
  end

  defp heading(:targets), do: gettext("Why targets are at risk")
  defp heading(:target), do: gettext("Why this target is at risk")

  # --- Sub-renderers -------------------------------------------------------

  attr :entry, :map, required: true
  attr :reassignable_goal_ids, :any, required: true
  attr :on_reassign, :string, default: nil
  attr :on_reprioritize, :string, default: nil
  attr :waiting_on, :any, default: nil

  # One at-risk target: its name, an At-risk badge, the estimate-slip reason
  # when its projected date is past its target date, the predecessor-late
  # reason when a predecessor moved that date (W3164), the calendar-lag reason
  # when it has no estimate, and a block per stalled goal.
  defp target_card(assigns) do
    slipped? = slipped?(assigns.entry)

    assigns =
      assigns
      |> assign(:slipped?, slipped?)
      |> assign(:predecessor, predecessor_late(slipped?, assigns.waiting_on))
      |> assign(:lag_fallback?, lag_fallback?(assigns.entry))

    ~H"""
    <div
      data-target-risk-card={@entry.target.id}
      style={[
        "display: flex; flex-direction: column; gap: 8px;",
        "padding: 10px 12px;",
        "border: 1px solid var(--st-doing);",
        "border-left: 3px solid var(--st-doing);",
        "border-radius: 6px;",
        "background: var(--surface);"
      ]}
    >
      <div style="display: flex; align-items: center; gap: 8px;">
        <span style="font-size: 13px; font-weight: 600; color: var(--ink);">
          {@entry.target.name}
        </span>
        <span style={[
          "font-size: 9.5px; padding: 0 5px; border-radius: 3px;",
          "background: var(--st-doing-soft); color: var(--st-doing);",
          "font-family: var(--font-mono); font-weight: 600;"
        ]}>
          {gettext("At-risk")}
        </span>
      </div>

      <p
        :if={@slipped?}
        data-target-risk-slip={@entry.target.id}
        style={[
          "margin: 0;",
          "padding: 4px 0 4px 10px;",
          "font-size: 11.5px; line-height: 1.45;",
          "color: var(--ink-2);",
          "border-left: 2px solid var(--st-doing);"
        ]}
      >
        {gettext(
          "Finishing at the current pace would land %{estimate}, after the %{target_date} target. Reduce remaining work or move the target date.",
          estimate: format_date(@entry.estimated_completion_date),
          target_date: format_date(@entry.target.target_date)
        )}
      </p>

      <p
        :if={@predecessor}
        data-target-risk-predecessor={@entry.target.id}
        style={[
          "margin: 0;",
          "padding: 4px 0 4px 10px;",
          "font-size: 11.5px; line-height: 1.45;",
          "color: var(--ink-2);",
          "border-left: 2px solid var(--st-doing);"
        ]}
      >
        {predecessor_reason(@predecessor)}
      </p>

      <p
        :if={@lag_fallback?}
        data-target-risk-lag={@entry.target.id}
        style={[
          "margin: 0;",
          "padding: 4px 0 4px 10px;",
          "font-size: 11.5px; line-height: 1.45;",
          "color: var(--ink-2);",
          "border-left: 2px solid var(--st-doing);"
        ]}
      >
        {gettext(
          "There is no forecast for this target yet, and its completed work trails the time elapsed since it was created by more than 15 points. Finish more of its work or move the target date."
        )}
      </p>

      <.goal_block
        :for={detail <- @entry.stalled_details}
        detail={detail}
        reassignable_goal_ids={@reassignable_goal_ids}
        on_reassign={@on_reassign}
        on_reprioritize={@on_reprioritize}
      />
    </div>
    """
  end

  attr :detail, :map, required: true
  attr :reassignable_goal_ids, :any, required: true
  attr :on_reassign, :string, default: nil
  attr :on_reprioritize, :string, default: nil

  # One stalled goal and the stuck/dormant agents stalling it, plus Reassign and
  # Reprioritize controls when the viewer is authorized (server-cleared via
  # can_intervene?/2 — the same gate governs both interventions).
  defp goal_block(assigns) do
    ~H"""
    <div
      data-target-risk-goal={@detail.goal.id}
      style={[
        "display: flex; flex-direction: column; gap: 5px;",
        "padding-left: 10px; border-left: 2px solid var(--line);"
      ]}
    >
      <div style="display: flex; align-items: center; gap: 8px; flex-wrap: wrap;">
        <span style="font-size: 12px; font-weight: 500; color: var(--ink-2);">
          {@detail.goal.title}
        </span>
        <button
          :if={@on_reassign && reassignable?(@reassignable_goal_ids, @detail.goal.id)}
          type="button"
          phx-click={@on_reassign}
          phx-value-goal-id={@detail.goal.id}
          data-reassign-trigger={@detail.goal.id}
          style={intervention_button_style()}
        >
          {gettext("Reassign")}
        </button>
        <button
          :if={@on_reprioritize && reassignable?(@reassignable_goal_ids, @detail.goal.id)}
          type="button"
          phx-click={@on_reprioritize}
          phx-value-goal-id={@detail.goal.id}
          data-reprioritize-trigger={@detail.goal.id}
          style={intervention_button_style()}
        >
          {gettext("Reprioritize")}
        </button>
      </div>

      <.agent_row :for={agent <- @detail.agents} agent={agent} />
    </div>
    """
  end

  # Shared style for the goal-level intervention controls (Reassign,
  # Reprioritize). Uses the Stride custom-property token vocabulary (not daisyUI
  # classes) to match the surrounding explainer, so the controls stay legible in
  # both themes without a hardcoded color.
  defp intervention_button_style do
    [
      "font-size: 9.5px; font-weight: 600;",
      "padding: 1px 7px; border-radius: 3px;",
      "border: 1px solid var(--line);",
      "background: var(--surface-2); color: var(--ink-2);",
      "font-family: var(--font-mono); cursor: pointer; flex-shrink: 0;"
    ]
  end

  # Membership is nil-safe for standalone renders.
  defp reassignable?(nil, _goal_id), do: false
  defp reassignable?(ids, goal_id), do: MapSet.member?(ids, goal_id)

  attr :agent, :map, required: true

  # One stalled agent: avatar, name, and a chip per stall reason. A stuck agent
  # with a signal reads "Silent" (the rollup narrows its signal to the goal); a
  # stuck agent with none, on an older plugin, reads "Stuck". The word is the
  # reason, so colour is never the only signal.
  defp agent_row(assigns) do
    ~H"""
    <div
      data-target-risk-agent={@agent.name}
      style="display: inline-flex; align-items: center; gap: 6px; min-width: 0;"
    >
      <Avatar.avatar
        kind={:agent}
        name={@agent.name}
        palette={AvatarPalette.for_agent(@agent.name)}
        size={20}
      />
      <span style={[
        "font-size: 11.5px; color: var(--ink);",
        "white-space: nowrap; overflow: hidden; text-overflow: ellipsis;"
      ]}>
        {@agent.name}
      </span>
      <span
        :if={Agent.silent?(@agent)}
        data-target-risk-reason="silent"
        style={reason_chip_grey()}
      >
        {SignalLight.state_label(:silent)}
      </span>
      <span
        :if={Agent.legacy_stuck?(@agent)}
        data-target-risk-reason="stuck"
        style={reason_chip("blocked")}
      >
        {gettext("Stuck")}
      </span>
      <span :if={@agent.dormant} data-target-risk-reason="dormant" style={reason_chip("review")}>
        {gettext("Dormant")}
      </span>
    </div>
    """
  end

  # The Silent chip: grey ink on the nested surface, legible in both themes.
  defp reason_chip_grey do
    [
      "font-size: 9px; padding: 1px 5px; border-radius: 3px;",
      "background: var(--surface-2); color: var(--ink-2);",
      "font-family: var(--font-mono); font-weight: 600; flex-shrink: 0;"
    ]
  end

  # A stall-reason chip toned by an --st-* token pair (soft background + ink).
  defp reason_chip(token) do
    [
      "font-size: 9px; padding: 1px 5px; border-radius: 3px;",
      "background: var(--st-#{token}-soft); color: var(--st-#{token});",
      "font-family: var(--font-mono); font-weight: 600; flex-shrink: 0;"
    ]
  end

  # An at-risk target is explained when there is something to say about it:
  # stalled work, an estimate that has slipped past the target date, or no
  # estimate at all. Since D495 the estimate, when there is one, is the sole
  # at-risk signal in `Kanban.Targets.Status`, so an at-risk target with an
  # estimate has always slipped, and one without is at risk through the
  # calendar-lag fallback. Explaining only stalls and slips left that fallback
  # as a silent badge. A card is still only rendered when it has a reason in
  # it: a card with none explains less than no card at all.
  defp explainable?(%{status: :at_risk} = entry) do
    stalled?(entry) or slipped?(entry) or lag_fallback?(entry)
  end

  defp explainable?(_), do: false

  defp stalled?(%{stalled_details: [_ | _]}), do: true
  defp stalled?(_), do: false

  # Reads the two dates the context already supplied and asks the derivation's
  # own predicate whether that is a slip — never its own copy of the comparison,
  # so the explanation cannot recognise a different set of targets than the
  # badge does.
  defp slipped?(%{estimated_completion_date: estimate, target: %{target_date: target_date}}) do
    Status.slipped?(estimate, target_date)
  end

  defp slipped?(_), do: false

  # A slipped target whose estimate a predecessor moved: the waiting-on the
  # LiveView resolved (nil when dependencies are off) with the predecessor's
  # estimate. A target that has not slipped needs no reason here.
  defp predecessor_late(true, %{estimate: %Date{}} = waiting_on), do: waiting_on
  defp predecessor_late(_slipped?, _waiting_on), do: nil

  defp predecessor_reason(%{name: name, estimate: estimate}) when is_binary(name) do
    gettext(
      "It waits on %{name}, estimated to finish %{estimate}, so its own work is counted from that date.",
      name: name,
      estimate: format_date(estimate)
    )
  end

  defp predecessor_reason(%{estimate: estimate}) do
    gettext(
      "It waits on another target, estimated to finish %{estimate}, so its own work is counted from that date.",
      estimate: format_date(estimate)
    )
  end

  # At risk with no estimate: the only way there is the calendar-lag fallback
  # (`Kanban.Targets.Status`, D495), so that is the reason to give.
  defp lag_fallback?(%{status: :at_risk} = entry) do
    is_nil(Map.get(entry, :estimated_completion_date))
  end

  defp lag_fallback?(_), do: false

  # Same format the targets strip and the target header use for both dates, so
  # the three surfaces read identically.
  defp format_date(%Date{} = date), do: KanbanWeb.LocalTime.format(date, :short_date)
end
