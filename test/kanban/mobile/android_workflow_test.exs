defmodule Kanban.Mobile.AndroidWorkflowTest do
  @moduledoc """
  Guards android.yml's emulator tests (W2864): the gate flows on every change
  and every emulator test nightly, on a phone and a tablet, with the results of
  a failed attempt kept. The shell steps are run here against fake tools, as
  are mobile/android/check_flows.sh and android-rerun.yml's one step.
  docs/android-ci.md describes the workflows.
  """
  use ExUnit.Case, async: true

  @moduletag :tmp_dir

  @root Path.expand("../../..", __DIR__)
  @argument "-Pandroid.testInstrumentationRunnerArguments"
  @gate "tests=:app:connectedDebugAndroidTest #{@argument}.class=com.stridelikeaboss.app.FlowSuite"
  @full "tests=connectedDebugAndroidTest --continue " <>
          "#{@argument}.notAnnotation=com.stridelikeaboss.app.LocalGate " <>
          "#{@argument}.notClass=com.stridelikeaboss.app.FlowSuite"

  @flows [
    {"signin.SignInTest", "allowSignsInAndShowsTheApp"},
    {"flow.ApproveFlowTest", "aMatchApprovesTheReviewAndNextOpensTheNextOne"},
    {"flow.ApproveFlowTest", "aFingerThatDoesNotMatchLeavesTheReviewOpen"},
    {"flow.RequestChangesFlowTest", "requestsChangesFromAReview"},
    {"flow.LargeChangeFlowTest", "aLargeChangeIsGuardedOnAPhoneAndApprovedOnATablet"},
    {"flow.PromoteFlowTest", "movesTwoTasksToReady"}
  ]

  describe "the suite a run picks" do
    for {event, asked, picked} <- [
          {"push", "", "gate"},
          {"pull_request", "", "gate"},
          {"workflow_dispatch", "gate", "gate"},
          {"workflow_dispatch", "full", "full"},
          {"schedule", "", "full"}
        ] do
      @event event
      @asked asked
      @picked picked
      @tests if picked == "gate", do: @gate, else: @full
      @build if picked == "gate",
               do: "build=:app:assembleDebug :app:assembleDebugAndroidTest",
               else: "build=assembleDebug assembleDebugAndroidTest"

      test "#{event} #{asked} runs the #{picked} suite", %{tmp_dir: dir} do
        output = Path.join(dir, "output")
        env = [{"EVENT", @event}, {"SUITE", @asked}, {"GITHUB_OUTPUT", output}]

        assert {_, 0} = "android.yml" |> script("Pick the suite") |> run(dir, env)
        assert File.read!(output) == "suite=#{@picked}\n#{@tests}\n#{@build}\n"
      end
    end

    test "a nightly schedule and a manual choice start the full suite" do
      workflow = workflow("android.yml")

      assert workflow =~ ~r/^  schedule:\n    - cron: "\d+ \d+ \* \* \*"$/m
      assert workflow =~ ~s(        options: [ "gate", "full" ]\n        default: "gate"\n)
    end
  end

  describe "the emulator tests" do
    test "run on a phone and a tablet, and one failing leaves the other running" do
      job = emulator_job()

      assert job =~ ~s(      matrix:\n        profile: [ "pixel_7", "pixel_tablet" ]\n    steps:)
      assert job =~ "      fail-fast: false\n"
      assert length(Regex.scan(~r/^          profile: \$\{\{ matrix\.profile \}\}$/m, job)) == 2
    end

    test "only the first attempt and its upload may fail without failing the job" do
      allowed = "        continue-on-error: true\n"

      assert emulator_step("Instrumented tests on an emulator") =~ allowed
      assert emulator_step("Keep the first attempt's results") =~ allowed
      assert length(Regex.scan(~r/continue-on-error/, emulator_job())) == 2
    end

    # The tablet's app did not fit the default storage (run 51312650604).
    test "both attempts give the emulator the storage and memory the workflow names" do
      assert workflow("android.yml") =~ ~r/^  EMULATOR_DISK: 10G\n  EMULATOR_RAM: 4096M$/m

      sizes =
        ~r/^          disk-size: \$\{\{ env\.EMULATOR_DISK \}\}\n          ram-size: \$\{\{ env\.EMULATOR_RAM \}\}$/m

      assert length(Regex.scan(sizes, emulator_job())) == 2
    end

    test "the app is built before the first emulator starts" do
      build = "      - name: Build the app and its emulator tests\n"
      [before, _] = String.split(emulator_job(), "      - name: Instrumented tests", parts: 2)

      assert before =~ build

      assert emulator_step("Build the app and its emulator tests") =~
               "        run: ./gradlew ${{ needs.project.outputs.build }}\n"
    end

    test "each failed attempt keeps its results under a name of its own" do
      first = step("android.yml", "Keep the first attempt's results")
      last = emulator_step("Keep the test results")

      assert first =~ "        if: steps.emulator.outcome == 'failure'\n"
      assert last =~ "        if: failure() || cancelled()\n"

      name = "android-emulator-${{ matrix.profile }}-${{ needs.project.outputs.suite }}"
      assert first =~ "          name: #{name}-attempt-1\n"
      assert last =~ "          name: #{name}-results\n"

      assert kept(first) == kept(last)

      assert kept(first) == [
               "mobile/android/**/build/outputs/androidTest-results/**",
               "mobile/android/**/build/reports/androidTests/**"
             ]
    end

    # The second attempt writes over the first one's results.
    test "the first attempt's results are kept before the second attempt" do
      [before, _] = emulator_job() |> String.split("(second attempt)", parts: 2)
      assert before =~ "- name: Keep the first attempt's results\n"
    end
  end

  describe "the emulator's device profile" do
    test "one the runner knows installs nothing", %{tmp_dir: dir} do
      tools(dir, ["pixel_7", "pixel_tablet"], ["pixel_7"])

      assert {output, 0} = check_profile(dir)
      assert output =~ "Device profile pixel_tablet found."
      refute dir |> Path.join("installed") |> File.exists?()
    end

    test "one only a newer release knows is found after installing it", %{tmp_dir: dir} do
      tools(dir, ["pixel_7"], ["pixel_7", "pixel_tablet"])

      assert {output, 0} = check_profile(dir)
      assert output =~ "Device profile pixel_tablet found."
    end

    test "one no release knows fails the job by name", %{tmp_dir: dir} do
      tools(dir, ["pixel_7"], ["pixel_7"])

      assert {output, 1} = check_profile(dir)
      assert output =~ "::error::avdmanager has no device profile named pixel_tablet"
    end

    test "one whose name only starts with another's is not that one", %{tmp_dir: dir} do
      tools(dir, ["pixel_tablet_2"], ["pixel_tablet_2"])

      assert {output, 1} = check_profile(dir)
      assert output =~ "::error::avdmanager has no device profile named pixel_tablet"
    end

    test "a download that failed is named, not the profile", %{tmp_dir: dir} do
      tools(dir, ["pixel_7"], [])

      assert {output, 1} = check_profile(dir)
      assert output =~ "::error::sdkmanager could not install"
      refute output =~ "no device profile named"
    end

    test "a half-finished download keeps the tools it had", %{tmp_dir: dir} do
      tools(dir, ["pixel_7"], [])
      dir |> Path.join("cmdline-tools/20.0") |> File.mkdir_p!()

      assert {_, 1} = check_profile(dir)
      assert dir |> Path.join("cmdline-tools/latest/bin/avdmanager") |> File.exists?()
    end

    test "a list avdmanager could not give is named, not the profile", %{tmp_dir: dir} do
      tools(dir, ["pixel_7"], ["pixel_tablet"])
      dir |> Path.join("cmdline-tools/fresh/bin/avdmanager") |> executable("exit 1\n")

      assert {output, 1} = check_profile(dir)
      assert output =~ "::error::avdmanager could not list its device profiles"
      refute output =~ "no device profile named"
    end

    test "a list that failed once is asked for again", %{tmp_dir: dir} do
      tools(dir, [], ["pixel_7", "pixel_tablet"])
      dir |> Path.join("cmdline-tools/latest/bin/avdmanager") |> executable("exit 1\n")

      assert {output, 0} = check_profile(dir)
      assert output =~ "Device profile pixel_tablet found."
    end

    test "nothing skips the check or its failure" do
      refute step("android.yml", "Check the emulator profile") =~ ~r/^        (if|continue-on)/m
    end
  end

  describe "emulator_tests.sh" do
    test "passes a gate run with every flow in it, and hands Gradle its arguments", %{
      tmp_dir: dir
    } do
      android = project(dir, app: Enum.map(@flows, &testcase/1))

      assert {output, 0} = emulator_tests(android, ["gate", ":app:run", "-Pa=b"])
      assert output =~ "== every gate flow ran"
      assert android |> Path.join("asked") |> File.read!() == ":app:run -Pa=b\n"
    end

    # Gradle passed run 51229555822 with "Failed to install APK" ten times.
    test "fails a gate run whose app never installed", %{tmp_dir: dir} do
      assert {output, 1} = dir |> project(app: []) |> emulator_tests(["gate"])
      assert output =~ "SignInTest#allowSignsInAndShowsTheApp did not run"
    end

    test "an earlier run's results do not answer for this one", %{tmp_dir: dir} do
      android = project(dir, app: Enum.map(@flows, &testcase/1))
      assert {_, 0} = emulator_tests(android, ["gate"])
      gradlew(android, app: [])

      assert {_, 1} = emulator_tests(android, ["gate"])
    end

    test "passes a full run with a test from every module", %{tmp_dir: dir} do
      one = [testcase({"SomeTest", "works"})]
      android = project(dir, [{:app, one}, {"core/auth", one}])

      assert {_, 0} = emulator_tests(android, ["full"])
    end

    test "fails a full run that left a module out, and names it", %{tmp_dir: dir} do
      android = project(dir, [{:app, [testcase({"SomeTest", "works"})]}, {"core/auth", []}])

      assert {output, 1} = emulator_tests(android, ["full"])
      assert output =~ "== no emulator test ran in core/auth\n"
      refute output =~ "ran in app"
    end

    test "fails a full run with an empty result file", %{tmp_dir: dir} do
      android = project(dir, app: [~s(<testsuite tests="0" />)])
      assert {_, 1} = emulator_tests(android, ["full"])
    end

    test "fails a full run that finds no module with tests", %{tmp_dir: dir} do
      assert {output, 1} = dir |> project([]) |> emulator_tests(["full"])
      assert output =~ "== no module has emulator tests"
    end

    for suite <- ["gate", "full"] do
      @suite suite
      test "a Gradle failure fails the #{suite} run whatever the results", %{tmp_dir: dir} do
        android = project(dir, app: Enum.map(@flows, &testcase/1))
        gradlew(android, [app: Enum.map(@flows, &testcase/1)], 1)

        assert {_, 1} = emulator_tests(android, [@suite])
      end
    end

    for args <- [[], ["nightly"]] do
      @args args
      test "refuses the suite #{inspect(args)} and runs nothing", %{tmp_dir: dir} do
        android = project(dir, app: [])

        assert {_, 64} = emulator_tests(android, @args)
        refute android |> Path.join("asked") |> File.exists?()
      end
    end

    # Run 51319773606 failed with no word of why Android's services were gone.
    test "a failed run keeps each connected emulator's log, and no offline one's", ctx do
      android = project(ctx.tmp_dir, app: [])
      devices(android, [{"emulator-5554", "device"}, {"emulator-5556", "offline"}], 1)

      assert {output, 1} = emulator_tests(android, ["gate"])
      refute output =~ "Android itself restarted"

      assert logs(android) == ["logcat-emulator-5554.txt"]

      assert android |> kept_log("emulator-5554") |> File.read!() ==
               "-s emulator-5554 logcat -b main,system,crash -d\n"
    end

    test "a failed run says when Android itself restarted", %{tmp_dir: dir} do
      android = project(dir, app: [])
      devices(android, [{"emulator-5554", "device"}], 3)

      assert {output, 1} = emulator_tests(android, ["full"])

      assert output =~
               "== Android itself restarted on emulator-5554: its system server started 3 times\n"
    end

    test "a failed run whose emulator gives no start count says nothing of a restart", ctx do
      android = project(ctx.tmp_dir, app: [])
      devices(android, [{"emulator-5554", "device"}], "")

      assert {output, 1} = emulator_tests(android, ["gate"])
      refute output =~ "restarted"
      refute output =~ "integer"
    end

    test "a failed run without the SDK's adb still fails for its own reason", %{tmp_dir: dir} do
      assert {output, 1} = dir |> project(app: []) |> emulator_tests(["gate"])
      assert output =~ "did not run"
      refute output =~ "adb"
    end

    test "a run that passed keeps no log", %{tmp_dir: dir} do
      android = project(dir, app: Enum.map(@flows, &testcase/1))
      devices(android, [{"emulator-5554", "device"}], 3)

      assert {output, 0} = emulator_tests(android, ["gate"])
      refute output =~ "restarted"
      assert logs(android) == []
    end

    test "an earlier failed run's log is gone after a run that passed", %{tmp_dir: dir} do
      android = project(dir, app: [])
      devices(android, [{"emulator-5554", "device"}], 1)
      assert {_, 1} = emulator_tests(android, ["gate"])

      gradlew(android, app: Enum.map(@flows, &testcase/1))
      assert {_, 0} = emulator_tests(android, ["gate"])
      assert logs(android) == []
    end

    test "the logs land in a folder both uploads take" do
      assert "mobile/android/**/build/outputs/androidTest-results/**" in kept(
               emulator_step("Keep the test results")
             )
    end
  end

  describe "check_flows.sh" do
    test "passes a run with every flow in it", %{tmp_dir: dir} do
      results(dir, Enum.map(@flows, &testcase/1))
      assert {"== every gate flow ran\n", 0} = check_flows(dir)
    end

    test "fails a run that left a flow out, and names it", %{tmp_dir: dir} do
      results(dir, @flows |> List.delete_at(4) |> Enum.map(&testcase/1))

      assert {output, 1} = check_flows(dir)

      assert output ==
               "== the gate flow LargeChangeFlowTest#aLargeChangeIsGuardedOnAPhoneAndApprovedOnATablet did not run\n"
    end

    test "counts a flow only under its own class", %{tmp_dir: dir} do
      moved = List.replace_at(@flows, 5, {"flow.OtherPromoteFlowTest", "movesTwoTasksToReady"})
      results(dir, Enum.map(moved, &testcase/1))

      assert {output, 1} = check_flows(dir)
      assert output =~ "PromoteFlowTest#movesTwoTasksToReady did not run"
    end

    test "fails a run that skipped a test", %{tmp_dir: dir} do
      skipped = ~s(<testcase name="other" classname="com.stridelikeaboss.app.signin.SignInTest">)
      results(dir, Enum.map(@flows, &testcase/1) ++ [skipped, "<skipped />", "</testcase>"])

      assert {output, 1} = check_flows(dir)
      assert output =~ "a test was skipped"
    end

    test "fails when the run left no results", %{tmp_dir: dir} do
      results(dir, [])
      dir |> Path.join("mobile/android/app") |> File.rm_rf!()

      assert {output, 1} = check_flows(dir)
      assert output |> String.split("\n", trim: true) |> length() == length(@flows)
    end
  end

  describe "android-rerun.yml" do
    test "reruns a run whose emulator jobs never got a runner", %{tmp_dir: dir} do
      output = rerun(dir, "77", "Emulator tests (pixel_7, gate)\tcancelled\t0\t0\n")

      assert output =~ "rerunning them once"
      assert gh_calls(dir) =~ "run rerun 77 --failed"
    end

    test "leaves a run alone when a job that started failed", %{tmp_dir: dir} do
      jobs = "Emulator tests (pixel_7, gate)\tcancelled\t0\t0\nBuild\tfailure\t12\t9\n"

      assert rerun(dir, "77", jobs) =~ "A job that started failed; not rerunning:"
      refute gh_calls(dir) =~ "run rerun"
    end

    test "leaves a run alone when a newer one took its place", %{tmp_dir: dir} do
      jobs = "Emulator tests (pixel_7, gate)\tcancelled\t0\t0\n"

      assert rerun(dir, "78", jobs) =~ "is not the newest Android CI run"
      refute gh_calls(dir) =~ "run rerun"
    end
  end

  defp workflow(file), do: @root |> Path.join(".github/workflows/#{file}") |> File.read!()

  defp emulator_job do
    [_, job] = "android.yml" |> workflow() |> String.split("\n  instrumented:\n", parts: 2)
    job
  end

  # The lines of the step named `name`, after its `- name:` line.
  defp step(file, name), do: file |> workflow() |> step_in(name)

  defp emulator_step(name), do: step_in(emulator_job(), name)

  defp step_in(text, name) do
    [step] =
      Regex.run(
        ~r/^      - name: #{Regex.escape(name)}\n((?:        .*\n|\n(?=        ))+)/m,
        text,
        capture: :all_but_first
      )

    step
  end

  # The shell a step runs, without its indentation.
  defp script(file, name) do
    [_, script] = file |> step(name) |> String.split("        run: |\n", parts: 2)
    String.replace(script, ~r/^          /m, "")
  end

  # The paths an upload step keeps.
  defp kept(step),
    do: ~r/^            (mobile\S+)$/m |> Regex.scan(step) |> Enum.map(&List.last/1)

  # Runs a step's shell as GitHub does, with the fake tools of `dir` first on PATH.
  defp run(script, dir, env) do
    path = {"PATH", Path.join(dir, "bin") <> ":" <> System.get_env("PATH")}
    System.cmd("bash", ["-e", "-c", script], env: [path | env], stderr_to_stdout: true)
  end

  defp check_profile(dir) do
    env = [{"ANDROID_HOME", dir}, {"PROFILE", "pixel_tablet"}]
    "android.yml" |> script("Check the emulator profile") |> run(dir, env)
  end

  # An SDK whose avdmanager knows `known`, and whose sdkmanager installs a
  # release that knows `newer`, or nothing when that is empty.
  defp tools(dir, known, newer) do
    avdmanager(dir, "latest", known)
    avdmanager(dir, "fresh", newer)

    install =
      if newer != [],
        do: ~s(touch "#{dir}/installed"; cp -R "#{dir}/cmdline-tools/fresh" "$dest"),
        else: "exit 1"

    executable(Path.join(dir, "cmdline-tools/latest/bin/sdkmanager"), """
    dest="#{dir}/cmdline-tools/20.0"
    [ "$1" = "cmdline-tools;20.0" ] || exit 1
    #{install}
    """)
  end

  defp avdmanager(dir, release, profiles) do
    dir
    |> Path.join("cmdline-tools/#{release}/bin/avdmanager")
    |> executable(
      ~s([ "$*" = "list device -c" ] || exit 1\nprintf '%s\\n' #{Enum.join(profiles, " ")}\n)
    )
  end

  defp executable(path, body) do
    path |> Path.dirname() |> File.mkdir_p!()
    File.write!(path, "#!/bin/bash\n" <> body)
    File.chmod!(path, 0o755)
  end

  defp testcase({class, name}),
    do: ~s(<testcase name="#{name}" classname="com.stridelikeaboss.app.#{class}" time="1.0" />)

  # A copy of check_flows.sh beside one emulator's result file.
  defp results(dir, lines) do
    android = Path.join(dir, "mobile/android")
    folder = Path.join(android, "app/build/outputs/androidTest-results/connected/debug")
    File.mkdir_p!(folder)
    folder |> Path.join("TEST-Pixel_7(AVD) - 17.xml") |> File.write!(Enum.join(lines, "\n"))

    @root
    |> Path.join("mobile/android/check_flows.sh")
    |> File.cp!(Path.join(android, "check.sh"))
  end

  defp check_flows(dir) do
    System.cmd("bash", [Path.join(dir, "mobile/android/check.sh")], stderr_to_stdout: true)
  end

  # A project whose modules each have an emulator test, with the two scripts
  # and a gradlew that leaves each module's `results`.
  defp project(dir, modules) do
    android = Path.join(dir, "mobile/android")
    File.mkdir_p!(android)

    for script <- ["emulator_tests.sh", "check_flows.sh"],
        do: @root |> Path.join("mobile/android/#{script}") |> File.cp!(Path.join(android, script))

    for {module, _} <- modules do
      tests = Path.join(android, "#{module}/src/androidTest/kotlin")
      File.mkdir_p!(tests)
      tests |> Path.join("SomeTest.kt") |> File.write!("")
    end

    gradlew(android, modules)
    android
  end

  defp gradlew(android, modules, status \\ 0) do
    results =
      for {module, [_ | _] = lines} <- modules do
        folder = "#{module}/build/outputs/androidTest-results/connected/debug"

        "mkdir -p #{folder}\ncat > #{folder}/TEST-test.xml <<'XML'\n#{Enum.join(lines, "\n")}\nXML\n"
      end

    android
    |> Path.join("gradlew")
    |> executable(~s(echo "$*" > asked\n#{results}exit #{status}\n))
  end

  defp emulator_tests(android, args) do
    script = Path.join(android, "emulator_tests.sh")
    # Never this Mac's own SDK, whose emulators may be running.
    env = [{"ANDROID_HOME", Path.join(android, "sdk")}]
    System.cmd("bash", [script | args], stderr_to_stdout: true, env: env)
  end

  # A made-up adb that lists `devices`, says what it was asked for a log and
  # gives `starts` as the times Android's system server started.
  defp devices(android, devices, starts) do
    adb = Path.join(android, "sdk/platform-tools/adb")
    listed = Enum.map_join(devices, "\n", fn {serial, state} -> "#{serial}\t#{state}" end)

    adb |> Path.dirname() |> File.mkdir_p!()

    executable(adb, """
    case "$*" in
      devices) printf 'List of devices attached\\n%s\\n\\n' '#{listed}' ;;
      *logcat*) echo "$*" ;;
      *start_count) printf '%s\\r\\n' '#{starts}' ;;
    esac
    """)
  end

  defp logs(android) do
    android |> kept_log("*") |> Path.wildcard() |> Enum.map(&Path.basename/1)
  end

  defp kept_log(android, serial) do
    Path.join(android, "app/build/outputs/androidTest-results/logcat-#{serial}.txt")
  end

  # Runs the rerun step for run 77 with a fake gh, where `newest` is the
  # branch's newest run and `jobs` the unfinished ones.
  defp rerun(dir, newest, jobs) do
    dir |> Path.join("jobs") |> File.write!(jobs)

    executable(Path.join(dir, "bin/gh"), """
    echo "$*" >> "#{dir}/calls"
    case "$1 $2" in
      "run list") echo #{newest} ;;
      "api "*) cat "#{dir}/jobs" ;;
    esac
    """)

    env = [
      {"RUN_ID", "77"},
      {"BRANCH", "main"},
      {"GH_REPO", "owner/repo"},
      {"RUNNER_TEMP", dir}
    ]

    {output, 0} =
      "android-rerun.yml"
      |> script("Rerun when only never-started jobs failed")
      |> run(dir, env)

    output
  end

  defp gh_calls(dir), do: dir |> Path.join("calls") |> File.read!()
end
