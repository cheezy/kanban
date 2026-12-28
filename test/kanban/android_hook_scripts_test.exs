defmodule Kanban.AndroidHookScriptsTest do
  @moduledoc """
  Runs the script of the Android hook set (`.android_dev.md`) in a throwaway
  git repository, with stubs for `./gradlew` and `mix`, so what it runs, in
  which order, and when it stops is pinned.
  """
  use ExUnit.Case, async: true

  import Kanban.HookRepo

  @gradle_checks "gradlew[mobile/android] ktlintCheck lintDebug testDebugUnitTest " <>
                   "verifyRoborazziDebug assembleDebugAndroidTest --console=plain"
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

    test "runs ktlint, Android lint, the unit and screenshot tests and builds every test APK through the wrapper when the project exists",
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

    test "runs the mobile generator tests after the lessons and before Gradle", %{repo: repo} do
      assert {output, 0} = run_checks(repo)

      assert [_, _, _, _] =
               Regex.run(
                 ~r/(mix\[test\] android\.lessons\n).*(mix\[test\] test test\/kanban\/mobile test\/mix\/tasks\/mobile test\/mix\/tasks\/android\n).*(gradlew\[)/s,
                 output
               )
    end

    test "stops before the mobile generator tests when the accessibility audit is stale",
         %{repo: repo} do
      audit!(repo, 1)

      assert {output, 1} = run_checks(repo)
      assert output =~ "audit[--check]"
      assert output =~ "run mobile/android/audit.sh"
      refute output =~ "mix[test] test"
      refute output =~ "gradlew["
    end

    test "goes on to the mobile generator tests when the accessibility audit is good",
         %{repo: repo} do
      audit!(repo, 0)

      assert {output, 0} = run_checks(repo)

      assert output =~
               ~r/android\.lessons\n.*audit\[--check\]\n.*mix\[test\] test test\/kanban\/mobile/s
    end

    test "stops before Gradle when a mobile generator test fails", %{repo: repo} do
      write!(repo, "lib/x.ex")

      assert {output, 1} = run_checks(repo, [{"STUB_MIX_FAILS", "test"}])

      assert output =~
               "mix[test] test test/kanban/mobile test/mix/tasks/mobile test/mix/tasks/android\n"

      assert output =~ "a mobile generator test failed"
      refute output =~ "gradlew["
      refute output =~ "mix[test] test --warnings-as-errors"
      refute output =~ "STUB_SUITE_RAN"
    end

    test "runs the mobile generator tests even before the Gradle project exists", %{repo: repo} do
      repo |> Path.join("mobile/android/settings.gradle.kts") |> File.rm!()

      assert {output, 0} = run_checks(repo)

      assert output =~
               "mix[test] test test/kanban/mobile test/mix/tasks/mobile test/mix/tasks/android\n"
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
      refute output =~ "mix[test] test --warnings-as-errors"
      refute output =~ "STUB_SUITE_RAN"
    end

    test "cleans the whole project when a KSP snapshot went stale, runs the checks once more, and prints no transform path",
         %{repo: repo} do
      write!(repo, "lib/x.ex")

      assert {output, 0} = run_checks(repo, [{"STUB_GRADLE_KSP", "once"}])
      assert output =~ "gradlew[mobile/android] clean --console=plain\n"
      refute output =~ ":clean"
      # The failed run prints only its "What went wrong" lines; the rerun prints all.
      assert [_, _, _, _] =
               Regex.run(
                 ~r/(#{Regex.escape(@what_went_wrong)}).*(\] clean --console).*(#{Regex.escape(@gradle_checks)})/s,
                 output
               )

      refute output =~ "transforms/"
      assert output =~ "STUB_SUITE_RAN"
    end

    test "cleans the whole project when a unit-test KSP snapshot went stale", %{repo: repo} do
      write!(repo, "lib/x.ex")

      env = [{"STUB_GRADLE_KSP", "once"}, {"STUB_GRADLE_KSP_TASK", "kspDebugUnitTestKotlin"}]
      assert {output, 0} = run_checks(repo, env)

      # The daemon stops before the clean, so the rerun starts a fresh one.
      assert output =~
               ~r/gradlew\[mobile\/android\] --stop --console=plain\n.*\ngradlew\[mobile\/android\] clean --console=plain\n/

      assert output =~ "STUB_SUITE_RAN"
    end

    test "fails after one clean when the KSP snapshot error comes back", %{repo: repo} do
      assert {output, 1} = run_checks(repo, [{"STUB_GRADLE_KSP", "always"}])
      assert length(Regex.scan(~r/gradlew\[mobile\/android\] clean /, output)) == 1
      network = "task ':core:network:kspDebugKotlin': Number of loaded files"
      assert length(Regex.scan(~r/#{Regex.escape(network)}/, output)) == 2
      assert output =~ "a Gradle check failed"
      refute output =~ "transforms/"
      refute output =~ "mix[test] test --warnings-as-errors"
    end

    test "runs the Gradle checks once more, with no clean, when Android lint itself crashed",
         %{repo: repo} do
      write!(repo, "lib/x.ex")

      assert {output, 0} = run_checks(repo, [{"STUB_GRADLE_LINT", "once"}])
      assert output =~ "Android lint itself crashed"
      assert gradle_check_runs(output) == 2
      refute output =~ "gradlew[mobile/android] clean"
      assert output =~ "STUB_SUITE_RAN"
    end

    test "fails after one rerun when Android lint crashes again", %{repo: repo} do
      assert {output, 1} = run_checks(repo, [{"STUB_GRADLE_LINT", "always"}])
      assert gradle_check_runs(output) == 2
      assert output =~ "a Gradle check failed"
      refute output =~ "mix[test] test --warnings-as-errors"
    end

    test "never reruns when another task failed beside the lint crash", %{repo: repo} do
      env = [{"STUB_GRADLE_LINT", "once"}, {"STUB_GRADLE_LINT_BESIDE", ":app:testDebugUnitTest"}]
      assert {output, 1} = run_checks(repo, env)
      assert gradle_check_runs(output) == 1
      assert output =~ "a Gradle check failed"
    end

    test "never reruns a failed lint task that did not crash", %{repo: repo} do
      env = [{"STUB_GRADLE_LINT", "once"}, {"STUB_GRADLE_LINT_MESSAGE", "Lint found errors"}]
      assert {output, 1} = run_checks(repo, env)
      assert gradle_check_runs(output) == 1
      assert output =~ "a Gradle check failed"
    end

    test "stops the daemon and runs the Gradle checks once more, with no clean, when it ran out of heap",
         %{repo: repo} do
      write!(repo, "lib/x.ex")

      assert {output, 0} = run_checks(repo, [{"STUB_GRADLE_HEAP", "once"}])
      assert output =~ "Gradle ran out of heap"
      assert output =~ ~r/gradlew\[mobile\/android\] --stop.*#{Regex.escape(@gradle_checks)}/s
      assert gradle_check_runs(output) == 2
      refute output =~ "gradlew[mobile/android] clean"
      assert output =~ "STUB_SUITE_RAN"
    end

    test "fails after one rerun when Gradle runs out of heap again", %{repo: repo} do
      assert {output, 1} = run_checks(repo, [{"STUB_GRADLE_HEAP", "always"}])
      assert gradle_check_runs(output) == 2
      assert output =~ "a Gradle check failed"
      refute output =~ "mix[test] test --warnings-as-errors"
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

    test "runs only the tests that read mobile/ when only the Android app and its workflows changed",
         %{repo: repo} do
      write!(repo, "mobile/android/app/src/main/kotlin/Board.kt")
      write!(repo, ".github/workflows/android.yml")
      write!(repo, ".github/workflows/android-rerun.yml")
      write!(repo, ".github/workflows/android-release.yml")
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
      refute output =~ "mix[test] test --warnings-as-errors"
    end

    test "refuses to run a wrapper that does not check the Gradle it downloads", %{repo: repo} do
      repo
      |> Path.join("mobile/android/gradle/wrapper/gradle-wrapper.properties")
      |> File.write!("distributionUrl=https\\://services.gradle.org/gradle.zip\n")

      assert {output, 1} = run_checks(repo)
      assert output =~ "set distributionSha256Sum"
      refute output =~ "gradlew["
      refute output =~ "mix[test] test --warnings-as-errors"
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
      refute output =~ "mix[test] test --warnings-as-errors"
    end

    test "passes JAVA_HOME to Gradle when it is set", %{repo: repo} do
      assert {output, 0} = run_checks(repo, [{"JAVA_HOME", "/opt/jdk"}])
      assert output =~ "jdk[/opt/jdk]"
      refute output =~ "JAVA_HOME is not set"
    end

    test "uses a JDK 17 from the usual folders when JAVA_HOME is unset", %{repo: repo} do
      dirs = Path.join(repo, "jvms")
      # Both sort before the JDK 17: a search that takes the first JDK, or
      # matches 17 in a folder's name, picks one of them.
      jdk!(dirs, "corretto-11.0.17.jdk", "11.0.17")
      jdk!(dirs, "jdk-26.jdk", "26.0.2.1")
      jdk = jdk!(dirs, "temurin-17.jdk", "17.0.21.1")

      assert {output, 0} = run_checks(repo, [{"JAVA_HOME", nil}, {"STRIDE_JDK_DIRS", dirs}])
      assert output =~ "JAVA_HOME is not set; using the JDK 17 in #{jdk}"
      assert output =~ "jdk[#{jdk}]"
      assert output =~ @gradle_checks
    end

    test "fails with a message when JAVA_HOME is unset and no JDK 17 is in the usual folders",
         %{repo: repo} do
      dirs = Path.join(repo, "jvms")
      jdk!(dirs, "corretto-11.0.17.jdk", "11.0.17")
      jdk!(dirs, "temurin-26.jdk", "26.0.2.1")

      assert {output, 1} = run_checks(repo, [{"JAVA_HOME", nil}, {"STRIDE_JDK_DIRS", dirs}])
      assert output =~ "set JAVA_HOME to a JDK 17"
      refute output =~ "gradlew["
      refute output =~ "mix[test] test --warnings-as-errors"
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

  # Runs the script with a known SDK folder and JDK, so the result never depends
  # on whether the machine running the tests exports ANDROID_HOME or JAVA_HOME.
  # A test passes its own value, or nil to unset it.
  defp run_checks(repo, env \\ []) do
    env =
      %{
        "ANDROID_HOME" => "/opt/android-sdk",
        "ANDROID_SDK_ROOT" => nil,
        "JAVA_HOME" => "/opt/jdk-17"
      }
      |> Map.merge(Map.new(env))
      |> Map.to_list()

    run_script(repo, "android_checks.sh", env)
  end

  # How many times the script ran the Gradle checks.
  defp gradle_check_runs(output) do
    ~r/#{Regex.escape(@gradle_checks)}/ |> Regex.scan(output) |> length()
  end

  # A macOS JDK folder in dirs with a java and the release file that names its
  # version; returns its home.
  defp jdk!(dirs, folder, version) do
    home = Path.join([dirs, folder, "Contents/Home"])
    executable!(home, "bin/java", "exit 0\n")

    home
    |> Path.join("release")
    |> File.write!(~s(IMPLEMENTOR="Stub"\nJAVA_VERSION="#{version}"\n))

    home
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

  # An accessibility audit whose --check exits with status.
  defp audit!(repo, status) do
    executable!(repo, "mobile/android/audit.sh", "echo \"audit[$*]\"\nexit #{status}\n")
  end

  # A Gradle project with a stub wrapper that echoes the directory it runs in
  # and its arguments, and the SDK and JDK folders it was given, and exits $STUB_GRADLE_EXIT, plus a gradle on the PATH
  # that the script must never run. With $STUB_GRADLE_KSP set, the checks fail
  # with KSP's stale snapshot error in two modules: until a clean when "once",
  # every time when "always", from $STUB_GRADLE_KSP_TASK (kspDebugKotlin unless
  # set). The clean's marker sits in the ignored bin/. With $STUB_GRADLE_LINT
  # set, two lintAnalyze tasks fail, on the first run when "once" and on every
  # run when "always", with lint's own crash message unless
  # $STUB_GRADLE_LINT_MESSAGE replaces it, and beside them the task
  # $STUB_GRADLE_LINT_BESIDE names. With $STUB_GRADLE_HEAP set, the checks fail
  # with the daemon's out-of-heap message, until a --stop when "once" and on
  # every run when "always".
  defp gradle_project!(repo) do
    stub!(repo, "gradle", "echo PATH_GRADLE_RAN\n")

    executable!(repo, "mobile/android/gradlew", """
    echo "sdk[${ANDROID_HOME:-}] jdk[${JAVA_HOME:-}]"
    echo "gradlew[$(basename "$(dirname "$PWD")")/$(basename "$PWD")] $*"
    cleaned="$PWD/../../bin/stub-cleaned"
    stopped="$PWD/../../bin/stub-stopped"
    case "$*" in clean*) touch "$cleaned"; exit 0 ;; --stop*) touch "$stopped"; exit 0 ;; esac
    if [ "${STUB_GRADLE_HEAP:-}" = always ] || { [ "${STUB_GRADLE_HEAP:-}" = once ] && [ ! -f "$stopped" ]; }; then
      echo "Execution failed for task ':app:mergeExtDexDebugAndroidTest'."
      echo "> Java heap space"
      exit 1
    fi
    if [ "${STUB_GRADLE_KSP:-}" = always ] || { [ "${STUB_GRADLE_KSP:-}" = once ] && [ ! -f "$cleaned" ]; }; then
      for module in :app :core:network :app; do
        echo "* What went wrong:"
        echo "Execution failed for task '$module:${STUB_GRADLE_KSP_TASK:-kspDebugKotlin}' (registered by plugin 'com.android.internal.library')."
        echo "> Number of loaded files in snapshots differs. Reported changed files: [/u/.gradle/caches/9.9.3/transforms/a1/transformed/output.bin]"
        echo "  Current snapshot data files: [/u/.gradle/caches/9.9.3/transforms/b2/transformed/output.bin]"
      done
      exit 1
    fi
    crashed="$PWD/../../bin/stub-lint-crashed"
    if [ "${STUB_GRADLE_LINT:-}" = always ] || { [ "${STUB_GRADLE_LINT:-}" = once ] && [ ! -f "$crashed" ]; }; then
      touch "$crashed"
      for task in :app:lintAnalyzeDebugAndroidTest :app:lintAnalyzeDebugUnitTest ${STUB_GRADLE_LINT_BESIDE:-}; do
        echo "* What went wrong:"
        echo "Execution failed for task '$task' (registered by plugin 'com.android.internal.application')."
        echo "   > ${STUB_GRADLE_LINT_MESSAGE:-Unexpected failure during lint analysis (this is a bug in lint or one of the libraries it depends on)}"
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
