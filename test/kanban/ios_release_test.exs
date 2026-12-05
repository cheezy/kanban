defmodule Kanban.IosReleaseTest do
  @moduledoc """
  Guards the iOS release (W2822, `docs/ios-release.md`): the workflow that
  signs the app and uploads it to TestFlight,
  `.github/workflows/ios-release.yml`, the digest of its code and of the
  Fastfile's, and the failure table of the doc.
  `Kanban.IosReleaseFastfileTest` reads the Fastfile and the Gemfile,
  `Kanban.IosReleaseScriptsTest` runs the two scripts the workflow's first
  steps call, and `Kanban.IosPrivacyManifestsTest` reads the privacy
  manifests.

  No test here can run a release: that needs Apple's records and the
  repository's secrets. These tests pin what keeps a secret out of the
  repository and out of a log. A test that looks for a line cannot see a line
  someone adds, so the code of the workflow and of the Fastfile is also
  pinned by its digest (`@reviewed`): any change to either fails here until
  the person making it has read it against the rules and recorded the new
  digest.
  """
  use ExUnit.Case, async: true

  @root Path.expand("../..", __DIR__)
  @workflow ".github/workflows/ios-release.yml"

  # The repository secrets the release reads, by name.
  @secrets ~w(
    APP_STORE_CONNECT_KEY_ID
    APP_STORE_CONNECT_ISSUER_ID
    APP_STORE_CONNECT_KEY_BASE64
    MATCH_GIT_URL
    MATCH_PASSWORD
    MATCH_GIT_BASIC_AUTHORIZATION
  )

  @steps [
    "Checkout code",
    "Check the tag",
    "Check the secrets",
    "Select Xcode",
    "Install XcodeGen",
    "Generate the project",
    "Install fastlane",
    "Write the App Store Connect key",
    "Run the lane",
    "Remove the App Store Connect key"
  ]

  # The SHA-256 of each file's code, comment lines left out, as it was last
  # read against "The secrets" in docs/ios-release.md.
  @reviewed %{
    ".github/workflows/ios-release.yml" =>
      "0ff6ebf8e51a2be2b7794568e18376d287c0e84ea937e86bdd5e8d453a67de7a",
    "mobile/ios/fastlane/Fastfile" =>
      "f9e385b147709d9d7c4643c0abfce6b4306adbc66327d5058e8f4dcda9a34156"
  }

  # Every file a release can stop in with a message of its own.
  @stops [
    ".github/workflows/ios-release.yml",
    "mobile/ios/fastlane/Fastfile",
    "mobile/ios/scripts/release_check.sh",
    "mobile/ios/scripts/release_preflight.sh"
  ]

  describe "ios-release.yml" do
    test "runs only for a pushed ios-v tag or a manual run" do
      workflow = workflow()
      # Everything up to the next top-level key: a trigger after a blank line
      # is still a trigger.
      [_, triggers] = Regex.run(~r/^on:\n(.*?)^(?=\S)/ms, workflow)

      assert String.split(triggers, "\n", trim: true) ==
               ["  push:", "    tags:", ~s(      - "ios-v*"), "  workflow_dispatch:"]

      for word <- ~w(pull_request schedule workflow_run workflow_call branches: paths:) do
        refute workflow =~ word, "#{@workflow} names #{word}"
      end
    end

    # ios-rerun.yml reruns a failed run of the workflow named "iOS CI", and a
    # release must never be sent twice by a rerun nobody asked for.
    test "is not the workflow ios-rerun.yml reruns, and ios.yml starts on no tag" do
      assert @workflow |> read!() |> String.starts_with?("name: iOS release\n")
      refute ".github/workflows/ios-rerun.yml" |> read!() |> code() =~ "iOS release"
      refute ".github/workflows/ios.yml" |> read!() |> code() =~ "tags:"
    end

    test "grants read access only, to one release at a time, in the testflight environment" do
      workflow = workflow()

      assert workflow =~ "\npermissions:\n  contents: read\n"
      assert workflow |> String.split("permissions:") |> length() == 2
      assert workflow =~ "\nconcurrency:\n  group: ios-release\n  cancel-in-progress: false\n"
      assert workflow =~ "\n    environment: testflight\n"
      assert job_names(workflow) == ["release"]
    end

    test "uses only the checkout action, pinned as ios.yml pins it, and keeps no token" do
      uses = ~r/^\s+(?:- )?uses: (.+)$/m |> Regex.scan(read!(@workflow), capture: :all_but_first)

      assert [[checkout]] = uses
      assert checkout =~ ~r/\Aactions\/checkout@[0-9a-f]{40} # v\d/
      assert read!(".github/workflows/ios.yml") =~ "uses: #{checkout}\n"
      assert workflow() |> step!("Checkout code") =~ "persist-credentials: false"
    end

    test "runs its steps in order, the two checks before anything is installed" do
      assert workflow() |> steps() |> Enum.map(&elem(&1, 0)) == @steps
    end

    test "names a secret only as an expression in a step's env" do
      workflow = workflow()

      named =
        ~r/^.*\b(?:secrets\.|#{Enum.join(@secrets, "|")}|KEY_ID|ISSUER_ID|KEY_BASE64)\b.*$/m
        |> Regex.scan(workflow)
        |> List.flatten()
        |> Enum.reject(&(&1 =~ ~r/^            [A-Z0-9_]+(?: \\)?$|jq -n/))

      assert named != []

      for line <- named do
        assert line =~ ~r/^          [A-Z0-9_]+: \$\{\{ secrets\.[A-Z0-9_]+(?: != '')? \}\}$/,
               "#{@workflow} names a secret outside an env expression: #{String.trim(line)}"
      end

      read = ~r/secrets\.([A-Z0-9_]+)/ |> Regex.scan(workflow, capture: :all_but_first)
      assert read |> List.flatten() |> Enum.uniq() |> Enum.sort() == Enum.sort(@secrets)

      # The context whole or by index (toJSON(secrets), secrets[format(...)])
      # reads every secret without naming one.
      context = String.replace(workflow, "- name: Check the secrets\n", "")

      refute context =~ ~r/\bsecrets\b(?!\.[A-Z0-9_]+ )/i,
             "#{@workflow} reads the secrets context"
    end

    test "gives a secret's value to the two steps that need it, and to no command line" do
      steps = workflow() |> steps()

      given =
        for {name, body} <- steps, body =~ ~r/secrets\.[A-Z0-9_]+ \}\}/, do: name

      assert given == ["Write the App Store Connect key", "Run the lane"]

      for {name, body} <- steps do
        [_ | run] = String.split(body, "\n        run:", parts: 2)
        refute Enum.join(run) =~ "${{", "#{name} puts an expression in its script"
      end

      write = workflow() |> step!("Write the App Store Connect key")
      refute write =~ "--arg"
      assert write =~ "env.KEY_ID" and write =~ "env.ISSUER_ID" and write =~ "env.KEY_BASE64"
    end

    test "checks every secret it reads, by name and never by value" do
      check = workflow() |> step!("Check the secrets")

      for secret <- @secrets do
        assert check =~ "          #{secret}: ${{ secrets.#{secret} != '' }}\n"
        assert check =~ ~r/^            #{secret}(?: \\)?$/m, "the check is not given #{secret}"
      end

      assert check =~ "bash mobile/ios/scripts/release_preflight.sh"
    end

    test "checks the tag through the script, and that the commit is on main" do
      check = workflow() |> step!("Check the tag")

      assert check =~ "TAG: ${{ github.ref_type == 'tag' && github.ref_name || '' }}\n"
      assert check =~ ~s(version="$\(bash mobile/ios/scripts/release_check.sh "$TAG"\)"\n)
      assert check =~ "git merge-base --is-ancestor HEAD origin/main"
      assert check =~ "EVENT: ${{ github.event_name }}\n"
      assert check =~ "REF: ${{ github.ref }}\n"
      assert workflow() |> step!("Checkout code") =~ "fetch-depth: 0"
    end

    # A manual run can be started on a tag as well as a branch. One on a
    # release tag has a tag's name, so only the event tells it from a push.
    test "refuses a manual run from anywhere but main, a release tag included" do
      check = workflow() |> step!("Check the tag")
      [guard] = Regex.run(~r/^          if \[ "\$EVENT" .*?^          fi$/ms, check)

      for {event, ref, expected} <- [
            {"push", "refs/tags/ios-v1.2.3", 0},
            {"workflow_dispatch", "refs/heads/main", 0},
            {"workflow_dispatch", "refs/tags/ios-v1.2.3", 1},
            {"workflow_dispatch", "refs/heads/release", 1},
            {"schedule", "refs/heads/release", 1},
            {"", "", 1}
          ] do
        # The step's own env: the tag's name for a tag, and nothing otherwise.
        tag = ref |> String.split("refs/tags/") |> Enum.at(1, "")
        env = [{"EVENT", event}, {"REF", ref}, {"TAG", tag}]
        {output, status} = System.cmd("bash", ["-c", guard], env: env, stderr_to_stdout: true)

        assert status == expected, "#{inspect(event)} on #{inspect(ref)} exited #{status}"
        assert output =~ "::error::A manual run renews the signing" == (expected == 1)
      end
    end

    test "writes the key outside the checkout and removes it whatever happened" do
      workflow = workflow()
      write = step!(workflow, "Write the App Store Connect key")

      assert write =~ "umask 077\n"
      assert write =~ ~s(> "$RUNNER_TEMP/asc/api_key.json"\n)
      assert write =~ ~s(APP_STORE_CONNECT_API_KEY_PATH=$RUNNER_TEMP/asc/api_key.json)

      assert {"Remove the App Store Connect key", remove} = workflow |> steps() |> List.last()
      assert remove =~ "        if: always()\n"
      assert remove =~ ~s(run: rm -rf "$RUNNER_TEMP/asc")
    end

    test "prints no secret and keeps no file of the run" do
      workflow = workflow()

      for word <- ~w(--verbose printenv upload-artifact continue-on-error ACTIONS_STEP_DEBUG) do
        refute workflow =~ word, "#{@workflow} names #{word}"
      end

      refute workflow =~ "set -x"
      refute workflow =~ ~r/echo.*\$(KEY_ID|ISSUER_ID|KEY_BASE64|MATCH_)/
    end

    test "builds with ios.yml's Xcode and XcodeGen, on its runner" do
      workflow = workflow()
      tests = read!(".github/workflows/ios.yml")

      for name <- ~w(XCODE_VERSION XCODEGEN_VERSION XCODEGEN_SHA256) do
        assert [pin] = Regex.run(~r/^  #{name}: "[^"]+"$/m, workflow)
        assert tests =~ pin <> "\n", "ios.yml does not pin #{String.trim(pin)}"
      end

      assert workflow =~ "\n    runs-on: xcode-27\n"
      assert tests =~ "'xcode-27'"
      assert step!(workflow, "Generate the project") == step!(code(tests), "Generate the project")
      assert step!(workflow, "Install XcodeGen") =~ ~s(shasum -a 256 -c -)
    end

    test "installs fastlane from the lock file alone and runs one lane" do
      workflow = workflow()

      assert workflow =~ ~s(\n  BUNDLE_FROZEN: "true"\n)
      refute workflow =~ "gem install"
      refute workflow =~ "setup-ruby"

      assert workflow =~
               "      LANE: ${{ github.event_name == 'push' && 'beta' || 'signing' }}\n"

      assert step!(workflow, "Run the lane") =~ ~s(run: bundle exec fastlane ios "$LANE")
      assert workflow |> String.split("fastlane ios") |> length() == 2
    end
  end

  describe "the reviewed code" do
    # The tests above look for lines that must be there. None of them can see
    # a line that is added, such as one that prints a step's environment.
    for {path, digest} <- @reviewed do
      test "#{path} is the code last read against the rules for the secrets" do
        code = unquote(path) |> read!() |> code()
        actual = :sha256 |> :crypto.hash(code) |> Base.encode16(case: :lower)

        assert actual == unquote(digest), """
        The code of #{unquote(path)} changed.

        It runs beside the release's secrets. Read the change against "The
        secrets" in docs/ios-release.md: no step or lane may print, store or
        send a secret, no new step may be given one, and nothing may start
        the workflow but an ios-v tag or a manual run. Then record the new
        digest in @reviewed in #{Path.relative_to(__ENV__.file, @root)}:

            #{actual}
        """
      end
    end
  end

  describe "docs/ios-release.md" do
    test "says what to do about every message a release stops with" do
      [_, table] =
        Regex.run(~r/^## When a release fails\n(.*?)^## /ms, read!("docs/ios-release.md"))

      leads =
        @stops
        |> Enum.map_join("\n", &(&1 |> read!() |> code()))
        |> stop_messages()
        |> Enum.map(&lead/1)

      assert "The secret" in leads
      assert "The release needs Ruby 3.1 or later" in leads
      assert "Run the release lanes without --verbose" in leads

      for lead <- leads do
        assert table =~ ~s("#{lead}), "docs/ios-release.md has no row for \"#{lead}\""
      end
    end
  end

  defp read!(path), do: @root |> Path.join(path) |> File.read!()

  # A file with its comment lines left out: a word in a comment does nothing.
  defp code(text) do
    text
    |> String.split("\n")
    |> Enum.reject(&(&1 |> String.trim_leading() |> String.starts_with?("#")))
    |> Enum.join("\n")
  end

  defp workflow, do: @workflow |> read!() |> code()

  # The job's steps in order, each as its name and the rest of its text.
  defp steps(workflow) do
    [_, list] = String.split(workflow, "\n    steps:\n", parts: 2)

    ~r/^      - name: /m
    |> Regex.split(list)
    |> Enum.filter(&(&1 =~ ~r/\S/))
    |> Enum.map(&String.split(&1, "\n", parts: 2))
    |> Enum.map(fn [name, body] -> {name, body} end)
  end

  defp step!(workflow, name) do
    [step] = Regex.run(~r/- name: #{name}\n.*?(?=\n      - name: |\z)/s, workflow)
    step
  end

  defp job_names(workflow) do
    [_, jobs] = String.split(workflow, "\njobs:\n", parts: 2)
    ~r/^  ([A-Za-z0-9_-]+):\s*$/m |> Regex.scan(jobs, capture: :all_but_first) |> List.flatten()
  end

  # The text of each error annotation and each fastlane error in the code.
  defp stop_messages(code) do
    ~r/(?:::error::|user_error!\(")([^"\\]+)/
    |> Regex.scan(code, capture: :all_but_first)
    |> List.flatten()
  end

  # A message up to its first value, comma or sentence end: the words the
  # failure table quotes.
  defp lead(message) do
    message |> String.split(~r/ \$|\#\{|, |\.(?: |\z)| \(/, parts: 2) |> hd() |> String.trim()
  end
end
