defmodule Kanban.Imports.FileName do
  @moduledoc """
  One spelling for every way of writing a file's name, so a name in a Jira
  comment can be compared with the name of an attachment
  (`Kanban.Imports.Sources.JiraCloud.Normalize.Files` and
  `Kanban.Imports.HiddenFiles`). The result is only for comparing: never show
  or store it as the name.
  """

  @doc """
  `name` folded: Unicode composition, any kind of space, dash or quote,
  invisible characters and letter case do not matter. nil for a value with
  nothing left, or that is not text.

  Case is folded by way of capitals, since lowercase alone keeps apart
  letters that differ only by case: a Greek sigma at the end of a word, `ß`
  and `SS`, and the dotted capital `İ` and `i`.
  """
  @spec fold(term()) :: String.t() | nil
  def fold(name) when is_binary(name) do
    folded =
      name
      |> String.replace_invalid("")
      |> String.replace(<<0>>, "")
      |> plain_letters()
      |> plain_marks()
      |> String.replace(~r/[\s\p{Z}]+/u, " ")
      |> String.trim()
      |> one_case()

    if folded == "", do: nil, else: folded
  end

  def fold(_name), do: nil

  # \p{Cf} are the invisible characters, such as a zero-width space, and
  # U+FE00 to U+FE0F choose how the one before is drawn. They go first: one
  # inside a letter and its accent would keep the two from being composed.
  defp plain_letters(name) do
    name
    |> String.replace(~r/[\p{Cf}\x{FE00}-\x{FE0F}]+/u, "")
    |> String.normalize(:nfkc)
  end

  # An editor turns typed quotes into curly ones, and two dashes into one.
  defp plain_marks(name) do
    name
    |> String.replace(~r/[\x{2018}-\x{201B}]/u, "'")
    |> String.replace(~r/[\x{201C}-\x{201F}]/u, "\"")
    |> String.replace(~r/[\p{Pd}\x{2212}]+/u, "-")
  end

  # Lowercase first for the capital ẞ, which has no other capital form. The
  # round trip can take a letter and its accent apart, and leaves İ as an i
  # with a dot of its own.
  defp one_case(name) do
    name
    |> String.downcase()
    |> String.upcase()
    |> String.downcase()
    |> String.normalize(:nfkc)
    |> String.replace("i\u0307", "i")
  end
end
