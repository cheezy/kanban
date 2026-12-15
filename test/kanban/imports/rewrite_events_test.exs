defmodule Kanban.Imports.RewriteEventsTest do
  use ExUnit.Case, async: true

  import Kanban.TelemetryHelpers

  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.RewriteEvents
  alias Kanban.Telemetry.AfterCommit

  @drafted [:kanban, :import, :rewrite_drafted]
  @decided [:kanban, :import, :rewrite_decided]
  @metadata_keys [:outcome, :rewrite_id, :run_id, :source]

  defp rewrite(attrs \\ %{}) do
    struct(
      %Rewrite{
        id: 41,
        run_id: 7,
        drafted_at: ~U[2026-01-01 10:00:00Z],
        draft: %{"tasks" => [%{"title" => "PAY-1 charge"}, %{"title" => "PAY-2 refund"}]},
        coverage: %{
          "review" => %{
            "ticks" => ["PAY-1"],
            "dropped" => [%{"key" => "PAY-3", "id" => nil, "reason" => "Later"}],
            "left_out" => [1]
          }
        }
      },
      attrs
    )
  end

  defp report do
    %{
      covered: [%{key: "PAY-1", task_indexes: [0], ids: []}],
      uncovered: %{keys: ["PAY-2"], ids: [%{key: "PAY-1", id: "p-2"}]},
      held_out: ["PAY-9"],
      dropped: [%{key: "PAY-3", id: nil, reason: "Not needed"}],
      warnings: [%{"kind" => "wide_task"}]
    }
  end

  # Only ids, the source and the outcome: no string, so no Jira key or text.
  defp assert_allowed_metadata(metadata, outcome) do
    assert metadata |> Map.keys() |> Enum.sort() == @metadata_keys
    assert metadata == %{source: :jira_cloud, run_id: 7, rewrite_id: 41, outcome: outcome}
    refute metadata |> Map.values() |> Enum.any?(&is_binary/1)
  end

  describe "drafted/2" do
    test "Rewrite events emitted with allowed metadata only" do
      attach_telemetry([@drafted, @decided])

      :ok = RewriteEvents.drafted(rewrite(), {:ok, %{report: report(), task_count: 2}})
      :ok = RewriteEvents.decided(rewrite(), :sent_back)

      assert_receive {:telemetry_event, @drafted, measurements, metadata}
      assert measurements == %{count: 1, tasks: 2, issues: 4, uncovered: 2, warnings: 1}
      assert_allowed_metadata(metadata, :accepted)

      assert_receive {:telemetry_event, @decided, _measurements, metadata}
      assert_allowed_metadata(metadata, :sent_back)
    end

    test "a refused draft is counted with every other count at zero" do
      attach_telemetry(@drafted)

      :ok = RewriteEvents.drafted(rewrite(), {:error, :stale_bundle})

      assert_receive {:telemetry_event, @drafted, measurements, metadata}
      assert measurements == %{count: 1, tasks: 0, issues: 0, uncovered: 0, warnings: 0}
      assert_allowed_metadata(metadata, :refused)
    end
  end

  describe "decided/3" do
    test "measures the draft's tasks, the drops, the tasks left out and the hours since the draft" do
      attach_telemetry(@decided)

      :ok = RewriteEvents.decided(rewrite(), :signed_off, ~U[2026-01-02 13:30:00Z])

      assert_receive {:telemetry_event, @decided, measurements, metadata}

      assert measurements == %{
               count: 1,
               tasks: 2,
               dropped: 1,
               left_out: 1,
               hours_since_draft: 27.5
             }

      assert_allowed_metadata(metadata, :signed_off)
    end

    test "leaves hours_since_draft out when the rewrite was never drafted" do
      attach_telemetry(@decided)

      never_drafted = rewrite(drafted_at: nil, draft: nil, coverage: nil)
      :ok = RewriteEvents.decided(never_drafted, :left_in_jira)

      assert_receive {:telemetry_event, @decided, measurements, metadata}
      assert measurements == %{count: 1, tasks: 0, dropped: 0, left_out: 0}
      assert_allowed_metadata(metadata, :left_in_jira)
    end
  end

  describe "inside a transaction" do
    test "waits for the commit, and a rolled-back change emits nothing" do
      attach_telemetry([@drafted, @decided])

      {:error, :rolled_back} =
        AfterCommit.after_commit(fn ->
          :ok = RewriteEvents.decided(rewrite(), :sent_back)
          {:error, :rolled_back}
        end)

      refute_received {:telemetry_event, @decided, _, _}

      {:ok, :committed} =
        AfterCommit.after_commit(fn ->
          :ok = RewriteEvents.decided(rewrite(), :sent_back)
          refute_received {:telemetry_event, @decided, _, _}
          {:ok, :committed}
        end)

      assert_received {:telemetry_event, @decided, _, %{outcome: :sent_back}}
    end
  end
end
