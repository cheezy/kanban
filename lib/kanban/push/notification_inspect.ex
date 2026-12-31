# Keeps the device's token and the message out of the log. Pigeon's worker holds
# the notification it is sending in its message and its state, and a worker that
# crashes, for example when no Google access token can be fetched, has both
# printed in its crash report with inspect/2, at every log level.
defimpl Inspect, for: [Pigeon.APNS.Notification, Pigeon.FCM.Notification] do
  def inspect(%{response: response}, _opts),
    do: "##{Kernel.inspect(@for)}<response: #{Kernel.inspect(response)}, ...>"
end
