defmodule Kanban.AgentActivity.Redactor.Values do
  @moduledoc """
  What the steps of `Kanban.AgentActivity.Redactor` share: the marker that
  replaces a secret, and whether a value is worth replacing.
  """

  @whole_marker ~r/\A\[redacted: [a-z_]+\]\z/

  # Words that follow a label or a flag in a sentence, or stand for "no value".
  @plain_words ~w(null nil none true false required missing invalid incorrect
    expired unset empty not is was are and or for flag option argument)

  @doc """
  The text that replaces a secret of `kind`.

      iex> Kanban.AgentActivity.Redactor.Values.marker(:github)
      "[redacted: github]"
  """
  @spec marker(atom()) :: String.t()
  def marker(kind), do: "[redacted: #{kind}]"

  @doc """
  True when `value`, without the quotes around it, may be a secret: it is not
  empty, not already a marker, and not a word such as `required` that only
  talks about one.

      iex> Kanban.AgentActivity.Redactor.Values.secret?("hunter2")
      true

      iex> Kanban.AgentActivity.Redactor.Values.secret?("missing")
      false
  """
  @spec secret?(String.t()) :: boolean()
  def secret?(value) do
    bare = value |> unquoted() |> String.trim()

    bare not in ["", "$"] and not Regex.match?(@whole_marker, bare) and
      not plain_word?(bare)
  end

  @doc """
  True when `text` holds a space, a tab or a line break, outside a marker.

      iex> Kanban.AgentActivity.Redactor.Values.spaced?("a b")
      true

      iex> Kanban.AgentActivity.Redactor.Values.spaced?("[redacted: github]")
      false
  """
  @spec spaced?(String.t()) :: boolean()
  def spaced?(text) do
    ~r/\[redacted: [a-z_]+\]/
    |> Regex.replace(text, "")
    |> String.contains?([" ", "\t", "\n"])
  end

  @doc """
  `value` without the quotes and backslashes around it.

      iex> Kanban.AgentActivity.Redactor.Values.unquoted(~s('two words'))
      "two words"
  """
  @spec unquoted(String.t()) :: String.t()
  def unquoted(value) do
    value
    |> String.trim_leading("\\")
    |> String.trim("\"")
    |> String.trim("'")
    |> String.trim_trailing("\\")
  end

  @doc """
  True for a user name that looks like a token: 16 characters or more with a
  digit among them.

      iex> Kanban.AgentActivity.Redactor.Values.token_like?("git")
      false
  """
  @spec token_like?(String.t()) :: boolean()
  def token_like?(user), do: byte_size(user) >= 16 and Regex.match?(~r/[0-9]/, user)

  defp plain_word?(bare) when byte_size(bare) > 12, do: false

  defp plain_word?(bare),
    do: bare |> String.downcase() |> String.trim_trailing(".") |> then(&(&1 in @plain_words))
end
