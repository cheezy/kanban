defmodule Kanban.Retention.StepTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Kanban.Retention.Step

  describe "run/2" do
    test "returns the function's result" do
      assert Step.run(:anything, fn -> {:ok, 3} end) == {:ok, 3}
    end

    test "a database error ends the step with :error and logs its SQLSTATE" do
      error = %Postgrex.Error{postgres: %{code: :raise_exception, pg_code: "P0001"}}

      log = capture_log(fn -> assert Step.run({:step, 7}, fn -> raise error end) == :error end)

      assert log =~ "retention purge failed step={:step, 7} reason=raise_exception"
    end

    test "a custom SQLSTATE, which Postgrex names only in pg_code, is logged from pg_code" do
      error = %Postgrex.Error{postgres: %{code: nil, pg_code: "KLH01", message: "held matter"}}

      log = capture_log(fn -> assert Step.run({:step, 7}, fn -> raise error end) == :error end)

      assert log =~ "retention purge failed step={:step, 7} reason=KLH01\n"
      refute log =~ "held matter"
    end

    test "a database error with no SQLSTATE at all is logged by its exception type" do
      for postgres <- [nil, %{code: nil, pg_code: nil}] do
        error = %Postgrex.Error{message: "detail", postgres: postgres}

        log = capture_log(fn -> assert Step.run(:site, fn -> raise error end) == :error end)

        assert log =~ "step=:site reason=Postgrex.Error\n"
        refute log =~ "detail"
      end
    end

    test "a lost connection ends the step with :error and logs the exception type" do
      log =
        capture_log(fn ->
          assert Step.run(:site, fn -> raise DBConnection.ConnectionError, "gone" end) == :error
        end)

      assert log =~ "step=:site reason=DBConnection.ConnectionError"
      refute log =~ "gone"
    end

    test "any other exception is not caught" do
      assert_raise ArgumentError, fn -> Step.run(:site, fn -> raise ArgumentError end) end
    end
  end

  describe "log_failure/2" do
    test "logs a returned exception as run/2 logs a rescued one" do
      standard = %Postgrex.Error{postgres: %{code: :raise_exception, pg_code: "P0001"}}
      custom = %Postgrex.Error{postgres: %{code: nil, pg_code: "KLH01", message: "held matter"}}
      lost = %DBConnection.ConnectionError{message: "gone"}

      log =
        capture_log(fn ->
          assert Step.log_failure({:step, 1}, standard) == :ok
          assert Step.log_failure({:step, 2}, custom) == :ok
          assert Step.log_failure({:step, 3}, lost) == :ok
        end)

      assert log =~ "retention purge failed step={:step, 1} reason=raise_exception\n"
      assert log =~ "retention purge failed step={:step, 2} reason=KLH01\n"
      assert log =~ "retention purge failed step={:step, 3} reason=DBConnection.ConnectionError\n"
      refute log =~ "held matter"
      refute log =~ "gone"
    end
  end

  describe "log_refused/2" do
    test "logs a refused step without its reason, and nothing for a rescued one" do
      log =
        capture_log(fn -> assert Step.log_refused(:step, {:error, "secret detail"}) == :ok end)

      assert log =~ "retention purge failed step=:step reason=refused"
      refute log =~ "secret detail"

      assert capture_log(fn -> assert Step.log_refused(:step, :error) == :ok end) == ""
    end
  end
end
