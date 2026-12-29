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
    test "are every stored step, hook steps included, and every reason code" do
      assert Report.accepted_steps() == ActivityEvent.steps()

      for hook <- ActivityEvent.hook_steps(), do: assert(hook in Report.accepted_steps())

      assert "timed_out" in Report.reason_codes()
      assert "decision_matrix_skip" in Report.reason_codes()
      assert Report.reason_codes() == ActivityEvent.reason_codes()
    end
  end

  describe "validate/1 user_wait" do
    test "is no stored step" do
      assert Report.unstored_steps() == ["heartbeat", "user_wait"]
      refute "user_wait" in Report.accepted_steps()
    end

    test "keeps the state and the kind, and nothing else sent along" do
      extra = %{
        "prompt" => "May I?",
        "reason" => "May I?",
        "failed_command" => 7,
        "at" => "not a date",
        "attempt" => 0
      }

      start =
        Map.merge(%{"step" => "user_wait", "state" => "started", "kind" => "question"}, extra)

      assert {:ok, %{count: 1, events: [event]}} = validate([start])

      assert event == %{
               step: "user_wait",
               state: "started",
               kind: :question,
               at: nil,
               duration_ms: nil,
               reason: nil,
               reason_code: nil,
               attempt: nil,
               failed_command: nil
             }
    end

    test "an end needs no kind, and may repeat it" do
      assert {:ok, %{events: [%{state: "finished", kind: nil}]}} =
               validate([%{"step" => "user_wait", "state" => "finished"}])

      assert {:ok, %{events: [%{state: "finished", kind: :permission}]}} =
               validate([%{"step" => "user_wait", "state" => "finished", "kind" => "permission"}])
    end

    test "refuses a missing or unknown state, and a start with no kind" do
      for state <- ["failed", "skipped", "waiting", 1] do
        assert errors(
                 report([%{"step" => "user_wait", "state" => state, "kind" => "permission"}])
               ) == %{"events.0.state" => ["must be one of started, finished"]}
      end

      assert errors(report([%{"step" => "user_wait"}])) == %{
               "events.0.state" => ["can't be blank"],
               "events.0.kind" => ["can't be blank"]
             }

      assert errors(report([%{"step" => "user_wait", "state" => "started"}])) ==
               %{"events.0.kind" => ["can't be blank"]}
    end

    test "refuses an unknown kind without echoing it" do
      for state <- ["started", "finished"] do
        assert errors(report([%{"step" => "user_wait", "state" => state, "kind" => "coffee"}])) ==
                 %{"events.0.kind" => ["must be one of permission, question"]}
      end
    end
  end

  describe "validate/1 step events" do
    test "accepts started, finished, failed and skipped for every step" do
      for step <- Report.accepted_steps(), state <- ActivityEvent.states() do
        assert {:ok, %{events: [%{step: ^step, state: ^state}]}} =
                 validate([%{"step" => step, "state" => state}])
      end
    end

    test "still refuses an unknown step" do
      assert %{"events.0.step" => ["must be one of heartbeat, user_wait, claim, " <> _]} =
               errors(report([%{"step" => "after_goal", "state" => "finished"}]))
    end

    test "a step event has no kind, whatever it sends" do
      assert {:ok, %{events: [%{step: "explorer", kind: nil}, %{step: "heartbeat", kind: nil}]}} =
               validate([
                 %{"step" => "explorer", "state" => "started", "kind" => "question"},
                 %{"step" => "heartbeat", "kind" => "question"}
               ])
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

    test "checks reason length and keeps the reason text for redaction" do
      event = %{"step" => "planner", "state" => "skipped"}
      reason = String.duplicate("r", 200)

      assert {:ok, %{events: [%{reason: ^reason}]}} =
               validate([Map.put(event, "reason", reason)])

      assert %{"events.0.reason" => ["must be a string of at most 200 characters"]} =
               errors(report([Map.put(event, "reason", String.duplicate("r", 201))]))
    end

    test "accepts a known reason_code and refuses an unknown code" do
      event = %{"step" => "planner", "state" => "skipped"}

      assert {:ok, %{events: [%{reason_code: "decision_matrix_skip"}]}} =
               validate([Map.put(event, "reason_code", "decision_matrix_skip")])

      assert %{"events.0.reason_code" => ["must be one of " <> _]} =
               errors(report([Map.put(event, "reason_code", "because")]))
    end

    test "collects every error in one pass" do
      params =
        report(
          [%{"step" => "after_goal", "state" => "x"}, %{"step" => "explorer", "at" => "x"}],
          %{"claim_id" => "1"}
        )

      assert params |> errors() |> Map.keys() |> Enum.sort() ==
               ~w(claim_id events.0.state events.0.step events.1.at events.1.state)
    end
  end

  defp hook(state, extra), do: Map.merge(%{"step" => "after_doing", "state" => state}, extra)

  describe "validate/1 hook outcomes" do
    test "Report accepts after_doing started with attempt 2" do
      assert {:ok, %{events: [%{step: "after_doing", state: "started", attempt: 2}]}} =
               validate([hook("started", %{"attempt" => 2})])
    end

    test "Report accepts a failed hook step with duration_ms and failed_command" do
      event =
        hook("failed", %{"attempt" => 1, "duration_ms" => 4200, "failed_command" => "mix test"})

      assert {:ok, %{events: [normalized]}} = validate([event])

      assert %{attempt: 1, duration_ms: 4200, failed_command: "mix test", reason_code: nil} =
               normalized
    end

    test "Report accepts a failed hook step with reason_code timed_out" do
      assert {:ok, %{events: [%{reason_code: "timed_out", failed_command: nil}]}} =
               validate([
                 hook("failed", %{"reason_code" => "timed_out", "duration_ms" => 600_000})
               ])

      assert {:ok, %{events: [%{reason_code: "timed_out", failed_command: "mix test"}]}} =
               validate([
                 hook("failed", %{"reason_code" => "timed_out", "failed_command" => "mix test"})
               ])
    end

    test "accepts every hook step with each state, skipped included" do
      for step <- ActivityEvent.hook_steps(), state <- ActivityEvent.states() do
        assert {:ok, %{events: [%{step: ^step, state: ^state}]}} =
                 validate([%{"step" => step, "state" => state, "attempt" => 1}])
      end
    end

    test "Report refuses attempt on a non-hook step" do
      for step <- ActivityEvent.steps() -- ActivityEvent.hook_steps() do
        assert %{"events.0.attempt" => ["is only allowed on a hook step"]} =
                 errors(report([%{"step" => step, "state" => "started", "attempt" => 1}]))
      end
    end

    test "Report refuses failed_command on a non-hook step" do
      event = %{"step" => "explorer", "state" => "failed", "failed_command" => "mix test"}

      assert %{"events.0.failed_command" => ["is only allowed on a hook step"]} =
               errors(report([event]))
    end

    test "Report refuses failed_command on a finished hook step" do
      for state <- ["started", "finished", "skipped"] do
        assert %{"events.0.failed_command" => ["is only allowed when state is failed"]} =
                 errors(report([hook(state, %{"failed_command" => "mix test"})]))
      end
    end

    test "Report refuses failed_command over 200 characters" do
      at_limit = String.duplicate("é", 200)

      assert {:ok, %{events: [%{failed_command: ^at_limit}]}} =
               validate([hook("failed", %{"failed_command" => at_limit})])

      assert %{"events.0.failed_command" => ["must be a string of at most 200 characters"]} =
               errors(report([hook("failed", %{"failed_command" => at_limit <> "x"})]))

      assert %{"events.0.failed_command" => ["must be a string of at most 200 characters"]} =
               errors(report([hook("failed", %{"failed_command" => 12})]))
    end

    test "Report refuses attempt 0 and a non-integer attempt" do
      for bad <- [0, -1, 1.5, "2", 2_147_483_648] do
        assert %{"events.0.attempt" => ["must be an integer from 1 to 2147483647"]} =
                 errors(report([hook("started", %{"attempt" => bad})]))
      end

      assert {:ok, _} = validate([hook("started", %{"attempt" => 2_147_483_647})])
    end

    test "Report refuses reason_code timed_out on a non-failed state" do
      for state <- ["started", "finished", "skipped"] do
        assert %{"events.0.reason_code" => ["timed_out is only allowed on a failed hook step"]} =
                 errors(report([hook(state, %{"reason_code" => "timed_out"})]))
      end

      assert %{"events.0.reason_code" => ["timed_out is only allowed on a failed hook step"]} =
               errors(
                 report([
                   %{"step" => "reviewer", "state" => "failed", "reason_code" => "timed_out"}
                 ])
               )
    end

    test "ignores hook output keys and never carries them" do
      event =
        hook("failed", %{"output" => "secret", "stdout" => "secret", "stderr" => "secret"})

      assert {:ok, %{events: [normalized]}} = validate([event])

      refute Map.has_key?(normalized, :output)
      refute Map.has_key?(normalized, :stdout)
      refute Map.has_key?(normalized, :stderr)
    end

    test "an unknown step reports only its step error, not the hook rules" do
      event = %{"step" => "after_goal", "state" => "failed", "attempt" => 1}

      assert %{"events.0.step" => [_]} = errors = errors(report([event]))
      refute Map.has_key?(errors, "events.0.attempt")
    end

    test "accepts a batch of 20 events mixing heartbeats, step events and hook outcomes" do
      events =
        [
          %{"step" => "heartbeat"},
          %{"step" => "explorer", "state" => "started"},
          hook("started", %{"attempt" => 1}),
          hook("failed", %{"attempt" => 1, "failed_command" => "mix test"})
        ]
        |> List.duplicate(5)
        |> List.flatten()

      assert {:ok, %{count: 20, events: normalized}} = validate(events)
      assert length(normalized) == 20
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

    test "report: a missing agent name stays missing" do
      assert {:ok, %{agent_name: nil}} = validate([%{"step" => "heartbeat"}])
    end

    test "report: a client name of exactly 40 characters is accepted" do
      name = String.duplicate("é", 40)
      params = report([%{"step" => "heartbeat"}], %{"client" => %{"plugin" => name}})

      assert {:ok, %{client_plugin: ^name}} = Report.validate(params)
    end

    test "report: a client name with a null character is a 422 naming the field" do
      for field <- ["plugin", "version"] do
        params = report([%{"step" => "heartbeat"}], %{"client" => %{field => "str\u0000ide"}})

        assert errors(params) == %{
                 "client.#{field}" => ["contains characters that are not allowed"]
               }
      end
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
