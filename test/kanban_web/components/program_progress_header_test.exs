defmodule KanbanWeb.ProgramProgressHeaderTest do
  @moduledoc """
  Contract tests for `KanbanWeb.ProgramProgressHeader.program_progress_header/1`,
  the hero on the Program detail page.
  """
  use KanbanWeb.ConnCase, async: true

  import Phoenix.Component
  import Phoenix.LiveViewTest

  alias Kanban.Programs.Program
  alias KanbanWeb.ProgramProgressHeader

  defp summary(overrides \\ %{}) do
    Map.merge(
      %{
        program: %Program{
          id: 7,
          name: "Platform 2027",
          target_date: ~D[2026-12-31],
          description: "Everything"
        },
        status: :on_track,
        completed: 3,
        total: 4,
        percentage: 75,
        estimated_completion_date: ~D[2026-12-15]
      },
      overrides
    )
  end

  defp render_header(summary, target_count \\ 2) do
    assigns = %{summary: summary, target_count: target_count}

    rendered_to_string(~H"""
    <ProgramProgressHeader.program_progress_header summary={@summary} target_count={@target_count} />
    """)
  end

  test "renders the name, description, due date, percentage, count and bar" do
    html = render_header(summary())

    assert html =~ "data-program-progress-header"
    assert html =~ "Platform 2027"
    assert html =~ "Everything"
    assert html =~ "Due."
    assert html =~ "75%"
    assert html =~ "3 of 4 complete"
    assert html =~ ~s(aria-valuenow="75")
    assert html =~ "2 targets"
    assert html =~ "Program progress"
  end

  test "an empty program renders 0% rather than dividing by zero" do
    html = render_header(summary(%{completed: 0, total: 0, percentage: 0}), 0)

    assert html =~ ~r/data-program-percentage[^>]*>\s*0%\s*</
    assert html =~ "0 targets"
  end

  test "a blank or missing description renders no blurb" do
    blank = %{summary().program | description: "   "}
    assert render_header(summary()) =~ "max-width: 720px"
    refute render_header(summary(%{program: blank})) =~ "max-width: 720px"

    missing = %{summary().program | description: nil}
    refute render_header(summary(%{program: missing})) =~ "max-width: 720px"
  end

  for {status, token, label} <- [
        {:complete, "done", "Complete"},
        {:on_track, "ready", "On-track"},
        {:at_risk, "doing", "At-risk"},
        {:missed, "blocked", "Missed"}
      ] do
    test "status #{status} renders the #{label} badge on --st-#{token}" do
      html = render_header(summary(%{status: unquote(status)}))

      assert html =~ ~s(data-program-status-badge="#{unquote(status)}")
      assert html =~ unquote(label)
      assert html =~ "var(--st-#{unquote(token)})"
    end
  end

  test "an estimate after the due date is marked slipped" do
    html = render_header(summary(%{estimated_completion_date: ~D[2027-02-01]}))

    assert html =~ ~s(data-estimate-slipped)
    assert html =~ "data-estimate-slip-chip"
    assert html =~ "Slipped"
  end

  test "an estimate on time shows no slip chip, and no estimate shows no Est." do
    refute render_header(summary()) =~ "data-estimate-slip-chip"
    assert render_header(summary()) =~ "Est."

    html = render_header(summary(%{estimated_completion_date: nil}))
    refute html =~ "data-program-estimate"
  end
end
