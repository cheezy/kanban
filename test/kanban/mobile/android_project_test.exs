defmodule Kanban.Mobile.AndroidProjectTest do
  @moduledoc """
  The shape of the Android Gradle project (W2825): its 13 modules, the
  core-only rule for features, the core anchors' wording once a module has
  real types (W2826), exact version pins, the SDK levels, the
  permissions and the HTTPS-only network security config. Gradle enforces some
  of these at build time; this test catches a change without running Gradle,
  in the hook's Elixir half and in the Elixir CI workflow.
  """
  use ExUnit.Case, async: true

  @root Path.expand("../../..", __DIR__)
  @android "mobile/android"

  @modules [
    ":app",
    ":core:network",
    ":core:auth",
    ":core:data",
    ":core:designsystem",
    ":core:push",
    ":feature:now",
    ":feature:review",
    ":feature:boards",
    ":feature:agents",
    ":feature:capture",
    ":feature:settings",
    ":widget"
  ]

  # android.yml's check that the Android Gradle Plugin is pinned (W2775).
  @agp_line ~r/^agp[[:space:]]*=[[:space:]]*"([0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9]+)?)"[[:space:]]*$/m
  @exact_version ~r/\A[0-9]+(\.[0-9]+)+(-[A-Za-z0-9]+)?\z/

  defp read(path), do: @root |> Path.join(@android) |> Path.join(path) |> File.read!()

  # The lines of the workflow step named `name`, after its `- name:` line.
  defp step_block(workflow, name) do
    [block] =
      Regex.run(~r/^      - name: #{Regex.escape(name)}\n((?:        .*\n)+)/m, workflow,
        capture: :all_but_first
      )

    block
  end

  # The shared build settings of one kind of module, `ApplicationExtension` or `LibraryExtension`.
  defp emulator_setup(extension) do
    source =
      read(
        "build-logic/convention/src/main/kotlin/com/stridelikeaboss/buildlogic/StrideAndroid.kt"
      )

    [setup] =
      Regex.run(
        ~r/^internal fun #{extension}\.configureStrideAndroid\(\) \{\n(.*?)^\}/ms,
        source,
        capture: :all_but_first
      )

    setup
  end

  # A step's `uses:` line and its `with:` inputs.
  defp action_and_inputs(block) do
    [uses] = Regex.run(~r/^        uses: .*$/m, block)
    [inputs] = Regex.run(~r/^        with:\n(?:          .*\n)+/m, block)
    uses <> "\n" <> inputs
  end

  defp included_modules(settings) do
    ~r/^include\("([^"]+)"\)/m
    |> Regex.scan(settings, capture: :all_but_first)
    |> List.flatten()
  end

  defp catalog_versions(catalog) do
    [_before, versions] = String.split(catalog, "[versions]\n", parts: 2)
    [versions | _rest] = String.split(versions, "\n[", parts: 2)

    ~r/^([A-Za-z0-9_-]+)\s*=\s*"([^"]*)"/m
    |> Regex.scan(versions, capture: :all_but_first)
    |> Map.new(fn [key, value] -> {key, value} end)
  end

  # A version a library or plugin entry writes itself, in place of a
  # `version.ref`: `version = "…"`, a rich version in braces, or the last part
  # of a `"group:name:version"` string. A rich version is never exact.
  defp inline_versions(catalog) do
    [_versions, entries] = String.split(catalog, "\n[libraries]\n", parts: 2)

    [
      ~r/^([A-Za-z0-9_-]+)\s*=\s*\{.*\bversion\s*=\s*(\{[^}]*\}|"[^"]*"|'[^']*')/m,
      ~r/^([A-Za-z0-9_-]+)\s*=\s*["'][^"':]+:[^"':]+:([^"']*)["']/m
    ]
    |> Enum.flat_map(&Regex.scan(&1, entries, capture: :all_but_first))
    |> Map.new(fn [key, value] -> {key, unquoted(value)} end)
  end

  defp unquoted(value), do: value |> String.trim("\"") |> String.trim("'")

  defp inexact_versions(versions) do
    versions |> Enum.reject(fn {_key, value} -> value =~ @exact_version end) |> Map.new()
  end

  defp project_dependencies(build_file) do
    ~r/project\("([^"]+)"\)/
    |> Regex.scan(build_file, capture: :all_but_first)
    |> List.flatten()
  end

  defp permissions(manifest) do
    ~r/<uses-permission\s+android:name="([^"]+)"/
    |> Regex.scan(manifest, capture: :all_but_first)
    |> List.flatten()
  end

  # The manifest's element for one of the app's activities, its filters included.
  defp activity(manifest, name) do
    [element] =
      Regex.run(~r/<activity\s+android:name="#{Regex.escape(name)}".*?<\/activity>/s, manifest)

    element
  end

  # The part of docs/universal-links.md that says which pages open an app.
  defp universal_links_table do
    [_before, rest] =
      @root
      |> Path.join("docs/universal-links.md")
      |> File.read!()
      |> String.split("## Which links open the app\n", parts: 2)

    [table, _after] = String.split(rest, "The sign-in callback is the claimed", parts: 2)
    table
  end

  defp set_of(source, pattern) do
    [_, items] = Regex.run(pattern, source)

    ~r/"([^"]+)"/
    |> Regex.scan(items, capture: :all_but_first)
    |> List.flatten()
    |> Enum.sort()
  end

  defp cleartext_domains(config) do
    ~r/<domain[^>]*>([^<]+)<\/domain>/
    |> Regex.scan(config, capture: :all_but_first)
    |> List.flatten()
  end

  defp const(source, name) do
    [_all, value] = Regex.run(~r/const val #{name} = ([0-9.]+)f?\b/, source)
    value
  end

  describe "modules" do
    test "settings.gradle.kts includes exactly the 13 modules of the design" do
      assert included_modules(read("settings.gradle.kts")) == @modules
    end

    test "feature modules and the widget depend only on core modules" do
      for module <- @modules, module =~ ~r/\A:(feature|widget)/ do
        path = module |> String.trim_leading(":") |> String.replace(":", "/")
        dependencies = project_dependencies(read("#{path}/build.gradle.kts"))

        assert Enum.all?(dependencies, &String.starts_with?(&1, ":core:")),
               "#{module} depends on #{inspect(dependencies)}"
      end
    end

    test "project_dependencies/1 finds a non-core dependency" do
      build = ~s|dependencies {\n    implementation(project(":feature:now"))\n}|
      assert project_dependencies(build) == [":feature:now"]
    end

    test "a core module's anchor stops calling itself a placeholder once real types arrive" do
      assert stale_anchors(core_main_sources()) == []
    end

    test "stale_anchors/1 finds an anchor still waiting beside real types, and only that" do
      waiting = "/** Anchors the core:data module until its first real types arrive. */"
      anchor = "core/data/src/main/kotlin/com/stridelikeaboss/core/data/CoreData.kt"
      real = "core/data/src/main/kotlin/com/stridelikeaboss/core/data/TaskCache.kt"

      assert stale_anchors(%{"data" => %{anchor => waiting}}) == []
      assert stale_anchors(%{"data" => %{anchor => waiting, real => ""}}) == [anchor]
      assert stale_anchors(%{"data" => %{anchor => "/** Names the module. */", real => ""}}) == []
      assert stale_anchors(%{"designsystem" => %{real => ""}}) == []
    end
  end

  describe "versions" do
    test "every version in the catalog is exact, and agp is the whole line android.yml reads" do
      catalog = read("gradle/libs.versions.toml")
      versions = catalog_versions(catalog)

      assert Map.has_key?(versions, "agp")
      assert Map.has_key?(versions, "kotlin")
      assert Map.has_key?(versions, "composeBom")
      assert inexact_versions(versions) == %{}
      assert catalog |> inline_versions() |> inexact_versions() == %{}
      assert [_line, _agp | _rest] = Regex.run(@agp_line, catalog)
    end

    test "a version a library or plugin entry writes itself is held to the same rule" do
      catalog = """
      [versions]
      kept = "1.2.3"

      [libraries]
      by-ref = { group = "g", name = "a", version.ref = "kept" }
      from-bom = { group = "g", name = "b" }
      exact = { module = "g:c", version = "4.5.6" }
      plus = { module = "g:d", version = "1.+" }
      single = { module = "g:e", version = '2.+' }
      rich = { module = "g:f", version = { strictly = "[1.0,2.0)" } }
      short = "g:h:latest.release"

      [plugins]
      plugin-plus = { id = "p", version = "3.+" }
      """

      inline = inline_versions(catalog)

      assert inline |> Map.keys() |> Enum.sort() ==
               ["exact", "plugin-plus", "plus", "rich", "short", "single"]

      assert inline |> inexact_versions() |> Map.keys() |> Enum.sort() ==
               ["plugin-plus", "plus", "rich", "short", "single"]
    end

    test "a range, a plus or latest is not an exact version" do
      versions = %{"a" => "1.2.+", "b" => "[1.0,2.0)", "c" => "latest.release", "d" => "9.5.3"}
      assert versions |> inexact_versions() |> Map.keys() == ["a", "b", "c"]
    end

    test "the wrapper pins its Gradle distribution by checksum" do
      properties = read("gradle/wrapper/gradle-wrapper.properties")
      assert properties =~ ~r/^distributionSha256Sum=[0-9a-f]{64}$/m
      assert properties =~ ~r/^distributionUrl=.*gradle-[0-9.]+-bin\.zip$/m
    end
  end

  describe "Gradle properties" do
    # kspDebugKotlin failed with "Number of loaded files in snapshots differs" in
    # W2826, W2838, W2840, W2841, W2843 and W2844.
    test "KSP's incremental build is off" do
      assert read("gradle.properties") =~ ~r/^ksp\.incremental=false$/m
    end
  end

  describe "visibility" do
    test "every library module compiles in explicit API mode, so none is public by default" do
      plugin = read("build-logic/convention/src/main/kotlin/AndroidLibraryConventionPlugin.kt")
      assert plugin =~ ~r/configure<KotlinAndroidProjectExtension>\s*\{\s*explicitApi\(\)\s*\}/
    end
  end

  describe "SDK levels and tolerance" do
    setup do
      %{
        source:
          read(
            "build-logic/convention/src/main/kotlin/com/stridelikeaboss/buildlogic/StrideAndroid.kt"
          )
      }
    end

    test "the convention plugins set min SDK 28, compile and target SDK 37 and JDK 17", %{
      source: source
    } do
      assert const(source, "MIN_SDK") == "28"
      assert const(source, "COMPILE_SDK") == "37"
      assert const(source, "TARGET_SDK") == "37"
      assert source =~ "JavaVersion.VERSION_17"
    end

    test "the one Roborazzi tolerance is at most 1%", %{source: source} do
      {threshold, ""} = source |> const("ROBORAZZI_CHANGE_THRESHOLD") |> Float.parse()
      assert threshold >= 0 and threshold <= 0.01
    end

    # Skia on CI's Linux runner anti-aliases up to 2 levels in 255 from the
    # Mac's (run 48808918036); 0.02 lets that through and no visible change.
    test "the one Roborazzi colour distance is at most 0.02", %{source: source} do
      {distance, ""} = source |> const("ROBORAZZI_COLOR_DISTANCE") |> Float.parse()
      assert distance >= 0 and distance <= 0.02
    end

    # The API 37 image crashes on a runner with no graphics card (run 51319773606).
    test "the CI emulator runs API 36" do
      workflow = @root |> Path.join(".github/workflows/android.yml") |> File.read!()
      assert workflow =~ ~r/^  EMULATOR_API_LEVEL: "36"$/m
    end

    # No hook or CI step ran lint until W2859 found errors two earlier tasks left.
    test "CI's build job runs Android lint" do
      workflow = @root |> Path.join(".github/workflows/android.yml") |> File.read!()
      assert step_block(workflow, "Android lint") =~ ~r/^        run: \.\/gradlew lintDebug$/m
    end

    test "CI's build job compares the screenshots" do
      workflow = @root |> Path.join(".github/workflows/android.yml") |> File.read!()

      assert step_block(workflow, "Screenshot tests") =~
               ~r/^        run: \.\/gradlew verifyRoborazziDebug$/m
    end

    # CI's machine is in UTC already, so only this test sees the setting go there.
    test "every module's screenshots are drawn in UTC" do
      plugin = read("build-logic/convention/src/main/kotlin/RoborazziConventionPlugin.kt")
      assert plugin =~ ~s|systemProperty("user.timezone", "UTC")|
    end

    # The emulator runner can fail before the tests run, when Android's input
    # service starts after sys.boot_completed (run 48161097853), so CI tries a
    # failed first attempt once more, the same way.
    test "the CI emulator tests get one identical second attempt after a failure" do
      workflow = @root |> Path.join(".github/workflows/android.yml") |> File.read!()
      first = step_block(workflow, "Instrumented tests on an emulator")
      second = step_block(workflow, "Instrumented tests on an emulator (second attempt)")

      assert first =~ ~r/^        id: emulator$/m
      assert first =~ ~r/^        continue-on-error: true$/m
      refute first =~ ~r/^        if:/m

      assert second =~ ~r/^        if: steps\.emulator\.outcome == 'failure'$/m
      refute second =~ "continue-on-error"

      assert action_and_inputs(first) == action_and_inputs(second)

      assert action_and_inputs(first) =~
               "script: ./emulator_tests.sh ${{ needs.project.outputs.suite }} " <>
                 "${{ needs.project.outputs.tests }}\n"
    end

    # The audit is a local gate, mobile/android/audit.sh (W2862).
    test "the CI emulator tests leave the accessibility audit out by its annotation" do
      workflow = @root |> Path.join(".github/workflows/android.yml") |> File.read!()

      assert step_block(workflow, "Pick the suite") =~
               "$argument.notAnnotation=com.stridelikeaboss.app.LocalGate "

      audit = read("app/src/androidTest/kotlin/com/stridelikeaboss/app/AccessibilityAuditTest.kt")
      assert audit =~ ~r/^@LocalGate$/m
    end

    test "the app's emulator tests run with animations off" do
      assert emulator_setup("ApplicationExtension") =~ "animationsDisabled = true"
    end

    test "each library's emulator tests run with animations off" do
      assert emulator_setup("LibraryExtension") =~ "animationsDisabled = true"
    end

    test "the accessibility audit fails when animations are on" do
      audit = read("app/src/androidTest/kotlin/com/stridelikeaboss/app/AccessibilityAuditTest.kt")

      assert audit =~ "Settings.Global.ANIMATOR_DURATION_SCALE, 1f)"
      assert audit =~ ~r/assertEquals\("animations are off[^"]*", 0f, scale\)/
    end
  end

  describe "manifest and network security" do
    test "the app asks for the internet and network state permissions only" do
      manifest = read("app/src/main/AndroidManifest.xml")

      assert manifest |> permissions() |> Enum.sort() ==
               ["android.permission.ACCESS_NETWORK_STATE", "android.permission.INTERNET"]

      assert manifest =~ ~s|android:networkSecurityConfig="@xml/network_security_config"|
      assert manifest =~ ~s|android:allowBackup="false"|
    end

    test "release builds allow HTTPS only" do
      config = read("app/src/main/res/xml/network_security_config.xml")
      assert config =~ ~s|<base-config cleartextTrafficPermitted="false">|
      refute config =~ "domain-config"
    end

    test "debug builds allow cleartext to a local server only" do
      config = read("app/src/debug/res/xml/network_security_config.xml")
      assert config =~ ~s|<base-config cleartextTrafficPermitted="false">|

      assert config |> cleartext_domains() |> Enum.sort() == [
               "10.0.2.2",
               "127.0.0.1",
               "localhost"
             ]
    end
  end

  # W2966: the OAuth callback is a verified App Link in every build, and the
  # private-use scheme is registered in the debug build only. ReleaseManifestTest
  # checks the merged release manifest; this checks the sources without Gradle.
  @verified_filter ~r/<intent-filter\b[^>]*android:autoVerify="true"[^>]*>.*?<\/intent-filter>/s

  describe "OAuth callback" do
    test "the main manifest's callback filter is autoVerify on the HTTPS host and exact path" do
      manifest = read("app/src/main/AndroidManifest.xml")

      callback_activity = activity(manifest, ".auth.OAuthCallbackActivity")

      assert [[filter]] = Regex.scan(@verified_filter, callback_activity),
             "OAuthCallbackActivity has exactly one verified filter"

      assert filter =~ ~s|android:scheme="https"|
      assert filter =~ ~s|android:host="www.stridelikeaboss.com"|
      assert filter =~ ~s|android:path="/oauth/callback"|
      refute filter =~ ~r/android:path(Prefix|Pattern|AdvancedPattern|Suffix)=/
    end

    # W2856: docs/universal-links.md lists the pages that open an app, which the
    # Apple file claims too. An id there is `:id`; here it is the pattern the
    # manifest uses for one.
    test "the verified filters claim the pages docs/universal-links.md lists" do
      manifest = read("app/src/main/AndroidManifest.xml")

      claimed =
        for [filter] <- Regex.scan(@verified_filter, manifest),
            [path] <-
              Regex.scan(~r/android:path(?:Pattern|AdvancedPattern)?="([^"]+)"/, filter,
                capture: :all_but_first
              ),
            do: String.replace(path, [".*", "[1-9][0-9]*"], ":id")

      listed =
        ~r/^\| [^|]+ \| `(\/[^`]*)` \|$/m
        |> Regex.scan(universal_links_table(), capture: :all_but_first)
        |> List.flatten()
        |> Enum.map(&String.replace(&1, ~r/:[a-z_]+/, ":id"))

      assert length(listed) == 7
      assert Enum.sort(claimed) == Enum.sort(listed)
    end

    test "the main manifest has no verified filter but the callback's and the links'" do
      manifest = read("app/src/main/AndroidManifest.xml")

      link_activity = activity(manifest, ".route.LinkActivity")

      assert [[_filter]] = Regex.scan(@verified_filter, link_activity)
      assert length(Regex.scan(@verified_filter, manifest)) == 2
    end

    test "the Kotlin and Gradle local-host lists match the debug cleartext domains" do
      domains =
        "app/src/debug/res/xml/network_security_config.xml"
        |> read()
        |> cleartext_domains()
        |> Enum.sort()

      server_config =
        read("core/auth/src/main/kotlin/com/stridelikeaboss/core/auth/ServerConfig.kt")

      gradle = read("app/build.gradle.kts")

      assert set_of(server_config, ~r/LOCAL_HOSTS: Set<String> = setOf\(([^)]*)\)/) == domains
      assert set_of(gradle, ~r/val localHosts = setOf\(([^)]*)\)/) == domains
    end

    test "the custom scheme is registered in the debug manifest only" do
      scheme = ~s|android:scheme="com.stridelikeaboss.app"|

      refute read("app/src/main/AndroidManifest.xml") =~ scheme
      assert read("app/src/debug/AndroidManifest.xml") =~ scheme
      refute [@root, @android, "app/src/release"] |> Path.join() |> File.exists?()
    end

    # W2829: AppAuth only picks the browser. Its redirect activities would
    # register the scheme a build names in appAuthRedirectScheme, so the app
    # removes both and no build file names one.
    test "AppAuth's activities are removed from the main manifest" do
      removed =
        ~r/<activity\s+android:name="(net\.openid\.appauth\.[A-Za-z]+)"[^>]*tools:node="remove"/
        |> Regex.scan(read("app/src/main/AndroidManifest.xml"), capture: :all_but_first)
        |> List.flatten()
        |> Enum.sort()

      assert removed == [
               "net.openid.appauth.AuthorizationManagementActivity",
               "net.openid.appauth.RedirectUriReceiverActivity"
             ]
    end

    test "no build file sets AppAuth's redirect scheme" do
      build_logic = Enum.filter(kotlin_sources(), &String.starts_with?(&1, "build-logic/"))

      setters =
        for path <- gradle_scripts() ++ build_logic,
            read(path) =~ "appAuthRedirectScheme",
            do: path

      assert setters == []
    end

    # W2829: a release build has no stub sign-in. Main only declares that one
    # may be bound; the stub and the module that provides it are debug sources.
    test "the stub sign-in is named in debug sources only" do
      naming = for path <- kotlin_sources(), read(path) =~ ~r/\bStubSignIn\b/, do: path

      assert Enum.sort(naming) == [
               "app/src/debug/kotlin/com/stridelikeaboss/app/signin/DebugSignInModule.kt",
               "app/src/debug/kotlin/com/stridelikeaboss/app/signin/StubSignIn.kt"
             ]
    end

    # W2833 adds the shell's stub, which the same debug module binds; W2836
    # Now's decisions and W2837 its cards' actions; W2846 the boards; W2854 the
    # notifications prompt; W2856 the check of a tapped page; W2862 a task;
    # W2864 the approval's server and its prompt.
    for source <- [
          "StubApprovalSource",
          "StubApprovalSigning",
          "StubPageCheckSource",
          "StubSignInSource",
          "StubShellSource",
          "StubDecisionSource",
          "StubTaskActionSource",
          "StubBoardSource",
          "StubTaskSource",
          "StubNotifySource",
          "StubSettingsSource"
        ] do
      @source source

      test "outside debug and test sources nothing provides or builds a #{source}" do
        providing =
          for path <- kotlin_sources(),
              not String.match?(path, ~r{/src/(debug|test|androidTest|testFixtures)/}),
              path |> read() |> without_stub_source_declarations(@source) =~ @source,
              do: path

        assert providing == []
      end
    end

    for value <- [
          "https://www.stridelikeaboss.com/oauth/callback",
          "com.stridelikeaboss.app:/oauth/callback",
          "stride-android"
        ] do
      @value value

      test "the Kotlin tests check #{value}, which the API contract lists" do
        contract = @root |> Path.join("mobile/shared/openapi.json") |> File.read!()

        tests =
          read("core/auth/src/test/kotlin/com/stridelikeaboss/core/auth/OAuthRedirectTest.kt")

        assert contract =~ ~s|"#{@value}"|
        assert tests =~ ~s|"#{@value}"|
      end
    end
  end

  describe "the generated API client (W2826)" do
    test "only core:network names the generated client's APIs and infrastructure" do
      outside =
        for path <- kotlin_sources(),
            not String.starts_with?(path, "core/network/"),
            read(path) =~ ~r/core\.network\.generated\.(apis|infrastructure)\b/,
            do: path

      assert outside == []
    end

    test "the fake and its fixtures are in core:network's debug variant only" do
      fakes =
        for path <- kotlin_sources(),
            Path.basename(path) in ["FixtureStrideApi.kt", "SharedFixtures.kt"],
            do: path

      assert Enum.all?(fakes, &String.starts_with?(&1, "core/network/src/debug/"))
      assert length(fakes) == 2

      build = read("core/network/build.gradle.kts")

      assert [_one] = Regex.scan(~r/addStaticSourceDirectory\(sharedFixtures/, build)

      assert build =~
               ~r/onVariants\(selector\(\)\.withBuildType\("debug"\)\)[^}]*addStaticSourceDirectory\(sharedFixtures/
    end
  end

  describe "the live channel's socket library (W2835)" do
    @phoenix_socket "core/network/src/main/kotlin/com/stridelikeaboss/core/network/live/PhoenixSocket.kt"

    test "only PhoenixSocket names JavaPhoenixClient" do
      naming =
        for path <- kotlin_sources(),
            read(path) =~ ~r/\borg\.phoenixframework\b/,
            do: path

      assert naming == [@phoenix_socket]
    end

    test "only core:network takes JavaPhoenixClient" do
      taking =
        for path <- gradle_scripts(),
            read(path) =~ ~r/\blibs\.javaphoenixclient\b/,
            do: path

      assert taking == ["core/network/build.gradle.kts"]
    end

    test "core:network takes JavaPhoenixClient as an implementation dependency" do
      assert read("core/network/build.gradle.kts") =~
               ~r/^\s*implementation\(libs\.javaphoenixclient\)/m
    end

    test "core:network puts JavaPhoenixClient in no API configuration" do
      refute read("core/network/build.gradle.kts") =~
               ~r/\b(api|compileOnlyApi)\(libs\.javaphoenixclient\)/
    end
  end

  describe "the request bodies' JSON (W2854)" do
    test "only StrideJson names the generated client's own Json" do
      naming =
        for path <- kotlin_sources(),
            read(path) =~ ~r/\bgenerated\.infrastructure\.Serializer\b/,
            do: path

      assert naming == [
               "core/network/src/main/kotlin/com/stridelikeaboss/core/network/StrideJson.kt"
             ]
    end
  end

  describe "Firebase (W2854)" do
    @firebase_values "build-logic/convention/src/main/kotlin/com/stridelikeaboss/buildlogic/StrideFirebase.kt"

    test "only core:push imports Firebase" do
      importing =
        for path <- kotlin_sources(),
            not String.starts_with?(path, "core/push/"),
            read(path) =~ ~r/^import com\.google\.firebase\b/m,
            do: path

      assert importing == []
    end

    test "only core:push takes Firebase" do
      taking = for path <- gradle_scripts(), read(path) =~ ~r/\blibs\.firebase\b/, do: path

      assert taking == ["core/push/build.gradle.kts"]
    end

    test "no Firebase file or plugin is in the repository" do
      files =
        for pattern <- [
              "google-services.json",
              "*/google-services.json",
              "*/src/*/google-services.json"
            ],
            path <- @root |> Path.join(@android) |> Path.join(pattern) |> Path.wildcard(),
            do: path

      naming = for path <- gradle_scripts(), read(path) =~ "google-services", do: path

      assert files ++ naming == []
      refute read("gradle/libs.versions.toml") =~ "google-services"
    end

    test "the release build takes the release values and the debug build its own" do
      source = read(@firebase_values)

      assert source =~ ~s|val debug = project.firebaseValues("debug")|
      assert source =~ ~s|val release = project.firebaseValues("release")|
      assert source =~ ~s|mapOf("debug" to debug, "release" to release)|
    end

    test "the build refuses one Firebase project for both build types" do
      assert read(@firebase_values) =~
               ~r/if \(debug\.projectId\.isNotEmpty\(\) && debug\.projectId == release\.projectId\) \{\s+throw GradleException/
    end

    # The sender id is what a push token is issued for, so a release given its
    # own project id beside the debug project's sender id is refused too.
    test "the build refuses one Firebase sender for both build types" do
      assert read(@firebase_values) =~
               ~r/if \(debug\.senderId\.isNotEmpty\(\) && debug\.senderId == release\.senderId\) \{\s+throw GradleException/
    end

    test "Firebase starts only from the values the build was given" do
      assert read("app/src/main/AndroidManifest.xml") =~
               ~r/<provider\s+android:name="com\.google\.firebase\.provider\.FirebaseInitProvider"[^>]*tools:node="remove"/
    end
  end

  # The anchors (Core<Name>.kt in a core module's src/main) that still say they
  # wait for the module's first real types while another main source sits
  # beside them. `modules` maps each core module's folder name to its main
  # Kotlin sources, path to text.
  defp stale_anchors(modules) do
    for {module, sources} <- modules,
        {path, text} <- sources,
        Path.basename(path) == "Core#{Macro.camelize(module)}.kt",
        map_size(sources) > 1,
        text =~ "until its first real types arrive",
        do: path
  end

  defp core_main_sources do
    kotlin_sources()
    |> Enum.filter(&String.match?(&1, ~r{\Acore/[^/]+/src/main/}))
    |> Enum.group_by(&core_module/1)
    |> Map.new(fn {module, paths} -> {module, Map.new(paths, &with_text/1)} end)
  end

  # A source with the three mentions main may make of a stub source taken out:
  # its declaration, the @BindsOptionalOf function, which has no body, and an
  # Optional of it. Any mention left provides, builds or implements one.
  defp without_stub_source_declarations(source, name) do
    [
      ~r/fun interface #{name} \{/,
      ~r/@BindsOptionalOf\s+abstract fun \w+\(\): #{name}$/m,
      ~r/\bOptional<#{name}>/
    ]
    |> Enum.reduce(source, &Regex.replace(&1, &2, ""))
  end

  defp core_module(path), do: path |> Path.split() |> Enum.at(1)

  defp with_text(path), do: {path, read(path)}

  # Every Kotlin source under mobile/android, relative to it, without build output.
  # Only a module's src folder is walked (app/src, core/auth/src): the build
  # folders hold thousands of folders, and walking them timed out in a full
  # suite run (W2831).
  defp kotlin_sources do
    base = Path.join(@root, @android)

    for pattern <- ["*/src/**/*.kt", "*/*/src/**/*.kt"],
        path <- base |> Path.join(pattern) |> Path.wildcard(),
        relative = Path.relative_to(path, base),
        not String.contains?("/" <> relative, "/build/"),
        do: relative
  end

  # Every Gradle script sits at most two folders down (core/auth,
  # build-logic/convention). A `**` pattern walked the build folders too and
  # timed out in full suite runs, as kotlin_sources/0's did.
  defp gradle_scripts do
    base = Path.join(@root, @android)

    for pattern <- ["*.gradle.kts", "*/*.gradle.kts", "*/*/*.gradle.kts"],
        path <- base |> Path.join(pattern) |> Path.wildcard(),
        do: Path.relative_to(path, base)
  end
end
