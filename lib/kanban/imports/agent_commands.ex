defmodule Kanban.Imports.AgentCommands do
  @moduledoc """
  The command the run page shows for starting a rewrite in the team's agent
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.5, 16.1 and 16A.3).

  Each agent runtime that has an import plugin variant has one entry: the
  plugin, and the entry point the importer types, followed by the ids of
  the rewrites to run (`/stride-import:rewrite-epic 41 42` in Claude Code).
  A runtime is added here together with its variant.

  The plugin repositories are not part of this checkout, so no test here
  can read their READMEs. The entry points are pinned instead in the
  checked-in fixture `test/support/fixtures/imports/agent_commands/`, which
  `test/kanban/imports/agent_commands_test.exs` compares with this module,
  and each variant's own tests compare its README with a copy of it.

  A command carries rewrite ids and nothing else: never a token, a key or
  any Jira text.
  """

  @typedoc "An agent runtime with an import plugin variant."
  @type runtime :: :claude_code | :codex_cli | :copilot_cli | :gemini_cli | :opencode | :pi

  @typedoc "A runtime's plugin and the entry point that starts a rewrite."
  @type entry :: %{runtime: runtime(), plugin: String.t(), entry_point: String.t()}

  @entries [
    %{runtime: :claude_code, plugin: "stride-import", entry_point: "/stride-import:rewrite-epic"},
    %{
      runtime: :codex_cli,
      plugin: "stride-codex-import",
      entry_point: "$stride-import-rewrite-epic"
    },
    %{
      runtime: :copilot_cli,
      plugin: "stride-copilot-import",
      entry_point: "/stride-import-rewrite-epic"
    },
    %{runtime: :gemini_cli, plugin: "stride-gemini-import", entry_point: "/rewrite-epic"},
    %{runtime: :opencode, plugin: "stride-opencode-import", entry_point: "/rewrite-epic"},
    %{
      runtime: :pi,
      plugin: "stride-pi-import",
      entry_point: "/skill:stride-import-rewrite-epic"
    }
  ]

  @doc "Every runtime's entry, in the order the run page offers them."
  @spec entries() :: [entry()]
  def entries, do: @entries

  @doc "The runtimes that have an entry."
  @spec runtimes() :: [runtime()]
  def runtimes, do: Enum.map(@entries, & &1.runtime)

  @doc "The runtime the run page shows first."
  @spec default_runtime() :: runtime()
  def default_runtime, do: :claude_code

  @doc """
  The runtime a browser names as `param`, or `:error` for anything else.
  Compared as text, so what a browser sends is never made an atom.

      iex> Kanban.Imports.AgentCommands.from_param("codex_cli")
      {:ok, :codex_cli}
  """
  @spec from_param(term()) :: {:ok, runtime()} | :error
  def from_param(param) do
    case Enum.find(runtimes(), &(Atom.to_string(&1) == param)) do
      nil -> :error
      runtime -> {:ok, runtime}
    end
  end

  @doc """
  The entry of `runtime`, or `:error` for a runtime with none.
  """
  @spec entry(atom()) :: {:ok, entry()} | :error
  def entry(runtime) when is_atom(runtime) do
    case Enum.find(@entries, &(&1.runtime == runtime)) do
      nil -> :error
      entry -> {:ok, entry}
    end
  end

  @doc """
  The command that runs the rewrites `rewrite_ids` (one or more positive
  integer ids) in `runtime`: its entry point, then the ids, space-separated.

      iex> Kanban.Imports.AgentCommands.command(:claude_code, [41, 42])
      "/stride-import:rewrite-epic 41 42"

  Raises for an unknown runtime, an empty list or an id that is not a
  positive integer: each is a bug in the caller.
  """
  @spec command(runtime(), [pos_integer(), ...]) :: String.t()
  def command(runtime, [_ | _] = rewrite_ids) when is_atom(runtime) do
    {:ok, %{entry_point: entry_point}} = entry(runtime)
    Enum.join([entry_point | Enum.map(rewrite_ids, &id/1)], " ")
  end

  defp id(id) when is_integer(id) and id > 0, do: Integer.to_string(id)
end
