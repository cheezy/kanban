defmodule Kanban.AgentActivity.Redactor do
  @moduledoc """
  Cleans an agent's activity reason or failing command before anything stores
  or broadcasts it (`docs/plans/LIVE-AGENT-VIEW-DESIGN.md`, sections 16.1 and
  20), and the output of a goal's `after_goal` hook before it is stored
  (`Kanban.Tasks.AfterGoalAttempt.clean/1`).

  `redact/1` runs these steps, in this order:

    1. **Sanitize.** Invalid UTF-8 bytes are dropped, then ANSI escape
       sequences, every control character except newline and tab, the
       Unicode bidirectional controls, the zero-width characters and the line
       and paragraph separators are removed, so the text cannot spoof how it
       renders or hide a token from its shape. Of a longer text the first
       200,000 bytes are read, up to the last whole word, and nothing is kept
       of one without a space.
    2. **URLs.** The user and password of a URL are replaced
       (`Kanban.AgentActivity.Redactor.UrlUserinfo`); its scheme and host stay.
    3. **Credential shapes.** Every match of a `Kanban.Tasks.CredentialShapes`
       pattern becomes `[redacted: <kind>]`. A `password=`-style match keeps
       its label.
    4. **Quoted secret-looking keys.** A `KEY="value"` whose key looks secret,
       as in step 7, loses its value up to the closing quote.
    5. **Authorization.** The value of an `Authorization` header, and a
       `Bearer` value with a digit in it, is replaced. The header name and
       the scheme before it stay. Outside quotes a value must look like one:
       after a scheme it holds a digit, a capital or an equals sign, and
       without a scheme a digit or an equals sign and six characters. Plain words in quotes
       stay.
    6. **Secret-looking labels.** The value after a colon is replaced as
       `[redacted: secret_label]` when the name before it looks secret:
       `"password": "x"` in JSON, `X-Api-Key: x` in a header, `password: x` in
       text. After a bare `token:` or `secret:` in text the value must hold a
       digit. A word such as `required` stays, and so does a name such as
       `password:reset` or a mount such as `password:/run/secrets/x`.
    7. **Commands.** The text is read as shell words
       (`Kanban.AgentActivity.Redactor.CommandFlags`). Values passed as
       arguments of their own, such as `--password x` and `curl -u user:x`,
       are replaced. A `KEY=value` whose key names a token, secret, password,
       API key, access key or private key, or ends in PASS, PWD or
       CREDENTIALS, keeps its key and loses its value, however short, as
       `[redacted: secret_assignment]`. An `export` prefix is kept too, and so
       are the shell's own `PWD` and `OLDPWD`.
    8. **Secret-looking keys.** The same `KEY=value` rule again, for a value
       the shell words leave, such as a second key in one word.
    9. **Cap.** The result is cut to 200 characters, or to the length
       `redact/2` is given, counted as code points so combining marks cannot
       stretch it, never inside a redaction marker. Redaction always runs
       first: a token cut in half no longer matches its shape and would leak
       its first part.

  Steps 2 and 4 to 8 use loose patterns, which belong here and not in
  `CredentialShapes`: other callers reject text with those shapes.

  It returns `{clean_text, kinds}`, where `kinds` lists each kind redacted,
  once, from a fixed atom set (`kinds/0`). Every step is total: nothing here
  raises on a binary, and nothing falls back to the raw text.

  The Redactor does **not** make text safe to publish: a secret written in a way
  no step knows still comes through. The cap and HEEx escaping when rendered
  still apply, and so does the 30-day retention of activity text (section
  16.2). An `after_goal` output stays with its goal and is never rendered.

  `audit/2` records that a redaction happened, with the task id and the kinds
  only, never the matched text, which would copy the secret into a second
  store.
  """

  alias Kanban.AgentActivity.Redactor.Assignments
  alias Kanban.AgentActivity.Redactor.CommandFlags
  alias Kanban.AgentActivity.Redactor.UrlUserinfo
  alias Kanban.AgentActivity.Redactor.Values
  alias Kanban.AuditLog
  alias Kanban.Tasks.CredentialShapes

  @cap 200
  # The most bytes read, which keeps the work small whatever is sent.
  @limit 200_000
  @secret_kind :secret_assignment
  @label_kind :secret_label
  @authorization_kind :authorization
  @kinds CredentialShapes.kinds() ++
           [@authorization_kind, @secret_kind, @label_kind] ++ CommandFlags.kinds()

  # CSI (`ESC [ ... final`), OSC (`ESC ] ... BEL` or `ESC \`, or to the end of
  # the text), then any other two-byte `ESC x` sequence.
  @escape_sequences ~r/\e(?:\[[0-?]*[ -\/]*[@-~]|\][^\a\e]*(?:\a|\e\\)?|[@-Z\\-_])/u
  # Control characters (C0, DEL, C1) except newline and tab.
  @control_characters ~r/[^\P{Cc}\n\t]/u
  # Bidirectional marks, embeddings, overrides and isolates, the line and
  # paragraph separators, and the characters that render as nothing: soft
  # hyphen, combining grapheme joiner, Mongolian vowel separator, zero-width
  # space and joiners, word joiner, invisible operators, variation selectors,
  # byte-order mark and tag characters.
  @format_controls ~r/[\x{00AD}\x{034F}\x{061C}\x{180E}\x{200B}-\x{200F}\x{2028}-\x{202E}\x{2060}-\x{2064}\x{2066}-\x{2069}\x{FE00}-\x{FE0F}\x{FEFF}\x{E0000}-\x{E007F}]/u

  @assignment_label ~r/\A[^=:]*[=:]\s*["']?/
  # A chain of whole `KEY=` words (`--env=API_KEY=`), then a value: a
  # redaction marker and anything joined to it, a quoted string (its closing
  # quote optional, so an unbalanced quote runs to the end), or an unquoted
  # run up to whitespace, a quote or a shell separator. The value is optional
  # so an empty `PASSWORD=` is seen and kept. Every quantifier is possessive
  # and the chain starts at a word boundary, so a long run of key characters
  # cannot make the regex backtrack into its match limit, where it would
  # report no match and leave the secret in place. The secret words are
  # checked afterwards, over the whole chain.
  # An escaped space is part of an unquoted value.
  @secret_key ~r/(?<![A-Za-z0-9_-])((?:[A-Za-z0-9_-]++=)++)(\[redacted: [a-z_]+\][^ \t\n"'&;|]*+|"(?![ \t\n,;)}\]]|\z)[^"]*+"?|'(?![ \t\n,;)}\]]|\z)[^']*+'?|(?:\\ |[^ \t\n"'&;|])++)?/

  # The same with a quoted value, which runs to its closing quote whatever
  # stands before the key: an apostrophe in `can't run PASSWORD='a b'` would
  # make the shell words start and end in the wrong place. A quote before a gap
  # or a comma closes the text around the key, as in `grep 'PASSWORD=' lib`.
  # It starts at the first key of a chain only, so a long chain is read once.
  @quoted_key ~r/(?<![A-Za-z0-9_=-])((?:[A-Za-z0-9_-]++=)++)("(?![ \t\n,;)}\]]|\z)[^"\\]*+(?:\\.[^"\\]*+)*+"?|'(?![ \t\n,;)}\]]|\z)[^']*+'?)/s

  @schemes ~S"(?:(?:basic|bearer|token|digest|negotiate|apikey)(?:\\?[ \t])++)"
  # A header that starts a quoted string, or a quoted JSON name: the value runs
  # to the closing quote.
  @quoted_authorization ~r/((?:\\?["'])(?:proxy-)?authorization(?:\\?["'])?[ \t]*+[:=][ \t]*+(?:\\?["'])?#{@schemes}?+(?:["']{1,2}(?=[A-Za-z0-9$+\/]))?)([^"'\\\n]++)/i
  # Digest has quoted values of its own, so the rest of the header goes.
  @digest ~r/((["'])(?:proxy-)?authorization:[ \t]*+digest[ \t]++)((?:\\.|(?!\2)[^\\])++)/is
  # Outside quotes the value is one word, and must hold a digit, a capital or
  # an equals sign so that a sentence about authorization stays as it is; with
  # no scheme before it, a digit or an equals sign and six characters. The
  # first 200 characters decide, so a long run is not searched again and again.
  @authorization ~r/(?<![A-Za-z0-9])((?:authorization(?:\\?[ \t])*+[:=](?:\\?[ \t])*+(?:#{@schemes}|(?=[^ \t\n"']{6})(?=[^ \t\n"']{0,200}[0-9=]))|bearer(?:\\?[ \t])++(?=[^ \t\n"']{0,200}[0-9])))(?=[^ \t\n"']{0,200}(?-i:[0-9A-Z=]))([^ \t\n"'\\]++)/i

  # A name that may be secret, quoted or not, a colon, and a value. The name is
  # checked in full afterwards. The value of a quoted name may be on the next
  # line; a quote with a gap after it closes `grep "password:" lib`.
  @label ~r/(?<![A-Za-z0-9_-])(?=[A-Za-z0-9_-]*(?:pass|pwd|token|secret|credential|key))([A-Za-z0-9_-]++)(\\*+["'])?((?(2)[ \t\n]*+:[ \t\n]*+|[ \t]*+:[ \t]*+))(?(2)|(?!\\*+["'](?:[ \t\n]|\z)))(\[redacted: [a-z_]+\]|\\++"[^"\\]*+(?:\\++(?!["\\])[^"\\]*+)*+(?:\\++")?|"[^"\\]*+(?:\\.[^"\\]*+)*+"?|'[^']*+'?|(?:\\ |[^ \t\n"'&;|}\]])++)/is
  @password_label ~r/passw(?:or)?d|passphrase|passcode|(?:\A|[_-])(?:pass|pwd)\z/i
  @token_label ~r/(?:token|secret|credentials?|(?:api|access|private|secret)[_-]?key)\z/i
  @bare_label ~r/\A(?:token|secret|credentials?)\z/i

  @marker ~r/\[redacted: [a-z_]+\]/

  @doc """
  Every kind `redact/1` can report: the `Kanban.Tasks.CredentialShapes` kinds
  in pattern order, then the kinds of the Redactor's own steps.
  """
  @spec kinds() :: [atom()]
  def kinds, do: @kinds

  @doc """
  Redacts `text`, cuts it to `cap` characters (200 unless given) and returns
  `{clean_text, kinds}`. `nil` comes back as `{nil, []}`.

      iex> Kanban.AgentActivity.Redactor.redact("mix credo --strict")
      {"mix credo --strict", []}

      iex> Kanban.AgentActivity.Redactor.redact("GITHUB_TOKEN=abc mix test")
      {"GITHUB_TOKEN=[redacted: secret_assignment] mix test", [:secret_assignment]}
  """
  @spec redact(String.t() | nil, pos_integer()) :: {String.t() | nil, [atom()]}
  def redact(text, cap \\ @cap)

  def redact(nil, _cap), do: {nil, []}

  def redact(text, cap) when is_binary(text) do
    {clean, kinds} =
      Enum.reduce(steps(), {text |> sanitize() |> first_part(), []}, fn step, {text, kinds} ->
        {clean, found} = step.(text)
        {clean, kinds ++ found}
      end)

    {clean |> String.replace_invalid("") |> cap(cap), Enum.uniq(kinds)}
  end

  defp steps, do: strict_steps() ++ loose_steps()

  # These need no guess about where a value ends, so they go first.
  defp strict_steps, do: [&redact_urls/1, &redact_shapes/1, &redact_quoted_keys/1]

  defp loose_steps do
    [
      &redact_authorization/1,
      &redact_labels/1,
      &CommandFlags.redact/1,
      &redact_secret_keys/1
    ]
  end

  @doc """
  Raises one `:agent_activity_credential_redacted` audit event for a call that
  redacted something, and one `[:kanban, :agent_activity, :redacted]`
  telemetry event per kind, with `count` 1.

  The audit event carries the task id and the kinds, comma-separated; neither
  event carries the matched text, the command or the agent name. Kinds
  outside `kinds/0` are dropped, and with no kinds left nothing is emitted.
  Returns `:ok` either way.
  """
  @spec audit(integer() | nil, [atom()]) :: :ok
  def audit(task_id, kinds) when is_list(kinds) do
    kinds
    |> Enum.filter(&(&1 in @kinds))
    |> Enum.uniq()
    |> emit_audit(task_id)
  end

  defp emit_audit([], _task_id), do: :ok

  defp emit_audit(kinds, task_id) do
    AuditLog.event(:agent_activity_credential_redacted,
      task_id: task_id,
      kind: Enum.map_join(kinds, ",", &Atom.to_string/1)
    )

    Enum.each(kinds, fn kind ->
      Kanban.Telemetry.emit([:kanban, :agent_activity, :redacted], %{count: 1}, %{kind: kind})
    end)
  end

  defp sanitize(text) do
    text
    |> String.replace_invalid("")
    |> then(&Regex.replace(@escape_sequences, &1, ""))
    |> then(&Regex.replace(@control_characters, &1, ""))
    |> then(&Regex.replace(@format_controls, &1, ""))
  end

  # Only the first `cap` characters are kept, so a long text is cut first. The last word
  # goes too: half a secret may no longer look like one. Nothing is left of a
  # text without a gap.
  defp first_part(text) when byte_size(text) <= @limit, do: text

  defp first_part(text) do
    part = text |> binary_part(0, @limit) |> String.replace_invalid("")

    case Regex.run(~r/\A.*[ \t\n]/s, part) do
      [whole_words] -> whole_words
      nil -> "…"
    end
  end

  defp redact_urls(text), do: text |> UrlUserinfo.redact() |> changed(text, :url_userinfo)

  defp redact_shapes(text) do
    {clean, kinds} = Enum.reduce(CredentialShapes.named_patterns(), {text, []}, &redact_shape/2)
    {clean, Enum.reverse(kinds)}
  end

  defp redact_shape({kind, pattern}, {text, kinds}) do
    replaced = Regex.replace(pattern, text, &shape_replacement(kind, &1))
    {replaced, add_kind(kinds, kind, replaced != text)}
  end

  defp shape_replacement(:assignment, whole) do
    [label] = Regex.run(@assignment_label, whole)
    label <> Values.marker(:assignment)
  end

  defp shape_replacement(:url_userinfo, _whole), do: "://" <> Values.marker(:url_userinfo) <> "@"
  defp shape_replacement(kind, _whole), do: Values.marker(kind)

  defp redact_authorization(text) do
    {digest, _kinds} = redact_digest(text)

    [@quoted_authorization, @authorization]
    |> Enum.reduce(
      digest,
      &Regex.replace(&1, &2, fn whole, name, value ->
        if Values.secret?(value) and not marked_key?(value) and not sentence?(name, value),
          do: name <> Values.marker(@authorization_kind),
          else: whole
      end)
    )
    |> changed(text, @authorization_kind)
  end

  # `KEY=[redacted: ...]`, up to the marker's space, from an earlier step.
  defp marked_key?(value), do: Regex.match?(~r/\A(?:[A-Za-z0-9_-]++=)++\[redacted:\z/, value)

  # `"authorization: add role checks"`: plain words with no scheme before them.
  defp sentence?(name, value),
    do:
      Regex.match?(~r/[:=][ \t]*+\z/, name) and Regex.match?(~r/\A[a-z]++(?: [a-z]++)++\z/, value)

  defp redact_digest(text) do
    @digest
    |> Regex.replace(text, fn whole, name, _mark, value ->
      if Values.secret?(value), do: name <> Values.marker(@authorization_kind), else: whole
    end)
    |> changed(text, @authorization_kind)
  end

  defp redact_quoted_keys(text) do
    @quoted_key
    |> Regex.replace(text, &secret_key_replacement/3)
    |> changed(text, @secret_kind)
  end

  defp redact_secret_keys(text) do
    @secret_key
    |> Regex.replace(text, &secret_key_replacement/3)
    |> changed(text, @secret_kind)
  end

  defp redact_labels(text) do
    @label
    |> Regex.replace(text, &label_replacement/5)
    |> changed(text, @label_kind)
  end

  defp label_replacement(whole, name, quote_mark, colon, value) do
    if Values.secret?(value) and secret_label?(name, quote_mark, value) and
         not marked_key?(value) and not task_name?(colon, value),
       do: name <> quote_mark <> colon <> requote(value),
       else: whole
  end

  defp secret_label?(name, quote_mark, value) do
    cond do
      Regex.match?(@password_label, name) -> true
      not Regex.match?(@token_label, name) -> false
      quote_mark == "" and Regex.match?(@bare_label, name) -> String.match?(value, ~r/[0-9]/)
      true -> true
    end
  end

  # `npm run password:reset` and `docker run -v db_password:/run/secrets/db`: a
  # plain word or a path joined to the colon.
  defp task_name?(":", "/" <> _path), do: true
  defp task_name?(":", value), do: Regex.match?(~r/\A[a-z][a-z:_-]*+\z/, value)
  defp task_name?(_colon, _value), do: false

  # A quoted value keeps its quotes, so JSON still reads as JSON.
  defp requote(value) do
    [mark] = Regex.run(~r/\A(?:\\*+["'])?/, value)
    closing = if mark != "" and String.ends_with?(value, mark), do: mark, else: ""
    mark <> Values.marker(@label_kind) <> closing
  end

  # The chain is kept up to and including its first secret-looking key;
  # everything after that key, later keys included, is the secret.
  defp secret_key_replacement(whole, chain, value) do
    case Assignments.split_chain(chain) do
      nil -> whole
      {key, rest} -> replace_secret(whole, key, rest <> value)
    end
  end

  defp replace_secret(whole, key, secret) do
    trimmed = secret |> String.trim("\"") |> String.trim("'")

    if trimmed == "" or whole_marker?(trimmed),
      do: whole,
      else: key <> Values.marker(@secret_kind)
  end

  defp add_kind(kinds, kind, true), do: [kind | kinds]
  defp add_kind(kinds, _kind, false), do: kinds

  defp changed(clean, text, kind), do: {clean, add_kind([], kind, clean != text)}

  defp whole_marker?("[redacted: " <> _rest = text),
    do: Regex.match?(~r/\A\[redacted: [a-z_]+\]\z/, text)

  defp whole_marker?(_text), do: false

  defp cap(text, cap) do
    if code_points(text) > cap, do: truncate(text, cap), else: text
  end

  defp truncate(text, cap) do
    {parts, _budget} =
      @marker
      |> Regex.split(text, include_captures: true)
      |> Enum.reduce_while({[], cap}, &take_segment/2)

    parts |> Enum.reverse() |> IO.iodata_to_binary()
  end

  defp take_segment(segment, {parts, budget}) do
    length = code_points(segment)

    cond do
      length <= budget -> {:cont, {[segment | parts], budget - length}}
      whole_marker?(segment) -> {:halt, {parts, budget}}
      true -> {:halt, {[take_code_points(segment, budget) | parts], 0}}
    end
  end

  defp code_points(text), do: text |> String.codepoints() |> length()

  defp take_code_points(text, count),
    do: text |> String.codepoints() |> Enum.take(count) |> Enum.join()
end
