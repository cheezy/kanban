defmodule Kanban.Imports.Sources.JiraCloud.Normalize.Activity do
  @moduledoc """
  Normalises an issue's comments, attachments and changelog for
  `Kanban.Imports.Sources.JiraCloud.Normalize`
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 8, 14.2 to 14.4 and 20).

  The functions are public because a search page cuts long comment lists and
  changelogs short: `Kanban.Imports.Sources.JiraCloud.Issues` normalises the
  remaining pages it reads from the comment and changelog endpoints with
  these same functions.

  A comment is restricted when Jira gives it a `visibility` (a group or
  project role) or marks it a Jira Service Management internal note
  (`jsdPublic: false`). The MVP skips restricted comments (section 20), so
  their text is never kept: the body is `nil`. An attachment's URL is built
  from the site and the attachment's numeric id, never taken from Jira's own
  `content` link. `attachments/2` does not say which files are restricted:
  `Kanban.Imports.Sources.JiraCloud.Normalize.Files.mark/4` adds that, and an
  attachment it never marked is read back as restricted.
  """

  alias Kanban.Imports.Item
  alias Kanban.Imports.Sources.JiraCloud.Normalize.Values
  alias Kanban.Imports.Text.Adf

  # A changelog's ids and names, in lower case, for who may see the issue.
  @restriction_fields ["security", "security level", "issuerestriction", "restrict to"]

  @doc """
  Normalises a list of Jira comments, keeping their order.
  """
  @spec comments(term()) :: [Item.comment()]
  def comments(comments) when is_list(comments) do
    for %{} = comment <- comments, do: comment(comment)
  end

  def comments(_comments), do: []

  @doc """
  Normalises a list of Jira attachments for the site at `site_url` (an
  already normalised `https://<site>.atlassian.net`). An attachment without a
  numeric id is left out.
  """
  @spec attachments(term(), String.t()) :: [map()]
  def attachments(attachments, site_url) when is_list(attachments) and is_binary(site_url) do
    for %{"id" => id} = attachment <- attachments,
        Values.numeric_id(id),
        do: attachment(attachment, id, site_url)
  end

  def attachments(_attachments, _site_url), do: []

  @doc """
  Flattens changelog histories into one transition per changed field,
  oldest first. `from` and `to` are Jira's display strings and `from_id` and
  `to_id` its raw values (a status id, for a status change). `categories` maps
  a status id to its category, which a status change gets for the status it
  leaves and the one it enters; another field's change has none, since its raw
  values are not status ids. A change of who may see the issue (its security
  level or *Restrict to*) is left out: it names what the issue is restricted to.
  A change of a comment keeps who made it and when, not its text or id: Jira
  logs a deleted comment's text and does not say whether it was restricted.
  """
  @spec transitions(term(), %{optional(String.t()) => Item.category()}) :: [Item.transition()]
  def transitions(histories, categories) when is_list(histories) do
    histories
    |> Enum.filter(&is_map/1)
    |> Enum.flat_map(&history(&1, categories))
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
  end

  def transitions(_histories, _categories), do: []

  @doc """
  Whether only some people may read a raw Jira comment or worklog: it has a
  `visibility`, or is a service-desk internal note.
  """
  @spec restricted?(map()) :: boolean()
  def restricted?(%{"visibility" => %{}}), do: true
  def restricted?(%{"jsdPublic" => false}), do: true
  def restricted?(%{}), do: false

  # -- comments ---------------------------------------------------------------

  defp comment(comment) do
    restricted? = restricted?(comment)

    %{
      external_id: Values.numeric_id(comment["id"]),
      author: Values.person(comment["author"]),
      body: body(comment["body"], restricted?),
      created_at: Values.utc(comment["created"]),
      restricted?: restricted?
    }
  end

  defp body(_document, true), do: nil
  defp body(document, false), do: Adf.to_text(document)

  # -- attachments ------------------------------------------------------------

  defp attachment(attachment, id, site_url) do
    %{
      external_id: id,
      filename: Values.string(attachment["filename"]),
      url: site_url <> "/rest/api/3/attachment/content/" <> id,
      size: size(attachment["size"]),
      mime_type: Values.string(attachment["mimeType"]),
      author: Values.person(attachment["author"]),
      created_at: Values.utc(attachment["created"])
    }
  end

  # -- changelog --------------------------------------------------------------

  # Each transition is paired with its sort key: the change time, then the
  # history id, then the item's place in the history, so changes made in
  # the same second keep Jira's order.
  defp history(history, categories) do
    at = Values.utc(history["created"])
    actor = Values.person(history["author"])
    history_id = history_number(history["id"])

    history["items"]
    |> history_items()
    |> Enum.map(fn {item, index} ->
      transition = item |> transition(at, actor) |> put_categories(categories)
      {{sort_time(at), history_id, index}, transition}
    end)
  end

  defp history_items(items) when is_list(items) do
    items
    |> Enum.filter(&is_map/1)
    |> Enum.reject(&restriction_change?/1)
    |> Enum.with_index()
  end

  defp history_items(_items), do: []

  defp restriction_change?(item) do
    Enum.any?(["fieldId", "field"], fn name ->
      (Values.string(item[name]) || "") |> String.downcase() |> then(&(&1 in @restriction_fields))
    end)
  end

  defp transition(item, at, actor) do
    %{
      field: Values.string(item["fieldId"]) || Values.string(item["field"]),
      from: Values.string(item["fromString"]),
      to: Values.string(item["toString"]),
      from_id: Values.string(item["from"]),
      to_id: Values.string(item["to"]),
      at: at,
      actor: actor
    }
    |> drop_comment_text()
  end

  defp drop_comment_text(%{field: field} = transition) when is_binary(field) do
    if field |> String.trim() |> String.downcase() == "comment",
      do: %{transition | from: nil, to: nil, from_id: nil, to_id: nil},
      else: transition
  end

  defp drop_comment_text(transition), do: transition

  defp put_categories(%{field: "status"} = transition, categories) do
    Map.merge(transition, %{
      from_category: Map.get(categories, transition.from_id),
      to_category: Map.get(categories, transition.to_id)
    })
  end

  defp put_categories(transition, _categories),
    do: Map.merge(transition, %{from_category: nil, to_category: nil})

  defp sort_time(nil), do: 0
  defp sort_time(%DateTime{} = at), do: DateTime.to_unix(at, :microsecond)

  defp history_number(id) do
    case Values.numeric_id(id) do
      nil -> 0
      digits -> String.to_integer(digits)
    end
  end

  defp size(size) when is_integer(size) and size >= 0, do: size
  defp size(_size), do: nil
end
