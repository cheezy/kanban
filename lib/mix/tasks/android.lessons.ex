defmodule Mix.Tasks.Android.Lessons do
  @shortdoc "Checks the Android app's Kotlin and Gradle files against the stride-android lessons"

  @moduledoc """
  Checks the Kotlin and Gradle lines a branch adds against the lessons the
  `stride-android` skills record, and fails naming each line that breaks one,
  what to do instead and where the lesson is written. It takes seconds, and
  `test/android_checks.sh` runs it before Gradle.

  `Mix.Android.Lessons` lists the lessons. A line that must break one says why
  in a `// lesson-ok: <reason>` comment, on the line or on the line above it.

  ## Usage

      mix android.lessons
      mix android.lessons --base origin/main
      mix android.lessons --all

  ## Options

    * `--base` - the branch the added lines are found against, default `main`
    * `--all` - check every line of every Kotlin and Gradle file under
      `mobile/android`, not only the added ones
  """
  use Mix.Task

  alias Mix.Android.Lessons

  @switches [base: :string, all: :boolean]

  @impl Mix.Task
  def run(args) do
    {flags, _rest} = OptionParser.parse!(args, strict: @switches)
    Lessons.check!(flags)
  end
end
