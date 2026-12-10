defmodule KanbanWeb.TargetDependencyRowTest do
  @moduledoc """
  Contract tests for `KanbanWeb.TargetDependencyRow`: the dependency row and
  the late-predecessor warning shared by the Edit Target and target pages.
  """
  use KanbanWeb.ConnCase, async: true

  import Phoenix.Component
  import Phoenix.LiveViewTest

  alias Kanban.Targets.DeliveryTarget
  alias KanbanWeb.TargetDependencyRow

  @target %DeliveryTarget{id: 42, name: "Billing Target", target_date: ~D[2026-12-31]}

  defp summary(overrides \\ %{}) do
    Map.merge(
      %{
        target: @target,
        status: :at_risk,
        completed: 1,
        total: 3,
        percentage: 33,
        estimated_completion_date: ~D[2027-01-15]
      },
      overrides
    )
  end

  defp render_row(attrs) do
    assigns = Map.merge(%{summary: nil, event: nil, label: nil, navigate: false}, attrs)

    rendered_to_string(~H"""
    <TargetDependencyRow.target_dependency_row
      target={@target}
      summary={@summary}
      event={@event}
      label={@label}
      navigate={@navigate}
    />
    """)
  end

  describe "target_dependency_row/1" do
    test "the dependency row renders name, status and estimate" do
      html = render_row(%{target: @target, summary: summary()})

      assert html =~ "Billing Target"
      assert html =~ ~s(data-target-id="42")
      assert html =~ ~s(data-target-status="at_risk")
      assert html =~ "At-risk"
      assert html =~ "data-estimated-date"
      assert html =~ "data-estimate-slipped"
      assert html =~ "data-estimate-slip-chip"
      assert html =~ "Due."
    end

    test "leaves out status and estimate without a summary" do
      html = render_row(%{target: @target})

      assert html =~ "Billing Target"
      refute html =~ "data-target-status"
      refute html =~ "data-estimated-date"
    end

    test "renders the action button only with an event and a label" do
      html = render_row(%{target: @target, event: "add_dependency", label: "Add"})

      assert html =~ ~s(phx-click="add_dependency")
      assert html =~ ~s(phx-value-target_id="42")
      assert html =~ "Add"

      refute render_row(%{target: @target, event: "add_dependency"}) =~ "<button"
      refute render_row(%{target: @target, label: "Add"}) =~ "<button"
    end

    test "links the name to the target page only when navigate is set" do
      assert render_row(%{target: @target, navigate: true}) =~ ~s(href="/targets/42")
      refute render_row(%{target: @target}) =~ ~s(href="/targets/42")
    end
  end

  describe "dependency_warning/1" do
    defp render_warning(late) do
      assigns = %{target: %DeliveryTarget{@target | id: 7, name: "Launch"}, late: late}

      rendered_to_string(~H"""
      <TargetDependencyRow.dependency_warning target={@target} late={@late} />
      """)
    end

    test "names each late predecessor and its estimate" do
      second = %DeliveryTarget{id: 43, name: "Search Target", target_date: ~D[2026-11-30]}
      html = render_warning([summary(), summary(%{target: second})])

      assert html =~ "data-dependency-warning"
      assert html =~ ~s(data-late-predecessor="42")
      assert html =~ ~s(data-late-predecessor="43")
      assert html =~ "Billing Target"
      assert html =~ "Search Target"
      assert html =~ "is estimated to finish"
    end

    test "renders nothing when no predecessor is late" do
      refute render_warning([]) =~ "data-dependency-warning"
    end
  end
end
