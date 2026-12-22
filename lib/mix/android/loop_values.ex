defmodule Mix.Android.LoopValues do
  @moduledoc """
  Finds a value a branch adds to a `for value <- ["…", "…"] do` around an
  ExUnit `test` of the mobile generators with no proven break-it. Each value is
  a test of its own, but its line is outside the `test` block, so nothing else
  notices it: the first reviews of W2854 and W2857 each raised one.

  The break-its are the entries of `.stride/.break-it-<task>.json`, whose `test`
  ends in the value, as `some_test.exs:410[StubSource]`. Without that file there
  is nothing to check. Only a list of literal strings is read.
  """

  alias Mix.Android.BehaviourMatrix
  alias Mix.Ios

  @dirs ~w(test/kanban/mobile test/mix/tasks/mobile test/mix/tasks/android)

  @doc """
  Raises `Mix.Error` naming each value with no proven break-it. Takes the
  options of `Mix.Lessons.check!/2`.
  """
  @spec check!(keyword()) :: :ok
  def check!(opts) do
    with {:ok, branch} <- BehaviourMatrix.branch(opts),
         {:ok, entries} <- entries(Ios.root(opts), branch),
         {:ok, paths} <- changed_tests(opts) do
      check_values!(paths, entries, branch, opts)
    else
      :none -> :ok
    end
  end

  defp check_values!(paths, entries, branch, opts),
    do: paths |> Enum.flat_map(&unproven(&1, entries, opts)) |> report(branch)

  @doc """
  The values of each loop around a test in an ExUnit file's source, each with
  the names of the tests it generates. Source that does not parse has none.
  """
  @spec values(String.t()) :: [{[String.t()], String.t()}]
  def values(source) do
    case Code.string_to_quoted(source, emit_warnings: false) do
      {:ok, ast} -> ast |> loops() |> Enum.flat_map(&loop_values/1) |> Enum.uniq()
      {:error, _reason} -> []
    end
  end

  # A `for` inside a test is one test's own code, so the walk stops at a test.
  defp loops({:test, _meta, args}) when is_list(args), do: []

  defp loops({:for, _meta, args}) when is_list(args), do: [args | loops(args)]
  defp loops({form, _meta, args}), do: loops(form) ++ loops(args)
  defp loops({left, right}), do: loops(left) ++ loops(right)
  defp loops(list) when is_list(list), do: Enum.flat_map(list, &loops/1)
  defp loops(_literal), do: []

  defp loop_values(args) do
    case test_names(args) do
      [] -> []
      names -> for {:<-, _, [_, list]} <- args, value <- strings(list), do: {names, value}
    end
  end

  defp test_names(args) do
    {_ast, names} =
      Macro.prewalk(args, [], fn
        {:test, _, [name | _]} = node, names -> {node, [Macro.to_string(name) | names]}
        node, names -> {node, names}
      end)

    Enum.reverse(names)
  end

  defp strings(list) when is_list(list), do: Enum.filter(list, &is_binary/1)
  defp strings(_expression), do: []

  defp unproven(path, entries, opts) do
    rows =
      for %{"test" => test} = entry <- entries, proven?(entry), row <- row(test, path), do: row

    for {_names, value} <- added(path, opts), not Enum.any?(rows, &names?(&1, value)) do
      "#{path}: #{inspect(value)}"
    end
  end

  defp added(path, opts) do
    now = opts |> Ios.root() |> Path.join(path) |> File.read!() |> values()
    now -- (path |> before(opts) |> values())
  end

  # A file the base does not have is new, and so is each of its values.
  defp before(path, opts) do
    case git(["show", "#{opts[:base] || "main"}:#{path}"], opts) do
      {source, 0} -> source
      {_output, _status} -> ""
    end
  end

  defp proven?(%{"not_broken_reason" => reason}) when is_binary(reason), do: true

  defp proven?(entry),
    do: entry["failed_when_broken"] == true and entry["passes_when_restored"] == true

  defp row(test, path) do
    case Regex.run(~r/\A(.+?):\d+\[(.*)\]\z/s, test) do
      [_, ^path, row] -> [row]
      _other -> []
    end
  end

  # The row is the value, or the test's whole name with the value in it.
  defp names?(row, value), do: row == value or row =~ ~r/(?<!\w)#{Regex.escape(value)}(?!\w)/

  defp entries(root, branch) do
    with {:ok, json} <- root |> Path.join(".stride/.break-it-#{branch}.json") |> File.read(),
         {:ok, entries} when is_list(entries) <- JSON.decode(json) do
      {:ok, Enum.filter(entries, &names_a_test?/1)}
    else
      _no_record -> :none
    end
  end

  defp names_a_test?(%{"test" => test}), do: is_binary(test)
  defp names_a_test?(_entry), do: false

  defp changed_tests(opts) do
    diff = ["diff", "--name-only", "--no-renames", "--diff-filter=d", opts[:base] || "main", "--"]
    untracked = ["ls-files", "--others", "--exclude-standard", "--"]

    with {changed, 0} <- git(diff ++ @dirs, opts),
         {new, 0} <- git(untracked ++ @dirs, opts) do
      {:ok, test_files(changed <> new)}
    else
      {_output, _status} -> :none
    end
  end

  defp test_files(listing) do
    listing
    |> String.split("\n", trim: true)
    |> Enum.filter(&String.ends_with?(&1, "_test.exs"))
    |> Enum.uniq()
  end

  defp git(args, opts), do: Ios.capture("git", args, Keyword.put(opts, :stderr, :discard))

  defp report([], _branch), do: :ok

  defp report(values, branch) do
    Enum.each(values, &Mix.shell().info([:red, "no break-it: ", &1]))

    Mix.raise(
      "#{length(values)} value(s) added to a `for` around a test have no proven break-it in " <>
        ".stride/.break-it-#{branch}.json. Each value is its own test: break what it checks with " <>
        "break_it.py, naming the test as `<file>:<line>[<value>]`."
    )
  end
end
