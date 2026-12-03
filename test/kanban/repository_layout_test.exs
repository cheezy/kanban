defmodule Kanban.RepositoryLayoutTest do
  @moduledoc """
  Guards the repository layout for the native apps (W2774,
  `docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md` section 14).

  The Phoenix app stays at the root and the apps live in `mobile/`. These tests
  pin the ignore rules that keep build output and signing material out of git,
  the Docker and CI exclusions for `mobile/`, and the agreement between
  `AGENTS.md` and the `mobile/` instruction files.

  Ignore rules are checked with `git check-ignore --no-index` on paths that
  need not exist, under both `core.ignorecase` settings: macOS checkouts ignore
  case and Linux CI does not, and an unanchored rule such as `stride/` once
  swallowed the iOS source folder `mobile/ios/Stride/` on macOS only.
  """
  use ExUnit.Case, async: true

  @root Path.expand("../..", __DIR__)

  @ignored [
    "node_modules/x",
    "package.json",
    "assets/node_modules/x",
    "tools/dark-mode-audit/node_modules/x",
    "tools/dark-mode-audit/package.json",
    "mobile/android/local.properties",
    "mobile/android/keystore.properties",
    "mobile/android/app/upload.jks",
    "mobile/android/app/upload.JKS",
    "mobile/android/app/release.keystore",
    "mobile/ios/AuthKey_X.p8",
    "mobile/ios/AuthKey_X.P8",
    "mobile/ios/dist.p12",
    "mobile/ios/Dev.mobileprovision",
    "mobile/ios/fastlane/.env",
    "mobile/ios/fastlane/api_key.json",
    "mobile/ios/Stride.xcodeproj/project.pbxproj",
    "mobile/ios/build/x",
    "mobile/ios/DerivedData/x",
    "mobile/ios/StrideKit/.build/x",
    "mobile/ios/StrideKit/.swiftpm/x",
    "mobile/ios/Test.xcresult/x",
    "mobile/ios/Stride.ipa",
    "mobile/android/build/x",
    "mobile/android/app/build/x",
    "mobile/android/.gradle/x",
    "mobile/android/app/release/app-release.aab",
    "mobile/shared/tokens/TOKENS"
  ]

  @committable [
    "mobile/CLAUDE.md",
    "mobile/ios/CLAUDE.md",
    "mobile/android/CLAUDE.md",
    "mobile/shared/README.md",
    "mobile/shared/tokens/README.md",
    "mobile/shared/tokens/tokens.json",
    "mobile/shared/strings/de.json",
    "mobile/shared/fixtures/getMe.json",
    "mobile/shared/openapi.json",
    "mobile/package.json",
    "mobile/ios/project.yml",
    "mobile/ios/Stride/App/StrideApp.swift",
    "mobile/ios/Stride/DesignSystem/Tokens/Colors.swift",
    "mobile/ios/Stride/Features/Build/BuildView.swift",
    "mobile/ios/Stride/Info.plist",
    "mobile/ios/Stride/Stride.entitlements",
    "mobile/ios/Stride/Resources/Fonts/Geist-Variable.ttf",
    "mobile/ios/Package.resolved",
    "mobile/ios/StrideKit/Package.swift",
    "mobile/ios/StrideKit/Sources/StrideKit/openapi.json",
    "mobile/ios/StrideTests/SmokeTests.swift",
    "mobile/ios/StrideWidgets/StrideWidgets.entitlements",
    "mobile/ios/fastlane/Fastfile",
    "mobile/android/settings.gradle.kts",
    "mobile/android/gradle/libs.versions.toml",
    "mobile/android/app/src/main/AndroidManifest.xml"
  ]

  @rule_headings [
    "Support both themes",
    "Ship all seven locales",
    "Label everything for accessibility",
    "Keep business logic out of views",
    "Regenerate after changing a source"
  ]

  @claude_files ["mobile/CLAUDE.md", "mobile/ios/CLAUDE.md", "mobile/android/CLAUDE.md"]

  defp ignored?(path, ignorecase) do
    {_out, status} =
      System.cmd(
        "git",
        ["-c", "core.ignorecase=#{ignorecase}", "check-ignore", "-q", "--no-index", path],
        cd: @root,
        stderr_to_stdout: true
      )

    case status do
      0 -> true
      1 -> false
      other -> flunk("git check-ignore exited #{other} for #{path}")
    end
  end

  defp read!(path), do: @root |> Path.join(path) |> File.read!()

  describe ".gitignore" do
    for ignorecase <- [true, false] do
      test "ignores build output and signing material with core.ignorecase=#{ignorecase}" do
        wrongly_committable = Enum.reject(@ignored, &ignored?(&1, unquote(ignorecase)))
        assert wrongly_committable == []
      end

      test "keeps app sources and instruction files committable with core.ignorecase=#{ignorecase}" do
        wrongly_ignored = Enum.filter(@committable, &ignored?(&1, unquote(ignorecase)))
        assert wrongly_ignored == []
      end
    end
  end

  describe "build and CI exclusions" do
    test ".dockerignore keeps mobile/ out of the Docker build context" do
      lines = ".dockerignore" |> read!() |> String.split("\n") |> Enum.map(&String.trim/1)
      assert "/mobile/" in lines
    end

    test "elixir.yml skips pull requests that change only mobile/" do
      assert trigger_block("pull_request") =~ ~r/\n    paths-ignore: \[ "mobile\/\*\*" \]\n/,
             "pull_request trigger has no paths-ignore for mobile/**"
    end

    # A recreated release branch points at a commit already on main, so GitHub
    # sees no new files and a path filter would skip the production deploy.
    test "elixir.yml filters no paths on push, so a recreated release branch still deploys" do
      refute trigger_block("push") =~ ~r/\n    paths(-ignore)?:/,
             "push trigger has a path filter; a recreated release branch would not deploy"
    end
  end

  describe "agent instructions" do
    test "AGENTS.md names every mobile instruction file, and each exists" do
      agents = read!("AGENTS.md")

      for path <- @claude_files do
        assert agents =~ "`#{path}`", "AGENTS.md does not name #{path}"
        assert @root |> Path.join(path) |> File.regular?(), "#{path} is missing"
      end
    end

    test "every mobile instruction file carries the five app rules" do
      for path <- @claude_files, heading <- @rule_headings do
        assert read!(path) =~ "**#{heading}.**", "#{path} lacks the rule: #{heading}"
      end
    end
  end

  # The Xcode project of the iOS app (W2782). Swift tests cover what it builds;
  # these cover what must stay true of the committed files.
  describe "iOS project" do
    test "no Xcode project is committed" do
      {tracked, 0} = System.cmd("git", ["ls-files", "mobile/ios"], cd: @root)

      refute tracked =~ ".xcodeproj/"
    end

    test "project.yml holds no signing team, profile or certificate" do
      refute read!("mobile/ios/project.yml") =~
               ~r/^\s*["']?(DEVELOPMENT_TEAM|DevelopmentTeam|PROVISIONING_PROFILE\w*|CODE_SIGN_IDENTITY)\b.*:/m
    end

    # ios.yml names these in -only-testing, which fails for a target the scheme
    # does not test.
    test "the Stride scheme tests every target ios.yml names" do
      [_, targets] =
        Regex.run(
          ~r/^schemes:\n.*?^    test:\n.*?^      targets:\n((?:        - .+\n)+)/ms,
          read!("mobile/ios/project.yml")
        )

      listed =
        ~r/^        - (?:name: )?(.+)$/m
        |> Regex.scan(targets, capture: :all_but_first)
        |> List.flatten()

      assert Enum.sort(listed) == [
               "StrideTests",
               "StrideUITests",
               "package: StrideKit/StrideKitTests"
             ]
    end

    # mix ios.test runs the UI suites on clones of this Mac's simulator; a CI
    # runner keeps to one simulator, as its shards assume.
    test "the scheme runs StrideUITests in parallel, and ios.yml turns it off" do
      assert read!("mobile/ios/project.yml") =~
               ~r/^        - name: StrideUITests\n          parallelizable: true$/m

      ui_tests =
        ~r/- name: XCUITest.*?\$only\n/s
        |> Regex.run(read!(".github/workflows/ios.yml"))
        |> List.first()

      assert ui_tests =~ "-parallel-testing-enabled NO"
    end

    test "the bundled fonts match the hashes in their README" do
      directory = "mobile/ios/Stride/Resources/Fonts"
      readme = read!("#{directory}/README.md")

      rows =
        Regex.scan(~r/^\| `([^`]+)` \|.*\| `([0-9a-f]{64})` \|$/m, readme,
          capture: :all_but_first
        )

      assert rows |> Enum.map(&hd/1) |> Enum.sort() ==
               @root
               |> Path.join(directory)
               |> File.ls!()
               |> Enum.reject(&(&1 == "README.md" or String.starts_with?(&1, ".")))
               |> Enum.sort()

      for [file, sha256] <- rows do
        hash = :crypto.hash(:sha256, read!("#{directory}/#{file}"))
        assert Base.encode16(hash, case: :lower) == sha256, "#{file} does not match its hash"
      end
    end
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
    test "ios.yml runs the tests of the app and of the StrideKit package" do
      [step] =
        ~r/- name: Swift Testing\n.*?(?=\n      - name: |\z)/s
        |> Regex.run(read!(".github/workflows/ios.yml"))

      for target <- ["StrideTests", "StrideKitTests"] do
        assert step =~ ~r/-only-testing:#{target}( |$)/m, "ios.yml does not run #{target}"
      end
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
               "if [ \"$SUITE\" = \"full\" ]; then expected=$((2 * UI_TEST_SHARDS)); else expected=2; fi"

      dealt = Enum.flat_map(1..shards, &ui_test_shard(&1, shards))

      suites =
        @root
        |> Path.join("mobile/ios/StrideUITests/*UITests.swift")
        |> Path.wildcard()
        |> Enum.map(&Path.basename(&1, ".swift"))

      assert Enum.sort(dealt) == Enum.sort(suites)
      assert Enum.all?(1..shards, &(ui_test_shard(&1, shards) != []))
    end

    # The pull request gate runs only what answers the same on every Xcode:
    # the audits judged differently on CI's Xcode 26.6 than on this
    # repository's Macs, so the full UI suite with its audits runs nightly
    # instead, and on a Mac with mix ios.test --audits (docs/ios-ci.md).
    test "ios.yml gates a change on the smoke UI suite and runs every suite nightly" do
      workflow = read!(".github/workflows/ios.yml")

      assert workflow =~ ~r/^  schedule:\n    - cron: "[^"]+"$/m

      assert workflow =~
               ~r/^      suite:\n(?:        .*\n)*        options: \[ "gate", "full" \]\n        default: "gate"$/m

      [_, pick] = String.split(workflow, "      - name: Pick the suite\n", parts: 2)
      assert pick =~ ~s(if [ "$EVENT" = "schedule" ] || [ "$SUITE" = "full" ]; then)
      assert pick =~ ~s(echo "shards=[0]" >> "$GITHUB_OUTPUT")

      [_, ui] = String.split(workflow, "      - name: XCUITest", parts: 2)

      assert ui =~
               ~s(if [ "$SUITE" = "gate" ]; then\n            only="-only-testing:StrideUITests/SmokeUITests")

      # The full suite hands the UI test runner STRIDE_AUDITS=1, so every
      # audit runs nightly while a Mac's per-task run leaves them off.
      [_, full] = String.split(ui, "          else\n", parts: 2)
      [full, _] = String.split(full, "          fi\n", parts: 2)
      assert full =~ ~r/^            export TEST_RUNNER_STRIDE_AUDITS=1$/m

      assert workflow =~
               "      - name: Swift Testing\n        if: matrix.device == 'iPhone 17' && matrix.shard <= 1\n"

      assert workflow =~ "      - name: Snapshot tests\n        if: matrix.shard <= 1\n"
    end

    # The gate's UI check must not audit: an audit is what CI's Xcode judged
    # differently. Every other suite audits nightly, and here with --audits.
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

  # The indented lines under one `elixir.yml` trigger event, with a leading
  # newline so a pattern can anchor on the start of a line.
  defp trigger_block(event) do
    [triggers | _] = ".github/workflows/elixir.yml" |> read!() |> String.split("\njobs:")
    [_, block] = Regex.run(~r/\n  #{event}:\n((?:    .*\n)*)/, triggers)
    "\n" <> block
  end

  # The quoted list items under one trigger event, which are its `paths`.
  defp trigger_paths(workflow, event) do
    [triggers | _] = String.split(workflow, "\njobs:")
    [_, block] = Regex.run(~r/\n  #{event}:\n((?:    .*\n)*)/, triggers)
    ~r/^      - "([^"]+)"$/m |> Regex.scan(block, capture: :all_but_first) |> List.flatten()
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
end
