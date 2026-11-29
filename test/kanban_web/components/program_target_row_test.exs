defmodule KanbanWeb.ProgramTargetRowTest do
  @moduledoc """
  Contract tests for `KanbanWeb.ProgramTargetRow.program_target_row/1`, one
  member-target row on the Program detail page.
  """
  use KanbanWeb.ConnCase, async: true

  import Phoenix.Component
  import Phoenix.LiveViewTest

  alias Kanban.Targets.DeliveryTarget
  alias KanbanWeb.ProgramTargetRow

  defp entry(overrides \\ %{}) do
    Map.merge(
      %{
        target: %DeliveryTarget{id: 42, name: "Billing Target", target_date: ~D[2026-12-31]},
        status: :on_track,
        completed: 1,
        total: 3,
        percentage: 33,
        estimated_completion_date: ~D[2026-12-20]
      },
      overrides
    )
  end

  defp render_row(entry) do
    assigns = %{entry: entry}

    rendered_to_string(~H"""
    <ProgramTargetRow.program_target_row entry={@entry} />
    """)
  end

  test "links to the target and renders its name, dates and progress" do
    html = render_row(entry())

    assert html =~ ~s(href="/targets/42")
    assert html =~ ~s(data-target-id="42")
    assert html =~ "Billing Target"
    assert html =~ "Due."
    assert html =~ "Est."
    assert html =~ "1/3 (33%)"
    refute html =~ "data-target-archived"
    refute html =~ "data-estimate-slip-chip"
  end

  test "a target with no goals renders 0% rather than dividing by zero" do
    html = render_row(entry(%{completed: 0, total: 0, percentage: 0}))

    assert html =~ "0/0 (0%)"
  end

  for {status, token, label} <- [
        {:complete, "done", "Complete"},
        {:on_track, "ready", "On-track"},
        {:at_risk, "doing", "At-risk"},
        {:missed, "blocked", "Missed"}
      ] do
    test "status #{status} renders the #{label} badge on --st-#{token}" do
      html = render_row(entry(%{status: unquote(status)}))

      assert html =~ ~s(data-target-status="#{unquote(status)}")
      assert html =~ unquote(label)
      assert html =~ "var(--st-#{unquote(token)})"
    end
  end

  test "an estimate after the due date is marked slipped" do
    html = render_row(entry(%{estimated_completion_date: ~D[2027-01-15]}))

    assert html =~ "data-estimate-slip-chip"
    assert html =~ "Slipped"
  end

  test "no estimate renders no Est. date" do
    refute render_row(entry(%{estimated_completion_date: nil})) =~ "data-estimated-date"
  end

  test "an archived target shows the archived pill" do
    archived = %{entry().target | archived_at: ~U[2026-11-01 10:00:00Z]}

    assert render_row(entry(%{target: archived})) =~ "data-target-archived"
  end
end
