defmodule Kanban.Tasks.ReviewStampTest do
  use ExUnit.Case, async: true

  alias Kanban.Tasks.ReviewStamp

  @now ~U[2026-11-30 11:50:39.418000Z]

  describe "next/2" do
    test "a task with no previous stamp gets now, to the second" do
      assert ReviewStamp.next(nil, @now) == ~U[2026-11-30 11:50:39Z]
    end

    test "a previous stamp earlier than now gives now" do
      assert ReviewStamp.next(~U[2026-11-30 11:50:38Z], @now) == ~U[2026-11-30 11:50:39Z]
    end

    test "a previous stamp in the same second gives one second after it" do
      assert ReviewStamp.next(~U[2026-11-30 11:50:39Z], @now) == ~U[2026-11-30 11:50:40Z]
    end

    test "a previous stamp ahead of the clock gives one second after it" do
      assert ReviewStamp.next(~U[2026-11-30 12:00:00Z], @now) == ~U[2026-11-30 12:00:01Z]
    end

    test "a previous stamp with microseconds is compared to the second" do
      assert ReviewStamp.next(~U[2026-11-30 11:50:39.900000Z], @now) ==
               ~U[2026-11-30 11:50:40Z]
    end

    test "defaults to the current time" do
      stamp = ReviewStamp.next(nil)
      assert stamp.microsecond == {0, 0}
      assert abs(DateTime.diff(DateTime.utc_now(), stamp)) <= 2
    end
  end
end
