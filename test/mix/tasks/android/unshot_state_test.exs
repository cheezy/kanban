defmodule Mix.Tasks.Android.UnshotStateTest do
  # async: false — swaps the process-wide Mix shell.
  use ExUnit.Case, async: false

  alias Mix.Android.Lessons
  alias Mix.Android.UnshotState

  @state """
  internal data class BoardsUiState(
      val online: Boolean = true,
      val loadingMore: Boolean = false
  ) {
      val canShowMore: Boolean get() = !loadingMore
  }
  """
  @module "mobile/android/feature/boards"
  @state_file "#{@module}/src/main/kotlin/BoardsUiState.kt"
  @test_file "#{@module}/src/test/kotlin/BoardsScreenshotTest.kt"

  setup do
    shell = Mix.shell()
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(shell) end)
  end

  describe "unshot/2" do
    test "names a flag the file reads and no test sets" do
      assert UnshotState.unshot(@state, []) == [{3, "loadingMore"}]

      assert UnshotState.unshot(@state, ["capture(state(online = false))"]) == [
               {3, "loadingMore"}
             ]
    end

    test "leaves a flag one of the tests sets to true" do
      tests = ["capture(first)", "capture(state.copy(loadingMore = true))"]
      assert UnshotState.unshot(@state, tests) == []
    end

    test "does not take false, or a longer name, for the flag set" do
      assert UnshotState.unshot(@state, ["copy(loadingMore = false)"]) == [{3, "loadingMore"}]
      assert UnshotState.unshot(@state, ["copy(notloadingMore = true)"]) == [{3, "loadingMore"}]
    end

    test "leaves a flag the rest of the file never reads" do
      source = """
      internal data class GoalUiState(
          // refreshing shows in the pull gesture alone
          val refreshing: Boolean = false
      )
      """

      assert UnshotState.unshot(source, []) == []
    end

    test "leaves a flag that is true by default, computed or not a Boolean" do
      for_each = """
      val waiting: Boolean = true
      val isSigningIn: Boolean get() = phase == SignInPhase.SigningIn
      val pending: List<Change> = emptyList()
      val any = waiting || isSigningIn || pending.isEmpty()
      """

      assert UnshotState.unshot(for_each, []) == []
    end

    test "leaves a flag with a reason on its line or directly above it" do
      above =
        String.replace(
          @state,
          "    val loadingMore",
          "    // lesson-ok: as LOADING\n    val loadingMore"
        )

      beside = String.replace(@state, "= false\n)", "= false // lesson-ok: as LOADING\n)")

      empty =
        String.replace(@state, "    val loadingMore", "    // lesson-ok:\n    val loadingMore")

      assert UnshotState.unshot(above, []) == []
      assert UnshotState.unshot(beside, []) == []
      assert UnshotState.unshot(empty, []) == [{4, "loadingMore"}]
    end
  end

  describe "check!/1" do
    @describetag :tmp_dir

    test "fails on a branch that adds a state no test draws", %{tmp_dir: dir} do
      opts = branch!(dir, %{@state_file => "internal data class BoardsUiState()\n"})
      put!(dir, @state_file, @state)

      error = assert_raise Mix.Error, fn -> UnshotState.check!(opts) end
      assert error.message =~ "1 state(s) a screen shows have no screenshot"
      line = "unshot state: #{@state_file}:3 loadingMore"
      assert_received {:mix_shell, :info, [^line]}
    end

    test "fails on a new file, and when the branch changes only the test", %{tmp_dir: dir} do
      opts = branch!(dir, %{"README.md" => "", @test_file => "copy(loadingMore = true)\n"})
      put!(dir, @state_file, @state)
      assert UnshotState.check!(opts) == :ok

      put!(dir, @test_file, "capture(first)\n")
      assert_raise Mix.Error, fn -> UnshotState.check!(opts) end
    end

    test "passes on a state main already had, in a module the branch leaves", %{tmp_dir: dir} do
      opts = branch!(dir, %{@state_file => @state})
      put!(dir, "mobile/android/feature/now/src/main/kotlin/NowUiState.kt", "class NowUiState\n")
      put!(dir, "#{@module}/src/main/kotlin/BoardsScreen.kt", "fun BoardsScreen() = Unit\n")

      assert UnshotState.check!(opts) == :ok
    end

    test "does not take another module's screenshot for this one's", %{tmp_dir: dir} do
      opts = branch!(dir, %{"README.md" => ""})
      put!(dir, @state_file, @state)
      other = "mobile/android/feature/agents/src/test/kotlin/GoalsScreenshotTest.kt"
      put!(dir, other, "copy(loadingMore = true)\n")

      assert_raise Mix.Error, fn -> UnshotState.check!(opts) end
    end

    test "passes without git", %{tmp_dir: dir} do
      opts = branch!(dir, %{"README.md" => ""})
      put!(dir, @state_file, @state)

      assert UnshotState.check!([{:find_executable, fn _tool -> nil end} | opts]) == :ok
    end

    test "runs with the lessons, and not with --all", %{tmp_dir: dir} do
      opts = branch!(dir, %{"README.md" => ""})
      put!(dir, @state_file, @state)

      assert_raise Mix.Error, ~r/have no screenshot/, fn -> Lessons.check!(opts) end
      assert Lessons.check!([{:all, true} | opts]) == :ok
    end
  end

  # A repository on a branch of its own whose `main` has `files`.
  defp branch!(dir, files) do
    Enum.each(files, fn {path, text} -> put!(dir, path, text) end)
    git!(dir, ~w(init -q -b main))
    git!(dir, ~w(add -A))
    git!(dir, ~w(-c user.name=t -c user.email=t@t commit -qm files))
    git!(dir, ~w(checkout -q -b W2852))
    [root: dir]
  end

  defp put!(dir, path, text) do
    file = Path.join(dir, path)
    file |> Path.dirname() |> File.mkdir_p!()
    File.write!(file, text)
  end

  defp git!(dir, args) do
    {_output, 0} = System.cmd("git", args, cd: dir, stderr_to_stdout: true)
  end
end
