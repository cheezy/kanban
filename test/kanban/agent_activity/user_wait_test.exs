defmodule Kanban.AgentActivity.UserWaitTest do
  use ExUnit.Case, async: true

  alias Kanban.AgentActivity.UserWait
  alias Kanban.Columns.Column
  alias Kanban.Tasks.ClaimHolder
  alias Kanban.Tasks.Task

  @now ~U[2026-03-01 12:00:00.000000Z]
  @earlier ~U[2026-03-01 11:50:00.000000Z]

  defp started(kind), do: %{step: "user_wait", state: "started", kind: kind}
  defp finished, do: %{step: "user_wait", state: "finished", kind: nil}

  defp current(attrs, now \\ @now), do: attrs |> waiting_task() |> UserWait.current(now)
  defp live?(attrs, now \\ @now), do: attrs |> waiting_task() |> ClaimHolder.live?(now)

  defp waiting_task(attrs \\ %{}) do
    struct!(
      %Task{
        column: %Column{name: "Doing"},
        status: :in_progress,
        assigned_to_id: 1,
        claimed_at: ~U[2026-03-01 11:40:00Z],
        claim_expires_at: ~U[2026-03-01 12:40:00Z],
        user_wait_kind: :question,
        user_wait_started_at: @earlier
      },
      attrs
    )
  end

  describe "kinds/0 and kind/1" do
    test "are permission and question, by name" do
      assert UserWait.kinds() == ["permission", "question"]
      assert UserWait.kind("permission") == :permission
      assert UserWait.kind("question") == :question
    end

    test "anything else is no kind" do
      for name <- [nil, "", "Permission", "coffee", :question, 1, %{}, ["question"]],
          do: assert(UserWait.kind(name) == nil)
    end
  end

  describe "next/3" do
    test "a start begins a wait at the receive time, to the microsecond" do
      assert UserWait.next(nil, [started(:permission)], ~U[2026-03-01 12:00:00Z]) ==
               %{kind: :permission, started_at: @now}
    end

    test "a second start keeps the start time and takes the new kind" do
      wait = %{kind: :permission, started_at: @earlier}

      assert UserWait.next(wait, [started(:question)], @now) ==
               %{kind: :question, started_at: @earlier}
    end

    test "an end leaves no wait, whether or not one was on" do
      assert UserWait.next(%{kind: :question, started_at: @earlier}, [finished()], @now) == nil
      assert UserWait.next(nil, [finished()], @now) == nil
    end

    test "takes the events in order" do
      wait = %{kind: :question, started_at: @earlier}

      assert UserWait.next(wait, [finished(), started(:permission)], @now) ==
               %{kind: :permission, started_at: @now}

      assert UserWait.next(nil, [started(:permission), finished()], @now) == nil
    end

    test "a heartbeat and a step leave the wait as it is" do
      wait = %{kind: :question, started_at: @earlier}

      others = [
        %{step: "heartbeat", state: nil, kind: nil},
        %{step: "explorer", state: "finished", kind: nil}
      ]

      assert UserWait.next(wait, others, @now) == wait
      assert UserWait.next(nil, others, @now) == nil
    end
  end

  describe "claim_end/2" do
    test "is 60 minutes from now with no wait, to the second" do
      assert UserWait.claim_end(nil, ~U[2026-03-01 12:00:00.900000Z]) == ~U[2026-03-01 13:00:00Z]
    end

    test "is four hours after the wait's start, whatever the time is" do
      wait = %{kind: :question, started_at: ~U[2026-03-01 11:50:00.900000Z]}

      for now <- [@earlier, @now, DateTime.add(@now, 1, :day)],
          do: assert(UserWait.claim_end(wait, now) == ~U[2026-03-01 15:50:00Z])
    end
  end

  describe "current/2" do
    test "is the wait of a held task in Doing, whatever the column's case" do
      wait = %{kind: :question, started_at: @earlier}

      assert current(%{}) == wait
      assert current(%{column: %Column{name: " doing "}}) == wait
    end

    test "is nil with no wait stored" do
      assert current(%{user_wait_kind: nil, user_wait_started_at: nil}) == nil
    end

    test "is nil once the claim runs out, one second after its last" do
      attrs = %{claim_expires_at: ~U[2026-03-01 12:00:00Z]}

      assert current(attrs)
      assert current(attrs, DateTime.add(@now, 1, :second)) == nil
    end

    test "is nil outside Doing, or with no claim held" do
      for attrs <- [
            %{column: %Column{name: "Review"}},
            %{column: %Column{name: "Ready"}},
            %{assigned_to_id: nil},
            %{claimed_at: nil},
            %{status: :completed}
          ],
          do: assert(current(attrs) == nil, inspect(attrs))
    end
  end

  describe "writes that end a wait" do
    test "cleared/0 and stored/1 are the two fields with and without a wait" do
      assert UserWait.cleared() == [user_wait_kind: nil, user_wait_started_at: nil]
      assert UserWait.stored(%{user_wait_kind: nil, user_wait_started_at: nil}) == nil
      assert UserWait.stored(waiting_task()) == %{kind: :question, started_at: @earlier}
    end

    test "clear/1 writes both fields even when the task was read with none" do
      changes = %Task{} |> Ecto.Changeset.change() |> UserWait.clear()
      assert changes.changes == %{user_wait_kind: nil, user_wait_started_at: nil}
    end

    test "ended/2 clears the wait and brings a held claim's end to an hour from then" do
      four_hours_on = %{claim_expires_at: ~U[2026-03-01 15:50:00Z]}
      claim_ends = ~U[2026-03-01 13:00:00Z]

      for attrs <- [%{}, four_hours_on, %{claim_expires_at: ~U[2026-03-01 12:00:00Z]}] do
        assert attrs |> waiting_task() |> UserWait.ended(@now) ==
                 UserWait.cleared() ++ [claim_expires_at: claim_ends]
      end
    end

    test "ended/2 leaves the claim alone with no wait, no end, or one that ran out" do
      for attrs <- [
            %{user_wait_kind: nil, user_wait_started_at: nil},
            %{claim_expires_at: nil},
            %{claim_expires_at: ~U[2026-03-01 11:59:59Z]}
          ] do
        assert attrs |> waiting_task() |> UserWait.ended(@now) == UserWait.cleared()
      end
    end

    test "clear_on_edit/1 clears for a completion or a new column, and for no other edit" do
      prepared = fn changes ->
        length((%Task{} |> Ecto.Changeset.change(changes) |> UserWait.clear_on_edit()).prepare)
      end

      assert prepared.(%{status: :completed}) == 1
      assert prepared.(%{column_id: 7}) == 1
      assert prepared.(%{title: "New"}) == 0
      assert prepared.(%{status: :blocked}) == 0
      assert prepared.(%{}) == 0
    end
  end

  describe "ClaimHolder.expired?/2" do
    test "is true from the second after the claim's last, and never with no end" do
      task = waiting_task(%{claim_expires_at: ~U[2026-03-01 12:00:00Z]})

      refute ClaimHolder.expired?(task, @earlier)
      refute ClaimHolder.expired?(task, ~U[2026-03-01 12:00:00.999999Z])
      assert ClaimHolder.expired?(task, ~U[2026-03-01 12:00:01Z])
      refute ClaimHolder.expired?(%{task | claim_expires_at: nil}, @now)
    end
  end

  describe "ClaimHolder.live?/2" do
    test "needs a held claim that has not expired, in Doing or Review" do
      assert live?(%{})
      assert live?(%{column: %Column{name: "Review"}})
      assert live?(%{claim_expires_at: nil})

      refute live?(%{}, DateTime.add(@now, 3600, :second))
      refute live?(%{assigned_to_id: nil})
      refute live?(%{column: %Column{name: "Ready"}})
    end
  end
end
