defmodule Mix.Ios.Runs do
  @moduledoc """
  The log of `mix ios.test` runs, `mobile/ios/build/ios.test.runs`, which
  refuses a run that would repeat one already made.

  A run is named by a key: the commit and the uncommitted changes it tests
  (`Mix.Ios.Record`), the simulator's UDID, the tests named, the arguments
  passed on to `xcodebuild` and whether the audits were asked for. Each run
  appends a `started` line before `xcodebuild` starts and a `passed`,
  `failed` or `unfinished` line when it ends; a run that is killed leaves only
  its `started` line.

  A run is refused when a run with the same key passed or failed, since the
  same code on the same simulator gives the same answer, and after two runs
  with the same key that ended without one (a crash, a hang, a kill). Changing
  the code, the simulator, the tests or the arguments makes a new key. Without
  git nothing names the code, so nothing is refused.

  Only the user clears the log; the project skill gate refuses an agent's edit
  or removal of it (docs/claude-skill-gate.md).
  """

  alias Mix.Ios
  alias Mix.Ios.Record

  @file_path "mobile/ios/build/ios.test.runs"

  @type result :: :passed | :failed | :unfinished

  @doc """
  The key of a run of `record`'s tests on the simulator `udid` with the
  `xcodebuild` arguments in `record.extra`, or `nil` when the commit is unknown.
  """
  @spec key(Record.t(), String.t()) :: String.t() | nil
  def key(%Record{commit: "unknown"}, _udid), do: nil

  def key(%Record{} = record, udid) do
    fields =
      [record.commit, record.changes || "", udid, "tests" | record.tests] ++
        ["--" | record.extra] ++ audits(record)

    :sha256
    |> :crypto.hash(Enum.intersperse(fields, 0))
    |> Base.encode16(case: :lower)
    |> binary_part(0, 16)
  end

  # A run with the audits is a new run of the same code. One without them
  # keeps the key it had before the audits could be asked for.
  defp audits(%Record{audits: true}), do: ["--audits"]
  defp audits(%Record{}), do: []

  @doc """
  Whether a run may start, given the words logged for its key so far:
  `:ok`, or `{:refused, why}` with `why` one of `:passed`, `:failed` or
  `:unfinished`.
  """
  @spec allowed([String.t()]) :: :ok | {:refused, result()}
  def allowed(words) do
    cond do
      "passed" in words -> {:refused, :passed}
      "failed" in words -> {:refused, :failed}
      Enum.count(words, &(&1 == "started")) >= 2 -> {:refused, :unfinished}
      true -> :ok
    end
  end

  @doc """
  Raises `Mix.Error` when the log refuses a run with this key, else logs that
  it started. A `nil` key is never refused or logged.
  """
  @spec start!(String.t() | nil, keyword()) :: :ok
  def start!(nil, _opts), do: :ok

  def start!(key, opts) do
    case key |> words(opts) |> allowed() do
      :ok -> append!(key, "started", opts)
      {:refused, why} -> why |> refusal() |> Mix.raise()
    end
  end

  @doc "Logs how the run with this key ended. A `nil` key is not logged."
  @spec finish!(String.t() | nil, result(), keyword()) :: :ok
  def finish!(nil, _result, _opts), do: :ok
  def finish!(key, result, opts), do: append!(key, Atom.to_string(result), opts)

  @doc "The words logged for `key`, oldest first."
  @spec words(String.t(), keyword()) :: [String.t()]
  def words(key, opts) do
    case opts |> path() |> File.read() do
      {:ok, text} ->
        for line <- String.split(text, "\n", trim: true),
            [^key, word | _] <- [String.split(line, " ")],
            do: word

      {:error, _} ->
        []
    end
  end

  @doc "What a refused run prints."
  @spec refusal(result()) :: String.t()
  def refusal(:passed) do
    "These tests already passed on this simulator, and nothing has changed since " <>
      "(#{@file_path}). Running them again tells you nothing new: change the code first, " <>
      "or move on. " <> clearing()
  end

  def refusal(:failed) do
    "These tests already failed on this simulator, and nothing has changed since " <>
      "(#{@file_path}). Fix every failure that run showed before running again: its output " <>
      "is in mobile/ios/build/ios.test.log, and after two failed runs of one test read its " <>
      "xcresult screenshots and AUDIT-ISSUE lines. " <> clearing()
  end

  def refusal(:unfinished) do
    "Two runs of these tests on this simulator ended without a result, and nothing has " <>
      "changed since (#{@file_path}). Find out why (the simulator's state, the newest " <>
      "Stride-*.ips in ~/Library/Logs/DiagnosticReports) and tell the user. " <> clearing()
  end

  defp clearing, do: "Only the user clears #{@file_path}."

  defp append!(key, word, opts) do
    path = path(opts)
    path |> Path.dirname() |> File.mkdir_p!()
    at = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()
    File.write!(path, "#{key} #{word} #{at}\n", [:append])
  end

  defp path(opts), do: opts |> Ios.root() |> Path.join(@file_path)
end
