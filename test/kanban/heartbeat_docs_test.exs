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

  test "the guides' Silent and Stuck thresholds match the configured ones" do
    assert File.read!("config/config.exs") =~ "silent_minutes: 30, stuck_minutes: 60"
    assert workflow_section() =~ "Silent after 30 minutes without one"
    assert workflow_section() =~ "Stuck after an hour with no activity"
    assert hook_section() =~ "Silent only after 30 minutes without one"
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

  describe "step reporting sections (W3272)" do
    @steps ~w(claim explorer planner implementation reviewer complete review_gate)
    @hook_steps ~w(before_doing after_doing before_review after_review)
    @states ~w(started finished failed skipped)

    defp workflow_steps_section, do: section(@workflow, "### Reporting Your Workflow Steps")
    defp hook_steps_section, do: section(@hook_guide, "### Step Events While a Task Is Claimed")

    test "both guides name the steps the API page accepts and link it" do
      api = File.read!(@api_page)

      for step <- @steps do
        assert api =~ "`#{step}`", "#{@api_page} lost #{step}"
        assert workflow_steps_section() =~ "`#{step}`", "#{@workflow} does not name #{step}"
        assert hook_steps_section() =~ "`#{step}`", "#{@hook_guide} does not name #{step}"
      end

      for state <- @states do
        assert api =~ "`#{state}`"
        assert workflow_steps_section() =~ "`#{state}`"
      end

      for doc <- [workflow_steps_section(), hook_steps_section()] do
        assert doc =~ "](api/post_tasks_id_activity.md)"
      end
    end

    test "the API page and both guides describe hook outcomes and the never-send-output rule" do
      api = File.read!(@api_page)
      refute api =~ "in this release"
      assert api =~ "**Never send hook output.**"
      assert api =~ "`timed_out`"

      for doc <- [api, workflow_steps_section(), hook_steps_section()], step <- @hook_steps do
        assert doc =~ "`#{step}`"
      end

      for doc <- [workflow_steps_section(), hook_steps_section()] do
        refute doc =~ "`422 invalid_event` in this release"
        assert doc =~ "**Never send hook output.**"
        assert doc =~ "`attempt`"
        assert doc =~ "`failed_command`"
        assert doc =~ "`timed_out`"
        assert doc =~ "`422 invalid_event`"
        assert doc =~ "[redacted: <kind>]"
      end
    end

    test "both guides say a failed report is never fatal" do
      for doc <- [workflow_steps_section(), hook_steps_section()] do
        assert doc =~ "**A failed report is never fatal.**"
      end
    end

    test "the guides say the plugin sends step events from version 1.97.0" do
      for doc <- [workflow_steps_section(), hook_steps_section()] do
        assert doc =~ "The Stride plugin for Claude Code sends"
        assert doc =~ "1.97.0"
        refute doc =~ "sends step events for you"
      end
    end

    test "the guides give the labels the step chip renders" do
      chip = File.read!("lib/kanban_web/components/agent_step_chip.ex")
      no_live = "No live reporting - update the Stride plugin"

      for label <- ["Implementing", "Waiting for review", "Working", no_live] do
        assert chip =~ ~s|gettext("#{label}")|
      end

      assert workflow_steps_section() =~ "*Implementing · 14m*"
      assert workflow_steps_section() =~ "*Waiting for review*"

      for doc <- [workflow_steps_section(), hook_steps_section()] do
        assert doc =~ "*Working*"
        assert doc =~ "*#{no_live}*"
      end
    end

    test "the example uses placeholder ids and no real version or token" do
      assert workflow_steps_section() =~ "The ids above are placeholders."
      assert workflow_steps_section() =~ ~s|"claim_id": 48213|
      assert workflow_steps_section() =~ ~s|"version": "<your plugin's version>"|
      refute workflow_steps_section() =~ "Bearer"
    end

    test "the CHANGELOG Unreleased entry is mirrored in priv/changelog/body.html" do
      [_, unreleased] =
        "CHANGELOG.md" |> File.read!() |> String.split("## [Unreleased]\n", parts: 2)

      unreleased = unreleased |> String.split(~r/\n## \[/, parts: 2) |> hd()

      [_, body] =
        "priv/changelog/body.html" |> File.read!() |> String.split("[Unreleased]", parts: 2)

      body = body |> String.split("<section", parts: 2) |> hd() |> String.replace(~r/\s+/, " ")

      assert unreleased =~ "- **See which step each agent is in.**"
      assert body =~ "<strong>See which step each agent is in.</strong>"

      for phrase <- [
            "**Implementing · 14m**",
            "**Waiting for review · 2h**",
            "**No live reporting - update the Stride plugin**",
            "`POST /api/tasks/:id/activity`",
            "`review_gate`",
            "stores them for 30 days",
            "a failed report is never fatal",
            "sends step events from version 1.97.0",
            # W3276: the hook outcome entry.
            "**Hook outcomes on the activity endpoint.**",
            "`attempt`",
            "`failed_command`",
            "`reason_code: \"timed_out\"`",
            "Hook output is never accepted.",
            "with the hook, its status and its source, never the command",
            # W3279: the hook outcome line on the tile.
            "**See a failed hook on the agent's tile.**",
            "**after_doing #2 running**",
            "**after_doing #2 passed · 48s**",
            "**after_doing #1 failed:** `mix credo --strict`",
            "**after_doing #1 timed out:** `mix test`",
            "the tile moves to the top of **Needs you** until a newer attempt starts",
            "The agent's live panel lists each hook run under its task.",
            "Hook output is never shown",
            "read-only members included"
          ] do
        assert unreleased =~ phrase, "CHANGELOG.md's entry lost #{phrase}"

        html_phrase =
          phrase
          |> String.replace(~r/\*\*([^*]+)\*\*/, "<strong>\\1</strong>")
          |> String.replace(~r/`([^`]+)`/, "<code>\\1</code>")

        assert body =~ html_phrase, "priv/changelog/body.html's entry lost #{phrase}"
      end

      refute unreleased =~ "until a later release"
      refute body =~ "until a later release"
    end

    test "the priv/docs copies served at /docs match the guides" do
      for doc <- [@workflow, @hook_guide] do
        assert File.read!(doc) == "priv" |> Path.join(doc) |> File.read!(),
               "priv/#{doc} differs from #{doc}"
      end
    end
  end
end
