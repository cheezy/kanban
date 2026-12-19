defmodule KanbanWeb.HooksList do
  @moduledoc """
  The hook runs of one claim (Live Agent View design, section 7.4), from the
  `hooks` of a `Kanban.Agents.LivePanel` card (`Steps.hook_run/0`).

  One row per run, oldest first as the card gives them: the hook and its
  attempt, its state as an icon and a word, and its duration. A running row
  shows when it started and the time elapsed at render. A run whose end was
  never reported, because the next attempt started or the claim ended, shows
  "No result reported", never Running.

  A failed or timed-out run shows its failing command as stored, which is
  already redacted. A hook run carries no output, so there is none to show, and
  the list names the file on the agent's machine that holds it.

  A polite live region announces the newest run's start, pass or failure.
  Nothing that changes on every render, such as an elapsed time, is in it.
  """
  use KanbanWeb, :html

  import KanbanWeb.StepTracker, only: [running_time: 1, state_icon: 1]

  alias KanbanWeb.AgentHookOutcome
  alias KanbanWeb.StepTracker

  @doc """
  Renders the list, or one line when no hook has run.

  ## Attrs

    * `runs` - the card's `hooks`, oldest first.
    * `now` - the time a running row's elapsed time is measured to; `nil`
      means `DateTime.utc_now/0` at render.
  """
  attr :runs, :list, required: true
  attr :now, :any, default: nil

  def hooks_list(assigns) do
    assigns = assign(assigns, now: assigns.now || DateTime.utc_now())

    ~H"""
    <div data-hooks-list style="min-width: 0;">
      <p class="sr-only" role="status" aria-live="polite" data-hooks-announcement>
        {announcement(@runs)}
      </p>
      <p :if={@runs == []} data-hooks-empty style={StepTracker.empty_style()}>
        {gettext("No hooks have run yet.")}
      </p>
      <ol
        :if={@runs != []}
        aria-label={gettext("Hook runs")}
        style="list-style: none; margin: 0; padding: 0;"
      >
        <.run :for={run <- @runs} run={run} state={run_state(run)} now={@now} />
      </ol>
      <p
        :if={@runs != []}
        data-hooks-output-note
        style="margin: 8px 0 0; font-size: 11px; color: var(--ink-2); overflow-wrap: anywhere;"
      >
        {output_note("<hook>")}
      </p>
    </div>
    """
  end

  attr :run, :map, required: true
  attr :state, :atom, required: true
  attr :now, :any, required: true

  defp run(assigns) do
    ~H"""
    <li
      data-hook-run={@run.hook}
      data-state={@state}
      title={output_note(@run.hook)}
      style={[
        "display: flex; flex-wrap: wrap; align-items: center; gap: 4px 12px;",
        "min-width: 0; padding: 8px 0; border-top: 1px solid var(--line);"
      ]}
    >
      <span
        data-hook-ref
        style={[
          "font-family: var(--font-mono); font-size: 12px; font-weight: 600;",
          "color: var(--ink); flex: 1 1 120px; min-width: 0; overflow-wrap: anywhere;"
        ]}
      >
        {AgentHookOutcome.hook_ref(@run)}
      </span>
      <span style="display: inline-flex; flex-wrap: wrap; align-items: center; gap: 2px 12px;">
        <span style="display: inline-flex; align-items: center; gap: 4px;">
          <.state_icon state={@state} />
          <span data-hook-state style={StepTracker.state_style(@state)}>{state_label(@state)}</span>
        </span>
        <.running_time :if={@state == :running} started_at={@run.started_at} now={@now} />
        <span :if={@state != :running} data-hook-duration style={StepTracker.time_style()}>
          {StepTracker.duration(@run.duration_ms) || "—"}
        </span>
      </span>
      <.failing_command :if={@state in [:failed, :timed_out]} command={@run.failed_command} />
    </li>
    """
  end

  @doc """
  Renders a hook's failing command in monospace on a line of its own, or
  nothing when none was reported. It wraps anywhere, so 200 characters without
  a space stay inside a phone's width.
  """
  attr :command, :string, required: true

  def failing_command(assigns) do
    ~H"""
    <div :if={@command not in [nil, ""]} style="flex: 1 0 100%; min-width: 0;">
      <code
        data-failing-command
        style={[
          "display: inline-block; min-width: 0; max-width: 100%;",
          "font-family: var(--font-mono); font-size: 11px;",
          "color: var(--ink); background: var(--surface-2);",
          "border: 1px solid var(--line); border-radius: 4px; padding: 2px 6px;",
          "white-space: pre-wrap; overflow-wrap: anywhere;"
        ]}
      >{@command}</code>
    </div>
    """
  end

  @doc """
  What a run shows: `:running`, `:passed`, `:failed`, `:timed_out`,
  `:skipped`, or `:no_result` for a run that started and never reported an end.
  """
  @spec run_state(map()) ::
          :running | :passed | :failed | :timed_out | :skipped | :no_result
  def run_state(%{state: "started", running: false}), do: :no_result
  def run_state(run), do: AgentHookOutcome.kind(run)

  @doc """
  The text of the live region: the newest run and what became of it, or an
  empty string when there is nothing to announce.
  """
  @spec announcement([map()]) :: String.t()
  def announcement(runs) do
    case List.last(runs) do
      nil -> ""
      run -> announce(run_state(run), run)
    end
  end

  defp announce(state, _run) when state in [:skipped, :no_result], do: ""

  defp announce(_state, run),
    do: AgentHookOutcome.label(%{run | duration_ms: nil, failed_command: nil})

  defp state_label(:running), do: gettext("Running")
  defp state_label(:passed), do: gettext("Passed")
  defp state_label(:failed), do: gettext("Failed")
  defp state_label(:timed_out), do: gettext("Timed out")
  defp state_label(:skipped), do: gettext("Skipped")
  defp state_label(:no_result), do: gettext("No result reported")

  defp output_note(hook) do
    gettext("The hook's output stays on the agent's machine, in %{path}.",
      path: ".stride/.hook-result-#{hook}.json"
    )
  end
end
