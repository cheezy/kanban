defmodule KanbanWeb.AgentHookOutcome do
  @moduledoc """
  The last hook outcome and the Failed marker on a live roster card (Live
  Agent View design, section 23, Phase 8; sections 6, 11.3, 16 and 21).

  `line/1` renders one held task's newest hook event, read from the
  `last_hook_outcome` of a `current_tasks` entry (`Kanban.AgentActivity.Steps`):
  "after_doing #2 running", "after_doing #2 passed · 48s",
  "after_doing #1 failed: mix credo --strict" or
  "after_doing #1 timed out: mix test". The hook name and the failing command
  are data and are never translated; the words around them are. The command is
  the stored, already redacted text, rendered in monospace through HEEx
  escaping only, never `raw/1`, Markdown or links. No hook output exists to
  show, and none is shown.

  `failed_marker/1` renders the Failed state of an agent (`Agent.failed`) as a
  warning icon and the word Failed in the status danger tokens, with an
  accessible name, so colour is never the only signal. Every part is
  separated by weight, never opacity (D214).
  """
  use KanbanWeb, :html

  alias KanbanWeb.AgentStepChip

  @doc """
  Renders the last hook outcome of one held task, or nothing when the entry
  carries none (a plain map, or a claim with no hook event).

  ## Attrs

    * `entry` — a `current_tasks` entry with `:identifier` and, on the roster,
      `:last_hook_outcome`.
  """
  attr :entry, :map, required: true

  def line(assigns) do
    outcome = outcome(assigns.entry)
    kind = outcome && kind(outcome)

    assigns =
      assign(assigns,
        outcome: outcome,
        kind: kind,
        label: outcome && label(outcome),
        command: outcome && command(kind, outcome)
      )

    ~H"""
    <div
      :if={@outcome}
      data-agent-hook-outcome
      data-hook={@outcome.hook}
      data-state={@kind}
      role="group"
      aria-label={gettext("Last hook outcome of %{task}", task: @entry.identifier)}
      style={line_style(@kind)}
    >
      <span :if={problem?(@kind)} aria-hidden="true" style="display: inline-flex;">
        <.icon name="hero-exclamation-circle" class="size-3.5" />
      </span>
      <span data-agent-hook-outcome-label style="font-weight: 600;">{@label}</span>
      <code
        :if={@command}
        data-agent-hook-command
        style={[
          "font-family: var(--font-mono); font-size: 11px;",
          "color: var(--ink); background: var(--surface-2);",
          "padding: 1px 5px; border-radius: 4px;",
          "white-space: normal; overflow-wrap: anywhere; word-break: break-word;",
          "min-width: 0; max-width: 100%;"
        ]}
      >{@command}</code>
    </div>
    """
  end

  @doc """
  Renders the Failed state of an agent: a warning icon and the word Failed,
  with an accessible name.
  """
  def failed_marker(assigns) do
    ~H"""
    <span
      data-agent-failed
      role="img"
      aria-label={gettext("Failed: a hook failed on a task this agent holds")}
      title={gettext("Failed: a hook failed on a task this agent holds")}
      style={[
        "display: inline-flex; align-items: center; gap: 3px; flex-shrink: 0;",
        "padding: 2px 7px; border-radius: 999px;",
        "font-size: 11px; font-weight: 600;",
        "color: var(--st-blocked); background: var(--st-blocked-soft);"
      ]}
    >
      <span aria-hidden="true" style="display: inline-flex;">
        <.icon name="hero-exclamation-triangle" class="size-3.5" />
      </span>
      <span aria-hidden="true">{pgettext("agent status", "Failed")}</span>
    </span>
    """
  end

  @doc """
  True when the agent is in the Failed state. Read with `Map.get` because the
  roster card also takes plain maps that carry no `failed`.
  """
  @spec failed?(map()) :: boolean()
  def failed?(agent), do: Map.get(agent, :failed) == true

  @doc """
  The entry's last hook outcome when it is one the card can show, else nil.
  """
  @spec outcome(map()) :: map() | nil
  def outcome(entry) do
    case Map.get(entry, :last_hook_outcome) do
      %{hook: hook, state: state} = outcome
      when is_binary(hook) and state in ~w(started finished failed skipped) ->
        outcome

      _none ->
        nil
    end
  end

  @doc """
  What an outcome shows: `:running`, `:passed`, `:failed`, `:timed_out` or
  `:skipped`.
  """
  @spec kind(map()) :: :running | :passed | :failed | :timed_out | :skipped
  def kind(%{state: "started"}), do: :running
  def kind(%{state: "finished"}), do: :passed
  def kind(%{state: "failed", timed_out: true}), do: :timed_out
  def kind(%{state: "failed"}), do: :failed
  def kind(%{state: "skipped"}), do: :skipped

  @doc """
  The translated label of an outcome: "after_doing #2 passed · 48s". A failed
  or timed-out outcome with a command ends in a colon, for the command after it.
  """
  @spec label(map()) :: String.t()
  def label(outcome) do
    kind = kind(outcome)
    detail = if kind == :passed, do: seconds(outcome), else: command(kind, outcome)
    kind_label(kind, hook_ref(outcome), detail)
  end

  defp kind_label(:running, hook, _detail), do: gettext("%{hook} running", hook: hook)
  defp kind_label(:passed, hook, nil), do: gettext("%{hook} passed", hook: hook)

  defp kind_label(:passed, hook, seconds) do
    gettext("%{hook} passed · %{duration}",
      hook: hook,
      duration: AgentStepChip.short_duration(seconds)
    )
  end

  defp kind_label(:failed, hook, nil), do: gettext("%{hook} failed", hook: hook)
  defp kind_label(:failed, hook, _command), do: gettext("%{hook} failed:", hook: hook)
  defp kind_label(:timed_out, hook, nil), do: gettext("%{hook} timed out", hook: hook)
  defp kind_label(:timed_out, hook, _command), do: gettext("%{hook} timed out:", hook: hook)
  defp kind_label(:skipped, hook, _detail), do: gettext("%{hook} skipped", hook: hook)

  @doc """
  The hook and its attempt, never translated: "after_doing #2", or the hook
  alone when the outcome carries no attempt.
  """
  @spec hook_ref(map()) :: String.t()
  def hook_ref(%{hook: hook, attempt: attempt}) when is_integer(attempt),
    do: "#{hook} ##{attempt}"

  def hook_ref(%{hook: hook}), do: hook

  defp seconds(outcome) do
    case Map.get(outcome, :duration_ms) do
      ms when is_integer(ms) and ms >= 0 -> div(ms, 1000)
      _none -> nil
    end
  end

  defp command(kind, outcome) when kind in [:failed, :timed_out] do
    case Map.get(outcome, :failed_command) do
      command when is_binary(command) and command != "" -> command
      _none -> nil
    end
  end

  defp command(_kind, _outcome), do: nil

  defp problem?(kind), do: kind in [:failed, :timed_out]

  defp line_style(kind) do
    base =
      "display: flex; flex-wrap: wrap; align-items: center; gap: 4px 6px;" <>
        "min-width: 0; max-width: 100%; font-size: 11px; font-weight: 500;"

    if problem?(kind) do
      base <>
        "padding: 4px 8px; border-radius: 6px;" <>
        "color: var(--st-blocked); background: var(--st-blocked-soft);"
    else
      base <> "color: var(--ink-2);"
    end
  end
end
