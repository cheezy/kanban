defmodule Kanban.AppWorkflowsTest do
  @moduledoc """
  Guards the app workflows from section 15.1 of
  `docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md`: `ios.yml`,
  `ios-rerun.yml`, `android.yml` and `android-rerun.yml`, the scripts `ios.yml`
  runs (`mobile/ios/scripts/prepare_simulator.sh` and `ui_test_shard.sh`), and
  the list of flows `android.yml`'s gate runs.

  Split out of `Kanban.RepositoryLayoutTest` in W3015, when the two together
  passed 600 lines. `docs/ios-ci.md` and `docs/android-ci.md` describe what
  these tests pin; `Kanban.Mobile.AndroidWorkflowTest` runs `android.yml`'s
  shell steps.
  """
  use ExUnit.Case, async: true

  @root Path.expand("../..", __DIR__)

  @main_runtime "com.apple.CoreSimulator.SimRuntime.iOS-27-2"
  @duo_runtime "com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4"

  # The Drawing suites, which ios.yml runs on both devices in a step of their
  # own, in the order that step names them.
  @drawing_suites ["SnapshotTests", "SharedViewSnapshotTests", "ScreenSnapshotTests"]

  # One test for each section 19.3 flow, which mobile/android/check_flows.sh
  # looks for after the gate, in its order.
  @android_gate_flows [
    "SignInTest#allowSignsInAndShowsTheApp",
    "ApproveFlowTest#aMatchApprovesTheReviewAndNextOpensTheNextOne",
    "ApproveFlowTest#aFingerThatDoesNotMatchLeavesTheReviewOpen",
    "RequestChangesFlowTest#requestsChangesFromAReview",
    "LargeChangeFlowTest#aLargeChangeIsGuardedOnAPhoneAndApprovedOnATablet",
    "PromoteFlowTest#movesTwoTasksToReady"
  ]
  @android_tests "mobile/android/app/src/androidTest/kotlin/com/stridelikeaboss/app"

  defp read!(path), do: @root |> Path.join(path) |> File.read!()

  defp flow_sources, do: @root |> Path.join("#{@android_tests}/flow/*.kt") |> Path.wildcard()

  # The source of the gate's test class `class`.
  defp android_test!(class) do
    [path] = @root |> Path.join("#{@android_tests}/{flow,signin}/#{class}.kt") |> Path.wildcard()
    File.read!(path)
  end

  # A workflow from its triggers on, without the comment above them.
  defp triggers_and_jobs(workflow) do
    [_, rest] = String.split(workflow, "\non:\n", parts: 2)
    rest
  end

  # The app workflows from section 15.1 of the design (W2775). Each one runs on
  # its own app, the shared files and the API contract, skips its jobs until
  # its project file exists, needs no secrets and pins every action it uses.
  describe "app workflows" do
    test "elixir.yml does not wait on the app workflows" do
      workflow = read!(".github/workflows/elixir.yml")

      for name <- ["ios.yml", "android.yml", "workflow_run", "iOS CI", "Android CI"] do
        refute workflow =~ name, "elixir.yml refers to #{name}"
      end
    end

    # The API client, sign-in storage and cache are tested in the StrideKit
    # package, so leaving its target out would let them break unseen.
    # The whole selection is pinned, comments left out: a further
    # `-skip-testing` would take a unit suite out of CI with every job green
    # (W2821's exploratory session added one and every guard passed).
    test "ios.yml runs the tests of the app and of the StrideKit package" do
      step = step!(read!(".github/workflows/ios.yml"), "Swift Testing")

      assert test_selection(step, "only") == ["StrideTests", "StrideKitTests"]
      assert test_selection(step, "skip") == Enum.map(@drawing_suites, &"StrideTests/#{&1}")
    end

    # The drawing suites run on both devices, in the Snapshot tests step. One
    # the Swift Testing step does not skip runs twice on the iPhone, and one
    # the Snapshot tests step does not name never runs on the iPad (W2820).
    # A suite named only in a comment runs nowhere, so the comments are left
    # out before the names are read, and each name must be a suite on disk:
    # xcodebuild runs nothing for a name no suite has, without a failure
    # (W2821).
    test "ios.yml runs every drawing suite in its Snapshot tests step alone" do
      workflow = read!(".github/workflows/ios.yml")
      drawing = step!(workflow, "Snapshot tests")

      assert test_selection(drawing, "only") == Enum.map(@drawing_suites, &"StrideTests/#{&1}")
      assert test_selection(drawing, "skip") == []

      assert workflow |> step!("Swift Testing") |> test_selection("skip") ==
               Enum.map(@drawing_suites, &"StrideTests/#{&1}")

      sources =
        @root
        |> Path.join("mobile/ios/StrideTests/**/*.swift")
        |> Path.wildcard()
        |> Enum.map(&File.read!/1)

      # A drawing suite is named ...SnapshotTests: one renamed, or a new one
      # the steps do not name, would run on the iPhone only or nowhere.
      on_disk =
        sources
        |> Enum.flat_map(&Regex.scan(~r/^struct (\w*SnapshotTests) \{$/m, &1))
        |> Enum.map(&List.last/1)

      assert Enum.sort(on_disk) == Enum.sort(@drawing_suites)
    end

    # In the full suite the XCUITests run in UI_TEST_SHARDS jobs per device,
    # each running the suites mobile/ios/scripts/ui_test_shard.sh deals it,
    # since together they ran past the job's hour on one runner. A suite in no
    # shard, or a shard missing from the matrix, would go untested with every
    # job green.
    test "ios.yml's UI test shards run every UI test suite exactly once" do
      workflow = read!(".github/workflows/ios.yml")
      [count] = Regex.run(~r/^  UI_TEST_SHARDS: "(\d+)"$/m, workflow, capture: :all_but_first)
      shards = String.to_integer(count)

      assert workflow =~ ~s{echo "shards=[$(seq -s , 1 "$UI_TEST_SHARDS")]" >> "$GITHUB_OUTPUT"}
      assert workflow =~ "        shard: ${{ fromJSON(needs.project.outputs.shards) }}\n"

      assert workflow =~
               ~s{only="$(bash mobile/ios/scripts/ui_test_shard.sh "$SHARD" "$UI_TEST_SHARDS")"}

      assert workflow =~
               "if [ \"$SUITE\" = \"full\" ]; then expected=$((2 * UI_TEST_SHARDS + 1)); else expected=2; fi"

      dealt = Enum.flat_map(1..shards, &ui_test_shard(&1, shards))

      suites =
        @root
        |> Path.join("mobile/ios/StrideUITests/*UITests.swift")
        |> Path.wildcard()
        |> Enum.map(&Path.basename(&1, ".swift"))

      assert Enum.sort(dealt) == Enum.sort(suites)
      assert Enum.all?(1..shards, &(ui_test_shard(&1, shards) != []))

      # The shards are dealt by file name, so a test class under another name,
      # or a second class in a file, would be in no shard (W2821).
      classes =
        @root
        |> Path.join("mobile/ios/StrideUITests/*.swift")
        |> Path.wildcard()
        |> Enum.flat_map(&Regex.scan(~r/\bclass (\w+)\s*:\s*XCTestCase\b/, File.read!(&1)))
        |> Enum.map(&List.last/1)

      assert Enum.sort(classes) == Enum.sort(suites)
    end

    # The pull request gate runs only what answers the same on every Xcode:
    # the audits judged differently on Xcode 26.6 than on Xcode 27.2, so the
    # full UI suite with its audits runs by hand instead, and on a Mac with
    # mix ios.test --audits (docs/ios-ci.md). Shard 0 is SmokeUITests, in the
    # gate and in the full suite's iOS 26 job, and the gate adds one test for
    # each section 19.2 flow (W2821), which repository_layout_test.exs pins.
    # None of shard 0 runs with an audit.
    test "no workflow runs on a schedule" do
      workflows = Path.wildcard(".github/workflows/*.{yml,yaml}")
      assert length(workflows) >= 6

      for workflow <- workflows do
        refute read!(workflow) =~ ~r/^\s*["']?schedule["']?\s*:|\bcron\s*:/m,
               "#{workflow} has a schedule; only a push, a pull request or a person starts a run"
      end
    end

    test "ios.yml gates a change on the smoke UI suite and runs every suite on request" do
      workflow = read!(".github/workflows/ios.yml")

      assert workflow =~
               ~r/^      suite:\n(?:        .*\n)*        options: \[ "gate", "full" \]\n        default: "gate"$/m

      [_, pick] = String.split(workflow, "      - name: Pick the suite\n", parts: 2)
      assert pick =~ ~s(if [ "$SUITE" = "full" ]; then)
      assert pick =~ ~s(echo "shards=[0]" >> "$GITHUB_OUTPUT")

      [_, ui] = String.split(workflow, "      - name: XCUITest", parts: 2)

      assert ui =~
               ~s(if [ "$SHARD" = "0" ]; then\n            only="-only-testing:StrideUITests/SmokeUITests")

      # The full suite hands the UI test runner STRIDE_AUDITS=1, so every
      # audit runs there while a Mac's per-task run leaves them off.
      [shard_zero, full] = String.split(ui, "          else\n", parts: 2)
      refute shard_zero =~ "TEST_RUNNER_STRIDE_AUDITS"
      [full, _] = String.split(full, "          fi\n", parts: 2)
      assert full =~ ~r/^            export TEST_RUNNER_STRIDE_AUDITS=1$/m

      assert workflow =~
               "      - name: Swift Testing\n        if: matrix.device == 'iPhone 17' && matrix.shard <= 1\n"

      assert workflow =~ "      - name: Snapshot tests\n        if: matrix.shard <= 1\n"
    end

    # CI runs this repository's Xcode 27.2 and iOS 27.2 on GitHub's xcode-27
    # image, so its audits judge as a Mac does (W3015). One full-suite
    # job keeps iOS 26.5 on macos-26's Xcode 26.6, and only the env block
    # names the versions.
    test "ios.yml runs on xcode-27 with Xcode 27.2 and keeps one iOS 26.5 job in the full suite" do
      workflow = read!(".github/workflows/ios.yml")
      job = job_body(workflow, "test")

      for {name, value} <- [
            {"XCODE_VERSION", "27.2"},
            {"SIMULATOR_OS", "27.2"},
            {"IOS26_XCODE_VERSION", "26.6"},
            {"IOS26_SIMULATOR_OS", "26.5"}
          ] do
        assert workflow =~ ~r/^  #{name}: "#{Regex.escape(value)}"$/m, "ios.yml pins no #{name}"
      end

      refute workflow =~ ~r/Xcode_2\d\.\d|iOS-2\d-\d/, "ios.yml names a version outside env"

      assert job =~ "    runs-on: ${{ matrix.ios26 && 'macos-26' || 'xcode-27' }}\n"
      assert job =~ "        include: ${{ fromJSON(needs.project.outputs.ios26) }}\n"

      [_, pick] = String.split(workflow, "      - name: Pick the suite\n", parts: 2)
      [full, gate] = String.split(pick, "          else\n", parts: 2)

      assert full =~
               ~s(echo 'ios26=[{"device": "iPhone 17", "shard": 0, "ios26": true}]' >> "$GITHUB_OUTPUT")

      assert gate =~ ~s(echo "ios26=[]" >> "$GITHUB_OUTPUT")

      [_, toolchain] = String.split(job, "      - name: Use the iOS 26 toolchain\n", parts: 2)
      [toolchain, rest] = String.split(toolchain, "\n      - name: ", parts: 2)
      assert toolchain =~ "        if: matrix.ios26\n"
      assert toolchain =~ ~s(echo "XCODE_VERSION=$IOS26_XCODE_VERSION" >> "$GITHUB_ENV")
      assert toolchain =~ ~s(echo "SIMULATOR_OS=$IOS26_SIMULATOR_OS" >> "$GITHUB_ENV")
      assert rest =~ ~r/\ASelect Xcode/
    end

    # Xcode 27.2 installs a second 27.2 runtime for the iPhone Duo alone, whose
    # build sorts last, so the script picks only a runtime that runs the device.
    @tag :tmp_dir
    test "prepare_simulator.sh picks a runtime that runs the device", %{tmp_dir: dir} do
      fake_simulators(dir, %{
        @main_runtime => [simulator("iPhone 17", "MAIN-UDID")],
        @duo_runtime => [simulator("iPhone 17", "DUO-UDID")]
      })

      assert {"MAIN-UDID", 0} = prepare_simulator(dir, "iPhone 17")
    end

    # A fresh runner may have no iPad on 27.2: the script creates one, on the
    # runtime that runs it, which is where the Duo's runtime first broke it.
    @tag :tmp_dir
    test "prepare_simulator.sh creates a missing device on the runtime that runs it",
         %{tmp_dir: dir} do
      fake_simulators(dir, %{@main_runtime => [], @duo_runtime => []})

      assert {"NEW-UDID", 0} = prepare_simulator(dir, "iPad (A16)")

      assert dir |> Path.join("created") |> File.read!() ==
               "simctl create iPad (A16) com.apple.CoreSimulator.SimDeviceType.iPad-A16 " <>
                 @main_runtime <> "\n"
    end

    # The gate's UI check must not audit: an audit is what CI's Xcode judged
    # differently. Every other suite audits in the full suite, and here with --audits.
    test "SmokeUITests signs in and opens each tab without an audit" do
      smoke = read!("mobile/ios/StrideUITests/SmokeUITests.swift")
      assert smoke =~ "launchSignedIn()"

      for tab <- ["Now", "Review", "Boards", "Agents"] do
        assert smoke =~ ~s{("#{tab}", "}
      end

      refute smoke =~ ~r/\.(auditAccessibility|performAccessibilityAudit|auditScrolling)\(/
    end

    # A runner can come up with no simulator devices (CI run 46446890556), so
    # each job finds or creates its simulator and names it by UDID, never by
    # a name and OS that only resolve when the image already has the device.
    test "ios.yml prepares its simulator and tests on it by UDID" do
      workflow = read!(".github/workflows/ios.yml")

      assert workflow =~
               ~r/prepare_simulator\.sh "\$\{\{ matrix\.device \}\}" "\$SIMULATOR_OS"/

      assert workflow =~ ~s(echo "SIM_UDID=$udid" >> "$GITHUB_ENV")

      [before_build, _] = String.split(workflow, "\n      - name: Build\n", parts: 2)
      assert before_build =~ "- name: Prepare the simulator"

      destinations = Regex.scan(~r/-destination (.+?) \\$/m, workflow, capture: :all_but_first)
      assert length(destinations) == 4
      assert Enum.uniq(destinations) == [[~s("id=$SIM_UDID")]]
    end

    # In run 46522128038 an iPad job spent up to 27 minutes preparing and
    # building, and a shard's UI tests ran 44 minutes without finishing, so a
    # 60-minute limit cancelled two shards that had no failing test.
    test "ios.yml gives each test job 120 minutes" do
      job = ".github/workflows/ios.yml" |> read!() |> job_body("test")
      assert Regex.run(~r/^    timeout-minutes: (\d+)$/m, job, capture: :all_but_first) == ["120"]
    end

    # Two audit failures in run 46522128038 passed on this Mac's iOS 26.5 iPad,
    # and CI kept nothing to show which text its audit judged.
    test "ios.yml keeps every test step's result bundle when a job fails" do
      workflow = read!(".github/workflows/ios.yml")

      runs =
        Regex.scan(~r/xcodebuild test-without-building \\\n((?:            .*\n?)+)/, workflow)

      assert length(runs) == 3

      for [_, args] <- runs do
        assert args =~ ~r{-resultBundlePath "\$RUNNER_TEMP/results/[a-z-]+\.xcresult"}
      end

      [_, keep] = String.split(workflow, "- name: Keep the test results\n", parts: 2)
      assert keep =~ "if: failure() || cancelled()"
      assert keep =~ "path: ${{ runner.temp }}/results"
    end

    # A failed download of XcodeGen ended a job of run 46535374721 before it
    # built anything; a retried download is checked against its hash.
    test "ios.yml retries the XcodeGen download and checks its hash" do
      [_, step] =
        ".github/workflows/ios.yml"
        |> read!()
        |> String.split("- name: Install XcodeGen\n", parts: 2)

      [curl | _] = String.split(step, "shasum", parts: 2)
      assert curl =~ "curl -fsSL --retry 5 --retry-all-errors"
      assert step =~ ~s(echo "${XCODEGEN_SHA256}  $RUNNER_TEMP/xcodegen.zip" | shasum -a 256 -c -)
    end

    test "prepare_simulator.sh refuses a missing name or a version that is not one" do
      script = Path.join(@root, "mobile/ios/scripts/prepare_simulator.sh")

      for args <- [[], ["iPad (A16)"], ["", "26.5"], ["iPad (A16)", "26"], ["iPad (A16)", "x"]] do
        {_output, status} = System.cmd("bash", [script | args], stderr_to_stdout: true)
        assert status == 64, "prepare_simulator.sh accepted #{inspect(args)}"
      end
    end

    # GitHub sometimes gives a macOS job no runner at all (run 46446890556).
    # ios-rerun.yml reruns such a run once, and never a job that started, so
    # a failing test is never retried into a pass.
    test "ios-rerun.yml reruns only never-started jobs of the newest first attempt" do
      rerun = read!(".github/workflows/ios-rerun.yml")
      [_, ios_name] = Regex.run(~r/\Aname: (.+)$/m, read!(".github/workflows/ios.yml"))

      assert rerun =~ ~s(workflows: [ "#{ios_name}" ])
      assert rerun =~ "\npermissions:\n  actions: write\n  contents: read\n\njobs:"
      assert rerun =~ "github.event.workflow_run.run_attempt == 1"
      assert rerun =~ ~s(if [ "$newest" != "$RUN_ID" ]; then)
      assert rerun =~ ~s(awk -F '\\t' '$3 != 0 || $4 != 0')
      assert rerun =~ ~s(gh run rerun "$RUN_ID" --failed)
      refute rerun =~ ~r/uses:|secrets\.|pull_request_target/
    end

    # android-rerun.yml is the same workflow for the Android run, so a fix to
    # one that misses the other fails here.
    test "android-rerun.yml is ios-rerun.yml for Android CI" do
      android = read!(".github/workflows/android-rerun.yml")
      [_, android_name] = Regex.run(~r/\Aname: (.+)$/m, read!(".github/workflows/android.yml"))
      assert android =~ ~s(workflows: [ "#{android_name}" ])

      expected =
        ".github/workflows/ios-rerun.yml"
        |> read!()
        |> String.replace("iOS CI", "Android CI")
        |> String.replace("--workflow ios.yml", "--workflow android.yml")

      assert triggers_and_jobs(android) == triggers_and_jobs(expected)
    end

    # The gate runs FlowSuite, and check_flows.sh fails a run that left one of
    # its flows out, so the three lists have to name the same tests (W2864).
    test "the Android gate flows are pinned" do
      [_, listed] = Regex.run(~r/^flows="(.*?)"$/ms, read!("mobile/android/check_flows.sh"))
      assert String.split(listed) == @android_gate_flows

      suite = Regex.scan(~r/^    (\w+)::class,?$/m, read!("#{@android_tests}/FlowSuite.kt"))
      flows = Enum.map(@android_gate_flows, &String.split(&1, "#"))

      assert Enum.map(suite, &List.last/1) == flows |> Enum.map(&hd/1) |> Enum.uniq()

      missing =
        for [class, method] <- flows,
            not (class
                 |> android_test!()
                 |> String.contains?("    @Test\n    fun #{method}() {")),
            do: "#{class}##{method}"

      assert missing == []
    end

    # A flow that assumes, or is left out on a device, passes without running.
    test "no Android gate flow can leave itself out" do
      leaving =
        for path <- [Path.join(@root, "#{@android_tests}/signin/SignInTest.kt") | flow_sources()],
            line <- path |> File.read!() |> String.split("\n"),
            line =~ ~r{\bassume\w*\(|@(Ignore|SdkSuppress|RequiresDevice|LocalGate)\b|/\*(?!\*)},
            do: {Path.basename(path), line}

      assert leaving == []
    end

    test "ui_test_shard.sh refuses a shard outside 1 to the count" do
      for shard <- ["0", "4", "x"] do
        {_output, status} =
          System.cmd(
            "bash",
            [Path.join(@root, "mobile/ios/scripts/ui_test_shard.sh"), shard, "3"],
            stderr_to_stdout: true
          )

        assert status == 64
      end
    end

    for {file, app, project} <- [
          {"ios.yml", "mobile/ios", "mobile/ios/project.yml"},
          {"android.yml", "mobile/android", "mobile/android/settings.gradle.kts"}
        ] do
      @workflow_path ".github/workflows/#{file}"
      @app_dir app
      @project_file project

      test "#{file} runs on #{app}, mobile/shared and the API contract" do
        workflow = read!(@workflow_path)

        for event <- ["push", "pull_request"] do
          paths = trigger_paths(workflow, event)

          for path <- ["#{@app_dir}/**", "mobile/shared/**", "priv/openapi/**", @workflow_path] do
            assert path in paths, "#{@workflow_path} #{event} trigger does not run on #{path}"
          end
        end
      end

      # GitHub applies path patterns in order, so a negation only narrows the
      # patterns before it.
      test "#{file} ignores a change to Markdown alone under mobile/" do
        workflow = read!(@workflow_path)

        for event <- ["push", "pull_request"] do
          assert workflow |> trigger_paths(event) |> List.last() == "!mobile/**/*.md",
                 "#{@workflow_path} #{event} paths do not end with !mobile/**/*.md"
        end
      end

      test "#{file} runs pull requests from forks without secrets" do
        workflow = read!(@workflow_path)

        assert workflow =~ "\n  pull_request:\n"
        assert workflow =~ "\npermissions:\n  contents: read\n"
        refute workflow =~ "pull_request_target"
        refute workflow =~ ~r/secrets\./, "#{@workflow_path} reads a secret"
      end

      test "#{file} skips every build job until #{project} exists" do
        workflow = read!(@workflow_path)
        guarded = "    needs: project\n    if: needs.project.outputs.present == 'true'\n"

        assert workflow =~ "present=\"${{ hashFiles('#{@project_file}') != '' }}\""

        jobs = job_names(workflow)
        assert "project" in jobs and length(jobs) > 1

        for job <- jobs, job != "project" do
          assert job_body(workflow, job) =~ guarded,
                 "#{@workflow_path} job #{job} is not skipped when #{@project_file} is missing"
        end
      end

      test "#{file} pins every action to a commit" do
        uses =
          Regex.scan(~r/^\s+(?:- )?uses: (\S+)(.*)$/m, read!(@workflow_path),
            capture: :all_but_first
          )

        assert uses != []

        for [action, comment] <- uses do
          assert action =~ ~r/@[0-9a-f]{40}$/,
                 "#{@workflow_path} does not pin #{action} to a commit"

          assert comment =~ ~r/^ # v\d/,
                 "#{@workflow_path} gives no version comment for #{action}"
        end
      end
    end
  end

  # The quoted list items under one trigger event, which are its `paths`.
  defp trigger_paths(workflow, event) do
    [triggers | _] = String.split(workflow, "\njobs:")
    [_, block] = Regex.run(~r/\n  #{event}:\n((?:    .*\n)*)/, triggers)
    ~r/^      - "([^"]+)"$/m |> Regex.scan(block, capture: :all_but_first) |> List.flatten()
  end

  # One step of ios.yml's test job, from its name to the next step.
  defp step!(workflow, name) do
    [step] = Regex.run(~r/- name: #{name}\n.*?(?=\n      - name: |\z)/s, workflow)
    step
  end

  # What a step's `-only-testing:` or `-skip-testing:` arguments name, in
  # order, with shell comments left out: a name in a comment selects nothing.
  defp test_selection(step, kind) do
    step
    |> String.split("\n")
    |> Enum.reject(&(&1 |> String.trim_leading() |> String.starts_with?("#")))
    |> Enum.join("\n")
    |> then(&Regex.scan(~r/-#{kind}-testing:(\S+)/, &1, capture: :all_but_first))
    |> List.flatten()
  end

  defp job_names(workflow) do
    [_, jobs] = String.split(workflow, "\njobs:\n", parts: 2)
    ~r/^  ([a-z_-]+):$/m |> Regex.scan(jobs, capture: :all_but_first) |> List.flatten()
  end

  defp job_body(workflow, job) do
    [_, after_job] = String.split(workflow, "\n  #{job}:\n", parts: 2)
    after_job |> String.split(~r/\n  [a-z_-]+:\n/, parts: 2) |> hd()
  end

  # The UI test suites ui_test_shard.sh deals to one shard, by name.
  defp ui_test_shard(shard, shards) do
    script = Path.join(@root, "mobile/ios/scripts/ui_test_shard.sh")
    {output, 0} = System.cmd("bash", [script, "#{shard}", "#{shards}"])

    ~r/^-only-testing:StrideUITests\/(\w+)$/m
    |> Regex.scan(output, capture: :all_but_first)
    |> List.flatten()
  end

  # A fake xcrun on PATH, serving this Mac's two 27.2 runtimes, the given
  # devices and one device type, recording a simctl create and answering it.
  defp fake_simulators(dir, devices) do
    runtime = fn id, build, types ->
      %{
        "identifier" => id,
        "platform" => "iOS",
        "isAvailable" => true,
        "version" => "27.2",
        "buildversion" => build,
        "supportedDeviceTypes" => Enum.map(types, &%{"name" => &1})
      }
    end

    runtimes = [
      runtime.(@main_runtime, "24B8117", ["iPhone 17", "iPad (A16)"]),
      runtime.(@duo_runtime, "24B91016s", ["iPhone Duo"])
    ]

    types = [
      %{"name" => "iPad (A16)", "identifier" => "com.apple.CoreSimulator.SimDeviceType.iPad-A16"}
    ]

    write_json(dir, "runtimes.json", %{"runtimes" => runtimes})
    write_json(dir, "devices.json", %{"devices" => devices})
    write_json(dir, "devicetypes.json", %{"devicetypes" => types})

    xcrun = Path.join(dir, "xcrun")

    File.write!(xcrun, """
    #!/bin/bash
    case "$*" in
      "simctl list runtimes --json") cat "#{dir}/runtimes.json" ;;
      "simctl list devices --json") cat "#{dir}/devices.json" ;;
      "simctl list devicetypes --json") cat "#{dir}/devicetypes.json" ;;
      "simctl create "*) echo "$*" > "#{dir}/created"; echo NEW-UDID ;;
      "simctl bootstatus "*) ;;
      *) exit 1 ;;
    esac
    """)

    File.chmod!(xcrun, 0o755)
  end

  defp simulator(name, udid), do: %{"name" => name, "isAvailable" => true, "udid" => udid}

  defp write_json(dir, file, data), do: dir |> Path.join(file) |> File.write!(JSON.encode!(data))

  # Runs prepare_simulator.sh with the fake xcrun first on PATH, and returns
  # the last line it printed (the UDID) and its exit status.
  defp prepare_simulator(dir, device) do
    {output, status} =
      System.cmd(
        "bash",
        [Path.join(@root, "mobile/ios/scripts/prepare_simulator.sh"), device, "27.2"],
        env: [{"PATH", dir <> ":" <> System.get_env("PATH")}],
        stderr_to_stdout: true
      )

    {output |> String.split("\n", trim: true) |> List.last(), status}
  end
end
