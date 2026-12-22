defmodule Mix.Tasks.Android.LoopValuesTest do
  # async: false — swaps the process-wide Mix shell.
  use ExUnit.Case, async: false

  import Kanban.IosTools

  alias Mix.Android.Lessons
  alias Mix.Android.LoopValues

  @moduletag :tmp_dir

  @path "test/kanban/mobile/sources_test.exs"

  setup do
    shell = Mix.shell()
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(shell) end)
  end

  # A test file whose module-level `for` goes over `list`.
  defp source(list) do
    """
    defmodule SourcesTest do
      describe "sources" do
        for source <- #{list} do
          @source source

          test "nothing provides \#{source}" do
            assert @source != ""
          end
        end
      end
    end
    """
  end

  defp entry(row, attrs \\ %{}) do
    Map.merge(
      %{
        "test" => "#{@path}:6[#{row}]",
        "failed_when_broken" => true,
        "passes_when_restored" => true
      },
      attrs
    )
  end

  describe "values/1" do
    test "reads the strings of a loop around a test, with the test's name" do
      assert [{[name], "StubOne"}, {[name], "StubTwo"}] =
               ~s(["StubOne", "StubTwo"]) |> source() |> LoopValues.values()

      assert name =~ "nothing provides"
    end

    test "reads a list over several lines" do
      values = ~s([\n"StubOne",\n"StubTwo"\n]) |> source() |> LoopValues.values()
      assert Enum.map(values, &elem(&1, 1)) == ["StubOne", "StubTwo"]
    end

    test "leaves a loop inside a test" do
      source = """
      defmodule SourcesTest do
        test "sources" do
          for source <- ["StubOne"] do
            source
          end
        end
      end
      """

      assert LoopValues.values(source) == []
    end

    test "leaves a loop around no test, and a list it cannot read" do
      assert LoopValues.values(~s(for a <- ["StubOne"] do\n  a\nend)) == []
      assert "@sources" |> source() |> LoopValues.values() == []
    end

    test "has none for source that does not parse" do
      assert LoopValues.values("defmodule SourcesTest do") == []
    end
  end

  describe "check!/1" do
    test "fails on an added value with no break-it, and names only that one", %{tmp_dir: dir} do
      opts = branch!(dir, ~s(["StubOne"]), ~s(["StubOne", "StubTwo"]), [])

      error = assert_raise Mix.Error, fn -> LoopValues.check!(opts) end
      assert error.message =~ "1 value(s) added"
      assert error.message =~ ".stride/.break-it-W2858.json"
      place = ~s(#{@path}: "StubTwo")
      assert_received {:mix_shell, :info, ["no break-it: " <> ^place]}
      refute_received {:mix_shell, :info, _another}
    end

    test "passes with a proven break-it for the value", %{tmp_dir: dir} do
      opts = branch!(dir, ~s(["StubOne"]), ~s(["StubOne", "StubTwo"]), [entry("StubTwo")])
      assert LoopValues.check!(opts) == :ok
    end

    test "passes when the row is the test's whole name", %{tmp_dir: dir} do
      proven = [entry("nothing provides StubTwo")]
      opts = branch!(dir, ~s(["StubOne"]), ~s(["StubOne", "StubTwo"]), proven)
      assert LoopValues.check!(opts) == :ok
    end

    test "passes with a reason the value cannot be broken", %{tmp_dir: dir} do
      reasoned = [
        entry("StubTwo", %{"failed_when_broken" => false, "not_broken_reason" => "no source yet"})
      ]

      opts = branch!(dir, ~s(["StubOne"]), ~s(["StubOne", "StubTwo"]), reasoned)
      assert LoopValues.check!(opts) == :ok
    end

    test "fails when the break did not fail the test", %{tmp_dir: dir} do
      vacuous = [entry("StubTwo", %{"failed_when_broken" => false})]
      opts = branch!(dir, ~s(["StubOne"]), ~s(["StubOne", "StubTwo"]), vacuous)
      assert_raise Mix.Error, fn -> LoopValues.check!(opts) end
    end

    test "fails when the test did not pass again", %{tmp_dir: dir} do
      stuck = [entry("StubTwo", %{"passes_when_restored" => false})]
      opts = branch!(dir, ~s(["StubOne"]), ~s(["StubOne", "StubTwo"]), stuck)
      assert_raise Mix.Error, fn -> LoopValues.check!(opts) end
    end

    test "does not take a longer value's break-it, or another file's", %{tmp_dir: dir} do
      others = [
        entry("StubTwoSource"),
        entry("StubTwo", %{"test" => "test/kanban/mobile/other_test.exs:6[StubTwo]"})
      ]

      opts = branch!(dir, ~s(["StubOne"]), ~s(["StubOne", "StubTwo"]), others)
      assert_raise Mix.Error, fn -> LoopValues.check!(opts) end
    end

    test "passes when only the list's layout changed", %{tmp_dir: dir} do
      opts = branch!(dir, ~s(["StubOne", "StubTwo"]), ~s([\n"StubTwo",\n"StubOne"\n]), [])
      assert LoopValues.check!(opts) == :ok
    end

    test "asks for each value of a file the base does not have", %{tmp_dir: dir} do
      opts = branch!(dir, nil, ~s(["StubOne", "StubTwo"]), [])
      assert_raise Mix.Error, ~r/2 value\(s\) added/, fn -> LoopValues.check!(opts) end
    end

    test "passes without a break-it record, or with one it cannot read", %{tmp_dir: dir} do
      opts = branch!(dir, ~s(["StubOne"]), ~s(["StubOne", "StubTwo"]), [])

      dir |> record() |> File.write!("{")
      assert LoopValues.check!(opts) == :ok

      dir |> record() |> File.rm!()
      assert LoopValues.check!(opts) == :ok
    end

    test "passes when git cannot compare with the base", %{tmp_dir: dir} do
      branch!(dir, ~s(["StubOne"]), ~s(["StubOne", "StubTwo"]), [])
      opts = stub_tools!(dir, %{"git" => ~s([ "$1" = branch ] || exit 128; echo W2858)})
      assert LoopValues.check!(opts) == :ok
    end

    test "runs with the lessons, and not with --all", %{tmp_dir: dir} do
      opts = branch!(dir, ~s(["StubOne"]), ~s(["StubOne", "StubTwo"]), [])

      assert_raise Mix.Error, ~r/no proven break-it/, fn -> Lessons.check!(opts) end
      assert Lessons.check!([{:all, true} | opts]) == :ok
    end
  end

  # A checkout on the branch W2858 that changed the loop's list from `old`,
  # which is nil for a file the base does not have, with `entries` proven.
  defp branch!(dir, old, new, entries) do
    for path <- [record(dir), Path.join(dir, @path)],
        do: path |> Path.dirname() |> File.mkdir_p!()

    dir |> Path.join(@path) |> File.write!(source(new))
    dir |> record() |> File.write!(JSON.encode!(entries))
    if old, do: dir |> Path.join("old.exs") |> File.write!(source(old))

    stub_tools!(dir, %{
      "git" => """
      case "$1 $2" in
        "branch "*) echo W2858 ;;
        "diff --name-only") echo #{@path} ;;
        "show main:#{@path}") cat "#{dir}/old.exs" ;;
      esac
      """
    })
  end

  defp record(dir), do: Path.join(dir, ".stride/.break-it-W2858.json")
end
