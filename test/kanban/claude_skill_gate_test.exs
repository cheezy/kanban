defmodule Kanban.ClaudeSkillGateTest do
  @moduledoc """
  Tests `.claude/hooks/skill_gate.py`, the Claude Code hook that refuses an
  edit until the skills `.claude/skill-map.json` names for the file are loaded
  in the current context (docs/claude-skill-gate.md).

  Each test builds a project root, a home with a plugin cache and a session
  transcript in its tmp dir, then runs the script the way `skill-gate.sh`
  does, with the hook input on stdin. Skipped, with the reason shown, when
  `python3` is not installed.
  """
  use ExUnit.Case, async: true

  import Kanban.HookRepo, only: [git!: 2]

  @moduletag :tmp_dir

  @python System.find_executable("python3")
  @script Path.expand("../../.claude/hooks/skill_gate.py", __DIR__)
  @map Path.expand("../../.claude/skill-map.json", __DIR__)

  @project_skills ~w(stride-ios stride-ios-testing stride-ios-design stride-ios-data
                     stride-ios-versions stride-android stride-android-testing
                     stride-android-design stride-android-data stride-development-guidelines
                     phoenix-framework)
  # {marketplace, plugin, skill, layout}: plugins keep a skill under skills/ or at the top.
  @plugin_skills [
                   {"swiftui-agent-skill", "swiftui-pro", "swiftui-pro", :top},
                   {"swift-testing-agent-skill", "swift-testing-pro", "swift-testing-pro",
                    :skills},
                   {"swift-concurrency-agent-skill", "swift-concurrency-pro",
                    "swift-concurrency-pro", :skills},
                   {"swiftdata-agent-skill", "swiftdata-pro", "swiftdata-pro", :skills},
                   {"elixir-claude-optimization", "elixir-phoenix-guide", "elixir-essentials",
                    :skills},
                   {"elixir-claude-optimization", "elixir-phoenix-guide", "testing-essentials",
                    :skills},
                   {"elixir-claude-optimization", "elixir-phoenix-guide",
                    "phoenix-liveview-essentials", :skills},
                   {"elixir-claude-optimization", "elixir-phoenix-guide",
                    "ecto-migrations-safety", :skills}
                 ] ++
                   for(
                     skill <-
                       ~w(android-dev compose kotlin-coroutines kotlin-flows android-testing
                          android-gradle-logic modularization android-ux android-data-layer datastore),
                     do: {"android-skills", "android-skills", skill, :skills}
                   )

  @review_view "mobile/ios/Stride/Features/Review/ReviewView.swift"
  @review_skills ~w(stride-ios stride-ios-testing swiftui-pro:swiftui-pro stride-ios-design stride-ios-data)

  @review_screen "mobile/android/feature/review/src/main/kotlin/com/stridelikeaboss/feature/review/ReviewScreen.kt"
  @screen_skills ~w(stride-android stride-android-testing android-skills:android-dev
                    stride-android-design android-skills:android-ux)

  if is_nil(@python), do: @moduletag(skip: "python3 is not installed")

  setup %{tmp_dir: tmp} do
    root = Path.join(tmp, "project")
    home = Path.join(tmp, "home")
    transcripts = Path.join(tmp, "transcripts")
    root |> Path.join(".claude") |> File.mkdir_p!()
    File.mkdir_p!(transcripts)
    File.cp!(@map, Path.join(root, ".claude/skill-map.json"))

    for name <- @project_skills, do: write_old(Path.join(root, ".claude/skills/#{name}/SKILL.md"))

    for {market, plugin, skill, layout} <- @plugin_skills do
      dir = Path.join([home, ".claude/plugins/cache", market, plugin, "1.0.0"])

      dir =
        if layout == :skills, do: Path.join([dir, "skills", skill]), else: Path.join(dir, skill)

      write_old(Path.join(dir, "SKILL.md"))
    end

    base = DateTime.add(DateTime.utc_now(), -3600, :second)
    %{root: root, home: home, transcript: Path.join(transcripts, "s1.jsonl"), base: base}
  end

  describe "pre-write" do
    test "warns on a Swift view edit until every skill the map names is loaded, and lets it through",
         ctx do
      write_transcript(ctx, [])
      reason = warned!(write(ctx, @review_view))

      for skill <- @review_skills, do: assert(reason =~ "#{skill} (not loaded)")
      refute reason =~ "swift-testing-pro"
      refute reason =~ "swiftdata-pro"
      assert reason =~ "docs/claude-skill-gate.md"
    end

    test "allows the edit once they are loaded", ctx do
      write_transcript(ctx, loads(ctx, @review_skills, 10))
      assert write(ctx, @review_view) == nil
    end

    test "names only the skills still missing", ctx do
      write_transcript(ctx, loads(ctx, ~w(stride-ios stride-ios-testing), 10))
      reason = warned!(write(ctx, @review_view))

      refute reason =~ "stride-ios (not loaded)"
      assert reason =~ "stride-ios-design (not loaded)"
    end

    test "counts swiftui-pro as swiftui-pro:swiftui-pro, and a typed slash command", ctx do
      entries =
        loads(ctx, ~w(stride-ios-testing stride-ios-design stride-ios-data swiftui-pro), 10) ++
          [typed(ctx, "stride-ios", 20)]

      write_transcript(ctx, entries)
      assert write(ctx, @review_view) == nil
    end

    test "does not count a failed load or a built-in command", ctx do
      entries = [
        failed_load(ctx, "stride-ios", 10),
        typed(ctx, "compact", 11) | loads(ctx, @review_skills -- ["stride-ios"], 12)
      ]

      write_transcript(ctx, entries)
      assert warned!(write(ctx, @review_view)) =~ "stride-ios (not loaded)"
    end

    test "does not count loads from before the last compaction", ctx do
      write_transcript(ctx, loads(ctx, @review_skills, 10) ++ [compaction(ctx, 20)])
      reason = warned!(write(ctx, @review_view))

      assert reason =~ "stride-ios (not loaded)"
      assert reason =~ "Loads from before the last compaction do not count."
    end

    test "does not count loads from before the task claim", ctx do
      write_transcript(ctx, loads(ctx, @review_skills, 10) ++ [claim(ctx, 20)])
      assert warned!(write(ctx, @review_view)) =~ "before the last task claim"
    end

    test "counts loads made after a compaction", ctx do
      write_transcript(ctx, [compaction(ctx, 5) | loads(ctx, @review_skills, 10)])
      assert write(ctx, @review_view) == nil
    end

    test "asks again for a project skill edited since its load", ctx do
      write_transcript(ctx, loads(ctx, @review_skills, 10))
      ctx.root |> Path.join(".claude/skills/stride-ios-data/SKILL.md") |> File.touch!()

      assert warned!(write(ctx, @review_view)) =~ "stride-ios-data (edited since it was loaded)"
    end

    test "needs swiftdata-pro only when the text uses SwiftData", ctx do
      write_transcript(
        ctx,
        loads(ctx, ~w(stride-ios stride-ios-testing swift-concurrency-pro), 10)
      )

      path = "mobile/ios/StrideKit/Sources/StrideKit/Store.swift"

      assert write(ctx, path, "struct Store {}") == nil

      assert warned!(write(ctx, path, "import SwiftData\n@Model final class Entry {}")) =~
               "swiftdata-pro"

      full = Path.join(ctx.root, path)
      full |> Path.dirname() |> File.mkdir_p!()
      File.write!(full, "import SwiftData\n")
      assert warned!(write(ctx, path, "struct Store {}")) =~ "swiftdata-pro"
    end

    test "reads the new text of each MultiEdit edit", ctx do
      write_transcript(
        ctx,
        loads(ctx, ~w(stride-ios stride-ios-testing swift-concurrency-pro), 10)
      )

      input = %{
        "file_path" => "mobile/ios/StrideKit/Sources/StrideKit/Store.swift",
        "edits" => [%{"new_string" => "ModelContainer"}]
      }

      assert warned!(run(ctx, "pre-write", "MultiEdit", input)) =~ "swiftdata-pro"
    end

    test "reads a NotebookEdit's notebook_path and new_source", ctx do
      write_transcript(
        ctx,
        loads(ctx, ~w(stride-ios stride-ios-testing swift-concurrency-pro), 10)
      )

      input = %{
        "notebook_path" =>
          Path.join(ctx.root, "mobile/ios/StrideKit/Sources/StrideKit/Store.swift"),
        "new_source" => "import SwiftData"
      }

      assert warned!(run(ctx, "pre-write", "NotebookEdit", input)) =~ "swiftdata-pro"
    end

    test "checks a path reached through a symlinked folder by its real place", ctx do
      write_transcript(ctx, [])
      real = Path.join(ctx.root, "mobile/ios")
      File.mkdir_p!(real)
      link = Path.join(ctx.root, "ios-link")
      File.ln_s!(real, link)

      reason = warned!(write(ctx, Path.join(link, "Stride/Features/Review/ReviewView.swift")))
      assert reason =~ "mobile/ios/Stride/Features/Review/ReviewView.swift"
      assert reason =~ "stride-ios (not loaded)"
    end

    test "tells the agent to load the skills, never to turn the gate off", ctx do
      write_transcript(ctx, [])

      assert warned!(write(ctx, @review_view)) =~
               "Only the user turns the gate off; when warned, load the skills."
    end

    test "counts a Skill call whose result has an unknown shape, and says so", ctx do
      calls =
        for {name, i} <- Enum.with_index(@review_skills),
            entry <- skill_call(ctx, name, 10 + i, :unknown_shape),
            do: entry

      write_transcript(ctx, calls)
      out = write(ctx, @review_view)

      refute out["hookSpecificOutput"]["permissionDecision"]

      assert out["hookSpecificOutput"]["additionalContext"] =~
               "in a shape the gate does not recognise"
    end

    test "does not count a Skill call whose result is an error, or that has no result yet", ctx do
      entries =
        skill_call(ctx, "stride-ios", 10, :error) ++
          skill_call(ctx, "stride-ios-testing", 11, :none) ++
          loads(ctx, ~w(stride-ios-design stride-ios-data swiftui-pro:swiftui-pro), 12)

      write_transcript(ctx, entries)
      reason = warned!(write(ctx, @review_view))

      assert reason =~ "stride-ios (not loaded)"
      assert reason =~ "stride-ios-testing (not loaded)"
    end

    test "does not reset loads for a Bash call that only mentions the claim endpoint", ctx do
      mentions = [
        "python3 -I - <<'EOF'\ns = '''\ncurl -s \"$URL/api/tasks/claim\"\n'''\nEOF",
        "cat > notes.sh <<'EOF'\ncurl -s -X POST \"$URL/api/tasks/claim\"\nEOF",
        ~S(python3 -c 'x = "cd /r && TOKEN=1 curl -s $URL/api/tasks/claim"'),
        ~S(grep -rn /api/tasks/claim lib/)
      ]

      calls = for {command, i} <- Enum.with_index(mentions), do: bash_call(ctx, command, 20 + i)
      write_transcript(ctx, loads(ctx, @review_skills, 10) ++ calls)
      assert write(ctx, @review_view) == nil

      claim = bash_call(ctx, ~S(cd /r && TOKEN=1 curl -s -X POST "$URL/api/tasks/claim"), 30)
      write_transcript(ctx, loads(ctx, @review_skills, 10) ++ [claim])
      assert warned!(write(ctx, @review_view)) =~ "before the last task claim"
    end

    test "does not ask for a skill that is not installed", ctx do
      ctx.home |> Path.join(".claude/plugins/cache/swiftui-agent-skill") |> File.rm_rf!()
      write_transcript(ctx, loads(ctx, @review_skills -- ["swiftui-pro:swiftui-pro"], 10))

      assert write(ctx, @review_view) == nil
    end

    test "maps Elixir paths to the Phoenix skills", ctx do
      write_transcript(ctx, [])

      for {path, needs} <- [
            {"lib/kanban/tasks.ex",
             ~w(stride-development-guidelines elixir-phoenix-guide:elixir-essentials)},
            {"test/kanban/tasks_test.exs", ~w(elixir-phoenix-guide:testing-essentials)},
            {"lib/kanban_web/router.ex",
             ~w(phoenix-framework elixir-phoenix-guide:phoenix-liveview-essentials)},
            {"lib/kanban_web/live/board_live/show.html.heex",
             ~w(phoenix-framework elixir-phoenix-guide:phoenix-liveview-essentials)},
            {"priv/repo/migrations/20261130_add.exs",
             ~w(elixir-phoenix-guide:ecto-migrations-safety)},
            {"assets/js/app.js", ~w(stride-development-guidelines)}
          ] do
        reason = warned!(write(ctx, path))

        for skill <- needs,
            do: assert(reason =~ "#{skill} (not loaded)", "#{path} needs #{skill}")
      end
    end

    test "maps Android paths to the Android skills", ctx do
      write_transcript(ctx, [])
      kotlin = "src/main/kotlin/com/stridelikeaboss"

      for {path, text, needs, not_needed} <- [
            {@review_screen, "@Composable\nfun ReviewScreen() {}\n",
             @screen_skills ++ ~w(android-skills:compose),
             ~w(android-skills:kotlin-flows android-skills:android-testing)},
            {"mobile/android/core/network/#{kotlin}/core/network/ApiClient.kt",
             "suspend fun get(): Flow<Task> = flowOf()\n",
             ~w(stride-android stride-android-data android-skills:android-data-layer
                android-skills:kotlin-coroutines android-skills:kotlin-flows),
             ~w(android-skills:compose stride-android-design android-skills:android-ux)},
            {"mobile/android/core/auth/#{kotlin}/core/auth/TokenStore.kt",
             "val Context.dataStore by preferencesDataStore(\"tokens\")\n",
             ~w(stride-android-data android-skills:datastore), []},
            {"mobile/android/app/src/test/kotlin/com/stridelikeaboss/app/SmokeTest.kt",
             "class SmokeTest\n", ~w(stride-android-testing android-skills:android-testing),
             ~w(android-skills:compose stride-android-design)},
            {"mobile/android/feature/review/build.gradle.kts", "plugins {}\n",
             ~w(stride-android-design android-skills:android-gradle-logic
                android-skills:modularization), ~w(android-skills:android-ux)},
            {"mobile/android/gradle/libs.versions.toml", "[versions]\n",
             ~w(stride-android android-skills:android-gradle-logic), []},
            {"mobile/android/app/src/main/res/values-fr/strings.xml", "<resources/>\n",
             ~w(stride-android-design), ~w(android-skills:android-ux)}
          ] do
        reason = warned!(write(ctx, path, text))

        for skill <- needs,
            do: assert(reason =~ "#{skill} (not loaded)", "#{path} needs #{skill}")

        for skill <- not_needed,
            do: refute(reason =~ "#{skill} (not loaded)", "#{path} does not need #{skill}")
      end
    end

    test "leaves exempt paths and paths outside the project alone", ctx do
      write_transcript(ctx, [])

      for path <- [
            "docs/ios-ci.md",
            "mobile/ios/README.md",
            ".claude/skills/stride-ios/SKILL.md",
            ".stride/notes.json",
            "mobile/ios/build/ios.test.log",
            "mobile/ios/Stride/DesignSystem/L10n.swift",
            "mobile/android/README.md",
            "mobile/android/app/build/generated/source/R.kt",
            "mobile/android/.gradle/8.0/checksums.kt",
            "mobile/android/.kotlin/sessions/x.kt",
            ".claude/skills/stride-android/SKILL.md",
            Path.join(ctx.home, "elsewhere/App.swift")
          ] do
        assert write(ctx, path) == nil, "#{path} should be exempt"
      end
    end

    test "checks a worktree's file by its path in the project", ctx do
      write_transcript(ctx, [])

      assert warned!(write(ctx, ".claude/worktrees/w1/" <> @review_view)) =~
               "stride-ios (not loaded)"
    end

    test "checks a subagent against its own transcript", ctx do
      write_transcript(ctx, loads(ctx, @review_skills, 10))
      sub = subagent_transcript(ctx, "abc")
      File.write!(sub, "")
      input = %{"file_path" => @review_view, "content" => ""}

      assert warned!(run(ctx, "pre-write", "Write", input, %{"agent_id" => "abc"})) =~
               "stride-ios"

      File.write!(sub, encode(loads(ctx, @review_skills, 30)))
      write_transcript(ctx, [])
      assert run(ctx, "pre-write", "Write", input, %{"agent_id" => "abc"}) == nil
    end

    test "allows the edit with a note when the transcript cannot be read", ctx do
      out = write(ctx, @review_view)

      assert out["hookSpecificOutput"]["additionalContext"] =~ "could not be read"
      refute out["hookSpecificOutput"]["permissionDecision"]
    end
  end

  describe "pre-bash" do
    @writes [
      ~S[cat > mobile/ios/Stride/App.swift <<'EOF'
struct App {}
EOF],
      ~S[echo "x" >> lib/kanban/tasks.ex],
      ~S[sed -i '' 's/a/b/' mobile/ios/Stride/App.swift],
      ~S[cp /tmp/App.swift mobile/ios/Stride/],
      ~S[mix format && tee lib/kanban/tasks.ex < /dev/null],
      ~S[python3 -c "open('mobile/ios/Stride/App.swift', 'w').write('x')"],
      ~S[FOO=1 mv old.ex lib/kanban/new.ex],
      "git status\nsed -i '' 's/a/b/' lib/kanban/tasks.ex",
      ~S[cd mobile/ios && sed -i '' 's/a/b/' Stride/App.swift],
      "cp /tmp/a.ex \\\n  lib/kanban/a.ex",
      "bash <<'EOF'\nsed -i '' 's/a/b/' lib/kanban/tasks.ex\nEOF",
      "cat <<< hi\nsed -i '' 's/a/b/' lib/kanban/tasks.ex",
      ~S[sed -i '' 's/a/b/' mobile/android/app/build.gradle.kts],
      ~S[cd mobile/android && sed -i '' 's/a/b/' app/src/main/kotlin/A.kt],
      ~S[python3 -c "open('mobile/android/core/network/src/main/kotlin/Api.kt', 'w').write('x')"]
    ]

    @reads [
      ~S[git diff -- mobile/ios lib/],
      ~S[MIX_ENV=test mix test test/kanban/tasks_test.exs],
      ~S[grep -rn "Store" lib/ > /dev/null 2>&1],
      ~S[cat lib/kanban/tasks.ex | head -5],
      ~S[xcodebuild test 2> mobile/ios/build/ios.test.log],
      ~S[echo hi > docs/notes.md],
      ~S[sed -n '1,5p' mobile/ios/Stride/App.swift],
      ~S[python3 -I scratch/check.py mobile/ios/Stride/App.swift],
      ~S[echo x > /tmp/scratchpad/App.swift],
      ~S[sed -n '1,5p' mobile/android/app/src/main/kotlin/A.kt],
      ~S[cd mobile/android && ./gradlew testDebugUnitTest > app/build/test.log 2>&1],
      ~S[cd /tmp && sed -i '' 's/a/b/' lib/kanban/tasks.ex],
      "cat <<'EOF'\necho x > lib/kanban/tasks.ex\nEOF",
      ~S[U=https://stride.test; curl -s -X POST "$U/api/tasks/claim" -d @.stride/claim.json | tee .stride/.last-api-response.json],
      ~S[U=https://stride.test; curl -s -X PATCH "$U/api/tasks/9995/complete" --data-binary @.stride/complete.json | tee .stride/.last-api-response.json]
    ]

    test "warns on a command that writes a mapped file before its skills are loaded", ctx do
      write_transcript(ctx, [])

      for command <- @writes do
        out = run(ctx, "pre-bash", "Bash", %{"command" => command})
        assert out, "expected a refusal for: #{command}"
        assert warned!(out) =~ "(Bash write)"
      end
    end

    test "lets reads, exempt paths and plain runs through", ctx do
      write_transcript(ctx, [])

      for command <- @reads do
        assert run(ctx, "pre-bash", "Bash", %{"command" => command}) == nil,
               "expected no refusal for: #{command}"
      end
    end

    # Payload builders: every write lands in scratch space, named literally,
    # so the Kotlin and Elixir paths in the payload's strings are data (W2966).
    @kotlin "mobile/android/core/auth/src/main/kotlin/com/stridelikeaboss/core/auth/OAuthAttempt.kt"
    @scratch_writes [
      """
      python3 -I - <<'EOF'
      import json
      payload = {"key_files": ["#{@kotlin}", "lib/kanban/tasks.ex"]}
      with open('.stride/complete.json', 'w') as f:
          f.write(json.dumps(payload))
      EOF
      """,
      """
      cat > .stride/complete.json <<'EOF'
      {"key_files": ["#{@kotlin}"], "summary": "File.write in lib/kanban/tasks.ex"}
      EOF
      """,
      """
      python3 -I - <<'EOF'
      from pathlib import Path
      Path('/private/tmp/claude-501/scratchpad/payload.json').write_text('["#{@kotlin}"]')
      EOF
      """,
      """
      cd mobile/android && python3 -I - <<'EOF'
      open("/tmp/payload.json", "w").write('["#{@kotlin}"]')
      EOF
      """
    ]

    # The same builders, with one write that is not a literal scratch path.
    @mixed_writes [
      """
      python3 -I - <<'EOF'
      open('.stride/complete.json', 'w').write('x')
      open('#{@kotlin}', 'w').write('x')
      EOF
      """,
      """
      python3 -I - <<'EOF'
      path = '.stride/complete.json'
      open(path, 'w').write('["#{@kotlin}"]')
      EOF
      """,
      """
      cat > "$TMPDIR/complete.json" <<'EOF'
      {"key_files": ["#{@kotlin}"], "summary": "File.write"}
      EOF
      """,
      """
      cat > .stride/complete.json <<'EOF'
      {"summary": "File.write"}
      EOF
      cp .stride/complete.json #{@kotlin}
      """
    ]

    test "counts no path a payload builder's text names when it writes only to scratch space",
         ctx do
      write_transcript(ctx, [])

      for command <- @scratch_writes do
        assert run(ctx, "pre-bash", "Bash", %{"command" => command}) == nil,
               "expected no warning for: #{command}"
      end

      for command <- @mixed_writes do
        out = run(ctx, "pre-bash", "Bash", %{"command" => command})
        assert out, "expected a warning for: #{command}"
        assert warned!(out) =~ "(Bash write)"
      end
    end

    test "allows the write once the skills are loaded", ctx do
      skills = ~w(stride-development-guidelines elixir-phoenix-guide:elixir-essentials)
      write_transcript(ctx, loads(ctx, skills, 10))

      assert run(ctx, "pre-bash", "Bash", %{"command" => ~S(echo "x" >> lib/kanban/tasks.ex)}) ==
               nil
    end

    # Edits of a mapped file by a script, sed -i or cat >, with every skill loaded (W2826).
    @unrestored_edits [
      ~S[sed -i '' 's/a/b/' lib/kanban/tasks.ex],
      "cat > lib/kanban/tasks.ex <<'EOF'\ndefmodule Kanban.Tasks, do: nil\nEOF",
      ~S[python3 -c "open('lib/kanban/tasks.ex', 'w').write('x')"],
      ~S[cd lib/kanban && perl -pi -e 's/a/b/' tasks.ex]
    ]

    # The same edits as a break-it that puts the file back in the same command.
    @restored_edits [
      "cp lib/kanban/tasks.ex /tmp/t.bak && sed -i '' 's/a/b/' lib/kanban/tasks.ex; " <>
        "mix test; cp /tmp/t.bak lib/kanban/tasks.ex",
      "sed -i '' 's/a/b/' lib/kanban/tasks.ex; mix test; cp /tmp/t.bak lib/kanban/; " <>
        "cmp lib/kanban/tasks.ex /tmp/t.bak",
      "python3 -I - <<'EOF'\nimport shutil\nopen('lib/kanban/tasks.ex', 'w').write('x')\n" <>
        "shutil.copy('/tmp/t.bak', 'lib/kanban/tasks.ex')\nEOF\ngit diff --exit-code lib/kanban/tasks.ex"
    ]

    # W2826's payload builder: a script written to .stride and run, whose notes name lib/ files.
    @payload_builder """
    cat > .stride/build_payload.py <<'EOF'
    notes = "Changed lib/kanban/tasks.ex and lib/mix/tasks/mobile.api.ex."
    R = '.stride/'
    open(R + 'payload.json', 'w').write(notes)
    EOF
    python3 -I .stride/build_payload.py
    """

    test "warns, naming the Edit tool, on an in-place edit of a mapped file it does not put back",
         ctx do
      skills = ~w(stride-development-guidelines elixir-phoenix-guide:elixir-essentials)
      write_transcript(ctx, loads(ctx, skills, 10))

      for command <- @unrestored_edits do
        out = run(ctx, "pre-bash", "Bash", %{"command" => command})
        assert out, "expected a warning for: #{command}"
        text = warned!(out)
        assert text =~ "edits lib/kanban/tasks.ex with a script, sed -i or cat >"
        assert text =~ "Edit a mapped file with the Edit or Write tool"
        refute text =~ "needs these skills"
      end

      for command <- @restored_edits ++ [@payload_builder] do
        assert run(ctx, "pre-bash", "Bash", %{"command" => command}) == nil,
               "expected no warning for: #{command}"
      end
    end

    test "names the Edit tool beside the missing skills", ctx do
      write_transcript(ctx, [])
      text = ctx |> run("pre-bash", "Bash", %{"command" => hd(@unrestored_edits)}) |> warned!()
      assert text =~ "needs these skills"
      assert text =~ "Edit a mapped file with the Edit or Write tool"
    end
  end

  describe "the iOS test run log and record" do
    @protected_writes [
      ~S[rm mobile/ios/build/ios.test.runs],
      ~S[rm -rf mobile/ios/build],
      ~S[cd mobile/ios && rm -rf build],
      ~S[echo "x passed" >> mobile/ios/build/ios.test.record],
      ~S[: > mobile/ios/build/ios.test.runs],
      ~S[python3 -c "open('mobile/ios/build/ios.test.record', 'a').write('x')"]
    ]

    @protected_reads [
      ~S[MIX_ENV=test mix ios.test --simulator 6181ED90-41ED-4B18-B15F-2BDCE941B603],
      ~S[MIX_ENV=test mix ios.recorded],
      ~S[tail -3 mobile/ios/build/ios.test.record],
      ~S[grep -c started mobile/ios/build/ios.test.runs],
      ~S[rm -rf /tmp/scratch/mobile/ios/build]
    ]

    test "refuses an edit of either file, even with every skill loaded", ctx do
      write_transcript(ctx, [])

      for path <- ["mobile/ios/build/ios.test.runs", "mobile/ios/build/ios.test.record"] do
        assert ctx |> write(path) |> denied!() =~ "only the user changes or removes them"
      end
    end

    test "refuses a command that writes or removes either one", ctx do
      write_transcript(ctx, [])

      for command <- @protected_writes do
        out = run(ctx, "pre-bash", "Bash", %{"command" => command})
        assert out, "expected a refusal for: #{command}"
        assert denied!(out) =~ "ios.test.runs and mobile/ios/build/ios.test.record"
      end
    end

    test "lets runs, reads and other build folders through", ctx do
      write_transcript(ctx, [])

      for command <- @protected_reads do
        assert run(ctx, "pre-bash", "Bash", %{"command" => command}) == nil,
               "expected no refusal for: #{command}"
      end

      assert write(ctx, "mobile/ios/build/ios.test.log") == nil
    end

    test "checks a path a script merely mentions against the two files only, never their folders",
         ctx do
      write_transcript(ctx, [])

      payload = """
      python3 -I - <<'EOF'
      path = '.stride/' + 'complete.json'
      open(path, 'w').write('{"note": "changed lib/ and the build, outside mobile/."}')
      EOF
      """

      assert run(ctx, "pre-bash", "Bash", %{"command" => payload}) == nil

      named = """
      python3 -I - <<'EOF'
      path = 'mobile/ios/build/ios.test.record'
      open(path, 'a').write('x')
      EOF
      """

      assert ctx |> run("pre-bash", "Bash", %{"command" => named}) |> denied!() =~
               "only the user changes or removes them"
    end
  end

  describe "pre-agent, before the task review" do
    setup ctx do
      init_repo(ctx.root)
      swift = Path.join(ctx.root, @review_view)
      swift |> Path.dirname() |> File.mkdir_p!()
      File.write!(swift, "struct ReviewView {}\n")
      File.touch!(swift, unix(ctx, -100))
      %{swift: swift}
    end

    test "leaves every other agent alone", ctx do
      write_transcript(ctx, [])
      assert run(ctx, "pre-agent", "Agent", %{"subagent_type" => "Explore"}) == nil
    end

    test "refuses until the branch's skills are loaded after the claim and the iOS reviewer has run",
         ctx do
      write_transcript(ctx, loads(ctx, @review_skills, -300) ++ [claim(ctx, -200)])
      reason = denied!(review(ctx))

      assert reason =~ "not loaded since the task claim: stride-ios (not loaded)"
      assert reason =~ "no stride-ios-reviewer run started after the last Swift change"
    end

    test "allows it when the skills were loaded after the claim, in any transcript, and the reviewer ran last",
         ctx do
      write_transcript(ctx, [
        claim(ctx, -200),
        compaction(ctx, -50),
        dispatch(ctx, "stride-ios-reviewer", 0)
      ])

      ctx |> subagent_transcript("r1") |> File.write!(encode(loads(ctx, @review_skills, -150)))

      assert review(ctx) == nil
    end

    test "opens no transcript last written before the claim", ctx do
      write_transcript(ctx, [])
      ctx |> subagent_transcript("runner") |> File.write!(encode([claim(ctx, -200)]))
      unreadable_transcript(ctx, "old", -300)

      assert denied!(review(ctx)) =~ "not loaded since the task claim: stride-ios (not loaded)"
    end

    test "refuses when a Swift file changed after the reviewer ran", ctx do
      write_transcript(
        ctx,
        [claim(ctx, -200) | loads(ctx, @review_skills, -150)] ++
          [dispatch(ctx, "stride-ios-reviewer", 0)]
      )

      File.touch!(ctx.swift, unix(ctx, 100))

      assert denied!(review(ctx)) =~
               "no stride-ios-reviewer run started after the last Swift change"
    end
  end

  describe "pre-agent, the task review of an Android branch (W2826)" do
    @review_test "mobile/android/feature/review/src/test/kotlin/com/stridelikeaboss/feature/review/ReviewScreenTest.kt"
    @kotlin_test """
    package com.stridelikeaboss.feature.review

    class ReviewScreenTest {
        @Test
        fun approvesTheTask() {
            assertTrue(true)
        }

        @Test
        fun `shows the error`() = runTest {
            assertTrue(true)
        }
    }
    """
    @strings_test "test/kanban/mobile/strings_test.exs"
    @exunit_test """
    defmodule Kanban.Mobile.StringsTest do
      use ExUnit.Case, async: true

      @locales ~w(de en es)

      for locale <- @locales do
        test "\#{locale} has every string" do
          assert unquote(locale)
        end
      end

      test "the catalog loads" do
        assert true
      end
    end
    """
    @design_table """
    # W1 design table

    ## project/AndroidReview.dc.html

    | rule | value | Compose |
    |---|---|---|
    | .card padding | 16 px | padding(16.dp) |
    """
    @data_main "mobile/android/core/data/src/main/kotlin/com/stridelikeaboss/core/data/AgentsRepository.kt"
    @android_board """
    <div style="width: 390px"><dc-import name="Review" platform="android" theme="{{theme}}"></dc-import></div>
    """
    @imported_board """
    <div class="dcard"><button class="btn btn-primary">Approve</button><span class="faceid"></span></div>
    <div class="seg"><a class="on">All</a></div>
    """
    @stylesheet """
    .btn { height: 44px }
    [data-platform="android"] .btn { height: 40px }
    [data-platform="android"] .dcard { border-radius: 12px }
    [data-platform="android"] .tcard, [data-platform="android"] .toast { padding: 8px }
    [data-platform="android"] .missing .on { color: red }
    """
    @test_skills @screen_skills ++
                   ~w(android-skills:android-testing stride-development-guidelines
                      elixir-phoenix-guide:elixir-essentials elixir-phoenix-guide:testing-essentials)

    setup ctx do
      init_repo(ctx.root)
      kotlin = Path.join(ctx.root, @review_screen)
      kotlin |> Path.dirname() |> File.mkdir_p!()
      File.write!(kotlin, "class ReviewScreen\n")
      File.touch!(kotlin, unix(ctx, -100))

      write_transcript(
        ctx,
        [claim(ctx, -200) | loads(ctx, @test_skills, -150)] ++
          [board_read(ctx, -120, %{"paths" => ["project/AndroidReview.dc.html"]})]
      )

      # The skills load in a transcript of their own, so a test that writes the
      # main transcript again keeps them.
      ctx |> subagent_transcript("loads") |> File.write!(encode(loads(ctx, @test_skills, -150)))
      design_table(ctx, "W1", @design_table)
      %{kotlin: kotlin}
    end

    test "needs no stride-android-reviewer run before the task review (the user, 2026-12-16)",
         ctx do
      write_transcript(ctx, [
        claim(ctx, -200),
        board_read(ctx, -120, %{"paths" => ["project/AndroidReview.dc.html"]})
      ])

      assert review(ctx) == nil
    end

    test "refuses the dispatch until the design table exists (W2837)", ctx do
      ctx.root |> Path.join(".stride/.design-W1.md") |> File.rm!()
      reason = denied!(android_review(ctx))
      assert reason =~ "the design table .stride/.design-W1.md does not exist"
      assert reason =~ "a heading per board naming project/Android<Name>.dc.html"
      refute reason =~ "not read with mcp__claude-artifacts__read_file"
    end

    test "refuses a design table with a heading but no rule under it (W2837)", ctx do
      design_table(
        ctx,
        "W1",
        "## project/AndroidReview.dc.html\n\n| rule | value | Compose |\n|---|---|---|\n"
      )

      reason = denied!(android_review(ctx))

      assert reason =~
               ".stride/.design-W1.md has no section with a table for project/AndroidReview.dc.html."
    end

    test "names only the boards the design table has no section for (W2837)", ctx do
      write_transcript(ctx, [
        claim(ctx, -200),
        board_read(ctx, -150, %{
          "paths" => ["project/AndroidReview.dc.html", "project/AndroidCapture.dc.html"]
        })
      ])

      reason =
        denied!(
          android_review(
            ctx,
            "boards: project/AndroidReview.dc.html, project/AndroidCapture.dc.html"
          )
        )

      assert reason =~ "has no section with a table for project/AndroidCapture.dc.html."
      refute reason =~ "for project/AndroidReview.dc.html"
    end

    test "counts a table under a heading that names the board without its path (W2837)", ctx do
      design_table(
        ctx,
        "W1",
        "# AndroidReview\n| rule | value |\n| --- | --- |\n| .btn padding | 20 dp |\n"
      )

      assert android_review(ctx) == nil
    end

    test "refuses a departure row that cites neither a criterion nor the user's waiver (W2838)",
         ctx do
      design_table(
        ctx,
        "W1",
        @design_table <>
          "| \"All 4\" verdict | one pill | Departure: needs a string, a follow-up |\n"
      )

      reason = denied!(android_review(ctx))
      assert reason =~ "rows marked as a departure, not built or a follow-up"
      assert reason =~ "line 8: | \"All 4\" verdict | one pill | Departure: needs a string"
      assert reason =~ "Build the missing string, token or slot in the task"
      assert reason =~ "cite the criterion or the user's waiver in the row"
    end

    test "passes a departure row that names a task criterion (W2838)", ctx do
      design_table(
        ctx,
        "W1",
        @design_table <>
          "| Old age colour | red when old | Not built: criterion 4 leaves it out |\n"
      )

      assert android_review(ctx) == nil
    end

    test "passes a departure row that names the user's dated waiver (W2838)", ctx do
      design_table(
        ctx,
        "W1",
        @design_table <>
          "| Abbreviated verdicts | Acc / Tst | follow-up, waived (the User, 2026-12-10) |\n"
      )

      assert android_review(ctx) == nil
    end

    test "passes rows that mark no departure, the header's own word not counted (W2838)", ctx do
      design_table(
        ctx,
        "W1",
        "## project/AndroidReview.dc.html\n\n| Rule | Value | Compose parameter or departure |\n" <>
          "| --- | --- | --- |\n| .card padding | 16 px | padding(16.dp) |\n"
      )

      assert android_review(ctx) == nil
    end

    test "refuses the first review when the branch changes over twice the estimated files (W2838)",
         ctx do
      task_file(ctx, "W1", %{
        "estimated_files" => "1",
        "key_files" => [%{"file_path" => @review_screen}]
      })

      add_review_kotlin(ctx, ~w(ReviewRow ReviewViewModel))

      reason = denied!(android_review(ctx))

      assert reason =~
               "the task outgrew its size: it changes 3 files, more than twice the estimate of 1"

      assert reason =~
               "Write .stride/.size-W1.md naming the modules, the file count and the new size"

      assert reason =~ "Ready means build it, whatever the size"
      assert reason =~ "to the record yourself and carry on"
    end

    test "passes a branch within twice the estimate, screenshot PNGs not counted (W2838)", ctx do
      task_file(ctx, "W1", %{
        "estimated_files" => "1-2",
        "key_files" => [%{"file_path" => @review_screen}]
      })

      add_review_kotlin(ctx, ~w(ReviewRow ReviewViewModel))

      screenshots = Path.join(ctx.root, "mobile/android/feature/review/src/test/screenshots")
      File.mkdir_p!(screenshots)

      for name <- ~w(light dark large) do
        screenshots |> Path.join("#{name}.png") |> File.write!("png")
      end

      assert android_review(ctx) == nil
    end

    test "refuses the first review when the branch spans more modules than key_files (W2838)",
         ctx do
      task_file(ctx, "W1", %{
        "estimated_files" => "3-5",
        "key_files" => [%{"file_path" => @review_screen}]
      })

      cache = Path.join(ctx.root, "mobile/android/core/data/src/main/kotlin/ReviewCache.kt")
      cache |> Path.dirname() |> File.mkdir_p!()
      File.write!(cache, "class ReviewCache\n")

      reason = denied!(android_review(ctx))

      assert reason =~
               "it spans 2 Android modules (core/data, feature/review) where key_files name 1 (feature/review)"

      assert reason =~ ".stride/.size-W1.md"
    end

    test "passes a grown branch once its size note has the user's go-on (W2839, W2842)", ctx do
      grown_branch(ctx, "go on (user, 2026-12-16)\n")
      assert android_review(ctx) == nil
    end

    test "refuses the review of a grown branch while its size note lacks the go-on (W2842)",
         ctx do
      grown_branch(ctx)

      reason = denied!(android_review(ctx))

      assert reason =~
               ".stride/.size-W1.md says the task outgrew its size, and it has no go-on line"

      assert reason =~ "do not stop, ask the user or hand the task back"
    end

    test "refuses the review of a branch within its size while a size note lacks the go-on (W2842)",
         ctx do
      size_note(ctx, "W1")
      assert denied!(android_review(ctx)) =~ "it has no go-on line"
    end

    test "refuses an Android edit while the size note lacks the go-on (W2842)", ctx do
      size_note(ctx, "W1")

      for path <- [
            @review_screen,
            "lib/kanban/mobile/strings/msgids.ex",
            "priv/gettext/de/LC_MESSAGES/mobile.po"
          ] do
        reason = denied!(write(ctx, path))

        assert reason =~
                 "Skill gate, before #{path}: .stride/.size-W1.md says the task outgrew its size"
      end
    end

    test "refuses an Android write made with Bash while the size note lacks the go-on (W2842)",
         ctx do
      size_note(ctx, "W1")
      command = "cp /dev/null #{@review_screen}"

      assert denied!(run(ctx, "pre-bash", "Bash", %{"command" => command})) =~
               ~r/it has no go-on line\..* \(Bash write\)\z/
    end

    test "lets the edit through once the user said to go on, the words in any case (W2842)",
         ctx do
      size_note(ctx, "W1", "grew to 3 modules\nGo on (user, 2026-12-16)\n")
      refute denied?(write(ctx, @review_screen))
    end

    test "lets other files, the records and build output through (W2842)", ctx do
      size_note(ctx, "W1")

      for path <- [
            "docs/android-review.md",
            ".stride/.size-W1.md",
            "mobile/android/app/build/out.txt",
            "lib/kanban/tasks.ex"
          ] do
        refute denied?(write(ctx, path)), path
      end
    end

    test "asks no iOS review of the Swift strings mix mobile.strings generates (W2842)", ctx do
      l10n = Path.join(ctx.root, "mobile/ios/Stride/DesignSystem/L10n.swift")
      l10n |> Path.dirname() |> File.mkdir_p!()
      File.write!(l10n, "enum L10n {}\n")

      refute inspect(android_review(ctx)) =~ "stride-ios-reviewer"
    end

    test "lets an edit through on a branch that names no task (W2842)", ctx do
      size_note(ctx, "W1")
      git!(ctx.root, ["checkout", "--quiet", "-b", "spike"])
      refute denied?(write(ctx, @review_screen))
    end

    test "refuses until the table has a row per class the imported board uses and Android restyles (W2839)",
         ctx do
      write_transcript(ctx, [claim(ctx, -200) | design_reads(ctx)])

      reason = denied!(android_review(ctx))

      assert reason =~
               "has no row for these classes the boards use and stride-mobile.css restyles on Android: .btn, .dcard."

      refute reason =~ ".faceid"
      refute reason =~ ".on"

      design_table(ctx, "W1", @design_table <> "| .btn height | 40 dp | height(40.dp) |\n")
      assert denied!(android_review(ctx)) =~ "restyles on Android: .dcard."

      design_table(
        ctx,
        "W1",
        @design_table <>
          "| .btn height | 40 dp | height(40.dp) |\n| .dcard radius | 12 dp | RoundedCornerShape(12.dp) |\n"
      )

      assert android_review(ctx) == nil
    end

    test "names an imported board not read since the claim (W2839)", ctx do
      [_board, _board_result, _imported, _imported_result | css] = design_reads(ctx)

      write_transcript(
        ctx,
        [claim(ctx, -200)] ++
          board_read_text(ctx, -120, "project/AndroidReview.dc.html", @android_board) ++ css
      )

      reason = denied!(android_review(ctx))

      assert reason =~
               "import boards not read with mcp__claude-artifacts__read_file since the task claim: project/Review.dc.html."
    end

    test "counts no board text read before the claim (W2839)", ctx do
      write_transcript(
        ctx,
        design_reads(ctx, -300) ++
          [claim(ctx, -200), board_read(ctx, -120, %{"path" => "project/AndroidReview.dc.html"})]
      )

      assert android_review(ctx) == nil
    end

    test "refuses a departure excused by a criterion that asks for the board (W2839)", ctx do
      task_file(ctx, "W1", %{
        "acceptance_criteria" =>
          "The screen matches AndroidReview.dc.html\nOld age shows no colour"
      })

      design_table(ctx, "W1", @design_table <> "| Old age red | red | Departure: criterion 1 |\n")

      assert denied!(android_review(ctx)) =~
               "line 8: | Old age red | red | Departure: criterion 1 |"

      design_table(ctx, "W1", @design_table <> "| Old age red | red | Departure: criterion 2 |\n")
      assert android_review(ctx) == nil

      design_table(ctx, "W1", @design_table <> "| Old age red | red | Departure: criterion 3 |\n")

      assert denied!(android_review(ctx)) =~
               "a criterion asking for the board cannot excuse leaving it"
    end

    test "reads acceptance criteria given as a list (W2839)", ctx do
      task_file(ctx, "W1", %{
        "acceptance_criteria" => ["The Review artboard is matched", "Old age shows no colour"]
      })

      design_table(ctx, "W1", @design_table <> "| Old age red | red | Departure: criterion 1 |\n")
      assert denied!(android_review(ctx)) =~ "Departure: criterion 1"

      design_table(ctx, "W1", @design_table <> "| Old age red | red | Departure: criterion 2 |\n")
      assert android_review(ctx) == nil
    end

    test "passes when the task file, its estimate or its key_files are missing or unparsable (W2838)",
         ctx do
      add_review_kotlin(ctx, ~w(ReviewRow ReviewViewModel ReviewList ReviewHeader))
      assert android_review(ctx) == nil

      task_file(ctx, "W1", %{"title" => "Build the review queue"})
      assert android_review(ctx) == nil

      task_file(ctx, "W1", %{"estimated_files" => "a few", "key_files" => "ReviewScreen.kt"})
      assert android_review(ctx) == nil

      ctx.root |> Path.join(".stride/.task-W1.json") |> File.write!("{not json")
      assert android_review(ctx) == nil
    end

    test "asks for no design table when the branch's Kotlin draws nothing (W2837)", ctx do
      File.rm!(ctx.kotlin)
      ctx.root |> Path.join(".stride/.design-W1.md") |> File.rm!()
      network = Path.join(ctx.root, "mobile/android/core/network/src/main/kotlin/Client.kt")
      network |> Path.dirname() |> File.mkdir_p!()
      File.write!(network, "class Client\n")
      load_data_skills(ctx)

      assert android_review(ctx) == nil
    end

    test "refuses the task review of a core:data call through apiCall without a status test (W2850)",
         ctx do
      load_data_skills(ctx)
      data_file(ctx, @data_main, "fun load() = apiCall({ api.load() }) { null }\n")

      other_test =
        "mobile/android/core/data/src/test/kotlin/com/stridelikeaboss/core/data/AgentsRepositoryTest.kt"

      data_file(ctx, other_test, "class AgentsRepositoryTest { val client = FakeApi() }\n")

      reason = denied!(android_review(ctx))
      assert reason =~ "Skill gate, before the task review:"
      assert reason =~ "#{@data_main} calls apiCall("

      assert reason =~
               "no test under mobile/android/core/data/src/test/ that drives ApiClient.create"

      assert reason =~
               "MockWebServer status test that drives ApiClient.create through every status"

      assert reason =~ "modelled on ReviewQueueStatusTest"
    end

    test "refuses a typed apiCall<T>( call without a status test too (W2850)", ctx do
      load_data_skills(ctx)
      data_file(ctx, @data_main, "fun load() = apiCall<List<Agent>>({ api.load() }) { null }\n")

      assert denied!(android_review(ctx)) =~ "#{@data_main} calls apiCall("
    end

    test "passes a core:data call through apiCall when the branch has a status test (W2850)",
         ctx do
      load_data_skills(ctx)
      data_file(ctx, @data_main, "fun load() = apiCall({ api.load() }) { null }\n")

      data_file(
        ctx,
        "mobile/android/core/data/src/test/kotlin/com/stridelikeaboss/core/data/AgentsStatusTest.kt",
        "class AgentsStatusTest { val api = ApiClient.create(server.url(\"/\")) }\n"
      )

      assert android_review(ctx) == nil
    end

    test "passes a core:data file that never calls apiCall without a status test (W2850)",
         ctx do
      load_data_skills(ctx)
      data_file(ctx, @data_main, "fun load() = cache.read()\n")

      assert android_review(ctx) == nil
    end

    test "refuses the task review until a named board is read since the claim (W2832)",
         ctx do
      write_transcript(ctx, [
        board_read(ctx, -300, %{"path" => "project/AndroidReview.dc.html"}),
        claim(ctx, -200),
        board_read(ctx, -150, %{"path" => "project/stride-mobile.css"})
      ])

      reason = denied!(android_review(ctx))
      assert reason =~ "Skill gate, before the task review:"

      assert reason =~
               "not read with mcp__claude-artifacts__read_file since the task claim: project/AndroidReview.dc.html."
    end

    test "refuses a dispatch that names no Android board (W2833)", ctx do
      reason = denied!(android_review(ctx, "review, round 1 of 6"))
      assert reason =~ "the dispatch names no Android board"
      assert reason =~ "as project/Android<Name>.dc.html in the dispatch"
    end

    test "names only the named boards left unread", ctx do
      prompt = "boards: project/AndroidReview.dc.html, project/AndroidCapture.dc.html"
      reason = denied!(android_review(ctx, prompt))
      assert reason =~ "since the task claim: project/AndroidCapture.dc.html."
      refute reason =~ "AndroidReview.dc.html"
    end

    test "checks Kotlin that draws in :app, the shell (W2833)", ctx do
      File.rm!(ctx.kotlin)
      shell = Path.join(ctx.root, "mobile/android/app/src/main/kotlin/AppShell.kt")
      shell |> Path.dirname() |> File.mkdir_p!()
      File.write!(shell, "@Composable\nfun AppShell() {}\n")
      write_transcript(ctx, [claim(ctx, -200)])

      reason = denied!(android_review(ctx))
      assert reason =~ "since the task claim: project/AndroidReview.dc.html."
    end

    test "asks for no board when :app's Kotlin names no Compose (W2835)", ctx do
      File.rm!(ctx.kotlin)

      for name <- ~w(ShellViewModel NetworkModule) do
        file = Path.join(ctx.root, "mobile/android/app/src/main/kotlin/#{name}.kt")
        file |> Path.dirname() |> File.mkdir_p!()
        File.write!(file, "class #{name}\n")
      end

      write_transcript(ctx, [claim(ctx, -200)])

      assert android_review(ctx, "review, round 1 of 6") == nil
    end

    test "takes one board among the paths of a read after the claim", ctx do
      write_transcript(ctx, [
        claim(ctx, -200),
        board_read(ctx, -150, %{
          "paths" => ["project/stride-mobile.css", "project/AndroidReview.dc.html"]
        })
      ])

      assert android_review(ctx) == nil
    end

    test "passes over a later entry with no time that names the read tool (W2835)", ctx do
      write_transcript(ctx, [
        claim(ctx, -200),
        board_read(ctx, -150, %{"path" => "project/AndroidReview.dc.html"}),
        %{"type" => "data-flow-records", "tools" => ["mcp__claude-artifacts__read_file"]}
      ])

      assert android_review(ctx) == nil
    end

    test "asks for no board when the branch's Kotlin draws nothing", ctx do
      File.rm!(ctx.kotlin)
      network = Path.join(ctx.root, "mobile/android/core/network/src/main/kotlin/Client.kt")
      network |> Path.dirname() |> File.mkdir_p!()
      File.write!(network, "class Client\n")
      load_data_skills(ctx)
      write_transcript(ctx, [claim(ctx, -200)])

      assert android_review(ctx) == nil
    end

    test "refuses until the record proves every Kotlin test, naming each missing one and the file",
         ctx do
      add_test_file(ctx, @review_test, @kotlin_test)
      reason = denied!(review(ctx))

      assert reason =~
               ".stride/.break-it-W1.json (it does not exist) has no proven entry for 2 test(s)"

      assert reason =~ "ReviewScreenTest.kt:4 approvesTheTask"
      assert reason =~ "ReviewScreenTest.kt:9 `shows the error`"
      assert reason =~ ~s("failed_when_broken": true, "passes_when_restored": true)

      break_it_record(ctx, "W1", [
        proven("#{@review_test}:5"),
        "#{@review_test}:9" |> proven() |> Map.put("failed_when_broken", false)
      ])

      reason = denied!(review(ctx))
      assert reason =~ "has no proven entry for 1 test(s)"
      assert reason =~ "ReviewScreenTest.kt:9"
      refute reason =~ "ReviewScreenTest.kt:4"

      break_it_record(ctx, "W1", [
        proven("#{@review_test}:5"),
        %{"test" => "#{@review_test}:10", "not_broken_reason" => "needs the network"}
      ])

      assert review(ctx) == nil
    end

    for reason <- [
          "broken by hand and seen to fail",
          "It was broken once in the scratch copy",
          "I broke it, it failed, I restored it"
        ] do
      test "takes no reason that tells of an unrecorded break: #{reason} (W2864)", ctx do
        add_test_file(ctx, @review_test, @kotlin_test)

        break_it_record(ctx, "W1", [
          proven("#{@review_test}:5"),
          %{"test" => "#{@review_test}:10", "not_broken_reason" => unquote(reason)}
        ])

        assert denied!(review(ctx)) =~ "has no proven entry for 1 test(s)"
      end
    end

    test "lets the task review through after a test-only edit the record proves",
         ctx do
      add_test_file(ctx, @review_test, @kotlin_test)
      ctx.root |> Path.join(@review_test) |> File.touch!(unix(ctx, 100))
      break_it_record(ctx, "W1", [proven("#{@review_test}:5"), proven("#{@review_test}:9")])

      assert review(ctx) == nil
    end

    test "refuses a test-only edit the record does not prove", ctx do
      add_test_file(ctx, @review_test, @kotlin_test)
      ctx.root |> Path.join(@review_test) |> File.touch!(unix(ctx, 100))
      break_it_record(ctx, "W1", [proven("#{@review_test}:5")])

      assert denied!(review(ctx)) =~ "has no proven entry for 1 test(s)"
    end

    test "asks only for the tests the branch changes in a file main already has", ctx do
      git!(ctx.root, ["checkout", "--quiet", "main"])
      commit!(ctx.root, %{@review_test => @kotlin_test}, "Add the tests")
      git!(ctx.root, ["checkout", "--quiet", "W1"])
      git!(ctx.root, ["merge", "--quiet", "--ff-only", "main"])

      changed =
        String.replace(
          @kotlin_test,
          "runTest {\n        assertTrue(true)",
          "runTest {\n        assertTrue(false)"
        )

      add_test_file(ctx, @review_test, changed)

      reason = denied!(review(ctx))
      assert reason =~ "for 1 test(s) the branch adds or changes: #{@review_test}:9"
      refute reason =~ ":4 approvesTheTask"
    end

    test "counts each value of a for that generates ExUnit tests, with the Android hook set on",
         ctx do
      File.rm!(ctx.kotlin)
      add_test_file(ctx, @strings_test, @exunit_test)
      # A generator change keeps the branch from being a small fix, which needs no break-its.
      add_test_file(ctx, "lib/kanban/mobile/android_strings.ex", "defmodule Gen do\nend\n")
      assert review(ctx) == nil

      ctx.root
      |> Path.join(".stride.md")
      |> File.write!("## after_doing\nbash test/android_checks.sh\n")

      reason = denied!(review(ctx))
      assert reason =~ ~s|#{@strings_test}:7 "\#{locale} has every string" (3 values, 0 proven)|
      assert reason =~ ~s|#{@strings_test}:12 "the catalog loads"|

      break_it_record(ctx, "W1", [proven("#{@strings_test}:12"), proven("#{@strings_test}:7")])
      assert denied!(review(ctx)) =~ "(3 values, 1 proven)"

      break_it_record(
        ctx,
        "W1",
        [proven("#{@strings_test}:12")] ++ for(_ <- 1..3, do: proven("#{@strings_test}:7"))
      )

      assert review(ctx) == nil
    end

    test "counts a [row] suffix on an entry's key as the test's line (W2827)", ctx do
      add_test_file(ctx, @review_test, @kotlin_test)

      break_it_record(ctx, "W1", [
        proven("#{@review_test}:4[0]"),
        proven("#{@review_test}:10 [second row]")
      ])

      assert review(ctx) == nil

      break_it_record(ctx, "W1", [proven("#{@review_test}:4"), proven("#{@review_test}:10[")])
      assert denied!(review(ctx)) =~ "has no proven entry for 1 test(s)"
    end

    test "counts an entry whose digest matches the test after an edit above it moves the test (W2834)",
         ctx do
      add_test_file(ctx, @review_test, @kotlin_test)
      lines = String.split(@kotlin_test, "\n")

      break_it_record(ctx, "W1", [
        "#{@review_test}:5" |> proven() |> Map.put("digest", digest(lines, 4, 7)),
        "#{@review_test}:10" |> proven() |> Map.put("digest", digest(lines, 9, 12))
      ])

      moved =
        String.replace(
          @kotlin_test,
          "class ReviewScreenTest {",
          "import x.Y\n\nclass ReviewScreenTest {"
        )

      add_test_file(ctx, @review_test, moved)

      assert review(ctx) == nil
    end

    test "refuses an entry whose digest no longer matches the test's own lines (W2834)", ctx do
      lines = String.split(@kotlin_test, "\n")

      changed =
        String.replace(
          @kotlin_test,
          "class ReviewScreenTest {",
          "import x.Y\n\nclass ReviewScreenTest {"
        )
        |> String.replace(
          "runTest {\n        assertTrue(true)",
          "runTest {\n        assertTrue(false)"
        )

      add_test_file(ctx, @review_test, changed)

      break_it_record(ctx, "W1", [
        "#{@review_test}:5" |> proven() |> Map.put("digest", digest(lines, 4, 7)),
        "#{@review_test}:10" |> proven() |> Map.put("digest", digest(lines, 9, 12))
      ])

      reason = denied!(review(ctx))
      assert reason =~ "has no proven entry for 1 test(s)"
      assert reason =~ "ReviewScreenTest.kt:11 `shows the error`"
      refute reason =~ "approvesTheTask"
    end

    test "refuses the task review until the record is whole (W2828)", ctx do
      add_test_file(ctx, @review_test, @kotlin_test)
      reason = denied!(android_review(ctx))

      assert reason =~ "Skill gate, before the task review:"

      assert reason =~
               ".stride/.break-it-W1.json (it does not exist) has no proven entry for 2 test(s)"

      assert reason =~ "ReviewScreenTest.kt:4 approvesTheTask"

      break_it_record(ctx, "W1", [proven("#{@review_test}:4"), proven("#{@review_test}:9")])
      assert android_review(ctx) == nil
    end

    test "asks no break-its of a small fix that changes a screen and its tests (the user, 2026-12-11)",
         ctx do
      small_fix_branch(ctx)
      assert android_review(ctx) == nil
    end

    test "asks break-its once a small fix also changes core:auth's code", ctx do
      small_fix_branch(ctx)
      add_test_file(ctx, "mobile/android/core/auth/src/main/kotlin/Tokens.kt", "class Tokens\n")
      assert denied!(android_review(ctx)) =~ "has no proven entry for 2 test(s)"
    end

    test "asks break-its once a small fix adds a src/main Kotlin file", ctx do
      small_fix_branch(ctx)
      add_test_file(ctx, "mobile/android/feature/review/src/main/kotlin/New.kt", "class New\n")
      assert denied!(android_review(ctx)) =~ "has no proven entry for 2 test(s)"
    end

    test "asks break-its once a small fix changes a manifest", ctx do
      small_fix_branch(ctx)

      add_test_file(
        ctx,
        "mobile/android/feature/review/src/test/AndroidManifest.xml",
        "<manifest/>\n"
      )

      assert denied!(android_review(ctx)) =~ "has no proven entry for 2 test(s)"
    end

    test "refuses the task review when an edit above a test moved its line",
         ctx do
      add_test_file(ctx, @review_test, @kotlin_test)
      break_it_record(ctx, "W1", [proven("#{@review_test}:4"), proven("#{@review_test}:9")])
      assert android_review(ctx) == nil

      # Ten lines above the class put both old keys before either test.
      blank = String.duplicate("\n", 10)

      shifted =
        String.replace(
          @kotlin_test,
          "class ReviewScreenTest {",
          blank <> "class ReviewScreenTest {"
        )

      add_test_file(ctx, @review_test, shifted)

      reason = denied!(android_review(ctx))
      assert reason =~ "has no proven entry for 2 test(s)"
      assert reason =~ "ReviewScreenTest.kt:14 approvesTheTask"
    end

    test "counts no round that was dispatched and has not returned", ctx do
      add_test_file(ctx, @review_test, @kotlin_test)
      assert denied!(android_review(ctx)) =~ "has no proven entry for 2 test(s)"
    end

    test "refuses an entry on the test's line whose digest is another test's (W2836)", ctx do
      add_test_file(ctx, @review_test, @kotlin_test)
      lines = String.split(@kotlin_test, "\n")

      break_it_record(ctx, "W1", [
        "#{@review_test}:4" |> proven() |> Map.put("digest", digest(lines, 9, 12)),
        "#{@review_test}:10" |> proven() |> Map.put("digest", digest(lines, 9, 12))
      ])

      reason = denied!(android_review(ctx))
      assert reason =~ "has no proven entry for 1 test(s)"
      assert reason =~ "ReviewScreenTest.kt:4 approvesTheTask"
    end

    test "stays quiet at the task review on a branch without tests", ctx do
      assert android_review(ctx) == nil
    end

    test "takes the task from the dispatch when the branch is not named for one", ctx do
      git!(ctx.root, ["checkout", "--quiet", "-b", "spike"])
      add_test_file(ctx, @review_test, @kotlin_test)

      out =
        run(ctx, "pre-agent", "Agent", %{
          "subagent_type" => "stride:task-reviewer",
          "description" => "Review W7 round 1",
          "prompt" => "review"
        })

      assert denied!(out) =~ ".stride/.break-it-W7.json (it does not exist)"
    end

    @edge_cases ["A blank note is refused", "Two taps send one request"]

    test "refuses the task review until the edge cases record covers each item (W2845)", ctx do
      edge_case_branch(ctx)

      reason = denied!(review(ctx))

      assert reason =~
               "2 edge case(s) in testing_strategy of .stride/.task-W1.json have no test the record .stride/.edge-cases-W1.md names"

      assert reason =~ ~s["A blank note is refused" (no row quotes it)]
      assert reason =~ ~s["Two taps send one request" (no row quotes it)]

      assert reason =~
               "one row per edge case that quotes the item and names its test as <file>:<line>"

      edge_cases_record(ctx, "W1", """
      | Edge case | Test |
      |---|---|
      | A blank note is refused | the sheet test |
      | Two taps send one request | mobile/android/feature/review/src/test/kotlin/OtherTest.kt:9 |
      """)

      reason = denied!(review(ctx))
      assert reason =~ ~s["A blank note is refused" (its row names no test as file:line)]
      assert reason =~ "its test file mobile/android/feature/review/src/test/kotlin/OtherTest.kt"
      assert reason =~ "has no entry in the break-it record"
      assert reason =~ "2 edge case(s)"
    end

    test "names only the edge cases whose row is missing or untested (W2845)", ctx do
      edge_case_branch(ctx)

      edge_cases_record(ctx, "W1", """
      - "A blank note is refused" is covered by ReviewScreenTest.kt:5
      """)

      reason = denied!(review(ctx))
      assert reason =~ "1 edge case(s)"
      assert reason =~ ~s["Two taps send one request" (no row quotes it)]
      refute reason =~ "A blank note"
    end

    test "passes once each item has a row naming a test file that has a break-it entry (W2845)",
         ctx do
      edge_case_branch(ctx)

      # The item matches by its text, in any case and without its closing full stop,
      # and the test may be named by its file name or its whole path.
      task_file(ctx, "W1", %{
        "testing_strategy" => %{
          "edge_cases" => ["A blank note is refused.", "Two taps send one request"]
        }
      })

      edge_cases_record(ctx, "W1", """
      | Edge case | Test |
      |---|---|
      | "a blank   note is refused" | ReviewScreenTest.kt:5 |
      | Two taps send one request | #{@review_test}:10 |
      """)

      assert review(ctx) == nil
    end

    test "asks for no edge cases record without a task file or edge_cases (W2845)", ctx do
      add_test_file(ctx, @review_test, @kotlin_test)
      break_it_record(ctx, "W1", [proven("#{@review_test}:5"), proven("#{@review_test}:10")])
      assert review(ctx) == nil

      for strategy <- [nil, %{}, %{"edge_cases" => []}, %{"edge_cases" => "a blank note"}] do
        task_file(ctx, "W1", %{"testing_strategy" => strategy})
        assert review(ctx) == nil
      end

      ctx.root |> Path.join(".stride/.task-W1.json") |> File.write!("{not json")
      assert review(ctx) == nil
    end

    test "asks for no edge cases record when the branch changes no Android Kotlin (W2845)", ctx do
      File.rm!(ctx.kotlin)
      task_file(ctx, "W1", %{"testing_strategy" => %{"edge_cases" => @edge_cases}})

      assert review(ctx) == nil
    end

    test "stays quiet on a branch without Kotlin, Gradle or mobile ExUnit test changes", ctx do
      File.rm!(ctx.kotlin)
      add_test_file(ctx, "test/kanban/tasks_test.exs", @exunit_test)

      ctx.root
      |> Path.join(".stride.md")
      |> File.write!("## after_doing\nbash test/android_checks.sh\n")

      assert review(ctx) == nil
    end
  end

  describe "the defects a task's exploratory sessions found (W2864)" do
    @bug "A resent completion erases the verdict"
    @fix_test "test/kanban/resent_test.exs"
    @complete ~S(curl -s -X PATCH "https://stride.test/api/tasks/41/complete" -d @.stride/done.json)

    setup ctx do
      init_repo(ctx.root)
      write_transcript(ctx, [])
      session_report(ctx, "W1", 1, %{"bugs" => [%{"summary" => @bug, "severity" => "high"}]})
      add_test_file(ctx, @fix_test, "defmodule ResentTest do\nend\n")
      :ok
    end

    test "refuse the completion while no row quotes the bug", ctx do
      reason = denied!(complete(ctx))

      assert reason =~ "1 defect(s) the exploratory sessions of W1 found are still open"
      assert reason =~ ~s["#{@bug}" (no row quotes it)]
      assert reason =~ "Fix each in this task, older code included"
      assert reason =~ ".stride/.defects-W1.md"
    end

    test "refuse the task review too, on a branch without Android changes", ctx do
      assert denied!(review(ctx)) =~ ~s["#{@bug}" (no row quotes it)]

      defects_record(ctx, "| #{@bug} | #{@fix_test}:1 |")
      out = review(ctx)
      refute out && inspect(out) =~ "still open"
    end

    for {name, row} <- [
          {"an excuse", "older code, handed back"},
          {"a pre-existing label", "pre-existing, filed for later"},
          {"a drafted check", ".exploratory/checks/resent_check.exs:4"},
          {"a test the branch does not change", "test/kanban/other_test.exs:4"},
          {"a product file", "lib/kanban/resent.ex:4"},
          {"the user with no date", "the user said to leave it"}
        ] do
      test "stay open on #{name}", ctx do
        ctx.root |> Path.join("lib/kanban") |> File.mkdir_p!()
        ctx.root |> Path.join("lib/kanban/resent.ex") |> File.write!("defmodule Resent do\nend\n")
        defects_record(ctx, "| #{@bug} | #{unquote(row)} |")

        assert denied!(complete(ctx)) =~ "1 defect(s)"
      end
    end

    test "are closed by a row naming the fix's test in a file the branch changes", ctx do
      defects_record(ctx, "| a RESENT completion  erases the verdict. | #{@fix_test}:1 |")
      assert complete(ctx) == nil
    end

    test "are closed by a test the branch has committed", ctx do
      commit!(ctx.root, %{@fix_test => "defmodule ResentTest do\nend\n"}, "Fix")
      defects_record(ctx, "| #{@bug} | #{@fix_test}:1 |")
      assert complete(ctx) == nil
    end

    test "are closed by the user's dated word", ctx do
      defects_record(ctx, ~s(| #{@bug} | "leave it", user, 2026-12-23 |))
      assert complete(ctx) == nil
    end

    for path <- [
          "stride/hooks/test-stride-hook.sh",
          "stride/hooks/test-stride-hook.ps1",
          "stride-lite/test/smoke.sh",
          "stride-pi/extensions/hook-bridge/capture.test.ts"
        ] do
      test "are closed by #{path}, a test the task changes in a plugin repository (W3346)", ctx do
        plugin_change(ctx, unquote(path))
        defects_record(ctx, "| #{@bug} | #{unquote(path)}:7 (89g3) |")
        assert complete(ctx) == nil
      end
    end

    test "are closed by a plugin test the task's branch has committed (W3346)", ctx do
      repo = plugin_change(ctx, "stride/hooks/test-stride-hook.sh")
      git!(repo, ["add", "-A"])
      git!(repo, ["commit", "--quiet", "-m", "Fix"])

      defects_record(ctx, "| #{@bug} | stride/hooks/test-stride-hook.sh:7 |")
      assert complete(ctx) == nil
    end

    for {name, changed, named} <- [
          {"a plugin test the task does not change", "stride/hooks/test-stride-hook.sh",
           "stride/hooks/test-other.sh"},
          {"another plugin's test of the same name", "stride/hooks/test-stride-hook.sh",
           "stride-codex/hooks/test-stride-hook.sh"},
          {"a plugin file that is no test", "stride/hooks/stride-hook.sh",
           "stride/hooks/stride-hook.sh"},
          {"a plugin document", "stride/CHANGELOG.md", "stride/CHANGELOG.md"},
          {"a plugin's test fixture", "stride/test/fixtures/run.sh",
           "stride/test/fixtures/run.sh"}
        ] do
      test "stay open on #{name} (W3346)", ctx do
        plugin_change(ctx, unquote(changed))
        defects_record(ctx, "| #{@bug} | #{unquote(named)}:7 |")
        assert denied!(complete(ctx)) =~ "1 defect(s)"
      end
    end

    test "stay open on a plugin test changed on another task's branch (W3346)", ctx do
      repo = plugin_change(ctx, "stride/hooks/test-stride-hook.sh")
      git!(repo, ["checkout", "--quiet", "-b", "W2"])

      defects_record(ctx, "| #{@bug} | stride/hooks/test-stride-hook.sh:7 |")
      assert denied!(complete(ctx)) =~ "1 defect(s)"
    end

    test "stay open on a plugin test named without its line (W3346)", ctx do
      plugin_change(ctx, "stride/hooks/test-stride-hook.sh")
      defects_record(ctx, "| #{@bug} | stride/hooks/test-stride-hook.sh |")
      assert denied!(complete(ctx)) =~ "its row names no test as file:line"
    end

    test "each need a row, from every report and from its findings", ctx do
      session_report(ctx, "W1", 2, %{
        "findings" => %{"bugs" => [%{"summary" => "A | B is lost"}, %{"severity" => "low"}]}
      })

      defects_record(ctx, "| #{@bug} | #{@fix_test}:1 |")
      reason = denied!(complete(ctx))
      assert reason =~ "2 defect(s)"
      assert reason =~ ~s["A | B is lost" (no row quotes it)]
      assert reason =~ "a bug with no summary in .exploratory-W1-r2.json"
      refute reason =~ @bug

      defects_record(ctx, """
      | #{@bug} | #{@fix_test}:1 |
      | A \\| B is lost | #{@fix_test}:1 |
      | a bug with no summary in .exploratory-W1-r2.json | #{@fix_test}:1 |
      """)

      assert complete(ctx) == nil
    end

    test "refuse nothing without a report, without bugs or with one that does not parse", ctx do
      report = Path.join(ctx.root, ".stride/.exploratory-W1-r1.json")

      open =
        for text <- [~s({"bugs": []}), ~s({"bugs": null}), "[]", "{not json"],
            File.write!(report, text) == :ok and complete(ctx) != nil,
            do: text

      assert open == []

      File.rm!(report)
      assert complete(ctx) == nil
    end

    test "leave another task's report alone", ctx do
      ctx.root |> Path.join(".stride/.exploratory-W1-r1.json") |> File.rm!()
      session_report(ctx, "W12", 1, %{"bugs" => [%{"summary" => @bug}]})
      assert complete(ctx) == nil
    end

    test "leave a branch that names no task alone", ctx do
      git!(ctx.root, ["checkout", "--quiet", "-b", "spike"])
      assert complete(ctx) == nil
    end

    test "leave a command that only mentions the endpoint alone", ctx do
      refused =
        for command <- [
              "grep -rn /api/tasks/41/complete lib/",
              "cat > notes.txt <<'EOF'\n#{@complete}\nEOF",
              ~S(curl -s "https://stride.test/api/tasks/41")
            ],
            run(ctx, "pre-bash", "Bash", %{"command" => command}) != nil,
            do: command

      assert refused == []
    end
  end

  describe "the tests that list what a changed module holds (W3449)" do
    @device "lib/kanban/devices/device.ex"
    @catalog "lib/kanban/telemetry/catalog/devices.ex"
    @privacy_test "test/kanban_web/privacy_test.exs"
    @one_field "defmodule Kanban.Devices.Device do\n  schema \"devices\" do\n    field :name, :string\n  end\nend\n"
    @two_fields String.replace(
                  @one_field,
                  "  end\nend",
                  "    field :kind, :string\n  end\nend"
                )

    setup ctx do
      init_repo(ctx.root)
      git!(ctx.root, ["checkout", "--quiet", "main"])

      commit!(
        ctx.root,
        %{
          @device => @one_field,
          @catalog => "defmodule Kanban.Telemetry.Catalog.Devices do\nend\n",
          @privacy_test => "assert Device.__schema__(:fields) == [:name]\n",
          "test/kanban/board_test.exs" => "assert Board.__schema__(:fields) == [:name]\n",
          "test/kanban/telemetry/emit_test.exs" => "emit\n",
          "test/kanban/telemetry_test.exs" => "names\n"
        },
        "base"
      )

      git!(ctx.root, ["checkout", "--quiet", "-B", "W1"])
      write_transcript(ctx, [])
      :ok
    end

    test "refuse the completion and the task review until they ran, naming the command", ctx do
      add_test_file(ctx, @device, @two_fields)

      assert denied!(complete(ctx)) =~ "run `MIX_ENV=test mix test #{@privacy_test}` and fix"
      assert denied!(review(ctx)) =~ "run `MIX_ENV=test mix test #{@privacy_test}` and fix"
    end

    test "are needed for a committed field, an untracked schema and a removed field", ctx do
      commit!(ctx.root, %{@device => @two_fields}, "add a field")
      assert denied!(complete(ctx)) =~ @privacy_test

      commit!(ctx.root, %{@device => String.replace(@one_field, "field :name", "# name")}, "gone")
      assert denied!(complete(ctx)) =~ @privacy_test

      commit!(ctx.root, %{@device => @one_field}, "as it was")
      assert complete(ctx) == nil

      add_test_file(
        ctx,
        "lib/kanban/boards/board.ex",
        String.replace(@one_field, "Device", "Board")
      )

      reason = denied!(complete(ctx))
      assert reason =~ "test/kanban/board_test.exs"
      refute reason =~ @privacy_test
    end

    for {name, command} <- [
          {"the file", "MIX_ENV=test mix test test/kanban_web/privacy_test.exs"},
          {"its folder", "cd /p && MIX_ENV=test mix test test/other_test.exs test/kanban_web/"},
          {"every test", "MIX_ENV=test mix test > $LOG 2>&1"},
          {"the partitioned suite", "bash test/partitioned_test.sh --warnings-as-errors"}
        ] do
      test "are satisfied by a run of #{name} since the change", ctx do
        add_test_file(ctx, @device, @two_fields)
        write_transcript(ctx, [bash_call(ctx, unquote(command), 0)])
        assert complete(ctx) == nil
      end
    end

    for {name, command} <- [
          {"one line of the file", "mix test test/kanban_web/privacy_test.exs:12"},
          {"the failed tests only", "mix test --failed"},
          {"another file", "mix test test/kanban/board_test.exs"},
          {"a folder whose name only starts alike", "mix test test/kanban_web/privacy"},
          {"a variable", "mix test $FILES"},
          {"a search for the words", "grep -rn 'mix test' test/kanban_web/privacy_test.exs"}
        ] do
      test "are not satisfied by #{name}", ctx do
        add_test_file(ctx, @device, @two_fields)
        write_transcript(ctx, [bash_call(ctx, unquote(command), 0)])
        assert denied!(complete(ctx)) =~ @privacy_test
      end
    end

    test "must have run after the change, and may have run in a subagent", ctx do
      add_test_file(ctx, @device, @two_fields)
      write_transcript(ctx, [bash_call(ctx, "mix test #{@privacy_test}", -200)])
      assert denied!(complete(ctx)) =~ @privacy_test

      ctx
      |> subagent_transcript("runner")
      |> File.write!(encode([bash_call(ctx, "mix test #{@privacy_test}", 0)]))

      assert complete(ctx) == nil
    end

    test "are the telemetry tests for a changed catalog, each of them", ctx do
      add_test_file(ctx, @catalog, "defmodule Kanban.Telemetry.Catalog.Devices do\n  1\nend\n")
      reason = denied!(complete(ctx))
      assert reason =~ "mix test test/kanban/telemetry test/kanban/telemetry_test.exs`"

      write_transcript(ctx, [bash_call(ctx, "mix test test/kanban/telemetry", 0)])
      assert denied!(complete(ctx)) =~ "mix test test/kanban/telemetry_test.exs`"

      write_transcript(ctx, [
        bash_call(ctx, "mix test test/kanban/telemetry", 0),
        bash_call(ctx, "mix test test/kanban/telemetry_test.exs", 10)
      ])

      assert complete(ctx) == nil
    end

    test "are not asked for when a schema's fields stay, or another module changes", ctx do
      add_test_file(ctx, @device, @one_field <> "# field :kind is gone\n")
      add_test_file(ctx, "lib/kanban/plain.ex", "defmodule Device do\n  # field :x\nend\n")
      assert complete(ctx) == nil
    end
  end

  describe "a database constraint no test names (W3449)" do
    @migration "priv/repo/migrations/20270101000000_add_kinds.exs"
    @constraints """
    def change do
      create constraint(:devices, :devices_kind, check: "kind IN ('a')")

      create constraint("devices", "devices_environment",
               check: "environment IN ('a')")
      # create constraint(:devices, :devices_old, check: "1 = 1")
      drop constraint(:devices, :devices_gone)
    end
    """

    setup ctx do
      init_repo(ctx.root)
      write_transcript(ctx, [])
      :ok
    end

    test "refuses the task review, naming each one the migration makes", ctx do
      add_test_file(ctx, @migration, @constraints)
      reason = denied!(review(ctx))

      assert reason =~
               "no test names the database constraint(s) devices_kind, devices_environment"

      refute reason =~ "devices_old"
      refute reason =~ "devices_gone"
    end

    test "is satisfied one name at a time, by a whole word in a test file", ctx do
      add_test_file(ctx, @migration, @constraints)

      add_test_file(
        ctx,
        "test/a_test.exs",
        ~s(constraint: "devices_kind", "devices_environment2")
      )

      add_test_file(ctx, "test/support/names.ex", "devices_environment")
      assert denied!(review(ctx)) =~ "constraint(s) devices_environment that"

      add_test_file(ctx, "test/b_test.exs", ~s(constraint: "devices_environment"))
      refute inspect(review(ctx)) =~ "constraint(s)"
    end

    test "is not asked of an older migration the branch edits", ctx do
      git!(ctx.root, ["checkout", "--quiet", "main"])
      commit!(ctx.root, %{@migration => @constraints}, "older")
      git!(ctx.root, ["checkout", "--quiet", "-B", "W1"])
      add_test_file(ctx, @migration, @constraints <> "# a note\n")
      refute inspect(review(ctx)) =~ "constraint(s)"
    end
  end

  describe "a request with no deadline of its own (W3450)" do
    @client "lib/kanban/shop/client.ex"
    @timed "defmodule C do\n  @options [\n    receive_timeout: 5_000\n  ]\nend\n"

    setup ctx do
      init_repo(ctx.root)
      write_transcript(ctx, [])
      :ok
    end

    test "refuses the task review for a timeout alone, naming its line", ctx do
      add_test_file(ctx, @client, @timed)
      assert denied!(review(ctx)) =~ "#{@client}:3 bounds each wait of a request"

      add_test_file(ctx, @client, String.replace(@timed, "receive_timeout: 5_000", "a: 1"))
      refute inspect(review(ctx)) =~ "bounds each wait"
    end

    test "is satisfied by a task that ends the whole call and is not linked", ctx do
      call = "Task.Supervisor.async_nolink(Kanban.TaskSupervisor, f) |> Task.yield(9_000)\n"
      add_test_file(ctx, @client, @timed <> call)
      refute inspect(review(ctx)) =~ "bounds each wait"
    end

    test "is not satisfied by an unlinked task nothing ends", ctx do
      call = "Task.Supervisor.async_nolink(Kanban.TaskSupervisor, f) |> Task.await()\n"
      add_test_file(ctx, @client, @timed <> call)
      assert denied!(review(ctx)) =~ "bounds each wait"
    end

    test "may name who holds the deadline, with a reason", ctx do
      add_test_file(ctx, @client, String.replace(@timed, "5_000", "5_000 # deadline-ok: Oban"))
      refute inspect(review(ctx)) =~ "bounds each wait"

      above = String.replace(@timed, "    receive", "    # deadline-ok: the worker\n    receive")
      add_test_file(ctx, @client, above)
      refute inspect(review(ctx)) =~ "bounds each wait"

      add_test_file(ctx, @client, String.replace(@timed, "5_000", "5_000 # deadline-ok:"))
      assert denied!(review(ctx)) =~ "bounds each wait"
    end

    test "is asked only of added code lines", ctx do
      git!(ctx.root, ["checkout", "--quiet", "main"])
      commit!(ctx.root, %{@client => @timed}, "older")
      git!(ctx.root, ["checkout", "--quiet", "-B", "W1"])
      docs = "# receive_timeout: 5 bounds a wait\n@doc \"`request_timeout: 5` too\"\n"
      add_test_file(ctx, @client, @timed <> docs)
      add_test_file(ctx, "test/client_test.exs", "[receive_timeout: 5]\n")
      refute inspect(review(ctx)) =~ "bounds each wait"
    end

    test "refuses a linked task in a file that ends its tasks early", ctx do
      add_test_file(
        ctx,
        @client,
        "task = Task.async(f)\nTask.yield(task, 5) || Task.shutdown(task)"
      )

      assert denied!(review(ctx)) =~ "#{@client}:1 links the task to its caller"

      add_test_file(ctx, @client, "f |> Task.async() |> Task.await()\nTask.async(f)\n")
      refute inspect(review(ctx)) =~ "links the task"
    end
  end

  describe "a key read with no rescue (W3450)" do
    @reader "lib/kanban/shop/key.ex"
    @bare "defmodule K do\n  def read(key) do\n    :public_key.pem_decode(key)\n  end\nend\n"
    @rescued String.replace(
               @bare,
               "(key)\n  end",
               "(key)\n  rescue\n    _error -> :error\n  end"
             )

    setup ctx do
      init_repo(ctx.root)
      write_transcript(ctx, [])
      :ok
    end

    test "refuses the task review, naming its line", ctx do
      add_test_file(ctx, @reader, @bare)
      assert denied!(review(ctx)) =~ "#{@reader}:3 calls pem_decode with no rescue"
    end

    test "is satisfied by a rescue in the same function only", ctx do
      add_test_file(ctx, @reader, @rescued)
      refute inspect(review(ctx)) =~ "pem_decode"

      other = "  def other do\n    1\n  rescue\n    _error -> 2\n  end\nend\n"
      add_test_file(ctx, @reader, String.replace_suffix(@bare, "end\n", other))
      assert denied!(review(ctx)) =~ "calls pem_decode with no rescue"
    end

    test "is read in the config too, where a try holds it", ctx do
      add_test_file(ctx, "config/runtime.exs", "read = fn k -> :public_key.pem_decode(k) end\n")
      assert denied!(review(ctx)) =~ "config/runtime.exs:1 calls pem_decode"

      held = "try do\n  :public_key.pem_decode(k)\nrescue\n  _error -> false\nend\n"
      add_test_file(ctx, "config/runtime.exs", held)
      refute inspect(review(ctx)) =~ "pem_decode"
    end

    test "may say the key is a public one", ctx do
      noted =
        String.replace(@bare, "    :public", "    # pem-ok: a public certificate\n    :public")

      add_test_file(ctx, @reader, noted)
      refute inspect(review(ctx)) =~ "calls pem_decode"
    end
  end

  describe "pre-bash, the next claim after an Android task" do
    setup ctx do
      init_repo(ctx.root)
      git!(ctx.root, ["checkout", "--quiet", "main"])
      write_transcript(ctx, [])
      # Each task here outgrew its size, so it owes a retro.
      for task <- ~w(W5 W6 W7 W8 W9), do: size_note(ctx, task)

      # The repositories here have no mix project: the Elixir check is a stand-in that passes.
      check = fake_elixir_check(ctx, 0)
      {:ok, gate_env: check.gate_env, check_log: check.check_log}
    end

    test "leaves the next claim free after an Android task that went cleanly", ctx do
      ctx.root |> Path.join(".stride/.size-W5.md") |> File.rm!()

      write_transcript(
        ctx,
        claimed(ctx, "W5", 0) ++ returned_dispatch(ctx, "stride:task-reviewer", 10, "review W5")
      )

      commit!(ctx.root, %{@review_screen => "class ReviewScreen\n"}, "Completed task W5: Build")
      assert claim_call(ctx) == nil
    end

    test "counts a second task review as a task that went wrong", ctx do
      ctx.root |> Path.join(".stride/.size-W5.md") |> File.rm!()

      write_transcript(
        ctx,
        claimed(ctx, "W5", 0) ++
          returned_dispatch(ctx, "stride:task-reviewer", 10, "review W5") ++
          returned_dispatch(ctx, "stride:task-reviewer", 20, "review W5, round 2")
      )

      commit!(ctx.root, %{@review_screen => "class ReviewScreen\n"}, "Completed task W5: Build")
      assert denied!(claim_call(ctx)) =~ "W5 was an Android task that went wrong"
    end

    test "finds the claim and both reviews without opening a transcript older than the claim",
         ctx do
      approved_size_note(ctx, "W5", -50)
      write_transcript(ctx, [])
      ctx |> subagent_transcript("runner") |> File.write!(encode(two_reviews(ctx, "W5")))
      unreadable_transcript(ctx, "old", -100)
      commit!(ctx.root, %{@review_screen => "class ReviewScreen\n"}, "Completed task W5: Build")

      assert denied!(claim_call(ctx)) =~ "W5 was an Android task that went wrong"
    end

    test "takes the latest claim of the task when an older one stands after it", ctx do
      approved_size_note(ctx, "W5", 50)
      write_transcript(ctx, claimed(ctx, "W5", 100) ++ claimed(ctx, "W5", 0))
      commit!(ctx.root, %{@review_screen => "class ReviewScreen\n"}, "Completed task W5: Build")

      assert claim_call(ctx) == nil
    end

    test "reads a claim in a line longer than one search block, and what stands after it", ctx do
      ctx.root |> Path.join(".stride/.size-W5.md") |> File.rm!()
      padding = String.duplicate("x", 17 * 1024 * 1024)
      [call, result | reviews] = two_reviews(ctx, "W5")
      long = put_in(result, ["toolUseResult"], %{"stdout" => padding})
      last = %{"type" => "attachment", "content" => padding}
      write_transcript(ctx, [call, long | reviews] ++ [last])
      commit!(ctx.root, %{@review_screen => "class ReviewScreen\n"}, "Completed task W5: Build")

      assert denied!(claim_call(ctx)) =~ "W5 was an Android task that went wrong"
    end

    test "refuses until a commit after the task changes the Android skills, agents or hooks",
         ctx do
      write_transcript(ctx, claimed(ctx, "W5", 0))
      commit!(ctx.root, %{@review_screen => "class ReviewScreen\n"}, "Completed task W5: Build")

      reason = denied!(claim_call(ctx))
      assert reason =~ "W5 was an Android task"
      assert reason =~ "stride-android-retro"
      assert reason =~ "no log"

      ctx.root
      |> Path.join(".claude/skills/stride-android/SKILL.md")
      |> File.write!("- a line\n")

      assert denied!(claim_call(ctx)) =~ "W5 was an Android task"

      git!(ctx.root, ["add", "-f", ".claude/skills/stride-android/SKILL.md"])
      git!(ctx.root, ["commit", "--quiet", "-m", "Improve the Android skills after W5"])
      assert claim_call(ctx) == nil
    end

    test "keeps the next task's approved size record even while the retro gate refuses (W3040)",
         ctx do
      write_transcript(ctx, claimed(ctx, "W5", 0))
      commit!(ctx.root, %{@review_screen => "class ReviewScreen\n"}, "Completed task W5: Build")

      text =
        "about 20 files, tests, docs and skill references included\ngo on (user, 2026-12-17)\n"

      size_note(ctx, "W2844", text)
      ctx.root |> Path.join(".stride/claim.json") |> write_json(%{"identifier" => "W2844"})

      assert denied!(body_claim(ctx)) =~ "W5 was an Android task"
      assert ctx.root |> Path.join(".stride/.size-W2844.approved") |> File.read!() == text
    end

    test "counts a lessons rule or a hook as an improvement, and more Kotlin not", ctx do
      write_transcript(ctx, claimed(ctx, "W5", 0) ++ claimed(ctx, "W6", 10))
      commit!(ctx.root, %{@review_screen => "class ReviewScreen\n"}, "Completed task W5: Build")
      commit!(ctx.root, %{@review_screen => "class ReviewScreen2\n"}, "Fix the screen")
      assert denied!(claim_call(ctx)) =~ "W5 was an Android task"

      commit!(ctx.root, %{"lib/mix/android/lessons.ex" => "# rule\n"}, "Add a lessons rule")
      assert claim_call(ctx) == nil

      commit!(ctx.root, %{@review_screen => "class ReviewScreen3\n"}, "Completed task W6: Next")
      commit!(ctx.root, %{".claude/hooks/skill_gate.py" => "# check\n"}, "Add a check")
      assert claim_call(ctx) == nil
    end

    test "refuses while the Elixir the improvement commit changed fails the format and credo check",
         ctx do
      ctx = fake_elixir_check(ctx, 1)
      write_transcript(ctx, claimed(ctx, "W5", 0))
      commit!(ctx.root, %{@review_screen => "class ReviewScreen\n"}, "Completed task W5: Build")

      commit!(
        ctx.root,
        %{".claude/hooks/x" => "# check\n", "test/foo_test.exs" => "defmodule FooTest do\nend\n"},
        "Improve the Android checks after W5"
      )

      reason = denied!(claim_call(ctx))
      assert reason =~ "Skill gate, before claiming:"
      assert reason =~ "does not pass"
      assert reason =~ "mix format --check-formatted"
      assert reason =~ "mix credo --strict"
      assert reason =~ "test/foo_test.exs"
      refute reason =~ ".claude/hooks/x"
      assert reason =~ "fake check output 1"
      assert reason =~ "fake check output 10"
      refute reason =~ "fake check output 11"
      assert reason =~ "Fix them in a new commit before claiming"
      assert File.read!(ctx.check_log) =~ "test/foo_test.exs"
    end

    test "checks the Elixir of every commit since the task, and only what still exists", ctx do
      ctx = fake_elixir_check(ctx, 1)
      write_transcript(ctx, claimed(ctx, "W5", 0))
      commit!(ctx.root, %{@review_screen => "class ReviewScreen\n"}, "Completed task W5: Build")
      commit!(ctx.root, %{".claude/hooks/x" => "# check\n", "lib/a.ex" => "# a\n"}, "Improve")
      commit!(ctx.root, %{"lib/b.ex" => "# b\n"}, "Another fix")
      git!(ctx.root, ["rm", "--quiet", "lib/a.ex"])
      git!(ctx.root, ["commit", "--quiet", "-m", "Drop a"])

      reason = denied!(claim_call(ctx))
      assert reason =~ "lib/b.ex"
      refute reason =~ "lib/a.ex"
    end

    test "allows the claim when the Elixir the improvement commit changed passes", ctx do
      ctx = fake_elixir_check(ctx, 0)
      write_transcript(ctx, claimed(ctx, "W5", 0))
      commit!(ctx.root, %{@review_screen => "class ReviewScreen\n"}, "Completed task W5: Build")

      commit!(
        ctx.root,
        %{".claude/hooks/x" => "# check\n", "test/foo_test.exs" => "defmodule FooTest do\nend\n"},
        "Improve the Android checks after W5"
      )

      assert claim_call(ctx) == nil
      assert File.read!(ctx.check_log) =~ "test/foo_test.exs"
    end

    test "does not run the check when the improvement commit changed no Elixir", ctx do
      ctx = fake_elixir_check(ctx, 1)
      write_transcript(ctx, claimed(ctx, "W5", 0))
      commit!(ctx.root, %{@review_screen => "class ReviewScreen\n"}, "Completed task W5: Build")

      commit!(
        ctx.root,
        %{".claude/hooks/x" => "# check\n", "docs/notes.md" => "notes\n"},
        "Improve the Android checks after W5"
      )

      assert claim_call(ctx) == nil
      refute File.exists?(ctx.check_log)
    end

    test "fails open when the check cannot be run", ctx do
      ctx =
        Map.put(ctx, :gate_env, [
          {"SKILL_GATE_ELIXIR_CHECK", Path.join(ctx.tmp_dir, "no-such-check")}
        ])

      write_transcript(ctx, claimed(ctx, "W5", 0))
      commit!(ctx.root, %{@review_screen => "class ReviewScreen\n"}, "Completed task W5: Build")

      commit!(
        ctx.root,
        %{".claude/hooks/x" => "# check\n", "lib/a.ex" => "defmodule A do\nend\n"},
        "Improve the Android checks after W5"
      )

      assert claim_call(ctx) == nil
    end

    test "leaves a Phoenix task alone, and counts mobile work only while the Android hook set is on",
         ctx do
      assert claim_call(ctx) == nil

      commit!(ctx.root, %{"lib/kanban/a.ex" => "defmodule A, do: nil\n"}, "Completed task W7: A")
      assert claim_call(ctx) == nil

      ctx.root
      |> Path.join(".stride.md")
      |> File.write!("## after_doing\nbash test/android_checks.sh\n")

      assert claim_call(ctx) == nil

      commit!(
        ctx.root,
        %{"lib/kanban/mobile/strings/msgids.ex" => "# strings\n"},
        "Completed task W8: Strings"
      )

      assert denied!(claim_call(ctx)) =~ "W8 was an Android task"
    end

    test "leaves a task that touched only the Android copy of the API contract alone", ctx do
      write_transcript(ctx, claimed(ctx, "W5", 0) ++ claimed(ctx, "W6", 10))

      commit!(
        ctx.root,
        %{
          "mobile/android/core/network/openapi.json" => "{}\n",
          "mobile/shared/openapi.json" => "{}\n"
        },
        "Completed task W5: Contract"
      )

      assert claim_call(ctx) == nil

      commit!(
        ctx.root,
        %{
          "mobile/android/core/network/openapi.json" => "{\"a\":1}\n",
          @review_screen => "class ReviewScreen\n"
        },
        "Completed task W6: Contract and screen"
      )

      assert denied!(claim_call(ctx)) =~ "W6 was an Android task"
    end

    test "leaves a session that did not claim the Android task free to claim", ctx do
      commit!(ctx.root, %{@review_screen => "class ReviewScreen\n"}, "Completed task W5: Build")
      assert claim_call(ctx) == nil

      write_transcript(ctx, claimed(ctx, "W9", 0))
      assert claim_call(ctx) == nil
    end

    test "counts only a claim's result, not another call that returned the task", ctx do
      commit!(ctx.root, %{@review_screen => "class ReviewScreen\n"}, "Completed task W5: Build")
      id = "toolu_get"
      get = bash_call(ctx, ~S(curl -s "$URL/api/tasks/W5"), 0)

      get =
        put_in(get, ["message", "content"], [hd(get["message"]["content"]) |> Map.put("id", id)])

      result =
        tool_result(
          ctx,
          0,
          %{
            "type" => "tool_result",
            "tool_use_id" => id,
            "content" => ~s({"data":{"identifier":"W5"}})
          },
          %{}
        )

      write_transcript(ctx, [get, result])
      assert claim_call(ctx) == nil
    end

    test "refuses a session whose subagent claimed the Android task", ctx do
      write_transcript(ctx, [])
      ctx |> subagent_transcript("a1") |> File.write!(encode(claimed(ctx, "W5", 0)))
      commit!(ctx.root, %{@review_screen => "class ReviewScreen\n"}, "Completed task W5: Build")

      assert denied!(claim_call(ctx)) =~ "W5 was an Android task"
    end

    # A size record the user approved before the claim is the task's new estimate (W2845).
    @approved "W5 size at claim: three modules, about 25-35 files\ngo on (user, 2026-12-16)\n"
    @review_dir_files "mobile/android/feature/review/src/main/kotlin/com/stridelikeaboss/feature/review"

    test "does not count a size record with the go-on written before the claim (W2845)", ctx do
      write_transcript(ctx, claimed(ctx, "W5", 0))
      dated_size_note(ctx, "W5", @approved, -100)
      complete_w5(ctx, 4)

      assert claim_call(ctx) == nil
    end

    test "counts the task when its commit changed over twice the files the record states (W2845)",
         ctx do
      write_transcript(ctx, claimed(ctx, "W5", 0))

      dated_size_note(
        ctx,
        "W5",
        "about 1-2 files in feature/review\ngo on (user, 2026-12-16)\n",
        -100
      )

      complete_w5(ctx, 5)

      assert denied!(claim_call(ctx)) =~ "W5 was an Android task that went wrong"
    end

    test "counts only the files its upper number allows, screenshots and records aside (W2845)",
         ctx do
      write_transcript(ctx, claimed(ctx, "W5", 0))

      dated_size_note(
        ctx,
        "W5",
        "about 1-2 files in feature/review\ngo on (user, 2026-12-16)\n",
        -100
      )

      files =
        for n <- 1..4, into: %{}, do: {"#{@review_dir_files}/File#{n}.kt", "class File#{n}\n"}

      files =
        for n <- 1..3, into: files, do: {"#{@review_dir_files}/shot#{n}.png", "png"}

      commit!(
        ctx.root,
        Map.put(files, ".stride/.task-W5.json", "{}\n"),
        "Completed task W5: Build"
      )

      assert claim_call(ctx) == nil
    end

    test "ignores the file count when the approved record states none (W2845)", ctx do
      write_transcript(ctx, claimed(ctx, "W5", 0))

      dated_size_note(
        ctx,
        "W5",
        "feature:review and app, many files\ngo on (user, 2026-12-16)\n",
        -100
      )

      complete_w5(ctx, 6)

      assert claim_call(ctx) == nil
    end

    test "judges by the record kept at the claim, not one edited after it (W2848)", ctx do
      write_transcript(ctx, claimed(ctx, "W5", 0))
      dated_size_note(ctx, "W5", @approved <> "Count at the review: 40 files\n", 100)
      ctx.root |> Path.join(".stride/.size-W5.approved") |> File.write!(@approved)
      complete_w5(ctx, 4)

      assert claim_call(ctx) == nil
    end

    test "counts the task when it outgrew the record kept at the claim (W2848)", ctx do
      write_transcript(ctx, claimed(ctx, "W5", 0))
      dated_size_note(ctx, "W5", "about 1-2 files\ngo on (user, 2026-12-16)\n", -100)

      ctx.root
      |> Path.join(".stride/.size-W5.approved")
      |> File.write!("about 1-2 files\ngo on (user, 2026-12-16)\n")

      complete_w5(ctx, 5)

      assert denied!(claim_call(ctx)) =~ "W5 was an Android task that went wrong"
    end

    test "counts a record without the go-on, written before the claim (W2845)", ctx do
      write_transcript(ctx, claimed(ctx, "W5", 0))
      dated_size_note(ctx, "W5", "W5 size at claim: about 25-35 files\n", -100)
      complete_w5(ctx, 4)

      assert denied!(claim_call(ctx)) =~ "W5 was an Android task that went wrong"
    end

    test "counts a record with the go-on that was written after the claim (W2845)", ctx do
      write_transcript(ctx, claimed(ctx, "W5", 0))
      dated_size_note(ctx, "W5", @approved, 100)
      complete_w5(ctx, 4)

      assert denied!(claim_call(ctx)) =~ "W5 was an Android task that went wrong"
    end

    test "counts a second task review even with an approved record (W2845)", ctx do
      write_transcript(
        ctx,
        claimed(ctx, "W5", 0) ++
          returned_dispatch(ctx, "stride:task-reviewer", 10, "review W5") ++
          returned_dispatch(ctx, "stride:task-reviewer", 20, "review W5, round 2")
      )

      dated_size_note(ctx, "W5", @approved, -100)
      complete_w5(ctx, 4)

      assert denied!(claim_call(ctx)) =~ "W5 was an Android task that went wrong"
    end

    test "counts the record when the claim time cannot be told (W2845)", ctx do
      ctx.root
      |> Path.join(".stride.md")
      |> File.write!("## after_doing\nbash test/android_checks.sh\n")

      dated_size_note(ctx, "W5", @approved, -100)
      complete_w5(ctx, 4)

      assert denied!(claim_call(ctx)) =~ "W5 was an Android task that went wrong"
    end

    test "checks only a command that runs the claim, not one that writes it", ctx do
      write_transcript(ctx, claimed(ctx, "W5", 0))
      commit!(ctx.root, %{@review_screen => "class ReviewScreen\n"}, "Completed task W5: Build")

      writes = "cat > t.sh <<'EOF'\ncurl -s -X POST \"$URL/api/tasks/claim\"\nEOF"
      assert run(ctx, "pre-bash", "Bash", %{"command" => writes}) == nil
      assert run(ctx, "pre-bash", "Bash", %{"command" => "git log --grep=api/tasks/claim"}) == nil
    end
  end

  describe "pre-bash, a claim whose Android key_files are stale (W2844)" do
    @review_dir "mobile/android/feature/review/src/main/kotlin/com/stridelikeaboss/feature/review"
    @stale_dir "mobile/android/feature/review/src/main/kotlin/com/stridelikeaboss/app/feature/review"
    @stale_test_dir "mobile/android/feature/review/src/test/kotlin/com/stridelikeaboss/app/feature/review"

    setup ctx do
      write_transcript(ctx, [])
      ctx.root |> Path.join(@review_dir) |> File.mkdir_p!()
      ctx.root |> Path.join(".stride/claim.json") |> write_json(%{"identifier" => "W2844"})
      :ok
    end

    test "refuses a claim whose Android key_files sit in folders that do not exist", ctx do
      saved_response(ctx, w2844_key_files())

      reason = denied!(body_claim(ctx))
      assert reason =~ "Skill gate, before claiming W2844"
      assert reason =~ "folders that do not exist: #{@stale_dir}, #{@stale_test_dir}."
      refute reason =~ "#{@review_dir},"
      refute reason =~ "lib/kanban/mobile"
      assert reason =~ "older than the code"
      assert reason =~ "dispatch the explorer (stride:task-explorer) on W2844"
      assert reason =~ "write .stride/.size-W2844.md from the acceptance criteria"

      assert reason =~
               "count :app when a feature screen needs a host callback, route or Custom Tab"

      assert reason =~ "then claim. Ready means build it, whatever the size"
      assert reason =~ "do not stop, ask the user or hand the task back"
    end

    test "reads the task file and an inline body, and refuses while the size record lacks the go-on",
         ctx do
      task_file(ctx, "W2844", %{
        "data" => %{"identifier" => "W2844", "key_files" => w2844_key_files()}
      })

      size_note(ctx, "W2844", "feature/review and app, 9 files, now large\n")

      inline =
        ~S(U=https://stride.test; curl -s -X POST "$U/api/tasks/claim" -d '{"identifier": "W2844"}')

      assert denied!(run(ctx, "pre-bash", "Bash", %{"command" => inline})) =~
               "before claiming W2844"
    end

    test "allows the claim once the size record has the user's go-on line", ctx do
      saved_response(ctx, w2844_key_files())
      size_note(ctx, "W2844", "feature/review and app, 9 files\ngo on (user, 2026-12-16)\n")

      assert body_claim(ctx) == nil
    end

    test "allows a go-on with text after the date and keeps the record as approved (W2848)",
         ctx do
      saved_response(ctx, w2844_key_files())

      text =
        "about 20 files, tests, docs and skill references included, screenshots left out\n" <>
          "go on (user, 2026-12-17, standing rule: a task in Ready means build it)\n"

      size_note(ctx, "W2844", text)

      assert body_claim(ctx) == nil
      assert ctx.root |> Path.join(".stride/.size-W2844.approved") |> File.read!() == text
    end

    test "refuses a go-on record whose file count leaves out tests and docs (W2848)", ctx do
      size_note(ctx, "W2844", "about 15-20 hand-written files\ngo on (user, 2026-12-17)\n")

      reason = denied!(body_claim(ctx))
      assert reason =~ "Skill gate, before claiming W2844"
      assert reason =~ "tests, docs and skill references"
      refute ctx.root |> Path.join(".stride/.size-W2844.approved") |> File.exists?()
    end

    @go_on "go on (user, 2026-12-17)\n"

    test "refuses a go-on record whose feature module leaves out app and core:designsystem (W2850)",
         ctx do
      size_note(ctx, "W2844", "Modules: feature:agents, core:data\n" <> @go_on)

      reason = denied!(body_claim(ctx))
      assert reason =~ "Skill gate, before claiming W2844"
      assert reason =~ "names a feature module in its Modules: line"

      assert reason =~
               "leaves out `app` (a feature screen needs its Hilt module, the debug stub and the route in :app)"

      assert reason =~
               "`core:designsystem` (a screen usually needs a designsystem component, style or string)"

      assert reason =~ "`no :app wiring`"
      refute ctx.root |> Path.join(".stride/.size-W2844.approved") |> File.exists?()
    end

    test "names only the module a go-on record's Modules line leaves out (W2850)", ctx do
      size_note(ctx, "W2844", "- Modules: feature:agents, :app, core:data\n" <> @go_on)
      reason = denied!(body_claim(ctx))
      assert reason =~ "leaves out `core:designsystem` ("
      refute reason =~ "leaves out `app`"

      size_note(ctx, "W2844", "**Modules:** feature/agents, core/designsystem\n" <> @go_on)
      reason = denied!(body_claim(ctx))
      assert reason =~ "leaves out `app` ("
      refute reason =~ "`core:designsystem` ("
    end

    test "allows a go-on record that names app and core:designsystem with its feature module (W2850)",
         ctx do
      text = "Modules: feature:agents, app, core:designsystem, core:data\n" <> @go_on
      size_note(ctx, "W2844", text)

      assert body_claim(ctx) == nil
      assert ctx.root |> Path.join(".stride/.size-W2844.approved") |> File.read!() == text
    end

    test "allows a feature module without app or core:designsystem when the record says why (W2850)",
         ctx do
      size_note(
        ctx,
        "W2844",
        "Modules: feature:agents, core:data\nno :app wiring; no core:designsystem: a model-only change\n" <>
          @go_on
      )

      assert body_claim(ctx) == nil
    end

    test "asks nothing of the app or designsystem when the Modules line names no feature module (W2850)",
         ctx do
      size_note(ctx, "W2844", "Modules: core:data, core:network\n" <> @go_on)
      assert body_claim(ctx) == nil

      size_note(ctx, "W2844", "grew to feature:agents and core:data\n" <> @go_on)
      assert body_claim(ctx) == nil
    end

    test "allows a claim whose Android key_files sit in folders that exist", ctx do
      saved_response(ctx, [%{"file_path" => "#{@review_dir}/LargeChangeBanner.kt"}])
      assert body_claim(ctx) == nil
    end

    test "allows the claim when no saved task JSON names the task", ctx do
      assert body_claim(ctx) == nil

      saved_response(ctx, w2844_key_files(), "W2845")
      assert body_claim(ctx) == nil
    end
  end

  describe "pre-bash, commands that print the token or lose the URL (W2845)" do
    # Fake values only: a real token never goes into a test.
    @env_helper "# reads .stride_auth.md and prints it\nTOKEN=fake-token-for-tests\necho $TOKEN\n"

    @token_printers [
      ~S[source .stride/env.sh],
      ~S[. .stride/env.sh && echo ok],
      ~S[cd .stride && source env.sh],
      ~S[FOO=1 source ./.stride/env.sh],
      ~S[source .stride_auth.md],
      ~S[cat .stride/plain.sh; . ~/work/.stride_auth.md],
      "bash <<'EOF'\nsource .stride/env.sh\nEOF"
    ]

    @token_keepers [
      ~S[source .stride/plain.sh],
      ~S[bash .stride/env.sh],
      ~S[cat .stride/env.sh],
      ~S[source "$HOME/.profile"],
      ~S[echo "source .stride/env.sh"],
      ~S[grep -n stride_auth .stride/env.sh],
      "cat <<'EOF'\nsource .stride/env.sh\nEOF"
    ]

    @file_printers [
      ~S[cat .stride_auth.md],
      ~S[cat < .stride_auth.md],
      ~S[cat .stride_auth.md 2>/dev/null],
      ~S[cd docs && cat ../.stride_auth.md],
      ~S[FOO=1 head -5 ~/work/.stride_auth.md],
      ~S(sed 's/stride_[a-z]*/MASK/' .stride_auth.md),
      ~S[sed -n -e 's/a/b/p' .stride_auth.md | cut -c1-20],
      ~S[grep -n Token .stride_auth.md],
      ~S[grep -e Token .stride_auth.md],
      ~S[grep --regexp=Token .stride_auth.md],
      ~S[sed < .stride_auth.md s/a/b/],
      ~S[cat .stride_auth.md 2> .stride/errors.txt],
      ~S[awk '{print $1}' .stride_auth.md > /dev/stderr],
      ~S[cat .stride_auth*],
      "bash <<'EOF'\ncat .stride_auth.md\nEOF"
    ]

    @file_readers [
      ~S[T=$(sed -n 's/a/b/p' .stride_auth.md)],
      ~S[T="$(grep Token .stride_auth.md | cut -c1-9)"; echo ok],
      ~S[U=$(echo x; cat .stride_auth.md)],
      ~S[grep -c Token .stride_auth.md],
      ~S[grep -qi token .stride_auth.md && echo there],
      ~S[grep --count Token .stride_auth.md],
      ~S[sed -n 1p .stride_auth.md > .stride/first.txt],
      ~S[cat .stride_auth.md &> .stride/all.txt],
      ~S[grep -rn .stride_auth.md docs/],
      ~S[ls -l .stride_auth.md],
      ~S[echo "cat .stride_auth.md"],
      "cat > .stride/tok.sh <<'EOF'\nsed -n 1p .stride_auth.md\nEOF"
    ]

    @unassigned_urls [
      ~S[curl -s -X POST "$URL/api/tasks/claim"],
      ~S[curl -s "${BASE}/api/tasks/W1"],
      ~S[T=fake-token-for-tests; curl -s -X PATCH "$URL/api/tasks/W1/complete" -H "Authorization: Bearer $T"],
      ~S[bash url.sh; curl -s "$U/api/tasks/next"],
      ~S[R=$(curl -s "$URL/api/tasks/next")],
      ~S[BASE_URL=https://stride.test; curl -s "$URL/api/tasks/next"]
    ]

    @assigned_urls [
      ~S[U=$(bash url.sh); T=$(bash tok.sh); curl -s -X PATCH "$U/api/tasks/W1/complete" -H "Authorization: Bearer $T"],
      ~S[curl -s -X POST https://stride.test/api/tasks/claim],
      ~S[export URL=https://stride.test && curl -s "$URL/api/tasks/next"],
      ~S[read -r U < .stride/url.txt; curl -s "$U/api/tasks/next"],
      ~S[curl -s "${URL:-https://stride.test}/api/tasks/next"],
      ~S[curl -s "$URL/health"],
      ~S[echo "$URL/api/tasks/claim"],
      ~S[grep -rn "$URL/api/tasks" docs/]
    ]

    setup ctx do
      write_transcript(ctx, [])
      dir = Path.join(ctx.root, ".stride")
      File.mkdir_p!(dir)
      dir |> Path.join("env.sh") |> File.write!(@env_helper)
      dir |> Path.join("plain.sh") |> File.write!("echo plain\n")
      :ok
    end

    test "refuses source and . on a file that reads .stride_auth.md", ctx do
      for command <- @token_printers do
        reason = denied!(run(ctx, "pre-bash", "Bash", %{"command" => command}))
        assert reason =~ "runs source on a file that reads .stride_auth.md", command
        assert reason =~ "can print the token into the transcript"
        assert reason =~ "`U=$(bash url.sh); T=$(bash tok.sh)`"
        refute reason =~ "fake-token-for-tests"
      end
    end

    test "lets other sourcing and commands that only mention the file through", ctx do
      for command <- @token_keepers do
        assert run(ctx, "pre-bash", "Bash", %{"command" => command}) == nil,
               "expected no refusal for: #{command}"
      end
    end

    # The names are inspected: each names the test's tmp_dir, and a line break in a
    # path crashes the dev server's file watcher.
    for command <- @file_printers do
      test "refuses to print the auth file: #{inspect(command)}", ctx do
        reason = denied!(run(ctx, "pre-bash", "Bash", %{"command" => unquote(command)}))
        assert reason =~ "prints .stride_auth.md into the transcript"
        assert reason =~ "`U=$(bash url.sh); T=$(bash tok.sh)`"
      end
    end

    for command <- @file_readers do
      test "lets a command that prints no line of the auth file through: #{inspect(command)}",
           ctx do
        assert run(ctx, "pre-bash", "Bash", %{"command" => unquote(command)}) == nil
      end
    end

    test "refuses a Stride API curl whose URL begins with a variable the command never assigns",
         ctx do
      for command <- @unassigned_urls do
        reason = denied!(run(ctx, "pre-bash", "Bash", %{"command" => command}))
        assert reason =~ ~r/begins with \$(URL|BASE|U), which it never assigns/, command
        assert reason =~ "\"No host part\""
        assert reason =~ "`U=$(bash url.sh); T=$(bash tok.sh)`"
      end
    end

    test "lets a Stride API curl through when the command assigns its URL variable", ctx do
      for command <- @assigned_urls do
        assert run(ctx, "pre-bash", "Bash", %{"command" => command}) == nil,
               "expected no refusal for: #{command}"
      end
    end
  end

  describe "post-edit and session-start" do
    test "post-edit asks for a reload after a skill edit, and says nothing otherwise", ctx do
      input = fn path -> %{"file_path" => Path.join(ctx.root, path)} end

      out =
        run(
          ctx,
          "post-edit",
          "Edit",
          input.(".claude/skills/stride-ios-data/references/cache.md")
        )

      assert out["hookSpecificOutput"]["hookEventName"] == "PostToolUse"

      assert out["hookSpecificOutput"]["additionalContext"] =~
               ~s(Skill with skill: "stride-ios-data")

      assert run(ctx, "post-edit", "Edit", input.("lib/kanban/tasks.ex")) == nil
    end

    test "session-start names the branch's skills and the compaction rule", ctx do
      init_repo(ctx.root)
      assert run(ctx, "session-start", nil, nil, %{"source" => "startup"}) == nil

      ctx.root |> Path.join("lib/kanban") |> File.mkdir_p!()
      ctx.root |> Path.join("lib/kanban/tasks.ex") |> File.write!("")
      out = run(ctx, "session-start", nil, nil, %{"source" => "compact"})
      text = out["hookSpecificOutput"]["additionalContext"]

      assert out["hookSpecificOutput"]["hookEventName"] == "SessionStart"
      assert text =~ "stride-development-guidelines, elixir-phoenix-guide:elixir-essentials"
      assert text =~ "Skill loads from before this compaction no longer count"
    end
  end

  describe "failing open" do
    test "allows the call with a note when the input cannot be read", ctx do
      input = Path.join(ctx.tmp_dir, "bad.json")
      File.write!(input, "not json")
      {out, 0} = gate(ctx, "pre-write", input)

      assert Jason.decode!(out)["hookSpecificOutput"]["additionalContext"] =~
               "could not check this call (JSONDecodeError)"
    end

    test "prints nothing for an unknown event", ctx do
      input = Path.join(ctx.tmp_dir, "in.json")
      File.write!(input, "{}")
      assert {"", 0} = gate(ctx, "nonsense", input)
    end

    test "reads a 50 MB transcript within the hook's timeout", ctx do
      filler = %{
        "type" => "assistant",
        "timestamp" => iso(ctx, 0),
        "message" => %{"content" => String.duplicate("x", 1000)}
      }

      line = Jason.encode!(filler) <> "\n"
      head = encode(loads(ctx, @review_skills, -10))
      File.write!(ctx.transcript, [head, :binary.copy(line, div(50_000_000, byte_size(line)))])

      {micros, out} = :timer.tc(fn -> write(ctx, @review_view) end)
      assert out == nil
      # The task asks for under half a second; it takes about 130 ms. The rest
      # of the second absorbs a test machine running every partition at once.
      assert micros < 1_000_000, "took #{div(micros, 1000)} ms"
    end
  end

  describe "skill-gate.sh and its registration" do
    @wrapper Path.expand("../../.claude/hooks/skill-gate.sh", __DIR__)
    @settings Path.expand("../../.claude/settings.json", __DIR__)

    test "STRIDE_SKILL_GATE=off lets every call through without a word", ctx do
      write_transcript(ctx, [])
      input = input_file(ctx, %{"file_path" => Path.join(ctx.root, @review_view)})

      assert {"", 0} = wrapper(ctx, input, [{"STRIDE_SKILL_GATE", "off"}])
      assert {out, 0} = wrapper(ctx, input, [])
      assert out |> Jason.decode!() |> warned!() =~ "stride-ios (not loaded)"
    end

    test "without python3 it allows the call with a note", ctx do
      input = input_file(ctx, %{"file_path" => Path.join(ctx.root, @review_view)})
      {out, 0} = wrapper(ctx, input, [{"PATH", Path.join(ctx.tmp_dir, "no-bin")}])
      hook = Jason.decode!(out)["hookSpecificOutput"]

      assert hook["hookEventName"] == "PreToolUse"
      assert hook["additionalContext"] =~ "python3 is not installed"
      refute hook["permissionDecision"]
    end

    test "without skill_gate.py next to it, it allows the call with a note", ctx do
      lone = Path.join(ctx.tmp_dir, "lone/skill-gate.sh")
      lone |> Path.dirname() |> File.mkdir_p!()
      File.cp!(@wrapper, lone)
      input = input_file(ctx, %{"file_path" => Path.join(ctx.root, @review_view)})

      {out, 0} =
        System.cmd("/bin/bash", ["-c", ~S(exec /bin/bash "$0" pre-write < "$1"), lone, input],
          env: [{"HOME", ctx.home}, {"STRIDE_SKILL_GATE", nil}],
          stderr_to_stdout: true
        )

      hook = Jason.decode!(out)["hookSpecificOutput"]
      assert hook["additionalContext"] =~ "skill_gate.py was not found"
      refute hook["permissionDecision"]
    end

    test ".claude/settings.json runs the gate on every event it handles" do
      hooks = @settings |> File.read!() |> Jason.decode!() |> Map.fetch!("hooks")

      registered =
        for {event, groups} <- hooks,
            group <- groups,
            hook <- group["hooks"],
            String.contains?(hook["command"], ".claude/hooks/skill-gate.sh"),
            do: {event, group["matcher"], hook["command"] |> String.split() |> List.last()}

      assert Enum.sort(registered) ==
               Enum.sort([
                 {"PreToolUse", "Write|Edit|MultiEdit|NotebookEdit", "pre-write"},
                 {"PreToolUse", "Bash", "pre-bash"},
                 {"PreToolUse", "Agent|Task", "pre-agent"},
                 {"PostToolUse", "Write|Edit|MultiEdit", "post-edit"},
                 {"SessionStart", nil, "session-start"}
               ])

      assert %File.Stat{mode: mode} = File.stat!(@wrapper)
      assert Bitwise.band(mode, 0o111) != 0, "skill-gate.sh must be executable"
    end
  end

  # Each platform's core skill lists its own rows and the shared ones, never the other platform's.
  for {skill, own, other} <- [
        {"stride-ios", "mobile/ios/", "mobile/android/"},
        {"stride-android", "mobile/android/", "mobile/ios/"}
      ] do
    describe "the #{skill} Skill map section" do
      test "matches .claude/skill-map.json" do
        map = @map |> File.read!() |> Jason.decode!()
        code = fn items -> Enum.map_join(items, ", ", &"`#{&1}`") end
        other_platform? = &String.starts_with?(&1, unquote(other))

        rows =
          map["rules"]
          |> Enum.reject(fn rule -> Enum.all?(rule["paths"], other_platform?) end)
          |> Enum.map(fn rule ->
            paths = code.(rule["paths"])

            paths =
              if rule["when_text"],
                do:
                  paths <>
                    " when the text matches `#{String.replace(rule["when_text"], "|", "\\|")}`",
                else: paths

            "| #{paths} | #{code.(rule["skills"])} |"
          end)

        assert Enum.any?(rows, &String.starts_with?(&1, "| `" <> unquote(own)))

        [_, after_heading] =
          unquote(skill)
          |> skill_file()
          |> File.read!()
          |> String.split("\n## Skill map\n", parts: 2)

        [section | _] = String.split(after_heading, "\n## ", parts: 2)

        table =
          section
          |> String.split("\n")
          |> Enum.filter(&String.starts_with?(&1, "|"))
          |> Enum.drop(2)

        assert table == rows,
               "regenerate the Skill map table in .claude/skills/#{unquote(skill)}/SKILL.md from the map"

        exempt = Enum.reject(map["exempt"], other_platform?)
        assert section =~ "Exempt: #{code.(exempt)}."
      end
    end
  end

  defp skill_file(name), do: Path.expand("../../.claude/skills/#{name}/SKILL.md", __DIR__)

  # ------------------------------------------------------------ running the gate

  defp write(ctx, path, content \\ "") do
    full = if Path.type(path) == :absolute, do: path, else: Path.join(ctx.root, path)
    run(ctx, "pre-write", "Write", %{"file_path" => full, "content" => content})
  end

  # Stands in for `mix format` and `mix credo`: the test repositories have no mix project. It
  # logs its arguments, prints twelve lines and exits with `status`.
  defp fake_elixir_check(ctx, status) do
    script = Path.join(ctx.tmp_dir, "fake-check.sh")
    log = Path.join(ctx.tmp_dir, "fake-check.log")

    File.write!(script, """
    #!/bin/bash
    echo "$@" >> "#{log}"
    for n in 1 2 3 4 5 6 7 8 9 10 11 12; do echo "fake check output $n"; done
    exit #{status}
    """)

    File.chmod!(script, 0o755)

    ctx
    |> Map.put(:gate_env, [{"SKILL_GATE_ELIXIR_CHECK", script}])
    |> Map.put(:check_log, log)
  end

  defp claim_call(ctx),
    do:
      run(ctx, "pre-bash", "Bash", %{
        "command" => ~S(U=https://stride.test; curl -s -X POST "$U/api/tasks/claim")
      })

  defp review(ctx), do: android_review(ctx, "review W1: board project/AndroidReview.dc.html")

  # tmp_dir is inside this repository: without a ceiling, git in a test root that is
  # not a repository finds the real one, and its last task decides the claim gate (W2827).
  defp git_ceiling(ctx), do: [{"GIT_CEILING_DIRECTORIES", ctx.tmp_dir}]

  defp android_review(ctx, prompt \\ "review, round 1 of 6: board project/AndroidReview.dc.html"),
    do:
      run(ctx, "pre-agent", "Agent", %{
        "subagent_type" => "stride:task-reviewer",
        "prompt" => prompt
      })

  defp run(ctx, event, tool, tool_input, extra \\ %{}) do
    data =
      Map.merge(
        %{
          "session_id" => "s1",
          "transcript_path" => ctx.transcript,
          "cwd" => ctx.root,
          "hook_event_name" => "PreToolUse",
          "tool_name" => tool,
          "tool_input" => tool_input
        },
        extra
      )

    input = Path.join(ctx.tmp_dir, "input-#{System.unique_integer([:positive])}.json")
    File.write!(input, Jason.encode!(data))
    {out, 0} = gate(ctx, event, input)
    if out == "", do: nil, else: Jason.decode!(out)
  end

  # System.cmd has no stdin, so bash redirects the input file, as Claude Code pipes it.
  defp gate(ctx, event, input) do
    System.cmd("bash", ["-c", ~S(exec python3 -I "$0" "$1" < "$2"), @script, event, input],
      env:
        [{"HOME", ctx.home}, {"CLAUDE_PROJECT_DIR", ctx.root} | git_ceiling(ctx)] ++
          Map.get(ctx, :gate_env, []),
      stderr_to_stdout: true
    )
  end

  defp input_file(ctx, tool_input) do
    data = %{
      "session_id" => "s1",
      "transcript_path" => ctx.transcript,
      "cwd" => ctx.root,
      "hook_event_name" => "PreToolUse",
      "tool_name" => "Write",
      "tool_input" => tool_input
    }

    path = Path.join(ctx.tmp_dir, "input-#{System.unique_integer([:positive])}.json")
    File.write!(path, Jason.encode!(data))
    path
  end

  # Runs skill-gate.sh itself, as .claude/settings.json does, with extra env.
  defp wrapper(ctx, input, env) do
    base = [
      {"HOME", ctx.home},
      {"CLAUDE_PROJECT_DIR", ctx.root},
      {"STRIDE_SKILL_GATE", nil} | git_ceiling(ctx)
    ]

    System.cmd("/bin/bash", ["-c", ~S(exec /bin/bash "$0" pre-write < "$1"), @wrapper, input],
      env: base ++ env,
      stderr_to_stdout: true
    )
  end

  defp warned!(out) do
    assert %{"hookSpecificOutput" => %{"additionalContext" => text} = hook} = out
    refute hook["permissionDecision"]
    assert text =~ "This is a warning only: the edit went through."
    text
  end

  defp denied?(out), do: match?(%{"hookSpecificOutput" => %{"permissionDecision" => "deny"}}, out)

  defp denied!(out) do
    assert %{
             "hookSpecificOutput" => %{
               "permissionDecision" => "deny",
               "permissionDecisionReason" => reason
             }
           } = out

    reason
  end

  # ------------------------------------------------------------ transcripts

  defp write_transcript(ctx, entries), do: File.write!(ctx.transcript, encode(entries))

  defp subagent_transcript(ctx, agent) do
    dir = Path.join([Path.dirname(ctx.transcript), "s1", "subagents"])
    File.mkdir_p!(dir)
    Path.join(dir, "agent-#{agent}.jsonl")
  end

  # A gate that opens it fails, and a failing gate lets the call through. The time goes
  # last: File.chmod!/2 sets it to now.
  defp unreadable_transcript(ctx, agent, at) do
    path = subagent_transcript(ctx, agent)
    File.write!(path, "{}\n")
    File.chmod!(path, 0o000)
    File.touch!(path, unix(ctx, at))
  end

  defp two_reviews(ctx, task) do
    claimed(ctx, task, 0) ++
      returned_dispatch(ctx, "stride:task-reviewer", 10, "review #{task}") ++
      returned_dispatch(ctx, "stride:task-reviewer", 20, "review #{task}, round 2")
  end

  defp encode(entries), do: Enum.map_join(entries, &(Jason.encode!(&1) <> "\n"))

  defp loads(ctx, names, at),
    do: Enum.with_index(names, fn name, i -> load(ctx, name, at + i) end)

  # The shapes Claude Code writes: a Skill tool result, a typed slash command,
  # a compaction boundary, a Bash tool call and an Agent tool call.
  defp load(ctx, name, at) do
    %{
      "type" => "user",
      "timestamp" => iso(ctx, at),
      "message" => %{
        "role" => "user",
        "content" => [%{"type" => "tool_result", "content" => "Launching skill: #{name}"}]
      },
      "toolUseResult" => %{"success" => true, "commandName" => name}
    }
  end

  defp failed_load(ctx, name, at) do
    %{
      "type" => "user",
      "timestamp" => iso(ctx, at),
      "message" => %{
        "role" => "user",
        "content" => [
          %{"type" => "tool_result", "is_error" => true, "content" => "Unknown skill: #{name}"}
        ]
      },
      "toolUseResult" => %{"success" => false, "commandName" => name}
    }
  end

  # A Skill tool call and, unless :none, its result: :unknown_shape has no
  # toolUseResult the gate knows, :error is a failed load.
  defp skill_call(ctx, name, at, result) do
    id = "toolu_#{System.unique_integer([:positive])}"
    call = tool_call(ctx, at, "Skill", %{"skill" => name}, id)

    item = %{
      "type" => "tool_result",
      "tool_use_id" => id,
      "content" => "Launching skill: #{name}"
    }

    case result do
      :none -> [call]
      :unknown_shape -> [call, tool_result(ctx, at, item, %{"status" => "loaded"})]
      :error -> [call, tool_result(ctx, at, Map.put(item, "is_error", true), %{})]
    end
  end

  defp tool_result(ctx, at, item, use_result) do
    %{
      "type" => "user",
      "timestamp" => iso(ctx, at),
      "message" => %{"role" => "user", "content" => [item]},
      "toolUseResult" => use_result
    }
  end

  defp typed(ctx, name, at) do
    content = "<command-name>/#{name}</command-name>\n<command-message>#{name}</command-message>"

    %{
      "type" => "user",
      "timestamp" => iso(ctx, at),
      "message" => %{"role" => "user", "content" => content}
    }
  end

  defp compaction(ctx, at) do
    %{
      "type" => "system",
      "subtype" => "compact_boundary",
      "content" => "Conversation compacted",
      "timestamp" => iso(ctx, at)
    }
  end

  # A claim call and its result, which names the claimed task.
  defp claimed(ctx, identifier, at) do
    id = "toolu_#{System.unique_integer([:positive])}"

    call =
      tool_call(ctx, at, "Bash", %{"command" => ~S(curl -s -X POST "$URL/api/tasks/claim")}, id)

    content = Jason.encode!(%{"data" => %{"identifier" => identifier}})
    item = %{"type" => "tool_result", "tool_use_id" => id, "content" => content}
    [call, tool_result(ctx, at, item, %{})]
  end

  defp claim(ctx, at), do: bash_call(ctx, ~S(curl -s -X POST "$URL/api/tasks/claim"), at)

  defp bash_call(ctx, command, at), do: tool_call(ctx, at, "Bash", %{"command" => command})

  defp board_read(ctx, at, input),
    do:
      tool_call(
        ctx,
        at,
        "mcp__claude-artifacts__read_file",
        Map.put(input, "slug", "092b31aa-ce81-4c06-b13b-50b421ad1bbf")
      )

  defp dispatch(ctx, type, at),
    do: tool_call(ctx, at, "Agent", %{"subagent_type" => type, "prompt" => "review"})

  # An agent dispatch and its result: a run that has returned.
  defp returned_dispatch(ctx, type, at, prompt) do
    id = "toolu_#{System.unique_integer([:positive])}"
    call = tool_call(ctx, at, "Agent", %{"subagent_type" => type, "prompt" => prompt}, id)
    item = %{"type" => "tool_result", "tool_use_id" => id, "content" => "findings: none"}
    [call, tool_result(ctx, at, item, %{})]
  end

  defp tool_call(ctx, at, name, input, id \\ nil) do
    item = %{"type" => "tool_use", "name" => name, "input" => input}

    %{
      "type" => "assistant",
      "timestamp" => iso(ctx, at),
      "message" => %{
        "role" => "assistant",
        "content" => [if(id, do: Map.put(item, "id", id), else: item)]
      }
    }
  end

  defp iso(ctx, at), do: ctx.base |> DateTime.add(at, :second) |> DateTime.to_iso8601()

  defp unix(ctx, at), do: ctx.base |> DateTime.add(at, :second) |> DateTime.to_unix()

  # ------------------------------------------------------------ files

  # Writes a test file dated before the reviewer's run, so only the break-its are missing.
  # The screen exists on main and the branch changes it and adds its test: a small fix.
  defp small_fix_branch(ctx) do
    git!(ctx.root, ["checkout", "--quiet", "main"])
    commit!(ctx.root, %{@review_screen => "class ReviewScreen\n"}, "screen")
    git!(ctx.root, ["checkout", "--quiet", "-B", "W1"])
    add_test_file(ctx, @review_screen, "class ReviewScreen {\n    val tone = 1\n}\n")
    add_test_file(ctx, @review_test, @kotlin_test)
  end

  defp add_test_file(ctx, path, content) do
    full = Path.join(ctx.root, path)
    full |> Path.dirname() |> File.mkdir_p!()
    File.write!(full, content)
    File.touch!(full, unix(ctx, -100))
  end

  # The task review checks the branch's skills: core:network's file needs the data ones.
  defp load_data_skills(ctx) do
    skills = ~w(stride-android-data android-skills:android-data-layer)
    ctx |> subagent_transcript("data") |> File.write!(encode(loads(ctx, skills, -150)))
  end

  defp size_note(ctx, task, text \\ "grew to 3 modules\n") do
    dir = Path.join(ctx.root, ".stride")
    File.mkdir_p!(dir)
    dir |> Path.join(".size-#{task}.md") |> File.write!(text)
  end

  # A size record with the user's go-on, last written at that time.
  defp approved_size_note(ctx, task, at) do
    size_note(ctx, task, "about 20 files, tests and docs included\ngo on (user, 2026-12-31)\n")
    ctx.root |> Path.join(".stride/.size-#{task}.md") |> File.touch!(unix(ctx, at))
  end

  # A branch of 3 files where the task estimated 1, with its size note written.
  defp grown_branch(ctx, go_on \\ "") do
    task_file(ctx, "W1", %{
      "estimated_files" => "1",
      "key_files" => [%{"file_path" => @review_screen}]
    })

    add_review_kotlin(ctx, ~w(ReviewRow ReviewViewModel))

    ctx.root
    |> Path.join(".stride/.size-W1.md")
    |> File.write!("feature/review, 3 files, now medium; handed back\n" <> go_on)
  end

  # The Android board, the board it imports and the stylesheet, each read with its text.
  defp design_reads(ctx, at \\ -120) do
    board_read_text(ctx, at, "project/AndroidReview.dc.html", @android_board) ++
      board_read_text(ctx, at, "project/Review.dc.html", @imported_board) ++
      board_read_text(ctx, at, "project/stride-mobile.css", @stylesheet)
  end

  defp board_read_text(ctx, at, path, text) do
    id = "toolu_#{System.unique_integer([:positive])}"

    call =
      tool_call(
        ctx,
        at,
        "mcp__claude-artifacts__read_file",
        %{"slug" => "092b31aa-ce81-4c06-b13b-50b421ad1bbf", "path" => path},
        id
      )

    item = %{
      "type" => "tool_result",
      "tool_use_id" => id,
      "content" => [
        %{"type" => "text", "text" => "<untrusted-document-1>#{text}</untrusted-document-1>"}
      ]
    }

    [call, tool_result(ctx, at, item, %{})]
  end

  defp design_table(ctx, task, text) do
    dir = Path.join(ctx.root, ".stride")
    File.mkdir_p!(dir)
    dir |> Path.join(".design-#{task}.md") |> File.write!(text)
  end

  # The W2844 key_files: the real ReviewScreen beside three in a package that does not exist.
  defp w2844_key_files do
    [
      "#{@stale_dir}/LargeChangeBanner.kt",
      "#{@review_dir}/ReviewScreen.kt",
      "#{@stale_test_dir}/LargeChangeTest.kt",
      "#{@stale_dir}/ReviewModels.kt",
      "lib/kanban/mobile/strings/msgids.ex"
    ]
    |> Enum.map(&%{"file_path" => &1})
  end

  defp saved_response(ctx, key_files, identifier \\ "W2844") do
    ctx.root
    |> Path.join(".stride/.last-api-response.json")
    |> write_json(%{"data" => %{"identifier" => identifier, "key_files" => key_files}})
  end

  defp body_claim(ctx) do
    command =
      ~S[U=https://stride.test; curl -sS -X POST "$U/api/tasks/claim" -d @.stride/claim.json | tee .stride/.last-api-response.json]

    run(ctx, "pre-bash", "Bash", %{"command" => command})
  end

  defp write_json(path, data) do
    path |> Path.dirname() |> File.mkdir_p!()
    File.write!(path, Jason.encode!(data))
  end

  defp task_file(ctx, task, fields) do
    dir = Path.join(ctx.root, ".stride")
    File.mkdir_p!(dir)
    dir |> Path.join(".task-#{task}.json") |> File.write!(Jason.encode!(fields))
  end

  # Kotlin files beside the review screen, dated before the reviewer's run.
  defp data_file(ctx, path, content) do
    full = Path.join(ctx.root, path)
    full |> Path.dirname() |> File.mkdir_p!()
    File.write!(full, content)
  end

  defp add_review_kotlin(ctx, names) do
    dir = Path.dirname(@review_screen)
    for name <- names, do: add_test_file(ctx, Path.join(dir, "#{name}.kt"), "class #{name}\n")
  end

  defp break_it_record(ctx, task, entries) do
    dir = Path.join(ctx.root, ".stride")
    File.mkdir_p!(dir)
    dir |> Path.join(".break-it-#{task}.json") |> File.write!(Jason.encode!(entries))
  end

  # The gate's digest of a test's lines, from first to last (from 1), with no indentation.
  defp digest(lines, first, last) do
    body = lines |> Enum.slice((first - 1)..(last - 1)//1) |> Enum.map_join("\n", &String.trim/1)
    :sha256 |> :crypto.hash(body) |> Base.encode16(case: :lower) |> binary_part(0, 16)
  end

  defp proven(test) do
    %{
      "test" => test,
      "break" => "returned early at ReviewScreen.kt:3",
      "command" => "./gradlew :feature:review:testDebugUnitTest",
      "failing_line" => "expected true",
      "failed_when_broken" => true,
      "passes_when_restored" => true
    }
  end

  # The review test and its break-it record, for a task that lists two edge cases.
  defp edge_case_branch(ctx) do
    add_test_file(ctx, @review_test, @kotlin_test)
    break_it_record(ctx, "W1", [proven("#{@review_test}:5"), proven("#{@review_test}:10")])
    task_file(ctx, "W1", %{"testing_strategy" => %{"edge_cases" => @edge_cases}})
  end

  # W5's completion commit: `count` Kotlin files in feature/review.
  defp complete_w5(ctx, count) do
    files =
      for n <- 1..count, into: %{}, do: {"#{@review_dir_files}/File#{n}.kt", "class File#{n}\n"}

    commit!(ctx.root, files, "Completed task W5: Build")
  end

  defp complete(ctx), do: run(ctx, "pre-bash", "Bash", %{"command" => @complete})

  # The report of an exploratory session of the task.
  defp session_report(ctx, task, round, report) do
    dir = Path.join(ctx.root, ".stride")
    File.mkdir_p!(dir)
    dir |> Path.join(".exploratory-#{task}-r#{round}.json") |> File.write!(Jason.encode!(report))
  end

  # Changes one file, named <repo>/<path>, in a plugin repository nested in the project, on the
  # task's branch there; returns the repository.
  defp plugin_change(ctx, path) do
    repo = Path.join(ctx.root, path |> Path.split() |> hd())
    file = Path.join(ctx.root, path)
    file |> Path.dirname() |> File.mkdir_p!()
    init_repo(repo)
    File.write!(file, "changed\n")
    repo
  end

  defp defects_record(ctx, text),
    do: ctx.root |> Path.join(".stride/.defects-W1.md") |> File.write!(text)

  defp edge_cases_record(ctx, task, text) do
    dir = Path.join(ctx.root, ".stride")
    File.mkdir_p!(dir)
    dir |> Path.join(".edge-cases-#{task}.md") |> File.write!(text)
  end

  # A size record written at `at` seconds from the transcript's start, where a claim at 0 is the start.
  defp dated_size_note(ctx, task, text, at) do
    size_note(ctx, task, text)
    ctx.root |> Path.join(".stride/.size-#{task}.md") |> File.touch!(unix(ctx, at))
  end

  defp write_old(path) do
    path |> Path.dirname() |> File.mkdir_p!()
    File.write!(path, "---\nname: fake\n---\n")
    File.touch!(path, ~U[2026-01-01 00:00:00Z] |> DateTime.to_unix())
  end

  # Writes the files and commits them, forcing past the test repo's ignored .claude/.
  defp commit!(root, files, message) do
    for {path, content} <- files do
      full = Path.join(root, path)
      full |> Path.dirname() |> File.mkdir_p!()
      File.write!(full, content)
      git!(root, ["add", "-f", path])
    end

    git!(root, ["commit", "--quiet", "-m", message])
  end

  defp init_repo(root) do
    git!(root, ["init", "--quiet", "--initial-branch", "main"])
    git!(root, ["config", "user.name", "t"])
    git!(root, ["config", "user.email", "t@t"])
    root |> Path.join(".gitignore") |> File.write!(".claude/\n")
    git!(root, ["add", "-A"])
    git!(root, ["commit", "--quiet", "-m", "init"])
    git!(root, ["checkout", "--quiet", "-b", "W1"])
  end
end
