defmodule Kanban.AgentActivity.ReportTest do
  use ExUnit.Case, async: true

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.Report

  defp report(events, extra \\ %{}),
    do: Map.merge(%{"claim_id" => 1, "events" => events}, extra)

  defp validate(events), do: events |> report() |> Report.validate()

  defp errors(params) do
    assert {:error, {:invalid_event, errors}} = Report.validate(params)
    errors
  end

  describe "accepted_steps/0 and reason_codes/0" do
    test "are every non-hook step and every reason code but timed_out" do
      assert Report.accepted_steps() ==
               ~w(claim explorer planner implementation reviewer complete review_gate)

      refute "timed_out" in Report.reason_codes()
      assert "decision_matrix_skip" in Report.reason_codes()
      assert Report.reason_codes() == ActivityEvent.reason_codes() -- ["timed_out"]
    end
  end

  describe "validate/1 step events" do
    test "accepts started, finished, failed and skipped for each non-hook step" do
      for step <- Report.accepted_steps(), state <- ActivityEvent.states() do
        assert {:ok, %{events: [%{step: ^step, state: ^state}]}} =
                 validate([%{"step" => step, "state" => state}])
      end
    end

    test "refuses every hook step with invalid_event" do
      for step <- ActivityEvent.hook_steps() do
        assert %{"events.0.step" => ["is a hook step; hook outcomes are not accepted yet"]} =
                 errors(report([%{"step" => step, "state" => "started"}]))
      end
    end

    test "Report refuses a missing state on a step event (and a state on a heartbeat)" do
      assert %{"events.0.state" => ["can't be blank"]} =
               errors(report([%{"step" => "explorer"}]))

      assert %{"events.0.state" => ["must be one of started, finished, failed, skipped"]} =
               errors(report([%{"step" => "explorer", "state" => "done"}]))

      assert %{"events.0.state" => ["must be empty for a heartbeat"]} =
               errors(report([%{"step" => "heartbeat", "state" => "started"}]))
    end

    test "Report accepts 20 events and refuses 21" do
      event = %{"step" => "planner", "state" => "started"}

      assert {:ok, %{count: 20}} = event |> List.duplicate(20) |> validate()

      assert %{"events" => ["must be a list of 1 to 20 events"]} =
               errors(report(List.duplicate(event, 21)))
    end

    test "parses at to microsecond precision and refuses a bad or zoneless at" do
      event = %{"step" => "claim", "state" => "finished", "at" => "2026-12-17T10:00:00Z"}

      assert {:ok, %{events: [%{at: at}]}} = validate([event])
      assert at == ~U[2026-12-17 10:00:00.000000Z]

      for bad <- ["yesterday", "2026-12-17T10:00:00", 12] do
        assert %{"events.0.at" => ["must be an ISO 8601 date-time with a time zone"]} =
                 errors(report([%{event | "at" => bad}]))
      end
    end

    test "checks duration_ms bounds" do
      event = %{"step" => "reviewer", "state" => "finished"}

      for ok <- [0, 2_147_483_647] do
        assert {:ok, %{events: [%{duration_ms: ^ok}]}} =
                 validate([Map.put(event, "duration_ms", ok)])
      end

      for bad <- [-1, 2_147_483_648, 1.5, "10"] do
        assert %{"events.0.duration_ms" => ["must be an integer from 0 to 2147483647"]} =
                 errors(report([Map.put(event, "duration_ms", bad)]))
      end
    end

    test "checks reason length and never keeps the reason text" do
      event = %{"step" => "planner", "state" => "skipped"}

      assert {:ok, %{events: [normalized]}} =
               validate([Map.put(event, "reason", String.duplicate("r", 200))])

      refute Map.has_key?(normalized, :reason)

      assert %{"events.0.reason" => ["must be a string of at most 200 characters"]} =
               errors(report([Map.put(event, "reason", String.duplicate("r", 201))]))
    end

    test "accepts a known reason_code and refuses timed_out or an unknown code" do
      event = %{"step" => "planner", "state" => "skipped"}

      assert {:ok, %{events: [%{reason_code: "decision_matrix_skip"}]}} =
               validate([Map.put(event, "reason_code", "decision_matrix_skip")])

      for bad <- ["timed_out", "because"] do
        assert %{"events.0.reason_code" => [_]} =
                 errors(report([Map.put(event, "reason_code", bad)]))
      end
    end

    test "refuses attempt and failed_command" do
      event = %{
        "step" => "explorer",
        "state" => "failed",
        "attempt" => 1,
        "failed_command" => "mix test"
      }

      assert %{"events.0.attempt" => [_], "events.0.failed_command" => [_]} =
               errors(report([event]))
    end

    test "collects every error in one pass" do
      params =
        report(
          [%{"step" => "after_doing", "state" => "x"}, %{"step" => "explorer", "at" => "x"}],
          %{"claim_id" => "1"}
        )

      assert params |> errors() |> Map.keys() |> Enum.sort() ==
               ~w(claim_id events.0.state events.0.step events.1.at events.1.state)
    end
  end

  describe "validate/1 normalized report" do
    test "carries agent_name, client fields and heartbeats with no values" do
      params =
        report(
          [
            %{"step" => "heartbeat", "at" => "junk"},
            %{"step" => "complete", "state" => "finished"}
          ],
          %{"agent_name" => "Claude", "client" => %{"plugin" => "stride", "version" => "1.96.0"}}
        )

      assert {:ok, report} = Report.validate(params)

      assert %{
               claim_id: 1,
               count: 2,
               agent_name: "Claude",
               client_plugin: "stride",
               client_version: "1.96.0",
               events: [
                 %{step: "heartbeat", state: nil, at: nil},
                 %{step: "complete", state: "finished"}
               ]
             } = report
    end

    test "every normalized step event passes the ActivityEvent changeset" do
      params =
        report([
          %{
            "step" => "reviewer",
            "state" => "finished",
            "at" => "2026-12-17T10:00:00.5+01:00",
            "duration_ms" => 10,
            "reason_code" => "ran_inline"
          }
        ])

      assert {:ok, %{events: [event]}} = Report.validate(params)

      attrs =
        event
        |> Map.drop([:at])
        |> Map.merge(%{source: "live", occurred_at: event.at})

      changeset =
        ActivityEvent.changeset(%ActivityEvent{task_id: 1, board_id: 1}, attrs)

      assert changeset.valid?
    end
  end
end
