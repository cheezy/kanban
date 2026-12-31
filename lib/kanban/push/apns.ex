defmodule Kanban.Push.APNs do
  @moduledoc """
  Sends iOS pushes, and the messages that update a goal's Live Activity, through
  Apple Push Notification service with token-based (`.p8`) auth, via Pigeon
  (docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md §7.8, §15.2).

  Credentials come only from runtime config, which config/runtime.exs sets
  from the `APNS_*` environment variables in production:

      config :kanban, Kanban.Push.APNs,
        key: "<.p8 file contents>",
        key_identifier: "<key id>",
        team_id: "<team id>",
        topic: "<app bundle id>"

  With any of them missing, `send/2` and `send_progress/2` return
  `{:error, :not_configured}` without touching Pigeon, and
  `Kanban.Push.Supervisor` starts no APNs connection. A device's
  `push_environment` picks the APNs endpoint of a push, and a follow's own
  `environment` that of a Live Activity's message: `:sandbox` goes to
  `Kanban.Push.APNs.SandboxDispatcher`, `:production` to
  `Kanban.Push.APNs.ProductionDispatcher`.
  """

  @behaviour Kanban.Push.Adapter

  alias Kanban.Devices.Device
  alias Kanban.Push.Adapter
  alias Kanban.Push.APNs.ProductionDispatcher
  alias Kanban.Push.APNs.SandboxDispatcher
  alias Kanban.Push.GoalProgressFollower
  alias Kanban.Push.Payload
  alias Kanban.Push.ProgressPayload
  alias Pigeon.APNS.Notification

  @typedoc "The configured credentials, or `{:error, :not_configured}`."
  @type config_result :: {:ok, keyword()} | {:error, :not_configured}

  @credential_keys [:key, :key_identifier, :team_id, :topic]

  # Pigeon's response atom -> the Kanban.Push.Adapter result. Every other
  # atom passes through as {:error, atom}.
  @results %{
    success: :ok,
    unregistered: :unregistered,
    too_many_requests: {:error, :rate_limited}
  }

  # What APNs answers when a Live Activity's token no longer reaches it.
  # BadDeviceToken is also the answer for a sandbox token sent to production.
  @dead_activity_token [:expired_token, :bad_device_token, :device_token_not_for_topic]

  @live_activity_topic ".push-type.liveactivity"

  @impl Adapter
  def send(%Device{} = device, %Payload{} = payload) do
    with {:ok, config} <- config(),
         {:ok, _token} <- Adapter.push_token(device),
         {:ok, dispatcher} <- dispatcher_for(device.push_environment) do
      device
      |> build_notification(payload, config[:topic])
      |> deliver(dispatcher)
      |> map_response()
    end
  end

  @impl Adapter
  def send_progress(%GoalProgressFollower{} = follower, %ProgressPayload{} = payload) do
    with {:ok, config} <- config(),
         {:ok, _token} <- Adapter.progress_token(follower),
         {:ok, dispatcher} <- dispatcher_for(follower.environment) do
      follower
      |> build_progress_notification(payload, config[:topic])
      |> deliver(dispatcher)
      |> map_progress_response()
    end
  end

  @doc """
  The APNs credentials from runtime config, or `{:error, :not_configured}`
  when any of `#{inspect(@credential_keys)}` is missing or blank.
  """
  @spec config() :: config_result()
  def config do
    :kanban
    |> Application.get_env(__MODULE__, [])
    |> Adapter.credentials(@credential_keys)
    |> case do
      {:ok, config} -> {:ok, config}
      :error -> {:error, :not_configured}
    end
  end

  @doc "The dispatcher for a device's `push_environment` or a follow's `environment`."
  @spec dispatcher_for(atom()) :: {:ok, module()} | {:error, :no_push_environment}
  def dispatcher_for(:sandbox), do: {:ok, SandboxDispatcher}
  def dispatcher_for(:production), do: {:ok, ProductionDispatcher}
  def dispatcher_for(_other), do: {:error, :no_push_environment}

  @doc """
  The APNs notification for `payload`: the alert from its title and body (or
  a silent `content-available` push, with no badge, when it has neither), the
  badge (a whole number; 0 clears it), the
  `apns-collapse-id`, `mutable-content` so the Notification Service Extension
  can refresh the widget, and the payload's data as custom keys.
  """
  @spec build_notification(Device.t(), Payload.t(), String.t() | nil) :: Notification.t()
  def build_notification(%Device{push_token: token}, %Payload{} = payload, topic) do
    payload
    |> alert()
    |> Notification.new(token, topic)
    |> Map.put(:collapse_id, payload.collapse_id)
    |> put_visibility(Payload.visible?(payload))
    |> put_badge(payload)
    |> Notification.put_custom(custom_data(payload))
  end

  @doc """
  The Live Activity message for `payload`: push type `liveactivity`, sent to the
  follow's activity token under the app's `topic` with
  `#{@live_activity_topic}` after it.

  `aps` holds the time as `timestamp`, the `event` (`update` or `end`), the state
  (`Kanban.Push.ProgressPayload.state/1`) as `content-state` and, on an end, when
  to remove the activity as `dismissal-date`. It never has an alert, a sound or a
  badge, and no collapse id is sent: the activity shows only its newest state.

  An update has priority 5, which Apple does not count toward the activity's
  hourly budget; the one end has priority 10, so it arrives at once.
  """
  @spec build_progress_notification(GoalProgressFollower.t(), ProgressPayload.t(), String.t()) ::
          Notification.t()
  def build_progress_notification(
        %GoalProgressFollower{activity_token: token},
        %ProgressPayload{} = payload,
        topic
      ) do
    at = DateTime.to_unix(payload.at)

    %Notification{
      device_token: token,
      topic: topic <> @live_activity_topic,
      push_type: "liveactivity",
      priority: progress_priority(payload.event),
      expiration: at + ProgressPayload.ttl_seconds(),
      payload: %{
        "aps" =>
          put_dismissal(
            %{
              "timestamp" => at,
              "event" => Atom.to_string(payload.event),
              "content-state" => ProgressPayload.state(payload)
            },
            payload
          )
      }
    }
  end

  @doc "Maps the notification Pigeon answered with to an adapter result."
  @spec map_response(Notification.t() | term()) :: Adapter.result()
  def map_response(%Notification{response: response}) when is_atom(response) and response != nil,
    do: Map.get(@results, response, {:error, response})

  def map_response(_other), do: {:error, :unknown_error}

  @doc """
  `map_response/1` for a Live Activity's message, where every answer that says
  the activity's token is no longer good is `:unregistered`:
  `BadDeviceToken`, which is also the answer for a sandbox token sent to
  production, `ExpiredToken` and `DeviceTokenNotForTopic`.
  """
  @spec map_progress_response(Notification.t() | term()) :: Adapter.result()
  def map_progress_response(%Notification{response: response})
      when response in @dead_activity_token,
      do: :unregistered

  def map_progress_response(other), do: map_response(other)

  # Pigeon puts the token in the request path, and logs a path the HTTP client
  # refuses. A token that cannot be in one never reaches Pigeon; it gets the
  # answer APNs would give it.
  defp deliver(%Notification{device_token: token} = notification, dispatcher) do
    if token =~ ~r/\A[A-Za-z0-9_-]+\z/,
      do: dispatcher.push(notification),
      else: %{notification | response: :bad_device_token}
  end

  defp progress_priority(:update), do: 5
  defp progress_priority(:end), do: 10

  defp put_dismissal(aps, %ProgressPayload{event: :end, dismiss_at: %DateTime{} = dismiss_at}),
    do: Map.put(aps, "dismissal-date", DateTime.to_unix(dismiss_at))

  defp put_dismissal(aps, %ProgressPayload{event: :update}), do: aps

  defp alert(%Payload{title: title, body: body}) do
    for {key, value} <- [{"title", title}, {"body", body}],
        is_binary(value) and value != "",
        into: %{} do
      {key, value}
    end
  end

  # Custom keys sit beside "aps" in the APNs payload, so a data key named
  # "aps" would replace the alert, badge and flags: it is dropped.
  defp custom_data(payload), do: payload |> Payload.string_data() |> Map.delete("aps")

  defp put_visibility(notification, true), do: Notification.put_mutable_content(notification)

  defp put_visibility(notification, false) do
    notification
    |> Map.update!(:payload, &Map.update!(&1, "aps", fn aps -> Map.delete(aps, "alert") end))
    |> Notification.put_content_available()
    |> Map.merge(%{push_type: "background", priority: 5})
  end

  # A background push may carry only content-available, so a silent payload
  # never sets the badge. 0 is a real badge: it clears the app icon's count.
  defp put_badge(notification, %Payload{badge: badge} = payload)
       when is_integer(badge) and badge >= 0 do
    if Payload.visible?(payload),
      do: Notification.put_badge(notification, badge),
      else: notification
  end

  defp put_badge(notification, _payload), do: notification
end
