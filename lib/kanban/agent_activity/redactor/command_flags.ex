defmodule Kanban.AgentActivity.Redactor.CommandFlags do
  @moduledoc """
  Replaces the secrets a shell command passes as arguments of their own:

    * the value after a flag whose name ends in a secret word, such as
      `--password hunter2` or `-passin pass:hunter2`;
    * the value of a short password flag, only for the tools that have one,
      since `-p` is a port or a path for many others: `mysql -phunter2`,
      `sshpass -p hunter2`, `docker login -p hunter2`;
    * the password in the `user:password` option of curl and HTTPie;
    * the value of a secret `KEY=value`
      (`Kanban.AgentActivity.Redactor.Assignments`).

  The text is read word by word, as a shell would split it, so a quoted value
  is replaced whole. A quoted word with spaces in it, such as the command of
  `bash -c "..."`, is read the same way. Each piece of the text is matched on
  its own, which keeps the work in step with the length of the text.
  """

  alias Kanban.AgentActivity.Redactor.Assignments
  alias Kanban.AgentActivity.Redactor.Values

  @flag_kind :password_flag
  @user_kind :user_option
  @assignment_kind :secret_assignment

  # A marker, a string in escaped quotes, a quoted string (its closing quote
  # optional), an escaped character, the `$(...)` of a `KEY=$(...)`, plain
  # characters, a separator, or a gap. Only spaces, tabs and line breaks are gaps.
  @pieces ~r/\[redacted: [a-z_]+\]|\\"[^\\]*+(?:\\(?!")[^\\]*+)*+(?:\\")?|"[^"\\]*+(?:\\.[^"\\]*+)*+"?|'[^']*+'?|\\.|(?<==)\$\([^()]*+\)|[^ \t\n"'\\;|&()`\[$]++|[;|&()`\n]|[ \t]++|[\\\[$]/s

  @separators [";", "|", "&", "(", ")", "`", "\n"]

  @secret_flag ~r/\A--?+[a-z0-9_-]*(?:passw(?:or)?d|passphrase|passcode|passin|passout|(?<!com|by)pass|pwd|token|secret|(?:api|access|secret)[_-]?key)\z/i
  # Flags of the same shape that ask for, show or change a secret, or name a
  # token of a text model.
  @no_secret_flag ~r/\A--?(?:no|ask|prompt|show|print|list|rotate|revoke|reset|generate|change|require|use|eos|bos|pad|unk|sep|stop)-/i
  # A command in quotes follows these: `bash -c "..."`.
  @command_flag ~r/\A(?:-[a-z]*c|--command)\z/

  # The value of `docker build --secret id=npm,src=.npmrc` names a file.
  @secret_reference ~r/\A(?:id|type|src|source)=/

  @curl_user ~r/\A(--(?:proxy-)?user=|-[sSkLvifgGIjnNOqRaB0-46#]*[uU])(.*)\z/s
  @httpie_user ~r/\A(--auth=|-a)(.*)\z/s
  @user_flags ~w(--user --proxy-user --auth)

  @attached ~w(mysql mysqldump mysqladmin mysqlimport mysqlcheck mariadb mariadb-dump
    mariadb-admin 7z 7za 7zz)
  @logins ~w(docker podman nerdctl helm az oras buildah skopeo)

  # What follows `-p` in `docker run -p 27017:27017 mongo`.
  @port_mapping ~r/\A[0-9.:]*:[0-9]+(?:\/[a-z]+)?\z/

  # tool => {the start of its password flag, when the flag holds a password}
  @password_tools %{
    "sshpass" => {"-p", :always},
    "mongo" => {"-p", :always},
    "mongosh" => {"-p", :always},
    "mongodump" => {"-p", :always},
    "mongorestore" => {"-p", :always},
    "redis-cli" => {"-a", :always},
    "ldapsearch" => {"-w", :always},
    "ldapmodify" => {"-w", :always},
    "ldapadd" => {"-w", :always},
    "ldapwhoami" => {"-w", :always},
    "zip" => {"-P", :always},
    "unzip" => {"-P", :always},
    "sqlcmd" => {"-P", :always}
  }
  @tools @password_tools
         |> Map.merge(Map.new(@attached, &{&1, {"-p", :attached}}))
         |> Map.merge(Map.new(@logins, &{&1, {"-p", :after_login}}))
         |> Map.merge(%{"curl" => :curl, "http" => :httpie, "https" => :httpie, "xh" => :httpie})

  # A flag in quotes: `mysql "-psecret"`.
  @quoted_flag ~r/\A(\\?["'])(-(?:(?!\1).)*+)\1\z/s

  @up_to_quote ~r/\A(?:[^"'\\]|\\[^"'])*+(\\?["'])/s

  # How many quotes inside quotes are read as commands.
  @depth 5

  @start %{
    tool: nil,
    login?: false,
    pending: nil,
    after_flag?: false,
    after_command_flag?: false,
    container?: false
  }

  @doc "The kinds `redact/1` can report."
  @spec kinds() :: [atom()]
  def kinds, do: [@flag_kind, @user_kind]

  @doc """
  Returns `{clean_text, kinds}`.

      iex> Kanban.AgentActivity.Redactor.CommandFlags.redact("deploy --password hunter2 now")
      {"deploy --password [redacted: password_flag] now", [:password_flag]}

      iex> Kanban.AgentActivity.Redactor.CommandFlags.redact("docker run -p 80:80 web")
      {"docker run -p 80:80 web", []}
  """
  @spec redact(String.t()) :: {String.t(), [atom()]}
  def redact(text) do
    {clean, kinds} = walk(text, @start, @depth)
    {clean, Enum.filter([@assignment_kind | kinds()], &(&1 in kinds))}
  end

  defp walk(text, state, depth) do
    {out, kinds, _state} =
      @pieces
      |> Regex.scan(text)
      |> words([], [])
      |> Enum.reduce({[], [], state}, &step(&1, &2, depth))

    {out |> Enum.reverse() |> IO.iodata_to_binary(), kinds}
  end

  # Joins the pieces between two gaps or separators into one word.
  defp words([], word, acc), do: word |> close(acc) |> Enum.reverse()

  # A backslash before a line break joins the two parts of a word, and is a gap
  # next to one.
  defp words([["\\\n"], [next] | rest], [_piece | _word] = word, acc) do
    if piece_type(next) == :word,
      do: words([[next] | rest], ["\\\n" | word], acc),
      else: words([[next] | rest], [], [{:gap, "\\\n"} | close(word, acc)])
  end

  defp words([[piece] | rest], word, acc) do
    case piece_type(piece) do
      :word -> words(rest, [piece | word], acc)
      type -> words(rest, [], [{type, piece} | close(word, acc)])
    end
  end

  defp piece_type(piece) when piece in @separators, do: :separator
  defp piece_type("\\\n"), do: :gap
  defp piece_type(piece), do: if(String.trim(piece, " ") in ["", "\t"], do: :gap, else: :word)

  defp close([], acc), do: acc

  defp close(word, acc),
    do: [{:word, word |> Enum.reverse() |> IO.iodata_to_binary()} | acc]

  defp step({:separator, text}, {out, kinds, _state}, _depth), do: {[text | out], kinds, @start}
  defp step({:gap, text}, {out, kinds, state}, _depth), do: {[text | out], kinds, state}

  defp step({:word, word}, {out, kinds, state}, depth) do
    {clean, found, state} = word(word, state, depth)

    flags = %{
      after_flag?: String.starts_with?(word, "-"),
      after_command_flag?: Regex.match?(@command_flag, word)
    }

    {[clean | out], found ++ kinds, Map.merge(state, flags)}
  end

  # A word after a flag that takes a secret is that secret, unless it is the
  # next flag.
  defp word("-" <> _rest = word, %{pending: pending} = state, depth) when pending != nil,
    do: word(word, %{state | pending: nil}, depth)

  defp word(word, %{pending: :password} = state, _depth) do
    {clean, kinds} = password(word)
    {clean, kinds, %{state | pending: nil}}
  end

  defp word(word, %{pending: :user} = state, _depth) do
    {clean, kinds} = user_password(word)
    {clean, kinds, %{state | pending: nil}}
  end

  # `-pass 1` is a pass number for ffmpeg, and a password for openssl.
  defp word(word, %{pending: :pass_option} = state, depth) do
    if Regex.match?(~r/\A[0-9]\z/, word),
      do: {word, [], %{state | pending: nil}},
      else: word(word, %{state | pending: :password}, depth)
  end

  defp word(word, state, depth) do
    option_value? = state.after_flag? and not state.after_command_flag?

    case Assignments.redact(word, option_value?, @assignment_kind) do
      nil -> unassigned(word, state, depth)
      :command when depth > 0 -> nested(word, state, depth)
      :command -> {word, [], state}
      clean -> {clean, [@assignment_kind], state}
    end
  end

  defp unassigned("-" <> _rest = word, state, depth), do: flag_or_command(word, state, depth)

  defp unassigned(word, state, depth) do
    case Regex.run(@quoted_flag, word) do
      [_whole, mark, flag] ->
        {clean, kinds, state} = flag_or_command(flag, state, depth)
        {mark <> clean <> mark, kinds, state}

      nil ->
        if depth > 0 and spaced_quote?(word),
          do: nested(word, state, depth),
          else: {word, [], tool(word, state)}
    end
  end

  defp flag_or_command(word, state, depth) do
    case flag(word, state) do
      {^word, [], ^state} when depth > 0 ->
        if spaced_quote?(word), do: nested(word, state, depth), else: {word, [], state}

      result ->
        result
    end
  end

  defp flag("-pass", state), do: {"-pass", [], %{state | pending: :pass_option}}

  defp flag(flag, state) do
    if Regex.match?(@secret_flag, flag) and not Regex.match?(@no_secret_flag, flag),
      do: {flag, [], %{state | pending: :password}},
      else: tool_flag(@tools[state.tool], flag, state)
  end

  defp spaced_quote?(word), do: String.contains?(word, ["\"", "'"]) and Values.spaced?(word)

  defp tool(word, state) when byte_size(word) > 200, do: state

  # `docker exec mysql ls`: the word after exec or run names a container.
  defp tool(_word, %{container?: true} = state), do: %{state | container?: false}

  defp tool(word, state) do
    name = word |> String.replace("\\\n", "") |> Values.unquoted() |> Path.basename()

    cond do
      state.tool in @logins and name in ~w(exec run create) -> %{state | container?: true}
      name == "login" -> %{state | login?: true}
      is_map_key(@tools, name) -> %{state | tool: name, login?: false}
      # sshpass runs the command that follows it, whose `-p` is its own.
      state.tool == "sshpass" -> %{state | tool: nil}
      true -> state
    end
  end

  # A quoted word with spaces is read as a command of its own, without the
  # quote that opens it and the one that closes it.
  defp nested(word, state, depth) do
    [head, mark] = Regex.run(@up_to_quote, word)
    {inner, tail} = word |> String.replace_prefix(head, "") |> split_tail(mark)
    {clean, kinds} = walk(inner, %{state | pending: nil}, depth - 1)

    {head <> clean <> tail, kinds, state}
  end

  defp split_tail(rest, mark) do
    if String.ends_with?(rest, mark),
      do: {binary_part(rest, 0, byte_size(rest) - byte_size(mark)), mark},
      else: {rest, ""}
  end

  defp tool_flag(:curl, flag, state), do: user_flag(@curl_user, flag, state)
  defp tool_flag(:httpie, flag, state), do: user_flag(@httpie_user, flag, state)
  defp tool_flag({_short, :after_login}, flag, %{login?: false} = state), do: {flag, [], state}

  defp tool_flag({short, use}, flag, state) do
    case {flag, use} do
      {^short, :attached} ->
        {flag, [], state}

      {^short, _use} ->
        {flag, [], %{state | pending: :password}}

      _flag ->
        {clean, kinds} = attached_password(flag, short)
        {clean, kinds, state}
    end
  end

  defp tool_flag(nil, flag, state), do: {flag, [], state}

  defp attached_password(flag, short) do
    if String.starts_with?(flag, short) do
      {clean, kinds} = flag |> String.replace_prefix(short, "") |> password()
      {short <> clean, kinds}
    else
      {flag, []}
    end
  end

  defp user_flag(_pattern, flag, state) when flag in @user_flags,
    do: {flag, [], %{state | pending: :user}}

  defp user_flag(pattern, flag, state) do
    case Regex.run(pattern, flag) do
      nil ->
        {flag, [], state}

      [_whole, name, ""] ->
        {name, [], %{state | pending: :user}}

      [_whole, name, value] ->
        {clean, kinds} = user_password(value)
        {name <> clean, kinds, state}
    end
  end

  defp password(value) do
    if Values.secret?(value) and not reference?(Values.unquoted(value)),
      do: {Values.marker(@flag_kind), [@flag_kind]},
      else: {value, []}
  end

  defp reference?(value),
    do: Regex.match?(@secret_reference, value) or Regex.match?(@port_mapping, value)

  # `user:password` keeps its user and its quotes. A user that looks like a
  # token, with nothing after the colon, is the secret itself.
  defp user_password(value) do
    with true <- Values.secret?(value),
         [user, password] <- String.split(value, ":", parts: 2),
         {:ok, kept} <- kept_user(user, password) do
      {requote(value, kept <> Values.marker(@user_kind)), [@user_kind]}
    else
      _no_secret -> {value, []}
    end
  end

  defp requote(value, clean) do
    [opening] = Regex.run(~r/\A\\?["']?/, value)
    closing = if opening != "" and String.ends_with?(value, opening), do: opening, else: ""
    opening <> clean <> closing
  end

  defp kept_user(user, password) do
    name = Values.unquoted(user)

    cond do
      Values.secret?(password) -> {:ok, name <> ":"}
      Values.unquoted(password) == "" and Values.token_like?(name) -> {:ok, ""}
      true -> :error
    end
  end
end
