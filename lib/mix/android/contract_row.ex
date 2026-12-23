defmodule Mix.Android.ContractRow do
  @moduledoc """
  Finds a branch that adds code which stores or serializes data while its
  task's behaviour matrix waives the "Contract / serialization" row. The row is
  written before the code, so a waiver such as "Fixtures cover serialisation"
  can be wrong by the time of the review, and what is written then has no test
  that reads it back.

  Such code is a `@Serializable` or `@Entity` class, a JSON encode or decode, a
  DataStore write or a value set in a `SavedStateHandle`. A
  `// lesson-ok: <reason>` on the line, or directly above it, leaves it out.
  """

  alias Mix.Android.BehaviourMatrix
  alias Mix.Ios

  @production ~r{^mobile/android/.+/src/main/.+\.kt$}
  @stores [
    ~r/@(?:Serializable|Entity)\b/,
    ~r/\b(?:encodeToString|decodeFromString|encodeToStream|decodeFromStream)\s*[(<]/,
    ~r/\bupdateData\s*[({]/,
    ~r/\b(?:saved|savedState|savedStateHandle|handle)\[[^\]]+\]\s*=(?!=)/
  ]
  @comment ~r{^\s*(?://|/\*|\*)}
  @kept ~r{//\s*lesson-ok:\s*\S}

  @doc """
  Raises `Mix.Error` naming each such line the branch adds. Takes the options
  of `Mix.Lessons.check!/2`; without a task file or git there is nothing to
  check.
  """
  @spec check!(keyword()) :: :ok
  def check!(opts) do
    with {:ok, branch} <- BehaviourMatrix.branch(opts),
         {:ok, rows} <- opts |> Ios.root() |> BehaviourMatrix.rows(branch),
         true <- waived?(rows) do
      opts |> added() |> Enum.flat_map(&stored(&1, opts)) |> report(branch)
    else
      _nothing_to_check -> :ok
    end
  end

  @doc "Whether the matrix has a contract row and every one it has is waived."
  @spec waived?([map()]) :: boolean()
  def waived?(rows) do
    contract = Enum.filter(rows, &(to_string(&1["category"]) =~ ~r/^contract/i))
    contract != [] and Enum.all?(contract, &(&1["status"] == "not_applicable"))
  end

  @doc """
  The numbers of the lines in a Kotlin source that store or serialize data,
  among `added`: the lines the branch adds, or `:all` for a new file.
  """
  @spec stores(String.t(), [pos_integer()] | :all) :: [pos_integer()]
  def stores(source, added) do
    lines = String.split(source, "\n")

    for {{line, above}, n} <- lines |> Enum.zip(["" | lines]) |> Enum.with_index(1),
        added == :all or n in added,
        stores?(line),
        not (line =~ @kept or above =~ @kept),
        do: n
  end

  defp stores?(line), do: not (line =~ @comment) and Enum.any?(@stores, &(line =~ &1))

  defp added(opts) do
    diff =
      git(["diff", "-U0", "--no-renames", opts[:base] || "main", "--", "mobile/android"], opts)

    untracked = git(["ls-files", "--others", "--exclude-standard", "--", "mobile/android"], opts)
    new = untracked |> String.split("\n", trim: true) |> Map.new(&{&1, :all})

    diff
    |> Mix.Lessons.added_lines()
    |> Map.merge(new)
    |> Enum.filter(&(elem(&1, 0) =~ @production))
  end

  defp stored({path, added}, opts) do
    case opts |> Ios.root() |> Path.join(path) |> File.read() do
      {:ok, source} -> source |> stores(added) |> Enum.map(&"#{path}:#{&1}")
      {:error, _gone} -> []
    end
  end

  # A folder with no `main` to compare with has no branch to check.
  defp git(args, opts) do
    case Ios.capture("git", args, Keyword.put(opts, :stderr, :discard)) do
      {output, 0} -> output
      {_output, _status} -> ""
    end
  end

  defp report([], _branch), do: :ok

  defp report(places, branch) do
    Enum.each(places, &Mix.shell().info([:red, "contract row: ", &1]))

    Mix.raise(
      "#{length(places)} line(s) store or serialize data, and the behaviour test matrix of " <>
        "#{branch} says its contract row is not applicable. Test that what is written reads back, " <>
        "name that test in the row, PATCH the task's behaviour_test_matrix and copy the server's " <>
        "rows into .stride/.task-#{branch}.json; or leave a line out with a " <>
        "`// lesson-ok: <reason>` comment above it."
    )
  end
end
