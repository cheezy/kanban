defmodule KanbanWeb.LiveAgentPanel.Actions do
  @moduledoc """
  The action row of a current task card on `KanbanWeb.LiveAgentPanel` (Live
  Agent View design, Phase 13): Open task, Open goal and Release task, with the
  dialog that confirms a release.

  Release task shows only when the viewer owns the task's board and the task is
  one `Kanban.Tasks.release_task_as_owner/2` can release. That is a hint: the
  server decides again on `release_task`.

  `actions/1` sends `open_release`; `release_dialog/1` sends `cancel_release`
  and `release_task`. `KanbanWeb.AgentsLive.ReleaseActions` handles all three.
  A page renders `release_dialog/1` in the `:modals` slot of
  `KanbanWeb.Layouts.app/1` (D498).
  """
  use KanbanWeb, :html

  alias Kanban.Columns
  alias KanbanWeb.DelayedModal

  attr :card, :map, required: true, doc: "a card of `Kanban.Agents.LivePanel.build/3`"

  attr :owner_board_ids, :any,
    default: nil,
    doc: "a MapSet of the boards the viewer owns; nil offers no release"

  def actions(assigns) do
    assigns = assign(assigns, releasable: releasable?(assigns.card, assigns.owner_board_ids))

    ~H"""
    <div style="display: flex; gap: 8px; flex-wrap: wrap;">
      <.link
        navigate={task_path(@card.task)}
        data-live-panel-open="task"
        class={focus_class()}
        style={button_style()}
      >
        {gettext("Open task")}
      </.link>
      <.link
        :if={@card.goal}
        navigate={goal_path(@card.goal)}
        data-live-panel-open="goal"
        class={focus_class()}
        style={button_style()}
      >
        {gettext("Open goal")}
      </.link>
      <button
        :if={@releasable}
        type="button"
        id={"release-task-button-#{@card.task.id}"}
        data-live-panel-release={@card.task.identifier}
        phx-click={JS.push_focus() |> JS.push("open_release", value: %{id: @card.task.id})}
        class={["cursor-pointer", focus_class()]}
        style={button_style()}
      >
        {gettext("Release task")}
      </button>
    </div>
    """
  end

  attr :release, :map,
    required: true,
    doc: "the task to confirm: task_id, identifier, title, agent_name and opening"

  def release_dialog(assigns) do
    ~H"""
    <DelayedModal.delayed_modal
      id={"release-task-#{@release.task_id}"}
      opening={@release.opening}
      label={gettext("Release task")}
      show
      on_cancel={JS.push("cancel_release")}
      max_width="max-w-lg"
    >
      <div class="stride-screen flex flex-col gap-4" data-release-dialog={@release.identifier}>
        <h2 class="text-lg font-semibold text-base-content">{gettext("Release task")}</h2>

        <p class="text-sm text-base-content" style="overflow-wrap: anywhere;">
          <span class="font-mono">{@release.identifier}</span>
          <span data-release-title>{@release.title}</span>
        </p>
        <p
          class="text-sm"
          data-release-agent
          style="color: var(--ink-2); overflow-wrap: anywhere;"
        >
          {gettext("Agent: %{name}", name: @release.agent_name)}
        </p>
        <p class="text-sm" style="color: var(--ink-2);">
          {gettext("The task goes back to Ready and the agent is told to stop on its next signal.")}
        </p>

        <div class="flex justify-end gap-2 flex-wrap">
          <.button type="button" phx-click="cancel_release" data-release-cancel>
            {gettext("Cancel")}
          </.button>
          <.button
            type="button"
            class="btn btn-error"
            phx-click="release_task"
            phx-value-id={@release.task_id}
            phx-disable-with={gettext("Release task")}
            data-release-confirm
          >
            {gettext("Release task")}
          </.button>
        </div>
      </div>
    </DelayedModal.delayed_modal>
    """
  end

  @doc "The focus ring of the panel's links and buttons."
  def focus_class,
    do: "focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2"

  @doc "The look of the panel's outlined buttons."
  def button_style,
    do:
      "display: inline-flex; align-items: center; min-height: 34px; padding: 7px 12px; " <>
        "border: 1px solid var(--line); border-radius: 6px; background: var(--surface); " <>
        "font-size: 12.5px; font-weight: 500; color: var(--ink);"

  @doc "The page of a panel task."
  def task_path(task), do: ~p"/boards/#{task.board_id}/tasks/#{task.id}/edit"

  @doc "The page of a panel task's goal."
  def goal_path(goal), do: ~p"/boards/#{goal.board_id}/goals/#{goal.id}"

  # A task in Review, or one moved to Doing by hand, is refused by the server.
  defp releasable?(_card, nil), do: false

  defp releasable?(%{task: task}, owner_board_ids) do
    MapSet.member?(owner_board_ids, task.board_id) and task.status == :in_progress and
      task.claimed_at != nil and Columns.named?(%{name: task.column}, "Doing")
  end
end
