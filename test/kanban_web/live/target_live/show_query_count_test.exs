defmodule KanbanWeb.TargetLive.ShowQueryCountTest do
  @moduledoc """
  Pins that the target page's Why this target is at risk section reads ONE
  target's rollup (`Kanban.Targets.DeliveryRollup.build_target/3`), never every
  target's (`build/2`). `build/2` runs a member-goal query for each visible
  target, so mounting the page with more visible targets around it would cost
  more queries; `build_target/3` reads only the one on the page, so the count
  stays the same however many other targets the viewer has.

  Not async — it attaches a global telemetry handler to the Repo query event, so
  concurrent tests' queries would otherwise pollute the count.
  """
  use KanbanWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ForecastsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Tasks

  setup [:register_and_log_in_user]

  setup %{user: user} do
    doing = user |> board_fixture() |> column_fixture(%{name: "Doing"})
    %{doing: doing}
  end

  test "Target page builds one target's rollup only", %{conn: conn, user: user, doing: doing} do
    target = target_with_stuck_agent(user, doing, "Launch", Date.add(Date.utc_today(), 20))

    mount = fn ->
      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")
      assert has_element?(view, "[data-target-risk-explainer]")
    end

    alone = count_queries(mount)

    for n <- 1..3 do
      target_with_stuck_agent(user, doing, "Other #{n}", Date.add(Date.utc_today(), 200))
    end

    with_others = count_queries(mount)

    assert with_others == alone,
           "mounting the target page cost #{alone} queries alone and #{with_others} " <>
             "with three more visible targets: the page must build only its own " <>
             "target's rollup (DeliveryRollup.build_target/3), never build/2"
  end

  # A target of `user` with one goal on `column`, a stuck agent on that goal
  # and a stored estimate, so it has everything build/2 would read per target.
  defp target_with_stuck_agent(user, column, name, target_date) do
    target = delivery_target_fixture(user, %{name: name, target_date: target_date})
    goal = task_fixture(column, %{type: :goal})
    {:ok, goal} = Tasks.update_task(goal, %{target_id: target.id})

    {:ok, _} =
      column
      |> task_fixture()
      |> Tasks.update_task(%{
        created_by_agent: "Ada",
        parent_id: goal.id,
        status: :in_progress,
        claimed_at: DateTime.add(DateTime.utc_now(), -90 * 60, :second)
      })

    target_forecast_fixture(target, Date.add(Date.utc_today(), 90))
    target
  end

  # Counts the Repo query telemetry events emitted while `fun` runs, from the
  # test process and the LiveView process alike.
  defp count_queries(fun) do
    ref = :counters.new(1, [])
    handler_id = "target-show-qc-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, _metadata, _config -> :counters.add(ref, 1, 1) end,
      nil
    )

    try do
      fun.()
    after
      :telemetry.detach(handler_id)
    end

    :counters.get(ref, 1)
  end
end
