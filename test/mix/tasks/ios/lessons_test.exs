defmodule Mix.Tasks.Ios.LessonsTest do
  # async: false — swaps the process-wide Mix shell.
  use ExUnit.Case, async: false

  import Kanban.IosTools

  alias Mix.Ios.Lessons

  @moduletag :tmp_dir

  @app "mobile/ios/Stride/Features/Boards/BoardsView.swift"
  @kit "mobile/ios/StrideKit/Sources/StrideKit/API/APIClient.swift"
  @unit "mobile/ios/StrideTests/BoardsModelTests.swift"
  @kit_unit "mobile/ios/StrideKit/Tests/StrideKitTests/CacheTests.swift"
  @ui "mobile/ios/StrideUITests/BoardsUITests.swift"
  @skills ~w(stride-ios stride-ios-testing stride-ios-versions stride-ios-design stride-ios-data)

  setup do
    previous_shell = Mix.shell()
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(previous_shell) end)
    :ok
  end

  # Each lesson with a line that breaks it, where it applies.
  @broken [
    {"fixed-separator", @app, ~S|let text = parts.joined(separator: ", ")|},
    {"fixed-separator", @app, ~S|return [a, b].joined(separator: " ")|},
    {"list-unit", @app, ~S|parts.formatted(.list(type: .unit, width: .narrow))|},
    {"plus-count", @kit, ~S|let delta = "+\(count)"|},
    {"literal-text", @app, ~S|Text("Boards")|},
    {"literal-text", @app, ~S|Button("Retry") { model.load() }|},
    {"literal-text", @app, ~S|.accessibilityLabel("Board picker")|},
    {"literal-text", @app, ~S|.navigationTitle("Boards")|},
    {"hard-coded-colour", @app, ~S|.foregroundStyle(Color.red)|},
    {"hard-coded-colour", @app, ~S|.foregroundStyle(.secondary)|},
    {"hard-coded-colour", @app, ~S|.background(Color(red: 1, green: 0, blue: 0))|},
    {"hard-coded-colour", @app, ~S|let tint = UIColor(white: 0.5, alpha: 1)|},
    {"hard-coded-font", @app, ~S|.font(.system(size: 14))|},
    {"hard-coded-font", @app, ~S|.font(.headline)|},
    {"hard-coded-font", @app, ~S|let font = Font.custom("Inter", size: 12)|},
    {"line-limit-one", @app, ~S|.lineLimit(1)|},
    {"periodic-timeline", @app, ~S|TimelineView(.periodic(from: .now, by: 60)) { _ in|},
    {"manual-binding", @app, ~S|Binding(get: { model.tab }, set: { model.select($0) })|},
    {"deprecated-swiftui", @app, ~S|NavigationView {|},
    {"deprecated-swiftui", @app, ~S|.cornerRadius(8)|},
    {"deprecated-swiftui", @app, ~S|.foregroundColor(.ink)|},
    {"deprecated-swiftui", @app, ~S|.onChange(of: value, perform: reload)|},
    {"task-in-on-appear", @app, ~S|.onAppear { Task { await model.load() } }|},
    {"focus-on-open", @app, ~S|.onAppear { isEditing = true }|},
    {"focus-on-open", @app, ~S|.onAppear { isFieldFocused = true }|},
    {"generic-body", @app, ~S|struct Card<Body: View>: View {|},
    {"logging", @app, ~S|print(token)|},
    {"logging", @kit, ~S|NSLog("refresh %@", refresh)|},
    {"logging", @kit, ~S|debugPrint(signature)|},
    {"unchecked-sendable", @kit, ~S|final class Box: @unchecked Sendable {|},
    {"main-queue", @app, ~S|DispatchQueue.main.async { self.load() }|},
    {"force-try", @app, ~S|let data = try! encoder.encode(value)|},
    {"force-try", @ui, ~S|let url = try! XCTUnwrap(link)|},
    {"expect-not", @unit, ~S|#expect(!model.isLoading)|},
    {"expect-not", @kit_unit, ~S|#expect( !cache.isEmpty)|},
    {"xctest-unit-test", @unit, ~S|import XCTest|},
    {"sleep-in-test", @ui, ~S|sleep(2)|},
    {"sleep-in-test", @unit, ~S|Thread.sleep(forTimeInterval: 1)|},
    {"index-through-default", @unit, ~S|let first = (model.cards ?? [])[0]|},
    {"precondition-in-test", @unit, ~S|onSend: { _ in preconditionFailure("no call") }|},
    {"await-try", @unit, ~S|await try model.load()|},
    {"await-try", @app, ~S|let page = await try api.page()|},
    {"expect-key-path-predicate", @unit, ~S|#expect(content.groups.allSatisfy(\.showsEmpty))|},
    {"expect-key-path-predicate", @kit_unit,
     ~S|let row = try #require(rows.first(where: \.isOpen))|},
    {"mutex-before-ios-18", @unit, ~S|let sent = Mutex<[String]>([])|},
    {"mutex-before-ios-18", @kit, ~S|import Synchronization|},
    {"wait-for-app-to-leave", @ui,
     ~S|XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))|},
    {"wait-for-app-to-leave", @ui,
     ~S|predicate: NSPredicate(format: "state != %d", XCUIApplication.State.runningForeground.rawValue),|},
    {"flick-before-audit", @ui, ~S|start.press(forDuration: 0.05, thenDragTo: end)|},
    {"unknown-text-size", @ui,
     ~S|let app = openFile(locale: "de", textSize: "UICTContentSizeCategoryExtraExtraExtraLarge")|},
    {"unknown-text-size", @ui, ~S|launchSignedIn(textSize: "UICTContentSizeCategoryLarge")|}
  ]

  for {{id, path, line}, index} <- Enum.with_index(@broken) do
    test "#{index}: #{id} catches #{line}" do
      assert ids(unquote(path), unquote(line)) == [unquote(id)]
    end
  end

  # Lines that are close to a lesson but keep it.
  @kept [
    {@app, ~S|parts.formatted(.list(type: .and, width: .narrow).locale(locale))|},
    {@app, ~S|let reading = parts.joined(separator: " · ")|},
    {@kit, ~S|query.joined(separator: "&")|},
    {@app, ~S|Text(.boardsTitle)|},
    {@app, ~S|Text(verbatim: board.name)|},
    {@app, ~S|Text(count, format: .number)|},
    {@app, ~S|field.typeText("Keep it")|},
    {@app, ~S|.foregroundStyle(ColorToken.ink2.color)|},
    {@app, ~S|.background(Color(.stDoneSoft))|},
    {@app, ~S|.textStyle(.body)|},
    {@app, ~S|.lineLimit(2)|},
    {@app, ~S|TimelineView(.everyMinute) { _ in|},
    {@app, ~S|.clipShape(.rect(cornerRadius: Radius.lg))|},
    {@app, ~S|.task { await model.load() }|},
    {@app, ~S|.onAppear { isShowing = true }|},
    {@app, ~S|.onAppear { isEditing = false }|},
    {@app, ~S|struct Card<Content: View>: View {|},
    {@app, ~S|blueprint(value)|},
    {@app, ~S|logger.print(value)|},
    {@kit, ~S|let value = try? decoder.decode(T.self, from: data)|},
    {@unit, ~S|#expect(model.isLoading == false)|},
    {@unit, ~S|#expect(a != b)|},
    {@unit, ~S|import Testing|},
    {@unit, ~S|try await Task.sleep(for: .milliseconds(5))|},
    {@unit, ~S|let first = try #require(model.cards.first)|},
    {@unit, ~S|try await model.load()|},
    {@unit, ~S|#expect(content.groups.allSatisfy { $0.showsEmpty })|},
    {@unit, ~S|let open = rows.filter(\.isOpen)|},
    {@unit, ~S|let asked = OSAllocatedUnfairLock(initialState: false)|},
    {@app, ~S|let lock = MutexBox(value: 0)|},
    {@ui, ~S|XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 30))|},
    {@ui,
     ~S|start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.6)|},
    {@ui, ~S|let app = openFile(locale: "de", textSize: "UICTContentSizeCategoryXXXL")|},
    {@ui, ~S|launchSignedIn(textSize: "UICTContentSizeCategoryAccessibilityXXXL")|},
    {@ui, ~S|/// `-UIPreferredContentSizeCategoryName UICTContentSizeCategoryL`, the default.|}
  ]

  for {{path, line}, index} <- Enum.with_index(@kept) do
    test "#{index}: keeps #{line}" do
      assert ids(unquote(path), unquote(line)) == []
    end
  end

  describe "scopes" do
    test "a lesson applies only to its own folders" do
      assert ids(@unit, ~S|dump(key, to: &dumped)|) == []
      assert ids(@ui, ~S|print(Self.describe(issue))|) == []

      assert ids("mobile/ios/StrideTests/SnapshotTests.swift", ~S|Color.white.frame(height: 10)|) ==
               []

      assert ids(@ui, ~S|import XCTest|) == []
      assert ids(@app, ~S|#expect(!value)|) == []
    end

    test "generated files, other files and other folders are not checked" do
      assert Lessons.path_scopes("mobile/ios/Stride/DesignSystem/L10n.swift") == []
      assert Lessons.path_scopes("mobile/ios/Stride/DesignSystem/DesignTokens.swift") == []
      assert Lessons.path_scopes("mobile/ios/Stride/Resources/Info.plist") == []
      assert Lessons.path_scopes("mobile/ios/Scripts/Tool.swift") == []
      assert Lessons.path_scopes("lib/kanban/mobile/strings.ex") == []
    end

    test "each folder has its own scope" do
      assert Lessons.path_scopes(@app) == [:app]
      assert Lessons.path_scopes(@kit) == [:kit]
      assert Lessons.path_scopes(@unit) == [:unit_test]
      assert Lessons.path_scopes(@kit_unit) == [:unit_test]
      assert Lessons.path_scopes(@ui) == [:ui_test]
    end
  end

  describe "check_file/3" do
    test "a lesson-ok comment with a reason keeps the line, on it or above it" do
      source = """
      .lineLimit(1) // lesson-ok: a one-word chip
      // lesson-ok: the Now filter's layout
      .lineLimit(1)
      .lineLimit(1) // lesson-ok:
      // lesson-ok:
      .lineLimit(1)
      """

      assert lines(@app, source, :all) == [4, 6]
    end

    test "a comment is not checked" do
      source = """
      /// Joined with `joined(separator: ", ")` before W2797.
      // print(token)
       * .lineLimit(1)
      """

      assert lines(@app, source, :all) == []
    end

    test "only the lines asked for are checked" do
      source = """
      .lineLimit(1)
      Text(.title)
      .lineLimit(1)
      """

      assert lines(@app, source, [2, 3]) == [3]
    end

    test "a finding names its file, line, text and lesson" do
      assert [finding] = Lessons.check_file(@app, "  let a = 1\n    print(a)\n", :all)
      assert %{path: @app, line: 2, text: "print(a)"} = finding
      assert finding.rule.id == "logging"
      assert finding.rule.lesson =~ "stride-ios"
    end

    test "every lesson has an id, a message and a source" do
      rules = Lessons.rules()

      assert length(rules) == length(Enum.uniq_by(rules, & &1.id))

      for rule <- rules do
        assert rule.message != "" and rule.lesson != ""
        assert rule.scopes != [] and Enum.all?(rule.scopes, &(&1 in scopes()))
      end
    end

    test "every lesson is tagged in one stride-ios checklist, and every tag names a lesson" do
      tags =
        for skill <- @skills,
            [_, id] <- Regex.scan(~r/`lesson:([a-z0-9-]+)`/, File.read!(skill_file(skill))),
            do: {id, skill}

      ids = Enum.map(Lessons.rules(), & &1.id)

      assert tags |> Enum.map(&elem(&1, 0)) |> Enum.sort() == Enum.sort(ids),
             "tag each lesson once as `lesson:<id>` in a stride-ios SKILL.md checklist"

      for rule <- Lessons.rules() do
        {_, skill} = List.keyfind(tags, rule.id, 0)

        assert String.starts_with?(rule.lesson, skill <> ","),
               "#{rule.id}'s source names #{skill}"
      end
    end
  end

  describe "added_lines/1" do
    test "reads each file's added lines from a diff" do
      diff = """
      diff --git a/mobile/ios/Stride/A.swift b/mobile/ios/Stride/A.swift
      index 1111111..2222222 100644
      --- a/mobile/ios/Stride/A.swift
      +++ b/mobile/ios/Stride/A.swift
      @@ -3,0 +4,2 @@ struct A {
      +    let b = 1
      +    let c = 2
      @@ -10 +12 @@ struct A {
      -    let old = 1
      +    let new = 1
      diff --git a/mobile/ios/Stride/Gone.swift b/mobile/ios/Stride/Gone.swift
      deleted file mode 100644
      --- a/mobile/ios/Stride/Gone.swift
      +++ /dev/null
      @@ -1,2 +0,0 @@
      -let gone = 1
      -let also = 2
      diff --git a/mobile/ios/Stride/New.swift b/mobile/ios/Stride/New.swift
      new file mode 100644
      --- /dev/null
      +++ b/mobile/ios/Stride/New.swift
      @@ -0,0 +1 @@
      +let added = 1
      \\ No newline at end of file
      """

      assert Lessons.added_lines(diff) == %{
               "mobile/ios/Stride/A.swift" => [4, 5, 12],
               "mobile/ios/Stride/New.swift" => [1]
             }
    end

    test "an empty diff has no lines" do
      assert Lessons.added_lines("") == %{}
    end
  end

  describe "mix ios.lessons" do
    test "fails naming each added line that breaks a lesson", %{tmp_dir: dir} do
      write!(
        dir,
        @app,
        "struct A {\n    let old = 1\n    let text = parts.joined(separator: \", \")\n}\n"
      )

      write!(dir, @kit, "print(token)\n")
      opts = git!(dir, diff(@app, 3), @kit)

      error = assert_raise Mix.Error, fn -> Lessons.check!(opts) end
      assert error.message =~ "2 line(s) break an iOS lesson added against main"
      assert error.message =~ "lesson-ok"

      assert_received {:mix_shell, :info, ["#{@app}:3: [fixed-separator] " <> _]}
      assert_received {:mix_shell, :info, ["#{@kit}:1: [logging] print(token)"]}
      assert_received {:mix_shell, :info, ["  The app does not log" <> _]}

      assert called?(
               dir,
               ~r/^git diff -U0 --no-color --no-ext-diff --no-renames main -- mobile\/ios$/
             )

      assert called?(dir, ~r/^git ls-files --others --exclude-standard -- mobile\/ios$/)
    end

    test "leaves lines the branch did not add", %{tmp_dir: dir} do
      write!(dir, @app, "print(old)\nlet a = 1\n")
      opts = git!(dir, diff(@app, 2), "")

      assert Lessons.check!(opts) == :ok
      assert_received {:mix_shell, :info, ["The iOS lessons hold"]}
    end

    test "compares with --base", %{tmp_dir: dir} do
      opts = git!(dir, "", "")

      assert Lessons.check!([{:base, "origin/main"} | opts]) == :ok
      assert called?(dir, ~r/^git diff .* origin\/main -- mobile\/ios$/)
    end

    test "checks every line of every Swift file with --all", %{tmp_dir: dir} do
      write!(dir, @app, "print(old)\n")
      write!(dir, "mobile/ios/build/Derived/X.swift", "print(built)\n")
      opts = git!(dir, "", "")

      error = assert_raise Mix.Error, fn -> Lessons.check!([{:all, true} | opts]) end
      assert error.message =~ "1 line(s) break an iOS lesson."
      assert_received {:mix_shell, :info, ["#{@app}:1: [logging] print(old)"]}
      refute called?(dir, ~r/^git/)
    end

    test "says it checked nothing without git", %{tmp_dir: dir} do
      assert dir |> stub_tools!() |> Lessons.check!() == :ok

      assert_received {:mix_shell, :info,
                       ["The iOS lessons were not checked: git is not installed"]}
    end

    test "says it checked nothing when git fails", %{tmp_dir: dir} do
      opts = stub_tools!(dir, %{"git" => "exit 128"})

      assert Lessons.check!(opts) == :ok

      assert_received {:mix_shell, :info,
                       ["The iOS lessons were not checked: git diff exited 128"]}
    end

    test "runs as a mix task", %{tmp_dir: dir} do
      File.cd!(dir, fn ->
        Mix.Tasks.Ios.Lessons.run(["--all"])
      end)

      assert_received {:mix_shell, :info, ["The iOS lessons hold"]}
    end
  end

  defp ids(path, line), do: path |> Lessons.check_file(line, :all) |> Enum.map(& &1.rule.id)

  defp lines(path, source, wanted),
    do: path |> Lessons.check_file(source, wanted) |> Enum.map(& &1.line)

  defp scopes, do: [:app, :kit, :unit_test, :ui_test]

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
