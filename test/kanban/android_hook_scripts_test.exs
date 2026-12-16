defmodule Kanban.AndroidHookScriptsTest do
  @moduledoc """
  Runs the script of the Android hook set (`.android_dev.md`) in a throwaway
  git repository, with stubs for `./gradlew` and `mix`, so what it runs, in
  which order, and when it stops is pinned.
  """
  use ExUnit.Case, async: true

  import Kanban.HookRepo

  @gradle_checks "gradlew[mobile/android] ktlintCheck testDebugUnitTest verifyRoborazziDebug " <>
                   "assembleDebugAndroidTest --console=plain"
  @what_went_wrong "* What went wrong: Execution failed for task ':app:kspDebugKotlin': " <>
                     "Number of loaded files in snapshots differs"

  describe "test/android_checks.sh" do
    setup :throwaway_repo
    setup :task_branch

    test "skips the Gradle step with a message when settings.gradle.kts is missing",
         %{repo: repo} do
      repo |> Path.join("mobile/android/settings.gradle.kts") |> File.rm!()

      assert {output, 0} = run_checks(repo)
      assert output =~ "mobile/android/settings.gradle.kts does not exist yet"
      refute output =~ "gradlew["
      assert output =~ "mix[test] test --warnings-as-errors"
    end

    test "runs ktlint, the unit and screenshot tests and builds every test APK through the wrapper when the project exists",
         %{repo: repo} do
      assert {output, 0} = run_checks(repo)
      assert output =~ @gradle_checks <> "\n"
      refute output =~ "PATH_GRADLE_RAN"
    end

    test "checks the Android lessons first, and stops before Gradle when a line breaks one",
         %{repo: repo} do
      assert {output, 0} = run_checks(repo)
      assert [_, _, _] = Regex.run(~r/(mix\[test\] android\.lessons\n).*(gradlew\[)/s, output)

      assert {output, 1} = run_checks(repo, [{"STUB_MIX_FAILS", "android.lessons"}])
      assert output =~ "a line breaks an Android lesson"
      refute output =~ "gradlew["
      refute output =~ "STUB_SUITE_RAN"
    end

    test "checks the Android lessons even before the Gradle project exists", %{repo: repo} do
      repo |> Path.join("mobile/android/settings.gradle.kts") |> File.rm!()

      assert {output, 0} = run_checks(repo)
      assert output =~ "mix[test] android.lessons\n"
    end

    test "stops before the Phoenix checks when a Gradle check fails", %{repo: repo} do
      assert {output, 1} = run_checks(repo, [{"STUB_GRADLE_EXIT", "1"}])
      assert output =~ "a Gradle check failed"
      assert output =~ "STUB_GRADLE_FAILURE_DETAIL"
      refute output =~ ":clean"
      refute output =~ "mix[test] test"
      refute output =~ "STUB_SUITE_RAN"
    end

    test "cleans the modules whose KSP snapshot went stale, runs the checks once more, and prints no transform path",
         %{repo: repo} do
      write!(repo, "lib/x.ex")

      assert {output, 0} = run_checks(repo, [{"STUB_GRADLE_KSP", "once"}])
      assert output =~ "gradlew[mobile/android] :app:clean :core:network:clean --console=plain\n"
      # The failed run prints only its "What went wrong" lines; the rerun prints all.
      assert [_, _, _, _] =
               Regex.run(
                 ~r/(#{Regex.escape(@what_went_wrong)}).*(:core:network:clean).*(#{Regex.escape(@gradle_checks)})/s,
                 output
               )

      refute output =~ "transforms/"
      assert output =~ "STUB_SUITE_RAN"
    end

    test "cleans a module whose unit-test KSP snapshot went stale", %{repo: repo} do
      write!(repo, "lib/x.ex")

      env = [{"STUB_GRADLE_KSP", "once"}, {"STUB_GRADLE_KSP_TASK", "kspDebugUnitTestKotlin"}]
      assert {output, 0} = run_checks(repo, env)

      # The daemon stops before the clean, so the rerun starts a fresh one.
      assert output =~
               ~r/gradlew\[mobile\/android\] --stop --console=plain\n.*\ngradlew\[mobile\/android\] :app:clean :core:network:clean --console=plain\n/

      assert output =~ "STUB_SUITE_RAN"
    end

    test "fails after one clean when the KSP snapshot error comes back", %{repo: repo} do
      assert {output, 1} = run_checks(repo, [{"STUB_GRADLE_KSP", "always"}])
      assert length(Regex.scan(~r/gradlew\[mobile\/android\] :app:clean/, output)) == 1
      network = "task ':core:network:kspDebugKotlin': Number of loaded files"
      assert length(Regex.scan(~r/#{Regex.escape(network)}/, output)) == 2
      assert output =~ "a Gradle check failed"
      refute output =~ "transforms/"
      refute output =~ "mix[test] test"
    end

    test "runs the Phoenix checks after the Gradle checks pass", %{repo: repo} do
      write!(repo, "lib/x.ex")

      assert {output, 0} = run_checks(repo)

      assert [_, _, _, _] =
               Regex.run(
                 ~r/(#{Regex.escape(@gradle_checks)}).*(STUB_SUITE_RAN).*(mix\[test\] sobelow --config)/s,
                 output
               )
    end

    test "fails on a failing Phoenix check after the Gradle checks pass", %{repo: repo} do
      write!(repo, "lib/x.ex")

      assert {output, 1} = run_checks(repo, [{"STUB_EXIT", "1"}])
      assert output =~ @gradle_checks
    end

    test "runs only the tests that read mobile/ when only the Android app and android.yml changed",
         %{repo: repo} do
      write!(repo, "mobile/android/app/src/main/kotlin/Board.kt")
      write!(repo, ".github/workflows/android.yml")
      write!(repo, ".stride.md")

      assert {output, 0} = run_checks(repo)
      assert output =~ "mix[test] test --warnings-as-errors test/kanban/mobile "
      refute output =~ "STUB_SUITE_RAN"
    end

    test "fails, and never uses a gradle on the PATH, when the wrapper is missing",
         %{repo: repo} do
      repo |> Path.join("mobile/android/gradlew") |> File.rm!()

      assert {output, 1} = run_checks(repo)
      assert output =~ "the committed Gradle wrapper, is missing"
      refute output =~ "PATH_GRADLE_RAN"
      refute output =~ "mix[test] test"
    end

    test "refuses to run a wrapper that does not check the Gradle it downloads", %{repo: repo} do
      repo
      |> Path.join("mobile/android/gradle/wrapper/gradle-wrapper.properties")
      |> File.write!("distributionUrl=https\\://services.gradle.org/gradle.zip\n")

      assert {output, 1} = run_checks(repo)
      assert output =~ "set distributionSha256Sum"
      refute output =~ "gradlew["
      refute output =~ "mix[test] test"
    end

    test "passes ANDROID_HOME to Gradle when it is set", %{repo: repo} do
      assert {output, 0} = run_checks(repo, [{"ANDROID_HOME", "/opt/sdk"}])
      assert output =~ "sdk[/opt/sdk]"
      refute output =~ "ANDROID_HOME is not set"
    end

    test "uses the SDK's default folder when ANDROID_HOME is unset", %{repo: repo} do
      home = Path.join(repo, "home")
      sdk = Path.join(home, "Library/Android/sdk")
      File.mkdir_p!(sdk)

      assert {output, 0} = run_checks(repo, [{"ANDROID_HOME", nil}, {"HOME", home}])
      assert output =~ "ANDROID_HOME is not set; using the Android SDK in #{sdk}"
      assert output =~ "sdk[#{sdk}]"
      assert output =~ @gradle_checks
    end

    test "fails with a message when ANDROID_HOME is unset and no SDK is in its default folder",
         %{repo: repo} do
      home = Path.join(repo, "home")
      File.mkdir_p!(home)

      assert {output, 1} = run_checks(repo, [{"ANDROID_HOME", nil}, {"HOME", home}])
      assert output =~ "set ANDROID_HOME to the Android SDK folder"
      refute output =~ "gradlew["
      refute output =~ "mix[test] test"
    end

    test "never runs the emulator tests" do
      code =
        "../../test/android_checks.sh"
        |> Path.expand(__DIR__)
        |> File.read!()
        |> String.split("\n")
        |> Enum.reject(&String.starts_with?(&1, "#"))

      refute Enum.any?(code, &(&1 =~ ~r/connected|emulator/i))
    end
  end

  # Runs the script with a known SDK folder, so the result never depends on
  # whether the machine running the tests exports ANDROID_HOME. A test passes
  # its own value, or nil to unset it.
  defp run_checks(repo, env \\ []) do
    env =
      %{"ANDROID_HOME" => "/opt/android-sdk", "ANDROID_SDK_ROOT" => nil}
      |> Map.merge(Map.new(env))
      |> Map.to_list()

    run_script(repo, "android_checks.sh", env)
  end

  # The repo's real scripts on main, a Gradle project with a stub wrapper, and
  # a task branch checked out from it. The stub mix and gradle sit in bin/,
  # which git ignores.
  defp task_branch(%{repo: repo}) do
    copy!(repo, "test/android_checks.sh")
    copy!(repo, "test/ios_elixir_checks.sh")
    stub_mix!(repo)
    gradle_project!(repo)
    write!(repo, "lib/kept.ex")
    repo |> Path.join(".gitignore") |> File.write!("bin/\n")
    git!(repo, ["add", "-A"])
    git!(repo, ["commit", "--quiet", "-m", "script"])
    git!(repo, ["checkout", "--quiet", "-b", "W1"])
    :ok
  end

  # A Gradle project with a stub wrapper that echoes the directory it runs in
  # and its arguments, and the SDK folder it was given, and exits $STUB_GRADLE_EXIT, plus a gradle on the PATH
  # that the script must never run. With $STUB_GRADLE_KSP set, the checks fail
  # with KSP's stale snapshot error in two modules: until a clean when "once",
  # every time when "always", from $STUB_GRADLE_KSP_TASK (kspDebugKotlin unless
  # set). The clean's marker sits in the ignored bin/.
  defp gradle_project!(repo) do
    stub!(repo, "gradle", "echo PATH_GRADLE_RAN\n")

    executable!(repo, "mobile/android/gradlew", """
    echo "sdk[${ANDROID_HOME:-}]"
    echo "gradlew[$(basename "$(dirname "$PWD")")/$(basename "$PWD")] $*"
    cleaned="$PWD/../../bin/stub-cleaned"
    case "$*" in *:clean*) touch "$cleaned"; exit 0 ;; --stop*) exit 0 ;; esac
    if [ "${STUB_GRADLE_KSP:-}" = always ] || { [ "${STUB_GRADLE_KSP:-}" = once ] && [ ! -f "$cleaned" ]; }; then
      for module in :app :core:network :app; do
        echo "* What went wrong:"
        echo "Execution failed for task '$module:${STUB_GRADLE_KSP_TASK:-kspDebugKotlin}' (registered by plugin 'com.android.internal.library')."
        echo "> Number of loaded files in snapshots differs. Reported changed files: [/u/.gradle/caches/9.9.3/transforms/a1/transformed/output.bin]"
        echo "  Current snapshot data files: [/u/.gradle/caches/9.9.3/transforms/b2/transformed/output.bin]"
      done
      exit 1
    fi
    [ "${STUB_GRADLE_EXIT:-0}" = 0 ] || echo STUB_GRADLE_FAILURE_DETAIL
    exit "${STUB_GRADLE_EXIT:-0}"
    """)

    write!(repo, "mobile/android/settings.gradle.kts")
    write!(repo, "mobile/android/gradle/wrapper/gradle-wrapper.properties")

    repo
    |> Path.join("mobile/android/gradle/wrapper/gradle-wrapper.properties")
    |> File.write!("distributionSha256Sum=abc123\n")
  end
end
