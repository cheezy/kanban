defmodule Mix.Tasks.Android.LessonsReviewTest do
  @moduledoc """
  The lessons that turn the Android reviewer's repeat findings into checks:
  a decision, a sentence choice or formatting in a composable, a handler that
  does nothing, a doc comment that lists, and a screenshot test that leaves a
  state unshot.
  """
  use ExUnit.Case, async: true

  alias Mix.Android.DocLength
  alias Mix.Android.Lessons
  alias Mix.Android.ScreenshotCoverage

  @kotlin "src/main/kotlin/com/stridelikeaboss"
  @ui "mobile/android/feature/now/#{@kotlin}/feature/now/NowScreen.kt"
  @model "mobile/android/feature/now/#{@kotlin}/feature/now/NowViewModel.kt"
  @design "mobile/android/core/designsystem/#{@kotlin}/core/designsystem/component/Pill.kt"
  @core "mobile/android/core/data/#{@kotlin}/core/data/Repository.kt"
  @screenshots "mobile/android/feature/now/src/test/kotlin/NowScreenshotTest.kt"
  @unit_test "mobile/android/feature/now/src/test/kotlin/NowViewModelTest.kt"

  # A line inside a file that declares a composable.
  defp in_composable(line), do: "@Composable\ninternal fun NowScreen() {\n#{line}\n}\n"

  defp ids(path, source), do: ids_at(path, source, :all)

  defp ids_at(path, source, lines),
    do: path |> Lessons.check_file(source, lines) |> Enum.map(& &1.rule.id) |> Enum.uniq()

  # A doc comment of `lines` lines, its `/**` and `*/` included.
  defp doc(lines), do: "/**\n" <> String.duplicate(" * x\n", lines - 2) <> " */\n"

  # Each view lesson with a line that breaks it inside a composable.
  @broken_in_view [
    {"view-sentence-choice", ~S|    Text(if (state.late) stringResource(R.string.late) else "")|},
    {"view-sentence-choice", ~S|    } else stringResource(R.string.now_idle)|},
    {"view-sentence-choice", ~S|        Hook.Failed -> stringResource(R.string.hook_failed)|},
    {"view-sentence-choice",
     ~S|        Hook.Passed -> pluralStringResource(R.plurals.hooks, n, n)|},
    {"view-sentence-choice", ~S|    val id = if (failed) R.string.failed else R.string.passed|},
    {"view-decision", ~S|        enabled = state.text.isNotBlank() && !state.sending,|},
    {"view-decision", ~S|        enabled = !state.busy,|},
    {"view-decision", ~S|        enabled = state.count > 0,|},
    {"view-decision", ~S|        enabled = state.status == Status.Ready,|},
    {"view-decision", ~S|        enabled = state.items.isNotEmpty(),|},
    {"view-formatting", ~S|    val label = "${state.done}/${state.total}"|},
    {"view-formatting", ~S|    val time = String.format("%.1f s", seconds)|},
    {"view-formatting", ~S|    val time = "%.1f".format(seconds)|},
    {"view-formatting", ~S|    val text = NumberFormat.getInstance().format(count)|},
    {"view-formatting", ~S|    val text = count.toString() + " s"|},
    {"view-formatting", ~S|    val day = DateTimeFormatter.ofPattern("d MMM").format(date)|},
    {"text-style-copy",
     ~S|    style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold),|},
    {"text-style-copy", ~S|    style = StrideTextStyles.segment.copy(fontSize = segmentSize),|},
    {"text-style-copy",
     ~S|    style = MaterialTheme.typography.bodySmall.copy(color = ink, lineHeight = 18.sp)|},
    {"text-style-copy", ~S|    style = StrideTextStyles.label.copy(letterSpacing = 0.4.sp)|}
  ]

  for {{id, line}, index} <- Enum.with_index(@broken_in_view) do
    test "#{index}: #{id} catches #{line}" do
      assert ids(@ui, in_composable(unquote(line))) == [unquote(id)]
    end
  end

  # Lines close to a view lesson that keep it.
  @kept_in_view [
    ~S|    Text(stringResource(state.headline))|,
    ~S|        null -> stringResource(text.resource, *args)|,
    ~S|        else -> pluralStringResource(text.resource, quantity, *args)|,
    ~S|        enabled = state.canApprove,|,
    ~S|        enabled = enabled,|,
    ~S|    Modifier.testTag("hook-$index")|,
    ~S|    items(state.hooks, key = { "hook-${it.id}" }) { hook -> HookRow(hook) }|,
    ~S|    Text(state.elapsed)|,
    ~S|    Text(stringResource(R.string.elapsed, state.seconds))|,
    ~S|    style = MaterialTheme.typography.bodySmall.copy(color = ink)|,
    ~S|    style = StrideTextStyles.label,|
  ]

  for {line, index} <- Enum.with_index(@kept_in_view) do
    test "#{index}: the view lessons keep #{line}" do
      assert ids(@ui, in_composable(unquote(line))) == []
    end
  end

  describe "the view lessons" do
    test "apply only to a file that declares a composable" do
      line = ~S|    val label = if (late) R.string.late else R.string.on_time|
      assert ids(@model, "internal class NowViewModel {\n#{line}\n}\n") == []
      assert ids(@model, "internal class NowViewModel {\n    val s = \"${a}/${b}\"\n}\n") == []
      assert ids(@model, "    enabled = !busy,\n") == []
    end

    test "leave the design system's components and the core modules alone" do
      line = ~S|        enabled = enabled && !loading,|
      assert ids(@design, in_composable(line)) == []
      assert ids(@core, in_composable(~S|    val s = "${a}/${b}"|)) == []
    end

    test "text-style-copy holds the design system's composables too" do
      line = ~S|    style = StrideTextStyles.segment.copy(fontSize = 13.5.sp),|
      assert ids(@design, in_composable(line)) == ["text-style-copy"]
      assert ids(@design, "internal object Styles {\n#{line}\n}\n") == []
    end

    test "a lesson-ok comment keeps the line" do
      line =
        ~S|        enabled = !state.busy, // lesson-ok: the busy flag is the model's own Boolean|

      assert ids(@ui, in_composable(line)) == []
    end
  end

  describe "empty-click" do
    for line <- [
          ~S|        Button(onClick = {}) {|,
          ~S|        onClick = { },|,
          ~S|        onLongClick = {},|,
          ~S|    Modifier.clickable {}|,
          ~S|    Modifier.clickable(enabled = true) { }|
        ] do
      test "catches #{line}" do
        assert ids(@ui, unquote(line)) == ["empty-click"]
        assert ids(@design, unquote(line)) == ["empty-click"]
      end
    end

    test "keeps a handler that acts, a preview's screen callback and a slot's default" do
      assert ids(@ui, ~S|        onClick = onApprove,|) == []
      assert ids(@ui, ~S|        onClick = { onApprove(task.id) },|) == []
      assert ids(@ui, ~S|    NowScreen(state, onOpenStore = {})|) == []
      assert ids(@ui, ~S|    now: @Composable () -> Unit = {}|) == []
    end

    test "leaves the tests alone" do
      assert ids(@unit_test, ~S|        Button(onClick = {}) {|) == []
    end
  end

  describe "doc-list" do
    for line <- [
          ~S| * - the claim, then the hooks|,
          ~S| * 1. the claim|,
          ~S| * 2) the hooks|,
          ~S| *   + the hooks|,
          ~S| * • the hooks|
        ] do
      test "catches #{line}" do
        assert ids(@core, unquote(line)) == ["doc-list"]
        assert ids(@ui, unquote(line)) == ["doc-list"]
      end
    end

    test "keeps a doc that gives its purpose and one rule" do
      assert ids(@core, ~S| * The task's hooks, in the order the server ran them.|) == []
      assert ids(@core, ~S| * Each encryption has a fresh IV from the Keystore.|) == []
      assert ids(@core, ~S|/** A hook's result; a hook that never ran has none. */|) == []
      assert ids(@core, ~S| * -1 means no limit.|) == []
      assert ids(@core, ~S| */|) == []
    end

    test "leaves line comments, code and the tests alone" do
      assert ids(@core, ~S|// - each row is a hook|) == []
      assert ids(@core, ~S|    val a = b - 1|) == []
      assert ids(@unit_test, ~S| * - the claim|) == []
    end

    test "a lesson-ok in the comment line keeps it" do
      assert ids(@core, ~S| * - the claim lesson-ok: the server's own numbered steps|) == []
      assert ids(@core, ~S| * - the claim lesson-ok:|) == ["doc-list"]
    end
  end

  describe "doc-count" do
    for line <- [
          ~S| * Two sunken rows while the roster loads.|,
          ~S|/** The three sides the Agents switch shows. */|,
          ~S| * lays out its five columns in order|,
          ~S|    /** How the bar lays out its three buttons. */|,
          ~S|/** Sets the nine switches at once. */|,
          ~S| * The nine push events a person can turn on.|,
          ~S| * four decisions, then the rest|,
          ~S| * and five updates after them|,
          ~S| * One of the two kinds a wait has, or two types.|,
          ~S|/** Reads the two modes. */|,
          ~S| * Creates the nine notification channels.|
        ] do
      test "catches #{line}" do
        assert ids(@core, unquote(line)) == ["doc-count"]
        assert ids(@ui, unquote(line)) == ["doc-count"]
      end
    end

    test "keeps a doc that names the thing or links the constant" do
      assert ids(@core, ~S| * Sunken rows while the roster loads, [SKELETON_ROWS] of them.|) == []
      assert ids(@core, ~S| * One page of a column, 100 cards at most.|) == []
      assert ids(@core, ~S| * Tells apart two agents with one name.|) == []
      assert ids(@core, ~S| * The sides the Agents switch shows, in the board's order.|) == []
      assert ids(@core, ~S|/** Sets every push switch at once. */|) == []
      assert ids(@core, ~S| * The push events a person can turn on, decisions first.|) == []
      assert ids(@core, ~S| * An agent that has waited two minutes.|) == []
    end

    test "leaves line comments, code and the tests alone" do
      assert ids(@core, ~S|// two rows while it loads|) == []
      assert ids(@core, ~S|    val label = "three rows"|) == []
      assert ids(@unit_test, ~S| * Two sunken rows while it loads.|) == []
    end

    test "a lesson-ok in the comment line keeps it" do
      assert ids(
               @core,
               ~S| * The five lines an approval signs lesson-ok: the signed payload's spec|
             ) ==
               []
    end
  end

  describe "doc-length" do
    test "names a doc comment over eight lines at its first line" do
      source = "package a\n\n" <> doc(9) <> "internal class A\n"

      assert DocLength.too_long(source) ==
               [{3, "a doc comment of 9 lines (at most 8)", Enum.to_list(3..11)}]

      assert [%{line: 3, rule: %{id: "doc-length"}}] = Lessons.check_file(@core, source, :all)
    end

    test "keeps a doc of eight lines, a one-line doc and a block comment" do
      assert DocLength.too_long(doc(8) <> "/** One line. */\n") == []
      assert DocLength.too_long("/*\n" <> String.duplicate(" * x\n", 9) <> " */\n") == []
    end

    test "finds each long doc in a file, and one left open at the end" do
      open = "/**\n" <> String.duplicate(" * x\n", 7) <> " * x"
      source = doc(9) <> "class A\n" <> doc(3) <> "class B\n" <> open

      assert [{1, _, _}, {15, "a doc comment of 9 lines (at most 8)", _}] =
               DocLength.too_long(source)
    end

    test "is checked when the branch adds a line of the doc, and kept by a lesson-ok above it" do
      source = "package a\n\n" <> doc(9) <> "internal class A\n"

      assert ids_at(@core, source, [5]) == ["doc-length"]
      assert ids_at(@core, source, [12]) == []
      assert ids(@core, "// lesson-ok: the wire format's fields\n" <> doc(9)) == []
      assert ids(@unit_test, doc(9)) == []
    end
  end

  describe "screenshot-coverage" do
    test "keeps a test that shoots each state in all eight forms" do
      assert missing(forms("") ++ forms("state = LOADING")) == []
      assert ids(@screenshots, "" |> forms() |> screenshot_test()) == []
    end

    test "names each state that lacks a form, at its first shot" do
      default_shots = "" |> forms() |> Enum.drop(1)
      now_shots = "NOW" |> forms() |> Enum.take(7)

      assert [{first_default, default, default_lines}, {first_now, now, now_lines}] =
               missing(default_shots ++ now_shots)

      assert default == "the default state has no light at 100% on the phone"
      assert now == "state `NOW` has no dark at 200% on the tablet"
      assert {length(default_lines), length(now_lines)} == {7, 7}
      assert first_default == Enum.min(default_lines)
      assert first_now == Enum.min(now_lines)
      assert Enum.max(default_lines) < first_now
    end

    test "reads the qualifiers above each shot, and a trailing lambda as the state" do
      shot = """
          @Config(qualifiers = PHONE)
          fun pillsLight() = capture(darkTheme = false) { PillsGallery() }
      """

      assert [{_line, text, _lines}] = missing([shot])
      assert text =~ "state `{ PillsGallery() }` has no light at 100% on the tablet"
      assert text =~ "no dark at 200% on the tablet"
      refute text =~ "light at 100% on the phone"
    end

    test "counts a tablet by name or width, and 200% as LARGEST or 2f" do
      shot = """
          @Config(qualifiers = "de-w1280dp-h800dp-mdpi")
          fun t() = capture(darkTheme = true, fontScale = 2f)
      """

      assert [{_line, text, _lines}] = missing([shot])
      refute text =~ "dark at 200% on the tablet"
    end

    test "skips the helper's own definition and a file with no screenshot" do
      helper = "    private fun capture(darkTheme: Boolean, fontScale: Float = 1f) {\n"
      assert missing(forms("") ++ [helper]) == []
      assert ScreenshotCoverage.missing("fun t() = capture(darkTheme = true)\n") == []
    end

    test "is checked through mix android.lessons in the tests only" do
      source = "" |> forms() |> Enum.drop(1) |> screenshot_test()
      assert [finding] = Lessons.check_file(@screenshots, source, :all)
      assert finding.rule.id == "screenshot-coverage"
      assert finding.text =~ "light at 100% on the phone"
      assert ids(@ui, source) == []
    end

    test "is checked when the branch adds a shot of the state, and kept by a lesson-ok above it" do
      default_shots = "" |> forms() |> Enum.drop(1)
      source = screenshot_test(default_shots ++ forms("NOW"))
      [{line, _text, shots}] = ScreenshotCoverage.missing(source)

      now_shot =
        source |> String.split("\n") |> Enum.find_index(&(&1 =~ "capture(NOW")) |> Kernel.+(1)

      assert ids_at(@screenshots, source, [List.last(shots)]) == ["screenshot-coverage"]
      assert ids_at(@screenshots, source, [now_shot]) == []
      assert ids_at(@screenshots, source, [1]) == []

      kept =
        source
        |> String.split("\n")
        |> List.insert_at(
          line - 1,
          "    // lesson-ok: the light phone image is the default's own test"
        )
        |> Enum.join("\n")

      assert Lessons.check_file(@screenshots, kept, :all) == []
    end
  end

  defp missing(shots), do: shots |> screenshot_test() |> ScreenshotCoverage.missing()

  # The eight shots of one state, each under its own qualifiers.
  defp forms(state) do
    args = if state == "", do: "", else: "#{state}, "

    for dark <- [false, true], largest <- [false, true], tablet <- [false, true] do
      device = if tablet, do: "TABLET", else: "PHONE"
      scale = if largest, do: ", fontScale = LARGEST", else: ""

      """
          @Config(qualifiers = #{device})
          fun shot#{:erlang.unique_integer([:positive])}() = capture(#{args}darkTheme = #{dark}#{scale})
      """
    end
  end

  defp screenshot_test(shots) do
    """
    @RunWith(AndroidJUnit4::class)
    internal class NowScreenshotTest {
    #{Enum.join(shots, "\n")}
        private fun shoot() = compose.onRoot().captureRoboImage(roborazziOptions = StrideRoborazzi.options)
    }
    """
  end
end
