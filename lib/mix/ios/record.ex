defmodule Mix.Ios.Record do
  @moduledoc """
  The record `mix ios.test` prints after a passing run: the commit and the
  uncommitted changes it tested, the Xcode that built them, the simulator, the
  tests asked for, whether the UI tests' accessibility audits ran
  (`audits on` with `--audits`, else `audits off`) and how many passed. It
  also appends the line to
  `mobile/ios/build/ios.test.record`.

  The full UI suite runs here, on this Mac, and not as CI's pull request gate
  (docs/ios-ci.md); its accessibility audits run here with `--audits`, and in
  CI's nightly full suite. A Stride task's `after_doing`
  result carries this line, so a reviewer can check that the local gate ran on
  the change and where.

  A change is named by a fingerprint: the first 12 hex digits of the SHA-256 of
  `git diff HEAD` and the names and contents of the untracked files. Without git
  the commit reads `unknown`.

  `mix ios.recorded` reads the file back: the iOS `after_doing` hook passes only
  when a line records a passing run of the whole scheme on an iPhone for the
  commit and changes as they are now, with the audits on or off. A line
  written before the audits field, which names neither, counts too.
  """

  alias Mix.Ios
  alias Mix.Ios.Simulator

  @file_path "mobile/ios/build/ios.test.record"

  @enforce_keys [:commit, :changes, :xcode, :device, :tests]
  defstruct @enforce_keys ++ [extra: [], audits: false]

  @type t :: %__MODULE__{
          commit: String.t(),
          changes: String.t() | nil,
          xcode: String.t(),
          device: String.t(),
          tests: [String.t()],
          extra: [String.t()],
          audits: boolean()
        }

  @doc """
  What is about to be tested, read before the run so the record names the
  tree the tests ran on. `only` is the tests named, `[]` for the whole scheme,
  and `extra` the arguments passed on to `xcodebuild`.
  """
  @spec collect(Simulator.t(), [String.t()], [String.t()], keyword()) :: t()
  def collect(simulator, only, extra, opts) do
    {commit, changes} = tree(opts)

    %__MODULE__{
      commit: commit,
      changes: changes,
      xcode: xcode(opts),
      device: Simulator.label(simulator),
      tests: only,
      extra: extra
    }
  end

  @doc "The record's line, with the counts of passed tests and the time."
  @spec line(t(), non_neg_integer(), non_neg_integer(), DateTime.t()) :: String.t()
  def line(%__MODULE__{} = record, swift_tests, xctests, at) do
    "iOS test record: commit #{record.commit}#{changes(record.changes)}, " <>
      "#{record.xcode}, #{record.device}, #{tests(record.tests, record.extra)}, " <>
      "#{audits(record.audits)}, " <>
      "passed #{swift_tests} in Swift Testing and #{xctests} in XCTest, " <>
      (at |> DateTime.truncate(:second) |> DateTime.to_iso8601())
  end

  @doc "Prints the line and appends it to `mobile/ios/build/ios.test.record`."
  @spec write!(String.t(), keyword()) :: :ok
  def write!(line, opts) do
    Mix.shell().info(line)
    path = opts |> Ios.root() |> Path.join(@file_path)
    path |> Path.dirname() |> File.mkdir_p!()
    File.write!(path, line <> "\n", [:append])
  end

  @doc """
  The Xcode version from `xcodebuild -version`'s output, as
  `Xcode 27.2 (17C52)`, or `Xcode unknown`.
  """
  @spec xcode_version(String.t()) :: String.t()
  def xcode_version(output) do
    version = Regex.run(~r/^Xcode (\S+)$/m, output, capture: :all_but_first)
    build = Regex.run(~r/^Build version (\S+)$/m, output, capture: :all_but_first)

    case {version, build} do
      {[version], [build]} -> "Xcode #{version} (#{build})"
      {[version], nil} -> "Xcode #{version}"
      _ -> "Xcode unknown"
    end
  end

  @doc """
  The fingerprint of uncommitted changes: `nil` when there are none, else the
  first 12 hex digits of the SHA-256 of the diff and the untracked names.
  """
  @spec fingerprint(String.t(), String.t()) :: String.t() | nil
  def fingerprint("", ""), do: nil

  def fingerprint(diff, untracked) do
    :sha256
    |> :crypto.hash([diff, 0, untracked])
    |> Base.encode16(case: :lower)
    |> binary_part(0, 12)
  end

  @doc """
  The commit and the fingerprint of the uncommitted changes in the checkout as
  it is now, or `{"unknown", nil}` without git.
  """
  @spec tree(keyword()) :: {String.t(), String.t() | nil}
  def tree(opts) do
    with {:ok, head} <- git(["rev-parse", "--short=12", "HEAD"], opts),
         {:ok, diff} <- git(["diff", "HEAD", "--binary", "--no-color", "--no-ext-diff"], opts),
         {:ok, untracked} <- git(["ls-files", "--others", "--exclude-standard"], opts) do
      {String.trim(head), fingerprint(diff, with_contents(untracked, opts))}
    else
      :error -> {"unknown", nil}
    end
  end

  @doc """
  The line in `lines` that records a passing run of the whole scheme, with no
  `xcodebuild` arguments, on an iPhone, for `commit` and `changes`, or `nil`.
  The audits may have run or not, and a line from before the audits field,
  which names neither, counts too.
  """
  @spec whole_scheme_on_iphone([String.t()], String.t(), String.t() | nil) :: String.t() | nil
  def whole_scheme_on_iphone(lines, commit, changes) do
    Enum.find(lines, &(whole_scheme_on_iphone?(&1) and records_tree?(&1, commit, changes)))
  end

  @doc "The lines of `mobile/ios/build/ios.test.record`, `[]` when there is none."
  @spec lines(keyword()) :: [String.t()]
  def lines(opts) do
    case opts |> Ios.root() |> Path.join(@file_path) |> File.read() do
      {:ok, text} -> String.split(text, "\n", trim: true)
      {:error, _} -> []
    end
  end

  defp whole_scheme_on_iphone?(line),
    do:
      line =~
        ~r/^iOS test record: [^,]+, [^,]+, iPhone [^,]+, the whole scheme(, audits (on|off))?, passed /

  defp records_tree?(line, commit, changes),
    do: String.starts_with?(line, "iOS test record: commit #{commit}#{changes(changes)}, ")

  # Each untracked file's name and the SHA-256 of its contents, so an edit to a
  # new file is a new change.
  defp with_contents(untracked, opts) do
    root = Ios.root(opts)

    untracked
    |> String.split("\n", trim: true)
    |> Enum.map_join("\n", &[&1, 0, contents_hash(Path.join(root, &1))])
  end

  defp contents_hash(path) do
    case File.read(path) do
      {:ok, contents} -> :sha256 |> :crypto.hash(contents) |> Base.encode16(case: :lower)
      {:error, _} -> ""
    end
  end

  defp git(args, opts) do
    find = Keyword.get(opts, :find_executable, &Ios.find_executable/1)

    with path when is_binary(path) <- find.("git"),
         {output, 0} <- Ios.capture("git", args, Keyword.put(opts, :stderr, :discard)) do
      {:ok, output}
    else
      _ -> :error
    end
  end

  defp xcode(opts) do
    {output, _status} = Ios.capture("xcodebuild", ["-version"], opts)
    xcode_version(output)
  end

  defp changes(nil), do: ""
  defp changes(fingerprint), do: " with uncommitted changes #{fingerprint}"

  defp audits(true), do: "audits on"
  defp audits(false), do: "audits off"

  defp tests([], []), do: "the whole scheme"
  defp tests(only, []), do: Enum.join(only, " and ")

  defp tests(only, extra),
    do: "#{tests(only, [])} with xcodebuild arguments #{Enum.join(extra, " ")}"
end
