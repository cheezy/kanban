defmodule Kanban.AgentActivity.ReportTelemetry do
  @moduledoc """
  The telemetry `Kanban.AgentActivity` emits for an accepted activity report.

    * `[:kanban, :api, :agent_activity_recorded]` once per distinct step and
      state the report carries, in the order each first appears, with
      `count` the number of its events of that step and state, so the counts
      add up to the report's `accepted`. A heartbeat is step `:heartbeat` and
      state `:none`; a wait for the user is step `:user_wait`, without its kind.
    * `[:kanban, :api, :hook_outcome_recorded]` once per hook step event
      whose state is `finished` or `failed`, with `count` 1 and the event's
      `duration_ms` when it sent one. Metadata is the `hook`, its `status`
      (`:passed` for finished, `:timed_out` for failed with reason code
      `timed_out`, else `:failed`) and `source` `:live`. A started or skipped
      hook event emits none. `emit_result_outcome/1` emits the same event
      with `source` `:result_payload` for an outcome stored from a
      `*_result` payload, whose `hook` may also be `:after_goal`.

  Every tag is an atom from a fixed map here, never made from input, and no
  command, reason, agent name or task title is ever sent.
  """

  @step_tags %{
    "heartbeat" => :heartbeat,
    "user_wait" => :user_wait,
    "claim" => :claim,
    "before_doing" => :before_doing,
    "explorer" => :explorer,
    "planner" => :planner,
    "implementation" => :implementation,
    "reviewer" => :reviewer,
    "after_doing" => :after_doing,
    "complete" => :complete,
    "before_review" => :before_review,
    "review_gate" => :review_gate,
    "after_review" => :after_review
  }
  @state_tags %{
    nil => :none,
    "started" => :started,
    "finished" => :finished,
    "failed" => :failed,
    "skipped" => :skipped
  }
  @hook_tags %{
    "before_doing" => :before_doing,
    "after_doing" => :after_doing,
    "before_review" => :before_review,
    "after_review" => :after_review,
    "after_goal" => :after_goal
  }

  @doc "Emits both events for an accepted report's `events`, in the order sent."
  @spec emit([map()]) :: :ok
  def emit(events) do
    emit_recorded(events)
    Enum.each(events, &emit_hook_outcome/1)
  end

  @doc false
  # The tag maps' keys, so a test can check they cover every accepted value.
  def tag_keys, do: {Map.keys(@step_tags), Map.keys(@state_tags), Map.keys(@hook_tags)}

  defp emit_recorded(events) do
    events
    |> Enum.map(&{Map.fetch!(@step_tags, &1.step), Map.fetch!(@state_tags, &1.state)})
    |> tally_in_order()
    |> Enum.each(fn {{step, state}, count} ->
      Kanban.Telemetry.emit(
        [:kanban, :api, :agent_activity_recorded],
        %{count: count},
        %{step: step, state: state}
      )
    end)
  end

  # Counts each distinct pair, keeping the order in which it first appears.
  defp tally_in_order(pairs) do
    counts = Enum.frequencies(pairs)
    pairs |> Enum.uniq() |> Enum.map(&{&1, Map.fetch!(counts, &1)})
  end

  @doc """
  Emits `hook_outcome_recorded` with source `:result_payload` for one outcome
  `Kanban.AgentActivity.ResultOutcomes` stored from a `*_result` payload.
  """
  @spec emit_result_outcome(map()) :: :ok
  def emit_result_outcome(event), do: emit_hook_outcome(event, :result_payload)

  defp emit_hook_outcome(event, source \\ :live)

  defp emit_hook_outcome(%{step: step, state: state} = event, source)
       when is_map_key(@hook_tags, step) and state in ["finished", "failed"] do
    Kanban.Telemetry.emit(
      [:kanban, :api, :hook_outcome_recorded],
      measurements(event),
      %{hook: Map.fetch!(@hook_tags, step), status: status(event), source: source}
    )
  end

  defp emit_hook_outcome(_event, _source), do: :ok

  defp measurements(%{duration_ms: nil}), do: %{count: 1}
  defp measurements(%{duration_ms: ms}), do: %{count: 1, duration_ms: ms}

  defp status(%{state: "finished"}), do: :passed
  defp status(%{state: "failed", reason_code: "timed_out"}), do: :timed_out
  defp status(%{state: "failed"}), do: :failed
end
