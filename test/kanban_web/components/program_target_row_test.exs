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

  describe "waits on (W3164)" do
    defp render_waiting(waiting_on, dependencies?) do
      assigns = %{entry: entry(), waiting_on: waiting_on, deps?: dependencies?}

      rendered_to_string(~H"""
      <ProgramTargetRow.program_target_row
        entry={@entry}
        waiting_on={@waiting_on}
        dependencies?={@deps?}
      />
      """)
    end

    defp estimate_cell(html) do
      html
      |> LazyHTML.from_fragment()
      |> LazyHTML.query(~s([data-target-col="estimate"] [data-target-waiting-on]))
      |> LazyHTML.text()
    end

    test "the program row shows the waits-on hint in the estimate cell" do
      html = render_waiting(%{target_id: 7, name: "Platform", estimate: ~D[2027-03-01]}, true)

      assert estimate_cell(html) =~ "Waits on Platform (est. Mar 1, 2027)"
      assert html =~ ~s|title="Waits on Platform (est. Mar 1, 2027)"|
    end

    test "the program row hides the name of an invisible predecessor" do
      html = render_waiting(%{target_id: nil, name: nil, estimate: ~D[2027-03-01]}, true)

      assert estimate_cell(html) =~ "Waits on another target (est. Mar 1, 2027)"
    end

    test "a long translated line is truncated in the cell and kept whole in the title" do
      name = "Plattformmigration der Abrechnungsdienste für alle Regionen"

      html =
        Gettext.with_locale(KanbanWeb.Gettext, "de", fn ->
          render_waiting(%{target_id: 7, name: name, estimate: ~D[2027-03-01]}, true)
        end)

      [title] =
        html
        |> LazyHTML.from_fragment()
        |> LazyHTML.query(~s([data-target-col="estimate"] [data-target-waiting-on]))
        |> LazyHTML.attribute("title")

      assert title =~ "Wartet auf #{name} (gesch."
      assert estimate_cell(html) =~ "Wartet auf #{name}"
      assert html =~ "max-width: 220px"
      assert html =~ "text-overflow: ellipsis"
      assert html =~ "white-space: nowrap"
    end

    test "nothing renders when waiting_on is nil or the flag is off" do
      refute render_waiting(nil, true) =~ "data-target-waiting-on"

      refute render_waiting(%{target_id: 7, name: "Platform", estimate: ~D[2027-03-01]}, false) =~
               "data-target-waiting-on"
    end
  end
end
