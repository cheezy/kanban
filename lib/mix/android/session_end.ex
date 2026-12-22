defmodule Mix.Android.SessionEnd do
  @moduledoc """
  Finds a Kotlin class that wraps a `SignInStore` and passes its `signedIn`
  straight through. A token store that lost its key signs the person out with
  no refused refresh, so no `SessionCleanup` runs, and what the wrapper keeps
  for the session outlives it. `CacheWipingSignInStore` wipes there (W2834);
  the push store did not, which cost W2854 a second review.

  A `// lesson-ok: <reason>` on the line found, or directly above it, keeps it.
  """

  alias Mix.Ios

  @sources [
    "mobile/android/{app,widget}/src/main/**/*.kt",
    "mobile/android/{core,feature}/*/src/main/**/*.kt"
  ]
  @wraps ~r/\bclass\s+\w+.*?\)\s*:\s*[^{]*\bSignInStore\b/s
  @wrapped ~r/\b(\w+)\s*:\s*SignInStore\b/
  @kept ~r{//\s*lesson-ok:\s*\S}

  @doc """
  Raises `Mix.Error` naming each class to fix. It reads every main source file
  under `opts[:root]`, since so few of them wrap the store.
  """
  @spec check!(keyword()) :: :ok
  def check!(opts) do
    root = Ios.root(opts)

    @sources
    |> Enum.map(&Path.join(root, &1))
    |> Enum.flat_map(&Path.wildcard/1)
    |> Enum.flat_map(&found(&1, root))
    |> report()
  end

  @doc "The lines of a Kotlin file where a wrapper passes `signedIn` through."
  @spec passed_through(String.t()) :: [pos_integer()]
  def passed_through(source) do
    if source =~ @wraps do
      @wrapped
      |> Regex.scan(source, capture: :all_but_first)
      |> Enum.uniq()
      |> Enum.flat_map(fn [name] -> lines(source, name) end)
      |> Enum.reject(&kept?(source, &1))
    else
      []
    end
  end

  # The match ends on the line that passes the flow on, which is the one to name.
  defp lines(source, name) do
    for pattern <- patterns(source, name),
        [{start, length}] <- Regex.scan(pattern, source, return: :index) do
      source |> binary_part(0, start + length) |> String.split("\n") |> length()
    end
  end

  # Delegation passes `signedIn` through only while the class does not override it.
  defp patterns(source, name) do
    if source =~ ~r/\boverride\s+val\s+signedIn\b/,
      do: [
        ~r/\boverride\s+val\s+signedIn\b[^=]*?(?:=|\breturn\b)\s*#{name}\.signedIn\b(?!\s*\.)/
      ],
      else: [~r/\bSignInStore\s+by\s+#{name}\b/]
  end

  defp kept?(source, line) do
    source
    |> String.split("\n")
    |> Enum.slice(max(line - 2, 0)..(line - 1))
    |> Enum.any?(&(&1 =~ @kept))
  end

  defp found(path, root) do
    for line <- path |> File.read!() |> passed_through(),
        do: "#{Path.relative_to(path, root)}:#{line}"
  end

  defp report([]), do: :ok

  defp report(places) do
    Enum.each(places, &Mix.shell().info([:red, "session end: ", &1]))

    Mix.raise(
      "#{length(places)} class(es) wrap SignInStore and pass signedIn straight through. React to " <>
        "signed out as CacheWipingSignInStore does (`store.signedIn.onEach { … }`): a token store " <>
        "that lost its key signs out with no refused refresh, so no SessionCleanup runs. Wipe or " <>
        "forget there what the class keeps for the session, and test signedIn as false and as true. " <>
        "Keep a class that holds nothing with a `// lesson-ok: <reason>` comment."
    )
  end
end
