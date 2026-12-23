defmodule Kanban.Mobile.AndroidAuditGateTest do
  @moduledoc """
  The accessibility audit as a local gate (docs/android-accessibility.md): in
  the Android hook set, a branch that changes a screen passes only once
  `mobile/android/audit.sh` has passed on both emulators for those very
  screens. The rest runs the script in a throwaway repository, with stubs for
  `./gradlew` and `adb`.
  """
  use ExUnit.Case, async: true

  import Kanban.HookRepo

  @root Path.expand("../../..", __DIR__)
  @script "mobile/android/audit.sh"
  @screen "mobile/android/app/src/main/Screen.kt"
  @record ".stride/.android-audit.record"
  @android_hooks @root
                 |> Path.join(".stride.md")
                 |> File.read!()
                 |> String.contains?("test/android_checks.sh")

  # Names each run's emulator and arguments, writes the results Gradle would,
  # and edits a screen under the audit when asked to.
  @gradlew ~S"""
  echo "gradlew[$ANDROID_SERIAL] $*"
  results=app/build/outputs/androidTest-results/connected/debug
  mkdir -p "$results"
  echo "<testsuite name=\"a\" tests=\"${STUB_TESTS:-24}\" failures=\"0\" skipped=\"${STUB_SKIPPED:-0}\">" >"$results/TEST-a.xml"
  if [ -n "${STUB_EDITS:-}" ]; then echo edited >>app/src/main/Screen.kt; fi
  exit "${STUB_EXIT:-0}"
  """

  @adb ~S"""
  if [ "$1" = devices ]; then
    echo "List of devices attached"
    printf 'emulator-5554\tdevice\n'
    [ -n "${STUB_ONE_EMULATOR:-}" ] || printf 'emulator-5556\tdevice\n'
  elif [ "$2" = emulator-5554 ]; then
    printf 'Pixel_7_API_37\r\nOK\r\n'
  else
    printf 'Pixel_Tablet_API_37\r\nOK\r\n'
  fi
  """

  if !@android_hooks do
    @tag skip: "the Android hook set is not on (./android_dev.sh)"
  end

  test "every screen this branch changes passed the audit on both emulators" do
    {output, status} = run_bash(@root, [@script, "--check"], [])

    assert status == 0, output
  end

  describe "audit.sh --check" do
    setup [:throwaway_repo, :android_project]

    test "passes a branch that changes no screen, audited or not", %{repo: repo} do
      assert {"== the branch changes no Android screen\n", 0} = check(repo)
    end

    test "passes a change to a JVM test, which draws nothing", %{repo: repo} do
      write!(repo, "mobile/android/app/src/test/ScreenTest.kt")

      assert {"== the branch changes no Android screen\n", 0} = check(repo)
    end

    for path <- [
          "app/src/main/Screen.kt",
          "app/src/main/New.kt",
          "app/src/debug/Stub.kt",
          "app/src/androidTest/AuditTest.kt",
          "feature/now/src/main/NowScreen.kt",
          "core/designsystem/src/main/Pill.kt",
          "core/designsystem/src/testFixtures/TextCuts.kt",
          "core/data/src/main/TaskDetail.kt",
          "core/network/src/debug/FixtureStrideApi.kt",
          "../shared/fixtures/me_inbox.json",
          "app/build.gradle.kts",
          "feature/now/build.gradle.kts",
          "core/designsystem/build.gradle.kts",
          "build-logic/convention/src/main/StrideAndroid.kt",
          "gradle/libs.versions.toml"
        ] do
      test "refuses a change to #{path} that no audit saw", %{repo: repo} do
        write!(repo, Path.join("mobile/android", unquote(path)))

        assert {output, 1} = check(repo)
        assert output =~ "on Pixel_7_API_37: run mobile/android/audit.sh"
      end
    end

    test "refuses screens audited on the phone alone", %{repo: repo} do
      write!(repo, @screen)
      assert {_output, 1} = audit(repo, [], [{"STUB_ONE_EMULATOR", "1"}])

      assert {output, 1} = check(repo)
      assert output =~ "on Pixel_Tablet_API_37: run mobile/android/audit.sh"
    end

    test "passes once both emulators audited these screens, committed or not", %{repo: repo} do
      write!(repo, @screen)
      assert {_output, 0} = audit(repo, [])
      assert {"== the accessibility audit passed on both emulators\n", 0} = check(repo)

      git!(repo, ["add", "-A"])
      git!(repo, ["commit", "--quiet", "-m", "a screen"])
      assert {"== the accessibility audit passed on both emulators\n", 0} = check(repo)
    end

    test "refuses a change made after the audit", %{repo: repo} do
      write!(repo, @screen)
      assert {_output, 0} = audit(repo, [])
      write!(repo, "mobile/android/feature/now/src/main/NowScreen.kt")

      assert {output, 1} = check(repo)
      assert output =~ "the screens changed since the last accessibility audit"
    end
  end

  describe "audit.sh" do
    setup [:throwaway_repo, :android_project]

    test "audits each emulator, found by its name, and records it", %{repo: repo} do
      assert {output, 0} = audit(repo, [])

      assert output =~ ~r/gradlew\[emulator-5554\] :app:connectedDebugAndroidTest .*AuditTest/
      assert output =~ ~r/gradlew\[emulator-5556\] :app:connectedDebugAndroidTest .*AuditTest/
      assert output =~ "== the accessibility audit passed 24 tests on Pixel_Tablet_API_37"

      assert [_phone, _tablet] =
               Regex.scan(~r/^\h*[0-9a-f]{64} Pixel_\w+ 24 /m, record(repo))
    end

    test "asks for the coverage check with the audit", %{repo: repo} do
      assert {output, 0} = audit(repo, [])

      assert output =~
               "class=com.stridelikeaboss.app.AccessibilityAuditTest,com.stridelikeaboss.app.AccessibilityCoverageTest"
    end

    test "stops, naming the emulator that is not running", %{repo: repo} do
      assert {output, 1} = audit(repo, [], [{"STUB_ONE_EMULATOR", "1"}])
      assert output =~ "== start the Pixel_Tablet_API_37 emulator first"
    end

    test "records nothing when the audit fails", %{repo: repo} do
      assert {output, 1} = audit(repo, [], [{"STUB_EXIT", "1"}])

      assert output =~ "== the accessibility audit failed on Pixel_7_API_37"
      assert record(repo) == ""
    end

    test "records nothing when no test ran", %{repo: repo} do
      assert {output, 1} = audit(repo, [], [{"STUB_TESTS", "0"}])

      assert output =~ "ran 0 tests on Pixel_7_API_37"
      assert record(repo) == ""
    end

    test "records nothing when a test was skipped", %{repo: repo} do
      assert {output, 1} = audit(repo, [], [{"STUB_SKIPPED", "1"}])

      assert output =~ "skipped 1, so it checked too little"
      assert record(repo) == ""
    end

    test "records nothing when a screen changed while the audit ran", %{repo: repo} do
      assert {output, 1} = audit(repo, [], [{"STUB_EDITS", "1"}])

      assert output =~ "a screen changed while the audit ran on Pixel_7_API_37"
      assert record(repo) == ""
    end

    test "leaves the other emulator tests out unless asked for them", %{repo: repo} do
      write!(repo, "mobile/android/core/auth/src/androidTest/kotlin/KeyTest.kt")
      assert {output, 0} = audit(repo, [])

      refute output =~ ":core:auth:connectedDebugAndroidTest"
    end

    test "--all runs every module's other emulator tests after the audit", %{repo: repo} do
      write!(repo, "mobile/android/app/src/androidTest/kotlin/LaunchTest.kt")
      write!(repo, "mobile/android/core/auth/src/androidTest/kotlin/KeyTest.kt")
      assert {output, 0} = audit(repo, ["--all"])

      assert output =~
               "gradlew[emulator-5556] :app:connectedDebugAndroidTest :core:auth:connectedDebugAndroidTest " <>
                 "-Pandroid.testInstrumentationRunnerArguments.notAnnotation=com.stridelikeaboss.app.LocalGate"
    end

    # The flows run under their own classes there, so the suite would run them twice (W2864).
    test "--all leaves FlowSuite out of the other emulator tests", %{repo: repo} do
      write!(repo, "mobile/android/app/src/androidTest/kotlin/LaunchTest.kt")
      assert {output, 0} = audit(repo, ["--all"])

      assert output =~
               "-Pandroid.testInstrumentationRunnerArguments.notClass=com.stridelikeaboss.app.FlowSuite"
    end
  end

  # A project with one screen on main, on a task's branch.
  defp android_project(%{repo: repo}) do
    write!(repo, @screen)
    repo |> Path.join(@screen) |> File.write!("the screen on main\n")
    copy!(repo, @script)
    executable!(repo, "mobile/android/gradlew", @gradlew)
    executable!(repo, "sdk/platform-tools/adb", @adb)
    git!(repo, ["add", "-A"])
    git!(repo, ["commit", "--quiet", "-m", "the project"])
    git!(repo, ["checkout", "--quiet", "-b", "W1"])
    :ok
  end

  defp check(repo), do: audit(repo, ["--check"])

  defp audit(repo, args, env \\ []) do
    run_bash(repo, [@script | args], [{"ANDROID_HOME", Path.join(repo, "sdk")} | env])
  end

  defp record(repo) do
    case repo |> Path.join(@record) |> File.read() do
      {:ok, record} -> record
      {:error, :enoent} -> ""
    end
  end
end
