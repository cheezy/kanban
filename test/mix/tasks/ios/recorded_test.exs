defmodule Mix.Tasks.Ios.RecordedTest do
  # async: false — swaps the process-wide Mix shell.
  use ExUnit.Case, async: false

  import Kanban.IosTools

  alias Mix.Ios.Record

  @moduletag :tmp_dir

  @task Mix.Tasks.Ios.Recorded
  @line "iOS test record: commit 0123456789ab, Xcode 27.2 (17C52), iPhone 17 (iOS 27.2), " <>
          "the whole scheme, passed 997 in Swift Testing and 80 in XCTest, 2026-12-01T12:00:00Z"

  setup %{tmp_dir: dir} do
    previous_shell = Mix.shell()
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(previous_shell) end)

    git = """
    case "$1" in
      rev-parse) echo 0123456789ab ;;
      diff) [ ! -f "#{dir}/diff" ] || cat "#{dir}/diff" ;;
    esac
    """

    %{opts: stub_tools!(dir, %{"git" => git})}
  end

  test "passes and prints the line when the whole scheme passed on an iPhone for this code",
       %{tmp_dir: dir, opts: opts} do
    record!(dir, ["older line", @line])
    assert @task.check([], opts) == :ok
    assert_received {:mix_shell, :info, [@line]}
  end

  test "matches the uncommitted changes too", %{tmp_dir: dir, opts: opts} do
    dir |> Path.join("diff") |> File.write!("+changed\n")
    fingerprint = Record.fingerprint("+changed\n", "")

    changed =
      String.replace(
        @line,
        "0123456789ab,",
        "0123456789ab with uncommitted changes #{fingerprint},"
      )

    record!(dir, [@line])

    assert_raise Mix.Error, ~r/commit 0123456789ab with uncommitted changes #{fingerprint}/, fn ->
      @task.check([], opts)
    end

    record!(dir, [@line, changed])
    assert @task.check([], opts) == :ok
  end

  test "passes for a whole-scheme line with the audits on or off", %{tmp_dir: dir, opts: opts} do
    for audits <- ["audits on", "audits off"] do
      line = String.replace(@line, "the whole scheme,", "the whole scheme, #{audits},")
      record!(dir, [line])
      assert @task.check([], opts) == :ok
      assert_received {:mix_shell, :info, [^line]}
    end
  end

  test "fails when there is no record", %{opts: opts} do
    assert_raise Mix.Error,
                 ~r/No passing run of the whole iOS scheme on an iPhone .* commit 0123456789ab\. Run/,
                 fn ->
                   @task.check([], opts)
                 end
  end

  test "fails for an iPad run, named tests or xcodebuild arguments", %{tmp_dir: dir, opts: opts} do
    record!(dir, [
      String.replace(@line, "iPhone 17", "iPad (A16)"),
      String.replace(@line, "the whole scheme", "StrideUITests"),
      String.replace(
        @line,
        "the whole scheme",
        "the whole scheme with xcodebuild arguments -quiet"
      )
    ])

    assert_raise Mix.Error, ~r/No passing run/, fn -> @task.check([], opts) end
  end

  test "fails when git cannot name the commit", %{tmp_dir: dir} do
    record!(dir, [@line])

    assert_raise Mix.Error, ~r/git cannot name the commit/, fn ->
      @task.check([], stub_tools!(dir))
    end
  end

  test "takes no arguments", %{opts: opts} do
    assert_raise OptionParser.ParseError, fn -> @task.check(["--simulator", "x"], opts) end
  end

  defp record!(dir, lines) do
    path = Path.join(dir, "mobile/ios/build/ios.test.record")
    path |> Path.dirname() |> File.mkdir_p!()
    File.write!(path, Enum.join(lines, "\n") <> "\n")
  end
end
