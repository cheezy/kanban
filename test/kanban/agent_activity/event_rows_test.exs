defmodule Kanban.AgentActivity.EventRowsTest do
  use ExUnit.Case, async: true

  alias Kanban.AgentActivity.EventRows
  alias Kanban.AgentActivity.Report
  alias Kanban.Columns.Column
  alias Kanban.Tasks.Task

  @now ~U[2026-12-18 12:00:00.123456Z]

  defp task, do: %Task{id: 11, column: %Column{board_id: 22}}
  defp user, do: %{id: 33}

  defp report(events, agent_name \\ "Claude") do
    {:ok, report} =
      Report.validate(%{
        "claim_id" => 1,
        "agent_name" => agent_name,
        "client" => %{"plugin" => "stride", "version" => "1.0.0"},
        "events" => events
      })

    report
  end

  # Built at run time so no token-shaped literal sits in the source.
  defp token, do: "stride_" <> "dev_" <> String.duplicate("Qw3", 12)

  describe "build/4" do
    test "builds one live row per step event and none for a heartbeat or a wait" do
      events = [
        %{"step" => "heartbeat"},
        %{"step" => "user_wait", "state" => "started", "kind" => "question"},
        %{"step" => "explorer", "state" => "finished", "duration_ms" => 10},
        %{"step" => "after_doing", "state" => "started", "attempt" => 3}
      ]

      assert {[explorer, hook], []} = EventRows.build(task(), user(), report(events), @now)

      for row <- [explorer, hook] do
        assert %{task_id: 11, board_id: 22, owner_id: 33, source: "live"} = row
        assert %{agent_name: "Claude", client_plugin: "stride", client_version: "1.0.0"} = row
        assert row.occurred_at == @now
        refute row.clock_skew
      end

      assert %{step: "explorer", duration_ms: 10, attempt: nil, failed_command: nil} = explorer
      assert %{step: "after_doing", state: "started", attempt: 3} = hook
    end

    test "event_rows: the agent name is stored without control, direction or invisible characters" do
      report = report([%{"step" => "explorer", "state" => "started"}], "Cl\u0000a\u202Eu\u200Bde")

      assert {[%{agent_name: "Claude"}], []} = EventRows.build(task(), user(), report, @now)
    end

    test "a missing agent name, or one of only invisible characters, is stored as none" do
      events = [%{"step" => "explorer", "state" => "started"}]

      assert {[%{agent_name: nil}], []} =
               EventRows.build(task(), user(), report(events, nil), @now)

      assert {[%{agent_name: nil}], []} =
               EventRows.build(task(), user(), report(events, "\u200B\u202E"), @now)
    end

    test "redacts reason and failed_command and returns each kind once" do
      events = [
        %{
          "step" => "after_doing",
          "state" => "failed",
          "failed_command" => "deploy #{token()}",
          "reason" => "also #{token()}"
        },
        %{"step" => "before_review", "state" => "failed", "failed_command" => "x #{token()}"}
      ]

      assert {[first, second], [:stride_token]} =
               EventRows.build(task(), user(), report(events), @now)

      assert first.failed_command == "deploy [redacted: stride_token]"
      assert first.reason == "also [redacted: stride_token]"
      assert second.failed_command == "x [redacted: stride_token]"
    end

    test "keeps text with nothing to redact and returns no kinds" do
      events = [%{"step" => "after_doing", "state" => "failed", "failed_command" => "mix test"}]

      assert {[%{failed_command: "mix test", reason: nil}], []} =
               EventRows.build(task(), user(), report(events), @now)
    end

    test "max_clock_skew_seconds/0 is the five minutes an at may differ" do
      assert EventRows.max_clock_skew_seconds() == 300
    end

    test "replaces an at outside five minutes with the receive time and flags it" do
      far = DateTime.add(@now, 301, :second) |> DateTime.to_iso8601()
      near = DateTime.add(@now, 300, :second)

      events = [
        %{"step" => "claim", "state" => "finished", "at" => far},
        %{"step" => "claim", "state" => "finished", "at" => DateTime.to_iso8601(near)}
      ]

      assert {[skewed, kept], []} = EventRows.build(task(), user(), report(events), @now)
      assert {skewed.occurred_at, skewed.clock_skew} == {@now, true}
      assert {kept.occurred_at, kept.clock_skew} == {near, false}
    end
  end
end
