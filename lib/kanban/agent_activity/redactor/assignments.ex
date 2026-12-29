defmodule Kanban.AgentActivity.Redactor.Assignments do
  @moduledoc """
  Replaces the value of a secret `KEY=value` inside one word of a shell
  command, as `Kanban.AgentActivity.Redactor.CommandFlags` splits it: quotes and
  escaped characters are part of the word, so the value is replaced whole.
  """

  alias Kanban.AgentActivity.Redactor.Values

  # `--env=API_KEY=`: whole `KEY=` words, one after another.
  @chain ~r/(?<![A-Za-z0-9_-])(?:[A-Za-z0-9_-]++=)++/
  @secret_word ~r/token|secret|passw(?:or)?d|passphrase|api[_-]?key|access[_-]?key|private[_-]?key|(?<!com|by)pass=|credentials?=|(?<!\A)(?<!=)(?<!\Aold)(?<!=old)pwd=/i

  @closing %{
    "\"" => ~r/(?<!\\)"/,
    "'" => ~r/'/,
    "\\\"" => ~r/(?<!\\)\\"/,
    "\\'" => ~r/(?<!\\)\\'/
  }

  # An option that starts a quoted `KEY=value`: `--env="DB_PASS=two words"`.
  @quoted_option ~r/\A(?:--?[^"'= ]++=)?\\?["']--?[A-Za-z0-9_-]++=|\A--?[^"'= ]++=\\?["'][A-Za-z0-9_-]++=/
  @quoted_key ~r/\A\\?["'][A-Za-z0-9_-]++=/

  @doc """
  Splits a chain of `KEY=` after its first secret-looking key, or returns nil
  when no key looks secret.

      iex> Kanban.AgentActivity.Redactor.Assignments.split_chain("--env=API_KEY=A=")
      {"--env=API_KEY=", "A="}

      iex> Kanban.AgentActivity.Redactor.Assignments.split_chain("PWD=")
      nil
  """
  @spec split_chain(String.t()) :: {String.t(), String.t()} | nil
  def split_chain(chain) do
    with [{start, length}] <- Regex.run(@secret_word, chain, return: :index) do
      from = start + length - 1
      {equals, 1} = :binary.match(chain, "=", scope: {from, byte_size(chain) - from})
      split_at(chain, equals + 1)
    end
  end

  @doc """
  Returns the word with its secret value replaced by the marker of `kind`, nil
  when there is none, or `:command` when the key is inside a quoted string with
  spaces, which reads as a command of its own.

  `option_value?` says that the word follows a flag, so that a quoted
  `'DB_PASS=two words'` is one assignment and not a command.

      iex> Kanban.AgentActivity.Redactor.Assignments.redact(~s(X="DB_PASS=a"), false, :secret_assignment)
      ~s(X="DB_PASS=[redacted: secret_assignment]")

      iex> Kanban.AgentActivity.Redactor.Assignments.redact("'DB_PASS=a run'", false, :secret_assignment)
      :command
  """
  @spec redact(String.t(), boolean(), atom()) :: String.t() | :command | nil
  def redact(word, option_value?, kind) do
    with {before, rest} <- secret_key(word) do
      mark = open_quote(before)

      if mark != nil and Values.spaced?(rest) and not whole?(word, before, option_value?),
        do: :command,
        else: replace(before, rest, mark, kind)
    end
  end

  # The word up to and including its first secret key, and what follows.
  defp secret_key(word) do
    @chain
    |> Regex.scan(word, return: :index)
    |> Enum.find_value(fn [{start, length}] ->
      with {key, _rest} <- word |> binary_part(start, length) |> split_chain(),
           do: split_at(word, start + byte_size(key))
    end)
  end

  defp whole?(word, before, option_value?) do
    pattern = if option_value?, do: [@quoted_option, @quoted_key], else: [@quoted_option]

    # The key must be the first thing in the quotes.
    not Values.spaced?(before) and Enum.any?(pattern, &Regex.match?(&1, word))
  end

  defp replace(before, rest, mark, kind) do
    {value, tail} = split_value(rest, mark)
    if Values.secret?(value), do: before <> Values.marker(kind) <> tail
  end

  # A value inside quotes runs to the closing one, any other to the word's end.
  defp split_value(rest, mark) do
    with {:ok, closing} <- Map.fetch(@closing, mark),
         [{start, _length}] <- Regex.run(closing, rest, return: :index) do
      split_at(rest, start)
    else
      _to_the_end -> {rest, ""}
    end
  end

  # The quote mark still open at the end of `text`, or nil.
  defp open_quote(text) do
    ~r/\\*+["']/
    |> Regex.scan(text)
    |> Enum.reduce(nil, fn
      [mark], nil -> mark
      [mark], mark -> nil
      _other, open -> open
    end)
  end

  defp split_at(text, size) do
    <<first::binary-size(^size), rest::binary>> = text
    {first, rest}
  end
end
