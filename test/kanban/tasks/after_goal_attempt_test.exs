defmodule Kanban.Tasks.AfterGoalAttemptTest do
  @moduledoc "Tests for `Kanban.Tasks.AfterGoalAttempt` (W2761): a goal's last after_goal attempt."
  use ExUnit.Case, async: true

  alias Kanban.Tasks.AfterGoalAttempt
  alias Kanban.Tasks.Task

  defp goal(status, result),
    do: %Task{type: :goal, after_goal_status: status, after_goal_result: result}

  describe "last/1" do
    test "reads the exit code, duration and report time, never the output" do
      result = %{
        "exit_code" => 1,
        "output" => "secret output",
        "duration_ms" => 4000,
        "reported_at" => "2026-11-18T10:00:00Z"
      }

      last = :pending |> goal(result) |> AfterGoalAttempt.last()

      assert last == %{
               status: :pending,
               exit_code: 1,
               duration_ms: 4000,
               reported_at: ~U[2026-11-18 10:00:00Z],
               failed: true
             }

      refute last |> Map.values() |> Enum.any?(&(&1 == "secret output"))
    end

    test "a goal with no attempt has nil fields and has not failed" do
      assert nil |> goal(nil) |> AfterGoalAttempt.last() == %{
               status: nil,
               exit_code: nil,
               duration_ms: nil,
               reported_at: nil,
               failed: false
             }

      assert %{status: :pending, exit_code: nil, failed: false} =
               :pending |> goal(nil) |> AfterGoalAttempt.last()
    end

    test "a value of the wrong type reads as nil" do
      result = %{"exit_code" => "1", "duration_ms" => 1.5, "reported_at" => "yesterday"}

      assert %{exit_code: nil, duration_ms: nil, reported_at: nil, failed: true} =
               :pending |> goal(result) |> AfterGoalAttempt.last()

      assert %{reported_at: nil} =
               :pending |> goal(%{"reported_at" => 5}) |> AfterGoalAttempt.last()
    end
  end

  describe "failed?/1" do
    test "a pending goal whose last exit code is not 0 has failed" do
      assert :pending |> goal(%{"exit_code" => 2}) |> AfterGoalAttempt.failed?()
      assert :pending |> goal(%{"output" => "no exit code"}) |> AfterGoalAttempt.failed?()
    end

    test "an exit code of 0, a succeeded goal or no attempt has not failed" do
      refute :pending |> goal(%{"exit_code" => 0}) |> AfterGoalAttempt.failed?()
      refute :succeeded |> goal(%{"exit_code" => 1}) |> AfterGoalAttempt.failed?()
      refute :pending |> goal(nil) |> AfterGoalAttempt.failed?()
      refute nil |> goal(nil) |> AfterGoalAttempt.failed?()
    end
  end

  describe "streak_start/1" do
    @failed %{"exit_code" => 1}

    test "is 0 with no attempt, and with failures only" do
      assert AfterGoalAttempt.streak_start(nil) == 0
      assert AfterGoalAttempt.streak_start([]) == 0
      assert AfterGoalAttempt.streak_start([@failed, @failed]) == 0
    end

    test "is the index after the last success" do
      ok = %{"exit_code" => 0}
      assert AfterGoalAttempt.streak_start([@failed, ok, @failed, ok, @failed]) == 4
      assert AfterGoalAttempt.streak_start([@failed, ok]) == 2
    end

    test "is the index after a person closed the goal" do
      assert AfterGoalAttempt.streak_start([@failed, AfterGoalAttempt.by_person(7), @failed]) == 2
    end
  end

  describe "by_person/1 and person_id/1" do
    test "a person's close names the user and reads back as nothing reported" do
      attempt = AfterGoalAttempt.by_person(7)

      assert AfterGoalAttempt.person_id(attempt) == {:ok, 7}
      assert %{"source" => "person", "user_id" => 7, "closed_at" => closed_at} = attempt
      assert {:ok, _time, 0} = DateTime.from_iso8601(closed_at)

      assert :succeeded |> goal(attempt) |> AfterGoalAttempt.last() == %{
               status: :succeeded,
               exit_code: nil,
               duration_ms: nil,
               reported_at: nil,
               failed: false
             }
    end

    test "a report is no person's, and an unmatched person has no id" do
      worker = %{"exit_code" => 0, "source" => "after_goal_grace_worker"}

      for attempt <- [%{"exit_code" => 0}, worker, %{"user_id" => 7}, nil, "person"],
          do: assert(AfterGoalAttempt.person_id(attempt) == :error)

      assert AfterGoalAttempt.person_id(%{"source" => "person", "user_id" => nil}) == {:ok, nil}
    end
  end

  # Its readers' tests run it: `Kanban.Agents.FailedGoalsTest` and the decision
  # list's.
  describe "reported_query/0" do
    test "names the goal and its column for a caller to narrow" do
      assert %Ecto.Query{aliases: %{goal: 0, column: 1}} = AfterGoalAttempt.reported_query()
    end
  end

  describe "clean/1 (D596)" do
    test "keeps an output within the limit, and everything beside it" do
      attempt = %{"exit_code" => 0, "output" => "Pushed 4 commits", "duration_ms" => 5}

      assert AfterGoalAttempt.clean(attempt) == attempt
    end

    test "an attempt without an output is returned as it is" do
      close = AfterGoalAttempt.by_person(7)

      assert AfterGoalAttempt.clean(close) == close
    end

    test "the limit is 2,000 characters" do
      long = %{"output" => String.duplicate("a ", 5_000)}

      assert AfterGoalAttempt.max_output_length() == 2_000
      assert String.length(AfterGoalAttempt.clean(long)["output"]) == 2_000
    end
  end
end
