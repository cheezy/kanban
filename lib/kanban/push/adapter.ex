defmodule Kanban.Push.Adapter do
  @moduledoc """
  The seam in front of Apple and Google: one module per platform sends one
  push (`c:send/2`,
  docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md §7.8) or one message about a
  followed goal's progress (`c:send_progress/2`,
  docs/plans/NATIVE-MOBILE-APPS-1.1-PLAN.md §2.2) to one device.

  `Kanban.Push.APNs` and `Kanban.Push.FCM` implement it, and
  `Kanban.Push.adapter_for/1` picks one per platform from config, so tests
  swap in the `Kanban.Push.APNsMock` and `Kanban.Push.FCMMock` Mox doubles
  and never send a real push.

  ## Results

    * `:ok` — the push service accepted the message.
    * `:unregistered` — the token the message was sent to is dead: APNs
      `410 Unregistered` or FCM `UNREGISTERED`, and for a Live Activity also
      APNs `ExpiredToken`, `BadDeviceToken` and `DeviceTokenNotForTopic`. After
      `c:send/2` the caller clears the device's `push_token`; `c:send_progress/2`
      says what is dead after it.
    * `{:error, :not_configured}` — no credentials for this platform are
      configured, so nothing was sent.
    * `{:error, :no_push_token}` — the device has no push token, or an iPhone's
      follow no activity token.
    * `{:error, :no_push_environment}` — an iOS device, or an iPhone's follow,
      has no environment, so the APNs endpoint is unknown.
    * `{:error, :rate_limited}` — APNs `429` or FCM `QUOTA_EXCEEDED`.
    * `{:error, reason}` — any other push-service answer, as the atom Pigeon
      gives it, such as `:expired_provider_token` or `:timeout`.

  A reason never carries a token or a credential.
  """

  alias Kanban.Devices.Device
  alias Kanban.Push.GoalProgressFollower
  alias Kanban.Push.Payload
  alias Kanban.Push.ProgressPayload

  @type result :: :ok | :unregistered | {:error, atom()}

  @doc "Sends one push to the device's own `push_token`."
  @callback send(Device.t(), Payload.t()) :: result()

  @doc """
  Sends one message about a goal's progress to the device that follows it. The
  follow must have its `:device` loaded, as
  `Kanban.Push.GoalProgress.list_live_followers/2` returns it.

  The message goes to the token `progress_token/1` names, so `:unregistered`
  means a different thing on each platform. For an iPhone the Live Activity's
  token is dead: the caller ends that follow and must leave the device's
  `push_token` alone, since it still works. For an Android device it is the
  device's own `push_token` that is dead.
  """
  @callback send_progress(GoalProgressFollower.t(), ProgressPayload.t()) :: result()

  @doc """
  The device's push token, or `{:error, :no_push_token}` when it has none
  (never registered, or cleared when the device was revoked).
  """
  @spec push_token(Device.t()) :: {:ok, String.t()} | {:error, :no_push_token}
  def push_token(%Device{push_token: token}) when is_binary(token) and token != "",
    do: {:ok, token}

  def push_token(%Device{}), do: {:error, :no_push_token}

  @doc """
  The token a goal's progress is sent to: the Live Activity's own for an iPhone,
  and the device's push token for any other. `{:error, :no_push_token}` when
  there is none; an iPhone never falls back to the device's push token.
  """
  @spec progress_token(GoalProgressFollower.t()) :: {:ok, String.t()} | {:error, :no_push_token}
  def progress_token(%GoalProgressFollower{
        device: %Device{platform: :ios},
        activity_token: token
      })
      when is_binary(token) and token != "",
      do: {:ok, token}

  def progress_token(%GoalProgressFollower{device: %Device{platform: :ios}}),
    do: {:error, :no_push_token}

  def progress_token(%GoalProgressFollower{device: %Device{} = device}), do: push_token(device)

  @doc """
  `{:ok, config}` when every one of `keys` is present in `config` as a
  non-blank string or a non-empty map; `:error` otherwise.
  """
  @spec credentials(keyword(), [atom()]) :: {:ok, keyword()} | :error
  def credentials(config, keys) when is_list(config) do
    if Enum.all?(keys, &present?(config[&1])), do: {:ok, config}, else: :error
  end

  defp present?(value) when is_binary(value), do: String.trim(value) != ""
  defp present?(value) when is_map(value), do: map_size(value) > 0
  defp present?(_value), do: false
end
