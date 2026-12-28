defmodule Kanban.AndroidReleaseTest do
  @moduledoc """
  Guards the Android release (W2865, `docs/android-release.md`): the workflow
  that signs the app and uploads it to Google Play's internal testing track,
  `.github/workflows/android-release.yml`, the Gradle code that signs and
  uploads, the R8 rules, and the failure table of the doc.
  `Kanban.AndroidReleaseScriptsTest` runs the scripts the workflow's steps
  call, and `ReleaseConfigTest` in `mobile/android/app` reads the merged
  release manifest.

  No test here can run a release: that needs Google Play's records and the
  environment's secrets. A test that looks for a line cannot see a line
  someone adds, so the code of the workflow and of the Gradle file is also
  pinned by its digest (`@reviewed`), as `Kanban.IosReleaseTest` pins the iOS
  release.
  """
  use ExUnit.Case, async: true

  @root Path.expand("../..", __DIR__)
  @workflow ".github/workflows/android-release.yml"
  @build_logic "mobile/android/build-logic/convention/src/main/kotlin/com/stridelikeaboss/buildlogic/StrideRelease.kt"
  @app_build "mobile/android/app/build.gradle.kts"
  @doc_path "docs/android-release.md"

  # The secrets of the google-play environment the release reads, by name.
  @secrets ~w(
    STRIDE_UPLOAD_KEYSTORE_BASE64
    STRIDE_UPLOAD_STORE_PASSWORD
    STRIDE_UPLOAD_KEY_ALIAS
    STRIDE_UPLOAD_KEY_PASSWORD
    STRIDE_PLAY_CREDENTIALS_JSON
    STRIDE_FIREBASE_RELEASE_PROJECT_ID
    STRIDE_FIREBASE_RELEASE_APP_ID
    STRIDE_FIREBASE_RELEASE_API_KEY
    STRIDE_FIREBASE_RELEASE_SENDER_ID
  )

  @steps [
    "Checkout code",
    "Check the tag",
    "Check the secrets",
    "Set up the JDK",
    "Write the key files",
    "Build and upload",
    "Remove the key files"
  ]

  # The SHA-256 of each file's code, comment lines left out, as it was last
  # read against "The secrets" in docs/android-release.md.
  @workflow_digest "eee6a1fad434b339c26479105a7cada0e271708a2b039da39dcefa5b54c3e25d"
  @build_logic_digest "eefbcc9ae7ee5ca0d58dc6c1088b494880e96d4b9765319796c671d0a7e74b93"

  # Every shell file a release can stop in with a message of its own.
  @stops [
    ".github/workflows/android-release.yml",
    "mobile/android/scripts/release_check.sh",
    "mobile/android/scripts/release_preflight.sh"
  ]

  # What the Gradle build stops with, after any variable it starts with.
  @gradle_stops [
    "The release signing also needs",
    "is set, but the release signing is not",
    "names no file"
  ]

  describe "android-release.yml" do
    test "runs only for a pushed android-v tag or a manual run" do
      workflow = workflow()
      # Everything up to the next top-level key: a trigger after a blank line
      # is still a trigger.
      [_, triggers] = Regex.run(~r/^on:\n(.*?)^(?=\S)/ms, workflow)

      assert String.split(triggers, "\n", trim: true) ==
               ["  push:", "    tags:", ~s(      - "android-v*"), "  workflow_dispatch:"]

      others = ~w(pull_request schedule workflow_run workflow_call branches: paths:)
      assert Enum.filter(others, &(workflow =~ &1)) == []
    end

    # android-rerun.yml reruns a failed run of the workflow named "Android CI".
    test "is not the workflow android-rerun.yml reruns, and android.yml starts on no tag" do
      assert @workflow |> read!() |> String.starts_with?("name: Android release\n")
      refute ".github/workflows/android-rerun.yml" |> read!() |> code() =~ "Android release"
      refute ".github/workflows/android.yml" |> read!() |> code() =~ "tags:"
    end

    test "android.yml still reads no secret" do
      refute read!(".github/workflows/android.yml") =~ ~r/\bsecrets\b\s*[.\[)]/
      refute read!(".github/workflows/android.yml") =~ "environment:"
    end

    test "grants read access only, to one release at a time, in the google-play environment" do
      workflow = workflow()

      assert workflow =~ "\npermissions:\n  contents: read\n"
      assert workflow |> String.split("permissions:") |> length() == 2
      assert workflow =~ "\nconcurrency:\n  group: android-release\n  cancel-in-progress: false\n"
      assert workflow =~ "\n    environment: google-play\n"
      assert job_names(workflow) == ["release"]
    end

    test "uses two actions, pinned as android.yml pins them, and keeps no token or cache" do
      uses =
        ~r/^\s+(?:- )?uses: (.+)$/m
        |> Regex.scan(read!(@workflow), capture: :all_but_first)
        |> List.flatten()

      assert [checkout, java] = uses
      assert checkout =~ ~r/\Aactions\/checkout@[0-9a-f]{40} # v\d/
      assert java =~ ~r/\Aactions\/setup-java@[0-9a-f]{40} # v\d/

      tests = read!(".github/workflows/android.yml")
      assert Enum.reject(uses, &(tests =~ "uses: #{&1}\n")) == []
      assert workflow() |> step!("Checkout code") =~ "persist-credentials: false"
      refute workflow() =~ "cache:"
    end

    test "builds with android.yml's JDK" do
      pins = ["JAVA_DISTRIBUTION: temurin", ~s(JAVA_VERSION: "17")]
      tests = read!(".github/workflows/android.yml")

      assert Enum.reject(pins, &(workflow() =~ "\n  #{&1}\n")) == []
      assert Enum.reject(pins, &(tests =~ "\n  #{&1}\n")) == []
    end

    test "runs its steps in order, the two checks before anything is installed" do
      assert workflow() |> steps() |> Enum.map(&elem(&1, 0)) == @steps
    end

    test "names a secret only as an expression in a step's env" do
      workflow = workflow()

      read = ~r/secrets\.([A-Z0-9_]+)/ |> Regex.scan(workflow, capture: :all_but_first)
      assert read |> List.flatten() |> Enum.uniq() |> Enum.sort() == Enum.sort(@secrets)

      expression = ~r/^          [A-Z0-9_]+: \$\{\{ secrets\.[A-Z0-9_]+(?: != '')? \}\}$/

      # The context whole or by index (toJSON(secrets), secrets[format(...)])
      # reads every secret without naming one.
      outside =
        workflow
        |> String.split("\n")
        |> Enum.filter(&(&1 =~ ~r/\bsecrets\b/i))
        |> Enum.reject(&(&1 =~ expression or &1 == "      - name: Check the secrets"))

      assert outside == []
    end

    test "gives a secret's value to the two steps that need it, and to no script" do
      steps = workflow() |> steps()
      given = for {name, body} <- steps, body =~ ~r/secrets\.[A-Z0-9_]+ \}\}/, do: name
      assert given == ["Write the key files", "Build and upload"]

      in_a_script =
        for {name, body} <- steps,
            [_, run] <- [String.split(body, "\n        run:", parts: 2)],
            run =~ "${{",
            do: name

      assert in_a_script == []
    end

    test "gives no step a secret it does not use" do
      write = workflow() |> step!("Write the key files")
      build = workflow() |> step!("Build and upload")

      assert secrets_in(write) ==
               ~w(STRIDE_PLAY_CREDENTIALS_JSON STRIDE_UPLOAD_KEYSTORE_BASE64 STRIDE_UPLOAD_STORE_PASSWORD)

      assert secrets_in(build) ==
               Enum.sort(
                 @secrets -- ~w(STRIDE_UPLOAD_KEYSTORE_BASE64 STRIDE_PLAY_CREDENTIALS_JSON)
               )
    end

    test "checks every secret it reads, by name and never by value" do
      check = workflow() |> step!("Check the secrets")

      unasked =
        Enum.reject(@secrets, fn secret ->
          check =~ "          #{secret}: ${{ secrets.#{secret} != '' }}\n" and
            check =~ ~r/^            #{secret}(?: \\)?$/m
        end)

      assert unasked == []
      assert check =~ "bash mobile/android/scripts/release_preflight.sh"
    end

    test "checks the tag through the script, and that the commit is on main" do
      check = workflow() |> step!("Check the tag")

      assert check =~ "TAG: ${{ github.ref_type == 'tag' && github.ref_name || '' }}\n"
      assert check =~ ~s(version="$\(bash mobile/android/scripts/release_check.sh "$TAG"\)"\n)
      assert check =~ "git merge-base --is-ancestor HEAD origin/main"
      assert check =~ "EVENT: ${{ github.event_name }}\n"
      assert check =~ "REF: ${{ github.ref }}\n"
      assert workflow() |> step!("Checkout code") =~ "fetch-depth: 0"
    end

    # A manual run can be started on a tag as well as a branch. One on a
    # release tag has a tag's name, so only the event tells it from a push.
    for {event, ref, expected} <- [
          {"push", "refs/tags/android-v1.2.3", 0},
          {"workflow_dispatch", "refs/heads/main", 0},
          {"workflow_dispatch", "refs/tags/android-v1.2.3", 1},
          {"workflow_dispatch", "refs/heads/release", 1},
          {"schedule", "refs/heads/release", 1},
          {"", "", 1}
        ] do
      test "the manual-run guard exits #{expected} for #{inspect(event)} on #{inspect(ref)}" do
        check = workflow() |> step!("Check the tag")
        [guard] = Regex.run(~r/^          if \[ "\$EVENT" .*?^          fi$/ms, check)
        env = [{"EVENT", unquote(event)}, {"REF", unquote(ref)}]

        {output, status} = System.cmd("bash", ["-c", guard], env: env, stderr_to_stdout: true)

        assert status == unquote(expected)
        assert output =~ "::error::A manual run rehearses the release" == (status == 1)
      end
    end

    test "uploads for a pushed tag and only builds for a manual run" do
      workflow = workflow()

      assert workflow =~
               "      TASK: ${{ github.event_name == 'push' && ':app:publishReleaseBundle' || ':app:bundleRelease' }}\n"

      assert step!(workflow, "Build and upload") =~
               ~s(run: ./gradlew "$TASK" --no-daemon --no-configuration-cache --console=plain)

      assert workflow |> String.split("./gradlew") |> length() == 2
    end

    test "removes the key files whatever happened, as its last step" do
      assert {"Remove the key files", remove} = workflow() |> steps() |> List.last()
      assert remove =~ "        if: always()\n"
      assert remove =~ ~s(run: rm -rf "$RUNNER_TEMP/play")
    end

    test "prints no secret and keeps no file of the run" do
      workflow = workflow()

      forbidden =
        ~w(--info --debug --scan --stacktrace printenv upload-artifact continue-on-error) ++
          ["set -x", "ACTIONS_STEP_DEBUG", "actions/cache", "setup-gradle"]

      assert Enum.filter(forbidden, &(workflow =~ &1)) == []
      refute workflow =~ ~r/echo.*\$(KEYSTORE|STORE_PASSWORD|PLAY_CREDENTIALS)/
    end
  end

  describe "the version code" do
    test "comes from Google Play through the AUTO strategy" do
      code = kotlin(@build_logic)

      assert code =~ "resolutionStrategy.set(ResolutionStrategy.AUTO)"
      assert code =~ ~s|track.set("internal")|
      assert code =~ "enabled.set(credentials.isNotEmpty())"
    end

    # A rerun keeps the run's number, so a code made from it would be taken.
    test "is new for a rerun of the same run: nothing reads the run's number or attempt" do
      numbers = ~r/run_number|run_attempt|run_id|RUN_NUMBER|RUN_ATTEMPT|RUN_ID/

      readers = Enum.filter([@workflow, @build_logic, @app_build], &(read!(&1) =~ numbers))
      assert readers == []
    end

    test "starts from the one versionCode the app's build file sets" do
      assert [[_, set]] = Regex.scan(~r/versionCode = (.+)/, kotlin(@app_build))
      assert set =~ ~r/\A[1-9]\d*\z/
    end
  end

  describe "the release build" do
    test "is minified with the app's own rules" do
      [_, release] = Regex.run(~r/^        release \{\n(.*?)^        \}/ms, kotlin(@app_build))

      assert release =~ "isMinifyEnabled = true"
      assert release =~ "isShrinkResources = true"

      assert release =~
               ~s|proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")|

      refute release =~ "isDebuggable"
    end

    # JavaPhoenixClient reads each live update with Gson through an anonymous
    # TypeToken; without its generic signature Gson cannot tell what to read.
    test "keeps the types the live updates are read with, and turns nothing of R8 off" do
      rules = "mobile/android/app/proguard-rules.pro" |> read!() |> code()

      assert String.split(rules, "\n", trim: true) == [
               "-keep,allowobfuscation class com.google.gson.reflect.TypeToken",
               "-keep,allowobfuscation class * extends com.google.gson.reflect.TypeToken"
             ]
    end

    # A release source set could replace the files ReleaseConfigTest reads.
    test "has no source set of its own" do
      refute @root |> Path.join("mobile/android/app/src/release") |> File.exists?()
    end

    test "is version 1.0.0 or later" do
      [_, version] = Regex.run(~r/versionName = "([^"]+)"/, kotlin(@app_build))
      refute Version.compare(version, "1.0.0") == :lt
    end
  end

  describe "the reviewed code" do
    # The tests above look for lines that must be there. None of them can see
    # a line that is added, such as one that prints a step's environment.
    test "the release workflow matches its reviewed digest" do
      assert digest(@workflow) == @workflow_digest, changed(@workflow)
    end

    test "the Gradle code that signs and uploads matches its reviewed digest" do
      assert digest(@build_logic) == @build_logic_digest, changed(@build_logic)
    end
  end

  describe "docs/android-release.md" do
    test "says what to do about every message a release stops with" do
      table = section("When a release fails")

      leads =
        @stops
        |> Enum.map_join("\n", &(&1 |> read!() |> code()))
        |> stop_messages()
        |> Enum.map(&lead/1)

      assert "The secret" in leads
      assert "The tag is for version" in leads
      assert "The upload keystore does not open with its password" in leads
      assert Enum.reject(leads, &(table =~ ~s("#{&1}))) == []
    end

    test "says what to do about every message the Gradle build stops with" do
      table = section("When a release fails")
      code = kotlin(@build_logic)

      assert code |> String.split("GradleException(") |> length() == length(@gradle_stops) + 1
      assert Enum.reject(@gradle_stops, &(code =~ &1 and table =~ &1)) == []
    end

    test "names every secret the workflow reads" do
      secrets = section("The secrets")
      assert Enum.reject(@secrets, &(secrets =~ "`#{&1}`")) == []
    end

    test "says how to replace a lost upload key" do
      # On one line, so a phrase that wraps still reads as itself.
      lost = "If the upload key is lost" |> section() |> String.replace(~r/\s+/, " ")

      assert lost =~ "Request upload key reset"
      assert lost =~ "keytool -export -rfc"
      assert lost =~ "STRIDE_UPLOAD_KEYSTORE_BASE64"
    end

    test "keeps a run history" do
      assert section("Release run history") =~ "| Run | Tag | Result |"
    end

    test "puts no password on a command line" do
      refute read!(@doc_path) =~ ~r/-(?:store|key)pass(?:word)?[ =](?!:)/
    end
  end

  defp digest(path) do
    :sha256 |> :crypto.hash(reviewed_code(path)) |> Base.encode16(case: :lower)
  end

  defp changed(path) do
    """
    The code of #{path} changed.

    It runs beside the release's secrets. Read the change against "The
    secrets" in #{@doc_path}: nothing may print, store or send a secret, no
    new step may be given one, and nothing may start the workflow but an
    android-v tag or a manual run from main. Then record the new digest in
    #{Path.relative_to(__ENV__.file, @root)}:

        #{digest(path)}
    """
  end

  defp reviewed_code(@build_logic), do: kotlin(@build_logic)
  defp reviewed_code(path), do: path |> read!() |> code()

  defp read!(path), do: @root |> Path.join(path) |> File.read!()

  # A file with its comment lines left out: a word in a comment does nothing.
  defp code(text) do
    text
    |> String.split("\n")
    |> Enum.reject(&(&1 |> String.trim_leading() |> String.starts_with?("#")))
    |> Enum.join("\n")
  end

  # A Kotlin file with its comment lines left out.
  defp kotlin(path) do
    path
    |> read!()
    |> String.split("\n")
    |> Enum.reject(&(&1 =~ ~r{^\s*(//|/\*|\*)}))
    |> Enum.join("\n")
  end

  defp workflow, do: @workflow |> read!() |> code()

  defp section(heading) do
    [_, text] = Regex.run(~r/^## #{heading}\n(.*?)(?=^## |\z)/ms, read!(@doc_path))
    text
  end

  # The job's steps in order, each as its name and the rest of its text.
  defp steps(workflow) do
    [_, list] = String.split(workflow, "\n    steps:\n", parts: 2)

    ~r/^      - name: /m
    |> Regex.split(list)
    |> Enum.filter(&(&1 =~ ~r/\S/))
    |> Enum.map(&(&1 |> String.split("\n", parts: 2) |> List.to_tuple()))
  end

  defp step!(workflow, name) do
    [step] = Regex.run(~r/- name: #{name}\n.*?(?=\n      - name: |\z)/s, workflow)
    step
  end

  defp secrets_in(step) do
    ~r/secrets\.([A-Z0-9_]+)/
    |> Regex.scan(step, capture: :all_but_first)
    |> List.flatten()
    |> Enum.sort()
  end

  defp job_names(workflow) do
    [_, jobs] = String.split(workflow, "\njobs:\n", parts: 2)
    ~r/^  ([A-Za-z0-9_-]+):\s*$/m |> Regex.scan(jobs, capture: :all_but_first) |> List.flatten()
  end

  # The text of each error annotation in the code.
  defp stop_messages(code) do
    ~r/::error::([^"\\]+)/ |> Regex.scan(code, capture: :all_but_first) |> List.flatten()
  end

  # A message up to its first value, comma or sentence end: the words the
  # failure table quotes.
  defp lead(message) do
    message |> String.split(~r/ \$|, |\.(?: |\z)| \(/, parts: 2) |> hd() |> String.trim()
  end
end
