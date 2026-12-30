defmodule Kanban.Agents.IdleLimitTest do
  @moduledoc """
  Tests for `Kanban.Agents.IdleLimit` (W3365), through `Kanban.Agents`: when an
  idle agent stops being current, and which agents are folded then.
  """
  # async: false - the tests change the idle_hours of the global application env.
  use ExUnit.Case, async: false

  alias Kanban.Agents
  alias Kanban.Agents.Agent

  @never ~U[1970-01-01 00:00:00Z]
  @last_active ~N[2026-12-22 12:00:00]
  @limit ~U[2026-12-23 12:00:00Z]

  setup do
    original = Application.get_env(:kanban, Agents)
    on_exit(fn -> Application.put_env(:kanban, Agents, original) end)
  end

  defp agent(name, fields \\ []),
    do: struct!(%Agent{name: name, status: :idle, last_active_at: @last_active}, fields)

  defp idle_until(fields \\ []), do: "Codex" |> agent(fields) |> Agents.idle_until()

  defp fold(agents, now) do
    {shown, older} = Agents.fold_idle(agents, now)
    {Enum.map(shown, & &1.name), Enum.map(older, & &1.name)}
  end

  defp set_hours(hours), do: Application.put_env(:kanban, Agents, idle_hours: hours)

  describe "idle_until/1" do
    test "idle_until is the last activity plus idle_hours for an idle agent" do
      assert Agents.idle_hours() == 24
      assert idle_until() == @limit
    end

    # Edge case: a last activity with microseconds.
    test "keeps the microseconds of the last activity" do
      for {at, until} <- [
            {~N[2026-12-22 12:00:00.123456], ~U[2026-12-23 12:00:00.123456Z]},
            {~N[2026-12-22 23:59:59.999999], ~U[2026-12-23 23:59:59.999999Z]},
            {~N[2026-12-22 12:00:00.000000], ~U[2026-12-23 12:00:00.000000Z]}
          ] do
        assert idle_until(last_active_at: at) == until
      end
    end

    # Edge case: no last activity time.
    test "An idle agent with no last activity has idle_until 1970-01-01T00:00:00Z" do
      until = idle_until(last_active_at: nil)

      assert until == @never
      assert DateTime.to_iso8601(until) == "1970-01-01T00:00:00Z"
    end

    test "no last activity gives the same time whatever the limit is" do
      set_hours(48)
      assert idle_until(last_active_at: nil) == @never
    end

    # Edge case: a task waiting in Review for days.
    test "is nil for an agent that holds a task, however old its activity is" do
      old = NaiveDateTime.add(@last_active, -10, :day)

      for status <- [:waiting, :working], at <- [@last_active, old, nil] do
        assert idle_until(status: status, last_active_at: at) == nil
      end
    end

    test "is nil for an idle agent with a session between tasks" do
      session = %{activity: nil, last_signal_at: @limit}

      for at <- [@last_active, nil] do
        assert idle_until(between_tasks: [session], last_active_at: at) == nil
      end
    end

    # Edge case: a limit other than 24 hours in config.
    test "follows the configured limit" do
      for {hours, until} <- [
            {1, ~U[2026-12-22 13:00:00Z]},
            {2, ~U[2026-12-22 14:00:00Z]},
            {48, ~U[2026-12-24 12:00:00Z]}
          ] do
        set_hours(hours)
        assert {hours, idle_until()} == {hours, until}
      end
    end

    test "idle_until and idle_hours use 24 when config sets no valid limit" do
      Application.delete_env(:kanban, Agents)
      assert {Agents.idle_hours(), idle_until()} == {24, @limit}

      Application.put_env(:kanban, Agents, silent_minutes: 15)
      assert {Agents.idle_hours(), idle_until()} == {24, @limit}

      for bad <- [nil, 0, -1, 1.5, "48", :infinity] do
        set_hours(bad)

        assert {bad, Agents.idle_hours(), idle_until()} == {bad, 24, @limit}
      end
    end
  end

  describe "fold_idle/2" do
    # Edge case: exactly 24 hours, and one second more.
    test "The shared rule shows an agent at exactly 24 hours and folds it one second later" do
      agents = [agent("Idle")]

      assert fold(agents, DateTime.add(@limit, -1)) == {["Idle"], []}
      assert fold(agents, @limit) == {["Idle"], []}
      assert fold(agents, DateTime.add(@limit, 1)) == {[], ["Idle"]}
    end

    test "an agent at its limit is shown until the next second starts" do
      agents = [agent("Idle")]

      assert fold(agents, ~U[2026-12-23 12:00:00.999999Z]) == {["Idle"], []}
      assert fold(agents, ~U[2026-12-23 12:00:01.000000Z]) == {[], ["Idle"]}
    end

    # Edge case: a last activity with microseconds. The difference is under a second in
    # the last case, and the agent is folded all the same: a new second has started.
    test "compares the seconds of both times and not the time between them" do
      agents = [agent("Idle", last_active_at: ~N[2026-12-22 12:00:00.900000])]

      assert fold(agents, ~U[2026-12-23 12:00:00.100000Z]) == {["Idle"], []}
      assert fold(agents, ~U[2026-12-23 12:00:00.950000Z]) == {["Idle"], []}
      assert fold(agents, ~U[2026-12-23 12:00:01.100000Z]) == {[], ["Idle"]}
    end

    # Edge case: no last activity time.
    test "an idle agent with no last activity is folded, and one that holds a task is not" do
      agents = [
        agent("Never", last_active_at: nil),
        agent("Waiting", last_active_at: nil, status: :waiting)
      ]

      assert fold(agents, @limit) == {["Waiting"], ["Never"]}
    end

    # Edge case: a task waiting in Review for days.
    test "an agent whose task has been in Review for days is shown" do
      agents = [agent("Idle"), agent("Waiting", status: :waiting)]

      for days <- [1, 3, 13] do
        assert fold(agents, DateTime.add(@limit, days, :day)) == {["Waiting"], ["Idle"]}
      end
    end

    # Edge case: a limit other than 24 hours in config.
    test "follows the configured limit at its exact second" do
      for hours <- [2, 48] do
        set_hours(hours)
        limit = @last_active |> DateTime.from_naive!("Etc/UTC") |> DateTime.add(hours, :hour)

        assert fold([agent("Idle")], limit) == {["Idle"], []}
        assert fold([agent("Idle")], DateTime.add(limit, 1)) == {[], ["Idle"]}
      end
    end

    test "keeps the order of both lists and folds nothing out of an empty one" do
      agents =
        for {name, hours} <- [{"c", 1}, {"z", 50}, {"a", 2}, {"y", 30}] do
          at = @limit |> DateTime.to_naive() |> NaiveDateTime.add(-hours, :hour)
          agent(name, last_active_at: at)
        end

      assert fold(agents, @limit) == {["c", "a"], ["z", "y"]}
      assert fold([], @limit) == {[], []}
    end
  end
end
