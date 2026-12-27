defmodule KanbanWeb.AgentsLive.Components.UpNext do
  @moduledoc """
  The Up next card of the wall at `/agents`, below Finished today: how many tasks are
  ready to start and the next ones in the order agents take them, then how many tasks
  in Ready cannot start yet and the first of those, each with the reason. The data is
  `Kanban.Agents.UpNext.read/2`'s.

  When tasks are ready and the page's Working number is 0, it says that no agent is
  working, so work that nobody takes does not look like no work.

  A row has the task's priority, identifier and title, and who it is assigned to. It
  links to the task's page, or for a viewer who may only read its board to the board
  searched for the task (`KanbanWeb.MyWorkLive.task_path/2`).

  Titles and names are text people or agents wrote, rendered through HEEx escaping
  only. A row is 44px high for a finger, and compact from the md width up. The card
  is not a live region: it would announce every change. Rows are keyed, so a new one
  sends only its own. Pure, no DB access.
  """
  use KanbanWeb, :html

  alias Kanban.Agents
  alias KanbanWeb.LiveAgentPanel.Actions
  alias KanbanWeb.MyWorkLive
  alias KanbanWeb.StepTracker
  alias KanbanWeb.TaskTokens
  alias KanbanWeb.TaskVisuals

  attr :up_next, :map, required: true, doc: "`Kanban.Agents.UpNext.read/2`"
  attr :working, :integer, required: true, doc: "the page's Working number"
  attr :boards, :list, required: true, doc: "the viewer's boards, with their access"

  def up_next(assigns) do
    assigns = assign(assigns, :boards, Map.new(assigns.boards, &{&1.id, &1}))

    ~H"""
    <section
      data-wall-up-next
      aria-labelledby="wall-up-next-title"
      class="stride-screen"
      style={[
        "background: var(--surface); border: 1px solid var(--line);",
        "border-radius: 10px; padding: 14px 16px;"
      ]}
    >
      <h2
        id="wall-up-next-title"
        style="margin: 0 0 6px; font-size: 13px; font-weight: 600; color: var(--ink);"
      >
        {gettext("Up next")}
      </h2>
      <p :if={@up_next.ready_count == 0} data-up-next-none style={StepTracker.empty_style()}>
        {none_ready(@up_next.blocked_count)}
      </p>
      <div :if={@up_next.ready_count > 0} data-up-next-ready>
        <p id="wall-up-next-ready" style={count_style()}>
          {ngettext(
            "%{count} task is ready to start",
            "%{count} tasks are ready to start",
            @up_next.ready_count
          )}
        </p>
        <p :if={@working == 0} data-up-next-nobody style={count_style()}>
          {gettext("No agent is working.")}
        </p>
        <.rows labelled_by="wall-up-next-ready" rows={@up_next.ready} boards={@boards} />
      </div>
      <div :if={@up_next.blocked_count > 0} data-up-next-blocked style="margin-top: 8px;">
        <p id="wall-up-next-blocked" style={count_style()}>
          {ngettext(
            "%{count} task in Ready cannot start yet",
            "%{count} tasks in Ready cannot start yet",
            @up_next.blocked_count
          )}
        </p>
        <.rows labelled_by="wall-up-next-blocked" rows={@up_next.blocked} boards={@boards} />
      </div>
    </section>
    """
  end

  attr :labelled_by, :string, required: true
  attr :rows, :list, required: true
  attr :boards, :map, required: true, doc: "by id"

  defp rows(assigns) do
    ~H"""
    <ul
      aria-labelledby={@labelled_by}
      style="list-style: none; margin: 0; padding: 0; min-width: 0;"
    >
      <.row :for={row <- @rows} :key={row.id} row={row} board={@boards[row.board_id]} />
    </ul>
    """
  end

  attr :row, :map, required: true
  attr :board, :map, required: true, doc: "nil once the viewer has lost the board"

  defp row(assigns) do
    ~H"""
    <li
      data-up-next-task={@row.identifier}
      style={[
        "display: flex; flex-wrap: wrap; align-items: center; gap: 0 14px;",
        "min-width: 0; padding: 2px 0; font-size: 12px; overflow-wrap: anywhere;"
      ]}
    >
      <.link
        :if={@board}
        navigate={MyWorkLive.task_path(@board, @row)}
        class={["hover:underline", height_class(), Actions.focus_class()]}
        style={task_style()}
      >
        <.task row={@row} />
      </.link>
      <span :if={!@board} class={height_class()} style={task_style()}><.task row={@row} /></span>
      <span style={[
        "display: flex; flex-wrap: wrap; align-items: baseline; gap: 2px 10px;",
        "min-width: 0; padding: 2px 0; color: var(--ink-2);"
      ]}>
        <span
          data-up-next-priority
          style="display: inline-flex; align-items: center; gap: 6px; white-space: nowrap;"
        >
          <TaskVisuals.priority_dot priority={@row.priority} />
          {TaskTokens.priority_label(@row.priority)}
        </span>
        <span
          :if={name = Agents.owner_label(@row.assigned_to)}
          data-up-next-assignee
          style="min-width: 0;"
        >
          {gettext("Assigned to %{name}", name: name)}
        </span>
        <span :for={reason <- reasons(@row)} data-up-next-reason style="min-width: 0;">
          {reason(reason)}
        </span>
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
      "display: flex; flex: 1 1 260px; align-items: center; gap: 8px; min-width: 0; " <>
        "color: var(--ink);"

  defp count_style, do: "margin: 0; font-size: 12px; color: var(--ink-2);"

  defp none_ready(0), do: gettext("Nothing is ready to start.")
  defp none_ready(_blocked), do: gettext("No task can start yet.")

  defp reasons(%{reason: reason} = row), do: [reason | Map.get(row, :also, [])]
  defp reasons(_ready_row), do: []

  defp reason({:waiting_for_archived, task}),
    do: gettext("Waiting for %{task}, which is archived", task: label(task))

  defp reason({:waiting_for, task}), do: gettext("Waiting for %{task}", task: label(task))

  defp reason(:waiting_for_missing),
    do: gettext("Waiting for a task that is no longer on the board")

  defp reason(:blocked), do: gettext("Marked as blocked")
  defp reason(:in_progress), do: gettext("Marked as in progress")
  defp reason(:completed), do: gettext("Marked as completed")

  defp reason({:shares_files, task}),
    do: gettext("Shares files with %{task}, which is in progress", task: label(task))

  defp label(task), do: "#{task.identifier} #{task.title}"
end
