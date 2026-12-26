defmodule Mix.Android.Lessons do
  @moduledoc """
  Checks the Android app's Kotlin and Gradle files, and the Elixir tests of
  the mobile generators, against the lessons the `stride-android` skills
  record, so a rule that a review, a CI run or the iOS app once paid for is
  caught in seconds instead, before Gradle starts. `Mix.Lessons` is the engine;
  this module holds the Android lessons and the folders they apply to.

  By default only the lines a branch adds are checked: the `.kt` and
  `.gradle.kts` lines that differ from `main` under `mobile/android`, the
  `_test.exs` lines that differ under `test/kanban/mobile`,
  `test/mix/tasks/mobile` and `test/mix/tasks/android`, and every line of an
  untracked one. A line that must break a lesson says why in a
  `// lesson-ok: <reason>` comment (`# lesson-ok: <reason>` in Elixir), on the
  line itself or on the line above. Build output (`build/`, `.gradle/`,
  `.kotlin/`) is never checked, and comment lines are not checked.
  """

  @behaviour Mix.Lessons

  import Mix.Lessons, only: [block_rule: 5, file_rule: 5, rule: 5, rule: 6]

  alias Mix.Android.BehaviourMatrix
  alias Mix.Android.BorderPadding
  alias Mix.Android.ContractRow
  alias Mix.Android.DocLength
  alias Mix.Android.LoopValues
  alias Mix.Android.SavedState
  alias Mix.Android.ScreenshotCoverage
  alias Mix.Android.SessionEnd
  alias Mix.Android.StaleStatement
  alias Mix.Android.UnshotState
  alias Mix.Android.UnusedImport
  alias Mix.Android.UnusedPublic

  @android "mobile/android/"

  # The Elixir tests an Android task writes: the mobile generators' tests, the
  # mix tasks' tests and this check's own.
  @generator_tests ["test/kanban/mobile/", "test/mix/tasks/mobile/", "test/mix/tasks/android/"]

  # An assertion inside a loop, from the loop's line to the assertion: a `for`
  # (its generators on one line or several) or an `Enum.each` that opens a
  # block, then lines up to the first `assert` or `refute` before the block's
  # own `end`, with no `test` or `describe` between (a module-level `for`
  # around `test` generates tests); or either loop with its assertion on the
  # same line.
  @looped_assert ~r/^([ \t]+)(?:for\b(?:.*,[ \t]*\n)*.*\bdo|.*\bEnum\.each\(.*->)[ \t]*(?:#.*)?\n(?:(?!\1end\b)(?![ \t]*(?:test|describe)\b).*\n)*?[ \t]*(?:assert|refute)\w*\b|^[ \t]+(?:for\b.*\bdo:|.*\bEnum\.each\(.*(?:->|&))[ \t]*(?:assert|refute)\w*\b/m

  # A module's main code: src/main and the variant source sets beside it
  # (src/debug, src/release), which ship in that variant's build. The test
  # source sets (src/test, src/androidTest, src/testFixtures and their
  # variants) are not main code.
  @main_source_set "/src/(?!test|androidTest)[^/]+/"

  # Main code that draws: the app module, the feature modules and the widget.
  @ui_modules ~r{^(app|widget|feature/[^/]+)#{@main_source_set}}
  @design_system ~r{^core/designsystem#{@main_source_set}}
  @core ~r{^core/[^/]+#{@main_source_set}}
  @tests ~r{/src/(test|androidTest)/}
  @test_fixtures ~r{/src/testFixtures/}
  @build_logic ~r{^build-logic/}

  @main [:ui, :design_system, :core]

  # A file that draws: it declares or calls a composable.
  @composable ~r/@Composable/

  # A generated text style changed in place: a size, weight, line height or
  # letter spacing the board draws belongs in the generated styles.
  @text_style_copy ~r/\b(?:MaterialTheme\.typography|StrideTextStyles)\.\w+\.copy\([^)]*\b(?:fontSize|fontWeight|letterSpacing|lineHeight)\s*=/

  # A branch (`if (…)`, `else`, a `when` arm) that picks a string resource by
  # name: the model, not the view, decides which sentence a state reads as.
  @sentence_choice ~r/(?:\bif\s*\(.*\)\s*|\belse\s+|->\s*)(?:(?:plural)?[sS]tringResource\(\s*)?R\.(?:string|plurals)\./

  # `enabled = ` with a comparison, a negation, a logical operator or a
  # predicate call: the model gives the screen the Boolean.
  @enabled_decision ~r/\benabled\s*=\s*[^,)\n]*?(?:==|!=|&&|\|\||(?<![\w.!])!(?!=)|\.is[A-Z]\w*\b|\.(?:isNotEmpty|isEmpty|isNotBlank|isBlank|any|none|all)\b|[<>]=?\s*\d)/

  # A string built in the view: a template, a format call or a formatter. A
  # test tag or a list key may build its own string.
  @view_formatting ~r/^(?!.*\b(?:testTag|key|contentType)\b).*(?:"[^"]*\$\{?[A-Za-z_]|\bString\.format\(|"\s*\.format\(|\b(?:DecimalFormat|NumberFormat|SimpleDateFormat|DateTimeFormatter|DateFormat|DateUtils)\b|\.toString\(\)\s*\+)/

  # A doc comment line that opens a list item: a doc gives its purpose and one
  # rule.
  @doc_list ~r/^\s*\*\s+(?:[-+•]|\d+[.)])\s/u

  # A doc comment line that counts the things a screen or model holds in words:
  # the count goes stale when the code changes and the doc does not.
  @doc_count ~r/^\s*(?:\/\*\*|\*)\s.*\b(?:two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)\s+(?:\w+\s+)?(?:rows|items|cards|lines|pills|columns|buttons|steps|states|sides|chips|sections|tabs|switches|events|updates|decisions|kinds|types|modes|channels)\b/i

  # A click handler that does nothing: an action not built yet is disabled.
  @empty_click ~r/\bon(?:Click|LongClick|DoubleClick)\s*=\s*\{\s*\}|\.(?:clickable|combinedClickable)(?:\([^)]*\))?\s*\{\s*\}/

  # A top-level declaration (it starts the line, as ktlint leaves it) whose
  # modifiers, after any annotations on the same line, name no visibility.
  @default_public ~r/^(?:@[\w.]+(?:\([^)]*\))?\s+)*(?:(?:abstract|annotation|const|data|enum|fun|infix|inline|lateinit|open|operator|sealed|suspend|tailrec|value)\s+)*(?:class|object|interface|fun|val|var|typealias)\b/

  @impl Mix.Lessons
  def name, do: "Android"

  @impl Mix.Lessons
  def dir, do: "mobile/android"

  @impl Mix.Lessons
  def source_globs, do: ["**/*.kt", "**/*.gradle.kts"]

  @impl Mix.Lessons
  def ignored, do: ["/build/", "/.gradle/", "/.kotlin/"]

  @impl Mix.Lessons
  def extra_sources,
    do: Enum.map(@generator_tests, &{String.trim_trailing(&1, "/"), ["**/*_test.exs"]})

  @doc """
  The lessons. A rule's `scopes` name the code it applies to: `:ui` is the main
  code of `app`, the feature modules and `widget` (`src/main` and the variant
  source sets such as `src/debug`), and `:app` the `app` module's alone, the one
  module the compiler's explicit API mode leaves out; `:design_system` is
  `core:designsystem`'s; `:core` is the other core modules'; `:test` is the
  JVM and emulator tests; `:test_fixtures` is the shared test fixtures;
  `:build_logic` is the convention plugins' Kotlin; `:gradle` is every
  `.gradle.kts` file; and `:generator_test` is the Elixir tests of the mobile
  generators, the mix tasks and this check.
  """
  @impl Mix.Lessons
  def rules do
    text_rules() ++
      view_rules() ++
      doc_rules() ++
      design_rules() ++
      layout_rules() ++ kotlin_rules() ++ import_rules() ++ build_rules() ++ test_rules()
  end

  defp view_rules do
    [
      rule(
        "view-sentence-choice",
        @sentence_choice,
        [:ui],
        "Let the model pick the sentence: give the UI state the string resource (or a text " <>
          "model) for each state, and let the composable only resolve it",
        "stride-android, Before you write (W2836)",
        in_files: @composable
      ),
      rule(
        "view-decision",
        @enabled_decision,
        [:ui],
        "Give the UI state the Boolean (`canApprove`) and pass it as it is: " <>
          "a decision in a composable is business logic",
        "stride-android, Before you write (W2836)",
        in_files: @composable
      ),
      rule(
        "view-formatting",
        @view_formatting,
        [:ui],
        "Build the text in the view model or a mapper with a string resource and the " <>
          "locale's formatter; the composable shows what the UI state gives it",
        "stride-android, Before you write (W2836)",
        in_files: @composable
      ),
      rule(
        "empty-click",
        @empty_click,
        [:ui, :design_system],
        "An action that is not built yet is disabled (`enabled = false` from the UI state), " <>
          "never wired to a handler that does nothing",
        "stride-android, Before you write (W2836, iOS)"
      )
    ]
  end

  defp doc_rules do
    [
      rule(
        "doc-list",
        @doc_list,
        @main,
        "A doc comment gives its purpose and one rule, never a list of cases; where a rule " <>
          "should hold for every member, make the code hold it",
        "stride-android, Before you write (W2835, W2836)",
        comments: true
      ),
      rule(
        "doc-count",
        @doc_count,
        @main,
        "A doc comment that counts things goes stale; say what the thing is, or make the " <>
          "code hold the count (a named constant the doc links with [NAME])",
        "stride-android, Before you write (W2828, W2830, W2849)",
        comments: true
      ),
      file_rule(
        "doc-length",
        &DocLength.too_long/1,
        @main,
        "Cut the doc comment to its purpose and one rule: a long doc lists what the code " <>
          "already says, and each listed case is one more thing a review checks",
        "stride-android, Before you write (W2830, W2835, W2836)"
      )
    ]
  end

  defp text_rules do
    [
      rule(
        "literal-text",
        ~r/(?<![\w.])Text\(\s*(text\s*=\s*)?"|contentDescription\s*=\s*"|\.(setContentTitle|setContentText|setTicker)\(\s*"|showSnackbar\(\s*(message\s*=\s*)?"|Toast\.makeText\([^,]*,\s*"/,
        [:ui, :design_system],
        "Visible text comes from the generated strings.xml through `stringResource(R.string.…)`; " <>
          "show a server value as it comes",
        "stride-android-design, Before you write; from mobile/android/CLAUDE.md, all seven locales"
      ),
      rule(
        "joined-text",
        ~r/joinToString\(\s*(separator\s*=\s*)?"(, ?| |; ?)"/,
        [:ui, :design_system],
        "Build a sentence from one string resource with placeholders: " <>
          "Japanese and Chinese join without spaces, and word order differs",
        "stride-android-design, Before you write (iOS W2797)"
      )
    ]
  end

  defp design_rules do
    [
      rule(
        "text-style-copy",
        @text_style_copy,
        [:ui, :design_system],
        "Add the size, weight, line height or letter spacing the board draws to the generated " <>
          "styles (AndroidRoles or StrideTextStyles), never as a `.copy(` of a style in a screen",
        "stride-android-design, Before you write (W2833, W2836)",
        in_files: @composable
      ),
      rule(
        "feature-notice",
        ~r/\bfun\s+[A-Z]\w*Notice\s*\(/,
        [:ui],
        "Show a notice through core:designsystem's `StrideNotice` with a `StatusTone`; a " <>
          "screen's own notice composable draws the `.notice` rule a second time",
        "stride-android-design, Before you write (W2836, W2837)"
      ),
      rule(
        "hard-coded-colour",
        ~r/\bColor\(\s*(0x|\d|red\s*=)|\bColor\.(Red|Blue|Green|Black|White|Gray|LightGray|DarkGray|Yellow|Cyan|Magenta)\b|\bColor\.parseColor\(/,
        [:ui],
        "Use the theme's colours (`MaterialTheme.colorScheme` and the generated Stride colours), " <>
          "which hold a light and a dark value",
        "stride-android-design, Before you write"
      ),
      rule(
        "dynamic-colour",
        ~r/\bdynamic(Light|Dark)ColorScheme\b/,
        [:ui, :design_system],
        "No dynamic colour: the app keeps the Stride palette on every device",
        "stride-android-design, Before you write (design §13)"
      ),
      rule(
        "font-size-literal",
        ~r/fontSize\s*=\s*[\d.]+\.sp\b/,
        [:ui],
        "Use the theme's text styles, such as `MaterialTheme.typography.bodyMedium`",
        "stride-android-design, Before you write"
      ),
      rule(
        "max-lines-one",
        ~r/maxLines\s*=\s*1\b/,
        [:ui, :design_system],
        "Text must grow to 200% font scale without clipping: let it wrap, " <>
          "and stack a row's parts at large scales",
        "stride-android-design, Before you write"
      )
    ]
  end

  defp layout_rules do
    [
      file_rule(
        "border-padding",
        &BorderPadding.unpadded/1,
        [:ui, :design_system],
        "The design's boxes are border-box (`.app *`): pad a bordered box by the board's " <>
          "padding plus the border width (`.padding(horizontal = 7.dp + ROW_LINE)`), " <>
          "or the content sits one border too close to the edge",
        "stride-android-design, Before you write (W2832, W3039)"
      ),
      rule(
        "list-detail-scaffold",
        ~r/\b(?:Navigable)?ListDetailPaneScaffold\s*\(/,
        [:ui],
        "Lay a list beside its detail with core:designsystem's `ListDetailPane`, which sets " <>
          "the panes' widths and keeps each to its side of a hinge",
        "stride-android-design, Before you write (W2859, W2860)"
      )
    ]
  end

  defp kotlin_rules do
    [
      rule(
        "collect-as-state",
        ~r/\.collectAsState\(/,
        [:ui, :design_system],
        "Use `collectAsStateWithLifecycle()`, which stops collecting while the screen is stopped",
        "stride-android, Before you write; from android-skills:compose"
      ),
      rule(
        "live-data",
        ~r/\b(Mutable)?LiveData\b|\.observeAsState\(/,
        @main,
        "Use `StateFlow` and `Flow`, not `LiveData`",
        "stride-android, Before you write; from android-skills:kotlin-flows"
      ),
      rule(
        "global-scope",
        ~r/\bGlobalScope\b/,
        @main,
        "Launch in `viewModelScope` or an injected scope, which a test and a sign-out can cancel",
        "stride-android, Before you write; from android-skills:kotlin-coroutines"
      ),
      rule(
        "run-blocking",
        ~r/\brunBlocking\b/,
        @main,
        "Never block a thread on a coroutine in app code: suspend, or launch in a scope",
        "stride-android, Before you write; from android-skills:kotlin-coroutines"
      ),
      rule(
        "hard-coded-dispatcher",
        ~r/\bDispatchers\.(IO|Default|Unconfined)\b/,
        @main,
        "Inject a `CoroutineDispatcher` through a Hilt qualifier so a test can swap it; " <>
          "only the module that provides it names `Dispatchers`",
        "stride-android, Before you write; from android-skills:kotlin-coroutines"
      ),
      rule(
        "logging",
        ~r/(?<![\w.])(println|print)\(|\bLog\.(v|d|i|w|e|wtf)\(|\.printStackTrace\(|\bHttpLoggingInterceptor\b|\bTimber\./,
        @main,
        "The app does not log: a device token, refresh token, approval key or signature " <>
          "could reach Logcat",
        "stride-android, Before you write"
      ),
      rule(
        "default-public",
        @default_public,
        [:app],
        "Make a top-level declaration in the app module `internal` (or `private`): no module " <>
          "uses it, and Kotlin's default is public. Every other module compiles in explicit " <>
          "API mode, which refuses a declaration with no visibility",
        "stride-android, Before you write; from android-skills:modularization (W2966, W2834)"
      )
    ]
  end

  defp import_rules do
    [
      file_rule(
        "unused-import",
        &UnusedImport.unused/1,
        [:ui, :design_system, :core, :build_logic, :gradle, :test, :test_fixtures],
        "Remove the import, or run `./gradlew ktlintFormat`: ktlint refuses an unused import " <>
          "and the review should not be the first to see it",
        "stride-android, Before you write (W2966, W2839)"
      )
    ]
  end

  defp build_rules do
    [
      rule(
        "kotlin-android-plugin",
        ~r/org\.jetbrains\.kotlin\.android|kotlin\(\s*"android"\s*\)|"kotlin-android"|plugins\.kotlin\.android\b/,
        [:gradle, :build_logic],
        "AGP 9 builds Kotlin itself; applying the Kotlin Android plugin as well fails the build",
        "stride-android, Before you write (W2825)"
      ),
      rule(
        "kapt",
        ~r/\bkapt\b/,
        [:gradle, :build_logic],
        "Run Hilt and every annotation processor on KSP (`stride.android.hilt`); AGP 9 has no kapt",
        "stride-android, Before you write (W2825)"
      ),
      rule(
        "plugin-version",
        ~r/\b(id|alias)\([^)]*\)\s+version\b|\b\w*([Ii]mplementation|[Aa]pi|ksp|[Oo]nly)\(\s*"[\w.-]+:[\w.-]+:[^"]+"/,
        [:gradle],
        "Apply the convention plugins by id and take every version from " <>
          "`gradle/libs.versions.toml`, never from a build file",
        "stride-android, Before you write (W2825)"
      )
    ]
  end

  defp test_rules do
    [
      rule(
        "sleep-in-test",
        ~r/\bThread\.sleep\(|\bSystemClock\.sleep\(|\bTimeUnit\.\w+\.sleep\(/,
        [:test, :test_fixtures],
        "Wait for the state itself (`runTest` and the test dispatcher, `waitUntil`, an idling " <>
          "resource), never a sleep",
        "stride-android-testing, Before you write (iOS W2799)"
      ),
      rule(
        "roborazzi-options",
        ~r/\bRoborazziOptions\(|\bchangeThreshold\s*=|\bimageComparator\s*=|\bSimpleImageComparator\(/,
        [:test],
        "Pass `StrideRoborazzi.options` to `captureRoboImage`: the tolerances live in build-logic",
        "stride-android-testing, Before you write (W2825)"
      ),
      file_rule(
        "screenshot-coverage",
        &ScreenshotCoverage.missing/1,
        [:test],
        "Shoot every state in light and dark, each at 100% and 200% font scale, on the phone " <>
          "and the tablet (design §19.3)",
        "stride-android-testing, Before you write (W2829, W2836)"
      ),
      rule(
        "loop-over-cases",
        ~r/\.forEach\s*\{/,
        [:test],
        "Give each case its own test, or run them through a `Parameterized` runner: " <>
          "an assertion looped over cases hides which case failed",
        "stride-android-testing, Before you write (W2966)"
      ),
      block_rule(
        "exunit-loop-over-cases",
        @looped_assert,
        [:generator_test],
        "Collect the failing cases into a list and assert it is empty, or put a module-level " <>
          "`for` around `test`: an assert inside a loop hides which case failed",
        "stride-android-testing, Before you write (W2966, W2830)"
      )
    ]
  end

  @doc """
  The lines of one Kotlin, Gradle or Elixir test file that break a lesson. `lines` is
  `:all` or the line numbers to check, counted from 1.
  """
  @spec check_file(String.t(), String.t(), :all | [pos_integer()]) :: [Mix.Lessons.finding()]
  def check_file(path, source, lines), do: Mix.Lessons.check_file(__MODULE__, path, source, lines)

  @doc """
  The scopes a path is in; none for a file that is neither Kotlin or Gradle
  under `mobile/android` nor a `_test.exs` in the generators' test folders.
  """
  @impl Mix.Lessons
  def path_scopes(@android <> path = full) do
    cond do
      String.contains?(full, ignored()) -> []
      String.ends_with?(path, ".gradle.kts") -> [:gradle]
      String.ends_with?(path, ".kt") -> kotlin_scopes(path)
      true -> []
    end
  end

  def path_scopes(path) do
    if String.starts_with?(path, @generator_tests) and String.ends_with?(path, "_test.exs"),
      do: [:generator_test],
      else: []
  end

  defp kotlin_scopes(path) do
    [
      build_logic: @build_logic,
      test: @tests,
      test_fixtures: @test_fixtures,
      ui: @ui_modules,
      design_system: @design_system,
      core: @core
    ]
    |> Enum.find_value([], fn {scope, pattern} -> if path =~ pattern, do: [scope] end)
    |> app_scope(path)
  end

  defp app_scope([:ui], "app/" <> _), do: [:ui, :app]
  defp app_scope(scopes, _path), do: scopes

  @doc "The added line numbers of each file in a `git diff -U0` output, by path."
  defdelegate added_lines(diff), to: Mix.Lessons

  @doc """
  Checks the Kotlin, Gradle and Elixir test lines a branch adds, or with
  `all: true` every such file, and raises `Mix.Error` naming each broken
  lesson. Without git it says so and checks nothing. Then it checks what the
  app's sign-in stores do at a session's end, that Sign in clears what each
  feature saved and, except with `all: true`, the behaviour matrix, its waived
  contract row and the break-its of the branch's task, the states no
  screenshot draws, the public code it leaves unused and what its documents
  still state.
  `Mix.Lessons.check!/2` has the options.
  """
  @spec check!(keyword()) :: :ok
  def check!(opts) do
    :ok = Mix.Lessons.check!(__MODULE__, opts)
    :ok = SessionEnd.check!(opts)
    :ok = SavedState.check!(opts)
    if opts[:all], do: :ok, else: Enum.each(task_checks(), & &1.check!(opts))
  end

  defp task_checks do
    [BehaviourMatrix, ContractRow, LoopValues, UnshotState, UnusedPublic, StaleStatement]
  end
end
