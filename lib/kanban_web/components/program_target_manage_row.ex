defmodule KanbanWeb.ProgramTargetManageRow do
  @moduledoc """
  Non-navigating row for one target on the Edit Program page.

  It shows the target's name and target date, or for a member the owner can
  no longer see (one whose `name` is `nil`, see
  `Kanban.Programs.list_removable_member_targets/2`) a placeholder and a
  dash, then either an action button
  (Add or Remove) or, for a target that cannot be added, a note naming the
  program that already holds it. It follows the layout and tokens of
  `KanbanWeb.TargetGoalManageRow`, which serves the same purpose for goals on
  the Edit Target page.

  Pure presentation: it loads no data, and a hidden button is never the
  gate. The event handler re-checks every action through `Kanban.Programs`.
  """
  use KanbanWeb, :html

  alias KanbanWeb.LocalTime

  @doc """
  Renders one target as a manage row.

  ## Attrs

    * `target` — a `Kanban.Targets.DeliveryTarget`. Required.
    * `event` — the `phx-click` event the action button emits, such as
      `"assign_target"` or `"unassign_target"`. When `nil`, no button is
      rendered and `note` is shown instead.
    * `label` — the action button's text, already translated.
    * `note` — text shown in place of the button, already translated.
  """
  attr :target, :map, required: true
  attr :event, :string, default: nil
  attr :label, :string, default: nil
  attr :note, :string, default: nil

  def program_target_manage_row(assigns) do
    ~H"""
    <div
      id={"program-target-manage-row-#{@target.id}"}
      data-program-target-manage-row
      style={[
        "display: grid; grid-template-columns: 1fr 120px auto;",
        "align-items: center; gap: 10px;",
        "padding: 6px 14px; border-bottom: 1px solid var(--line);"
      ]}
    >
      <span style={[
        "min-width: 0; font-size: 12.5px; font-weight: 500; color: var(--ink);",
        "overflow: hidden; text-overflow: ellipsis; white-space: nowrap;"
      ]}>
        <%= if @target.name do %>
          {@target.name}
        <% else %>
          <span data-hidden-target style="color: var(--ink-2); font-style: italic;">
            {gettext("A target you can no longer see")}
          </span>
        <% end %>
      </span>

      <span data-target-col="date" class="ident" style="font-size: 11px; color: var(--ink-2);">
        {if @target.target_date, do: LocalTime.format(@target.target_date, :date), else: "—"}
      </span>

      <span style="display: inline-flex; justify-content: flex-end;">
        <.button
          :if={@event}
          type="button"
          style="height: 1.5rem; min-height: 1.5rem; padding: 0 0.625rem; font-size: 0.6875rem;"
          phx-click={@event}
          phx-value-target_id={@target.id}
        >
          {@label}
        </.button>
        <span
          :if={is_nil(@event)}
          data-unavailable-note
          style="font-size: 11px; color: var(--ink-2); font-style: italic;"
        >
          {@note}
        </span>
      </span>
    </div>
    """
  end
end
