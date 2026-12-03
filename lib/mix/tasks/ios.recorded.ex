defmodule Mix.Tasks.Ios.Recorded do
  @shortdoc "Checks that the whole iOS scheme passed on an iPhone for the code as it is now"

  @moduledoc """
  Passes only when `mobile/ios/build/ios.test.record` holds a line recording a
  passing `mix ios.test` run of the whole `Stride` scheme, with no
  `xcodebuild` arguments, on an iPhone simulator, for the commit and the
  uncommitted changes in the checkout as it is now (`Mix.Ios.Record`). The
  run may have left the audits off (the default) or run them (`--audits`),
  and a line from before the record named the audits counts too. It prints
  that line, and otherwise fails naming the commit and the changes.

  The iOS `after_doing` hook (`.ios_dev.md`) runs it in place of the whole
  suite, which takes longer than Claude Code's 900-second hook limit: a killed
  hook does not block, so a completion used to go through untested. Run the
  whole suite yourself first, in the background, and send the completion only
  after it passes; any change since that run needs a new one.

  ## Usage

      mix ios.recorded
  """
  use Mix.Task

  alias Mix.Ios.Record

  @impl Mix.Task
  def run(args), do: check(args, [])

  @doc """
  Checks the record, returning `:ok`, or raises `Mix.Error`. `opts` are the
  ones `Mix.Ios` describes.
  """
  @spec check([String.t()], keyword()) :: :ok
  def check(args, opts) do
    OptionParser.parse!(args, strict: [])

    case Record.tree(opts) do
      {"unknown", _changes} ->
        Mix.raise("git cannot name the commit, so no iOS test record can match the code")

      {commit, changes} ->
        opts
        |> Record.lines()
        |> Record.whole_scheme_on_iphone(commit, changes)
        |> report(commit, changes)
    end
  end

  defp report(nil, commit, changes) do
    Mix.raise(
      "No passing run of the whole iOS scheme on an iPhone is recorded for " <>
        "#{tree(commit, changes)}. Run `MIX_ENV=test mix ios.test --simulator <iPhone UDID>` " <>
        "on the code as it is now, in the background, and send the completion only after it " <>
        "passes. Any change since a run needs a new one."
    )
  end

  defp report(line, _commit, _changes), do: Mix.shell().info(line)

  defp tree(commit, nil), do: "commit #{commit}"
  defp tree(commit, changes), do: "commit #{commit} with uncommitted changes #{changes}"
end
