defmodule KanbanWeb.WallTile do
  @moduledoc """
  One tile of the live wall (Live Agent View design, section 23, Phase 12,
  item 34; sections 5, 6, 8, 10, 15, 17 and 21), built from a tile of
  `Kanban.Agents.Wall`.

  A tile shows the agent and its owner, the task's identifier and title, one line
  that names the task's goal and delivery target and the subagent doing the work
  (a part that is not known is left out, and with none there is no line), the
  step chip (`KanbanWeb.AgentStepChip`), the
  eight-step strip (`KanbanWeb.StepTracker`, strip variant), the last hook
  outcome with its failing command (`KanbanWeb.AgentHookOutcome`) and the signal
  light (`KanbanWeb.SignalLight`). Those pieces are rendered, never copied, so a tile
  agrees with the live panel.

  A live session between tasks holds no task, so its card is shorter: the agent
  and its owner, *Between tasks* in the colours of a task in Doing, what the session is
  running when the plugin reported it (`activity_label/1`)
  and how long ago its last signal came. The page learns of a repeated signal only
  when it reads the data again, so that age counts from the last read.

  A goal whose after-goal step failed has a tile that names the goal instead of an
  agent. Under its title are the agent of its last attempt, or who finished its last
  task (`Kanban.Agents.FailedGoals`), the failed step with its
  command when one was reported, the number of attempts and the time of the last.
  No agent holds the goal, so its tile opens no panel and is never marked. Its
  controls are *Open goal*, a link to the goal's page, and *Mark as finished*, only
  for a viewer who may change the goal's board. That one opens the confirmation of
  `KanbanWeb.AgentsLive.FinishGoalActions`, and the server decides again.

  The controls of `KanbanWeb.WallOpener` cover any other tile whole: selecting it opens
  the agent's live panel beside the tiles or, without room for that, the agent's
  own page. The tile of the agent whose panel is open is marked.

  A tile whose agent waits for its user says for what and since when
  (`KanbanWeb.UserWaitLine`), and its light then has no age of its own.

  A tile that needs the user has one button, by its `need`: *See the failure* or
  *Check on it* (a Silent task, or an agent that waits for its user), which open the
  same panel or page (`KanbanWeb.WallOpener.action/1`), or *Review*, which opens the
  task at `/review?task=ID` and is there only for a viewer who may decide that review.
  The Review page checks that again itself.

  A long title is cut with an ellipsis by CSS only: the full title stays in the
  tile's text and in its tooltip. A long target or subagent name is cut the same
  way and stays whole in the text; the goal's identifier is never cut. Every
  agent-sent or user-written text (the names, the title, the failing command) is
  rendered through HEEx escaping, never `raw/1`. The component runs no query; `KanbanWeb.AgentsLive.Components.Wall` puts the tiles
  on `/agents`.
  """
  use KanbanWeb, :html

  alias KanbanWeb.AgentHookOutcome
  alias KanbanWeb.AgentKey
  alias KanbanWeb.AgentStepChip
  alias KanbanWeb.LiveAgentPanel.Actions
  alias KanbanWeb.LocalTime
  alias KanbanWeb.SignalLight
  alias KanbanWeb.StepTracker
  alias KanbanWeb.UserWaitLine
  alias KanbanWeb.WallOpener

  @doc """
  The DOM id of a tile, which is also its id in the wall's stream: the task's id
  for a task, the goal's id for a goal, and the agent's key with the session's place
  among the agent's sessions for a session between tasks.
  """
  @spec dom_id(map()) :: String.t()
  def dom_id(%{kind: :session, id: {name, owner_key, position}}),
    do: "wall-session-#{AgentKey.encode({name, owner_key})}-#{position}"

  def dom_id(%{kind: :goal, id: id}), do: "wall-goal-#{id}"
  def dom_id(%{id: id}), do: "wall-tile-#{id}"

  @doc """
  Renders one wall tile: a task's, a goal's, or the card of a session between tasks.

  ## Attrs

    * `tile` - a tile of `Kanban.Agents.Wall`.
    * `now` - the time elapsed times are measured to; `nil` means
      `DateTime.utc_now/0` at render.
    * `selected?` - whether it is the tile whose agent's panel is open beside the tiles.
    * `reviewable?` - whether the viewer may decide the review the task waits for.
    * `finishable?` - whether the viewer may mark the goal as finished.
  """
  attr :tile, :map, required: true
  attr :now, :any, default: nil
  attr :selected?, :boolean, default: false
  attr :reviewable?, :boolean, default: false
  attr :finishable?, :boolean, default: false

  def tile(%{tile: %{kind: :session}} = assigns) do
    ~H"""
    <.card
      tile={@tile}
      selected?={@selected?}
      data-wall-session
      data-activity={@tile.activity || "none"}
    >
      <:light>
        <span data-wall-session-label style={[pill_style(), doing_colors()]}>
          <span aria-hidden="true">●</span>
          {gettext("Between tasks")}
        </span>
      </:light>

      <div style="display: flex; flex-wrap: wrap; gap: 2px 8px; min-width: 0; font-size: 12px;">
        <span
          :if={activity_label(@tile.activity)}
          data-wall-session-activity
          style="font-weight: 600; color: var(--ink-2);"
        >
          {activity_label(@tile.activity)}
        </span>
        <span data-wall-session-signal style="font-weight: 500; color: var(--ink-3);">
          {SignalLight.age_text(@tile.last_signal_at, @now)}
        </span>
      </div>
    </.card>
    """
  end

  def tile(%{tile: %{kind: :goal}} = assigns) do
    ~H"""
    <.card
      tile={@tile}
      heading={gettext("Goal %{identifier}", identifier: @tile.identifier)}
      opener?={false}
      selected?={false}
      data-wall-goal
    >
      <:light>
        <span data-wall-goal-state style={[pill_style(), failed_colors()]}>
          <.icon name="hero-exclamation-triangle" class="size-3.5" />
          {SignalLight.state_label(:failed)}
        </span>
      </:light>

      <div style="display: flex; flex-direction: column; gap: 4px; min-width: 0;">
        <p data-wall-tile-title title={@tile.title} style={title_style()}>{@tile.title}</p>
        <.finisher tile={@tile} name={@tile.agent || @tile.person} />
      </div>

      <AgentHookOutcome.line entry={@tile} />

      <div
        data-wall-goal-attempts
        style={[
          "display: flex; flex-wrap: wrap; gap: 2px 8px; min-width: 0;",
          "font-size: 12px; font-weight: 500; color: var(--ink-3);"
        ]}
      >
        <span>{ngettext("%{count} attempt", "%{count} attempts", @tile.attempts)}</span>
        <span :if={@tile.last_attempt_at} data-wall-goal-last-attempt>
          {gettext("last attempt %{time}",
            time: LocalTime.format(@tile.last_attempt_at, :short_datetime)
          )}
        </span>
      </div>

      <:action>
        <div style="display: flex; flex-wrap: wrap; gap: 8px;">
          <.link
            navigate={Actions.goal_path(@tile)}
            id={"#{dom_id(@tile)}-open"}
            data-wall-action="goal"
            class={WallOpener.action_class()}
            style={Actions.button_style()}
          >
            <WallOpener.action_label label={gettext("Open goal")} task={@tile.identifier} />
          </.link>
          <button
            :if={@finishable?}
            type="button"
            id={"#{dom_id(@tile)}-finish"}
            data-wall-action="finish"
            phx-click={JS.push_focus() |> JS.push("open_finish_goal", value: %{id: @tile.id})}
            class={["cursor-pointer", WallOpener.action_class()]}
            style={Actions.button_style()}
          >
            <WallOpener.action_label label={gettext("Mark as finished")} task={@tile.identifier} />
          </button>
        </div>
      </:action>
    </.card>
    """
  end

  def tile(assigns) do
    ~H"""
    <.card
      tile={@tile}
      task={@tile.identifier}
      selected?={@selected?}
      tooltip={tooltip(@tile)}
      data-signal={@tile.signal}
      data-column={@tile.column}
    >
      <:light>
        <SignalLight.signal_light
          state={@tile.signal}
          at={if @tile.need != :answer, do: @tile.last_signal_at}
          now={@now}
        />
      </:light>

      <UserWaitLine.line wait={@tile.user_wait} now={@now} />

      <div style="display: flex; flex-direction: column; gap: 4px; min-width: 0;">
        <div style="display: flex; flex-wrap: wrap; align-items: center; gap: 6px; min-width: 0;">
          <AgentStepChip.chip entry={@tile} now={@now} />
        </div>
        <p data-wall-tile-title style={title_style()}>{@tile.title}</p>
        <.context_line goal_target={@tile.goal_target} via={@tile.via} />
      </div>

      <StepTracker.step_tracker variant={:strip} steps={@tile.steps} now={@now} />

      <AgentHookOutcome.line entry={@tile} />

      <:action :if={@tile.need in [:answer, :failure, :silence]}>
        <WallOpener.action
          id={dom_id(@tile)}
          name={@tile.name}
          owner_key={@tile.owner_key}
          selected?={@selected?}
          task={@tile.identifier}
          label={action_label(@tile.need)}
        />
      </:action>
      <:action :if={@tile.need == :review and @reviewable?}>
        <.link
          navigate={~p"/review?#{[task: @tile.id]}"}
          id={"#{dom_id(@tile)}-review"}
          data-wall-action="review"
          class={WallOpener.action_class()}
          style={Actions.button_style()}
        >
          <WallOpener.action_label
            label={pgettext("wall button", "Review")}
            task={@tile.identifier}
          />
        </.link>
      </:action>
    </.card>
    """
  end

  @doc """
  What a session between tasks is running, translated, or nil when the plugin
  did not report it.
  """
  @spec activity_label(String.t() | nil) :: String.t() | nil
  def activity_label("after_review"), do: gettext("After review")
  def activity_label("after_goal"), do: gettext("After goal")
  def activity_label(_activity), do: nil

  defp action_label(:failure), do: gettext("See the failure")
  defp action_label(need) when need in [:answer, :silence], do: gettext("Check on it")

  attr :tile, :map, required: true
  attr :name, :string, required: true, doc: "an agent or a person, or nil"

  # The agent of the goal's last attempt, or who finished its last task, with the
  # owner of an agent.
  defp finisher(%{name: nil} = assigns), do: ~H""

  defp finisher(assigns) do
    assigns = assign(assigns, :text, finisher_text(assigns.tile, assigns.name))

    ~H"""
    <p data-wall-goal-finisher title={@text} style={["margin: 0; color: var(--ink-3);", note_style()]}>
      {@text}
      <span :if={@tile.owner_name} data-agent-owner>
        <span aria-hidden="true">·</span>
        <span class="sr-only">{gettext("Operator")}</span>
        {@tile.owner_name}
      </span>
    </p>
    """
  end

  defp finisher_text(%{finished_last_task: true}, name),
    do: gettext("Last task finished by %{name}", name: name)

  defp finisher_text(_tile, name), do: gettext("Last attempt by %{name}", name: name)

  attr :goal_target, :map, required: true, doc: "a `Kanban.Targets.goal_target/0`, or nil"
  attr :via, :string, required: true

  # What the task is for and who does the work. The line never wraps: beside a
  # target the via takes at most half of it, and the target gives way first.
  defp context_line(%{goal_target: nil, via: nil} = assigns), do: ~H""

  defp context_line(assigns) do
    ~H"""
    <p
      data-wall-tile-context
      style={[
        "display: flex; gap: 4px; min-width: 0; margin: 0;",
        "font-size: 11px; font-weight: 500; color: var(--ink-3);"
      ]}
    >
      <%= if @goal_target do %>
        <span data-wall-tile-goal style="flex: none;">
          {gettext("Goal %{identifier}", identifier: @goal_target.goal.identifier)}
        </span>
        <span aria-hidden="true">·</span>
        <span data-wall-tile-target style={["min-width: 0;", cut_style()]}>
          {gettext("Target %{name}", name: @goal_target.target.name)}
        </span>
      <% end %>
      <span :if={@goal_target && @via} aria-hidden="true">·</span>
      <span
        :if={@via}
        data-agent-via
        style={[
          if(@goal_target, do: "flex: none; max-width: 50%;", else: "min-width: 0;"),
          cut_style()
        ]}
      >
        {gettext("via %{name}", name: @via)}
      </span>
    </p>
    """
  end

  # The controls cover the strip, so its steps are named beside the full title.
  defp tooltip(%{title: title, steps: []}), do: title

  defp tooltip(%{title: title, steps: steps}),
    do: title <> "\n" <> StepTracker.strip_summary(steps)

  attr :tile, :map, required: true
  attr :selected?, :boolean, required: true
  attr :tooltip, :string, default: nil
  attr :task, :string, default: nil, doc: "the identifier of a task's tile"
  attr :heading, :string, default: nil, doc: "shown in place of an agent and its owner"
  attr :opener?, :boolean, default: true, doc: "whether the tile opens its agent's panel"
  attr :rest, :global
  slot :light, required: true, doc: "the pill at the right of the names"
  slot :inner_block, required: true
  slot :action, doc: "the button of a tile that needs the user"

  # The box, the agent and its owner, and the controls over them, which a task's
  # tile and a session's card share. A goal's tile has a heading for the agent and
  # no controls over it.
  defp card(assigns) do
    assigns = assign(assigns, :id, dom_id(assigns.tile))

    ~H"""
    <div
      id={@id}
      data-wall-tile
      data-selected={to_string(@selected?)}
      class="stride-screen"
      style={[
        "position: relative; min-width: 44px; min-height: 44px; padding: 14px;",
        "border: 1px solid var(--line); border-radius: 10px;",
        "background: var(--surface); color: var(--ink);",
        WallOpener.selected_style(@selected?)
      ]}
      {@rest}
    >
      <div id={"#{@id}-text"} style="display: flex; flex-direction: column; gap: 8px;">
        <header style="display: flex; align-items: flex-start; gap: 10px;">
          <div style="flex: 1; min-width: 0;">
            <div data-wall-tile-name style={[name_style(), "color: var(--ink);"]}>
              {@heading || @tile.name}
            </div>
            <div
              :if={!@heading && @tile.owner_name}
              data-agent-owner
              style={[note_style(), "color: var(--ink-3);"]}
            >
              <span class="sr-only">{gettext("Operator")}</span>
              {@tile.owner_name}
            </div>
          </div>
          {render_slot(@light)}
        </header>

        {render_slot(@inner_block)}
      </div>

      <WallOpener.opener
        :if={@opener?}
        id={@id}
        name={@tile.name}
        owner_key={@tile.owner_key}
        selected?={@selected?}
        describedby={"#{@id}-text"}
        title={@tooltip}
        task={@task}
      />
      <div :if={@action != []} style="margin-top: 10px;">{render_slot(@action)}</div>
    </div>
    """
  end

  # The signal light's shape, in the colours of a task in Doing or of a failure.
  defp pill_style do
    "display: inline-flex; align-items: center; flex-wrap: wrap; gap: 4px 5px; max-width: 100%; " <>
      "padding: 4px 8px; border-radius: 999px; font-size: 11px; font-weight: 600; "
  end

  defp doing_colors, do: "background: var(--st-doing-soft); color: var(--st-doing);"
  defp failed_colors, do: "background: var(--st-blocked-soft); color: var(--st-blocked);"

  defp title_style,
    do: "margin: 0; font-size: 13px; font-weight: 500; color: var(--ink-2); " <> cut_style()

  defp name_style do
    "font-size: 13px; font-weight: 600; " <> cut_style()
  end

  defp note_style do
    "font-size: 11px; font-weight: 500; " <> cut_style()
  end

  # One line, cut with an ellipsis; the text itself stays whole.
  defp cut_style, do: "white-space: nowrap; overflow: hidden; text-overflow: ellipsis;"
end
