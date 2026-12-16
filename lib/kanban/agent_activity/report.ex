defmodule Kanban.AgentActivity.Report do
  @moduledoc """
  Validates the body of an activity report (`POST /api/tasks/:id/activity`)
  for `Kanban.AgentActivity`.

  The body is `{claim_id, agent_name?, events: [1 to 20], client?: {plugin,
  version}}` with string keys, as Plug decodes it. Every field error is
  collected in one pass and returned as `{:error, {:invalid_event, errors}}`,
  where `errors` maps a dotted field path (`"claim_id"`, `"events"`,
  `"events.0.step"`, `"client.plugin"`) to its messages.

  Only heartbeats are accepted until step events are (design Phase 7), so
  every event's `step` must be `"heartbeat"`, and a heartbeat takes no
  `state`. A missing or `null` `claim_id` is not a validation error: it is
  answered `409 not_claim_holder` by the claim-holder check. The client's `at`
  time and any unknown key are ignored; `agent_name` and `client` are checked
  for length and then dropped, because nothing from the body is stored.
  """

  @max_events 20
  @max_agent_name 255
  @max_client_field 40

  @typedoc "A valid report: the claim id it names and the number of events."
  @type t :: %{claim_id: integer() | nil, count: pos_integer()}

  @typedoc "Field path to its error messages."
  @type errors :: %{String.t() => [String.t()]}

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

    if map_size(errors) == 0 do
      {:ok, %{claim_id: Map.get(params, "claim_id"), count: length(params["events"])}}
    else
      {:error, {:invalid_event, errors}}
    end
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

  defp check_event(errors, event, path) when is_map(event) do
    errors
    |> check_step(Map.get(event, "step"), path <> ".step")
    |> check_state(Map.get(event, "state"), path <> ".state")
  end

  defp check_event(errors, _event, path), do: put_error(errors, path, "must be an object")

  defp check_step(errors, "heartbeat", _path), do: errors
  defp check_step(errors, nil, path), do: put_error(errors, path, "can't be blank")

  defp check_step(errors, _step, path),
    do: put_error(errors, path, "must be heartbeat; step events are not accepted yet")

  defp check_state(errors, nil, _path), do: errors

  defp check_state(errors, _state, path),
    do: put_error(errors, path, "must be empty for a heartbeat")

  defp check_client(errors, nil), do: errors

  defp check_client(errors, client) when is_map(client) do
    errors
    |> check_string(Map.get(client, "plugin"), "client.plugin", @max_client_field)
    |> check_string(Map.get(client, "version"), "client.version", @max_client_field)
  end

  defp check_client(errors, _client), do: put_error(errors, "client", "must be an object")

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
