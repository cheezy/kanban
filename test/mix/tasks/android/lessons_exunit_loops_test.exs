defmodule Mix.Tasks.Android.LessonsExunitLoopsTest do
  use ExUnit.Case, async: true

  alias Mix.Android.Lessons

  @generator_test "test/kanban/mobile/android_strings_test.exs"
  @task_test "test/mix/tasks/mobile/strings_test.exs"
  @kotlin_test "mobile/android/app/src/test/kotlin/com/stridelikeaboss/app/SmokeTest.kt"

  describe "exunit-loop-over-cases" do
    test "catches a for with an assert inside a test, at the loop's line" do
      source =
        source([
          ~S|  test "every locale is written" do|,
          ~S|    for locale <- Strings.locales() do|,
          ~S|      path = path(locale)|,
          ~S|      assert File.exists?(path)|,
          ~S|    end|,
          ~S|  end|
        ])

      assert [finding] = Lessons.check_file(@generator_test, source, :all)
      assert %{line: 2, text: "for locale <- Strings.locales() do"} = finding
      assert finding.rule.id == "exunit-loop-over-cases"
      assert finding.rule.lesson =~ "stride-android-testing"
    end

    test "catches an Enum.each with a refute, piped or not" do
      piped =
        source([
          ~S|    rendered|,
          ~S/    |> Enum.each(fn {locale, xml} ->/,
          ~S|      refute xml =~ "msgid", locale|,
          ~S|    end)|
        ])

      called =
        source([
          ~S|    Enum.each(locales, fn locale ->|,
          ~S|      refute_receive {:written, ^locale}|,
          ~S|    end)|
        ])

      assert lines(@task_test, piped, :all) == [2]
      assert lines(@task_test, called, :all) == [1]
    end

    test "catches a for whose generators take several lines" do
      source =
        source([
          ~S|    for locale <- locales,|,
          ~S|        key <- keys do|,
          ~S|      assert translated?(locale, key)|,
          ~S|    end|
        ])

      assert lines(@generator_test, source, :all) == [1]
    end

    test "catches a one-line for with an assert" do
      assert lines(@generator_test, ~S|    for key <- keys, do: assert(key =~ "_")|, :all) == [1]
    end

    test "catches a one-line Enum.each with an assert" do
      # lesson-ok: a line the rule must catch, in the rule's own test
      captured = ~S|    Enum.each(keys, &assert(&1 =~ "_"))|
      # lesson-ok: a line the rule must catch, in the rule's own test
      inline = ~S|    Enum.each(keys, fn key -> refute key == "" end)|

      assert lines(@generator_test, captured, :all) == [1]
      assert lines(@generator_test, inline, :all) == [1]
    end

    test "keeps a module-level for around a test" do
      source =
        source([
          ~S|  for locale <- @locales do|,
          ~S|    @tag locale: locale|,
          ~S|    test "writes #{locale}" do|,
          ~S|      assert written?(unquote(locale))|,
          ~S|    end|,
          ~S|  end|
        ])

      assert lines(@generator_test, source, :all) == []
    end

    test "keeps failing cases collected into a list that is asserted empty" do
      source =
        source([
          ~S|    failing =|,
          ~S|      for locale <- locales, not written?(locale) do|,
          ~S|        locale|,
          ~S|      end|,
          ~S||,
          ~S|    assert failing == []|
        ])

      assert lines(@generator_test, source, :all) == []
    end

    test "keeps a helper's for that builds a value" do
      source =
        source([
          ~S|  defp rendered(locales) do|,
          ~S|    for locale <- locales, into: %{} do|,
          ~S|      {locale, render(locale)}|,
          ~S|    end|,
          ~S|  end|,
          ~S||,
          ~S|  test "renders" do|,
          ~S|    assert rendered(["en"]) == %{}|,
          ~S|  end|
        ])

      assert lines(@generator_test, source, :all) == []
    end

    test "a lesson-ok comment with a reason keeps the loop, on its line or above it" do
      source =
        source([
          ~S|    # lesson-ok: the cases share one fixture that a list cannot hold|,
          ~S|    for locale <- locales do|,
          ~S|      assert written?(locale)|,
          ~S|    end|,
          ~S|    for locale <- locales do # lesson-ok: the same fixture|,
          ~S|      assert written?(locale)|,
          ~S|    end|,
          ~S|    # lesson-ok:|,
          ~S|    for locale <- locales do|,
          ~S|      assert written?(locale)|,
          ~S|    end|,
          ~S|    // lesson-ok: Kotlin's comment says nothing in Elixir|,
          ~S|    for locale <- locales do|,
          ~S|      assert written?(locale)|,
          ~S|    end|,
          ~S|    for locale <- locales do # every locale|,
          ~S|      assert written?(locale)|,
          ~S|    end|
        ])

      assert lines(@generator_test, source, :all) == [9, 13, 16]
    end

    test "a commented-out loop is not checked, and a comment inside a loop is skipped" do
      source =
        source([
          ~S|    # for locale <- locales do|,
          ~S|    #   assert written?(locale)|,
          ~S|    # end|,
          ~S|    for locale <- locales do|,
          ~S|      # assert written?(locale)|,
          ~S|      write(locale)|,
          ~S|    end|,
          ~S|    for locale <- locales do|,
          ~S|      # the file is on disk by now|,
          ~S|      assert written?(locale)|,
          ~S|    end|
        ])

      # lesson-ok: a commented-out line the rule must skip, in the rule's own test
      one_line = ~S|    # Enum.each(keys, &assert(&1 =~ "_"))|

      assert lines(@generator_test, source, :all) == [8]
      assert lines(@generator_test, one_line, :all) == []
    end

    test "is checked only when a line from the loop to its first assert is added" do
      source =
        source([
          ~S|  test "every locale is written" do|,
          ~S|    for locale <- Strings.locales() do|,
          ~S|      path = path(locale)|,
          ~S|      assert File.exists?(path)|,
          ~S|      assert File.read!(path) != ""|,
          ~S|    end|,
          ~S|  end|
        ])

      assert lines(@generator_test, source, [2]) == [2]
      assert lines(@generator_test, source, [3]) == [2]
      assert lines(@generator_test, source, [4]) == [2]
      assert lines(@generator_test, source, [1, 5, 6, 7]) == []
    end

    test "leaves the same loop alone in Kotlin and outside the generators' tests" do
      source =
        source([
          ~S|    for locale <- locales do|,
          ~S|      assert written?(locale)|,
          ~S|    end|
        ])

      assert lines(@kotlin_test, source, :all) == []
      assert lines("test/kanban/tasks_test.exs", source, :all) == []
    end
  end

  defp lines(path, source, wanted),
    do: path |> Lessons.check_file(source, wanted) |> Enum.map(& &1.line)

  # A source file from its lines, so no line of a fixture reads as this file's own code.
  defp source(lines), do: Enum.join(lines, "\n") <> "\n"
end
