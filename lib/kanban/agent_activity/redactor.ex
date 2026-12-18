defmodule Kanban.AgentActivity.Redactor do
  @moduledoc """
  Cleans an agent's activity reason or failing command before anything stores
  or broadcasts it (`docs/plans/LIVE-AGENT-VIEW-DESIGN.md`, sections 16.1 and
  20).

  `redact/1` runs four steps, in this order:

    1. **Sanitize.** Invalid UTF-8 bytes are dropped, then ANSI escape
       sequences, every control character except newline and tab, the
       Unicode bidirectional controls, the zero-width characters and the line
       and paragraph separators are removed, so the text cannot spoof how it
       renders or hide a token from its shape.
    2. **Credential shapes.** Every match of a `Kanban.Tasks.CredentialShapes`
       pattern becomes `[redacted: <kind>]`. A `password=`-style match keeps
       its label and a URL keeps its scheme and host.
    3. **Secret-looking keys.** A `KEY=value` argument whose key names a
       token, secret, password, API key, access key or private key keeps its
       key and loses its value, however short, as `[redacted:
       secret_assignment]`. An `export` prefix is kept too.
    4. **Cap.** The result is cut to 200 characters, counted as code points
       so combining marks cannot stretch it, never inside a redaction
       marker. Redaction always runs first: a token cut in half no
       longer matches its shape and would leak its first part.

  It returns `{clean_text, kinds}`, where `kinds` lists each kind redacted,
  once, from a fixed atom set (`kinds/0`). Every step is total: nothing here
  raises on a binary, and nothing falls back to the raw text.

  The Redactor does **not** make text safe to publish. The cap, HEEx escaping
  when rendered and the 30-day retention still apply (section 16.2).

  `audit/2` records that a redaction happened, with the task id and the kinds
  only, never the matched text, which would copy the secret into a second
  store.
  """

  alias Kanban.AuditLog
  alias Kanban.Tasks.CredentialShapes

  @cap 200
  @secret_kind :secret_assignment
  @kinds CredentialShapes.kinds() ++ [@secret_kind]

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
  # checked afterwards, per key in the chain.
  @secret_key ~r/(?<![A-Za-z0-9_-])((?:[A-Za-z0-9_-]++=)++)(\[redacted: [a-z_]+\][^\s"'&;|]*+|"[^"]*+"?|'[^']*+'?|[^\s"'&;|]++)?/
  @key_segment ~r/[A-Za-z0-9_-]++=/
  @secret_word ~r/token|secret|passw(?:or)?d|api[_-]?key|access[_-]?key|private[_-]?key/i

  @marker ~r/\[redacted: [a-z_]+\]/
  @whole_marker ~r/\A\[redacted: [a-z_]+\]\z/

  @doc """
  Every kind `redact/1` can report: the `Kanban.Tasks.CredentialShapes` kinds
  in pattern order, then `:secret_assignment`.
  """
  @spec kinds() :: [atom()]
  def kinds, do: @kinds

  @doc """
  Redacts `text` and returns `{clean_text, kinds}`. `nil` comes back as
  `{nil, []}`.

      iex> Kanban.AgentActivity.Redactor.redact("mix credo --strict")
      {"mix credo --strict", []}

      iex> Kanban.AgentActivity.Redactor.redact("GITHUB_TOKEN=abc mix test")
      {"GITHUB_TOKEN=[redacted: secret_assignment] mix test", [:secret_assignment]}
  """
  @spec redact(String.t() | nil) :: {String.t() | nil, [atom()]}
  def redact(nil), do: {nil, []}

  def redact(text) when is_binary(text) do
    {shaped, shape_kinds} = text |> sanitize() |> redact_shapes()
    {keyed, key_kinds} = redact_secret_keys(shaped)

    {cap(keyed), shape_kinds ++ key_kinds}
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
    label <> marker(:assignment)
  end

  defp shape_replacement(:url_userinfo, _whole), do: "://" <> marker(:url_userinfo) <> "@"
  defp shape_replacement(kind, _whole), do: marker(kind)

  defp redact_secret_keys(text) do
    replaced = Regex.replace(@secret_key, text, &secret_key_replacement/3)
    {replaced, add_kind([], @secret_kind, replaced != text)}
  end

  # The chain is kept up to and including its first secret-looking key;
  # everything after that key, later keys included, is the secret.
  defp secret_key_replacement(whole, chain, value) do
    segments = @key_segment |> Regex.scan(chain) |> List.flatten()

    case Enum.find_index(segments, &Regex.match?(@secret_word, &1)) do
      nil ->
        whole

      index ->
        {key, rest} = Enum.split(segments, index + 1)
        replace_secret(whole, Enum.join(key), Enum.join(rest) <> value)
    end
  end

  defp replace_secret(whole, key, secret) do
    trimmed = secret |> String.trim("\"") |> String.trim("'")

    cond do
      trimmed == "" -> whole
      Regex.match?(@whole_marker, trimmed) -> whole
      true -> key <> marker(@secret_kind)
    end
  end

  defp add_kind(kinds, kind, true), do: [kind | kinds]
  defp add_kind(kinds, _kind, false), do: kinds

  defp marker(kind), do: "[redacted: #{kind}]"

  defp cap(text) do
    if code_points(text) > @cap, do: truncate(text), else: text
  end

  defp truncate(text) do
    {parts, _budget} =
      @marker
      |> Regex.split(text, include_captures: true)
      |> Enum.reduce_while({[], @cap}, &take_segment/2)

    parts |> Enum.reverse() |> IO.iodata_to_binary()
  end

  defp take_segment(segment, {parts, budget}) do
    length = code_points(segment)

    cond do
      length <= budget -> {:cont, {[segment | parts], budget - length}}
      Regex.match?(@whole_marker, segment) -> {:halt, {parts, budget}}
      true -> {:halt, {[take_code_points(segment, budget) | parts], 0}}
    end
  end

  defp code_points(text), do: text |> String.codepoints() |> length()

  defp take_code_points(text, count),
    do: text |> String.codepoints() |> Enum.take(count) |> Enum.join()
end
