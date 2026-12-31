defmodule Kanban.AgentActivity.ActivityPayload do
  @moduledoc """
  The payload of `{:agent_activity, payload}`, sent on `"agents:<board_id>"`
  for each stored `Kanban.AgentActivity.ActivityEvent`
  (`Kanban.Tasks.Broadcaster.broadcast_agent_activity/1`).

  It is a plain map with the event's own keys, so whatever reads a stored
  event (`Kanban.AgentActivity.Steps`, the live panel's activity log) reads a
  payload as well. Its text is the stored text, already redacted by
  `Kanban.AgentActivity.Redactor`, and it never carries hook output: none is
  stored.
  """

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.UserWait
  alias Kanban.Agents
  alias Kanban.Agents.Rollup
  alias Kanban.Tasks.AgentName
  alias Kanban.Tasks.Task

  @event_fields [
    :id,
    :task_id,
    :board_id,
    :agent_name,
    :owner_id,
    :step,
    :state,
    :attempt,
    :duration_ms,
    :occurred_at,
    :inserted_at,
    :reason,
    :reason_code,
    :failed_command,
    :source,
    :client_plugin,
    :client_version
  ]

  @typedoc """
  What an accepted report writes to its task, and the wait for the user the
  task has after it; nil for a `*_result` outcome.
  """
  @type signal ::
          %{
            last_signal_at: DateTime.t(),
            claim_expires_at: DateTime.t(),
            user_wait: UserWait.t() | nil
          }
          | nil

  @type t :: %{
          id: integer(),
          task_id: integer(),
          board_id: integer(),
          identifier: String.t(),
          title: String.t(),
          name: String.t(),
          owner_key: String.t(),
          agent_name: String.t() | nil,
          owner_id: integer() | nil,
          claimed_by_agent: String.t() | nil,
          assigned_to_id: integer() | nil,
          step: String.t(),
          state: String.t(),
          attempt: integer() | nil,
          duration_ms: integer() | nil,
          occurred_at: DateTime.t(),
          inserted_at: DateTime.t(),
          reason: String.t() | nil,
          reason_code: String.t() | nil,
          failed_command: String.t() | nil,
          source: String.t(),
          client_plugin: String.t() | nil,
          client_version: String.t() | nil,
          signal: signal()
        }

  @doc """
  The payload of `event`, stored for `task`. `name` and `owner_key` are the
  task's claimer as the roster shows it, a subagent under its parent
  (`Kanban.Agents.Rollup`); a task with no recorded claimer falls back to the
  name and owner on the event. `identifier` and `title` are the task's, which
  for an `after_goal` outcome is the goal. The raw names and owners of the event
  and the task are the ones a `Kanban.AgentActivity.list_latest/2` row carries,
  so `Kanban.Agents.LatestActivity` names the sender of both alike.
  """
  @spec build(ActivityEvent.t(), Task.t(), signal()) :: t()
  def build(%ActivityEvent{} = event, %Task{} = task, signal \\ nil) do
    {name, owner_key} = claimer(event, task)

    event
    |> Map.take(@event_fields)
    |> Map.merge(%{
      identifier: task.identifier,
      title: task.title,
      name: name,
      owner_key: owner_key,
      claimed_by_agent: task.claimed_by_agent,
      assigned_to_id: task.assigned_to_id,
      signal: signal
    })
  end

  defp claimer(event, task) do
    name = AgentName.sanitize(task.claimed_by_agent || event.agent_name)
    owner_id = task.assigned_to_id || event.owner_id

    Rollup.rolled_identity({name, Agents.owner_key_for_owner(owner_id && %{id: owner_id})})
  end
end
