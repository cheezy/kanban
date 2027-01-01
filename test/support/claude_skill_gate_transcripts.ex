defmodule Kanban.ClaudeSkillGateTranscripts do
  @moduledoc """
  Builds the session transcripts that the tests of the skill gate read, in the
  shapes Claude Code writes them. `Kanban.ClaudeSkillGateCase` imports it into
  each test module.

  Every `at` is in seconds from the transcript's start, `ctx.base`.
  """

  def write_transcript(ctx, entries), do: File.write!(ctx.transcript, encode(entries))

  def subagent_transcript(ctx, agent) do
    dir = Path.join([Path.dirname(ctx.transcript), "s1", "subagents"])
    File.mkdir_p!(dir)
    Path.join(dir, "agent-#{agent}.jsonl")
  end

  # A gate that opens it fails, and a failing gate lets the call through. The time goes
  # last: File.chmod!/2 sets it to now.
  def unreadable_transcript(ctx, agent, at) do
    path = subagent_transcript(ctx, agent)
    File.write!(path, "{}\n")
    File.chmod!(path, 0o000)
    File.touch!(path, unix(ctx, at))
  end

  def two_reviews(ctx, task) do
    claimed(ctx, task, 0) ++
      returned_dispatch(ctx, "stride:task-reviewer", 10, "review #{task}") ++
      returned_dispatch(ctx, "stride:task-reviewer", 20, "review #{task}, round 2")
  end

  def encode(entries), do: Enum.map_join(entries, &(Jason.encode!(&1) <> "\n"))

  def loads(ctx, names, at),
    do: Enum.with_index(names, fn name, i -> load(ctx, name, at + i) end)

  # The shapes Claude Code writes: a Skill tool result, a typed slash command,
  # a compaction boundary, a Bash tool call and an Agent tool call.
  def load(ctx, name, at) do
    %{
      "type" => "user",
      "timestamp" => iso(ctx, at),
      "message" => %{
        "role" => "user",
        "content" => [%{"type" => "tool_result", "content" => "Launching skill: #{name}"}]
      },
      "toolUseResult" => %{"success" => true, "commandName" => name}
    }
  end

  def failed_load(ctx, name, at) do
    %{
      "type" => "user",
      "timestamp" => iso(ctx, at),
      "message" => %{
        "role" => "user",
        "content" => [
          %{"type" => "tool_result", "is_error" => true, "content" => "Unknown skill: #{name}"}
        ]
      },
      "toolUseResult" => %{"success" => false, "commandName" => name}
    }
  end

  # A Skill tool call and, unless :none, its result: :unknown_shape has no
  # toolUseResult the gate knows, :error is a failed load.
  def skill_call(ctx, name, at, result) do
    id = "toolu_#{System.unique_integer([:positive])}"
    call = tool_call(ctx, at, "Skill", %{"skill" => name}, id)

    item = %{
      "type" => "tool_result",
      "tool_use_id" => id,
      "content" => "Launching skill: #{name}"
    }

    case result do
      :none -> [call]
      :unknown_shape -> [call, tool_result(ctx, at, item, %{"status" => "loaded"})]
      :error -> [call, tool_result(ctx, at, Map.put(item, "is_error", true), %{})]
    end
  end

  def tool_result(ctx, at, item, use_result) do
    %{
      "type" => "user",
      "timestamp" => iso(ctx, at),
      "message" => %{"role" => "user", "content" => [item]},
      "toolUseResult" => use_result
    }
  end

  def typed(ctx, name, at) do
    content = "<command-name>/#{name}</command-name>\n<command-message>#{name}</command-message>"

    %{
      "type" => "user",
      "timestamp" => iso(ctx, at),
      "message" => %{"role" => "user", "content" => content}
    }
  end

  def compaction(ctx, at) do
    %{
      "type" => "system",
      "subtype" => "compact_boundary",
      "content" => "Conversation compacted",
      "timestamp" => iso(ctx, at)
    }
  end

  # A claim call and its result, which names the claimed task.
  def claimed(ctx, identifier, at) do
    id = "toolu_#{System.unique_integer([:positive])}"

    call =
      tool_call(ctx, at, "Bash", %{"command" => ~S(curl -s -X POST "$URL/api/tasks/claim")}, id)

    content = Jason.encode!(%{"data" => %{"identifier" => identifier}})
    item = %{"type" => "tool_result", "tool_use_id" => id, "content" => content}
    [call, tool_result(ctx, at, item, %{})]
  end

  def claim(ctx, at), do: bash_call(ctx, ~S(curl -s -X POST "$URL/api/tasks/claim"), at)

  def bash_call(ctx, command, at), do: tool_call(ctx, at, "Bash", %{"command" => command})

  def board_read(ctx, at, input),
    do:
      tool_call(
        ctx,
        at,
        "mcp__claude-artifacts__read_file",
        Map.put(input, "slug", "092b31aa-ce81-4c06-b13b-50b421ad1bbf")
      )

  def dispatch(ctx, type, at),
    do: tool_call(ctx, at, "Agent", %{"subagent_type" => type, "prompt" => "review"})

  # An agent dispatch and its result: a run that has returned.
  def returned_dispatch(ctx, type, at, prompt) do
    id = "toolu_#{System.unique_integer([:positive])}"
    call = tool_call(ctx, at, "Agent", %{"subagent_type" => type, "prompt" => prompt}, id)
    item = %{"type" => "tool_result", "tool_use_id" => id, "content" => "findings: none"}
    [call, tool_result(ctx, at, item, %{})]
  end

  def tool_call(ctx, at, name, input, id \\ nil) do
    item = %{"type" => "tool_use", "name" => name, "input" => input}

    %{
      "type" => "assistant",
      "timestamp" => iso(ctx, at),
      "message" => %{
        "role" => "assistant",
        "content" => [if(id, do: Map.put(item, "id", id), else: item)]
      }
    }
  end

  def iso(ctx, at), do: ctx.base |> DateTime.add(at, :second) |> DateTime.to_iso8601()

  def unix(ctx, at), do: ctx.base |> DateTime.add(at, :second) |> DateTime.to_unix()

  def board_read_text(ctx, at, path, text) do
    id = "toolu_#{System.unique_integer([:positive])}"

    call =
      tool_call(
        ctx,
        at,
        "mcp__claude-artifacts__read_file",
        %{"slug" => "092b31aa-ce81-4c06-b13b-50b421ad1bbf", "path" => path},
        id
      )

    item = %{
      "type" => "tool_result",
      "tool_use_id" => id,
      "content" => [
        %{"type" => "text", "text" => "<untrusted-document-1>#{text}</untrusted-document-1>"}
      ]
    }

    [call, tool_result(ctx, at, item, %{})]
  end
end
