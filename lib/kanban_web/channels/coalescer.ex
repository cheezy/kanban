defmodule KanbanWeb.Coalescer do
  @moduledoc """
  Coalesces bursts of change messages into one rebuild per interval, for the
  app's live channels (`KanbanWeb.InboxChannel`, `KanbanWeb.AgentsChannel`,
  docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md §7.7).

  It is a plain struct the channel keeps in its assigns, not a process. The
  first `request/2` schedules `message` (`:rebuild` by default) to the owning
  process after `interval` milliseconds; every further request while one is
  pending changes nothing. `request_later/2` is for changes that come often and
  can wait: it schedules the message after five intervals (W3415). A `request/2`
  meanwhile brings it forward to one interval from then, and nothing ever puts a
  pending message off, so a steady stream of requests cannot either. When the
  message arrives, the channel calls `fired/1` and rebuilds, so a burst of any size
  costs one rebuild, at most one per interval, and the last change in a burst is
  always covered by the rebuild that follows it.

  The interval is one second unless `new/1` is given `:interval`, or the
  `:kanban, KanbanWeb.Coalescer, :interval_ms` application env is set (the
  channel tests shorten it). It is read when `new/1` runs, never at compile
  time.
  """

  @default_interval 1_000
  @later_intervals 5

  defstruct interval: @default_interval, message: :rebuild, timer: nil

  @type t :: %__MODULE__{
          interval: pos_integer(),
          message: term(),
          timer: reference() | nil
        }

  @doc """
  A coalescer with nothing pending. Options: `:interval` in milliseconds
  (default: the `:interval_ms` application env, else one second) and
  `:message`, what is sent when the interval ends (default `:rebuild`).
  """
  @spec new(keyword()) :: t()
  def new(opts \\ []) do
    %__MODULE__{
      interval: Keyword.get_lazy(opts, :interval, &configured_interval/0),
      message: Keyword.get(opts, :message, :rebuild)
    }
  end

  @doc """
  Asks for a rebuild. Schedules the coalescer's message to `pid` (default the
  caller) after its interval. One already pending comes no later than that: it
  is brought forward when `request_later/2` set it, else the coalescer is
  returned unchanged.
  """
  @spec request(t(), pid()) :: t()
  def request(coalescer, pid \\ self())

  def request(%__MODULE__{timer: nil} = coalescer, pid),
    do: schedule(coalescer, pid, coalescer.interval)

  # A timer that has fired reads as false: its message is on its way already.
  def request(%__MODULE__{timer: timer, interval: interval} = coalescer, pid) do
    if longer?(Process.read_timer(timer), interval) and Process.cancel_timer(timer) != false,
      do: schedule(coalescer, pid, interval),
      else: coalescer
  end

  @doc """
  Asks for a rebuild that can wait, after five intervals. One already pending is
  left as it is.
  """
  @spec request_later(t(), pid()) :: t()
  def request_later(coalescer, pid \\ self())

  def request_later(%__MODULE__{timer: nil} = coalescer, pid),
    do: schedule(coalescer, pid, coalescer.interval * @later_intervals)

  def request_later(%__MODULE__{} = coalescer, _pid), do: coalescer

  defp longer?(left, interval), do: is_integer(left) and left > interval

  defp schedule(coalescer, pid, delay),
    do: %{coalescer | timer: Process.send_after(pid, coalescer.message, delay)}

  @doc """
  Marks the pending message as delivered, so the next `request/2` schedules
  again. Call it when the message arrives, before rebuilding.
  """
  @spec fired(t()) :: t()
  def fired(%__MODULE__{} = coalescer), do: %{coalescer | timer: nil}

  @doc "True while a message is scheduled and has not been marked `fired/1`."
  @spec pending?(t()) :: boolean()
  def pending?(%__MODULE__{timer: timer}), do: not is_nil(timer)

  defp configured_interval do
    :kanban
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:interval_ms, @default_interval)
  end
end
