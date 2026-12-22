defmodule Mix.Tasks.Android.BehaviourMatrixTest do
  # async: false — swaps the process-wide Mix shell.
  use ExUnit.Case, async: false

  import Kanban.IosTools

  alias Mix.Android.BehaviourMatrix
  alias Mix.Android.Lessons

  @moduletag :tmp_dir

  @tests "mobile/android/feature/agents/src/test/kotlin/com/stridelikeaboss/feature/agents"
  @named ~s(feature:agents GoalViewModelTest: "an empty group")

  setup do
    shell = Mix.shell()
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(shell) end)
  end

  defp row(attrs), do: Map.merge(%{"position" => 0, "category" => "Happy path"}, attrs)

  defp problems(rows, exists?) do
    rows |> Enum.map(&row/1) |> BehaviourMatrix.problems(fn _class, _test -> exists? end)
  end

  describe "problems/2" do
    test "names a planned row whose test is written" do
      assert problems([%{"status" => "planned", "test_name" => @named}], true) == [
               "row 0 (Happy path) is still planned, and its test is written: set its status"
             ]
    end

    test "keeps a planned row whose test is not written yet" do
      assert problems([%{"status" => "planned", "test_name" => @named}], false) == []
    end

    test "keeps a planned row while one of its two tests is missing" do
      both = @named <> ~s(; feature:agents GoalViewModelTest: "archived")
      rows = [row(%{"status" => "planned", "test_name" => both})]

      assert BehaviourMatrix.problems(rows, fn _class, test -> test == "archived" end) == []
    end

    test "names a passing row whose test does not exist" do
      assert problems([%{"status" => "passing", "test_name" => @named}], false) == [
               "row 0 (Happy path) is passing, and GoalViewModelTest has no test `an empty group`"
             ]
    end

    test "keeps a passing row whose test exists" do
      assert problems([%{"status" => "passing", "test_name" => @named}], true) == []
    end

    test "names two rows with the same test" do
      rows = [
        %{"status" => "passing", "test_name" => @named},
        %{"position" => 5, "category" => "Boundary", "status" => "failing", "test_name" => @named}
      ]

      assert [
               "row 0 (Happy path) and row 5 (Boundary) name the same test, GoalViewModelTest" <>
                 _
             ] =
               problems(rows, true)
    end

    test "keeps a row that names its own test twice" do
      assert problems([%{"status" => "passing", "test_name" => "#{@named}, #{@named}"}], true) ==
               []
    end

    test "leaves a waived row, a failing row and a row with no test name" do
      rows = [
        %{"status" => "not_applicable", "test_name" => @named},
        %{"status" => "failing", "test_name" => @named},
        %{"status" => "passing", "test_name" => nil}
      ]

      assert problems(rows, false) == []
    end

    test "leaves a row for an ExUnit test" do
      name = ~s(Kanban.Tasks.GoalViewModelTest: "an empty group")
      assert problems([%{"status" => "passing", "test_name" => name}], false) == []
    end
  end

  describe "check!/1" do
    test "fails on the branch's task, and says to refresh the reviewer's file", %{tmp_dir: dir} do
      kotlin!(dir, "    fun `an empty group`() = runTest(main) {\n")
      opts = task!(dir, %{"behaviour_test_matrix" => [planned()]})

      error = assert_raise Mix.Error, fn -> BehaviourMatrix.check!(opts) end
      assert error.message =~ "1 problem(s) in the behaviour test matrix of W2852"
      assert error.message =~ "copy the server's rows into .stride/.task-W2852.json"
      assert_received {:mix_shell, :info, ["behaviour matrix: row 0 (Happy path) is still" <> _]}
    end

    test "reads a task saved as the API's answer", %{tmp_dir: dir} do
      kotlin!(dir, "    fun `an empty group`() = runTest(main) {\n")
      opts = task!(dir, %{"data" => %{"behaviour_test_matrix" => [planned()]}})

      assert_raise Mix.Error, fn -> BehaviourMatrix.check!(opts) end
    end

    test "does not take a longer test name for the one a row names", %{tmp_dir: dir} do
      kotlin!(dir, "    fun `an empty group says nothing`() = runTest(main) {\n")
      opts = task!(dir, %{"behaviour_test_matrix" => [planned()]})

      assert BehaviourMatrix.check!(opts) == :ok
    end

    test "passes without a task file, a matrix or readable JSON", %{tmp_dir: dir} do
      opts = task!(dir, %{"behaviour_test_matrix" => nil})
      assert BehaviourMatrix.check!(opts) == :ok

      dir |> task_file() |> File.write!("{")
      assert BehaviourMatrix.check!(opts) == :ok

      dir |> task_file() |> File.rm!()
      assert BehaviourMatrix.check!(opts) == :ok
    end

    test "passes without git, and when git names no branch", %{tmp_dir: dir} do
      assert dir |> stub_tools!() |> BehaviourMatrix.check!() == :ok
      assert dir |> stub_tools!(%{"git" => ""}) |> BehaviourMatrix.check!() == :ok
      assert dir |> stub_tools!(%{"git" => "exit 128"}) |> BehaviourMatrix.check!() == :ok
    end

    test "runs with the lessons, and not with --all", %{tmp_dir: dir} do
      kotlin!(dir, "    fun `an empty group`() = runTest(main) {\n")
      opts = task!(dir, %{"behaviour_test_matrix" => [planned()]})

      assert_raise Mix.Error, ~r/behaviour test matrix of W2852/, fn -> Lessons.check!(opts) end
      assert Lessons.check!([{:all, true} | opts]) == :ok
    end
  end

  defp planned, do: row(%{"status" => "planned", "test_name" => @named})

  defp kotlin!(dir, source) do
    folder = Path.join(dir, @tests)
    File.mkdir_p!(folder)
    folder |> Path.join("GoalViewModelTest.kt") |> File.write!(source)
  end

  # A checkout on the branch W2852 with the task saved for it.
  defp task!(dir, task) do
    dir |> Path.join(".stride") |> File.mkdir_p!()
    dir |> task_file() |> File.write!(JSON.encode!(task))
    stub_tools!(dir, %{"git" => ~s([ "$1" != branch ] || echo W2852)})
  end

  defp task_file(dir), do: Path.join(dir, ".stride/.task-W2852.json")
end
