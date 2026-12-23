defmodule Mix.Android.BehaviourMatrix do
  @moduledoc """
  Checks the behaviour test matrix of the branch's task against the Kotlin
  tests it names. The task reviewer reads the matrix from
  `.stride/.task-<task>.json`, not from the server, so a stale file or a wrong
  test name there comes back as a review finding: all four important findings
  of W2851's first review were matrix rows, and none was a defect in the app.

  The branch is named after the task. Without that file (in CI, or on a branch
  with no task) there is nothing to check. Only a test named as
  `feature:agents GoalViewModelTest: "an empty group"` is looked up, so a row
  for an ExUnit test is left alone.
  """

  alias Mix.Ios

  @named ~r/(?<![\w:]):?(?:app|widget|(?:core|feature):\w+)\s+(\w+Test):\s*"([^"]+)"/
  @modules ["mobile/android/{app,widget}", "mobile/android/{core,feature}/*"]

  @doc """
  Raises `Mix.Error` naming each row to fix in the matrix of the branch's
  task. Takes the options of `Mix.Lessons.check!/2`.
  """
  @spec check!(keyword()) :: :ok
  def check!(opts) do
    with {:ok, branch} <- branch(opts),
         {:ok, rows} <- rows(Ios.root(opts), branch) do
      rows |> problems(&test_exists?(Ios.root(opts), &1, &2)) |> report(branch)
    else
      :none -> :ok
    end
  end

  @doc """
  What is wrong with each row, as sentences. `exists?` says whether a test
  class has a test of that name.
  """
  @spec problems([map()], (String.t(), String.t() -> boolean())) :: [String.t()]
  def problems(rows, exists?) do
    named = for row <- rows, row["status"] != "not_applicable", do: {row, named_tests(row)}

    shared(named) ++ Enum.flat_map(named, fn {row, tests} -> status(row, tests, exists?) end)
  end

  defp named_tests(%{"test_name" => name}) when is_binary(name) do
    for [_, class, test] <- Regex.scan(@named, name), uniq: true, do: {class, test}
  end

  defp named_tests(_row), do: []

  defp shared(named) do
    named
    |> Enum.flat_map(&labelled/1)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.flat_map(&shared_test/1)
  end

  defp labelled({row, tests}), do: Enum.map(tests, &{&1, label(row)})

  defp shared_test({_test, [_only]}), do: []

  defp shared_test({{class, test}, rows}) do
    [
      "#{Enum.join(rows, " and ")} name the same test, #{class} `#{test}`: " <>
        "name in each row the test that proves its behaviour, in place of the wrong name"
    ]
  end

  defp status(%{"status" => "planned"} = row, [_ | _] = tests, exists?) do
    if Enum.all?(tests, fn {class, test} -> exists?.(class, test) end),
      do: ["#{label(row)} is still planned, and its test is written: set its status"],
      else: []
  end

  defp status(%{"status" => "passing"} = row, tests, exists?) do
    for {class, test} <- tests, not exists?.(class, test) do
      "#{label(row)} is passing, and #{class} has no test `#{test}`"
    end
  end

  defp status(_row, _tests, _exists?), do: []

  defp label(row), do: "row #{row["position"]} (#{row["category"]})"

  @doc """
  The branch checked out, which is named after its task, or `:none` without git
  or when no file in `.stride/` could be named after it.
  """
  @spec branch(keyword()) :: {:ok, String.t()} | :none
  def branch(opts) do
    find = Keyword.get(opts, :find_executable, &Ios.find_executable/1)

    if find.("git"),
      do: "git" |> Ios.capture(~w(branch --show-current), quiet(opts)) |> task_branch(),
      else: :none
  end

  defp task_branch({output, 0}) do
    name = String.trim(output)
    if name =~ ~r/\A[A-Za-z0-9_-]+\z/, do: {:ok, name}, else: :none
  end

  defp task_branch({_output, _status}), do: :none

  defp quiet(opts), do: Keyword.put(opts, :stderr, :discard)

  @doc """
  The matrix rows of the task saved for `branch`, or `:none`. The file is the
  task itself, or the API's answer with the task under `data`.
  """
  @spec rows(String.t(), String.t()) :: {:ok, [map()]} | :none
  def rows(root, branch) do
    with {:ok, json} <- root |> Path.join(".stride/.task-#{branch}.json") |> File.read(),
         {:ok, %{} = answer} <- JSON.decode(json),
         [_ | _] = rows <- matrix(answer) do
      {:ok, Enum.filter(rows, &is_map/1)}
    else
      _no_matrix -> :none
    end
  end

  defp matrix(%{"data" => %{} = task}), do: task["behaviour_test_matrix"]
  defp matrix(task), do: task["behaviour_test_matrix"]

  defp test_exists?(root, class, test) do
    declared = ~r/\bfun\s+`?#{Regex.escape(test)}`?\s*\(/

    @modules
    |> Enum.map(&Path.join([root, &1, "src/{test,androidTest}/**/#{class}.kt"]))
    |> Enum.flat_map(&Path.wildcard/1)
    |> Enum.any?(&(File.read!(&1) =~ declared))
  end

  defp report([], _branch), do: :ok

  defp report(problems, branch) do
    Enum.each(problems, &Mix.shell().info([:red, "behaviour matrix: ", &1]))

    Mix.raise(
      "#{length(problems)} problem(s) in the behaviour test matrix of #{branch}. PATCH the task's " <>
        "behaviour_test_matrix, then copy the server's rows into .stride/.task-#{branch}.json, " <>
        "which the task reviewer reads."
    )
  end
end
