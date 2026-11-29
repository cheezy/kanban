defmodule KanbanWeb.ProgramTargetManageRowTest do
  @moduledoc """
  Contract tests for `KanbanWeb.ProgramTargetManageRow.program_target_manage_row/1`,
  the target row on the Edit Program page: an action button when an event is
  given, and a note in its place when not.
  """
  use KanbanWeb.ConnCase, async: true

  import Phoenix.Component
  import Phoenix.LiveViewTest

  alias Kanban.Targets.DeliveryTarget
  alias KanbanWeb.ProgramTargetManageRow

  defp target, do: %DeliveryTarget{id: 7, name: "Checkout Revamp", target_date: ~D[2027-02-15]}

  test "renders the name, date and an action button carrying the target id" do
    assigns = %{target: target()}

    html =
      rendered_to_string(~H"""
      <ProgramTargetManageRow.program_target_manage_row
        target={@target}
        event="assign_target"
        label="Add"
      />
      """)

    assert html =~ ~s(id="program-target-manage-row-7")
    assert html =~ "Checkout Revamp"
    assert html =~ "February 15, 2027"
    assert html =~ ~s(phx-click="assign_target")
    assert html =~ ~s(phx-value-target_id="7")
    assert html =~ "Add"
    refute html =~ "data-unavailable-note"
  end

  test "renders the note and no button when no event is given" do
    assigns = %{target: target()}

    html =
      rendered_to_string(~H"""
      <ProgramTargetManageRow.program_target_manage_row target={@target} note="In Other" />
      """)

    assert html =~ "data-unavailable-note"
    assert html =~ "In Other"
    refute html =~ "<button"
  end
end
