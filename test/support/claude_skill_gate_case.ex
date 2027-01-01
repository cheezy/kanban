defmodule Kanban.ClaudeSkillGateCase do
  @moduledoc """
  The setup, the shared values and the helpers of the modules in
  `test/kanban/claude_skill_gate_test.exs`.

  Each test gets a project root, a home with a plugin cache and a session
  transcript in its tmp dir, and runs `.claude/hooks/skill_gate.py` the way
  `skill-gate.sh` does, with the hook input on stdin.
  `Kanban.ClaudeSkillGateTranscripts` builds what the transcripts hold.
  """
  use ExUnit.CaseTemplate

  import Kanban.ClaudeSkillGateTranscripts
  import Kanban.HookRepo, only: [git!: 2]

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
  @edge_cases ["A blank note is refused", "Two taps send one request"]
  @complete ~S(curl -s -X PATCH "https://stride.test/api/tasks/41/complete" -d @.stride/done.json)
  @review_dir_files "mobile/android/feature/review/src/main/kotlin/com/stridelikeaboss/feature/review"
  @review_dir "mobile/android/feature/review/src/main/kotlin/com/stridelikeaboss/feature/review"
  @stale_dir "mobile/android/feature/review/src/main/kotlin/com/stridelikeaboss/app/feature/review"
  @stale_test_dir "mobile/android/feature/review/src/test/kotlin/com/stridelikeaboss/app/feature/review"
  @wrapper Path.expand("../../.claude/hooks/skill-gate.sh", __DIR__)

  @design_table """
  # W1 design table

  ## project/AndroidReview.dc.html

  | rule | value | Compose |
  |---|---|---|
  | .card padding | 16 px | padding(16.dp) |
  """
  @test_skills @screen_skills ++
                 ~w(android-skills:android-testing stride-development-guidelines
                    elixir-phoenix-guide:elixir-essentials elixir-phoenix-guide:testing-essentials)

  using do
    quote do
      import Kanban.ClaudeSkillGateCase
      import Kanban.ClaudeSkillGateTranscripts
      import Kanban.HookRepo, only: [git!: 2]

      @moduletag :tmp_dir
      if unquote(is_nil(@python)), do: @moduletag(skip: "python3 is not installed")

      @review_view unquote(@review_view)
      @review_skills unquote(@review_skills)
      @review_screen unquote(@review_screen)
      @screen_skills unquote(@screen_skills)
      @map unquote(@map)
      @review_test unquote(@review_test)
      @kotlin_test unquote(@kotlin_test)
      @android_board unquote(@android_board)
      @edge_cases unquote(@edge_cases)
      @complete unquote(@complete)
      @review_dir_files unquote(@review_dir_files)
      @review_dir unquote(@review_dir)
      @design_table unquote(@design_table)
      @test_skills unquote(@test_skills)
      @stale_dir unquote(@stale_dir)
      @stale_test_dir unquote(@stale_test_dir)
      @wrapper unquote(@wrapper)
    end
  end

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

  def skill_file(name), do: Path.expand("../../.claude/skills/#{name}/SKILL.md", __DIR__)

  # ------------------------------------------------------------ running the gate

  def write(ctx, path, content \\ "") do
    full = if Path.type(path) == :absolute, do: path, else: Path.join(ctx.root, path)
    run(ctx, "pre-write", "Write", %{"file_path" => full, "content" => content})
  end

  # Stands in for `mix format` and `mix credo`: the test repositories have no mix project. It
  # logs its arguments, prints twelve lines and exits with `status`.
  def fake_elixir_check(ctx, status) do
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

  def claim_call(ctx),
    do:
      run(ctx, "pre-bash", "Bash", %{
        "command" => ~S(U=https://stride.test; curl -s -X POST "$U/api/tasks/claim")
      })

  def review(ctx), do: android_review(ctx, "review W1: board project/AndroidReview.dc.html")

  # tmp_dir is inside this repository: without a ceiling, git in a test root that is
  # not a repository finds the real one, and its last task decides the claim gate (W2827).
  def git_ceiling(ctx), do: [{"GIT_CEILING_DIRECTORIES", ctx.tmp_dir}]

  def android_review(ctx, prompt \\ "review, round 1 of 6: board project/AndroidReview.dc.html"),
    do:
      run(ctx, "pre-agent", "Agent", %{
        "subagent_type" => "stride:task-reviewer",
        "prompt" => prompt
      })

  def run(ctx, event, tool, tool_input, extra \\ %{}) do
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
  def gate(ctx, event, input) do
    run = ~S(exec python3 -X pycache_prefix="$3" -I "$0" "$1" < "$2")

    System.cmd("bash", ["-c", run, @script, event, input, pycache()],
      env:
        [{"HOME", ctx.home}, {"CLAUDE_PROJECT_DIR", ctx.root} | git_ceiling(ctx)] ++
          Map.get(ctx, :gate_env, []),
      stderr_to_stdout: true
    )
  end

  # Xcode's python3 has no compiled copy of its standard library and cannot write one, so
  # each start compiled re, subprocess and the rest again, which was half of a gate call.
  defp pycache, do: Path.join(Mix.Project.build_path(), "skill_gate_pycache")

  def input_file(ctx, tool_input) do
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
  def wrapper(ctx, input, env) do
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

  def warned!(out) do
    assert %{"hookSpecificOutput" => %{"additionalContext" => text} = hook} = out
    refute hook["permissionDecision"]
    assert text =~ "This is a warning only: the edit went through."
    text
  end

  def denied?(out), do: match?(%{"hookSpecificOutput" => %{"permissionDecision" => "deny"}}, out)

  def denied!(out) do
    assert %{
             "hookSpecificOutput" => %{
               "permissionDecision" => "deny",
               "permissionDecisionReason" => reason
             }
           } = out

    reason
  end

  # ------------------------------------------------------------ files

  # Writes a test file dated before the reviewer's run, so only the break-its are missing.
  # The screen exists on main and the branch changes it and adds its test: a small fix.
  def small_fix_branch(ctx) do
    git!(ctx.root, ["checkout", "--quiet", "main"])
    commit!(ctx.root, %{@review_screen => "class ReviewScreen\n"}, "screen")
    git!(ctx.root, ["checkout", "--quiet", "-B", "W1"])
    add_test_file(ctx, @review_screen, "class ReviewScreen {\n    val tone = 1\n}\n")
    add_test_file(ctx, @review_test, @kotlin_test)
  end

  # The setup of the task review of an Android branch: the screen is changed, and the skills
  # and the board are read.
  def android_review_branch(ctx) do
    init_repo(ctx.root)
    add_test_file(ctx, @review_screen, "class ReviewScreen\n")

    write_transcript(
      ctx,
      [claim(ctx, -200) | loads(ctx, @test_skills, -150)] ++
        [board_read(ctx, -120, %{"paths" => ["project/AndroidReview.dc.html"]})]
    )

    # The skills load in a transcript of their own, so a test that writes the
    # main transcript again keeps them.
    ctx |> subagent_transcript("loads") |> File.write!(encode(loads(ctx, @test_skills, -150)))
    design_table(ctx, "W1", @design_table)
    %{kotlin: Path.join(ctx.root, @review_screen)}
  end

  def add_test_file(ctx, path, content) do
    full = Path.join(ctx.root, path)
    full |> Path.dirname() |> File.mkdir_p!()
    File.write!(full, content)
    File.touch!(full, unix(ctx, -100))
  end

  # The task review checks the branch's skills: core:network's file needs the data ones.
  def load_data_skills(ctx) do
    skills = ~w(stride-android-data android-skills:android-data-layer)
    ctx |> subagent_transcript("data") |> File.write!(encode(loads(ctx, skills, -150)))
  end

  def size_note(ctx, task, text \\ "grew to 3 modules\n") do
    dir = Path.join(ctx.root, ".stride")
    File.mkdir_p!(dir)
    dir |> Path.join(".size-#{task}.md") |> File.write!(text)
  end

  # A size record with the user's go-on, last written at that time.
  def approved_size_note(ctx, task, at) do
    size_note(ctx, task, "about 20 files, tests and docs included\ngo on (user, 2026-12-31)\n")
    ctx.root |> Path.join(".stride/.size-#{task}.md") |> File.touch!(unix(ctx, at))
  end

  # A branch of 3 files where the task estimated 1, with its size note written.
  def grown_branch(ctx, go_on \\ "") do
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
  def design_reads(ctx, at \\ -120) do
    board_read_text(ctx, at, "project/AndroidReview.dc.html", @android_board) ++
      board_read_text(ctx, at, "project/Review.dc.html", @imported_board) ++
      board_read_text(ctx, at, "project/stride-mobile.css", @stylesheet)
  end

  def design_table(ctx, task, text) do
    dir = Path.join(ctx.root, ".stride")
    File.mkdir_p!(dir)
    dir |> Path.join(".design-#{task}.md") |> File.write!(text)
  end

  # The W2844 key_files: the real ReviewScreen beside three in a package that does not exist.
  def w2844_key_files do
    [
      "#{@stale_dir}/LargeChangeBanner.kt",
      "#{@review_dir}/ReviewScreen.kt",
      "#{@stale_test_dir}/LargeChangeTest.kt",
      "#{@stale_dir}/ReviewModels.kt",
      "lib/kanban/mobile/strings/msgids.ex"
    ]
    |> Enum.map(&%{"file_path" => &1})
  end

  def saved_response(ctx, key_files, identifier \\ "W2844") do
    ctx.root
    |> Path.join(".stride/.last-api-response.json")
    |> write_json(%{"data" => %{"identifier" => identifier, "key_files" => key_files}})
  end

  def body_claim(ctx) do
    command =
      ~S[U=https://stride.test; curl -sS -X POST "$U/api/tasks/claim" -d @.stride/claim.json | tee .stride/.last-api-response.json]

    run(ctx, "pre-bash", "Bash", %{"command" => command})
  end

  def write_json(path, data) do
    path |> Path.dirname() |> File.mkdir_p!()
    File.write!(path, Jason.encode!(data))
  end

  def task_file(ctx, task, fields) do
    dir = Path.join(ctx.root, ".stride")
    File.mkdir_p!(dir)
    dir |> Path.join(".task-#{task}.json") |> File.write!(Jason.encode!(fields))
  end

  # Kotlin files beside the review screen, dated before the reviewer's run.
  def data_file(ctx, path, content) do
    full = Path.join(ctx.root, path)
    full |> Path.dirname() |> File.mkdir_p!()
    File.write!(full, content)
  end

  def add_review_kotlin(ctx, names) do
    dir = Path.dirname(@review_screen)
    for name <- names, do: add_test_file(ctx, Path.join(dir, "#{name}.kt"), "class #{name}\n")
  end

  def break_it_record(ctx, task, entries) do
    dir = Path.join(ctx.root, ".stride")
    File.mkdir_p!(dir)
    dir |> Path.join(".break-it-#{task}.json") |> File.write!(Jason.encode!(entries))
  end

  # The gate's digest of a test's lines, from first to last (from 1), with no indentation.
  def digest(lines, first, last) do
    body = lines |> Enum.slice((first - 1)..(last - 1)//1) |> Enum.map_join("\n", &String.trim/1)
    :sha256 |> :crypto.hash(body) |> Base.encode16(case: :lower) |> binary_part(0, 16)
  end

  def proven(test) do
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
  def edge_case_branch(ctx) do
    add_test_file(ctx, @review_test, @kotlin_test)
    break_it_record(ctx, "W1", [proven("#{@review_test}:5"), proven("#{@review_test}:10")])
    task_file(ctx, "W1", %{"testing_strategy" => %{"edge_cases" => @edge_cases}})
  end

  # W5's completion commit: `count` Kotlin files in feature/review.
  def complete_w5(ctx, count) do
    files =
      for n <- 1..count, into: %{}, do: {"#{@review_dir_files}/File#{n}.kt", "class File#{n}\n"}

    commit!(ctx.root, files, "Completed task W5: Build")
  end

  def complete(ctx), do: run(ctx, "pre-bash", "Bash", %{"command" => @complete})

  # The report of an exploratory session of the task.
  def session_report(ctx, task, round, report) do
    dir = Path.join(ctx.root, ".stride")
    File.mkdir_p!(dir)
    dir |> Path.join(".exploratory-#{task}-r#{round}.json") |> File.write!(Jason.encode!(report))
  end

  # Changes one file, named <repo>/<path>, in a plugin repository nested in the project, on the
  # task's branch there; returns the repository.
  def plugin_change(ctx, path) do
    repo = Path.join(ctx.root, path |> Path.split() |> hd())
    file = Path.join(ctx.root, path)
    file |> Path.dirname() |> File.mkdir_p!()
    init_repo(repo)
    File.write!(file, "changed\n")
    repo
  end

  def defects_record(ctx, text),
    do: ctx.root |> Path.join(".stride/.defects-W1.md") |> File.write!(text)

  def edge_cases_record(ctx, task, text) do
    dir = Path.join(ctx.root, ".stride")
    File.mkdir_p!(dir)
    dir |> Path.join(".edge-cases-#{task}.md") |> File.write!(text)
  end

  # A size record written at `at` seconds from the transcript's start, where a claim at 0 is the start.
  def dated_size_note(ctx, task, text, at) do
    size_note(ctx, task, text)
    ctx.root |> Path.join(".stride/.size-#{task}.md") |> File.touch!(unix(ctx, at))
  end

  def write_old(path) do
    path |> Path.dirname() |> File.mkdir_p!()
    File.write!(path, "---\nname: fake\n---\n")
    File.touch!(path, ~U[2026-01-01 00:00:00Z] |> DateTime.to_unix())
  end

  # Writes the files and commits them, forcing past the test repo's ignored .claude/.
  def commit!(root, files, message) do
    for {path, content} <- files do
      full = Path.join(root, path)
      full |> Path.dirname() |> File.mkdir_p!()
      File.write!(full, content)
      git!(root, ["add", "-f", path])
    end

    git!(root, ["commit", "--quiet", "-m", message])
  end

  def init_repo(root) do
    git!(root, ["init", "--quiet", "--initial-branch", "main"])
    git!(root, ["config", "user.name", "t"])
    git!(root, ["config", "user.email", "t@t"])
    root |> Path.join(".gitignore") |> File.write!(".claude/\n")
    git!(root, ["add", "-A"])
    git!(root, ["commit", "--quiet", "-m", "init"])
    git!(root, ["checkout", "--quiet", "-b", "W1"])
  end
end
