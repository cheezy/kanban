defmodule KanbanWeb.AgentsLive.Components.FinishedToday do
  @moduledoc """
  The Finished today card of the wall at `/agents`, below the idle strip:
  the tasks its Completed count counts, newest first, from
  `Kanban.Agents.finished_today/3`, which orders them.

  A row has the task's identifier and title, who completed it, the time from claim
  to completion and how it ended. A row completed by an agent links to the replay of
  that task. One completed by a person names the person, or says "A person" when
  the completion recorded nobody, and is no link: there is nothing to replay. A time
  or an ending that is not known is left out.

  It shows the newest `Kanban.Agents.FinishedToday.limit/0` rows, then a button that
  says how many more there are, which shows and hides them below itself. So the
  button keeps its place, and the focus, when it is pressed.

  Titles and names are text people or agents wrote, rendered through HEEx escaping
  only. A row and the button are 44px high for a finger, and compact from the md
  width up. The card is not a live region: it would announce every completion. Rows
  are keyed, so a new one sends only its own. Pure, no DB access.
  """
  use KanbanWeb, :html

  alias Kanban.Agents
  alias Kanban.Agents.FinishedToday
  alias KanbanWeb.AgentKey
  alias KanbanWeb.LiveAgentPanel.Actions
  alias KanbanWeb.StepTracker

  attr :rows, :list, required: true, doc: "`Kanban.Agents.finished_today/3`"
  attr :open?, :boolean, default: false, doc: "whether the rows past the first ones show"

  def finished_today(assigns) do
    {newest, rest} = Enum.split(assigns.rows, FinishedToday.limit())
    assigns = assign(assigns, newest: newest, rest: rest)

    ~H"""
    <section
      data-wall-finished-today
      aria-labelledby="wall-finished-today-title"
      class="stride-screen"
      style={[
        "background: var(--surface); border: 1px solid var(--line);",
        "border-radius: 10px; padding: 14px 16px;"
      ]}
    >
      <h2
        id="wall-finished-today-title"
        style="margin: 0 0 6px; font-size: 13px; font-weight: 600; color: var(--ink);"
      >
        {gettext("Finished today")}
      </h2>
      <p :if={@rows == []} data-finished-today-empty style={StepTracker.empty_style()}>
        {gettext("No task has been completed today.")}
      </p>
      <.rows :if={@newest != []} rows={@newest} />
      <button
        :if={@rest != []}
        id="wall-finished-today-toggle"
        type="button"
        phx-click="toggle_finished_today"
        aria-expanded={to_string(@open?)}
        aria-controls={@open? && "wall-finished-today-rest"}
        class={[height_class(), Actions.focus_class()]}
        style={[
          "display: flex; align-items: center; gap: 6px; max-width: 100%;",
          "padding: 0; border: 0; background: transparent; cursor: pointer;",
          "text-align: left; font-size: 12px; color: var(--ink-2);"
        ]}
      >
        <.icon
          name={if @open?, do: "hero-chevron-down", else: "hero-chevron-right"}
          class="size-3.5"
        />
        {ngettext(
          "Show %{count} more finished task",
          "Show %{count} more finished tasks",
          length(@rest)
        )}
      </button>
      <.rows :if={@open? and @rest != []} id="wall-finished-today-rest" rows={@rest} />
    </section>
    """
  end

  attr :rows, :list, required: true
  attr :rest, :global

  defp rows(assigns) do
    ~H"""
    <ul style="list-style: none; margin: 0; padding: 0; min-width: 0;" {@rest}>
      <.row :for={row <- @rows} :key={row.id} row={row} />
    </ul>
    """
  end

  attr :row, :map, required: true

  defp row(assigns) do
    ~H"""
    <li
      data-finished-task={@row.identifier}
      style={[
        "display: flex; flex-wrap: wrap; align-items: center; gap: 0 14px;",
        "min-width: 0; padding: 2px 0; font-size: 12px; overflow-wrap: anywhere;"
      ]}
    >
      <.link
        :if={@row.agent}
        navigate={replay_path(@row)}
        data-finished-replay
        class={["hover:underline", height_class(), Actions.focus_class()]}
        style={task_style()}
      >
        <.task row={@row} />
      </.link>
      <span :if={!@row.agent} class={height_class()} style={task_style()}>
        <.task row={@row} />
      </span>
      <span style={[
        "display: flex; flex-wrap: wrap; align-items: baseline; gap: 2px 10px;",
        "min-width: 0; padding: 2px 0; color: var(--ink-2);"
      ]}>
        <span data-finished-by style="min-width: 0;">
          <span class="sr-only">{gettext("Completed by")}</span>
          {completer(@row)}
        </span>
        <span
          :if={duration = StepTracker.duration(@row.duration_ms)}
          data-finished-duration
          style={["white-space: nowrap;", StepTracker.time_style()]}
        >
          <span class="sr-only">{gettext("Time from claim to completion")}</span>
          {duration}
        </span>
        <span :if={@row.ending} data-finished-ending={@row.ending}>{ending(@row.ending)}</span>
      </span>
    </li>
    """
  end

  attr :row, :map, required: true

  defp task(assigns) do
    ~H"""
    <span style="flex: none; font-family: var(--font-mono); font-size: 11px; color: var(--ink-2);">
      {@row.identifier}
    </span>
    <span style="min-width: 0; font-weight: 500;">{@row.title}</span>
    """
  end

  defp height_class, do: "min-h-11 md:min-h-6"

  defp task_style,
    do:
      "display: flex; flex: 1 1 260px; align-items: center; gap: 8px; min-width: 0; color: var(--ink);"

  defp replay_path(%{agent: agent, id: id}),
    do: ~p"/agents/live/#{AgentKey.encode(agent)}/tasks/#{id}"

  defp completer(%{agent: {name, _owner_key}}), do: name

  defp completer(%{person: person}),
    do: Agents.owner_label(person) || gettext("A person")

  defp ending(:approved), do: gettext("Approved")
  defp ending(:no_review), do: gettext("No review needed")
  defp ending(:waiting), do: gettext("Waiting for review")
end
