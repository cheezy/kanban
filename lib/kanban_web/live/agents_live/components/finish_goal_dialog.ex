defmodule KanbanWeb.AgentsLive.Components.FinishGoalDialog do
  @moduledoc """
  The dialog that confirms *Mark as finished* on a goal's tile (W3370). It says that
  Stride pushes nothing itself, since the step that failed is usually the push.

  It sends `cancel_finish_goal` and `finish_goal`, which
  `KanbanWeb.AgentsLive.FinishGoalActions` handles. Rendered in the `:modals` slot of
  `KanbanWeb.Layouts.app/1` (D498).

  The tile, and the button that opened the dialog, are gone once the goal is
  finished. So confirming first moves the keyboard focus to the wall's right column,
  where it stays; after a refusal the closing dialog gives it back to the button.
  """
  use KanbanWeb, :html

  alias KanbanWeb.DelayedModal
  alias KanbanWeb.WallOpener

  attr :goal, :map,
    required: true,
    doc: "the goal to confirm: id, identifier, title and opening"

  def finish_goal_dialog(assigns) do
    ~H"""
    <DelayedModal.delayed_modal
      id={"finish-goal-#{@goal.id}"}
      opening={@goal.opening}
      label={gettext("Mark as finished")}
      show
      on_cancel={JS.push("cancel_finish_goal")}
      max_width="max-w-lg"
      padding="p-6 sm:p-10"
    >
      <div class="stride-screen flex flex-col gap-4" data-finish-goal-dialog={@goal.identifier}>
        <h2 class="text-lg font-semibold text-base-content">{gettext("Mark as finished")}</h2>

        <p class="text-sm text-base-content" style="overflow-wrap: anywhere;">
          <span class="font-mono">{@goal.identifier}</span>
          <span data-finish-goal-title>{@goal.title}</span>
        </p>
        <p class="text-sm" data-finish-goal-note style="color: var(--ink-2);">
          {gettext(
            "Stride will not push anything itself. Check that the goal's work is pushed first."
          )}
        </p>
        <p class="text-sm" style="color: var(--ink-2);">
          {gettext("The goal moves to Done, and its record shows that you closed it.")}
        </p>

        <div class="flex justify-end gap-2 flex-wrap">
          <.button type="button" phx-click="cancel_finish_goal" data-finish-goal-cancel>
            {gettext("Cancel")}
          </.button>
          <.button
            type="button"
            variant="primary"
            phx-click={
              %JS{}
              |> WallOpener.focus_in_place("#wall-side")
              |> JS.push("finish_goal", value: %{id: @goal.id})
            }
            phx-disable-with={gettext("Mark as finished")}
            data-finish-goal-confirm
          >
            {gettext("Mark as finished")}
          </.button>
        </div>
      </div>
    </DelayedModal.delayed_modal>
    """
  end
end
