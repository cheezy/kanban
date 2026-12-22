defmodule Mix.Tasks.Android.LessonsTest do
  # async: false — swaps the process-wide Mix shell.
  use ExUnit.Case, async: false

  import Kanban.IosTools

  alias Mix.Android.Lessons

  @moduletag :tmp_dir

  @kotlin "src/main/kotlin/com/stridelikeaboss"
  @ui "mobile/android/feature/review/#{@kotlin}/feature/review/ReviewScreen.kt"
  @app "mobile/android/app/#{@kotlin}/app/MainActivity.kt"
  @widget "mobile/android/widget/#{@kotlin}/widget/DecisionsWidget.kt"
  @design "mobile/android/core/designsystem/#{@kotlin}/core/designsystem/StrideTheme.kt"
  @core "mobile/android/core/network/#{@kotlin}/core/network/ApiClient.kt"
  @test "mobile/android/app/src/test/kotlin/com/stridelikeaboss/app/SmokeTest.kt"
  @device_test "mobile/android/app/src/androidTest/kotlin/com/stridelikeaboss/app/LaunchTest.kt"
  @fixtures "mobile/android/core/designsystem/src/testFixtures/kotlin/StrideRoborazzi.kt"
  @debug "mobile/android/core/network/src/debug/kotlin/com/stridelikeaboss/core/network/SharedFixtures.kt"
  @app_debug "mobile/android/app/src/debug/kotlin/com/stridelikeaboss/app/signin/StubSignIn.kt"
  @logic "mobile/android/build-logic/convention/src/main/kotlin/HiltConventionPlugin.kt"
  @gradle "mobile/android/feature/review/build.gradle.kts"
  @settings "mobile/android/settings.gradle.kts"
  @generator_test "test/kanban/mobile/android_strings_test.exs"
  @task_test "test/mix/tasks/mobile/strings_test.exs"
  @lessons_test "test/mix/tasks/android/lessons_test.exs"
  @checked "mobile/android test/kanban/mobile test/mix/tasks/mobile test/mix/tasks/android"
  @skills ~w(stride-android stride-android-testing stride-android-design stride-android-data)

  setup do
    previous_shell = Mix.shell()
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(previous_shell) end)
    :ok
  end

  # Each lesson with a line that breaks it, where it applies.
  @broken [
    {"literal-text", @ui, ~S|Text("Approve")|},
    {"literal-text", @ui,
     ~S|Text(text = "Approve", style = MaterialTheme.typography.bodyMedium)|},
    {"literal-text", @app, ~S|Icon(Icons.Default.Close, contentDescription = "Close")|},
    {"literal-text", @design, ~S|snackbarHostState.showSnackbar("Saved")|},
    {"literal-text", @widget, ~S|.setContentTitle("W2701 needs you")|},
    {"literal-text", @ui, ~S|Toast.makeText(context, "Moved", Toast.LENGTH_SHORT).show()|},
    {"joined-text", @ui, ~S|    val reading = parts.joinToString(", ")|},
    {"joined-text", @design, ~S|parts.joinToString(separator = " ")|},
    {"hard-coded-colour", @ui, ~S|color = Color(0xFFE5484D),|},
    {"hard-coded-colour", @ui, ~S|.background(Color.White)|},
    {"hard-coded-colour", @widget, ~S|    val ink = Color(red = 1f, green = 0f, blue = 0f)|},
    {"hard-coded-colour", @app, ~S|window.statusBarColor = Color.parseColor("#000000")|},
    {"feature-notice", @ui, ~S|internal fun NowNotice(notice: NowNotice, onClose: () -> Unit) {|},
    {"feature-notice", @ui, ~S|@Composable private fun ProblemNotice(text: String) {|},
    {"feature-notice", @widget, ~S|internal fun OfflineNotice(modifier: Modifier = Modifier) {|},
    {"list-detail-scaffold", @ui, ~S|        ListDetailPaneScaffold(|},
    {"list-detail-scaffold", @app, ~S|NavigableListDetailPaneScaffold(navigator = navigator,|},
    {"dynamic-colour", @design, ~S|dynamicDarkColorScheme(context)|},
    {"dynamic-colour", @ui, ~S|    val scheme = dynamicLightColorScheme(LocalContext.current)|},
    {"font-size-literal", @ui, ~S|Text(title, fontSize = 14.sp)|},
    {"font-size-literal", @widget, ~S|fontSize = 12.5.sp,|},
    {"max-lines-one", @ui, ~S|Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis)|},
    {"max-lines-one", @design, ~S|maxLines = 1,|},
    {"collect-as-state", @ui, ~S|    val state by viewModel.state.collectAsState()|},
    {"live-data", @core, ~S|private val _state = MutableLiveData<UiState>()|},
    {"live-data", @ui, ~S|    val state by viewModel.items.observeAsState()|},
    {"global-scope", @core, ~S|GlobalScope.launch { refresh() }|},
    {"run-blocking", @core, ~S|    val token = runBlocking { store.read() }|},
    {"hard-coded-dispatcher", @core, ~S|withContext(Dispatchers.IO) { dataStore.edit(save) }|},
    {"hard-coded-dispatcher", @ui, ~S|viewModelScope.launch(Dispatchers.Default) { sort() }|},
    {"logging", @core, ~S|Log.d("ApiClient", "refresh $refreshToken")|},
    {"logging", @app, ~S|println(token)|},
    {"logging", @core, ~S|error.printStackTrace()|},
    {"logging", @core, ~S|.addInterceptor(HttpLoggingInterceptor())|},
    {"logging", @design, ~S|Timber.e(error)|},
    {"kotlin-android-plugin", @gradle, ~S|id("org.jetbrains.kotlin.android")|},
    {"kotlin-android-plugin", @gradle, ~S|kotlin("android")|},
    {"kotlin-android-plugin", @gradle, ~S|alias(libs.plugins.kotlin.android)|},
    {"kotlin-android-plugin", @logic, ~S|pluginManager.apply("org.jetbrains.kotlin.android")|},
    {"kapt", @gradle, ~S|kapt(libs.hilt.compiler)|},
    {"kapt", @gradle, ~S|id("kotlin-kapt")|},
    {"kapt", @logic, ~S|pluginManager.apply("org.jetbrains.kotlin.kapt")|},
    {"plugin-version", @gradle, ~S|id("com.google.devtools.ksp") version "2.3.15"|},
    {"plugin-version", @settings, ~S|alias(libs.plugins.hilt) version "2.61" apply false|},
    {"plugin-version", @gradle, ~S|implementation("com.squareup.okhttp3:okhttp:5.1.0")|},
    {"plugin-version", @gradle, ~S|testImplementation("app.cash.turbine:turbine:1.2.1")|},
    {"plugin-version", @gradle, ~S|compileOnly("com.google.dagger:hilt-core:2.61")|},
    {"sleep-in-test", @test, ~S|Thread.sleep(500)|},
    {"sleep-in-test", @device_test, ~S|SystemClock.sleep(1_000)|},
    {"sleep-in-test", @fixtures, ~S|TimeUnit.SECONDS.sleep(1)|},
    {"roborazzi-options", @test,
     ~S|captureRoboImage(options = RoborazziOptions(compareOptions = CompareOptions()))|},
    {"roborazzi-options", @test, ~S|CompareOptions(changeThreshold = 0.05f)|},
    {"roborazzi-options", @test, ~S|CompareOptions(imageComparator = comparator)|},
    {"roborazzi-options", @test, ~S|val comparator = SimpleImageComparator(maxDistance = 0.1f)|},
    {"loop-over-cases", @test, ~S|    listOf("a", "b").forEach { assertEquals(it, parse(it)) }|},
    {"loop-over-cases", @device_test, ~S|        links.forEach { link ->|},
    {"default-public", @app, ~S|class SignInViewModel(private val flow: OAuthFlow) {|},
    {"default-public", @app, ~S|fun StrideApp(state: AppUiState, onRetry: () -> Unit) {|},
    {"default-public", @app, ~S|object AppRoutes {|},
    {"default-public", @app, ~S|const val DEEP_LINK_HOST = "www.stridelikeaboss.com"|},
    {"default-public", @app, ~S|data class Route(val path: String)|},
    {"default-public", @app, ~S|@Composable fun UpdateRequiredScreen() {|},
    {"default-public", @app, ~S|sealed interface SignInUiState {|},
    {"default-public", @app, ~S|fun interface Clock {|},
    {"default-public", @app, ~S|val Context.dataStore by preferencesDataStore("auth")|},
    {"default-public", @app, ~S|typealias Headers = Map<String, String>|},
    {"default-public", @app_debug, ~S|object StubSignIn {|},
    {"logging", @debug, ~S|Log.d("Fixtures", body)|}
  ]

  for {{id, path, line}, index} <- Enum.with_index(@broken) do
    test "#{index}: #{id} catches #{line}" do
      assert ids(unquote(path), unquote(line)) == [unquote(id)]
    end
  end

  # Lines that are close to a lesson but keep it.
  @kept [
    {@ui, ~S|Text(stringResource(R.string.review_approve))|},
    {@ui, ~S|Text(text = task.title, style = MaterialTheme.typography.titleMedium)|},
    {@ui, ~S|Icon(Icons.Default.Close, contentDescription = null)|},
    {@ui, ~S|contentDescription = stringResource(R.string.close)|},
    {@ui, ~S|BasicTextField(value = text, onValueChange = onChange)|},
    {@core, ~S|    val query = params.joinToString("&")|},
    {@ui, ~S|    val path = segments.joinToString("/")|},
    {@ui, ~S|color = MaterialTheme.colorScheme.primary,|},
    {@ui, ~S|.background(Color.Transparent)|},
    {@ui, ~S|    val scheme = lightColorScheme()|},
    {@ui, ~S|StrideNotice(text = text, tone = StatusTone.Problem, onClose = onClose)|},
    {@ui, ~S|private fun noticeText(notice: NowNotice): String =|},
    {@design, ~S|public fun StrideNotice(text: String, tone: StatusTone) {|},
    {@ui, ~S|ListDetailPane(list = { Queue() }, detail = { Review() })|},
    {@design, ~S|        ListDetailPaneScaffold(|},
    {@ui, ~S|style = MaterialTheme.typography.bodyMedium,|},
    {@ui, ~S|Text(title, maxLines = 3)|},
    {@ui, ~S|    val state by viewModel.state.collectAsStateWithLifecycle()|},
    {@core, ~S|private val _state = MutableStateFlow(UiState())|},
    {@core, ~S|viewModelScope.launch(ioDispatcher) { refresh() }|},
    {@core,
     ~S|internal class Repository @Inject constructor(@IoDispatcher private val io: CoroutineDispatcher)|},
    {@core, ~S|    val blueprint = blueprintOf(value)|},
    {@core, ~S|logger.print(value)|},
    {@ui, ~S|    val catalog = Logcat()|},
    {@gradle, ~S|id("stride.android.library")|},
    {@gradle, ~S|alias(libs.plugins.ksp)|},
    {@gradle, ~S|ksp(libs.hilt.compiler)|},
    {@gradle, ~S|implementation(project(":core:network"))|},
    {@gradle, ~S|implementation(libs.okhttp)|},
    {@gradle, ~S|testImplementation(platform(libs.compose.bom))|},
    {@gradle, ~S|versionName = "0.1.0"|},
    {@test, ~S|runTest { advanceUntilIdle() }|},
    {@test, ~S|composeRule.waitUntil(timeoutMillis = 5_000) { done }|},
    {@test, ~S|captureRoboImage(roborazziOptions = StrideRoborazzi.options)|},
    {@test, ~S|val token = runBlocking { store.read() }|},
    {@fixtures,
     ~S|RoborazziOptions(compareOptions = RoborazziOptions.CompareOptions(changeThreshold = threshold()))|},
    {@fixtures, ~S|imageComparator = SimpleImageComparator(maxDistance = distance())|},
    {@ui, ~S|/// Never `Text("Approve")`: the string comes from strings.xml.|},
    {@test, ~S|@RunWith(Parameterized::class)|},
    {@test, ~S|    assertEquals(expected, links.map { parse(it) })|},
    {@test, ~S|    cases.forEachIndexed { index, case -> check(index, case) }|},
    {@core, ~S|internal class ApiClient(private val http: OkHttpClient) {|},
    {@ui, ~S|private fun ReviewScreenPreview() {|},
    {@design, ~S|public object StrideTheme {|},
    {@core, ~S|internal const val API_VERSION = "1"|},
    {@ui, ~S|@Composable internal fun ReviewScreen(state: ReviewUiState) {|},
    {@core, ~S|@Suppress("unused") private val cache = mutableMapOf<String, String>()|},
    {@core, ~S|    fun refresh() {|},
    {@core, ~S|package com.stridelikeaboss.core.network|},
    {@core, ~S|import androidx.compose.runtime.getValue|},
    {@core, ~S|@file:JvmName("Api")|},
    {@core, ~S|class ApiClient { // lesson-ok: the app module injects it|},
    {@core, ~S|value = 3|},
    {@core, ~S|funnel(value)|},
    {@debug, ~S|internal object SharedFixtures {|},
    {@core, ~S|class ApiClient(private val http: OkHttpClient) {|},
    {@ui, ~S|fun ReviewScreen(state: ReviewUiState, onApprove: () -> Unit) {|},
    {@widget, ~S|@Composable fun DecisionsWidgetContent() {|},
    {@design, ~S|object StrideFonts {|},
    {@debug, ~S|object SharedFixtures {|},
    {@app, ~S|internal class SignInViewModel(private val flow: OAuthFlow) {|}
  ]

  for {{path, line}, index} <- Enum.with_index(@kept) do
    test "#{index}: keeps #{line}" do
      assert ids(unquote(path), unquote(line)) == []
    end
  end

  describe "scopes" do
    test "a lesson applies only to its own code" do
      assert ids(@test, ~S|println(result)|) == []
      assert ids(@design, ~S|    val red = Color(0xFFE5484D)|) == []
      assert ids(@core, ~S|Text("Approve")|) == []
      assert ids(@ui, ~S|Thread.sleep(500)|) == []
      assert ids(@logic, ~S|println("configuring")|) == []
      assert ids(@gradle, ~S|GlobalScope.launch { }|) == []
      assert ids(@test, ~S|class ApiClientTest {|) == []
      assert ids(@fixtures, ~S|object StrideRoborazzi {|) == []
      assert ids(@logic, ~S|class HiltConventionPlugin : Plugin<Project> {|) == []
      assert ids(@ui, ~S|    items.forEach { draw(it) }|) == []
      assert ids(@generator_test, ~S|    println(rendered)|) == []
      assert ids(@generator_test, ~S|    cases.forEach { check(it) }|) == []
    end

    test "build output, other files and other folders are not checked" do
      assert Lessons.path_scopes("mobile/android/app/build/generated/R.kt") == []
      assert Lessons.path_scopes("mobile/android/build/tmp/Thing.kt") == []
      assert Lessons.path_scopes("mobile/android/.gradle/kotlin/X.kt") == []
      assert Lessons.path_scopes("mobile/android/.kotlin/sessions/X.kt") == []
      assert Lessons.path_scopes("mobile/android/gradle/libs.versions.toml") == []
      assert Lessons.path_scopes("mobile/android/app/src/main/AndroidManifest.xml") == []
      assert Lessons.path_scopes("mobile/android/app/src/main/res/values/strings.xml") == []
      assert Lessons.path_scopes("mobile/ios/Stride/App.swift") == []
      assert Lessons.path_scopes("lib/kanban/mobile/strings.ex") == []
    end

    test "the Elixir tests of the generators and of this check have their own scope" do
      assert Lessons.path_scopes(@generator_test) == [:generator_test]
      assert Lessons.path_scopes(@task_test) == [:generator_test]
      assert Lessons.path_scopes(@lessons_test) == [:generator_test]
      assert Lessons.path_scopes("test/kanban/mobile/support/strings_case.ex") == []
      assert Lessons.path_scopes("test/kanban/tasks_test.exs") == []
      assert Lessons.path_scopes("test/mix/tasks/ios/lessons_test.exs") == []
    end

    test "each kind of code has its own scope" do
      assert Lessons.path_scopes(@ui) == [:ui]
      assert Lessons.path_scopes(@app) == [:ui, :app]
      assert Lessons.path_scopes(@app_debug) == [:ui, :app]
      assert Lessons.path_scopes(@widget) == [:ui]
      assert Lessons.path_scopes(@design) == [:design_system]
      assert Lessons.path_scopes(@core) == [:core]
      assert Lessons.path_scopes(@test) == [:test]
      assert Lessons.path_scopes(@device_test) == [:test]
      assert Lessons.path_scopes(@fixtures) == [:test_fixtures]
      assert Lessons.path_scopes(@logic) == [:build_logic]
      assert Lessons.path_scopes(@gradle) == [:gradle]
      assert Lessons.path_scopes(@settings) == [:gradle]
      logic_build = "mobile/android/build-logic/convention/build.gradle.kts"
      assert Lessons.path_scopes(logic_build) == [:gradle]
    end

    test "a variant source set is its module's main code, and a test variant is not" do
      assert Lessons.path_scopes(@debug) == [:core]
      assert Lessons.path_scopes("mobile/android/app/src/release/kotlin/Flags.kt") == [:ui, :app]
      assert Lessons.path_scopes("mobile/android/feature/review/src/debug/kotlin/X.kt") == [:ui]

      assert Lessons.path_scopes("mobile/android/core/designsystem/src/debug/kotlin/X.kt") ==
               [:design_system]

      assert Lessons.path_scopes("mobile/android/app/src/testDebug/kotlin/XTest.kt") == []
      assert Lessons.path_scopes("mobile/android/app/src/androidTestDebug/kotlin/X.kt") == []
    end
  end

  describe "check_file/3" do
    test "a lesson-ok comment with a reason keeps the line, on it or above it" do
      source = """
      maxLines = 1, // lesson-ok: a one-word chip
      // lesson-ok: the module that provides the dispatcher
      maxLines = 1,
      maxLines = 1, // lesson-ok:
      // lesson-ok:
      maxLines = 1,
      """

      assert lines(@ui, source, :all) == [4, 6]
    end

    test "a comment is not checked" do
      source = """
      /** Never `Text("Approve")`. */
      // println(token)
       * maxLines = 1
      """

      assert lines(@ui, source, :all) == []
    end

    test "only the lines asked for are checked" do
      source = """
      maxLines = 1,
      Text(stringResource(R.string.title))
      maxLines = 1,
      """

      assert lines(@ui, source, [2, 3]) == [3]
    end

    test "a finding names its file, line, text and lesson" do
      assert [finding] = Lessons.check_file(@core, "  val a = 1\n    println(a)\n", :all)
      assert %{path: @core, line: 2, text: "println(a)"} = finding
      assert finding.rule.id == "logging"
      assert finding.rule.lesson =~ "stride-android"
    end

    test "every lesson has an id, a message and a source" do
      rules = Lessons.rules()

      assert length(rules) == length(Enum.uniq_by(rules, & &1.id))

      for rule <- rules do
        assert rule.message != "" and rule.lesson != ""
        assert rule.scopes != [] and Enum.all?(rule.scopes, &(&1 in scopes()))
      end
    end

    test "every lesson is tagged in one stride-android checklist, and every tag names a lesson" do
      tags =
        for skill <- @skills,
            [_, id] <- Regex.scan(~r/`lesson:([a-z0-9-]+)`/, File.read!(skill_file(skill))),
            do: {id, skill}

      ids = Enum.map(Lessons.rules(), & &1.id)

      assert tags |> Enum.map(&elem(&1, 0)) |> Enum.sort() == Enum.sort(ids),
             "tag each lesson once as `lesson:<id>` in a stride-android SKILL.md checklist"

      for rule <- Lessons.rules() do
        {_, skill} = List.keyfind(tags, rule.id, 0)

        assert String.starts_with?(rule.lesson, skill <> ","),
               "#{rule.id}'s source names #{skill}"
      end
    end
  end

  describe "border-padding" do
    test "names a border whose next padding leaves the border width out" do
      source = """
      Modifier
          .border(1.dp, color, shape)
          .padding(start = 12.dp, top = 8.dp, end = 10.dp, bottom = 8.dp)
      """

      assert [finding] = Lessons.check_file(@ui, source, :all)
      assert finding.rule.id == "border-padding"
      assert finding.line == 2
      assert finding.text == ".border(1.dp, color, shape)"
    end

    test "names a border on one line with its padding, in the design system too" do
      source = "Modifier.border(width = 1.dp, color = c).padding(12.dp)\n"

      assert ids(@ui, source) == ["border-padding"]
      assert ids(@design, source) == ["border-padding"]
    end

    test "does not take a longer number that holds the width for the width itself" do
      source = "Modifier.border(1.dp, c).padding(horizontal = 11.dp + 0.1.dp)\n"

      assert ids(@ui, source) == ["border-padding"]
    end

    test "keeps a padding of the border's width, then the board's padding" do
      source = """
      Modifier
          .border(GOAL_CARD_BORDER, color, shape)
          .padding(GOAL_CARD_BORDER)
          .padding(start = 12.dp)
      """

      assert ids(@ui, source) == []
    end

    test "keeps a padding that adds the border's width to the board's" do
      source = "Modifier.border(ROW_LINE, color).padding(horizontal = 7.dp + ROW_LINE)\n"

      assert ids(@ui, source) == []
      assert ids(@ui, "Modifier.border(1.dp, c).padding(top = 8.dp + 1.dp)\n") == []
    end

    test "keeps a border drawn from a BorderStroke whose width the padding names" do
      source = "Modifier.border(BorderStroke(ROW_LINE, c), shape).padding(ROW_LINE + 4.dp)\n"

      assert ids(@ui, source) == []
    end

    test "looks past a lambda block for the padding the border is checked against" do
      broken = """
      Modifier
          .border(1.dp, color)
          .clearAndSetSemantics { contentDescription = label }
          .padding(12.dp)
      """

      kept = """
      Modifier
          .border(1.dp, color)
          .clearAndSetSemantics { contentDescription = label }
          .padding(1.dp)
      """

      assert ids(@ui, broken) == ["border-padding"]
      assert ids(@ui, kept) == []
    end

    test "keeps a border with no padding after it in its chain" do
      source = """
      Box(Modifier.border(1.dp, color)) {
          Text(label, Modifier.padding(12.dp))
      }
      val line = Modifier.border(1.dp, color)
      val box = Modifier.padding(12.dp)
      """

      assert ids(@ui, source) == []
    end

    test "leaves a border in a comment alone" do
      source =
        "// Modifier.border(1.dp, c).padding(12.dp)\n/* .border(1.dp, c).padding(2.dp) */\n"

      assert ids(@ui, source) == []
    end

    test "a lesson-ok comment with a reason keeps the border, on its line or above it" do
      source = """
      Modifier
          .border(1.dp, c) // lesson-ok: the board draws the border outside the padding
          .padding(12.dp)
      // lesson-ok: the board draws the border outside the padding
      Modifier.border(1.dp, c).padding(12.dp)
      Modifier.border(1.dp, c).padding(12.dp) // lesson-ok:
      """

      assert lines(@ui, source, :all) == [6]
    end

    test "only a border whose lines are asked for is checked" do
      source =
        "Modifier.border(1.dp, c).padding(12.dp)\nval a = 1\nModifier.border(1.dp, c)\n  .padding(2.dp)\n"

      assert lines(@ui, source, [2]) == []
      assert lines(@ui, source, [4]) == [3]
    end
  end

  describe "unused-import" do
    test "names an import whose name appears nowhere else in the file" do
      source = """
      import kotlinx.coroutines.flow.Flow
      import kotlinx.coroutines.flow.StateFlow

      internal val state: StateFlow<Int> = TODO()
      """

      assert [finding] = Lessons.check_file(@ui, source, :all)
      assert finding.line == 1
      assert finding.rule.id == "unused-import"
    end

    test "names an alias that is not used, though the imported name is" do
      source = """
      import com.stridelikeaboss.core.designsystem.R as DesignR

      internal val id = R.string.review_approve
      """

      assert ids(@ui, source) == ["unused-import"]
    end

    test "is reported when any line of the file changed, not only the import" do
      source = """
      import kotlinx.coroutines.flow.Flow

      internal val count = 1
      """

      assert lines(@core, source, [3]) == [1]
    end

    test "keeps a used name, a used alias, a star import and an operator import" do
      source = """
      import kotlinx.coroutines.flow.Flow
      import com.stridelikeaboss.core.designsystem.R as DesignR
      import kotlinx.coroutines.flow.*
      import androidx.compose.runtime.getValue
      import androidx.compose.runtime.setValue
      import com.stridelikeaboss.core.data.component1

      internal fun texts(flow: Flow<Int>) = DesignR.string.review_approve
      """

      assert ids(@ui, source) == []
    end

    test "takes a theme value of the same name for no use" do
      source = """
      import androidx.compose.foundation.background

      internal val bar = MaterialTheme.colorScheme.background
      """

      assert ids(@ui, source) == ["unused-import"]
    end

    test "keeps a modifier beside a theme value of the same name" do
      source = """
      import androidx.compose.foundation.background

      internal val bar = Modifier.background(MaterialTheme.colorScheme.background)
      """

      assert ids(@ui, source) == []
    end

    test "keeps an imported theme object whose value is read" do
      source = """
      import com.stridelikeaboss.core.designsystem.StrideTheme.colors

      internal val done = colors.stDone
      """

      assert ids(@ui, source) == []
    end

    test "checks tests and Gradle files too" do
      source = "import org.junit.Test\nimport org.junit.Before\n\n@Test fun a() {}\n"

      assert lines(@test, source, :all) == [2]
      assert ids(@gradle, "import java.util.Properties\n") == ["unused-import"]
    end
  end

  describe "mix android.lessons" do
    test "fails naming each added line that breaks a lesson", %{tmp_dir: dir} do
      write!(
        dir,
        @ui,
        "class A {\n    val old = 1\n    val text = parts.joinToString(\", \")\n}\n"
      )

      write!(dir, @core, "println(token)\n")
      opts = git!(dir, diff(@ui, 3), @core)

      error = assert_raise Mix.Error, fn -> Lessons.check!(opts) end
      assert error.message =~ "2 line(s) break an Android lesson added against main"
      assert error.message =~ "lesson-ok"

      assert_received {:mix_shell, :info, ["#{@ui}:3: [joined-text] " <> _]}
      assert_received {:mix_shell, :info, ["#{@core}:1: [logging] println(token)"]}
      assert_received {:mix_shell, :info, ["  The app does not log" <> _]}

      assert called?(
               dir,
               ~r/^git diff -U0 --no-color --no-ext-diff --no-renames main -- #{@checked}$/
             )

      assert called?(dir, ~r/^git ls-files --others --exclude-standard -- #{@checked}$/)
    end

    test "fails naming a loop an Elixir test adds, with Elixir's comment", %{tmp_dir: dir} do
      write!(
        dir,
        @generator_test,
        "  test \"written\" do\n    for locale <- locales() do\n      assert written?(locale)\n    end\n  end\n"
      )

      opts = git!(dir, diff(@generator_test, 3), "")

      error = assert_raise Mix.Error, fn -> Lessons.check!(opts) end
      assert error.message =~ "1 line(s) break an Android lesson added against main"
      assert error.message =~ "with a `# lesson-ok: <reason>` comment"

      assert_received {:mix_shell, :info,
                       [
                         "#{@generator_test}:2: [exunit-loop-over-cases] for locale <- locales() do"
                       ]}

      assert_received {:mix_shell, :info, ["  Collect the failing cases into a list" <> _]}
    end

    test "names both comments when Kotlin and Elixir lines break a lesson", %{tmp_dir: dir} do
      write!(dir, @core, "println(token)\n")
      write!(dir, @task_test, "    for key <- keys, do: assert(key)\n")
      opts = git!(dir, "", "#{@core}\n#{@task_test}\n")

      error = assert_raise Mix.Error, fn -> Lessons.check!(opts) end

      assert error.message =~
               "with a `// lesson-ok: <reason>` or `# lesson-ok: <reason>` comment"
    end

    test "leaves lines the branch did not add", %{tmp_dir: dir} do
      write!(dir, @core, "println(old)\n    val a = 1\n")
      opts = git!(dir, diff(@core, 2), "")

      assert Lessons.check!(opts) == :ok
      assert_received {:mix_shell, :info, ["The Android lessons hold"]}
    end

    test "compares with --base", %{tmp_dir: dir} do
      opts = git!(dir, "", "")

      assert Lessons.check!([{:base, "origin/main"} | opts]) == :ok
      assert called?(dir, ~r/^git diff .* origin\/main -- #{@checked}$/)
    end

    test "checks every Kotlin and Gradle file with --all, but not build output", %{tmp_dir: dir} do
      write!(dir, @core, "println(old)\n")
      write!(dir, @gradle, "kapt(libs.hilt.compiler)\n")
      write!(dir, "mobile/android/core/network/build/generated/X.kt", "println(built)\n")
      write!(dir, @lessons_test, "    for key <- keys, do: assert(key)\n")
      write!(dir, "test/mix/tasks/android/support.exs", "    for key <- keys, do: assert(key)\n")
      opts = git!(dir, "", "")

      error = assert_raise Mix.Error, fn -> Lessons.check!([{:all, true} | opts]) end
      assert error.message =~ "3 line(s) break an Android lesson."
      assert_received {:mix_shell, :info, ["#{@lessons_test}:1: [exunit-loop-over-cases] " <> _]}
      assert_received {:mix_shell, :info, ["#{@core}:1: [logging] println(old)"]}
      assert_received {:mix_shell, :info, ["#{@gradle}:1: [kapt] kapt(libs.hilt.compiler)"]}
      refute called?(dir, ~r/^git/)
    end

    test "says it checked nothing without git", %{tmp_dir: dir} do
      assert dir |> stub_tools!() |> Lessons.check!() == :ok

      assert_received {:mix_shell, :info,
                       ["The Android lessons were not checked: git is not installed"]}
    end

    test "says it checked nothing when git fails", %{tmp_dir: dir} do
      opts = stub_tools!(dir, %{"git" => "exit 128"})

      assert Lessons.check!(opts) == :ok

      assert_received {:mix_shell, :info,
                       ["The Android lessons were not checked: git diff exited 128"]}
    end

    test "runs as a mix task", %{tmp_dir: dir} do
      File.cd!(dir, fn ->
        Mix.Tasks.Android.Lessons.run(["--all"])
      end)

      assert_received {:mix_shell, :info, ["The Android lessons hold"]}
    end
  end

  defp ids(path, line), do: path |> Lessons.check_file(line, :all) |> Enum.map(& &1.rule.id)

  defp lines(path, source, wanted),
    do: path |> Lessons.check_file(source, wanted) |> Enum.map(& &1.line)

  defp scopes do
    [
      :ui,
      :app,
      :design_system,
      :core,
      :test,
      :test_fixtures,
      :build_logic,
      :gradle,
      :generator_test
    ]
  end

  # The checked-in skill, never a worktree's copy under .claude/worktrees/.
  defp skill_file(skill), do: Path.expand("../../../../.claude/skills/#{skill}/SKILL.md", __DIR__)

  defp write!(dir, path, source) do
    path = Path.join(dir, path)
    path |> Path.dirname() |> File.mkdir_p!()
    File.write!(path, source)
  end

  # A diff that adds one line of `path`.
  defp diff(path, line) do
    """
    diff --git a/#{path} b/#{path}
    --- a/#{path}
    +++ b/#{path}
    @@ -#{line - 1},0 +#{line} @@
    +added
    """
  end

  defp git!(dir, diff, untracked) do
    dir |> Path.join("diff") |> File.write!(diff)
    dir |> Path.join("untracked") |> File.write!(untracked)

    stub_tools!(dir, %{
      "git" =>
        ~s(case "$1" in diff\) cat "#{dir}/diff";; ls-files\) cat "#{dir}/untracked";; esac)
    })
  end
end
