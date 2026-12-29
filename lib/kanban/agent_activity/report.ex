defmodule Kanban.AgentActivity.Report do
  @moduledoc """
  Validates the body of an activity report (`POST /api/tasks/:id/activity`)
  for `Kanban.AgentActivity`.

  The body is `{claim_id, agent_name?, events: [1 to 20], client?: {plugin,
  version}}` with string keys, as Plug decodes it. Every field error is
  collected in one pass and returned as `{:error, {:invalid_event, errors}}`,
  where `errors` maps a dotted field path (`"claim_id"`, `"events"`,
  `"events.0.step"`, `"client.plugin"`) to its messages. No message echoes a
  submitted value.

  An event is a heartbeat (`step: "heartbeat"`, no `state`), the start or the end
  of a wait for the user, or a workflow step event. A wait
  (`step: "user_wait"`, `Kanban.AgentActivity.UserWait`) has the `state`
  `started` or `finished`, and a start names its `kind`, one of
  `Kanban.AgentActivity.UserWait.kinds/0`. It has no other field: anything else
  sent along, such as the text of the prompt, is ignored and never stored.

  A step event is one of `accepted_steps/0` with a `state` from
  `Kanban.AgentActivity.ActivityEvent.states/0`. A step event may carry `at`
  (an ISO 8601 date-time with a time zone), `duration_ms` (an integer from 0
  to 2,147,483,647), `reason` (at most 200 characters) and `reason_code` (one
  of `reason_codes/0`).

  A hook step (`Kanban.AgentActivity.ActivityEvent.hook_steps/0`) reports a
  hook outcome and may also carry `attempt` (an integer from 1 to
  2,147,483,647) and, only with state `failed`, `failed_command` (at most 200
  characters). The `timed_out` reason code is allowed only on a failed hook
  step. `attempt` or `failed_command` on any other step is refused under its
  own field path. Hook output is never accepted: a key such as `output`,
  `stdout` or `stderr` is unknown, so it is ignored and never stored, as is
  any other unknown key. A heartbeat ignores every key but `step` and `state`.

  Lengths are checked here, before `Kanban.AgentActivity.Redactor` cuts the
  text, so an over-long `reason` or `failed_command` is refused rather than
  silently shortened. A client field holding a NUL character is refused too.

  A missing or `null` `claim_id` is not a validation error: it is answered
  `409 not_claim_holder` by the claim-holder check.
  """

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.UserWait
  alias Kanban.ChangesetText

  @unstored_steps ~w(heartbeat user_wait)
  @user_wait_states ~w(started finished)
  @max_events 20
  @max_agent_name 255
  @max_client_field 40
  @max_reason 200

  # Each key of a step event checked, in the order its errors are listed.
  @event_keys ~w(step state at duration_ms reason reason_code attempt failed_command)
  @max_duration_ms 2_147_483_647
  @max_attempt 2_147_483_647
  @max_failed_command 200

  # An event with no value but its step.
  @empty_event %{
    state: nil,
    kind: nil,
    at: nil,
    duration_ms: nil,
    reason: nil,
    reason_code: nil,
    attempt: nil,
    failed_command: nil
  }

  @typedoc """
  A valid event. A heartbeat has a nil `state` and no other value; only a
  `user_wait` has a `kind`, and nothing else but its `state`.
  """
  @type event :: %{
          step: String.t(),
          state: String.t() | nil,
          kind: UserWait.kind() | nil,
          at: DateTime.t() | nil,
          duration_ms: non_neg_integer() | nil,
          reason: String.t() | nil,
          reason_code: String.t() | nil,
          attempt: pos_integer() | nil,
          failed_command: String.t() | nil
        }

  @typedoc """
  A valid report: the claim id it names, the number of events, the agent name
  and client it gave, and its events in the order sent.
  """
  @type t :: %{
          claim_id: integer() | nil,
          count: pos_integer(),
          agent_name: String.t() | nil,
          client_plugin: String.t() | nil,
          client_version: String.t() | nil,
          events: [event()]
        }

  @typedoc "Field path to its error messages."
  @type errors :: %{String.t() => [String.t()]}

  @doc "The workflow steps a report may carry besides `unstored_steps/0`: every stored step."
  @spec accepted_steps() :: [String.t()]
  def accepted_steps, do: ActivityEvent.steps()

  @doc "The `step` values of an event that is no workflow step and is stored as no event."
  @spec unstored_steps() :: [String.t()]
  def unstored_steps, do: @unstored_steps

  @doc "The `reason_code` values a step event may carry; `timed_out` only on a failed hook step."
  @spec reason_codes() :: [String.t()]
  def reason_codes, do: ActivityEvent.reason_codes()

  @doc """
  Validates `params`. Returns `{:ok, report}` or
  `{:error, {:invalid_event, errors}}`.
  """
  @spec validate(map()) :: {:ok, t()} | {:error, {:invalid_event, errors()}}
  # Phoenix puts a JSON array body under "_json"; name the body, not "events".
  def validate(%{"_json" => _}),
    do: {:error, {:invalid_event, %{"body" => ["must be a JSON object"]}}}

  def validate(params) when is_map(params) do
    errors =
      %{}
      |> check_claim_id(Map.get(params, "claim_id"))
      |> check_agent_name(Map.get(params, "agent_name"))
      |> check_events(Map.get(params, "events"))
      |> check_client(Map.get(params, "client"))

    if map_size(errors) == 0,
      do: {:ok, normalize(params)},
      else: {:error, {:invalid_event, errors}}
  end

  defp normalize(params) do
    client = Map.get(params, "client") || %{}

    %{
      claim_id: Map.get(params, "claim_id"),
      count: length(params["events"]),
      agent_name: Map.get(params, "agent_name"),
      client_plugin: Map.get(client, "plugin"),
      client_version: Map.get(client, "version"),
      events: Enum.map(params["events"], &normalize_event/1)
    }
  end

  defp normalize_event(%{"step" => "heartbeat"}), do: Map.put(@empty_event, :step, "heartbeat")

  defp normalize_event(%{"step" => "user_wait"} = event) do
    Map.merge(@empty_event, %{
      step: "user_wait",
      state: event["state"],
      kind: UserWait.kind(event["kind"])
    })
  end

  defp normalize_event(event) do
    %{
      step: event["step"],
      kind: nil,
      state: event["state"],
      at: parse_at(event["at"]),
      duration_ms: event["duration_ms"],
      reason: event["reason"],
      reason_code: event["reason_code"],
      attempt: event["attempt"],
      failed_command: event["failed_command"]
    }
  end

  # The stored column is microsecond precision, which refuses a coarser value.
  defp parse_at(nil), do: nil

  defp parse_at(at) do
    {:ok, datetime, _offset} = DateTime.from_iso8601(at)
    {microsecond, _precision} = datetime.microsecond
    %{datetime | microsecond: {microsecond, 6}}
  end

  defp check_claim_id(errors, nil), do: errors
  defp check_claim_id(errors, id) when is_integer(id), do: errors
  defp check_claim_id(errors, _id), do: put_error(errors, "claim_id", "must be an integer")

  defp check_agent_name(errors, name),
    do: check_string(errors, name, "agent_name", @max_agent_name)

  defp check_events(errors, events)
       when is_list(events) and events != [] and length(events) <= @max_events do
    events
    |> Enum.with_index()
    |> Enum.reduce(errors, fn {event, index}, acc ->
      check_event(acc, event, "events.#{index}")
    end)
  end

  defp check_events(errors, _events),
    do: put_error(errors, "events", "must be a list of 1 to #{@max_events} events")

  defp check_event(errors, %{"step" => "heartbeat"} = event, path),
    do: check_heartbeat_state(errors, Map.get(event, "state"), path <> ".state")

  defp check_event(errors, %{"step" => "user_wait"} = event, path) do
    errors
    |> check_state(Map.get(event, "state"), path <> ".state", @user_wait_states)
    |> check_kind(Map.get(event, "kind"), event, path <> ".kind")
  end

  defp check_event(errors, event, path) when is_map(event) do
    @event_keys
    |> Enum.reduce(errors, fn key, acc ->
      check_field(acc, key, Map.get(event, key), path <> "." <> key)
    end)
    |> check_hook_rules(event, path)
  end

  defp check_event(errors, _event, path), do: put_error(errors, path, "must be an object")

  defp check_field(errors, "step", step, path), do: check_step(errors, step, path)

  defp check_field(errors, "state", state, path),
    do: check_state(errors, state, path, ActivityEvent.states())

  defp check_field(errors, "at", at, path), do: check_at(errors, at, path)
  defp check_field(errors, "duration_ms", ms, path), do: check_duration(errors, ms, path)

  defp check_field(errors, "reason", text, path),
    do: check_string(errors, text, path, @max_reason)

  defp check_field(errors, "reason_code", code, path), do: check_reason_code(errors, code, path)
  defp check_field(errors, "attempt", attempt, path), do: check_attempt(errors, attempt, path)

  defp check_field(errors, "failed_command", text, path),
    do: check_string(errors, text, path, @max_failed_command)

  defp check_heartbeat_state(errors, nil, _path), do: errors

  defp check_heartbeat_state(errors, _state, path),
    do: put_error(errors, path, "must be empty for a heartbeat")

  # An end needs no kind, but an unknown one is refused there too.
  defp check_kind(errors, nil, %{"state" => "finished"}, _path), do: errors
  defp check_kind(errors, nil, _event, path), do: put_error(errors, path, "can't be blank")

  defp check_kind(errors, kind, _event, path) do
    if UserWait.kind(kind),
      do: errors,
      else: put_error(errors, path, "must be one of #{Enum.join(UserWait.kinds(), ", ")}")
  end

  defp check_step(errors, nil, path), do: put_error(errors, path, "can't be blank")

  defp check_step(errors, step, path) do
    if step in accepted_steps(),
      do: errors,
      else:
        put_error(
          errors,
          path,
          "must be one of #{Enum.join(unstored_steps() ++ accepted_steps(), ", ")}"
        )
  end

  defp check_state(errors, nil, path, _states), do: put_error(errors, path, "can't be blank")

  defp check_state(errors, state, path, states) do
    if state in states,
      do: errors,
      else: put_error(errors, path, "must be one of #{Enum.join(states, ", ")}")
  end

  defp check_at(errors, nil, _path), do: errors

  defp check_at(errors, at, path) when is_binary(at) do
    case DateTime.from_iso8601(at) do
      {:ok, _datetime, _offset} -> errors
      {:error, _reason} -> at_error(errors, path)
    end
  end

  defp check_at(errors, _at, path), do: at_error(errors, path)

  defp at_error(errors, path),
    do: put_error(errors, path, "must be an ISO 8601 date-time with a time zone")

  defp check_duration(errors, nil, _path), do: errors

  defp check_duration(errors, ms, _path)
       when is_integer(ms) and ms >= 0 and ms <= @max_duration_ms,
       do: errors

  defp check_duration(errors, _ms, path),
    do: put_error(errors, path, "must be an integer from 0 to #{@max_duration_ms}")

  defp check_reason_code(errors, nil, _path), do: errors

  defp check_reason_code(errors, code, path) do
    if code in reason_codes(),
      do: errors,
      else: put_error(errors, path, "must be one of #{Enum.join(reason_codes(), ", ")}")
  end

  defp check_attempt(errors, nil, _path), do: errors

  defp check_attempt(errors, attempt, _path)
       when is_integer(attempt) and attempt >= 1 and attempt <= @max_attempt,
       do: errors

  defp check_attempt(errors, _attempt, path),
    do: put_error(errors, path, "must be an integer from 1 to #{@max_attempt}")

  # The rules that join fields: the hook fields belong to a hook step,
  # failed_command and timed_out to a failed one. They are judged only once
  # the step is known, so an unknown step reports its own error alone.
  defp check_hook_rules(errors, %{"step" => step} = event, path) when is_binary(step) do
    if step in accepted_steps(),
      do: check_hook_fields(errors, step in ActivityEvent.hook_steps(), event, path),
      else: errors
  end

  defp check_hook_rules(errors, _event, _path), do: errors

  defp check_hook_fields(errors, false = _hook?, event, path) do
    errors
    |> refuse_present(event, "attempt", path, "is only allowed on a hook step")
    |> refuse_present(event, "failed_command", path, "is only allowed on a hook step")
    |> refuse_timed_out(event, path)
  end

  defp check_hook_fields(errors, true = _hook?, %{"state" => "failed"}, _path), do: errors

  defp check_hook_fields(errors, true = _hook?, event, path) do
    errors
    |> refuse_present(event, "failed_command", path, "is only allowed when state is failed")
    |> refuse_timed_out(event, path)
  end

  defp refuse_present(errors, event, key, path, message) do
    case Map.get(event, key) do
      nil -> errors
      _value -> put_error(errors, path <> "." <> key, message)
    end
  end

  defp refuse_timed_out(errors, %{"reason_code" => "timed_out"}, path),
    do:
      put_error(errors, path <> ".reason_code", "timed_out is only allowed on a failed hook step")

  defp refuse_timed_out(errors, _event, _path), do: errors

  defp check_client(errors, nil), do: errors

  defp check_client(errors, client) when is_map(client) do
    errors
    |> check_client_field(Map.get(client, "plugin"), "client.plugin")
    |> check_client_field(Map.get(client, "version"), "client.version")
  end

  defp check_client(errors, _client), do: put_error(errors, "client", "must be an object")

  # Plugins write these names, so one the database cannot store is refused
  # rather than cleaned.
  defp check_client_field(errors, value, path) do
    if is_binary(value) and not ChangesetText.storable?(value),
      do: put_error(errors, path, ChangesetText.message()),
      else: check_string(errors, value, path, @max_client_field)
  end

  # An optional string field: absent or null passes, otherwise it must be a
  # string of at most `max` characters.
  defp check_string(errors, nil, _path, _max), do: errors

  # Counted in code points, as JSON Schema's maxLength counts them, so the
  # limit agrees with the OpenAPI file.
  defp check_string(errors, value, path, max) when is_binary(value) do
    if value |> String.codepoints() |> length() <= max,
      do: errors,
      else: string_error(errors, path, max)
  end

  defp check_string(errors, _value, path, max), do: string_error(errors, path, max)

  defp string_error(errors, path, max),
    do: put_error(errors, path, "must be a string of at most #{max} characters")

  defp put_error(errors, path, message),
    do: Map.update(errors, path, [message], &(&1 ++ [message]))
end
