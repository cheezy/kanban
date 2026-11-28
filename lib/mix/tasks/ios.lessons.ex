defmodule Mix.Tasks.Ios.Lessons do
  @shortdoc "Checks the iOS app's Swift against the lessons in the stride-ios skills"

  @moduledoc """
  Checks the Swift a branch adds against the lessons earlier tasks wrote into the
  `stride-ios` skills, and fails naming each line that breaks one, what to do
  instead and where the lesson is written. It takes seconds, and
  `mix ios.test` runs it before it builds anything.

  `Mix.Ios.Lessons` lists the lessons. A line that must break one says why in a
  `// lesson-ok: <reason>` comment, on the line or on the line above it.

  ## Usage

      mix ios.lessons
      mix ios.lessons --base origin/main
      mix ios.lessons --all

  ## Options

    * `--base` - the branch the added lines are found against, default `main`
    * `--all` - check every line of every Swift file under `mobile/ios`, not
      only the added ones
  """
  use Mix.Task

  alias Mix.Ios.Lessons

  @switches [base: :string, all: :boolean]

  @impl Mix.Task
  def run(args) do
    {flags, _rest} = OptionParser.parse!(args, strict: @switches)
    Lessons.check!(flags)
  end
end
