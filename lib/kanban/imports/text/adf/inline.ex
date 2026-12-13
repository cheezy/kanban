defmodule Kanban.Imports.Text.Adf.Inline do
  @moduledoc false
  # Renders the inline nodes of an Atlassian document (text with its marks,
  # mentions, emoji, cards, status lozenges, dates, inline media and inline
  # macros) by Appendix B of `docs/plans/IMPORT-FROM-JIRA-DESIGN.md`.
  #
  # Marks are applied innermost first in a fixed order whatever their order
  # in the node, so strong, em and a link give `[**_x_**](href)`. A link stays
  # text: its href is written, never fetched.

  alias Kanban.Imports.Text.Adf.Media
  alias Kanban.Imports.Text.Adf.Nodes

  @inline_types ~w(text mention emoji hardBreak inlineCard status date mediaInline inlineExtension placeholder)
  @mark_order ~w(code em strong strike link)

  @doc "Whether a node is one of the inline node types."
  @spec inline?(term()) :: boolean()
  def inline?(node), do: Nodes.type(node) in @inline_types

  @doc "Renders a list of inline nodes as one string, threading the counts."
  @spec render(list(), map(), map()) :: {String.t(), map()}
  def render(nodes, ctx, acc) do
    {parts, acc} = Enum.map_reduce(nodes, acc, &node(&1, ctx, &2))
    {Enum.join(parts), acc}
  end

  @doc """
  An `extension` or `inlineExtension` macro: `[macro: <extensionKey>]`,
  counted under `macros`.
  """
  @spec macro(term(), map()) :: {String.t(), map()}
  def macro(node, acc) do
    text =
      case Nodes.string_attr(node, "extensionKey") do
        nil -> "[macro]"
        key -> "[macro: #{key}]"
      end

    {text, Nodes.bump(acc, :macros)}
  end

  @doc """
  The text of a node this module cannot render: its children's text, else its
  `text` attribute. Counted under `unknown_nodes`.
  """
  @spec unknown(term(), map(), map()) :: {String.t(), map()}
  def unknown(node, ctx, acc) do
    {text, acc} = render(Nodes.content(node), ctx, Nodes.bump(acc, :unknown_nodes))

    if text == "" do
      {Nodes.string_attr(node, "text") || "", acc}
    else
      {text, acc}
    end
  end

  defp node(node, ctx, acc) do
    Nodes.descend(node, ctx, acc, &render_node(Nodes.type(node), node, &1, acc))
  end

  defp render_node("text", %{"text" => text} = node, _ctx, acc) when is_binary(text) do
    {text |> Nodes.clean() |> apply_marks(marks(node)), acc}
  end

  defp render_node("hardBreak", _node, _ctx, acc), do: {"\n", acc}
  defp render_node("placeholder", _node, _ctx, acc), do: {"", acc}
  defp render_node("inlineExtension", node, _ctx, acc), do: macro(node, acc)
  defp render_node("mediaInline", node, ctx, acc), do: Media.render(node, "mediaInline", ctx, acc)

  defp render_node("mention", node, ctx, acc) do
    case Nodes.string_attr(node, "text") do
      nil -> unknown(node, ctx, acc)
      "@" <> _rest = text -> {text, acc}
      text -> {"@" <> text, acc}
    end
  end

  defp render_node("emoji", node, ctx, acc) do
    case {Nodes.string_attr(node, "text"), Nodes.string_attr(node, "shortName")} do
      {nil, nil} -> unknown(node, ctx, acc)
      {nil, short_name} -> {":" <> String.trim(short_name, ":") <> ":", acc}
      {text, _short_name} -> {text, acc}
    end
  end

  defp render_node("status", node, ctx, acc) do
    case Nodes.string_attr(node, "text") do
      nil -> unknown(node, ctx, acc)
      text -> {"[#{text}]", acc}
    end
  end

  defp render_node("inlineCard", node, ctx, acc), do: card(node, ctx, acc)

  defp render_node("date", node, ctx, acc) do
    case node |> Nodes.attr("timestamp") |> iso_date() do
      nil -> unknown(node, ctx, acc)
      date -> {date, acc}
    end
  end

  defp render_node(_type, node, ctx, acc), do: unknown(node, ctx, acc)

  @doc """
  A card's URL as text (`inlineCard`, `blockCard`, `embedCard`); a card with
  no URL is rendered as an unknown node.
  """
  @spec card(term(), map(), map()) :: {String.t(), map()}
  def card(node, ctx, acc) do
    case Nodes.string_attr(node, "url") do
      nil -> unknown(node, ctx, acc)
      url -> {url, acc}
    end
  end

  defp iso_date(timestamp) when is_integer(timestamp) do
    case DateTime.from_unix(timestamp, :millisecond) do
      {:ok, datetime} -> datetime |> DateTime.to_date() |> Date.to_iso8601()
      {:error, _reason} -> nil
    end
  end

  defp iso_date(timestamp) when is_binary(timestamp) do
    case Integer.parse(timestamp) do
      {milliseconds, ""} -> iso_date(milliseconds)
      _other -> nil
    end
  end

  defp iso_date(_timestamp), do: nil

  defp marks(%{"marks" => marks}) when is_list(marks) do
    Map.new(marks, fn mark -> {Nodes.type(mark), mark} end)
  end

  defp marks(_node), do: %{}

  defp apply_marks("", _marks), do: ""

  defp apply_marks(text, marks) do
    Enum.reduce(@mark_order, text, fn type, acc ->
      case Map.fetch(marks, type) do
        {:ok, mark} -> wrap(type, acc, mark)
        :error -> acc
      end
    end)
  end

  defp wrap("code", text, _mark) do
    fence = Nodes.backtick_fence(text, 1)

    padded =
      if String.starts_with?(text, "`") or String.ends_with?(text, "`"),
        do: " #{text} ",
        else: text

    fence <> padded <> fence
  end

  defp wrap("em", text, _mark), do: "_#{text}_"
  defp wrap("strong", text, _mark), do: "**#{text}**"
  defp wrap("strike", text, _mark), do: "~~#{text}~~"

  defp wrap("link", text, mark) do
    case Nodes.string_attr(mark, "href") do
      nil -> text
      href -> "[#{text}](#{href})"
    end
  end
end
