defmodule Kanban.PartitionedTestScriptTest do
  @moduledoc """
  Runs `test/partitioned_test.sh` in a throwaway repository with a stub for
  `mix`, so which files each partition gets, and what the script reports, is
  pinned without running the suite.
  """
  use ExUnit.Case, async: true

  import Kanban.HookRepo

  @times "test/partition_times.txt"

  # Keeps what each partition was started with in calls/, one argument per line.
  @stub_mix """
  [ "$1" = compile ] && exit "${STUB_COMPILE_EXIT:-0}"
  mkdir -p calls
  printf '%s\\n' "$@" > "calls/$MIX_TEST_PARTITION.args"
  echo "$ELIXIR_ERL_OPTIONS" > "calls/$MIX_TEST_PARTITION.erl"
  echo "output of partition $MIX_TEST_PARTITION"
  echo "Result: 7 passed"
  if [ -n "${STUB_TIMES:-}" ] && [ "${STUB_NO_TIMES:-}" != "$MIX_TEST_PARTITION" ]; then
    printf '%b' "$STUB_TIMES" > "$PARTITION_TIMES_FILE"
  fi
  if [ -n "${STUB_HANG:-}" ]; then
    echo $$ > "calls/$MIX_TEST_PARTITION.pid"
    exec sleep 300
  fi
  [ "${STUB_FAILS:-}" != "$MIX_TEST_PARTITION" ]
  """

  setup :throwaway_repo

  setup %{repo: repo} do
    copy!(repo, "test/partitioned_test.sh")
    stub!(repo, "mix", @stub_mix)
    :ok
  end

  describe "sharing out the test files" do
    test "every test file is given to exactly one group", %{repo: repo} do
      # The names must reach mix as they are, not as shell code or two words.
      odd = ["test/a b_test.exs", "test/$(touch ran)_test.exs", "test/*_test.exs"]
      files = odd ++ numbered(1..20) ++ ["test/deep/er/x_test.exs", "test/support/y_test.exs"]
      test_files(repo, files)
      times(repo, [{3, 0, "test/f04_test.exs"}, {0, 9, "test/a b_test.exs"}])

      assert {_, 0} = run(repo)
      assert all_files(repo) == Enum.sort(files)
      refute repo |> Path.join("ran") |> File.exists?()
    end

    test "groups with known times differ by no more than the longest file", %{repo: repo} do
      # By number, files 1, 4, 7 and 10 would share a group with all the slow ones.
      seconds = %{
        1 => 30,
        2 => 2,
        3 => 3,
        4 => 25,
        5 => 1,
        6 => 4,
        7 => 20,
        8 => 5,
        9 => 2,
        10 => 28
      }

      test_files(repo, numbered(1..10))
      times(repo, for({n, s} <- seconds, do: {s, 0, file(n)}))

      assert {_, 0} = run(repo)

      totals =
        for files <- groups(repo) do
          Enum.sum_by(files, fn "test/f" <> <<n::binary-2, _::binary>> ->
            seconds[String.to_integer(n)]
          end)
        end

      assert Enum.max(totals) - Enum.min(totals) <= 30
      assert Enum.sort(totals) == [37, 38, 45]
    end

    test "serial and async seconds are each shared out evenly", %{repo: repo} do
      # As one sum, 30 serial seconds would go beside no async file.
      test_files(repo, numbered(1..6))
      async = for n <- 4..6, do: {0, 10, file(n)}
      times(repo, [{30, 0, file(1)}, {29, 0, file(2)}, {28, 0, file(3)} | async])

      assert {_, 0} = run(repo)
      assert groups(repo) == for(n <- 1..3, do: [file(n), file(n + 3)])
    end

    test "the async seconds of a file with serial tests count too", %{repo: repo} do
      test_files(repo, numbered(1..3))
      times(repo, [{1, 50, file(1)}, {0, 40, file(2)}, {0, 5, file(3)}])

      assert {_, 0} = run(repo, [], [{"TEST_PARTITIONS", "2"}])
      assert groups(repo) == [[file(1)], [file(2), file(3)]]
    end

    test "by default the files go to four groups", %{repo: repo} do
      test_files(repo, numbered(1..8))

      assert {_, 0} = run(repo, [], [{"TEST_PARTITIONS", nil}])
      assert repo |> groups() |> Enum.map(&length/1) == [2, 2, 2, 2]
    end

    test "a test file without a known time still runs", %{repo: repo} do
      test_files(repo, numbered(1..4))
      times(repo, for(n <- 1..3, do: {5, 0, file(n)}))

      assert {_, 0} = run(repo)
      assert file(4) in all_files(repo)
    end

    test "a known time for a deleted file is ignored", %{repo: repo} do
      test_files(repo, numbered(1..3))
      times(repo, [{500, 0, "test/gone_test.exs"}, {1, 0, file(1)}])

      assert {_, 0} = run(repo)
      assert all_files(repo) == numbered(1..3)
    end

    test "a missing or empty list of times still runs every file", %{repo: repo} do
      test_files(repo, numbered(1..9))

      for list <- [nil, "", "# only a comment\n"] do
        if list, do: repo |> Path.join(@times) |> File.write!(list)

        assert {_, 0} = run(repo)

        assert repo |> groups() |> Enum.map(&length/1) == [3, 3, 3],
               "with the list #{inspect(list)}"

        assert all_files(repo) == numbered(1..9)
      end
    end

    test "a group without a file is not started, as mix would run the whole suite",
         %{repo: repo} do
      test_files(repo, numbered(1..2))

      assert {output, 0} = run(repo)
      assert output =~ "partition 1/3 passed"
      assert output =~ "partition 2/3 passed"
      refute output =~ "partition 3/3"
      assert repo |> groups() |> Enum.sort() == [[file(1)], [file(2)]]
    end

    test "without any test file it fails and starts nothing", %{repo: repo} do
      assert {output, 1} = run(repo)
      assert output =~ "no test ran"
      assert groups(repo) == []
    end

    test "when the shares are not the files on disk it fails and starts nothing", %{repo: repo} do
      # The shares are columns with tabs between them, so this name is cut off in them.
      test_files(repo, [file(1), "test/a\tb_test.exs"])

      assert {output, 1} = run(repo)
      assert output =~ "could not be shared out over the partitions, so no test ran"
      assert groups(repo) == []
    end

    test "a misnamed test file reaches mix, which warns about it", %{repo: repo} do
      misnamed = ["test/kanban/typo_tests.exs", "test/stray.ex"]
      ignored = ["test/test_helper.exs", "test/support/helpers.ex", "test/notes.md"]
      test_files(repo, [file(1) | misnamed ++ ignored])

      assert {_, 0} = run(repo)
      assert all_files(repo) == [file(1) | misnamed]
    end
  end

  describe "starting and reporting the groups" do
    setup %{repo: repo} do
      test_files(repo, numbered(1..6))
      :ok
    end

    test "each group gets its own number and so its own database", %{repo: repo} do
      assert {_, 0} = run(repo)

      assert repo |> Path.join("calls/*.args") |> Path.wildcard() |> Enum.map(&Path.basename/1) ==
               ["1.args", "2.args", "3.args"]

      for n <- 1..3, do: assert(read(repo, "calls/#{n}.erl") =~ "+S 4:4")
    end

    test "options of the script reach mix test", %{repo: repo} do
      assert {_, 0} = run(repo, ["--warnings-as-errors", "--seed", "7"])

      for n <- 1..3 do
        assert ["test", "--max-cases", "6", "--warnings-as-errors", "--seed", "7" | files] =
                 args(repo, n)

        assert Enum.all?(files, &String.ends_with?(&1, "_test.exs"))
      end
    end

    test "a failing group makes the script fail and prints its output", %{repo: repo} do
      assert {output, 1} = run(repo, [], [{"STUB_FAILS", "2"}])

      assert output =~ "== partition 2/3 FAILED; its full output follows\noutput of partition 2\n"
      assert output =~ "== partition 1/3 passed\nResult: 7 passed\n"
      refute output =~ "output of partition 1"
    end

    test "a failed compile starts no group", %{repo: repo} do
      assert {_, 1} = run(repo, [], [{"STUB_COMPILE_EXIT", "1"}])
      assert groups(repo) == []
    end

    test "a killed run stops the groups and prints the end of their logs", %{repo: repo} do
      port =
        Port.open({:spawn_executable, System.find_executable("bash")}, [
          :binary,
          :exit_status,
          :stderr_to_stdout,
          args: ["test/partitioned_test.sh"],
          cd: repo,
          env: for({k, v} <- env(repo, [{"STUB_HANG", "1"}]), do: {to_charlist(k), port_value(v)})
        ])

      {:os_pid, script} = Port.info(port, :os_pid)
      pids = for n <- 1..3, do: eventually(fn -> pid(repo, n) end)
      on_exit(fn -> System.cmd("kill", ["-KILL" | pids], stderr_to_stdout: true) end)

      System.cmd("kill", ["-TERM", "#{script}"])
      assert {output, 143} = collect(port, "")

      for n <- 1..3 do
        assert output =~ "== partition #{n}/3 killed before it ended"
        assert output =~ "output of partition #{n}\n"
      end

      for pid <- pids, do: eventually(fn -> not alive?(pid) end)
    end
  end

  describe "--record-times" do
    setup %{repo: repo} do
      test_files(repo, numbered(1..3))
      times(repo, [{1, 0, "test/old_test.exs"}])
      :ok
    end

    test "writes the files of a tenth of a second or more after a run that passed", %{repo: repo} do
      times =
        ~S(2.00\t0.00\ttest/b_test.exs\n0.03\t0.06\ttest/c_test.exs\n0.04\t0.06\ttest/a_test.exs\n)

      assert {output, 0} =
               run(repo, ["--record-times"], [{"STUB_TIMES", times}, {"TEST_PARTITIONS", "1"}])

      assert output =~ "wrote #{@times}"

      assert repo |> read(@times) |> String.split("\n") |> Enum.reject(&(&1 =~ ~r/^#/)) ==
               ["0.04\t0.06\ttest/a_test.exs", "2.00\t0.00\ttest/b_test.exs", ""]

      pairs = repo |> args(1) |> Enum.chunk_every(2, 1)
      assert ["--formatter", "ExUnit.CLIFormatter"] in pairs
      assert ["--formatter", "Kanban.PartitionTimesFormatter"] in pairs
    end

    test "leaves the list alone and fails when a group recorded no times", %{repo: repo} do
      before = read(repo, @times)

      for stub_times <- [nil, ~S(9\t0\ttest/f01_test.exs\n)] do
        env = [{"STUB_TIMES", stub_times}, {"STUB_NO_TIMES", "2"}]

        assert {output, 1} = run(repo, ["--record-times"], env)
        assert output =~ "a partition recorded no times"
        assert read(repo, @times) == before
      end
    end

    test "leaves the list alone when a group fails, and without the option", %{repo: repo} do
      before = read(repo, @times)
      stub_times = {"STUB_TIMES", ~S(9\t0\ttest/f01_test.exs\n)}

      assert {_, 1} = run(repo, ["--record-times"], [stub_times, {"STUB_FAILS", "1"}])
      assert read(repo, @times) == before

      assert {_, 0} = run(repo, [], [stub_times])
      assert read(repo, @times) == before
    end
  end

  describe "Kanban.PartitionTimesFormatter" do
    test "adds up each file's serial and async seconds", %{repo: repo} do
      events =
        module(SlowSerial, "test/a_test.exs", [{false, 1_500}, :skipped], 120) ++
          module(Async, "test/b_test.exs", [{true, 250_000}, {true, 40_000}], 30) ++
          module(AsyncToo, "test/a_test.exs", [{true, 70_000}], 0) ++
          module(Excluded, "test/c_test.exs", [:skipped], 0) ++
          module(SerialToo, "test/a_test.exs", [{false, 100}], 60)

      times = record(repo, events)

      assert Map.keys(times) == ["test/a_test.exs", "test/b_test.exs"]
      assert times["test/b_test.exs"] == {0.0, 0.29}

      # A serial module counts from its start to its end, longer than its tests.
      assert {serial, 0.07} = times["test/a_test.exs"]
      assert serial >= 0.18 and serial < 5
    end
  end

  test "the committed list holds seconds and a path on every line" do
    lines =
      "../../#{@times}" |> Path.expand(__DIR__) |> File.read!() |> String.split("\n", trim: true)

    for line <- lines, not String.starts_with?(line, "#") do
      assert line =~ ~r/^\d+\.\d\d\t\d+\.\d\d\ttest\/\S+_test\.exs$/
    end
  end

  # ------------------------------------------------------------ helpers

  defp file(n), do: "test/f#{String.pad_leading("#{n}", 2, "0")}_test.exs"
  defp numbered(range), do: Enum.map(range, &file/1)
  defp test_files(repo, files), do: Enum.each(files, &write!(repo, &1))

  defp times(repo, entries) do
    lines = Enum.map(entries, fn {serial, async, file} -> "#{serial}\t#{async}\t#{file}\n" end)
    repo |> Path.join(@times) |> File.write!(["# a comment\n" | lines])
  end

  defp run(repo, args \\ [], env \\ []) do
    repo |> Path.join("calls") |> File.rm_rf!()
    run_bash(repo, ["test/partitioned_test.sh" | args], env(repo, env))
  end

  # Every variable the script reads is set, so the tests do not depend on the
  # run of the script they are part of.
  defp env(repo, env) do
    %{
      "PATH" => Path.join(repo, "bin") <> ":" <> System.fetch_env!("PATH"),
      "TEST_PARTITIONS" => "3",
      "TEST_MAX_CASES" => "6",
      "TEST_SCHEDULERS" => "4",
      "ELIXIR_ERL_OPTIONS" => nil,
      "MIX_TEST_PARTITION" => nil
    }
    |> Map.merge(Map.new(env))
    |> Map.to_list()
  end

  defp port_value(nil), do: false
  defp port_value(value), do: to_charlist(value)

  defp read(repo, path), do: repo |> Path.join(path) |> File.read!()
  defp args(repo, n), do: repo |> read("calls/#{n}.args") |> String.split("\n", trim: true)

  # The files each started group got, in the order of its number.
  defp groups(repo) do
    for path <- repo |> Path.join("calls/*.args") |> Path.wildcard() do
      path |> File.read!() |> String.split("\n", trim: true) |> Enum.filter(&(&1 =~ ~r/^test\//))
    end
  end

  # What ExUnit tells a formatter about a module whose teardown takes `teardown` ms.
  defp module(name, file, tests, teardown) do
    file = Path.expand(file)
    finished = %ExUnit.Test{name: :t, module: name}

    for_tests =
      Enum.map(tests, fn
        {async, time} ->
          {:test_finished, %{finished | time: time, tags: %{file: file, async: async}}}

        # ExUnit gives a skipped or excluded test no async tag.
        :skipped ->
          {:test_finished, %{finished | state: {:skipped, "why"}, tags: %{file: file}}}
      end)

    module = %ExUnit.TestModule{name: name, file: file}
    [{:module_started, module}] ++ for_tests ++ [{:wait, teardown}, {:module_finished, module}]
  end

  # Gives the events to the formatter, and reads the file it writes.
  defp record(repo, events) do
    {:ok, state} = Kanban.PartitionTimesFormatter.init([])
    state = %{state | path: Path.join(repo, "times")}
    events = [{:suite_started, []} | events] ++ [{:suite_finished, %{}}]
    _state = Enum.reduce(events, state, &tell/2)

    repo |> read("times") |> String.split("\n", trim: true) |> Map.new(&times_of_line/1)
  end

  defp tell({:wait, milliseconds}, state) do
    Process.sleep(milliseconds)
    state
  end

  defp tell(event, state) do
    {:noreply, state} = Kanban.PartitionTimesFormatter.handle_cast(event, state)
    state
  end

  defp times_of_line(line) do
    [serial, async, file] = String.split(line, "\t")
    {file, {String.to_float(serial), String.to_float(async)}}
  end

  defp all_files(repo), do: repo |> groups() |> List.flatten() |> Enum.sort()

  defp pid(repo, n) do
    case repo |> Path.join("calls/#{n}.pid") |> File.read() do
      {:ok, text} -> if String.ends_with?(text, "\n"), do: String.trim(text)
      {:error, :enoent} -> nil
    end
  end

  defp alive?(pid), do: match?({_, 0}, System.cmd("ps", ["-p", pid]))

  defp collect(port, output) do
    receive do
      {^port, {:data, data}} -> collect(port, output <> data)
      {^port, {:exit_status, status}} -> {output, status}
    after
      30_000 -> flunk("the script did not end; it printed: #{output}")
    end
  end

  defp eventually(check, tries \\ 600) do
    cond do
      result = check.() -> result
      tries == 0 -> flunk("still not so after 30 seconds")
      true -> Process.sleep(50) && eventually(check, tries - 1)
    end
  end
end
