defmodule Kanban.Mobile.AndroidStrings do
  @moduledoc """
  Builds the Android app's string resources from the `mobile` gettext domain
  (W2828). `mix mobile.strings` writes one `strings.xml` per locale under
  `mobile/android/core/designsystem/src/main/res`: `values/` for English and
  `values-<qualifier>/` for the other six, so every module reads them through
  `com.stridelikeaboss.core.designsystem.R`.

  The resources hold the same keys and text as
  `mobile/shared/strings/<locale>.json`, in the form Android reads:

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
  an argument its English text lacks, or when a text starts or ends with
  whitespace or holds a run of it, which aapt would collapse.

  `test/kanban/mobile/android_strings_test.exs` fails while a committed file is
  stale. Refresh them with `MIX_ENV=test mix mobile.strings`, and never edit
  them by hand.
  """
  alias Kanban.Mobile.StringCatalog
  alias Kanban.Mobile.Strings

  @output_dir "mobile/android/core/designsystem/src/main/res"
  @source_locale "en"
  @qualifiers %{"en" => "", "zh" => "-b+zh+Hans"}
  @placeholder ~r/\{(\w+)\}/
  @plural_order ~w(zero one two few many other)

  @doc "The folder of resource directories, relative to the project root."
  @spec output_dir() :: String.t()
  def output_dir, do: @output_dir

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
  def values_dir(locale), do: "values" <> Map.get(@qualifiers, locale, "-" <> locale)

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

  defp texts(strings, kind), do: Map.get(strings, kind, %{})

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

  defp value!(locale, key, text, arguments) do
    if Regex.match?(~r/^\s|\s$|\s\s|\t/, text),
      do: invalid!(locale, key, "has whitespace that Android would collapse")

    text |> format!(locale, key, arguments) |> escape()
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
         (priv/gettext/#{locale}/LC_MESSAGES/mobile.po). Do not edit. -->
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
