defmodule Mix.Tasks.Android.SavedStateTest do
  # async: false — swaps the process-wide Mix shell.
  use ExUnit.Case, async: false

  alias Mix.Android.Lessons
  alias Mix.Android.SavedState

  @moduletag :tmp_dir

  @review "mobile/android/feature/review/src/main/kotlin/com/stridelikeaboss/feature/review"

  # RequestChangesViewModel as W3038's first review saw it.
  @notes """
  /** Keeps the notes; a class of its own. */
  @HiltViewModel
  public class RequestChangesViewModel @Inject internal constructor(
      private val flow: RequestChangesFlow = RequestChangesFlow(),
      private val saved: SavedStateHandle
  ) : ViewModel() {
      internal fun close() {
          saved["text"] = null
      }
  }
  """

  setup do
    shell = Mix.shell()
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(shell) end)
  end

  defp sessions(forget) do
    """
    public class ReviewSessions(
        private val queue: ReviewSession,
        private val changes: RequestChangesViewModel
    ) : ReviewSession by queue {
    #{forget}
    }
    """
  end

  defp uncleared(features, callers \\ %{}),
    do: SavedState.uncleared(features, Map.merge(features, callers))

  describe "uncleared/2" do
    test "names a class that nothing clears" do
      assert uncleared(%{"Notes.kt" => @notes}) == ["Notes.kt:3"]
    end

    test "names a handle with a default and no property" do
      source = "class NowViewModel(saved: SavedStateHandle = SavedStateHandle()) : ViewModel()\n"

      assert uncleared(%{"Now.kt" => source}) == ["Now.kt:1"]
    end

    test "keeps a class with its own forget" do
      source =
        String.replace(@notes, "internal fun close()", "override fun forget()")

      assert uncleared(%{"Notes.kt" => source}) == []
    end

    test "names a class whose own forget is no override" do
      source = String.replace(@notes, "internal fun close()", "internal fun forget()")

      assert uncleared(%{"Notes.kt" => source}) == ["Notes.kt:3"]
    end

    test "keeps a class that another's forget clears" do
      caller = sessions("    override fun forget() {\n        changes.close()\n    }")

      assert uncleared(%{"Notes.kt" => @notes}, %{"Sessions.kt" => caller}) == []
    end

    test "keeps a class that a forget with an expression body clears" do
      caller = sessions("    override fun forget() = changes.close()")

      assert uncleared(%{"Notes.kt" => @notes}, %{"Sessions.kt" => caller}) == []
    end

    test "names a class that another takes and does not clear" do
      caller =
        sessions("""
            override fun forget() {
                queue.forget()
            }

            fun open() {
                changes.open()
            }
        """)

      assert uncleared(%{"Notes.kt" => @notes}, %{"Sessions.kt" => caller}) == ["Notes.kt:3"]
    end

    test "names a class whose neighbour in the file has the forget" do
      neighbour = "\nclass Other : Session {\n    override fun forget() {\n    }\n}\n"

      assert uncleared(%{"Notes.kt" => @notes <> neighbour}) == ["Notes.kt:3"]
    end

    test "keeps a class with no handle, and a function that takes one" do
      source = "class Kept(val file: Int) {\n    fun keep(saved: SavedStateHandle) {\n    }\n}\n"

      assert uncleared(%{"Kept.kt" => source}) == []
    end

    test "keeps a class with a reason above it, and not one without" do
      above = String.replace(@notes, "public class", "// lesson-ok: a tab only\npublic class")
      bare = String.replace(@notes, "public class", "// lesson-ok:\npublic class")

      assert uncleared(%{"Notes.kt" => above}) == []
      assert uncleared(%{"Notes.kt" => bare}) == ["Notes.kt:4"]
    end

    test "has nothing to say about no files" do
      assert uncleared(%{}) == []
    end
  end

  describe "check!/1" do
    test "fails naming the file and line, and what to do", %{tmp_dir: dir} do
      write!(dir, "#{@review}/Notes.kt", @notes)

      error = assert_raise Mix.Error, fn -> SavedState.check!(root: dir) end
      assert error.message =~ "1 class(es) take a SavedStateHandle"
      assert error.message =~ "ReviewSessions"
      place = "saved state: #{@review}/Notes.kt:3"
      assert_received {:mix_shell, :info, [^place]}
    end

    test "counts a forget in the app", %{tmp_dir: dir} do
      caller = sessions("    override fun forget() {\n        changes.close()\n    }")
      write!(dir, "#{@review}/Notes.kt", @notes)
      write!(dir, "mobile/android/app/src/main/kotlin/Sessions.kt", caller)

      assert SavedState.check!(root: dir) == :ok
    end

    test "leaves tests, debug sources and build output", %{tmp_dir: dir} do
      for folder <- ["src/test", "src/debug", "build/generated"],
          do: write!(dir, "mobile/android/feature/review/#{folder}/Notes.kt", @notes)

      assert SavedState.check!(root: dir) == :ok
    end

    test "holds for the app's own sources" do
      assert SavedState.check!([]) == :ok
    end

    test "runs with the lessons", %{tmp_dir: dir} do
      write!(dir, "#{@review}/Notes.kt", @notes)

      assert_raise Mix.Error, ~r/take a SavedStateHandle/, fn ->
        Lessons.check!(all: true, root: dir)
      end
    end
  end

  defp write!(dir, path, source) do
    path = Path.join(dir, path)
    path |> Path.dirname() |> File.mkdir_p!()
    File.write!(path, source)
  end
end
