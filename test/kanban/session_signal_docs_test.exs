defmodule Kanban.SessionSignalDocsTest do
  @moduledoc """
  Pins the session signal sections of the workflow guides (W3260) to the API
  page and the configured Silent threshold, so the guides and the API page
  agree on the endpoint, the hashed session key, the `202` answer, the limits
  and when the plugin sends a signal, and the `priv/docs` copies served at
  `/docs` match the guides. (The plugin itself lives in the separate,
  gitignored `stride/` repository, so it is not read here.)
  """
  use ExUnit.Case, async: true

  @api_page "docs/api/post_agent_sessions_signal.md"
  @workflow "docs/AI-WORKFLOW.md"
  @hook_guide "docs/AGENT-HOOK-EXECUTION-GUIDE.md"

  defp section(path, heading) do
    [_, rest] = path |> File.read!() |> String.split(heading <> "\n", parts: 2)
    rest |> String.split(~r/\n###? /, parts: 2) |> hd()
  end

  defp workflow_section, do: section(@workflow, "### Signals While You Work Between Tasks")

  defp hook_section,
    do: section(@hook_guide, "### Session Signals While No Task Is Claimed")

  test "both guides link the signal API page and give its 202 answer" do
    api = File.read!(@api_page)
    assert api =~ "# POST /api/agent_sessions/signal"
    assert api =~ ~s|"directive": null|

    for doc <- [workflow_section(), hook_section()] do
      assert doc =~ "](api/post_agent_sessions_signal.md)"
      assert doc =~ ~s|`202` with `{"directive": null}`|
      assert doc =~ "`directive` is always `null` for now"
    end
  end

  test "both guides send the SHA-256 of the session id and never the id" do
    api = File.read!(@api_page)
    assert api =~ "The SHA-256 hash of your session's id"
    assert api =~ "a raw session id is refused with `422`"

    assert workflow_section() =~
             "`session_key` is the SHA-256 hash of your session's id, never the id itself"

    assert workflow_section() =~ "a raw id is refused with `422`"
    assert hook_section() =~ "the SHA-256 of the session id and never the id itself"
  end

  test "both guides say the plugin signals at most once a minute while no task is claimed" do
    assert workflow_section() =~
             "On the heartbeat path, while the session holds no claimed task, it sends a session signal at most once a minute, with the SHA-256 of the session id and never the id."

    assert hook_section() =~
             "when no task is claimed and the last signal went out more than 60 seconds ago, so at most once a minute"

    for doc <- [workflow_section(), hook_section()] do
      assert doc =~ "its parent's session is the one shown"
    end
  end

  test "the guides give the API page's limits and the configured Silent threshold" do
    api = File.read!(@api_page)
    assert api =~ "Each API token may send 60 signals a minute"
    assert api =~ "A token may hold at most 20 live sessions"
    assert File.read!("config/config.exs") =~ "silent_minutes: 30, stuck_minutes: 60"

    assert workflow_section() =~ "Each token may send 60 signals a minute"
    assert workflow_section() =~ "A token may hold 20 live sessions"
    assert workflow_section() =~ "a session with no signal for 30 minutes is removed"
    assert hook_section() =~ "Over 60 signals a minute for a token"
    assert hook_section() =~ "past 20 live sessions for a token"
    assert hook_section() =~ "until 30 minutes pass with no signal"

    for doc <- [workflow_section(), hook_section()] do
      assert doc =~ "`too_many_sessions`"
    end
  end

  test "the guides promise the apps only the working count and use placeholders" do
    assert workflow_section() =~ "**In the Stride apps** only the working count changes."
    assert workflow_section() =~ "The values above are placeholders."
    refute workflow_section() =~ ~r/"session_key": "[0-9a-f]{64}"/

    for doc <- [workflow_section(), hook_section()] do
      refute doc =~ "Silent"
      refute doc =~ "Quiet"
    end
  end

  test "the CHANGELOG Unreleased entry is mirrored in priv/changelog/body.html" do
    [_, unreleased] =
      "CHANGELOG.md" |> File.read!() |> String.split("## [Unreleased]\n", parts: 2)

    unreleased = unreleased |> String.split(~r/\n## \[/, parts: 2) |> hd()

    [_, body] =
      "priv/changelog/body.html" |> File.read!() |> String.split("[Unreleased]", parts: 2)

    body = body |> String.split("<section", parts: 2) |> hd() |> String.replace(~r/\s+/, " ")

    assert unreleased =~ "- **An agent working between tasks is no longer shown as Idle.**"

    assert body =~
             "<strong>An agent working between tasks is no longer shown as Idle.</strong>"

    for phrase <- [
          "at most once a minute",
          "POST /api/agent_sessions/signal",
          "with the SHA-256 of the session id and never the id",
          "the last 30 minutes is",
          "counts toward Working, never Idle",
          "GET /api/me/agents",
          "`between_tasks`"
        ] do
      assert unreleased =~ phrase, "CHANGELOG.md's entry lost #{phrase}"

      html_phrase =
        phrase
        |> String.replace(~r/`([^`]+)`/, "<code>\\1</code>")
        |> String.replace(
          "POST /api/agent_sessions/signal",
          "<code>POST /api/agent_sessions/signal</code>"
        )
        |> String.replace("GET /api/me/agents", "<code>GET /api/me/agents</code>")

      assert body =~ html_phrase, "priv/changelog/body.html's entry lost #{phrase}"
    end
  end

  test "the priv/docs copies served at /docs match the guides" do
    for doc <- [@workflow, @hook_guide] do
      assert File.read!(doc) == "priv" |> Path.join(doc) |> File.read!(),
             "priv/#{doc} differs from #{doc}"
    end
  end
end
