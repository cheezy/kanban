defmodule KanbanWeb.LiveAgentPanel.Actions do
  @moduledoc """
  The action row of a current task card on `KanbanWeb.LiveAgentPanel` (Live
  Agent View design, Phase 13): Open task, Open goal, Comment on task and
  Release task, with the dialog that holds a task's comment thread and the one
  that confirms a release.

  Comment on task shows on every current card to every viewer of the panel:
  `Kanban.Tasks.CommentPolicy` lets any board member comment, `:read_only`
  included, and `Kanban.Tasks` decides again on every write. The dialog mounts
  `KanbanWeb.TaskLive.CommentThreadComponent`; `comment_dialog/1` sends
  `keep_comment` and `discard_comment`, and its Close controls send the thread
  `request_close`. `KanbanWeb.AgentsLive.CommentActions` handles them.

  Release task shows only when the viewer owns the task's board and the task is
  one `Kanban.Tasks.release_task_as_owner/3` can release. That is a hint: the
  server decides again on `release_task`.

  `actions/1` sends `open_release`; `release_dialog/1` sends `cancel_release`
  and `release_task`. `KanbanWeb.AgentsLive.ReleaseActions` handles all three.
  A page renders `release_dialog/1` in the `:modals` slot of
  `KanbanWeb.Layouts.app/1` (D498).
  """
  use KanbanWeb, :html

  alias Kanban.Tasks.ClaimHolder
  alias KanbanWeb.DelayedModal
  alias KanbanWeb.TaskLive.CommentThreadComponent

  attr :card, :map, required: true, doc: "a card of `Kanban.Agents.LivePanel.build/3`"

  attr :owner_board_ids, :any,
    default: nil,
    doc: "a MapSet of the boards the viewer owns; nil offers no release"

  attr :commentable, :boolean,
    default: false,
    doc: "whether the card offers Comment on task; a replay of a past claim does not"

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
        :if={@commentable}
        type="button"
        id={"comment-task-button-#{@card.task.id}"}
        data-live-panel-comment={@card.task.identifier}
        phx-click={JS.push_focus() |> JS.push("open_comment", value: %{id: @card.task.id})}
        class={["cursor-pointer", focus_class()]}
        style={button_style()}
      >
        {gettext("Comment on task")}
      </button>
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
            phx-click={focus_page() |> JS.push("release_task")}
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

  # A release takes the button that opened the dialog away with its card, so the
  # focus goes to the wall's right column or to the agent's own page first. This is
  # WallOpener.focus_in_place/2 written out, since WallOpener calls this module.
  defp focus_page,
    do: JS.dispatch("stride:focus-in-place", to: "#wall-side, #agent-live-view")

  attr :comment, :map,
    required: true,
    doc: "the open thread: task_id, identifier, title, opening and confirming?"

  attr :current_scope, :any, required: true

  @doc """
  The dialog with a task's comment thread. Closing it asks the thread, which
  knows whether there is an unsaved draft; with one, the dialog asks before it
  discards it.
  """
  def comment_dialog(assigns) do
    thread_id = CommentThreadComponent.dom_id(:agent_panel, assigns.comment.task_id)
    assigns = assign(assigns, thread_id: thread_id, thread: "#" <> thread_id)

    ~H"""
    <DelayedModal.delayed_modal
      id={"comment-task-#{@comment.task_id}"}
      opening={@comment.opening}
      label={gettext("Comment on task")}
      show
      server_cancel
      on_cancel={JS.push("request_close", target: @thread)}
      max_width="max-w-2xl"
      padding="p-6 sm:p-10"
    >
      <div class="stride-screen flex flex-col gap-4" data-comment-dialog={@comment.identifier}>
        <h2 class="text-lg font-semibold text-base-content">{gettext("Comment on task")}</h2>

        <p class="text-sm text-base-content" style="overflow-wrap: anywhere;">
          <span class="font-mono">{@comment.identifier}</span>
          <span data-comment-title>{@comment.title}</span>
        </p>

        <div
          :if={@comment.confirming?}
          role="alert"
          data-comment-discard-prompt
          class="flex flex-col gap-3 rounded-lg p-3"
          style="border: 1px solid var(--line); background: var(--surface-sunken);"
        >
          <p class="text-sm" style="color: var(--ink);">
            {gettext("Discard your unsaved comment?")}
          </p>
          <div class="flex justify-end gap-2 flex-wrap">
            <%!-- The Close that asked sits below a thread that can be long, so
            the focus brings the question into view. --%>
            <.button
              type="button"
              phx-click={focus_draft(@thread) |> JS.push("keep_comment")}
              phx-mounted={JS.focus()}
              data-comment-keep
            >
              {gettext("Keep editing")}
            </.button>
            <.button
              type="button"
              class="btn btn-error"
              phx-click="discard_comment"
              data-comment-discard
            >
              {gettext("Discard")}
            </.button>
          </div>
        </div>

        <.live_component
          module={CommentThreadComponent}
          id={@thread_id}
          task_id={@comment.task_id}
          current_scope={@current_scope}
          opening={@comment.opening}
        />

        <div class="flex justify-end">
          <.button type="button" phx-click="request_close" phx-target={@thread} data-comment-close>
            {gettext("Close")}
          </.button>
        </div>
      </div>
    </DelayedModal.delayed_modal>
    """
  end

  # Keep editing goes away with its question. The focus goes to the text being
  # written, or to Close when only files are waiting.
  defp focus_draft(thread) do
    JS.focus(to: "[data-comment-close]")
    |> JS.focus(to: thread <> " textarea:not(:placeholder-shown)")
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
    MapSet.member?(owner_board_ids, task.board_id) and
      ClaimHolder.releasable?(task, task.column)
  end
end
