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
    "mobile/android/play-service-account.json",
    "mobile/android/app/stride_service_account.json",
    "service-account.json",
    "mobile/ios/AuthKey_X.p8",
    "mobile/ios/AuthKey_X.P8",
    "mobile/ios/dist.p12",
    "mobile/ios/Dev.mobileprovision",
    "mobile/ios/fastlane/.env",
    "mobile/ios/fastlane/api_key.json",
    "mobile/ios/fastlane/report.xml",
    "mobile/ios/fastlane/README.md",
    "mobile/ios/.bundle/config",
    "mobile/ios/vendor/bundle/x",
    "mobile/ios/build/release/Stride.ipa",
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
    "mobile/ios/Gemfile",
    "mobile/ios/Gemfile.lock",
    "mobile/ios/scripts/release_check.sh",
    "mobile/ios/scripts/release_preflight.sh",
    "mobile/ios/Stride/PrivacyInfo.xcprivacy",
    "mobile/ios/StrideWidgets/PrivacyInfo.xcprivacy",
    "mobile/ios/StrideNotificationService/PrivacyInfo.xcprivacy",
    "mobile/android/settings.gradle.kts",
    "mobile/android/gradle/libs.versions.toml",
    "mobile/android/app/src/main/AndroidManifest.xml",
    "mobile/android/gradlew",
    "mobile/android/app/proguard-rules.pro",
    "mobile/android/scripts/release_check.sh",
    "mobile/android/scripts/release_preflight.sh",
    "mobile/android/gradle/wrapper/gradle-wrapper.jar",
    "mobile/android/gradle/wrapper/gradle-wrapper.properties",
    "mobile/android/build-logic/convention/build.gradle.kts",
    "mobile/android/app/src/test/screenshots/AppShellScreenshotTest.nowLight.png",
    "mobile/android/core/designsystem/src/main/res/font/geist_variable.ttf",
    "mobile/android/core/designsystem/src/main/assets/licenses/Geist-OFL.txt"
  ]

  @rule_headings [
    "Support both themes",
    "Ship all seven locales",
    "Label everything for accessibility",
    "Keep business logic out of views",
    "Regenerate after changing a source"
  ]

  @claude_files ["mobile/CLAUDE.md", "mobile/ios/CLAUDE.md", "mobile/android/CLAUDE.md"]

  # The UI flows of the phase 1 design's section 19.2, each with the test
  # ios.yml's pull request gate runs for it, in the workflow's order (W2821).
  @gate_flows [
    {"sign-in against the stub page", "SignInUITests/testSignsInThroughAStubAuthorizationPage"},
    {"approve with a Face ID match",
     "ReviewUITests/testApprovingShowsTheToastAndNextOpensTheNextReview"},
    {"approve with no Face ID match",
     "ReviewUITests/testAFaceThatDoesNotMatchLeavesTheReviewOpen"},
    {"request changes", "RequestChangesUITests/testRequestsChangesFromAReview"},
    {"the large-change guard", "LargeChangeUITests/testOffersTheWebInsteadOfApprove"},
    {"promote to Ready", "PromoteUITests/testMovesTwoTasksToReady"}
  ]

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

    # mix ios.test runs the UI suites on clones of this Mac's simulator, and
    # each CI job runs its share on UI_TEST_WORKERS clones of its own (W3015),
    # rather than one test class after another. Shard 0 runs SmokeUITests and,
    # in the gate, one test for each section 19.2 flow, on one simulator.
    test "the scheme runs StrideUITests in parallel, on a Mac and in ios.yml" do
      assert read!("mobile/ios/project.yml") =~
               ~r/^        - name: StrideUITests\n          parallelizable: true$/m

      workflow = read!(".github/workflows/ios.yml")
      assert workflow =~ ~r/^  UI_TEST_WORKERS: "2"$/m

      ui_tests = ~r/- name: XCUITest.*?\$only\n/s |> Regex.run(workflow) |> List.first()

      assert ui_tests =~ "            -parallel-testing-enabled YES \\\n"
      assert ui_tests =~ ~s(          workers="$UI_TEST_WORKERS"\n)

      assert ui_tests =~
               ~s(            only="-only-testing:StrideUITests/SmokeUITests"\n            workers=1\n)

      assert ui_tests =~ ~s(            -parallel-testing-worker-count "$workers" \\\n)
      refute workflow =~ "-parallel-testing-enabled NO"
    end

    # The design's section 19.2 names six UI flows. The pull request gate runs
    # one test for each, on the iPhone and on the iPad (W2821); the full
    # suite runs every test of their suites, with the audits.
    test "ios.yml's gate runs every section 19.2 flow on iPhone and iPad" do
      workflow = read!(".github/workflows/ios.yml")

      assert workflow =~ ~s|        device: [ "iPhone 17", "iPad (A16)" ]\n|
      assert workflow =~ ~s(echo "shards=[0]" >> "$GITHUB_OUTPUT")

      flows = gate_flows(workflow)
      assert flows =~ ~s(                only="$only -only-testing:StrideUITests/$flow"\n)

      named =
        ~r/^ +(\w+UITests\/test\w+)(?: \\|; do)$/m
        |> Regex.scan(flows, capture: :all_but_first)
        |> List.flatten()

      assert named == Enum.map(@gate_flows, &elem(&1, 1))

      assert flows =~
               ~S|grep -Eq "^    func ${flow#*/}\(\)" "mobile/ios/StrideUITests/${flow%/*}.swift"|

      skipping = skipping_ui_helpers()

      for {flow, name} <- @gate_flows do
        [suite, test] = String.split(name, "/")
        source = read!("mobile/ios/StrideUITests/#{suite}.swift")

        assert source =~ "\nfinal class #{suite}: XCTestCase {\n",
               "#{suite}.swift has no test class #{suite}"

        body = gate_test_body(source, test)
        assert body, "no UI test #{name} for the flow: #{flow}"

        refute body =~ ~r/XCTSkip|\breturn\b/,
               "#{name} can end without running the flow: #{flow}"

        # A skip in set-up, a block comment or an `#if` around the test takes
        # it out as well, and the declaration's line still reads the same.
        refute source =~ ~r/XCTSkip|\/\*|^\s*#if\b/m,
               "#{suite}.swift can skip or leave out #{test}: no XCTSkip, block comment or #if there"

        # A helper in another file can skip for the test, as
        # `launchOnIPadLyingDown` skips on a phone.
        called = Enum.filter(skipping, &String.contains?(body, &1 <> "("))
        assert called == [], "#{name} calls #{Enum.join(called, ", ")}, which can skip the test"
      end

      refute read!("mobile/ios/project.yml") =~ "skippedTests"
    end

    # An exploratory session (W2821) made each of these edits and every guard
    # still passed: a step that skips a device, a failure reported as success,
    # a suite name nothing compares, names taken away after the list is
    # built, and a trigger that no longer runs on a UI test change.
    test "nothing in ios.yml takes a flow test out of the gate" do
      workflow = read!(".github/workflows/ios.yml")
      [_, ui] = String.split(workflow, "      - name: XCUITest", parts: 2)
      [step, _] = String.split(ui, "      - name: Keep the test results\n", parts: 2)

      assert String.starts_with?(
               step,
               " (${{ env.SUITE }} ${{ matrix.shard }})\n        run: |\n"
             )

      refute step =~ "-skip-testing"
      assert step |> String.split("only=") |> length() == 4
      refute workflow =~ "continue-on-error"

      assert workflow =~ ~s(            echo "suite=gate" >> "$GITHUB_OUTPUT"\n)
      assert workflow =~ "      suite: ${{ steps.suite.outputs.suite }}\n"
      assert workflow =~ "      SUITE: ${{ needs.project.outputs.suite }}\n"

      trigger = [
        ~s(  pull_request:),
        ~s(    branches: [ "main" ]),
        ~s(    paths:),
        ~s(      - "mobile/ios/**"),
        ~s(      - "mobile/shared/**"),
        ~s(      - "priv/openapi/**"),
        ~s(      - ".github/workflows/ios.yml"),
        ~s(      - "!mobile/**/*.md"),
        ~s(  workflow_dispatch:)
      ]

      assert workflow =~ Enum.join(trigger, "\n")
    end

    # The gate waits on nothing outside the app: a test that opens Safari
    # took more than 10 seconds to see it in CI (W2814), so it stays out.
    test "the gate's large-change test opens nothing outside the app" do
      source = read!("mobile/ios/StrideUITests/LargeChangeUITests.swift")

      [_, body] =
        Regex.run(~r/func testOffersTheWebInsteadOfApprove\(\) \{\n(.*?)\n    \}\n/s, source)

      assert body =~ "assertShowsTheGuard(in: app)"
      refute body =~ ".tap()"
      refute body =~ "XCUIApplication(bundleIdentifier"
      assert source =~ ~s|XCTAssertFalse(app.buttons["review-approve"].exists|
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

  # The lines of ios.yml's XCUITest step that name the gate's flow tests:
  # shard 0's branch, inside its check for the gate suite.
  defp gate_flows(workflow) do
    [_, ui] = String.split(workflow, "      - name: XCUITest", parts: 2)
    [shard_zero, _] = String.split(ui, "          else\n", parts: 2)

    [_, gate] =
      String.split(shard_zero, ~s(            if [ "$SUITE" = "gate" ]; then\n), parts: 2)

    [flows, _] = String.split(gate, "\n            fi\n", parts: 2)
    flows
  end

  # The body of the UI test `test` in a suite's source, or nil when the suite
  # declares no such test: a declaration in a comment does not count.
  # The UI test target's helpers that can skip the test that calls them:
  # each one whose text names XCTSkip, and each one that calls such a helper.
  defp skipping_ui_helpers do
    helpers =
      @root
      |> Path.join("mobile/ios/StrideUITests/*.swift")
      |> Path.wildcard()
      |> Enum.flat_map(&ui_helpers(File.read!(&1)))

    skips = for {name, text} <- helpers, text =~ "XCTSkip", do: name
    callers_of(helpers, skips)
  end

  # Each helper with its text, up to the next method of its type.
  defp ui_helpers(source) do
    ~r/^    (?:\w+ )*func (?!test)(\w+)\(.*?(?=^    (?:\w+ )*func |\z)/ms
    |> Regex.scan(source)
    |> Enum.map(fn [text, name] -> {name, text} end)
  end

  defp callers_of(helpers, known) do
    found =
      for {name, text} <- helpers,
          name not in known,
          Enum.any?(known, &String.contains?(text, &1 <> "(")),
          do: name

    if found == [], do: known, else: callers_of(helpers, known ++ found)
  end

  defp gate_test_body(source, test) do
    case Regex.run(~r/^    func #{test}\(\)(?: throws)? \{\n(.*?)\n    \}\n/ms, source) do
      [_, body] -> body
      nil -> nil
    end
  end

  # The indented lines under one `elixir.yml` trigger event, with a leading
  # newline so a pattern can anchor on the start of a line.
  defp trigger_block(event) do
    [triggers | _] = ".github/workflows/elixir.yml" |> read!() |> String.split("\njobs:")
    [_, block] = Regex.run(~r/\n  #{event}:\n((?:    .*\n)*)/, triggers)
    "\n" <> block
  end
end
