defmodule Mix.Tasks.Android.ContractRowTest do
  # async: false — swaps the process-wide Mix shell.
  use ExUnit.Case, async: false

  alias Mix.Android.ContractRow
  alias Mix.Android.Lessons

  @kept "mobile/android/feature/review/src/main/kotlin/com/stridelikeaboss/feature/review/KeptFile.kt"
  @waived %{
    "position" => 6,
    "category" => "Contract / serialization",
    "status" => "not_applicable",
    "na_reason" => "Fixtures cover serialisation"
  }

  setup do
    shell = Mix.shell()
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(shell) end)
  end

  describe "waived?/1" do
    test "is true when the contract row is not applicable" do
      assert ContractRow.waived?([%{"category" => "Boundary", "status" => "passing"}, @waived])
    end

    test "is false when the contract row is tested, or one of two is" do
      tested = %{@waived | "status" => "passing"}

      refute ContractRow.waived?([tested])
      refute ContractRow.waived?([@waived, tested])
    end

    test "is false with no contract row, or a row with no category" do
      refute ContractRow.waived?([])
      refute ContractRow.waived?([%{"category" => "Boundary", "status" => "not_applicable"}])
      refute ContractRow.waived?([%{"category" => nil, "status" => "not_applicable"}])
    end
  end

  describe "stores/2" do
    for line <- [
          "@Serializable",
          "@Entity(tableName = \"cache_entry\")",
          "val text = json.encodeToString(pair)",
          "json.decodeFromString<TokenPair>(text)",
          "store.updateData { it.copy(seen = true) }",
          "saved[TASK] = taskId"
        ] do
      test "names `#{line}`" do
        assert ContractRow.stores("    " <> unquote(line), :all) == [1]
      end
    end

    for line <- [
          "val shown = saved[SHOWN]",
          "if (saved[SHOWN] == shown) return",
          "import kotlinx.serialization.Serializable",
          "// saved[TASK] = taskId",
          " * A [Serializable] pair: `@Serializable`",
          "rows[index] = row"
        ] do
      test "leaves `#{line}`" do
        assert ContractRow.stores(unquote(line), :all) == []
      end
    end

    test "names only a line the branch adds" do
      source = "saved[TASK] = taskId\nsaved[SHOWN] = shown"

      assert ContractRow.stores(source, [2]) == [2]
      assert ContractRow.stores(source, []) == []
    end

    test "leaves a line with a reason on it or directly above it" do
      assert ContractRow.stores("saved[TASK] = taskId // lesson-ok: a counter", :all) == []
      assert ContractRow.stores("// lesson-ok: a counter\nsaved[TASK] = taskId", :all) == []
      assert ContractRow.stores("// lesson-ok:\nsaved[TASK] = taskId", :all) == [2]
      assert ContractRow.stores("// lesson-ok: a counter\n\nsaved[TASK] = taskId", :all) == [3]
    end
  end

  describe "check!/1" do
    @describetag :tmp_dir

    test "fails on a new file that stores data", %{tmp_dir: dir} do
      opts = branch!(dir, [@waived])
      put!(dir, @kept, "fun keep() {\n    saved[TASK] = taskId\n}\n")

      error = assert_raise Mix.Error, fn -> ContractRow.check!(opts) end
      assert error.message =~ "1 line(s) store or serialize data"
      assert error.message =~ "copy the server's rows into .stride/.task-W2852.json"
      line = "contract row: #{@kept}:2"
      assert_received {:mix_shell, :info, [^line]}
    end

    test "fails on a stored line added to a file main has", %{tmp_dir: dir} do
      opts = branch!(dir, [@waived])
      put!(dir, "mobile/android/app/src/main/kotlin/App.kt", "saved[A] = 1\nsaved[B] = 2\n")

      assert_raise Mix.Error, ~r/1 line\(s\)/, fn -> ContractRow.check!(opts) end

      assert_received {:mix_shell, :info, ["contract row: mobile/android/app/src/main/" <> rest]}
      assert rest == "kotlin/App.kt:2"
    end

    test "passes when the row is tested", %{tmp_dir: dir} do
      opts = branch!(dir, [%{@waived | "status" => "passing"}])
      put!(dir, @kept, "saved[TASK] = taskId\n")

      assert ContractRow.check!(opts) == :ok
    end

    test "passes on a store in a test, and on a branch that stores nothing", %{tmp_dir: dir} do
      opts = branch!(dir, [@waived])
      put!(dir, String.replace(@kept, "/main/", "/test/"), "saved[TASK] = taskId\n")
      put!(dir, @kept, "val shown = saved[SHOWN]\n")

      assert ContractRow.check!(opts) == :ok
    end

    test "passes on a file the branch deletes", %{tmp_dir: dir} do
      opts = branch!(dir, [@waived])
      dir |> Path.join("mobile/android/app/src/main/kotlin/App.kt") |> File.rm!()

      assert ContractRow.check!(opts) == :ok
    end

    test "passes without a task file, and without git", %{tmp_dir: dir} do
      opts = branch!(dir, [@waived])
      put!(dir, @kept, "saved[TASK] = taskId\n")

      assert ContractRow.check!([{:find_executable, fn _tool -> nil end} | opts]) == :ok

      dir |> Path.join(".stride/.task-W2852.json") |> File.rm!()
      assert ContractRow.check!(opts) == :ok
    end

    test "runs with the lessons, and not with --all", %{tmp_dir: dir} do
      opts = branch!(dir, [@waived])
      put!(dir, @kept, "fun keep() {\n    saved[TASK] = taskId\n}\n")

      assert_raise Mix.Error, ~r/contract row is not applicable/, fn -> Lessons.check!(opts) end
      assert Lessons.check!([{:all, true} | opts]) == :ok
    end
  end

  # A repository on the branch W2852 whose `main` has one stored line, with the
  # task's matrix saved for it.
  defp branch!(dir, rows) do
    put!(dir, "mobile/android/app/src/main/kotlin/App.kt", "saved[A] = 1\n")
    git!(dir, ~w(init -q -b main))
    git!(dir, ~w(add -A))
    git!(dir, ~w(-c user.name=t -c user.email=t@t commit -qm files))
    git!(dir, ~w(checkout -q -b W2852))
    put!(dir, ".stride/.task-W2852.json", JSON.encode!(%{"behaviour_test_matrix" => rows}))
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
