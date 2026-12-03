defmodule Mix.Tasks.Ios.Test do
  @shortdoc "Runs the iOS app's tests on a simulator and shows the results"

  @moduledoc """
  Generates the Xcode project and runs the iOS app's tests on a simulator,
  showing each test as it ends.

  It first checks the Swift the branch adds against the lessons in the
  `stride-ios` skills, as `mix ios.lessons` does, and stops before building when
  a line breaks one. Then it prints what is being built, every test's result,
  and any error or compiler warning. The complete `xcodebuild` output is in
  `mobile/ios/build/ios.test.log`. The task fails when `xcodebuild` fails, and
  also when no Swift Testing test ran, so a scheme that lost its tests does not
  pass. It needs a Mac with Xcode and XcodeGen.

  The UI tests' accessibility audits run only with `--audits`. Without it they
  skip, and the app launches with its animations off, which makes a run of the
  whole scheme much shorter; CI's nightly full suite runs every audit.

  A passing run ends with a record line, which names the commit and any
  uncommitted changes tested, the Xcode, the simulator, whether the audits ran
  and the counts, and is appended to `mobile/ios/build/ios.test.record`
  (`Mix.Ios.Record`). The full UI suite is this Mac's gate, not CI's, and that
  line is the evidence that it ran. `mix ios.recorded`, which the iOS
  `after_doing` hook runs, passes only when such a line records the whole
  scheme passing on an iPhone for the code as it is now, with the audits on or
  off.

  It refuses a run that would repeat one already made: the same code on the
  same simulator with the same tests and arguments, which passed or failed
  before (`Mix.Ios.Runs`). Change the code, or move on.

  ## Usage

      mix ios.test
      mix ios.test StrideKitTests
      mix ios.test StrideKitTests/AuthStoreTests StrideUITests
      mix ios.test --simulator "iPad (A16)"
      mix ios.test --verbose
      mix ios.test --audits StrideUITests/ReviewUITests
      mix ios.test -- -retry-tests-on-failure

  With no test names it runs the whole `Stride` scheme. A name is what
  `xcodebuild -only-testing:` takes: a test target, a suite in it, or a test in
  that. Anything after `--` is passed on to `xcodebuild`.

  ## Options

    * `--simulator` - the simulator's name or UDID, default `IOS_SIMULATOR` or
      an iPhone 17. Of several with the same name the newest iOS is used
    * `--verbose` - print every line of `xcodebuild` output
    * `--audits` - run the UI tests' accessibility audits, with the app's
      animations on. A run with them is a new run of the same code
  """
  use Mix.Task

  alias Mix.Ios
  alias Mix.Ios.Lessons
  alias Mix.Ios.Output
  alias Mix.Ios.Record
  alias Mix.Ios.Runs
  alias Mix.Ios.Simulator

  @switches [simulator: :string, verbose: :boolean, audits: :boolean]
  @log "mobile/ios/build/ios.test.log"

  # The scheme runs StrideUITests in parallel (`parallelizable` in
  # project.yml), on clones of the simulator. Two clones to start with on
  # this Mac's 16 GB; Xcode would otherwise start one per core. It is part of
  # every run, not one of the run's own arguments, so a run with it is still
  # the whole scheme for `mix ios.recorded`.
  @workers ["-parallel-testing-worker-count", "2"]

  @impl Mix.Task
  def run(args), do: test(args, [])

  @doc """
  Runs the tests, returning `:ok`, or raises `Mix.Error`. `opts` are the ones
  `Mix.Ios` describes.
  """
  @spec test([String.t()], keyword()) :: :ok
  def test(args, opts) do
    {own, extra} = Ios.split_args(args)
    {flags, only} = OptionParser.parse!(own, strict: @switches)

    Lessons.check!(opts)
    Ios.generate_project!(opts)

    simulator = Simulator.from_flags!(flags, opts)
    record = %{Record.collect(simulator, only, extra, opts) | audits: flags[:audits] || false}

    simulator
    |> run_tests(record, flags, opts)
    |> report(only)
    |> write_record(record, opts)
  end

  # Refuses the run when it would repeat one already made, and logs how it
  # ended (`Mix.Ios.Runs`).
  defp run_tests(simulator, record, flags, opts) do
    key = Runs.key(record, simulator.udid)
    Runs.start!(key, opts)

    simulator
    |> command(Enum.map(record.tests, &"-only-testing:#{&1}") ++ record.extra)
    |> Output.xcodebuild(@log, flags[:verbose] || false, Keyword.put(opts, :env, env(record)))
    |> tap(&Runs.finish!(key, result(&1, record.tests), opts))
  end

  @doc """
  The environment `xcodebuild` runs the tests in. With `--audits` it hands
  `STRIDE_AUDITS=1` to the UI test runner, through `xcodebuild`'s
  `TEST_RUNNER_` prefix, so every accessibility audit runs and the app keeps
  its animations; without it the audits skip and the app launches with its
  animations off.
  """
  @spec env(Record.t()) :: [{String.t(), String.t()}]
  def env(%Record{audits: true}), do: [{"TEST_RUNNER_STRIDE_AUDITS", "1"}]
  def env(%Record{}), do: []

  defp command(simulator, extra) do
    Mix.shell().info("Testing on #{Simulator.label(simulator)}")
    Ios.xcodebuild_args(["test"], Simulator.destination(simulator), @workers ++ extra)
  end

  defp report({output, 0}, only) do
    if ran?(output, only) do
      Mix.shell().info([
        :green,
        "iOS tests passed: #{output.swift_tests} in Swift Testing, #{output.xctests} in XCTest"
      ])

      output
    else
      Mix.raise("xcodebuild passed but ran no #{missing(only)} tests. The output is in #{@log}")
    end
  end

  defp report({output, status}, _only) do
    shell = Mix.shell()
    shell.info("\nThe output ended with:")
    output |> Output.last_lines() |> Enum.each(&shell.info/1)

    shell.info("\nFailures:")
    output |> Output.failures() |> Enum.each(&shell.info([:red, &1]))

    Mix.raise("The iOS tests failed (xcodebuild exited #{status}). All the output is in #{@log}")
  end

  defp write_record(output, record, opts) do
    record
    |> Record.line(output.swift_tests, output.xctests, DateTime.utc_now())
    |> Record.write!(opts)
  end

  @doc """
  How a run ended, for `Mix.Ios.Runs`: `:passed`, `:failed` when a test failed
  or none ran, or `:unfinished` when `xcodebuild` failed with no test failure
  to show, as after a crash or a lost simulator.
  """
  @spec result({Output.t(), non_neg_integer()}, [String.t()]) :: Runs.result()
  def result({output, 0}, only), do: if(ran?(output, only), do: :passed, else: :failed)

  def result({output, _status}, _only),
    do: if(Output.failures(output) == [], do: :unfinished, else: :failed)

  # The UI tests alone do not count as a run of the whole scheme.
  defp ran?(output, []), do: output.swift_tests > 0
  defp ran?(output, _only), do: output.swift_tests + output.xctests > 0

  defp missing([]), do: "Swift Testing"
  defp missing(only), do: Enum.join(only, " or ")
end
