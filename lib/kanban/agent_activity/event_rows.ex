defmodule Kanban.AgentActivity.EventRows do
  @moduledoc """
  Builds the `agent_activity_events` rows for a valid activity report
  (`Kanban.AgentActivity.Report`), for `Kanban.AgentActivity` to insert.

  Each step event becomes one row with source `live`; a heartbeat and a
  `user_wait` become none. A step event's `at` is kept as `occurred_at` when it
  is within five minutes of the receive time; otherwise the receive time is
  stored and `clock_skew` is true.

  Every `reason` and `failed_command` passes through
  `Kanban.AgentActivity.Redactor.redact/1` here, before any row exists, so
  nothing unredacted reaches the database or a broadcast, and the agent name
  through `Kanban.Tasks.AgentName.clean/1`. The kinds redacted
  across the whole report are returned once each, for
  `Kanban.AgentActivity.Redactor.audit/2`.
  """

  alias Kanban.AgentActivity.Redactor
  alias Kanban.AgentActivity.Report
  alias Kanban.Columns.Column
  alias Kanban.Tasks.AgentName
  alias Kanban.Tasks.Task

  @max_clock_skew_s 5 * 60

  @doc "How far, in seconds, a stored `occurred_at` can be from the receive time."
  @spec max_clock_skew_seconds() :: pos_integer()
  def max_clock_skew_seconds, do: @max_clock_skew_s

  @doc """
  The rows for `report`'s step events on `task` (with `:column` loaded),
  reported by `user` and received at `now`, in the order sent, and the
  credential kinds redacted from them, each once, in the order first found.
  """
  @spec build(Task.t(), %{id: integer()}, map(), DateTime.t()) :: {[map()], [atom()]}
  def build(%Task{column: %Column{board_id: board_id}} = task, user, report, now) do
    base = %{
      task_id: task.id,
      board_id: board_id,
      owner_id: user.id,
      agent_name: AgentName.clean(report.agent_name),
      source: "live",
      client_plugin: report.client_plugin,
      client_version: report.client_version,
      inserted_at: usec(now)
    }

    {rows, kinds} =
      report.events
      |> Enum.reject(&(&1.step in Report.unstored_steps()))
      |> Enum.map_reduce([], fn event, kinds ->
        {row, event_kinds} = row(base, event)
        {row, kinds ++ event_kinds}
      end)

    {rows, Enum.uniq(kinds)}
  end

  # One event's row on the report-wide `base`, and the kinds redacted from
  # its reason and failed_command.
  defp row(base, event) do
    {reason, reason_kinds} = Redactor.redact(event.reason)
    {command, command_kinds} = Redactor.redact(event.failed_command)
    {occurred_at, clock_skew} = occurred_at(event.at, base.inserted_at)

    row =
      Map.merge(base, %{
        step: event.step,
        state: event.state,
        reason: reason,
        reason_code: event.reason_code,
        duration_ms: event.duration_ms,
        attempt: event.attempt,
        failed_command: command,
        clock_skew: clock_skew,
        occurred_at: occurred_at
      })

    {row, reason_kinds ++ command_kinds}
  end

  # A client time within the allowed skew of the receive time is kept, the
  # bound included; any other is replaced by the receive time and flagged.
  defp occurred_at(nil, now), do: {now, false}

  defp occurred_at(%DateTime{} = at, now) do
    if abs(DateTime.diff(at, now, :microsecond)) <= @max_clock_skew_s * 1_000_000,
      do: {at, false},
      else: {now, true}
  end

  defp usec(%DateTime{microsecond: {microsecond, _precision}} = datetime),
    do: %{datetime | microsecond: {microsecond, 6}}
end
