defmodule KanbanWeb.CoalescerTest do
  @moduledoc """
  Tests for `KanbanWeb.Coalescer`, the one-rebuild-per-interval helper the
  app's live channels share (W2766).
  """
  # async: false - one test sets the coalescer's application env.
  use ExUnit.Case, async: false

  alias KanbanWeb.Coalescer

  defp request_times(coalescer, n),
    do: Enum.reduce(1..n, coalescer, fn _, acc -> Coalescer.request(acc) end)

  test "ten messages in a second cause one rebuild" do
    coalescer = [interval: 50] |> Coalescer.new() |> request_times(10)

    assert Coalescer.pending?(coalescer)
    assert_receive :rebuild, 500
    refute_receive :rebuild, 150
  end

  test "a request while one is pending changes nothing" do
    pending = [interval: 50] |> Coalescer.new() |> Coalescer.request()

    assert Coalescer.request(pending) == pending
  end

  test "a request that can wait is sent after five intervals" do
    coalescer = Coalescer.new(interval: 1_000) |> Coalescer.request_later()

    assert Process.read_timer(coalescer.timer) in 4_900..5_000
  end

  test "requests that can wait do not put a pending message off" do
    pending = Coalescer.new(interval: 1_000) |> Coalescer.request_later()

    assert Coalescer.request_later(pending) == pending
  end

  test "an urgent request shortens a longer wait already set" do
    later = Coalescer.new(interval: 30) |> Coalescer.request_later()
    soon = Coalescer.request(later)

    assert Process.read_timer(later.timer) == false
    assert Process.read_timer(soon.timer) in 1..30

    # The message comes once.
    assert_receive :rebuild, 500
    refute_receive :rebuild, 200
  end

  test "a request that can wait never lengthens a shorter wait" do
    soon = Coalescer.new(interval: 1_000) |> Coalescer.request()

    assert Coalescer.request_later(soon) == soon
  end

  test "an urgent request adds nothing to a message already on its way" do
    later = Coalescer.new(interval: 1) |> Coalescer.request_later()
    Process.sleep(50)

    assert Coalescer.request(later) == later
    assert_receive :rebuild, 0
    refute_receive :rebuild, 50
  end

  test "after fired a new request schedules again" do
    coalescer = Coalescer.new(interval: 10) |> Coalescer.request()
    assert_receive :rebuild, 500

    coalescer = Coalescer.fired(coalescer)
    refute Coalescer.pending?(coalescer)

    coalescer |> Coalescer.request() |> Coalescer.pending?() |> assert()
    assert_receive :rebuild, 500
  end

  test "sends its message to the given process" do
    parent = self()
    Coalescer.new(interval: 10, message: :again) |> Coalescer.request(parent)

    assert_receive :again, 500
  end

  test "the interval is one second unless configured" do
    previous = Application.fetch_env(:kanban, Coalescer)
    Application.delete_env(:kanban, Coalescer)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:kanban, Coalescer, value)
        :error -> Application.delete_env(:kanban, Coalescer)
      end
    end)

    assert %Coalescer{interval: 1_000, message: :rebuild, timer: nil} = Coalescer.new()

    Application.put_env(:kanban, Coalescer, interval_ms: 25)
    assert Coalescer.new().interval == 25
    assert Coalescer.new(interval: 5).interval == 5
  end
end
