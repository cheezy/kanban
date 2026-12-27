defmodule KanbanWeb.LiveAgentPanel do
  @moduledoc """
  The live agent panel (Live Agent View design, section 7): who an agent is
  and when it last reported, a card for each task it holds with that task's
  steps, hooks and activity, what it finished earlier today, and the agent as
  the iPhone and Android apps see it.

  It renders the map `Kanban.Agents.LivePanel.build/3` returned for the
  viewer's scope and reads nothing itself, so it shows nothing that read left
  out. The same component serves `/agents`, beside the wall, and the full page;
  only the wall passes `show_live_link`, and it leaves the apps section out with
  `show_apps`.

  The header shows how many tasks the agent completed today and in the last 7 days
  and its success rate, once any of its tasks has been reviewed. It shows the agent's signal light (`KanbanWeb.SignalLight`, without
  an age: the "Last signal" pill beside it carries the time), and a "Stuck"
  pill only for an agent stuck with no signal (`Kanban.Agents.Agent.legacy_stuck?/1`,
  an older plugin): a stuck agent with a signal reads as its light. The Failed
  marker hides when the light already says Failed. The header also holds the
  Follow toggle (`KanbanWeb.LiveAgentPanel.FollowToggle`).

  The "As the apps see it" section (`KanbanWeb.LiveAgentPanel.AppsSection`) is
  collapsed unless `expanded_sections` holds `"apps"`. Its heading sends
  `on_toggle` with `phx-value-section` `"apps"`, and the LiveView loads
  `apps_view` only while the section is expanded (W3175).

  Each page passes its timer as `tick`. A tick that changes nothing in the panel
  leaves its map equal, and LiveView would then not render the panel again: the
  new timer makes it, so the ages move on. The card of a task whose agent waits
  for its user has the light and the line of `KanbanWeb.UserWaitLine`.
  """
  use KanbanWeb, :html

  import KanbanWeb.LiveAgentPanel.Actions,
    only: [button_style: 0, focus_class: 0, goal_path: 1, task_path: 1]

  alias Kanban.Agents.Agent
  alias KanbanWeb.ActivityLog
  alias KanbanWeb.AgentHookOutcome
  alias KanbanWeb.AgentKey
  alias KanbanWeb.Avatar
  alias KanbanWeb.AvatarPalette
  alias KanbanWeb.HooksList
  alias KanbanWeb.LiveAgentPanel.Actions
  alias KanbanWeb.LiveAgentPanel.AppsSection
  alias KanbanWeb.LiveAgentPanel.FollowToggle
  alias KanbanWeb.SignalLight
  alias KanbanWeb.StepTracker
  alias KanbanWeb.TaskTokens
  alias KanbanWeb.TimeAgo
  alias KanbanWeb.UserWaitLine

  @minute 60
  @hour 60 * @minute
  @day 24 * @hour

  @doc "Renders the panel for one agent."
  attr :panel, :map, required: true, doc: "the map of `Kanban.Agents.LivePanel.build/3`"
  attr :now, :any, default: nil, doc: "the moment ages are counted to; the current time if nil"
  attr :tick, :any, default: nil, doc: "changes on every tick, so the ages are counted again"
  attr :show_live_link, :boolean, default: false, doc: "whether to link to the full page"
  attr :show_apps, :boolean, default: true, doc: "whether it has the apps section"
  attr :expanded_sections, :any, default: nil, doc: "a MapSet of expanded sections, or nil"
  attr :on_toggle, :string, default: nil, doc: "the event the apps section's heading sends"
  attr :apps_view, :any, default: nil, doc: "the result of `KanbanWeb.AgentsLive.AppsView.load/3`"

  attr :owner_board_ids, :any,
    default: nil,
    doc: "the boards the viewer owns, as a MapSet: their tasks offer Release task"

  def live_agent_panel(assigns) do
    assigns =
      assign(assigns,
        now: assigns.now || DateTime.utc_now(),
        apps_expanded: expanded?(assigns.expanded_sections, "apps")
      )

    ~H"""
    <section
      class="stride-screen"
      data-live-agent-panel
      aria-label={@panel.header.name}
      style="display: flex; flex-direction: column; gap: 16px; min-width: 0;"
    >
      <.panel_header
        header={@panel.header}
        following={@panel.following}
        held={length(@panel.cards)}
        now={@now}
        show_live_link={@show_live_link}
      />

      <.task_section
        :for={card <- @panel.cards}
        :key={card.task.id}
        card={card}
        now={@now}
        owner_board_ids={@owner_board_ids}
        commentable
      />

      <.no_task :if={@panel.cards == []} last={@panel.last_completed} now={@now} />

      <.earlier_today
        :if={@panel.earlier_today != []}
        tasks={@panel.earlier_today}
        header={@panel.header}
      />

      <div
        :if={@show_apps}
        data-live-panel-apps
        style={[box(), "display: flex; flex-direction: column; gap: 10px;"]}
      >
        <.apps_heading expanded={@apps_expanded} on_toggle={@on_toggle} />
        <AppsSection.body :if={@apps_expanded} apps_view={@apps_view} />
      </div>
    </section>
    """
  end

  attr :header, :map, required: true
  attr :following, :boolean, required: true
  attr :held, :integer, required: true
  attr :now, :any, required: true
  attr :show_live_link, :boolean, required: true

  defp panel_header(assigns) do
    ~H"""
    <header style="display: flex; align-items: center; gap: 12px; flex-wrap: wrap;">
      <span aria-hidden="true" style="display: inline-flex;">
        <Avatar.avatar
          kind={:agent}
          name={@header.name}
          palette={AvatarPalette.for_agent(@header.name)}
          size={34}
        />
      </span>
      <div style="min-width: 0;">
        <h2 style="margin: 0; font-size: 18px; font-weight: 600; letter-spacing: -0.015em; color: var(--ink); overflow-wrap: anywhere;">
          {@header.name}
        </h2>
        <p
          data-live-panel-about
          style="margin: 0; font-size: 11.5px; color: var(--ink-3); overflow-wrap: anywhere;"
        >
          {about(@header, @held)}
        </p>
        <p
          data-live-panel-totals
          style="margin: 0; font-size: 11.5px; color: var(--ink-3); overflow-wrap: anywhere;"
        >
          {totals(@header)}
        </p>
      </div>
      <span
        :if={@header.last_signal_at}
        data-live-panel-signal
        style={pill("ink-2", "surface-sunken")}
      >
        {gettext("Last signal")} <.moment at={@header.last_signal_at} now={@now} />
      </span>
      <SignalLight.signal_light state={Map.get(@header, :signal)} />
      <span
        :if={Agent.legacy_stuck?(@header)}
        data-live-panel-stuck
        style={pill("st-blocked", "st-blocked-soft")}
      >
        {gettext("Stuck")}
      </span>
      <AgentHookOutcome.failed_marker :if={Agent.failed_marker?(@header)} />
      <div style="display: flex; align-items: flex-start; gap: 8px; flex-wrap: wrap; margin-left: auto; min-width: 0;">
        <FollowToggle.follow_toggle name={@header.name} following={@following} />
        <.link
          :if={@show_live_link}
          navigate={live_path(@header)}
          data-live-panel-link
          class={focus_class()}
          style={button_style()}
        >
          {gettext("Open details")}
        </.link>
      </div>
    </header>
    """
  end

  @doc """
  Renders one task of the agent: its card, then its own steps, hooks and
  activity. The panel shows one for each held task, and the replay page
  (`KanbanWeb.AgentsLive.Live`) shows the card of
  `Kanban.Agents.LivePanel.replay/4` with it. It sends no event of its own;
  with `owner_board_ids` its card offers Release task and with `commentable`
  Comment on task (`KanbanWeb.LiveAgentPanel.Actions`), neither of which the
  replay page passes.

  `level` is the heading level of the task's title, and its parts have the next
  one. In the panel the title is under the agent's name, on the replay page it is
  right under the page's own heading.
  """
  attr :card, :map, required: true
  attr :now, :any, required: true
  attr :owner_board_ids, :any, default: nil
  attr :commentable, :boolean, default: false
  attr :level, :integer, default: 3, values: [2, 3], doc: "the title's heading level"

  def task_section(assigns) do
    ~H"""
    <section
      data-live-panel-task={@card.task.identifier}
      aria-label={"#{@card.task.identifier} #{@card.task.title}"}
      style="display: flex; flex-direction: column; gap: 16px; min-width: 0;"
    >
      <.task_card
        card={@card}
        now={@now}
        owner_board_ids={@owner_board_ids}
        commentable={@commentable}
        level={@level}
      />

      <.part label={gettext("Steps")} name="steps" level={@level + 1}>
        <StepTracker.step_tracker
          steps={@card.steps}
          needs_review={@card.task.needs_review}
          now={@now}
        />
      </.part>

      <div style="display: flex; flex-wrap: wrap; align-items: flex-start; gap: 16px;">
        <.part
          label={gettext("Hooks")}
          name="hooks"
          level={@level + 1}
          style="flex: 1 1 min(420px, 100%);"
        >
          <HooksList.hooks_list runs={@card.hooks} now={@now} />
        </.part>
        <.part
          label={gettext("Activity")}
          name="log"
          level={@level + 1}
          style="flex: 1.3 1 min(480px, 100%);"
        >
          <ActivityLog.activity_log events={@card.log} />
        </.part>
      </div>
    </section>
    """
  end

  attr :card, :map, required: true
  attr :now, :any, required: true
  attr :owner_board_ids, :any, required: true
  attr :commentable, :boolean, required: true
  attr :level, :integer, required: true

  defp task_card(assigns) do
    ~H"""
    <div data-live-panel-card style={[box(), "display: flex; flex-direction: column; gap: 10px;"]}>
      <div style="display: flex; align-items: baseline; justify-content: space-between; gap: 8px; flex-wrap: wrap;">
        <.link
          navigate={task_path(@card.task)}
          data-live-panel-task-link
          class={["hover:underline", focus_class()]}
          style="display: inline-flex; align-items: baseline; gap: 8px; min-width: 0;"
        >
          <span style="font-family: var(--font-mono); font-size: 12px; color: var(--ink-3);">
            {@card.task.identifier}
          </span>
          <.dynamic_tag
            tag_name={"h#{@level}"}
            style="margin: 0; font-size: 15px; font-weight: 600; color: var(--ink); overflow-wrap: anywhere;"
          >
            {@card.task.title}
          </.dynamic_tag>
        </.link>
        <div
          :if={@card.goal}
          style="display: flex; align-items: baseline; gap: 6px; flex-wrap: wrap; font-size: 12px; color: var(--ink-2);"
        >
          <span>
            {gettext("Goal")}
            <.link
              navigate={goal_path(@card.goal)}
              data-live-panel-goal
              title={@card.goal.title}
              class={["hover:underline", focus_class()]}
            >{@card.goal.identifier}</.link>
          </span>
          <span :if={@card.target}>
            <span aria-hidden="true">·</span>
            {gettext("Target")}
            <.link
              navigate={~p"/targets/#{@card.target.id}"}
              data-live-panel-target
              class={["hover:underline", focus_class()]}
            >{@card.target.name}</.link>
            <.target_badge status={@card.target.status} />
          </span>
        </div>
      </div>

      <UserWaitLine.line wait={@card.user_wait} now={@now} light? />

      <p data-live-panel-facts style="margin: 0; font-size: 12px; color: var(--ink-3);">
        <span :for={{fact, index} <- @card |> facts() |> Enum.with_index()} :key={fact}>
          <span :if={index > 0} aria-hidden="true">·</span>
          <.fact name={fact} card={@card} now={@now} />
        </span>
      </p>

      <Actions.actions card={@card} owner_board_ids={@owner_board_ids} commentable={@commentable} />
    </div>
    """
  end

  # What the card's line says of a task, in order, leaving out what it has no
  # value for. A task waiting for review keeps the claim it was completed
  # under, whose expiry no longer means anything.
  defp facts(%{task: task} = card) do
    Enum.filter([:claimed, :waiting, :expiry, :complexity, :key_files, :via], fn
      :claimed -> task.claimed_at != nil
      :waiting -> card.waiting_since != nil
      :expiry -> task.claim_expires_at != nil and card.waiting_since == nil
      :complexity -> TaskTokens.complexity_word(task.complexity) != ""
      :key_files -> true
      :via -> card.via != nil
    end)
  end

  attr :name, :atom, required: true
  attr :card, :map, required: true
  attr :now, :any, required: true

  defp fact(%{name: :claimed} = assigns) do
    ~H"""
    <span data-live-panel-claimed>
      {gettext("Claimed")} <.moment at={@card.task.claimed_at} now={@now} />
    </span>
    """
  end

  defp fact(%{name: :waiting} = assigns) do
    ~H"""
    <span data-live-panel-waiting>
      {gettext("Waiting for review")} <.moment at={@card.waiting_since} now={@now} />
    </span>
    """
  end

  defp fact(%{name: :expiry} = assigns) do
    ~H"""
    <span data-live-panel-expiry>{expiry(@card.task.claim_expires_at, @now)}</span>
    """
  end

  defp fact(%{name: :complexity} = assigns) do
    ~H"""
    <span data-live-panel-complexity>{TaskTokens.complexity_word(@card.task.complexity)}</span>
    """
  end

  defp fact(%{name: :key_files} = assigns) do
    ~H"""
    <span data-live-panel-key-files>
      {ngettext("%{count} key file", "%{count} key files", @card.task.key_file_count)}
    </span>
    """
  end

  defp fact(%{name: :via} = assigns) do
    ~H"""
    <span data-live-panel-via>{gettext("via %{name}", name: @card.via)}</span>
    """
  end

  attr :at, DateTime, required: true
  attr :now, DateTime, required: true

  # A time with its age, with the date too once it is a day old.
  defp moment(assigns) do
    ~H"""
    <.local_time value={@at} style={time_style(@at, @now)} />
    <span data-age>({TimeAgo.format_age(@at, :fine, @now)})</span>
    """
  end

  attr :status, :atom, required: true

  defp target_badge(assigns) do
    {token, label} = status_badge(assigns.status)
    assigns = assign(assigns, token: token, label: label)

    ~H"""
    <span
      data-live-panel-target-status={@status}
      style={[
        "display: inline-block; padding: 1px 7px; border: 1px solid var(--line); border-radius: 999px;",
        "font-size: 10.5px; font-weight: 600; white-space: nowrap;",
        "color: var(--st-#{@token}); background: var(--st-#{@token}-soft);"
      ]}
    >{@label}</span>
    """
  end

  # The labels and tones of `KanbanWeb.TargetProgressHeader`, so a target reads
  # the same here as on its own page.
  defp status_badge(:complete), do: {"done", gettext("Complete")}
  defp status_badge(:on_track), do: {"ready", gettext("On-track")}
  defp status_badge(:at_risk), do: {"doing", gettext("At-risk")}
  defp status_badge(:missed), do: {"blocked", gettext("Missed")}

  attr :label, :string, required: true
  attr :name, :string, required: true
  attr :level, :integer, required: true
  attr :style, :string, default: ""
  slot :inner_block, required: true

  # One labelled panel under the task card.
  defp part(assigns) do
    ~H"""
    <div
      data-live-panel-part={@name}
      style={[
        box(),
        "display: flex; flex-direction: column; gap: 10px; min-width: 0;",
        @style
      ]}
    >
      <.dynamic_tag tag_name={"h#{@level}"} style={label_style()}>{@label}</.dynamic_tag>
      {render_slot(@inner_block)}
    </div>
    """
  end

  attr :last, :map, default: nil
  attr :now, :any, required: true

  defp no_task(assigns) do
    ~H"""
    <div data-live-panel-no-task style={box()}>
      <h3 style="margin: 0; font-size: 15px; font-weight: 600; color: var(--ink);">
        {gettext("Not working on a task")}
      </h3>
      <p
        :if={@last}
        data-live-panel-last
        style="margin: 6px 0 0; font-size: 12px; color: var(--ink-2); overflow-wrap: anywhere;"
      >
        {gettext("Last completed:")}
        <span style="font-family: var(--font-mono);">{@last.identifier}</span>
        {@last.title} <span aria-hidden="true">·</span>
        <.moment at={@last.completed_at} now={@now} />
      </p>
    </div>
    """
  end

  attr :tasks, :list, required: true
  attr :header, :map, required: true

  defp earlier_today(assigns) do
    ~H"""
    <div data-live-panel-earlier style={[box(), "font-size: 12px; color: var(--ink-2);"]}>
      <h3 style={label_style()}>{gettext("Earlier today")}</h3>
      <ul style="list-style: none; margin: 8px 0 0; padding: 0; display: flex; flex-wrap: wrap; gap: 4px 16px;">
        <li :for={task <- @tasks} :key={task.id} data-live-panel-earlier-task>
          <.link
            navigate={replay_path(@header, task)}
            title={task.title}
            class={["underline", focus_class()]}
            style="font-family: var(--font-mono); color: var(--ink);"
          >{task.identifier}</.link>
          {pgettext("earlier task", "done")}
          <.local_time value={task.completed_at} style={:time} /><span
            :if={spent(task.time_spent_minutes)}
            data-spent
          >, {spent(task.time_spent_minutes)}</span>
        </li>
      </ul>
    </div>
    """
  end

  attr :expanded, :boolean, required: true
  attr :on_toggle, :string, required: true

  defp apps_heading(assigns) do
    ~H"""
    <h3 style="margin: 0;">
      <button
        type="button"
        phx-click={@on_toggle}
        phx-value-section="apps"
        data-live-panel-section-toggle="apps"
        aria-expanded={to_string(@expanded)}
        class={focus_class()}
        style={[
          "display: flex; align-items: center; gap: 6px; width: 100%; min-height: 24px; padding: 0;",
          "border: 0; background: transparent; cursor: pointer; text-align: left;",
          "font-size: 13px; font-weight: 600; color: var(--ink);"
        ]}
      >
        <.icon
          name={if @expanded, do: "hero-chevron-down", else: "hero-chevron-right"}
          class="size-3.5"
        />
        {gettext("As the apps see it")}
      </button>
    </h3>
    """
  end

  defp about(header, held) do
    [owner(header.owner), plugin(header), held(held)]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" · ")
  end

  # The agent's own numbers. An agent none of whose tasks has been
  # reviewed has no success rate, which is not a rate of 0%.
  defp totals(%{today: today, last_7d: last_7d, success_rate: rate}) do
    [
      gettext("Completed today: %{count}", count: today),
      gettext("Last 7 days: %{count}", count: last_7d),
      rate && gettext("Success rate: %{percent}%", percent: round(rate * 100))
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" · ")
  end

  defp owner(%{name: name}) when is_binary(name) and name != "",
    do: gettext("owner %{name}", name: name)

  defp owner(%{email: email}) when is_binary(email) and email != "",
    do: gettext("owner %{name}", name: email)

  defp owner(_none), do: nil

  defp plugin(%{plugin: nil}), do: nil
  defp plugin(%{plugin: plugin, plugin_version: nil}), do: gettext("plugin %{name}", name: plugin)

  defp plugin(%{plugin: plugin, plugin_version: version}),
    do: gettext("plugin %{name}", name: "#{plugin} #{version}")

  defp held(0), do: nil
  defp held(count), do: ngettext("%{count} task held", "%{count} tasks held", count)

  # How long the claim has left, or how long ago it ran out: an agent keeps
  # showing a task whose claim has expired for as long as it holds it.
  defp expiry(expires_at, now) do
    left = DateTime.diff(expires_at, now)

    if left > 0,
      do: expires_in(left),
      else: gettext("claim expired %{age}", age: TimeAgo.format_age(expires_at, :coarse, now))
  end

  defp expires_in(left) when left < @minute, do: gettext("claim expires in under a minute")

  defp expires_in(left) when left < @hour,
    do: gettext("claim expires in %{minutes}m", minutes: div(left, @minute))

  defp expires_in(left) do
    gettext("claim expires in %{hours}h %{minutes}m",
      hours: div(left, @hour),
      minutes: left |> rem(@hour) |> div(@minute)
    )
  end

  defp spent(minutes) when is_integer(minutes) and minutes >= 60,
    do: gettext("%{h}h %{m}m", h: div(minutes, 60), m: rem(minutes, 60))

  defp spent(minutes) when is_integer(minutes) and minutes > 0,
    do: gettext("%{m}m", m: minutes)

  defp spent(_none), do: nil

  defp time_style(at, now),
    do: if(DateTime.diff(now, at) < @day, do: :time, else: :short_datetime)

  defp expanded?(nil, _section), do: false
  defp expanded?(%MapSet{} = sections, section), do: MapSet.member?(sections, section)

  defp live_path(header), do: ~p"/agents/live/#{agent_key(header)}"
  defp replay_path(header, task), do: ~p"/agents/live/#{agent_key(header)}/tasks/#{task.id}"
  defp agent_key(header), do: AgentKey.encode({header.name, header.owner_key})

  defp box,
    do:
      "padding: 16px 18px; background: var(--surface); " <>
        "border: 1px solid var(--line); border-radius: 10px;"

  defp label_style,
    do:
      "margin: 0; font-family: var(--font-mono); font-size: 10.5px; font-weight: 500; " <>
        "text-transform: uppercase; letter-spacing: 0.06em; color: var(--ink-3);"

  defp pill(ink, background),
    do:
      "padding: 4px 10px; border: 1px solid var(--line); border-radius: 999px; " <>
        "font-size: 11.5px; font-weight: 600; " <>
        "color: var(--#{ink}); background: var(--#{background});"
end
