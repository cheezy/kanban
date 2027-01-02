defmodule Kanban.Mobile.AndroidStrings do
  @moduledoc """
  Builds the Android app's string resources from the `mobile` gettext domain
  (W2828). `mix mobile.strings` writes one `strings.xml` per locale under
  `mobile/android/core/designsystem/src/main/res`: `values/` for English and
  `values-<qualifier>/` for the other six, so every module reads them through
  `com.stridelikeaboss.core.designsystem.R`.

  The resources hold the keys and text of
  `mobile/shared/strings/<locale>.json`, in the form Android reads:

    * The strings only the iOS app shows are left out (W2831): `ios_only/0`
      lists them. They name Face ID, Touch ID, the passcode, the App Store or
      iOS Settings, and where Android says the same thing it has a key of its
      own, as `update_required_action_play` is. The names and lines of the Hook
      failed and Agent silent switches are left out too, until Android has
      those switches (W3454), and so are the notices for a note sent from a
      notification, until Android has that action (W3455), the words of an
      agent's signal light, until Android draws it (W3458, W3475), the words
      of an agent's steps, failed hooks and work between tasks, until Android
      draws those (W3459), and whether the list of older idle agents is open,
      until Android folds them (W3366).
    * A `{name}` placeholder becomes a positional argument, numbered by where it
      first appears in the English text, so a translation can put the arguments
      in another order. `{count}` and `{done}` are integers (`%1$d`), every other
      placeholder is text (`%1$s`). A literal `%` in a string with a placeholder
      becomes `%%`; a string with a `%` and no placeholder is marked
      `formatted="false"`.
    * A plural becomes a `<plurals>` resource with an `<item>` per category of
      the shared file: `one` and `other`, or `other` alone for ja and zh.
    * The `zh` locale is `values-b+zh+Hans`, simplified Chinese, the locale the
      iOS app names `zh-Hans`.
    * `&`, `<` and `>` are XML entities; `\\`, `"`, `'` and a newline are
      escaped as aapt reads them, and so is an `@` or `?` that starts a string.

  `render/1` raises `ArgumentError`, naming the locale and the key, when a
  locale lacks a key English has or holds one English lacks, when a text names
  an argument its English text lacks, when a text starts or ends with
  whitespace or holds a run of it, which aapt would collapse, or when a text
  holds a carriage return or another control character, which `strings.xml`
  cannot carry.

  `mix mobile.strings` also writes the app's per-app language list (W2831),
  `mobile/android/app/src/main/res/xml/locales_config.xml`, which the manifest
  names in `android:localeConfig`: Android 13 and later offer these locales in
  the app's language setting. `render_locale_config/1` builds it from
  `Kanban.Mobile.Strings.locales/0`, the locales the strings are written for.

  `test/kanban/mobile/android_strings_test.exs` fails while a committed file is
  stale. Refresh them with `MIX_ENV=test mix mobile.strings`, and never edit
  them by hand.
  """
  alias Kanban.Mobile.StringCatalog
  alias Kanban.Mobile.Strings

  @output_dir "mobile/android/core/designsystem/src/main/res"
  @locale_config_path "mobile/android/app/src/main/res/xml/locales_config.xml"
  @source_locale "en"
  @language_tags %{"zh" => "zh-Hans"}
  @placeholder ~r/\{(\w+)\}/
  @plural_order ~w(zero one two few many other)

  @ios_only ~w(
    agent_chip_between
    agent_hook_failed
    agent_no_live_reporting
    agent_open_task
    agent_running
    agent_signal_active
    agent_signal_failed
    agent_signal_quiet
    agent_signal_silent
    agent_signal_waiting
    agent_spoken_row
    agent_spoken_row_idle
    agent_spoken_step
    agent_spoken_task
    agent_step_exploring
    agent_step_implementing
    agent_step_planning
    agent_step_review_gate
    agent_step_reviewing
    agent_step_time
    agents_not_seen_collapsed
    agents_not_seen_expanded
    info_plist_face_id_usage
    notify_reply_empty
    notify_reply_failed
    notify_reply_locked
    notify_reply_offline
    notify_reply_resubmitted
    notify_reply_signed_out
    notify_reply_title
    notify_reply_too_long
    review_approve_biometric
    settings_event_agent_hook_failed
    settings_event_agent_hook_failed_detail
    settings_event_agent_silent
    settings_event_agent_silent_detail
    settings_follows_ios
    settings_system_sounds
    sign_in_passcode_required
    sign_in_point_review_face_id
    sign_in_point_review_passcode
    sign_in_point_review_touch_id
    update_required_action
  )

  @doc "The folder of resource directories, relative to the project root."
  @spec output_dir() :: String.t()
  def output_dir, do: @output_dir

  @doc """
  The keys of the strings only the iOS app shows. `render/1` leaves them out
  of every locale's resources.
  """
  @spec ios_only() :: [String.t()]
  def ios_only, do: @ios_only

  @doc "Where the per-app language list goes, relative to the project root."
  @spec locale_config_path() :: String.t()
  def locale_config_path, do: @locale_config_path

  @doc """
  The BCP 47 tag Android knows a shared locale by, the one its resource
  directory is qualified with.

      iex> Kanban.Mobile.AndroidStrings.language_tag("zh")
      "zh-Hans"
      iex> Kanban.Mobile.AndroidStrings.language_tag("pt")
      "pt"
  """
  @spec language_tag(String.t()) :: String.t()
  def language_tag(locale), do: Map.get(@language_tags, locale, locale)

  @doc """
  Renders the per-app language list for the shared locales given, one
  `<locale>` each in the order given, ending in a newline.
  """
  @spec render_locale_config([String.t()]) :: String.t()
  def render_locale_config(locales) do
    entries = Enum.map_join(locales, "\n", &~s(    <locale android:name="#{language_tag(&1)}" />))

    """
    <?xml version="1.0" encoding="utf-8"?>
    <!-- Generated by mix mobile.strings from the locales in
         lib/kanban/mobile/strings.ex and their Android tags in
         lib/kanban/mobile/android_strings.ex. Do not edit. -->
    <locale-config xmlns:android="http://schemas.android.com/apk/res/android">
    #{entries}
    </locale-config>
    """
  end

  @doc """
  The resource directory a shared locale's strings go in.

      iex> Kanban.Mobile.AndroidStrings.values_dir("en")
      "values"
      iex> Kanban.Mobile.AndroidStrings.values_dir("zh")
      "values-b+zh+Hans"
      iex> Kanban.Mobile.AndroidStrings.values_dir("de")
      "values-de"
  """
  @spec values_dir(String.t()) :: String.t()
  def values_dir(@source_locale), do: "values"
  def values_dir(locale), do: "values-" <> qualifier(language_tag(locale))

  # A tag with a script or region is written in the BCP 47 qualifier form.
  defp qualifier(tag) do
    if String.contains?(tag, "-"), do: "b+" <> String.replace(tag, "-", "+"), else: tag
  end

  @doc "Where a locale's `strings.xml` goes, relative to the project root."
  @spec output_path(String.t()) :: String.t()
  def output_path(locale), do: Path.join([@output_dir, values_dir(locale), "strings.xml"])

  @doc """
  Renders each locale's `strings.xml` from what `Kanban.Mobile.Strings.build!/1`
  returns, keyed by locale: resources sorted by key, ending in a newline.
  """
  @spec render(%{String.t() => Strings.locale_strings()}) :: %{String.t() => String.t()}
  def render(strings_by_locale) do
    source =
      Map.get(strings_by_locale, @source_locale) ||
        invalid!(@source_locale, "strings", "are missing")

    arguments = %{
      "strings" => arguments_by_key(texts(source, "strings"), & &1),
      "plurals" => arguments_by_key(texts(source, "plurals"), & &1["other"])
    }

    Map.new(strings_by_locale, fn {locale, strings} ->
      {locale, render_locale(locale, strings, arguments)}
    end)
  end

  defp render_locale(locale, strings, arguments) do
    own_strings = texts(strings, "strings")
    own_plurals = texts(strings, "plurals")
    same_keys!(locale, "strings", arguments["strings"], own_strings)
    same_keys!(locale, "plurals", arguments["plurals"], own_plurals)

    locale
    |> string_resources(own_strings, arguments["strings"])
    |> Enum.concat(plural_resources(locale, own_plurals, arguments["plurals"]))
    |> then(&document(locale, &1))
  end

  defp texts(strings, kind), do: strings |> Map.get(kind, %{}) |> Map.drop(@ios_only)

  defp arguments_by_key(source, english_text) do
    Map.new(source, fn {key, value} -> {key, value |> english_text.() |> arguments()} end)
  end

  defp same_keys!(locale, kind, source, own) do
    case {Map.keys(source) -- Map.keys(own), Map.keys(own) -- Map.keys(source)} do
      {[], []} -> :ok
      {[key | _], _} -> invalid!(locale, key, "is missing from its #{kind}")
      {[], [key | _]} -> invalid!(locale, key, "is in its #{kind} but not in English's")
    end
  end

  defp string_resources(locale, strings, arguments_by_key) do
    for {key, text} <- Enum.sort(strings) do
      {key, string_resource(locale, key, text, arguments_by_key[key])}
    end
  end

  defp plural_resources(locale, plurals, arguments_by_key) do
    for {key, forms} <- Enum.sort(plurals) do
      {key, plural_resource(locale, key, forms, arguments_by_key[key])}
    end
  end

  defp string_resource(locale, key, text, arguments) do
    attributes =
      if arguments == [] and String.contains?(text, "%"), do: ~s( formatted="false"), else: ""

    value = value!(locale, key, text, arguments)
    ~s(    <string name="#{key}"#{attributes}>#{value}</string>)
  end

  defp plural_resource(locale, key, forms, arguments) do
    items =
      for category <- @plural_order, text = forms[category], text != nil do
        ~s(        <item quantity="#{category}">#{value!(locale, key, text, arguments)}</item>)
      end

    Enum.join([~s(    <plurals name="#{key}">) | items] ++ ["    </plurals>"], "\n")
  end

  # A carriage return reaches aapt as a space, and any other control character
  # makes it refuse the whole file without naming the string.
  defp value!(locale, key, text, arguments) do
    cond do
      Regex.match?(~r/[\x00-\x08\x0B-\x1F\x7F]/, text) ->
        invalid!(locale, key, "holds a control character, which strings.xml cannot carry")

      Regex.match?(~r/^\s|\s$|\s\s|\t/, text) ->
        invalid!(locale, key, "has whitespace that Android would collapse")

      true ->
        text |> format!(locale, key, arguments) |> escape()
    end
  end

  defp format!(text, _locale, _key, []), do: text

  defp format!(text, locale, key, arguments) do
    text
    |> String.replace("%", "%%")
    |> then(
      &Regex.replace(@placeholder, &1, fn _match, name ->
        specifier!(locale, key, name, arguments)
      end)
    )
  end

  defp specifier!(locale, key, name, arguments) do
    case Enum.find_index(arguments, &(&1 == name)) do
      nil -> invalid!(locale, key, "names {#{name}}, which the English text lacks")
      index -> "%#{index + 1}$#{if StringCatalog.integer?(name), do: "d", else: "s"}"
    end
  end

  @doc """
  Escapes a text for a `strings.xml` resource: XML entities first, then what
  aapt reads specially.

      iex> Kanban.Mobile.AndroidStrings.escape(~s(It's "5 < 6" & @done\\nnext))
      ~S(It\\'s \\"5 &lt; 6\\" &amp; @done\\nnext)
      iex> Kanban.Mobile.AndroidStrings.escape("@home")
      ~S(\\@home)
  """
  @spec escape(String.t()) :: String.t()
  def escape(text) do
    text
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\\", "\\\\")
    |> String.replace("\"", "\\\"")
    |> String.replace("'", "\\'")
    |> String.replace("\n", "\\n")
    |> String.replace(~r/^([@?])/, "\\\\\\1")
  end

  defp arguments(text), do: StringCatalog.arguments(text)

  defp document(locale, resources) do
    body = resources |> Enum.sort_by(&elem(&1, 0)) |> Enum.map_join("\n", &elem(&1, 1))

    """
    <?xml version="1.0" encoding="utf-8"?>
    <!-- Generated by mix mobile.strings from the mobile gettext domain
         (priv/gettext/#{locale}/LC_MESSAGES/mobile.po), without the strings
         lib/kanban/mobile/android_strings.ex lists as only iOS's. Do not edit. -->
    <resources>
    #{body}
    </resources>
    """
  end

  @spec invalid!(String.t(), String.t(), String.t()) :: no_return()
  defp invalid!(locale, key, reason) do
    raise ArgumentError, "mobile.strings: #{locale} #{key} #{reason}"
  end
end
