defmodule KanbanWeb.I18nTest do
  @moduledoc """
  Locale-completeness regression test.

  Iterates the .po files for every non-English locale and asserts none of
  them contain an empty `msgstr` (singular) or empty `msgstr[0]`/`msgstr[1]`
  (plural). English is intentionally exempt because an empty `msgstr` in
  `priv/gettext/en/LC_MESSAGES/*.po` correctly falls back to the `msgid`.

  Without this guard, the next contributor who runs `mix gettext.extract
  --merge` and lands a new `msgid` would silently introduce gaps in every
  non-English locale.
  """
  use ExUnit.Case, async: true

  alias Expo.Message
  alias Expo.Messages
  alias Expo.PO

  @locales ~w(de es fr ja pt zh)
  @domains ~w(default errors)

  describe "priv/gettext locale completeness" do
    test "no non-English locale has an empty msgstr in default.po or errors.po" do
      gaps =
        for locale <- @locales,
            domain <- @domains,
            entry <- empty_msgstrs(locale, domain) do
          entry
        end

      assert gaps == [], """
      Found empty translations in non-English locales:

      #{format_gaps(gaps)}

      Fill the missing msgstrs in the listed .po files, or extend the
      whitelist in #{__ENV__.file} if any entry is intentionally untranslatable.
      """
    end
  end

  # The texts of the Mobile approvals card on /org/security (W3452).
  describe "the Mobile approvals card" do
    @card_texts [
      "Mobile approvals",
      "The largest change that can be approved in the Stride app on your Organization's boards, in changed files and in changed lines (added plus deleted). A larger change can still be approved on the web.",
      "Phone",
      "Tablet",
      "Changed files (%{min} to %{max})",
      "Changed lines (%{min} to %{max})",
      "Stride's limit: %{limit}",
      "No limit",
      "An empty field keeps Stride's rule: %{files} files and %{lines} lines on a phone, and no limit on a tablet.",
      "Zero, for files or for lines, stops every approval on that kind of device.",
      "A phone limit above %{files} files or %{lines} lines counts only on a phone that Apple or Google confirmed. Any other phone keeps Stride's limit. A lower limit counts on every phone.",
      "While your Organization refuses all code diffs, Stride has no lines to count, so set the limits of files."
    ]

    defp card_messages(locale) do
      for %Message.Singular{msgctxt: nil, msgid: msgid} = message <- messages(locale, "default"),
          text = joined_text(msgid),
          text in @card_texts,
          do: {text, message}
    end

    # A translation may be the same word as the English, such as Tablet in German
    # and Portuguese, so what is refused is an empty text and one nobody checked.
    test "every new text is translated in seven languages" do
      missing =
        for locale <- ["en" | @locales],
            found = locale |> card_messages() |> Map.new(),
            text <- @card_texts,
            message = Map.get(found, text),
            message == nil or Message.has_flag?(message, "fuzzy") or
              (locale != "en" and blank?(message.msgstr)),
            do: {locale, text}

      assert missing == []
    end

    test "each translation keeps the numbers of its text" do
      wrong =
        for locale <- @locales,
            {text, message} <- card_messages(locale),
            interpolations(joined_text(message.msgstr)) != interpolations(text),
            do: {locale, text}

      assert wrong == []
    end

    defp interpolations(text),
      do: ~r/%\{\w+\}/ |> Regex.scan(text) |> List.flatten() |> Enum.sort()
  end

  describe "priv/gettext brace placeholders" do
    # W2535: KanbanWeb.HitMeComponents.hitme_highlight/1 fills `{name}`
    # placeholders after Gettext returns, so a translation that drops or renames
    # one shows the raw `{name}` text, or loses the highlighted words.
    test "every {name} placeholder in a msgid survives in each locale's msgstr" do
      mismatches =
        for locale <- @locales,
            %Message.Singular{msgid: msgid, msgstr: msgstr} <- messages(locale, "default"),
            expected = brace_placeholders(msgid),
            MapSet.size(expected) > 0,
            brace_placeholders(msgstr) != expected do
          "  #{locale}: #{inspect(joined_text(msgid))} -> #{inspect(joined_text(msgstr))}"
        end

      assert mismatches == [], """
      These translations do not keep every {name} placeholder of their msgid:

      #{Enum.join(mismatches, "\n")}
      """
    end
  end

  describe "the Chinese word for an agent" do
    # The pages once said 代理, 智能体 and the English word side by side. 代理 is
    # also a network proxy: a text about one needs an exception here.
    test "no Chinese text says 代理" do
      assert [] == for(text <- chinese_texts(), text =~ "代理", do: text)
    end

    # A user-agent, a path such as /api/agent and a name such as AGENTS.md are
    # not the word.
    test "no Chinese text keeps the English word" do
      word = ~r/(?<![\w\/{-])agents?(?![\w\/}.-])/iu

      assert [] == for(text <- chinese_texts(), text =~ word, do: text)
    end
  end

  describe "the German of the import pages" do
    # The Connect page said "du" and the run page "Sie" (W3223). A text with a
    # new informal verb needs that verb in the list.
    test "addresses the reader formally on every page" do
      pronoun = ~r/\b(du|dir|dich|dein(e[mnrs]?)?)\b/iu

      command =
        ~r/(^|[.:;!?] |, |\b(und|oder|dann|daher) )(ändere|behalte|benenne|decke|entferne|erstelle|frag|füge|gib|hake|hole|klicke|lade|lass|lies|lösche|nimm|öffne|prüfe|rufe|sende|setze|sieh|speichere|starte|suche|trage|trenne|verbinde|versuche|verwende|verwirf|wähle|warte|wechsle)\b/iu

      texts = german_import_texts()

      # Guards against a changed reference format that finds nothing and passes.
      assert length(texts) > 300
      assert [] == for(text <- texts, text =~ pronoun or text =~ command, do: text)
    end
  end

  # The German of each message a file in import_live/ shows, plural forms included.
  defp german_import_texts do
    for message <- messages("de", "default"),
        message.references |> List.flatten() |> Enum.any?(&import_page?/1),
        text <- texts(message),
        do: text
  end

  defp import_page?({file, _line}), do: import_page?(file)
  defp import_page?(file), do: file =~ "/live/import_live/"

  # Every Chinese text of the web's domains, each plural form included; the
  # apps' `mobile` domain has its own test in Kanban.Mobile.StringsTest.
  defp chinese_texts do
    for domain <- ~w(boards default errors tasks),
        message <- messages("zh", domain),
        text <- texts(message),
        do: text
  end

  defp texts(%Message.Singular{msgstr: msgstr}), do: [joined_text(msgstr)]

  defp texts(%Message.Plural{msgstr: forms}),
    do: forms |> Map.values() |> Enum.map(&joined_text/1)

  defp messages(locale, domain) do
    path = Path.join([:code.priv_dir(:kanban), "gettext", locale, "LC_MESSAGES", "#{domain}.po"])

    %Messages{messages: messages} = PO.parse_file!(path)

    Enum.reject(messages, &Message.has_flag?(&1, "obsolete"))
  end

  # `{name}` but not Gettext's own `%{name}` interpolation.
  defp brace_placeholders(parts) do
    ~r/(?<!%)\{([a-z_]+)\}/
    |> Regex.scan(Enum.join(parts, ""), capture: :all_but_first)
    |> List.flatten()
    |> MapSet.new()
  end

  defp empty_msgstrs(locale, domain) do
    locale
    |> messages(domain)
    |> Enum.flat_map(&empty_for_message(&1, locale, domain))
  end

  # Singular: %Message.Singular{msgid: [..], msgstr: [..]}.
  # An empty msgstr is either an empty list or a list of empty strings.
  defp empty_for_message(%Message.Singular{msgid: msgid, msgstr: msgstr}, locale, domain) do
    case joined_text(msgid) do
      "" ->
        # The PO header has an empty msgid and a populated msgstr (Language:
        # …, Plural-Forms: …). Skip it.
        []

      msgid_text ->
        if blank?(msgstr) do
          [%{locale: locale, domain: domain, msgid: msgid_text, form: :singular}]
        else
          []
        end
    end
  end

  # Plural: %Message.Plural{msgid: [..], msgid_plural: [..], msgstr: %{0 => [..], 1 => [..], ...}}
  # Every form (0..n) must be populated.
  defp empty_for_message(%Message.Plural{msgid: msgid, msgstr: msgstr}, locale, domain) do
    msgid_text = joined_text(msgid)

    msgstr
    |> Enum.filter(fn {_form, value} -> blank?(value) end)
    |> Enum.map(fn {form, _value} ->
      %{locale: locale, domain: domain, msgid: msgid_text, form: {:plural, form}}
    end)
  end

  defp joined_text(parts) when is_list(parts), do: parts |> Enum.join("") |> String.trim()
  defp joined_text(_), do: ""

  # An msgstr is "blank" if every continuation segment is empty after trimming.
  defp blank?(parts) when is_list(parts), do: parts |> Enum.join("") |> String.trim() == ""
  defp blank?(_), do: true

  defp format_gaps(gaps) do
    gaps
    |> Enum.group_by(& &1.locale)
    |> Enum.sort()
    |> Enum.map_join("\n\n", fn {locale, entries} ->
      header = "  #{locale} (#{length(entries)} missing):"

      lines =
        entries
        |> Enum.map_join("\n", fn %{domain: domain, msgid: msgid, form: form} ->
          "    - #{domain}.po [#{format_form(form)}] msgid: #{inspect(msgid)}"
        end)

      "#{header}\n#{lines}"
    end)
  end

  defp format_form(:singular), do: "msgstr"
  defp format_form({:plural, idx}), do: "msgstr[#{idx}]"
end
