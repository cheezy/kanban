defmodule Kanban.AndroidBreakItTest do
  @moduledoc """
  Runs .claude/skills/stride-android-testing/scripts/break_it.py on a fixture
  repository whose `check.sh` prints ExUnit output and whose `mobile/android/gradlew`
  writes JUnit XML, so each verdict the script can reach is checked without Gradle.
  """
  use ExUnit.Case, async: true

  @script Path.expand(".claude/skills/stride-android-testing/scripts/break_it.py")

  @exunit_test """
  defmodule ThingTest do
    use ExUnit.Case

    test "keeps the good value" do
      assert Thing.value() == "good"
    end

    test "has a helper" do
      check_helper()
    end
  end
  """

  @check_sh ~S"""
  #!/bin/bash
  v=$(cat lib/thing.txt)
  case "$v" in
    *good*|*silent*) printf 'Finished in 0.1 seconds\n2 tests, 0 failures\n'; exit 0;;
    *helper*) printf '  1) test has a helper (ThingTest)\n     test/thing_test.exs:8\n     ** (RuntimeError) boom\n     stacktrace:\n       test/thing_test.exs:20: ThingTest.check_helper/0\n       test/thing_test.exs:9: (test)\n\nFinished in 0.1 seconds\n'; exit 2;;
    *setup*) printf '  1) test has a helper (ThingTest)\n     test/thing_test.exs:8\n     Assertion with == failed\n     stacktrace:\n       test/thing_test.exs:2: ThingTest.__ex_unit_setup_0/1\n\nFinished in 0.1 seconds\n'; exit 2;;
    *) printf '  1) test keeps the good value (ThingTest)\n     test/thing_test.exs:4\n     Assertion with == failed\n     code:  assert Thing.value() == "good"\n     stacktrace:\n       test/thing_test.exs:5: (test)\n\nFinished in 0.1 seconds\n'; exit 2;;
  esac
  """

  @kotlin_test """
  package com.x

  class FooTest {
      @Test
      fun showsTheColour() {
          assertEquals("red", colour())
      }
  }
  """

  @gradlew ~S"""
  #!/bin/bash
  echo "$@" > args.txt
  out=app/build/test-results/testDebugUnitTest
  mkdir -p "$out"
  if grep -q '"red"' app/src/main/kotlin/com/x/Foo.kt; then
    case='<testcase name="showsTheColour" classname="com.x.FooTest"/>'
  else
    case='<testcase name="showsTheColour" classname="com.x.FooTest"><failure message="expected red" type="java.lang.AssertionError">java.lang.AssertionError: expected red
  	at com.x.FooTest.showsTheColour(FooTest.kt:6)</failure></testcase>'
  fi
  printf '<testsuite name="com.x.FooTest">%s</testsuite>\n' "$case" > "$out/TEST-com.x.FooTest.xml"
  """

  @kotlin_key "mobile/android/app/src/test/kotlin/com/x/FooTest.kt:5"

  setup %{tmp_dir: tmp_dir} do
    repo = Path.join(tmp_dir, "repo")

    files = %{
      "lib/thing.txt" => "value: good\n",
      "test/thing_test.exs" => @exunit_test,
      "check.sh" => @check_sh,
      "mobile/android/app/src/test/kotlin/com/x/FooTest.kt" => @kotlin_test,
      "mobile/android/app/src/main/kotlin/com/x/Foo.kt" => "fun colour() = \"red\"\n",
      "mobile/android/gradlew" => @gradlew
    }

    Enum.each(files, fn {rel, text} -> put(repo, rel, text) end)
    repo |> Path.join("mobile/android/gradlew") |> File.chmod!(0o755)
    # Committed on main, so the branch adds no test until one writes a test file.
    git!(repo, ~w(init -q --initial-branch main))
    git!(repo, ~w(add -A))
    git!(repo, ~w(-c user.name=t -c user.email=t@t commit -q -m fixture))
    %{repo: repo, copy: Path.join(tmp_dir, "copy")}
  end

  defp git!(repo, args) do
    {out, 0} = System.cmd("git", args, cd: repo, stderr_to_stdout: true)
    out
  end

  defp run_breaks(ctx, spec, extra \\ []) do
    breaks = Path.join(ctx.tmp_dir, "breaks.json")
    File.write!(breaks, Jason.encode!(Map.put_new(spec, :task, "W1")))

    System.cmd(
      "python3",
      ["-I", @script, breaks, "--root", ctx.repo, "--copy", ctx.copy] ++ extra,
      stderr_to_stdout: true
    )
  end

  defp exunit_break(new, test),
    do: %{
      id: new,
      file: "lib/thing.txt",
      old: "good",
      new: new,
      command: "bash check.sh",
      tests: [test]
    }

  defp put(dir, rel, text) do
    path = Path.join(dir, rel)
    path |> Path.dirname() |> File.mkdir_p!()
    File.write!(path, text)
  end

  defp read(dir, rel), do: dir |> Path.join(rel) |> File.read!()

  defp record(ctx),
    do: ctx.repo |> Path.join(".stride/.break-it-W1.json") |> File.read!() |> Jason.decode!()

  @tag :tmp_dir
  test "proves an ExUnit test, restores the copy and writes the record", ctx do
    {out, status} = run_breaks(ctx, %{breaks: [exunit_break("bad", "test/thing_test.exs:4")]})

    assert status == 0, out
    assert [entry] = record(ctx)
    assert entry["test"] == "test/thing_test.exs:4"
    assert entry["failed_when_broken"] and entry["passes_when_restored"]

    assert entry["failing_line"] ==
             ~s(test keeps the good value at line 5: AssertionError: Assertion with == failed | code:  assert Thing.value\(\) == "good")

    assert entry["break"] == "lib/thing.txt: good -> bad (occurs once)"
    assert entry["name"] == ~s("keeps the good value")
    assert entry["digest"] =~ ~r/\A[0-9a-f]{16}\z/
    assert read(ctx.copy, "lib/thing.txt") == "value: good\n"
    assert read(ctx.repo, "lib/thing.txt") == "value: good\n"
  end

  @tag :tmp_dir
  test "refuses an exception that is not an assertion", ctx do
    {out, status} = run_breaks(ctx, %{breaks: [exunit_break("helper", "test/thing_test.exs:8")]})

    assert status == 1
    assert out =~ "REFUSED: it throws RuntimeError, not an assertion"
    assert record(ctx) == []
  end

  @tag :tmp_dir
  test "takes an exception the test allows", ctx do
    test = %{test: "test/thing_test.exs:9", allow: ["RuntimeError"]}
    {out, status} = run_breaks(ctx, %{breaks: [exunit_break("helper", test)]})

    assert status == 0, out
    assert [%{"failing_line" => line}] = record(ctx)
    assert line =~ "at line 9: RuntimeError"
  end

  @tag :tmp_dir
  test "refuses a failure outside the test's own lines", ctx do
    {out, status} = run_breaks(ctx, %{breaks: [exunit_break("setup", "test/thing_test.exs:8")]})

    assert status == 1
    assert out =~ "REFUSED: it fails at line 2, outside the test's own lines 8 to 10"
  end

  @tag :tmp_dir
  test "reports a break the test survives", ctx do
    {out, status} = run_breaks(ctx, %{breaks: [exunit_break("silent", "test/thing_test.exs:4")]})

    assert status == 1
    assert out =~ "passed with the break in place"
  end

  @tag :tmp_dir
  test "does not prove a test that fails without the break", ctx do
    put(ctx.repo, "lib/thing.txt", "value: broken-already\n")
    spec = %{breaks: [%{exunit_break("bad", "test/thing_test.exs:4") | old: "broken-already"}]}

    {out, status} = run_breaks(ctx, spec)

    assert status == 1
    assert out =~ "it fails without the break too (baseline)"
  end

  @tag :tmp_dir
  test "proves a Kotlin test from the JUnit XML with KSP's incremental build off", ctx do
    brk = %{
      id: "colour",
      file: "mobile/android/app/src/main/kotlin/com/x/Foo.kt",
      old: "\"red\"",
      new: "\"blue\"",
      command: "./gradlew :app:testDebugUnitTest",
      tests: [@kotlin_key]
    }

    {out, status} = run_breaks(ctx, %{breaks: [brk]})

    assert status == 0, out
    assert [%{"failing_line" => line, "command" => command}] = record(ctx)
    assert line =~ "FooTest > showsTheColour at line 6: AssertionError: expected red"
    assert command =~ "-Pksp.incremental=false --console=plain"
    assert read(ctx.copy, "mobile/android/args.txt") =~ "-Pksp.incremental=false"
  end

  # The emulator tests' XML carries only the trace: no type or message attribute.
  @tag :tmp_dir
  test "runs one baseline for Gradle commands that differ only in their --tests filters (W2836)",
       ctx do
    logging = String.replace(@gradlew, ~s(echo "$@" > args.txt), ~s(echo "$@" >> calls.txt))
    put(ctx.repo, "mobile/android/gradlew", logging)

    colour = fn id, new, filter ->
      %{
        id: id,
        file: "mobile/android/app/src/main/kotlin/com/x/Foo.kt",
        old: "\"red\"",
        new: new,
        command: "./gradlew :app:testDebugUnitTest --tests '#{filter}'",
        tests: [@kotlin_key]
      }
    end

    breaks = [
      colour.("blue", "\"blue\"", "com.x.FooTest"),
      colour.("green", "\"green\"", "com.x.FooTest.showsTheColour")
    ]

    {out, status} = run_breaks(ctx, %{breaks: breaks})

    assert status == 0, out

    assert [baseline, _blue, _green] =
             ctx.copy |> read("mobile/android/calls.txt") |> String.split("\n", trim: true)

    assert baseline =~ "--tests com.x.FooTest --tests com.x.FooTest.showsTheColour"
    assert baseline =~ ~r{--init-script \S+/break_it_heap\.gradle}
  end

  @emulator_gradlew ~S"""
  #!/bin/bash
  out=app/build/outputs/androidTest-results/connected/debug
  mkdir -p "$out"
  if grep -q '"red"' app/src/main/kotlin/com/x/Foo.kt; then
    case='<testcase name="showsTheColour" classname="com.x.FooTest"/>'
  else
    case="<testcase name=\"showsTheColour\" classname=\"com.x.FooTest\"><failure>$THROWN: expected red
  	at com.x.FooTest.showsTheColour(FooTest.kt:6)</failure></testcase>"
  fi
  printf '<testsuite name="com.x.FooTest">%s</testsuite>\n' "$case" > "$out/TEST-Pixel.xml"
  """

  defp emulator_break(ctx, thrown, test) do
    put(ctx.repo, "mobile/android/gradlew", String.replace(@emulator_gradlew, "$THROWN", thrown))

    run_breaks(ctx, %{
      breaks: [
        %{
          id: "colour",
          file: "mobile/android/app/src/main/kotlin/com/x/Foo.kt",
          old: "\"red\"",
          new: "\"blue\"",
          command: "./gradlew :app:connectedDebugAndroidTest",
          tests: [test]
        }
      ]
    })
  end

  @tag :tmp_dir
  test "reads an emulator failure's exception from its trace when the XML gives no type", ctx do
    {out, status} = emulator_break(ctx, "java.lang.AssertionError", @kotlin_key)

    assert status == 0, out
    assert [%{"failing_line" => line}] = record(ctx)
    assert line =~ "FooTest > showsTheColour at line 6: AssertionError: expected red"
  end

  @tag :tmp_dir
  test "names an emulator failure's exception from its trace when it refuses it", ctx do
    {out, status} = emulator_break(ctx, "java.lang.IllegalStateException", @kotlin_key)

    assert status == 1
    assert out =~ "REFUSED: it throws IllegalStateException, not an assertion"
  end

  @tag :tmp_dir
  test "takes an emulator failure's exception the test allows", ctx do
    test = %{test: @kotlin_key, allow: ["IllegalStateException"]}
    {out, status} = emulator_break(ctx, "java.lang.IllegalStateException", test)

    assert status == 0, out
    assert [%{"failing_line" => line}] = record(ctx)
    assert line =~ "at line 6: IllegalStateException: expected red"
  end

  @tag :tmp_dir
  test "refuses a bad data file before running anything", ctx do
    put(ctx.repo, "lib/thing.txt", "good good\n")

    spec = %{
      breaks: [
        exunit_break("bad", "test/thing_test.exs:1"),
        %{
          exunit_break("bad", "test/thing_test.exs:4")
          | id: "in-test",
            file: "test/thing_test.exs"
        }
      ]
    }

    {out, status} = run_breaks(ctx, spec)

    assert status == 2
    assert out =~ "the old text occurs 2 times in lib/thing.txt"
    assert out =~ "test/thing_test.exs:1 is not a line of a test"
    assert out =~ "test/thing_test.exs is a test or a test helper"
    refute File.exists?(ctx.copy)
  end

  @tag :tmp_dir
  test "replaces the entries for its tests, keeps the others and adds not_broken", ctx do
    stale = %{"test" => "test/thing_test.exs:4", "break" => "old", "failed_when_broken" => false}
    other = %{"test" => "test/other_test.exs:3", "break" => "kept", "failed_when_broken" => true}
    put(ctx.repo, ".stride/.break-it-W1.json", Jason.encode!([stale, other]))

    spec = %{
      breaks: [exunit_break("bad", "test/thing_test.exs:4")],
      not_broken: [
        %{test: "test/thing_test.exs:8", reason: "calls a server outside the repository"}
      ]
    }

    {out, status} = run_breaks(ctx, spec)

    assert status == 0, out
    assert [^other, proven, not_broken] = record(ctx)
    assert proven["break"] == "lib/thing.txt: good -> bad (occurs once)"
    assert not_broken["not_broken_reason"] == "calls a server outside the repository"
    assert not_broken["digest"] =~ ~r/\A[0-9a-f]{16}\z/
    refute not_broken["digest"] == proven["digest"]
  end

  # The branch adds showsTheSize to FooTest.kt beside the committed showsTheColour.
  @two_tests """
  package com.x

  class FooTest {
      @Test
      fun showsTheColour() {
          assertEquals("red", colour())
      }

      @Test
      fun showsTheSize() {
          assertEquals(2, size())
      }
  }
  """

  @size_key "mobile/android/app/src/test/kotlin/com/x/FooTest.kt:11"

  defp colour_break,
    do: %{
      id: "colour",
      file: "mobile/android/app/src/main/kotlin/com/x/Foo.kt",
      old: "\"red\"",
      new: "\"blue\"",
      command: "./gradlew :app:testDebugUnitTest",
      tests: [@kotlin_key]
    }

  @tag :tmp_dir
  test "lists a test the branch adds that no break names, and exits 1 (W2844)", ctx do
    put(ctx.repo, "mobile/android/app/src/test/kotlin/com/x/FooTest.kt", @two_tests)

    {out, status} = run_breaks(ctx, %{breaks: [colour_break()]}, ["--dry-run"])

    assert status == 1

    assert out =~
             "NO BREAK    mobile/android/app/src/test/kotlin/com/x/FooTest.kt:9  showsTheSize"

    assert out =~ "1 test(s) the branch adds or changes have no break"
    refute out =~ "FooTest.kt:4  showsTheColour"
    refute File.exists?(ctx.copy)

    {out, status} = run_breaks(ctx, %{breaks: [colour_break()]})

    assert status == 1
    assert out =~ "PROVEN"
    assert out =~ "FooTest.kt:9  showsTheSize: neither the data file nor the record names it"
    assert [%{"test" => @kotlin_key}] = record(ctx)
  end

  @tag :tmp_dir
  test "passes when the data file or the record names every test the branch adds", ctx do
    put(ctx.repo, "mobile/android/app/src/test/kotlin/com/x/FooTest.kt", @two_tests)
    size = %{test: @size_key, reason: "size() reads the device"}
    spec = %{breaks: [colour_break()], not_broken: [size]}

    {out, status} = run_breaks(ctx, spec, ["--dry-run"])
    assert status == 0, out
    refute out =~ "NO BREAK"

    {out, status} = run_breaks(ctx, spec)
    assert status == 0, out
    assert [%{"test" => @kotlin_key}, %{"test" => @size_key}] = record(ctx)

    {out, status} = run_breaks(ctx, %{breaks: [colour_break()]}, ["--dry-run"])
    assert status == 0, out
    refute out =~ "NO BREAK"
  end

  @tag :tmp_dir
  test "refuses a copy inside the repository", ctx do
    {out, status} =
      run_breaks(%{ctx | copy: Path.join(ctx.repo, "scratch")}, %{
        breaks: [exunit_break("bad", "test/thing_test.exs:4")]
      })

    assert status == 2
    assert out =~ "is inside the repository"
  end
end
