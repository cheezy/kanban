defmodule Kanban.Agents.FinishedTodayTest do
  @moduledoc """
  The wall's Finished today list (W3361), as `Kanban.Agents.finished_today/3` makes it
  from loaded tasks, and the rule for completed today that it shares with the Completed
  count (`Kanban.Agents.Metrics.completed_today/3`).
  """
  use ExUnit.Case, async: true

  alias Kanban.Agents
  alias Kanban.Agents.FinishedToday
  alias Kanban.Agents.Metrics
  alias Kanban.Timezone

  # The viewer's day starts at 05:00 UTC.
  @today ~D[2026-12-24]
  @zone "America/New_York"
  @noon ~U[2026-12-24 17:00:00Z]

  defp task(id, attrs \\ []) do
    Map.merge(
      %{
        id: id,
        identifier: "W#{id}",
        title: "Task #{id}",
        claimed_at: DateTime.add(@noon, -90, :second),
        completed_at: @noon,
        completed_by_agent: "Claude",
        completed_by: %{id: 7, name: "Ada", email: "ada@example.com"},
        needs_review: false,
        review_status: nil,
        reviewed_at: nil,
        inserted_at: ~N[2026-12-24 12:00:00],
        archived_at: nil,
        time_spent_minutes: 999
      },
      Map.new(attrs)
    )
  end

  defp finished(tasks), do: Agents.finished_today(tasks, @zone, @today)
  defp ids(tasks), do: tasks |> finished() |> Enum.map(& &1.id)

  defp only(attrs) do
    [row] = finished([task(1, attrs)])
    row
  end

  test "Finished today lists the tasks completed today, newest first" do
    tasks = [
      task(1, completed_at: DateTime.add(@noon, -60)),
      task(2, completed_at: DateTime.add(@noon, 60)),
      task(3, completed_at: DateTime.add(@noon, -2, :day)),
      task(4, completed_at: nil),
      # Two at one time: the higher id first.
      task(5),
      task(6)
    ]

    assert ids(tasks) == [2, 6, 5, 1]
    assert ids(Enum.reverse(tasks)) == [2, 6, 5, 1]
    assert %{identifier: "W1", title: "Task 1"} = only([])
  end

  # Edge case: the viewer's midnight.
  test "A task completed just before the viewer's midnight is not in today's list and one just after is" do
    before = task(1, completed_at: ~U[2026-12-24 04:59:59Z])
    at = task(2, completed_at: ~U[2026-12-24 05:00:00Z])
    last = task(3, completed_at: ~U[2026-12-25 04:59:59Z])
    next = task(4, completed_at: ~U[2026-12-25 05:00:00Z])

    assert ids([before, at, last, next]) == [3, 2]
  end

  # Edge case: nothing completed today.
  test "With nothing completed today the list is empty" do
    assert finished([]) == []
    assert finished([task(1, completed_at: nil)]) == []
  end

  test "The list is as long as the Completed count for the same tasks" do
    tasks = [
      task(1),
      task(2, completed_at: DateTime.add(@noon, -1, :day)),
      task(3, completed_at: nil),
      task(4, archived_at: @noon),
      task(5, completed_by_agent: nil, completed_by: nil),
      task(6, needs_review: true, review_status: :pending),
      task(7, needs_review: true, review_status: :changes_requested),
      task(8, claimed_at: nil)
    ]

    assert length(finished(tasks)) == 6

    assert length(finished(tasks)) ==
             Agents.header_stats_from(tasks, @zone, @today).completed_today
  end

  test "without a day both read the viewer's own day from the clock" do
    # Neither zone's midnight is UTC's, so UTC's day finds both tasks or neither.
    for zone <- ["Pacific/Kiritimati", "Etc/GMT+12"] do
      midnight = zone |> Timezone.local_today() |> Timezone.start_of_local_day(zone)
      tasks = [task(1, completed_at: midnight), task(2, completed_at: DateTime.add(midnight, -1))]

      assert [%{id: 1}] = Agents.finished_today(tasks, zone)
      assert [%{id: 1}] = Metrics.completed_today(tasks, zone)
      assert Agents.header_stats_from(tasks, zone).completed_today == 1
    end

    now = task(1, completed_at: DateTime.utc_now())
    assert Metrics.completed_today([now]) == [now]
  end

  # Edge case: an archived task completed today.
  test "An archived task completed today is listed, as it is counted" do
    assert ids([task(1, archived_at: @noon)]) == [1]
  end

  describe "the time from claim to completion" do
    test "is taken from the stored times, not from the minutes the agent reported" do
      assert only([]).duration_ms == 90_000
    end

    test "A task whose claim time is after its completion shows no duration" do
      assert only(claimed_at: DateTime.add(@noon, 1)).duration_ms == nil
      assert only(claimed_at: @noon).duration_ms == nil
    end

    # Edge case: no claim time.
    test "A task with no claim time shows no duration" do
      assert only(claimed_at: nil).duration_ms == nil
    end
  end

  describe "who completed it" do
    test "is the agent, a subagent under its parent" do
      assert %{agent: {"Claude", "7"}, person: nil} = only([])

      assert only(completed_by_agent: "Claude (stride:task-runner)").agent == {"Claude", "7"}
      assert only(completed_by: nil).agent == {"Claude", "none"}
    end

    # Edge case: completed by a person.
    test "is the person when no agent is recorded, or nobody" do
      person = %{id: 7, name: "Ada", email: "ada@example.com"}

      assert %{agent: nil, person: ^person} = only(completed_by_agent: nil)
      assert %{agent: nil, person: nil} = only(completed_by_agent: nil, completed_by: nil)
    end
  end

  test "Each ending comes from the review the task needed and had" do
    for {needs_review, review_status, ending} <- [
          {true, :approved, :approved},
          {false, :approved, :approved},
          {false, nil, :no_review},
          {true, nil, :waiting},
          {true, :pending, :waiting},
          {true, :changes_requested, nil},
          {true, :rejected, nil}
        ] do
      row = only(needs_review: needs_review, review_status: review_status)
      assert {needs_review, review_status, row.ending} == {needs_review, review_status, ending}
    end
  end

  test "ten rows show before the viewer asks for the rest" do
    assert FinishedToday.limit() == 10
  end
end
