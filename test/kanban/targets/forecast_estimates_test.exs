defmodule Kanban.Targets.ForecastEstimatesTest do
  @moduledoc """
  Unit tests for `Kanban.Targets.ForecastEstimates`, the stored-forecast
  estimate source (W2982). `stored/3` and `unresolved/2` are exercised with
  plain paced tuples and a stub row reader; `for_targets/2` and
  `for_programs/2` against the database.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.ForecastsFixtures
  import Kanban.ProgramsFixtures
  import Kanban.TargetsFixtures

  alias Kanban.Targets.ForecastEstimates

  # A paced tuple as `Kanban.Targets.Progress.pace/1` returns it; only the
  # subject id and the remaining count matter here.
  defp paced(id, remaining), do: {%{id: id}, [], [], remaining}

  @now ~U[2026-07-01 12:00:00Z]

  describe "stored/3" do
    test "keys each estimable subject's p50 date by id, in one call" do
      test_pid = self()

      list_rows = fn ids ->
        send(test_pid, {:listed, ids})
        %{1 => %{p50_date: ~D[2026-08-01]}, 2 => %{p50_date: ~D[2026-08-09]}}
      end

      assert ForecastEstimates.stored([paced(1, 3), paced(2, 1), paced(1, 3)], @now, list_rows) ==
               %{1 => ~D[2026-08-01], 2 => ~D[2026-08-09]}

      assert_received {:listed, [1, 2]}
      refute_received {:listed, _}
    end

    test "never looks up a subject with nothing remaining, and makes no call when none is estimable" do
      list_rows = fn ids -> flunk("unexpected row read for #{inspect(ids)}") end

      assert ForecastEstimates.stored([paced(1, nil), paced(2, nil)], @now, list_rows) == %{}
      assert ForecastEstimates.stored([], @now, list_rows) == %{}
    end

    test "drops a subject with no row or a nil p50 date" do
      list_rows = fn _ids -> %{1 => %{p50_date: nil}, 3 => %{p50_date: ~D[2026-09-01]}} end

      assert ForecastEstimates.stored([paced(1, 2), paced(2, 2), paced(3, 2)], @now, list_rows) ==
               %{3 => ~D[2026-09-01]}
    end

    test "drops a p50 date before yesterday (UTC), reads yesterday's as today, keeps today's" do
      list_rows = fn _ids ->
        %{
          1 => %{p50_date: ~D[2026-06-29]},
          2 => %{p50_date: ~D[2026-06-30]},
          3 => %{p50_date: ~D[2026-07-01]}
        }
      end

      assert ForecastEstimates.stored([paced(1, 2), paced(2, 2), paced(3, 2)], @now, list_rows) ==
               %{2 => ~D[2026-07-01], 3 => ~D[2026-07-01]}
    end

    test "judges staleness on now's UTC date, not the viewer's own date" do
      list_rows = fn _ids -> %{1 => %{p50_date: ~D[2026-07-01]}} end

      # 23:30Z on 1 July is already 2 July in Auckland; the row computed
      # earlier on the same UTC day is fresh and keeps its date.
      ahead = DateTime.shift_zone!(~U[2026-07-01 23:30:00Z], "Pacific/Auckland")
      assert DateTime.to_date(ahead) == ~D[2026-07-02]
      assert ForecastEstimates.stored([paced(1, 2)], ahead, list_rows) == %{1 => ~D[2026-07-01]}

      # 01:00Z on 2 July is still 1 July in Los Angeles; the row is yesterday's
      # (UTC) and reads as today (UTC).
      behind = DateTime.shift_zone!(~U[2026-07-02 01:00:00Z], "America/Los_Angeles")
      assert DateTime.to_date(behind) == ~D[2026-07-01]
      assert ForecastEstimates.stored([paced(1, 2)], behind, list_rows) == %{1 => ~D[2026-07-02]}
    end
  end

  describe "stored/3 reads the p50 date, not the p85 date" do
    test "a row with distinct p50 and p85 dates yields the p50 date" do
      list_rows = fn _ids ->
        %{1 => %{p50_date: ~D[2026-08-01], p85_date: ~D[2026-08-20], p95_date: ~D[2026-09-04]}}
      end

      assert ForecastEstimates.stored([paced(1, 2)], @now, list_rows) == %{1 => ~D[2026-08-01]}
    end

    test "a row with a nil p50 date but a p85 date falls back" do
      list_rows = fn _ids ->
        %{1 => %{p50_date: nil, p85_date: ~D[2026-08-20], p95_date: ~D[2026-09-04]}}
      end

      assert ForecastEstimates.stored([paced(1, 2)], @now, list_rows) == %{}
    end

    test "staleness is judged on the p50 date, whatever the p85 date" do
      list_rows = fn _ids ->
        %{
          1 => %{p50_date: ~D[2026-06-29], p85_date: ~D[2026-07-10]},
          2 => %{p50_date: ~D[2026-06-30], p85_date: ~D[2026-06-28]}
        }
      end

      assert ForecastEstimates.stored([paced(1, 2), paced(2, 2)], @now, list_rows) ==
               %{2 => ~D[2026-07-01]}
    end
  end

  describe "unresolved/2" do
    test "returns the batch unchanged when there are no stored estimates" do
      batch = [paced(1, 2), paced(2, nil)]

      assert ForecastEstimates.unresolved(batch, %{}) == batch
    end

    test "drops the subjects that have a stored estimate, keeping order" do
      batch = [paced(1, 2), paced(2, 2), paced(3, nil)]

      assert ForecastEstimates.unresolved(batch, %{2 => ~D[2026-08-01]}) ==
               [paced(1, 2), paced(3, nil)]
    end
  end

  describe "for_targets/2 and for_programs/2" do
    test "read the stored target and program rows by kind" do
      user = user_fixture()
      target = delivery_target_fixture(user)
      program = program_fixture(user)
      target_forecast_fixture(target, ~D[2026-08-15])
      program_forecast_fixture(program, ~D[2026-09-15])

      assert ForecastEstimates.for_targets([{target, [], [], 1}], @now) ==
               %{target.id => ~D[2026-08-15]}

      assert ForecastEstimates.for_programs([{program, [], [], 1}], @now) ==
               %{program.id => ~D[2026-09-15]}

      without_row = delivery_target_fixture(user)
      assert ForecastEstimates.for_targets([{without_row, [], [], 1}], @now) == %{}
    end

    test "read the p50 date of a stored row whose p85 date differs" do
      user = user_fixture()
      target = delivery_target_fixture(user)
      program = program_fixture(user)
      distinct = %{p85_date: ~D[2026-10-01], p95_date: ~D[2026-11-01]}
      target_forecast_fixture(target, ~D[2026-08-15], distinct)
      program_forecast_fixture(program, ~D[2026-09-15], distinct)

      assert ForecastEstimates.for_targets([{target, [], [], 1}], @now) ==
               %{target.id => ~D[2026-08-15]}

      assert ForecastEstimates.for_programs([{program, [], [], 1}], @now) ==
               %{program.id => ~D[2026-09-15]}
    end

    test "a beyond_horizon row with no p50 date yields no stored estimate" do
      user = user_fixture()
      target = delivery_target_fixture(user)
      program = program_fixture(user)
      beyond = %{outcome: "beyond_horizon"}
      target_forecast_fixture(target, nil, beyond)
      program_forecast_fixture(program, nil, beyond)

      assert ForecastEstimates.for_targets([{target, [], [], 1}], @now) == %{}
      assert ForecastEstimates.for_programs([{program, [], [], 1}], @now) == %{}
    end

    test "a beyond_horizon row whose p85 and p95 fell past the horizon keeps its p50 date" do
      user = user_fixture()
      target = delivery_target_fixture(user)
      program = program_fixture(user)
      beyond = %{outcome: "beyond_horizon", p85_date: nil, p95_date: nil}
      target_forecast_fixture(target, ~D[2026-12-01], beyond)
      program_forecast_fixture(program, ~D[2026-12-02], beyond)

      assert ForecastEstimates.for_targets([{target, [], [], 1}], @now) ==
               %{target.id => ~D[2026-12-01]}

      assert ForecastEstimates.for_programs([{program, [], [], 1}], @now) ==
               %{program.id => ~D[2026-12-02]}
    end
  end
end
