defmodule Mix.Ios.RunsTest do
  use ExUnit.Case, async: true

  alias Mix.Ios.Record
  alias Mix.Ios.Runs

  @record %Record{
    commit: "0123456789ab",
    changes: "fedcba987654",
    xcode: "Xcode 27.2",
    device: "iPhone 18 Pro (iOS 27.2)",
    tests: ["StrideTests"],
    extra: []
  }

  describe "key/2" do
    test "is nil when the commit is unknown" do
      assert Runs.key(%{@record | commit: "unknown"}, "UDID") == nil
    end

    test "is the same for the same run and differs with each part of it" do
      key = Runs.key(@record, "UDID")
      assert key =~ ~r/^[0-9a-f]{16}$/
      assert Runs.key(@record, "UDID") == key

      others = [
        Runs.key(%{@record | commit: "0123456789aa"}, "UDID"),
        Runs.key(%{@record | changes: nil}, "UDID"),
        Runs.key(@record, "OTHER"),
        Runs.key(%{@record | tests: []}, "UDID"),
        Runs.key(%{@record | extra: ["-quiet"]}, "UDID"),
        Runs.key(%{@record | tests: [], extra: ["StrideTests"]}, "UDID"),
        Runs.key(%{@record | audits: true}, "UDID")
      ]

      assert Enum.uniq([key | others]) == [key | others]
    end

    test "ignores the Xcode and the device's name, which the UDID already names" do
      assert Runs.key(%{@record | xcode: "Xcode 26.6", device: "x"}, "UDID") ==
               Runs.key(@record, "UDID")
    end
  end

  describe "allowed/1" do
    test "allows a first run, and a second after one that ended without a result" do
      assert Runs.allowed([]) == :ok
      assert Runs.allowed(["started"]) == :ok
      assert Runs.allowed(["started", "unfinished"]) == :ok
    end

    test "refuses after a pass or a failure" do
      assert Runs.allowed(["started", "passed"]) == {:refused, :passed}
      assert Runs.allowed(["started", "failed"]) == {:refused, :failed}
      assert Runs.allowed(["started", "unfinished", "started", "failed"]) == {:refused, :failed}
    end

    test "refuses after two runs that ended without a result" do
      assert Runs.allowed(["started", "unfinished", "started"]) == {:refused, :unfinished}
      assert Runs.allowed(["started", "started"]) == {:refused, :unfinished}
    end
  end

  describe "start!/2 and finish!/3" do
    @describetag :tmp_dir

    test "log each run's words under its key", %{tmp_dir: dir} do
      opts = [root: dir]
      assert Runs.words("k1", opts) == []

      :ok = Runs.start!("k1", opts)
      :ok = Runs.start!("k2", opts)
      :ok = Runs.finish!("k1", :unfinished, opts)

      assert Runs.words("k1", opts) == ["started", "unfinished"]
      assert Runs.words("k2", opts) == ["started"]

      lines = dir |> Path.join("mobile/ios/build/ios.test.runs") |> File.read!()
      assert lines =~ ~r/^k1 started \d{4}-\d\d-\d\dT[\d:]+Z$/m
    end

    test "refuse a repeat with the reason", %{tmp_dir: dir} do
      opts = [root: dir]
      :ok = Runs.start!("k", opts)
      :ok = Runs.finish!("k", :failed, opts)

      assert_raise Mix.Error, ~r/already failed on this simulator/, fn ->
        Runs.start!("k", opts)
      end

      assert Runs.words("k", opts) == ["started", "failed"]
    end

    test "never refuse or log a nil key", %{tmp_dir: dir} do
      opts = [root: dir]
      for _ <- 1..3, do: :ok = Runs.start!(nil, opts)
      :ok = Runs.finish!(nil, :passed, opts)
      refute dir |> Path.join("mobile/ios/build") |> File.exists?()
    end
  end

  describe "refusal/1" do
    test "says what to do instead and that only the user clears the log" do
      for {why, says} <- [
            passed: "change the code first, or move on",
            failed: "Fix every failure that run showed",
            unfinished: "tell the user"
          ] do
        message = Runs.refusal(why)
        assert message =~ says
        assert message =~ "Only the user clears mobile/ios/build/ios.test.runs."
      end
    end
  end
end
