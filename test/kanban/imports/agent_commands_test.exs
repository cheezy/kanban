defmodule Kanban.Imports.AgentCommandsTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.AgentCommands
  alias KanbanWeb.ImportLive.RewriteList

  doctest AgentCommands

  @guide Path.expand("../../../docs/imports.md", __DIR__)
  @fixture Path.expand("../../support/fixtures/imports/agent_commands/entry_points.json", __DIR__)

  defp fixture_entries do
    @fixture |> File.read!() |> Jason.decode!() |> Map.fetch!("entries")
  end

  # Runtimes compared as strings: the fixture's text is never made an atom.
  defp entries_by_runtime do
    Map.new(AgentCommands.entries(), &{Atom.to_string(&1.runtime), &1})
  end

  describe "the entry-point fixture" do
    test "Each entry matches its fixture" do
      fixture = fixture_entries()
      entries = entries_by_runtime()

      assert Enum.map(fixture, & &1["runtime"]) |> Enum.sort() ==
               entries |> Map.keys() |> Enum.sort()

      for pinned <- fixture do
        entry = Map.fetch!(entries, pinned["runtime"])

        assert entry.plugin == pinned["plugin"]
        assert entry.entry_point == pinned["entry_point"]
        assert AgentCommands.command(entry.runtime, pinned["example_ids"]) == pinned["example"]
      end
    end

    test "every runtime listed has a fixture entry and the default is one of them" do
      runtimes = fixture_entries() |> Enum.map(& &1["runtime"]) |> MapSet.new()

      for runtime <- AgentCommands.runtimes(),
          do: assert(MapSet.member?(runtimes, Atom.to_string(runtime)))

      assert AgentCommands.default_runtime() in AgentCommands.runtimes()
    end
  end

  describe "the import guide" do
    # Its heading keeps the name of the first runtime, because links outside the
    # repository point at it (docs/doc-link-contract.md).
    test "presents the rewrite step as every runtime's, not only Claude Code's" do
      guide = guide()
      step = rewrite_step(guide)

      for runtime <- AgentCommands.runtimes(),
          do: assert(step =~ RewriteList.runtime_name(runtime))

      assert step =~ "The step is for every supported agent, not only Claude Code"
      refute guide =~ "[Rewrite with Claude Code]"
    end

    # What each plugin's rewrite-drafter is told; the plugins are in their own
    # repositories, so the names are pinned here.
    test "names the runtimes whose agent does not read PDF files" do
      step = guide() |> rewrite_step()

      assert step =~
               "in Codex CLI, GitHub Copilot CLI and Pi the agent does not read PDF files"

      assert step =~ "check the drafted tasks against each PDF yourself"
    end
  end

  # The guide with each run of white space as one space, so a line break in a
  # sentence does not matter.
  defp guide, do: @guide |> File.read!() |> String.replace(~r/\s+/, " ")

  defp rewrite_step(guide) do
    [_before, rest] = String.split(guide, "### 6. Rewrite with Claude Code ", parts: 2)
    rest |> String.split(" ### ", parts: 2) |> hd()
  end

  describe "from_param/1" do
    test "finds each runtime by its name, in the order the page offers them" do
      assert AgentCommands.runtimes() == [
               :claude_code,
               :codex_cli,
               :copilot_cli,
               :gemini_cli,
               :opencode,
               :pi
             ]

      for {name, runtime} <- [
            {"claude_code", :claude_code},
            {"codex_cli", :codex_cli},
            {"copilot_cli", :copilot_cli},
            {"gemini_cli", :gemini_cli},
            {"opencode", :opencode},
            {"pi", :pi}
          ],
          do: assert(AgentCommands.from_param(name) == {:ok, runtime})
    end

    test "Unknown runtime is not offered" do
      refute :unknown_cli in AgentCommands.runtimes()

      # "ok" is an atom that exists, but no runtime.
      for param <- [
            "unknown_cli",
            "ok",
            "",
            "Codex_CLI",
            nil,
            1,
            %{"codex_cli" => "1"},
            :codex_cli
          ],
          do: assert(AgentCommands.from_param(param) == :error)
    end
  end

  describe "entry/1" do
    test "returns the entry of a known runtime" do
      assert {:ok, %{plugin: "stride-import"}} = AgentCommands.entry(:claude_code)
    end

    test "returns :error for a runtime with no entry" do
      assert AgentCommands.entry(:unknown_cli) == :error
    end
  end

  describe "command/2" do
    test "puts one id after the entry point" do
      assert AgentCommands.command(:claude_code, [7]) == "/stride-import:rewrite-epic 7"
    end

    test "raises for an id that is not a positive integer" do
      assert_raise FunctionClauseError, fn -> AgentCommands.command(:claude_code, ["7"]) end
      assert_raise FunctionClauseError, fn -> AgentCommands.command(:claude_code, [0]) end
    end

    test "raises for no ids or an unknown runtime" do
      # Built at run time: a literal [] is a type warning, not a test.
      no_ids = Enum.reject([7], &(&1 == 7))
      assert_raise FunctionClauseError, fn -> AgentCommands.command(:claude_code, no_ids) end
      assert_raise MatchError, fn -> AgentCommands.command(:unknown_cli, [7]) end
    end
  end
end
