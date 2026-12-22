defmodule Mix.Tasks.Android.UnusedPublicTest do
  # async: false — swaps the process-wide Mix shell.
  use ExUnit.Case, async: false

  alias Mix.Android.Lessons
  alias Mix.Android.UnusedPublic

  @push "mobile/android/core/push/src/main/kotlin/DecisionPush.kt"
  @route "mobile/android/app/src/main/kotlin/RouteTable.kt"
  @widget "mobile/android/widget/src/main/kotlin/Rows.kt"
  @push_test "mobile/android/core/push/src/test/kotlin/DecisionPushTest.kt"

  @decision_push """
  public enum class DecisionPush(
      public val push: String
  ) {
      REVIEW("review_requested");

      public companion object {
          /** The decision a push is about. */
          public fun ofPush(push: String): DecisionPush? = entries.find { it.push == push }
      }
  }
  """

  setup do
    shell = Mix.shell()
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(shell) end)
  end

  describe "unused/3" do
    test "names a companion's function whose last caller the branch removed" do
      sources = %{@push => @decision_push, @route => "val kind = NotificationKind.ofPush(key)\n"}
      removed = "val kind = DecisionPush.ofPush(key)\n"
      assert UnusedPublic.unused(sources, %{}, removed) == [{@push, 8, "DecisionPush.ofPush"}]
    end

    test "leaves it while another module's production code calls it" do
      sources = %{@push => @decision_push, @widget => "DecisionPush.ofPush(key)\n"}
      assert UnusedPublic.unused(sources, %{}, "DecisionPush.ofPush(key)") == []
    end

    test "leaves it when it is imported by name" do
      sources = %{@push => @decision_push, @widget => "import a.DecisionPush.Companion.ofPush\n"}
      assert UnusedPublic.unused(sources, %{}, "DecisionPush.ofPush(key)") == []
    end

    test "leaves it when its own file calls it" do
      own = @decision_push <> "internal val first = DecisionPush.ofPush(\"a\")\n"
      assert UnusedPublic.unused(%{@push => own}, %{}, "DecisionPush.ofPush(key)") == []
    end

    test "leaves one that was unused before the branch" do
      assert UnusedPublic.unused(%{@push => @decision_push}, %{}, "") == []
    end

    test "takes no test for a use" do
      sources = %{@push => @decision_push, @push_test => "DecisionPush.ofPush(\"a\")\n"}
      assert [{@push, 8, _name}] = UnusedPublic.unused(sources, %{@push => [8]}, "")
    end

    for set <- ["debug", "testFixtures"] do
      test "takes a call in src/#{set} for a use" do
        user = "mobile/android/core/push/src/#{unquote(set)}/kotlin/Fake.kt"
        sources = %{@push => @decision_push, user => "DecisionPush.ofPush(key)\n"}
        assert UnusedPublic.unused(sources, %{@push => [8]}, "") == []
      end
    end

    test "names a top-level declaration on an added line" do
      sources = %{@widget => "public fun <T> List<T>.second(): T = this[1]\n"}
      assert UnusedPublic.unused(sources, %{@widget => [1]}, "") == [{@widget, 1, "second"}]
    end

    test "checks every line of a new file" do
      sources = %{@widget => "public class Rows\npublic const val LIMIT: Int = 3\n"}

      assert UnusedPublic.unused(sources, %{@widget => :all}, "") ==
               [{@widget, 1, "Rows"}, {@widget, 2, "LIMIT"}]
    end

    test "takes a class the manifest names for used" do
      manifest = "mobile/android/widget/src/main/AndroidManifest.xml"
      sources = %{@widget => "public class Rows\n", manifest => ~s(<receiver name=".Rows" />)}
      assert UnusedPublic.unused(sources, %{@widget => :all}, "") == []
    end

    test "takes an implementation, a comment or an import for no use" do
      sources = %{
        @push => "public interface Clock {\n    public fun now(): Long\n}\n",
        @widget =>
          "import a.now\n// now()\nclass Wall : Clock {\n    override fun now() = 1L\n}\n"
      }

      assert UnusedPublic.unused(sources, %{@push => :all}, "") == [{@push, 2, "now"}]
    end

    test "leaves an override, an operator and a companion" do
      source = """
      public override fun close() {}
      public operator fun plus(other: Rows): Rows = this
      public companion object {
      """

      assert UnusedPublic.unused(%{@widget => source}, %{@widget => :all}, "") == []
    end

    test "leaves a declaration with a reason on the line above" do
      source = "// lesson-ok: W2857 calls it\npublic fun kept() {}\n"
      assert UnusedPublic.unused(%{@widget => source}, %{@widget => :all}, "") == []
    end

    test "leaves a declaration with a reason on its own line" do
      source = "public fun kept() {} // lesson-ok: W2857 calls it\n"
      assert UnusedPublic.unused(%{@widget => source}, %{@widget => :all}, "") == []
    end

    test "leaves the app module, which has its own rule" do
      assert UnusedPublic.unused(%{@route => "public class Rows\n"}, %{@route => :all}, "") == []
    end

    test "leaves a generated file" do
      generated = "mobile/android/core/designsystem/src/main/kotlin/DesignTokens.kt"
      sources = %{generated => "public class Rows\n"}
      assert UnusedPublic.unused(sources, %{generated => :all}, "") == []
    end

    test "takes a longer name for no use" do
      sources = %{@widget => "public fun row() {}\ninternal val rows = arrow()\n"}
      assert UnusedPublic.unused(sources, %{@widget => [1]}, "") == [{@widget, 1, "row"}]
    end
  end

  describe "check!/1" do
    @describetag :tmp_dir

    test "fails when the branch moves the last caller away", %{tmp_dir: dir} do
      branch!(dir, %{@push => @decision_push, @route => "val a = DecisionPush.ofPush(key)\n"})
      write!(dir, @route, "val a = NotificationKind.ofPush(key)\n")

      error = assert_raise Mix.Error, fn -> check!(dir) end
      assert error.message =~ "1 public declaration(s)"
      assert_received {:mix_shell, :info, ["unused: " <> place]}
      assert place == "#{@push}:8 DecisionPush.ofPush"
    end

    test "fails on an untracked file's unused declaration", %{tmp_dir: dir} do
      branch!(dir, %{@push => @decision_push})
      write!(dir, @widget, "public class Rows\n")
      assert_raise Mix.Error, fn -> check!(dir) end
    end

    test "passes when only a test stops calling it", %{tmp_dir: dir} do
      branch!(dir, %{@push => @decision_push, @push_test => "DecisionPush.ofPush(key)\n"})
      write!(dir, @push_test, "\n")
      assert check!(dir) == :ok
    end

    test "passes on a branch that changes no Kotlin", %{tmp_dir: dir} do
      branch!(dir, %{@push => @decision_push})
      write!(dir, "docs/a.md", "DecisionPush.ofPush\n")
      assert check!(dir) == :ok
    end

    test "passes when the branch removes only a comment and an import of it", %{tmp_dir: dir} do
      names = "import a.DecisionPush.Companion.ofPush\n// DecisionPush.ofPush\n"
      branch!(dir, %{@push => @decision_push, @route => names})
      write!(dir, @route, "\n")
      assert check!(dir) == :ok
    end

    test "is part of the Android checks", %{tmp_dir: dir} do
      call = "internal val a = DecisionPush.ofPush(key)\n"
      branch!(dir, %{@push => @decision_push, @route => call})
      write!(dir, @route, "internal val a = NotificationKind.ofPush(key)\n")

      error = assert_raise Mix.Error, fn -> Lessons.check!(root: dir) end
      assert error.message =~ "no production code uses"
    end

    test "passes without git", %{tmp_dir: dir} do
      assert UnusedPublic.check!(root: dir, find_executable: fn _tool -> nil end) == :ok
    end
  end

  defp check!(dir), do: UnusedPublic.check!(root: dir)

  # A repository whose `main` holds `files`, on a branch of its own.
  defp branch!(dir, files) do
    for {path, source} <- files, do: write!(dir, path, source)
    git!(dir, ["init", "-q", "-b", "main"])
    git!(dir, ["add", "-A"])
    git!(dir, ["commit", "-qm", "files"])
    git!(dir, ["checkout", "-q", "-b", "W2856"])
  end

  defp write!(dir, path, source) do
    path = Path.join(dir, path)
    path |> Path.dirname() |> File.mkdir_p!()
    File.write!(path, source)
  end

  defp git!(dir, args) do
    identity = ["-c", "user.name=Example", "-c", "user.email=dev@example.com"]
    options = [cd: dir, stderr_to_stdout: true, env: [{"GIT_CONFIG_GLOBAL", "/dev/null"}]]
    {_output, 0} = System.cmd("git", identity ++ args, options)
  end
end
