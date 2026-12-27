defmodule KanbanWeb.AgentsLive.NextLoadTest do
  use ExUnit.Case, async: true

  alias KanbanWeb.AgentsLive.NextLoad
  alias Phoenix.LiveView.Socket

  # An agent whose session between tasks passed the Silent threshold long ago.
  @silent %{between_tasks: [%{last_signal_at: ~U[2026-01-01 00:00:00Z]}]}

  defp socket(assigns),
    do: Phoenix.Component.assign(%Socket{}, Map.merge(%{load_failures: 0, agents: []}, assigns))

  # The timer of the next load after one that left `assigns`.
  defp timer(assigns),
    do: assigns |> socket() |> NextLoad.schedule() |> then(& &1.assigns.load_timer)

  describe "retry_delay/1" do
    test "doubles the wait after each failure in a row, up to a minute" do
      for {failures, wait} <- [{1, 2_000}, {2, 4_000}, {3, 8_000}, {4, 16_000}, {5, 32_000}] do
        for _ <- 1..50, do: assert(NextLoad.retry_delay(failures) in wait..div(wait * 3, 2))
      end

      for failures <- [6, 7, 100, 1_000_000], _ <- 1..50 do
        assert NextLoad.retry_delay(failures) in 60_000..90_000
      end
    end

    test "spreads the pages that failed together" do
      waits = for _ <- 1..100, uniq: true, do: NextLoad.retry_delay(1)
      assert length(waits) > 50
    end
  end

  describe "schedule/1" do
    test "waits for nothing after a load that worked, with no session between tasks" do
      assert timer(%{}) == nil
    end

    test "asks for a load when a session between tasks goes silent, a second away at the least" do
      assert %{agents: [@silent]} |> timer() |> Process.read_timer() <= 1_000
      assert_receive :refresh_agents_data, 2_000
    end

    test "waits as long as a retry does after a failure, whatever the sessions" do
      left = %{load_failures: 1, agents: [@silent]} |> timer() |> Process.read_timer()
      assert left in 1_500..3_000
    end

    test "replaces the timer still waiting, and leaves none after a load that worked" do
      first = %{load_failures: 1} |> socket() |> NextLoad.schedule()
      second = first |> Phoenix.Component.assign(:load_failures, 2) |> NextLoad.schedule()

      refute Process.read_timer(first.assigns.load_timer)
      assert Process.read_timer(second.assigns.load_timer) in 3_500..6_000

      done = second |> Phoenix.Component.assign(:load_failures, 0) |> NextLoad.schedule()
      refute Process.read_timer(second.assigns.load_timer)
      assert done.assigns.load_timer == nil
    end
  end
end
