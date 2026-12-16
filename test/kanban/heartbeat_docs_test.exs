defmodule Kanban.HeartbeatDocsTest do
  @moduledoc """
  Pins the heartbeat sections of the workflow guides to the API page and the
  configured thresholds, so the guides and the API page agree on the 409
  codes, the claim extension, the rate limit and the Stuck thresholds, and
  both guides give the same opt-out values and stop message. (The plugin's
  porting doc lives in the separate, gitignored `stride/` repository, so it is
  not read here.)
  """
  use ExUnit.Case, async: true

  @api_page "docs/api/post_tasks_id_activity.md"
  @workflow "docs/AI-WORKFLOW.md"
  @hook_guide "docs/AGENT-HOOK-EXECUTION-GUIDE.md"
  @codes ~w(not_claim_holder claim_released claim_expired)
  @stop "this task is no longer yours - stop and run the next-task step"

  defp section(path, heading) do
    [_, rest] = path |> File.read!() |> String.split(heading <> "\n", parts: 2)
    rest |> String.split(~r/\n###? /, parts: 2) |> hd()
  end

  defp workflow_section, do: section(@workflow, "### Heartbeats While You Hold a Claim")
  defp hook_section, do: section(@hook_guide, "### Heartbeats While a Task Is Claimed")

  test "both guides and the API page name the same three 409 codes" do
    api = File.read!(@api_page)

    for code <- @codes do
      assert api =~ "`#{code}`", "#{@api_page} lost #{code}"
      assert workflow_section() =~ "`#{code}`", "#{@workflow} does not name #{code}"
      assert hook_section() =~ "`#{code}`", "#{@hook_guide} does not name #{code}"
    end
  end

  test "the guides give the claim extension and rate limit the API page gives" do
    api = File.read!(@api_page)

    assert api =~ "moves the claim's expiry (`claim_expires_at`) to 60 minutes after that moment"
    assert api =~ "Each API token may send 120 reports a minute"
    assert workflow_section() =~ "The claim now expires 60 minutes after the server received"
    assert workflow_section() =~ "Each token may send 120 reports a minute"
    assert hook_section() =~ "The claim expires 60 minutes after the heartbeat"
  end

  test "the guides' Stuck thresholds match the configured ones" do
    assert File.read!("config/config.exs") =~ "silent_minutes: 30, stuck_minutes: 60"
    assert workflow_section() =~ "Stuck after 30 minutes without one"
    assert workflow_section() =~ "Stuck after an hour with no activity"
    assert hook_section() =~ "Stuck only after 30 minutes without one"
  end

  test "both guides give the same opt-out values and stop message" do
    for doc <- [workflow_section(), hook_section()] do
      assert doc =~ "`STRIDE_LIVE_REPORTING` to `0`, `false`, `off` or `no` (any case)"
      assert doc =~ "`live_reporting: off`"
      assert doc =~ @stop
    end
  end

  test "the guides link the activity API page and use placeholder ids" do
    assert workflow_section() =~ "](api/post_tasks_id_activity.md)"
    assert hook_section() =~ "](api/post_tasks_id_activity.md)"
    assert workflow_section() =~ "The ids above are placeholders"
  end
end
