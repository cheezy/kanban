defmodule Mix.Tasks.Ios.TestTest do
  # async: false — swaps the process-wide Mix shell.
  use ExUnit.Case, async: false

  import Kanban.IosTools

  @moduletag :tmp_dir

  @task Mix.Tasks.Ios.Test
  @simulator ["--simulator", "iPhone 17"]
  @log "mobile/ios/build/ios.test.log"

  setup do
    previous_shell = Mix.shell()
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(previous_shell) end)
    :ok
  end

  test "generates the project and tests the whole scheme", %{tmp_dir: dir} do
    opts = passing(dir)
    assert @task.test(@simulator, opts) == :ok

    assert calls(dir) == [
             "xcodegen generate --quiet --spec mobile/ios/project.yml",
             "xcrun simctl list devices available -j",
             "xcodebuild -version",
             "xcodebuild test -project mobile/ios/Stride.xcodeproj -scheme Stride " <>
               "-skipPackagePluginValidation -destination platform=iOS Simulator,id=NEW-17 " <>
               "-parallel-testing-worker-count 2"
           ]

    assert_received {:mix_shell, :info, ["Testing on iPhone 17 (iOS 27.2)"]}
    assert_received {:mix_shell, :info, ["✔ Test run with 12 tests in 3 suites passed"]}

    assert_received {:mix_shell, :info, ["iOS tests passed: 12 in Swift Testing, 1 in XCTest"]}

    assert_received {:mix_shell, :info,
                     ["iOS test record: commit unknown, Xcode unknown, " <> rest]}

    assert rest =~
             ~r/^iPhone 17 \(iOS 27\.2\), the whole scheme, audits off, passed 12 in Swift Testing and 1 in XCTest, \d{4}-/

    assert dir |> Path.join(@log) |> File.read!() =~ "cd /x\n"
    refute_received {:mix_shell, :info, ["cd /x"]}
  end

  test "records the commit, the changes, the Xcode and the tests it passed", %{tmp_dir: dir} do
    git = """
    case "$1" in
      rev-parse) echo 0123456789ab ;;
      diff) [ "$2" = HEAD ] && echo "+changed" ;;
    esac
    """

    xcodebuild = """
    if [ "$1" = -version ]; then printf 'Xcode 27.2\nBuild version 17C52\n'; exit 0; fi
    echo '✔ Test run with 3 tests in 1 suite passed'
    """

    opts = stub_tools!(dir, %{"git" => git, "xcodebuild" => xcodebuild})
    assert @task.test(["StrideTests" | @simulator], opts) == :ok

    fingerprint = Mix.Ios.Record.fingerprint("+changed\n", "")

    assert_received {:mix_shell, :info,
                     ["iOS test record: commit 0123456789ab with uncommitted changes " <> rest]}

    assert rest =~
             "#{fingerprint}, Xcode 27.2 (17C52), iPhone 17 (iOS 27.2), StrideTests, " <>
               "audits off, passed 3 in Swift Testing and 0 in XCTest, "

    assert [line] =
             dir
             |> Path.join("mobile/ios/build/ios.test.record")
             |> File.read!()
             |> String.split("\n", trim: true)

    assert line =~ "commit 0123456789ab with uncommitted changes #{fingerprint}"
  end

  test "writes no record when the tests fail", %{tmp_dir: dir} do
    opts = stub_tools!(dir, %{"xcodebuild" => "exit 65"})
    assert_raise Mix.Error, fn -> @task.test(@simulator, opts) end
    refute dir |> Path.join("mobile/ios/build/ios.test.record") |> File.exists?()
  end

  describe "--audits" do
    # The stub writes the variable xcodebuild hands the test runner to the
    # calls file, so the test sees the environment the run had.
    @env_xcodebuild """
    [ "$1" = -version ] && exit 0
    echo "env ${TEST_RUNNER_STRIDE_AUDITS-unset}" >> "$(dirname "$0")/../calls"
    echo '✔ Test run with 3 tests in 1 suite passed'
    """

    test "hands STRIDE_AUDITS=1 to the test runner and records audits on", %{tmp_dir: dir} do
      opts = stub_tools!(dir, %{"xcodebuild" => @env_xcodebuild})
      assert @task.test(["--audits" | @simulator], opts) == :ok

      assert called?(dir, ~r/^env 1$/)
      assert_received {:mix_shell, :info, ["iOS test record: " <> line]}
      assert line =~ ", the whole scheme, audits on, passed 3"
    end

    test "is left out without the switch, and the run records audits off", %{tmp_dir: dir} do
      opts = stub_tools!(dir, %{"xcodebuild" => @env_xcodebuild})
      assert @task.test(@simulator, opts) == :ok

      assert called?(dir, ~r/^env unset$/)
      refute called?(dir, ~r/^env 1$/)
      assert_received {:mix_shell, :info, ["iOS test record: " <> line]}
      assert line =~ ", the whole scheme, audits off, passed 3"
    end

    test "makes a new run of code that already passed without it", %{tmp_dir: dir} do
      opts = passing(dir, git(dir))
      assert @task.test(@simulator, opts) == :ok
      assert @task.test(["--audits" | @simulator], opts) == :ok

      assert_raise Mix.Error, ~r/already passed on this simulator/, fn ->
        @task.test(["--audits" | @simulator], opts)
      end
    end

    test "env/1 names the variable only for a run with the audits" do
      record = %Mix.Ios.Record{
        commit: "c",
        changes: nil,
        xcode: "x",
        device: "d",
        tests: []
      }

      assert @task.env(record) == []
      assert @task.env(%{record | audits: true}) == [{"TEST_RUNNER_STRIDE_AUDITS", "1"}]
    end
  end

  test "prints everything with --verbose", %{tmp_dir: dir} do
    opts = passing(dir)
    assert @task.test(["--verbose" | @simulator], opts) == :ok
    assert_received {:mix_shell, :info, ["cd /x"]}
  end

  test "runs only the tests named, and passes on what follows --", %{tmp_dir: dir} do
    args = ["StrideKitTests/AuthStoreTests", "StrideUITests"] ++ @simulator ++ ["--", "-quiet"]

    opts = passing(dir)
    assert @task.test(args, opts) == :ok

    assert last_call(dir) =~
             ~r/-only-testing:StrideKitTests\/AuthStoreTests -only-testing:StrideUITests -quiet$/
  end

  test "fails when xcodebuild does, naming the failures and the log", %{tmp_dir: dir} do
    opts = stub_tools!(dir, %{"xcodebuild" => "echo 'V.swift:3:1: error: no type'; exit 65"})

    assert_raise Mix.Error, ~r/exited 65.*#{@log}/, fn -> @task.test(@simulator, opts) end

    # As it is printed, at the end of the output, and in the list of failures.
    for _ <- 1..3 do
      assert_received {:mix_shell, :info, ["V.swift:3:1: error: no type"]}
    end
  end

  test "fails when no Swift Testing test ran", %{tmp_dir: dir} do
    for line <- ["** TEST SUCCEEDED **", "Test run with 0 tests in 0 suites passed", xctest()] do
      opts = stub_tools!(dir, %{"xcodebuild" => "cat <<'EOF'\n#{line}\nEOF"})

      assert_raise Mix.Error, ~r/ran no Swift Testing tests/, fn ->
        @task.test(@simulator, opts)
      end
    end
  end

  test "lets the named tests be XCTest ones, but not none", %{tmp_dir: dir} do
    opts = stub_tools!(dir, %{"xcodebuild" => "cat <<'EOF'\n#{xctest()}\nEOF"})
    assert @task.test(["StrideUITests" | @simulator], opts) == :ok

    opts = stub_tools!(dir)

    assert_raise Mix.Error, ~r/ran no Nope tests/, fn ->
      @task.test(["Nope" | @simulator], opts)
    end
  end

  test "fails before the build when the project or the simulator is not there", %{tmp_dir: dir} do
    opts = stub_tools!(dir, %{"xcodegen" => "exit 1"})
    assert_raise Mix.Error, ~r/xcodegen/, fn -> @task.test(@simulator, opts) end

    opts = stub_tools!(dir)

    assert_raise Mix.Error, ~r/No simulator is named iPod/, fn ->
      @task.test(["--simulator", "iPod"], opts)
    end

    refute called?(dir, "xcodebuild")
  end

  test "checks the iOS lessons first and builds nothing when a line breaks one", %{tmp_dir: dir} do
    path = Path.join(dir, "mobile/ios/Stride/A.swift")
    path |> Path.dirname() |> File.mkdir_p!()
    File.write!(path, "print(token)\n")

    opts =
      stub_tools!(dir, %{"git" => ~s([ "$1" != ls-files ] || echo mobile/ios/Stride/A.swift)})

    assert_raise Mix.Error, ~r/1 line\(s\) break an iOS lesson/, fn ->
      @task.test(@simulator, opts)
    end

    assert called?(dir, ~r/^git ls-files/)
    refute called?(dir, ~r/^xcode/)
  end

  test "says the lessons were not checked when there is no git", %{tmp_dir: dir} do
    assert @task.test(@simulator, passing(dir)) == :ok

    assert_received {:mix_shell, :info,
                     ["The iOS lessons were not checked: git is not installed"]}
  end

  test "refuses an unknown option before it runs anything", %{tmp_dir: dir} do
    opts = stub_tools!(dir)
    assert_raise OptionParser.ParseError, fn -> @task.test(["--nope"], opts) end
    assert calls(dir) == []
  end

  describe "a repeat run" do
    test "is refused after a pass, with nothing changed, and runs nothing", %{tmp_dir: dir} do
      opts = passing(dir, git(dir))
      assert @task.test(@simulator, opts) == :ok

      assert_raise Mix.Error, ~r/already passed on this simulator/, fn ->
        @task.test(@simulator, opts)
      end

      assert dir |> calls() |> Enum.count(&(&1 =~ ~r/^xcodebuild test/)) == 1
    end

    test "is refused after a failure until the code changes", %{tmp_dir: dir} do
      failing = %{"xcodebuild" => "echo 'V.swift:3:1: error: no type'; exit 65"}
      opts = stub_tools!(dir, Map.merge(failing, git(dir)))
      assert_raise Mix.Error, ~r/exited 65/, fn -> @task.test(@simulator, opts) end

      assert_raise Mix.Error, ~r/already failed on this simulator/, fn ->
        @task.test(@simulator, opts)
      end

      dir |> Path.join("diff") |> File.write!("+fixed\n")
      assert_raise Mix.Error, ~r/exited 65/, fn -> @task.test(@simulator, opts) end
    end

    test "is allowed once after a run that ended without a result", %{tmp_dir: dir} do
      opts = stub_tools!(dir, dir |> git() |> Map.put("xcodebuild", "exit 65"))

      for _ <- 1..2 do
        assert_raise Mix.Error, ~r/exited 65/, fn -> @task.test(@simulator, opts) end
      end

      assert_raise Mix.Error, ~r/ended without a result/, fn -> @task.test(@simulator, opts) end
    end

    test "is a new run on another simulator, with other tests or other arguments",
         %{tmp_dir: dir} do
      opts = passing(dir, git(dir))

      for args <- [
            @simulator,
            ["--simulator", "iPad (A16)"],
            ["StrideTests" | @simulator],
            @simulator ++ ["--", "-quiet"]
          ] do
        assert @task.test(args, opts) == :ok
      end
    end

    test "records xcodebuild arguments, so a narrowed run is not the whole scheme",
         %{tmp_dir: dir} do
      opts = passing(dir, git(dir))
      assert @task.test(@simulator ++ ["--", "-only-testing:StrideTests"], opts) == :ok

      assert_received {:mix_shell, :info, ["iOS test record: " <> line]}

      assert line =~
               ", the whole scheme with xcodebuild arguments -only-testing:StrideTests, " <>
                 "audits off, passed"
    end
  end

  test "result/2 names how a run ended" do
    output = %Mix.Ios.Output{log: nil, verbose?: false, swift_tests: 1}
    assert @task.result({output, 0}, []) == :passed
    assert @task.result({%{output | swift_tests: 0}, 0}, []) == :failed
    assert @task.result({output, 65}, []) == :unfinished

    assert @task.result({%{output | failures: ["V.swift:3:1: error: no type"]}, 65}, []) ==
             :failed
  end

  test "run/1 takes the task's arguments" do
    assert_raise OptionParser.ParseError, fn -> @task.run(["--nope"]) end
  end

  # A git stub naming a commit, whose diff is the file `diff` in `dir`.
  defp git(dir) do
    %{
      "git" => """
      case "$1" in
        rev-parse) echo 0123456789ab ;;
        diff) [ ! -f "#{dir}/diff" ] || cat "#{dir}/diff" ;;
      esac
      """
    }
  end

  defp passing(dir, bodies \\ %{}) do
    stub_tools!(
      dir,
      Map.merge(
        %{
          "xcodebuild" => """
          cat <<'EOF'
          cd /x
          ✔ Test run with 12 tests in 3 suites passed
          #{xctest()}
          EOF
          """
        },
        bodies
      )
    )
  end

  defp xctest, do: "Test Case '-[StrideUITests.LaunchUITests testLaunches]' passed (7.0 seconds)."
end
