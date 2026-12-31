defmodule Kanban.Push.FCM do
  @moduledoc """
  Sends Android pushes, and the messages about a followed goal's progress,
  through the Firebase Cloud Messaging HTTP v1 API with a service account, via
  Pigeon (docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md §7.8, §15.2).

  Credentials come only from runtime config, which config/runtime.exs sets
  from the `FCM_*` environment variables in production:

      config :kanban, Kanban.Push.FCM,
        project_id: "<Firebase project id>",
        service_account: %{...decoded service-account JSON...}

  With either missing, `send/2` and `send_progress/2` return
  `{:error, :not_configured}` without touching Pigeon, and
  `Kanban.Push.Supervisor` starts no FCM connection.
  """

  @behaviour Kanban.Push.Adapter

  alias Kanban.Devices.Device
  alias Kanban.Push.Adapter
  alias Kanban.Push.FCM.Dispatcher
  alias Kanban.Push.GoalProgressFollower
  alias Kanban.Push.Payload
  alias Kanban.Push.ProgressPayload
  alias Pigeon.FCM.Notification

  @typedoc "The configured credentials, or `{:error, :not_configured}`."
  @type config_result :: {:ok, keyword()} | {:error, :not_configured}

  @credential_keys [:project_id, :service_account]

  # The data keys a push payload's own fields set. A key of the same name in its
  # extra data is dropped, so it can neither show text nor pass for the count.
  @field_keys ~w(title body count)

  # Pigeon's response atom -> the Kanban.Push.Adapter result. Every other
  # atom passes through as {:error, atom}.
  @results %{
    success: :ok,
    unregistered: :unregistered,
    quota_exceeded: {:error, :rate_limited}
  }

  @impl Adapter
  def send(%Device{} = device, %Payload{} = payload) do
    with {:ok, _config} <- config(),
         {:ok, _token} <- Adapter.push_token(device) do
      device
      |> build_notification(payload)
      |> Dispatcher.push()
      |> map_response()
    end
  end

  @impl Adapter
  def send_progress(%GoalProgressFollower{} = follower, %ProgressPayload{} = payload) do
    with {:ok, _config} <- config(),
         {:ok, _token} <- Adapter.progress_token(follower) do
      follower
      |> build_progress_notification(payload)
      |> Dispatcher.push()
      |> map_response()
    end
  end

  @doc """
  The FCM credentials from runtime config, or `{:error, :not_configured}`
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

  @doc """
  The FCM v1 message for `payload`, always data-only: Android shows a message
  with a notification block itself while the app is in the background, so the
  app builds every notification from the data instead
  (docs/push-notifications.md, "The Android message").

  The data is the payload's own as strings with `"collapse_id"` added, plus
  `"title"` and `"body"` when they are not blank and the badge as `"count"`
  (a whole number; with 0 the notification has no number). The collapse id is
  also the `collapse_key`. A visible message has high priority, so it arrives
  while the device sleeps; a silent one keeps FCM's normal priority.
  """
  @spec build_notification(Device.t(), Payload.t()) :: Notification.t()
  def build_notification(%Device{push_token: token}, %Payload{} = payload) do
    {:token, token}
    |> Notification.new(nil, data(payload))
    |> Map.put(:android, android(payload.collapse_id, Payload.visible?(payload)))
  end

  @doc """
  The message about a followed goal's progress, sent to the device's own push
  token. It is data-only, as every message here is, with the kind
  `goal_progress` (`Kanban.Push.ProgressPayload.string_data/1`) and the goal's
  collapse id as the `collapse_key`, so FCM keeps only the newest one for a
  device that is offline.

  FCM drops it after `Kanban.Push.ProgressPayload.ttl_seconds/0`. An update
  keeps FCM's normal priority, so it never wakes a sleeping device; the one end
  has high priority.
  """
  @spec build_progress_notification(GoalProgressFollower.t(), ProgressPayload.t()) ::
          Notification.t()
  def build_progress_notification(
        %GoalProgressFollower{device: %Device{push_token: token}},
        %ProgressPayload{} = payload
      ) do
    {:token, token}
    |> Notification.new(nil, ProgressPayload.string_data(payload))
    |> Map.put(:android, progress_android(payload))
  end

  @doc "Maps the notification Pigeon answered with to an adapter result."
  @spec map_response(Notification.t() | term()) :: Adapter.result()
  def map_response(%Notification{response: response}) when is_atom(response) and response != nil,
    do: Map.get(@results, response, {:error, response})

  def map_response(_other), do: {:error, :unknown_error}

  defp data(payload) do
    payload
    |> Payload.string_data()
    |> Map.drop(@field_keys)
    |> Map.merge(text(payload))
    |> put_count(payload)
  end

  defp text(%Payload{title: title, body: body}) do
    for {key, value} <- [{"title", title}, {"body", body}],
        is_binary(value) and value != "",
        into: %{} do
      {key, value}
    end
  end

  # 0 is a real count: nothing waits, and the notification has no number.
  defp put_count(data, %Payload{badge: badge}) when is_integer(badge) and badge >= 0,
    do: Map.put(data, "count", Integer.to_string(badge))

  defp put_count(data, _payload), do: data

  defp android(collapse_id, true), do: %{"collapse_key" => collapse_id, "priority" => "high"}
  defp android(collapse_id, false), do: %{"collapse_key" => collapse_id}

  # An end is as urgent as a visible push; an update is not.
  defp progress_android(%ProgressPayload{event: event} = payload) do
    payload
    |> ProgressPayload.collapse_id()
    |> android(event == :end)
    |> Map.put("ttl", "#{ProgressPayload.ttl_seconds()}s")
  end
end
