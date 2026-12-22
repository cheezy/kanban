defmodule Mix.Tasks.Android.StaleStatementTest do
  # async: false — swaps the process-wide Mix shell.
  use ExUnit.Case, async: false

  alias Mix.Android.Lessons
  alias Mix.Android.StaleStatement

  @moduletag :tmp_dir

  @doc_path "docs/push-notifications.md"
  @module_path "lib/kanban/push/fcm.ex"

  setup do
    shell = Mix.shell()
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(shell) end)
  end

  describe "statements/1" do
    test "reads a number word with its plural noun" do
      assert StaleStatement.statements("It writes the **three colours** it uses") ==
               ["three colours"]
    end

    test "leaves a number word before a singular, or a noun that ends in ss" do
      assert StaleStatement.statements("a two part rule and two class") == []
    end

    test "reads every run of four words with a figure, without its markup" do
      assert StaleStatement.statements(~s(A `"0"` clears the app's number.)) ==
               ["a 0 clears the", "0 clears the app's"]
    end

    test "takes no run across the end of a sentence" do
      assert StaleStatement.statements("It ends at 48. The next one starts") == ["it ends at 48"]
    end

    test "leaves a task id, which is not a figure" do
      assert StaleStatement.statements("as W2855 did it again") == []
    end

    test "keeps a version whole" do
      assert StaleStatement.statements("needs Compose 1.13.1 or later") ==
               ["needs compose 1.13.1 or", "compose 1.13.1 or later"]
    end

    test "has none for an empty text" do
      assert StaleStatement.statements("") == []
    end
  end

  describe "check!/1" do
    test "fails on a copy in a module, wrapped over comment lines", %{tmp_dir: dir} do
      module = "# Here 0 clears\n# the app's number.\n"
      branch!(dir, %{@doc_path => ~s(`"0"` clears the app's number.\n), @module_path => module})
      write!(dir, @doc_path, "A zero is sent as it is.\n")

      error = assert_raise Mix.Error, fn -> check!(dir) end
      assert error.message =~ "1 statement(s)"
      assert error.message =~ ".stride/.stale-W2855.md"
      place = ~s(#{@module_path}: "0 clears the app's")
      assert_received {:mix_shell, :info, ["still stated: " <> ^place]}
      refute_received {:mix_shell, :info, _another}
    end

    test "fails on a copy in a folder's own README", %{tmp_dir: dir} do
      branch!(dir, %{@doc_path => "three colours\n", "mobile/shared/README.md" => "three colours"})

      write!(dir, @doc_path, "the colours\n")
      assert_raise Mix.Error, fn -> check!(dir) end
    end

    test "fails on a copy when the branch committed the change", %{tmp_dir: dir} do
      branch!(dir, %{@doc_path => "three colours\n", @module_path => "# three colours\n"})
      write!(dir, @doc_path, "the colours\n")
      git!(dir, ["commit", "-qam", "change"])
      assert_raise Mix.Error, fn -> check!(dir) end
    end

    test "is part of the Android checks", %{tmp_dir: dir} do
      branch!(dir, %{@doc_path => "three colours\n", @module_path => "# three colours\n"})
      write!(dir, @doc_path, "the colours\n")

      error = assert_raise Mix.Error, fn -> Lessons.check!(root: dir) end
      assert error.message =~ "still in another"
    end

    test "passes once the copy is changed too", %{tmp_dir: dir} do
      branch!(dir, %{@doc_path => "three colours\n", @module_path => "# three colours\n"})
      write!(dir, @doc_path, "four colours\n")
      write!(dir, @module_path, "# four colours\n")
      assert check!(dir) == :ok
    end

    test "passes when the branch still states it, in the same file or another", %{tmp_dir: dir} do
      branch!(dir, %{@doc_path => "three colours\n", @module_path => "# three colours\n"})
      write!(dir, @doc_path, "It reads three colours in all\n")
      assert check!(dir) == :ok
    end

    test "passes when only the changed file holds another copy", %{tmp_dir: dir} do
      branch!(dir, %{@doc_path => "three colours\n\nkept\n\nthree colours\n"})
      write!(dir, @doc_path, "the colours\n\nkept\n\nthree colours\n")
      assert check!(dir) == :ok
    end

    test "leaves a copy in a file it does not compare", %{tmp_dir: dir} do
      branch!(dir, %{@doc_path => "three colours\n", "docs/telemetry.md" => "three colours\n"})
      write!(dir, @doc_path, "the colours\n")
      assert check!(dir) == :ok
    end

    test "leaves a change in a file it does not compare", %{tmp_dir: dir} do
      branch!(dir, %{"docs/telemetry.md" => "three colours\n", @doc_path => "three colours\n"})
      write!(dir, "docs/telemetry.md", "the colours\n")
      assert check!(dir) == :ok
    end

    test "passes with a reason for that copy", %{tmp_dir: dir} do
      branch!(dir, %{@doc_path => "three colours\n", @module_path => "# three colours\n"})
      write!(dir, @doc_path, "the colours\n")
      note!(dir, ~s(- #{@module_path}: "three colours": FCM's own three\n))
      assert check!(dir) == :ok
    end

    test "fails with a note that gives no reason, or names another file", %{tmp_dir: dir} do
      branch!(dir, %{@doc_path => "three colours\n", @module_path => "# three colours\n"})
      write!(dir, @doc_path, "the colours\n")

      note!(dir, ~s(- #{@module_path}: "three colours":\n- #{@doc_path}: "three colours": why\n))
      assert_raise Mix.Error, fn -> check!(dir) end
    end

    test "passes without git", %{tmp_dir: dir} do
      assert StaleStatement.check!(root: dir, find_executable: fn _tool -> nil end) == :ok
    end
  end

  defp check!(dir), do: StaleStatement.check!(root: dir)

  # A repository whose `main` holds `files`, on the branch of W2855.
  defp branch!(dir, files) do
    for {path, source} <- files, do: write!(dir, path, source)
    write!(dir, ".gitignore", ".stride/\n")
    git!(dir, ["init", "-q", "-b", "main"])
    git!(dir, ["add", "-A"])
    git!(dir, ["commit", "-qm", "files"])
    git!(dir, ["checkout", "-q", "-b", "W2855"])
  end

  defp note!(dir, note), do: write!(dir, ".stride/.stale-W2855.md", note)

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
