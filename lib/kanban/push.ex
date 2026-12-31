defmodule Kanban.Push do
  @moduledoc """
  Sends one push, or one message about a followed goal's progress, to one
  device through the adapter configured for the device's platform
  (`Kanban.Push.Adapter`).

  The adapters are set per platform:

      config :kanban, Kanban.Push,
        adapters: [ios: Kanban.Push.APNs, android: Kanban.Push.FCM]

  config/test.exs points both at Mox doubles, so no test reaches Apple or
  Google. See docs/push-notifications.md.
  """

  alias Kanban.Devices.Device
  alias Kanban.Push.Adapter
  alias Kanban.Push.GoalProgressFollower
  alias Kanban.Push.Payload
  alias Kanban.Push.ProgressPayload

  @doc """
  Sends `payload` to `device`. Returns the adapter's result, or
  `{:error, :no_push_token}` when the device has no push token and
  `{:error, :unsupported_platform}` when no adapter is configured for its
  platform; neither calls an adapter.
  """
  @spec send(Device.t(), Payload.t()) :: Adapter.result()
  def send(%Device{} = device, %Payload{} = payload) do
    with {:ok, _token} <- Adapter.push_token(device),
         {:ok, adapter} <- adapter_for(device.platform) do
      adapter.send(device, payload)
    end
  end

  @doc """
  Sends `payload` to the device of `follower`, whose `:device` must be loaded.
  Returns the adapter's result; `c:Kanban.Push.Adapter.send_progress/2` says
  which token an `:unregistered` is about.

  Returns `{:error, :no_push_token}` when an iPhone's follow has no activity
  token or another device no push token, and `{:error, :unsupported_platform}`
  when no adapter is configured for its platform; neither calls an adapter.
  """
  @spec send_progress(GoalProgressFollower.t(), ProgressPayload.t()) :: Adapter.result()
  def send_progress(
        %GoalProgressFollower{device: %Device{platform: platform}} = follower,
        %ProgressPayload{} = payload
      ) do
    with {:ok, _token} <- Adapter.progress_token(follower),
         {:ok, adapter} <- adapter_for(platform) do
      adapter.send_progress(follower, payload)
    end
  end

  @doc """
  The adapter module configured for `platform`, or
  `{:error, :unsupported_platform}`.
  """
  @spec adapter_for(atom()) :: {:ok, module()} | {:error, :unsupported_platform}
  def adapter_for(platform) do
    :kanban
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:adapters, [])
    |> Keyword.fetch(platform)
    |> case do
      {:ok, adapter} when is_atom(adapter) and not is_nil(adapter) -> {:ok, adapter}
      _missing -> {:error, :unsupported_platform}
    end
  end
end
