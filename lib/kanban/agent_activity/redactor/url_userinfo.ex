defmodule Kanban.AgentActivity.Redactor.UrlUserinfo do
  @moduledoc """
  Replaces the user and password of a URL, whatever the password's length, and
  a token given as the URL's user. The scheme and the host stay readable.

  It is looser than the `url_userinfo` shape of `Kanban.Tasks.CredentialShapes`,
  which other callers reject text with.
  """

  alias Kanban.AgentActivity.Redactor.Values

  # A URL up to whitespace or a quote is one match that starts at a word, so the
  # next search starts after it and the text is read once.
  @urls ~r/(?<![A-Za-z0-9+.-])[A-Za-z0-9+.-]*+:\/\/[^\s"']++/
  @database_schemes ~w(postgres postgresql mysql mariadb mongodb mongodb+srv redis rediss amqp amqps ecto)
  @port ~r/\A[0-9]{1,5}\z/

  @doc """
  Returns `text` with the user part of its URLs replaced.

      iex> Kanban.AgentActivity.Redactor.UrlUserinfo.redact("psql postgres://app:pw@db/kanban")
      "psql postgres://[redacted: url_userinfo]@db/kanban"

      iex> Kanban.AgentActivity.Redactor.UrlUserinfo.redact("git clone ssh://git@example.test/a.git")
      "git clone ssh://git@example.test/a.git"
  """
  @spec redact(String.t()) :: String.t()
  def redact(text), do: Regex.replace(@urls, text, &redact_run/1)

  # One run can hold several URLs, as in `a://x,b://y`.
  defp redact_run(run) do
    [first | rest] = parts = String.split(run, "://")

    clean =
      parts
      |> Enum.zip(rest)
      |> Enum.map(fn {before, url} -> ["://", redact_url(url, database?(before))] end)

    IO.iodata_to_binary([first | clean])
  end

  defp database?(before), do: String.ends_with?(before, @database_schemes)

  defp redact_url(rest, database?) do
    authority = rest |> String.split(["/", "?", "#"], parts: 2) |> hd()

    case userinfo_size(rest, authority, database?) do
      nil ->
        rest

      size ->
        Values.marker(:url_userinfo) <> binary_part(rest, size, byte_size(rest) - size)
    end
  end

  # The size of the secret user part, or nil. The user part ends at the last
  # `@` of the authority. An authority with a colon but no `@` is a host and
  # its port, or a password that holds a slash and runs on to the next `@`.
  defp userinfo_size(rest, authority, database?) do
    case {:binary.matches(authority, "@"), String.split(authority, ":", parts: 2)} do
      {[], [_host]} ->
        nil

      {[], [_user, password]} ->
        slashed_password_size(rest, port?(authority, password, database?))

      {ats, _parts} ->
        ats |> List.last() |> elem(0) |> secret_size(authority)
    end
  end

  defp secret_size(size, authority) do
    userinfo = binary_part(authority, 0, size)

    case String.split(userinfo, ":", parts: 2) do
      [_user, password] when password != "" -> size
      [user | _empty_password] -> if Values.token_like?(user), do: size
    end
  end

  # Digits after the colon are a port, except in a database URL with an `@`
  # further on: a database name has none, so they start the password.
  defp port?("[" <> _ipv6, _password, _database?), do: true
  defp port?(_authority, password, database?), do: Regex.match?(@port, password) and not database?

  defp slashed_password_size(_rest, true), do: nil

  defp slashed_password_size(rest, false) do
    case :binary.match(rest, "@") do
      {size, _length} -> size
      :nomatch -> nil
    end
  end
end
