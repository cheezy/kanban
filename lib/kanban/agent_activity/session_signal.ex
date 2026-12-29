defmodule Kanban.AgentActivity.SessionSignal do
  @moduledoc """
  Validates the body of a session signal (`POST /api/agent_sessions/signal`,
  Live Agent View design section 11.5) for
  `KanbanWeb.API.AgentActivityController`.

  The body is `{session_key, agent_name?, activity?, client?: {plugin,
  version}}` with string keys, as Plug decodes it:

    * `session_key` is required: the SHA-256 hash of the agent's session id,
      64 lowercase hexadecimal characters. Anything else is refused, so a raw
      session id is never stored.
    * `agent_name` is optional, for display, at most 255 characters.
    * `activity` is optional: `after_review` or `after_goal`
      (`Kanban.AgentActivity.AgentSession.activities/0`).
    * `client` is optional: `plugin` and `version`, each at most 40
      characters and without a NUL character, as in the activity report
      (`Kanban.AgentActivity.Report`).

  Every field error is collected in one pass and returned as
  `{:error, {:invalid_signal, errors}}`, where `errors` maps a dotted field
  path (`"session_key"`, `"client.plugin"`) to its messages. No message
  quotes a submitted value. Any other key, such as `claim_id` or
  `session_id`, is ignored and never stored.
  """

  alias Kanban.AgentActivity.AgentSession
  alias Kanban.ChangesetText

  @max_agent_name 255
  @max_client_field 40

  @typedoc "A valid signal, in the attribute names `Kanban.AgentActivity.Sessions` stores."
  @type t :: %{
          session_key: String.t(),
          agent_name: String.t() | nil,
          activity: String.t() | nil,
          client_plugin: String.t() | nil,
          client_version: String.t() | nil
        }

  @typedoc "Field path to its error messages."
  @type errors :: %{String.t() => [String.t()]}

  @doc """
  Validates `params`. Returns `{:ok, signal}` or
  `{:error, {:invalid_signal, errors}}`.
  """
  @spec validate(map()) :: {:ok, t()} | {:error, {:invalid_signal, errors()}}
  # Phoenix puts a JSON array body under "_json"; name the body.
  def validate(%{"_json" => _}),
    do: {:error, {:invalid_signal, %{"body" => ["must be a JSON object"]}}}

  def validate(params) when is_map(params) do
    client = Map.get(params, "client")

    errors =
      %{}
      |> check_session_key(Map.get(params, "session_key"))
      |> check_string(Map.get(params, "agent_name"), "agent_name", @max_agent_name)
      |> check_activity(Map.get(params, "activity"))
      |> check_client(client)

    if map_size(errors) == 0,
      do: {:ok, to_signal(params, client)},
      else: {:error, {:invalid_signal, errors}}
  end

  defp to_signal(params, client) do
    %{
      session_key: params["session_key"],
      agent_name: params["agent_name"],
      activity: params["activity"],
      client_plugin: client_field(client, "plugin"),
      client_version: client_field(client, "version")
    }
  end

  defp check_session_key(errors, nil), do: put_error(errors, "session_key", "can't be blank")

  defp check_session_key(errors, key) when is_binary(key) do
    if Regex.match?(~r/\A[0-9a-f]{64}\z/, key),
      do: errors,
      else: session_key_error(errors)
  end

  defp check_session_key(errors, _key), do: session_key_error(errors)

  defp session_key_error(errors),
    do: put_error(errors, "session_key", "must be 64 lowercase hexadecimal characters")

  defp check_activity(errors, nil), do: errors

  defp check_activity(errors, activity) do
    if activity in AgentSession.activities(),
      do: errors,
      else:
        put_error(
          errors,
          "activity",
          "must be one of: #{Enum.join(AgentSession.activities(), ", ")}"
        )
  end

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

  defp client_field(client, key) when is_map(client), do: Map.get(client, key)
  defp client_field(_client, _key), do: nil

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
