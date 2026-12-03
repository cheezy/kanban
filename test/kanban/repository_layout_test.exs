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

    # mix ios.test runs the UI suites on clones of this Mac's simulator, and
    # each CI job runs its share on UI_TEST_WORKERS clones of its own (W3015),
    # rather than one test class after another. Shard 0 runs one class,
    # SmokeUITests, so it keeps to one simulator.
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

  # The indented lines under one `elixir.yml` trigger event, with a leading
  # newline so a pattern can anchor on the start of a line.
  defp trigger_block(event) do
    [triggers | _] = ".github/workflows/elixir.yml" |> read!() |> String.split("\njobs:")
    [_, block] = Regex.run(~r/\n  #{event}:\n((?:    .*\n)*)/, triggers)
    "\n" <> block
  end
end
