defmodule Mix.Tasks.Android.SessionEndTest do
  # async: false — swaps the process-wide Mix shell.
  use ExUnit.Case, async: false

  alias Mix.Android.Lessons
  alias Mix.Android.SessionEnd

  @moduletag :tmp_dir

  @main "mobile/android/core/push/src/main/kotlin/com/stridelikeaboss/core/push"

  setup do
    shell = Mix.shell()
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(shell) end)
  end

  # PushForgettingSignInStore as W2854's first review saw it, around `signed_in`.
  defp wrapper(signed_in) do
    """
    public class PushForgettingSignInStore(private val store: SignInStore, private val push: () -> PushRegistration) :
        SignInStore {
    #{signed_in}

        override suspend fun save(pair: TokenPair) {
            store.save(pair)
        }
    }
    """
  end

  describe "passed_through/1" do
    test "names a getter that passes signedIn on" do
      source = wrapper("    override val signedIn: Flow<Boolean>\n        get() = store.signedIn")
      assert SessionEnd.passed_through(source) == [4]
    end

    test "names a property that passes signedIn on" do
      source = wrapper("    override val signedIn: Flow<Boolean> = store.signedIn")
      assert SessionEnd.passed_through(source) == [3]
    end

    test "names a getter with a block body" do
      source =
        wrapper(
          "    override val signedIn: Flow<Boolean>\n        get() {\n            return store.signedIn\n        }"
        )

      assert SessionEnd.passed_through(source) == [5]
    end

    test "names a class that delegates to the store" do
      source = "class Quiet(private val store: SignInStore) : SignInStore by store\n"
      assert SessionEnd.passed_through(source) == [1]
    end

    test "keeps a delegating class that overrides signedIn and reacts" do
      source = """
      class Wiping(private val store: SignInStore) : SignInStore by store {
          override val signedIn = store.signedIn.onEach { if (!it) wipe() }
      }
      """

      assert SessionEnd.passed_through(source) == []
    end

    test "keeps a wrapper that reacts on the same line or on the next" do
      same = "    override val signedIn: Flow<Boolean>\n        get() = store.signedIn.onEach { }"

      next =
        "    override val signedIn: Flow<Boolean>\n        get() = store.signedIn\n            .onEach { }"

      assert same |> wrapper() |> SessionEnd.passed_through() == []
      assert next |> wrapper() |> SessionEnd.passed_through() == []
    end

    test "keeps a class that uses the store and is not one" do
      source = """
      class OAuthFlow(private val store: SignInStore) : SignIn {
          override val signedIn = store.signedIn
      }
      """

      assert SessionEnd.passed_through(source) == []
    end

    test "keeps a store that wraps no other" do
      source = """
      class TokenStore(private val data: DataStore<Tokens>) : SignInStore {
          override val signedIn = data.signedIn
      }
      """

      assert SessionEnd.passed_through(source) == []
    end

    test "keeps a line with a reason, on it or above it, and not one without" do
      on = "    override val signedIn = store.signedIn // lesson-ok: it keeps nothing"

      above =
        "    // lesson-ok: it keeps nothing\n    override val signedIn = store.signedIn"

      bare = "    override val signedIn = store.signedIn // lesson-ok:"

      assert on |> wrapper() |> SessionEnd.passed_through() == []
      assert above |> wrapper() |> SessionEnd.passed_through() == []
      assert bare |> wrapper() |> SessionEnd.passed_through() == [3]
    end
  end

  describe "check!/1" do
    test "fails naming the file and line, and what to do", %{tmp_dir: dir} do
      write!(dir, "#{@main}/Push.kt", wrapper("    override val signedIn = store.signedIn"))

      error = assert_raise Mix.Error, fn -> SessionEnd.check!(root: dir) end
      assert error.message =~ "1 class(es) wrap SignInStore"
      assert error.message =~ "CacheWipingSignInStore"
      place = "session end: #{@main}/Push.kt:3"
      assert_received {:mix_shell, :info, [^place]}
    end

    test "leaves tests, debug sources and build output", %{tmp_dir: dir} do
      source = wrapper("    override val signedIn = store.signedIn")

      for folder <- ["src/test", "src/debug", "build/generated"],
          do: write!(dir, "mobile/android/core/push/#{folder}/Push.kt", source)

      assert SessionEnd.check!(root: dir) == :ok
    end

    test "holds for the app's own sources" do
      assert SessionEnd.check!([]) == :ok
    end

    test "runs with the lessons", %{tmp_dir: dir} do
      write!(dir, "#{@main}/Push.kt", wrapper("    override val signedIn = store.signedIn"))

      assert_raise Mix.Error, ~r/wrap SignInStore/, fn ->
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
