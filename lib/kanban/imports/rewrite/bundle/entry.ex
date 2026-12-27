defmodule Kanban.Imports.Rewrite.Bundle.Entry do
  @moduledoc """
  One item of a rewrite bundle (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  sections 6A.5 and 12), built from a `Kanban.Imports.Item` and kept in a
  form `Kanban.Imports.Rewrite.Bundle.Cap` can cut by whole entries before
  `to_json/1` turns it into the ordered JSON object the bundle holds.

  A rewritten issue has no task of its own, so its whole item stays in the
  bundle (section 12). An entry carries the issue's key, ids, type, title,
  status, parent, priority, labels, components, fix versions, estimates,
  sprint, due date, links by key, its assignee, reporter and creator by
  display name only (never an account id or an email), its resolution and
  its created, updated and resolved times, its initiative by key and title,
  its description and the text of each visible comment as
  `Kanban.Imports.Rewrite.SourceIds` entries, its attachments as metadata
  (never the Jira URL), its custom fields and its status transitions. A
  rewritten item also carries the default mapping's values as `hints`; a
  context-only item carries `null` there. The Jira URL of the issue is left
  out, like every other URL the item holds.

  A comment is left out when it is restricted, has no text, or has no id:
  restricted comments never keep their text (section 20), and a source id
  needs the comment's id. A file marked `restricted?` is left out too, as is
  every change of the changelog that names it.

  Every string here is untrusted Jira text. It is encoded and compared,
  never turned into an atom.
  """

  alias Jason.OrderedObject
  alias Kanban.Imports.Item
  alias Kanban.Imports.Mapping.Defaults
  alias Kanban.Imports.Rewrite.SourceIds
  alias Kanban.Tasks.CredentialShapes

  # The most text `credential_text?/1` checks in one go.
  @joined_bytes 1_000_000

  @typedoc """
  A part `Kanban.Imports.Rewrite.Bundle.Cap` can drop: its reference (a
  transition's index, a field's id or a comment's id), the value it is
  dropped in order of (a time or nil), and its JSON.
  """
  @type part :: %{ref: term(), at: DateTime.t() | nil, json: term()}

  @type t :: %{
          head: [{String.t(), term()}],
          description: [OrderedObject.t()],
          comments: [part()],
          attachments: [OrderedObject.t()],
          fields: [part()],
          transitions: [part()],
          dropped: %{transitions: non_neg_integer(), fields: [String.t()], comments: [String.t()]}
        }

  @doc """
  The entry of `item`. `hints?` adds the default mapping's type, priority,
  complexity and labels as `hints`, as a rewritten item has.
  """
  @spec build(Item.t(), boolean()) :: t()
  def build(%Item{} = item, hints?) when is_boolean(hints?) do
    files = visible_files(item)

    %{
      head: head(item, hints?),
      description: description(item.body),
      comments: comments(item.comments),
      attachments: Enum.map(files, &attachment/1),
      fields: fields(item.fields),
      transitions: item.transitions |> visible_transitions(files) |> transitions(),
      dropped: %{transitions: 0, fields: [], comments: []}
    }
  end

  @doc """
  The attachments of `item` that may be sent: all but those marked
  `restricted?`, which a restricted comment points at, or may
  (`Kanban.Imports.Sources.JiraCloud.Normalize.Files`).
  """
  @spec visible_files(Item.t()) :: [Item.attachment()]
  def visible_files(%Item{attachments: attachments}),
    do: Enum.reject(attachments, &(&1[:restricted?] == true))

  @doc "Whether any part was dropped from `entry` to fit the cap."
  @spec truncated?(t()) :: boolean()
  def truncated?(%{dropped: dropped}),
    do: dropped.transitions > 0 or dropped.fields != [] or dropped.comments != []

  @doc "The JSON object of `entry`, its keys in a fixed order."
  @spec to_json(t()) :: OrderedObject.t()
  def to_json(entry) do
    OrderedObject.new(
      entry.head ++
        [
          {"description", entry.description},
          {"comments", Enum.map(entry.comments, & &1.json)},
          {"attachments", entry.attachments},
          {"fields", entry.fields |> Enum.map(&{&1.ref, &1.json}) |> OrderedObject.new()},
          {"transitions", Enum.map(entry.transitions, & &1.json)},
          {"truncated", truncated?(entry)},
          {"dropped", dropped_json(entry.dropped)}
        ]
    )
  end

  @doc """
  Whether any text `entry` would send, keys included, is credential-shaped
  (`Kanban.Tasks.CredentialShapes`). Each string is checked on its own, so
  a match never spans two values.
  """
  @spec credential_text?(t()) :: boolean()
  def credential_text?(entry) do
    json = to_json(entry)
    json |> strings() |> Enum.intersperse("\n") |> maybe_match?() and text_match?(json)
  end

  # All at once first, which is much cheaper: a string that matches on its own
  # also matches on a line of its own, and most entries hold none. A long entry
  # is left to the check of each string, since a pattern raises when it has to
  # read on across some millions of characters.
  defp maybe_match?(lines),
    do: IO.iodata_length(lines) > @joined_bytes or lines |> IO.iodata_to_binary() |> text_match?()

  defp strings(text) when is_binary(text), do: [text]
  defp strings(%OrderedObject{values: pairs}), do: Enum.flat_map(pairs, &pair_strings/1)
  defp strings(values) when is_list(values), do: Enum.flat_map(values, &strings/1)

  defp strings(map) when is_map(map) and not is_struct(map),
    do: Enum.flat_map(map, &pair_strings/1)

  defp strings(_value), do: []

  defp pair_strings({key, value}), do: strings(key) ++ strings(value)

  defp text_match?(text) when is_binary(text), do: CredentialShapes.match?(text)

  defp text_match?(%OrderedObject{values: pairs}), do: Enum.any?(pairs, &pair_match?/1)

  defp text_match?(values) when is_list(values), do: Enum.any?(values, &text_match?/1)

  defp text_match?(map) when is_map(map) and not is_struct(map),
    do: Enum.any?(map, &pair_match?/1)

  defp text_match?(_value), do: false

  defp pair_match?({key, value}), do: text_match?(key) or text_match?(value)

  # -- the parts that are never dropped -----------------------------------------

  defp head(%Item{} = item, hints?),
    do: identity(item) ++ [{"hints", hints(item, hints?)} | details(item)]

  defp identity(%Item{} = item) do
    [
      {"key", item.external_key},
      {"external_id", item.external_id},
      {"kind", item.kind},
      {"type", item.source_type},
      {"title", item.title},
      {"status", status(item.status)},
      {"parent_key", item.parent_external_key}
    ]
  end

  defp details(%Item{} = item),
    do: planning(item) ++ releases(item) ++ people(item) ++ record(item)

  defp releases(%Item{} = item) do
    [
      {"components", Enum.map(item.components, &release/1)},
      {"fix_versions", Enum.map(item.fix_versions, &release/1)}
    ]
  end

  defp planning(%Item{} = item) do
    [
      {"priority", priority_name(item.priority)},
      {"labels", item.labels},
      {"estimate", item.estimate},
      {"time_estimate_seconds", item.time_estimate_seconds},
      {"sprint", sprint(item.sprint)},
      {"due_date", item.due_date},
      {"links", Enum.map(item.links, &link/1)}
    ]
  end

  defp people(%Item{} = item) do
    [
      {"assignee", person(item.assignee)},
      {"reporter", person(item.reporter)},
      {"creator", person(item.creator)}
    ]
  end

  defp record(%Item{} = item) do
    [
      {"resolution", item.resolution},
      {"created_at", item.created_at},
      {"updated_at", item.updated_at},
      {"resolved_at", item.resolved_at},
      {"initiative", initiative(item.initiative)}
    ]
  end

  defp status(%{} = status),
    do: OrderedObject.new([{"name", status[:name]}, {"category", status[:category]}])

  defp status(_status), do: nil

  defp hints(_item, false), do: nil

  defp hints(%Item{} = item, true) do
    OrderedObject.new([
      {"type", Defaults.type_for(item)},
      {"priority", item.priority |> priority_name() |> Defaults.priority_for()},
      {"complexity", Defaults.complexity_for(item, nil)},
      {"labels", Defaults.label_names(item, nil)}
    ])
  end

  defp priority_name(%{name: name}), do: name
  defp priority_name(_priority), do: nil

  defp person(%{name: name}), do: name
  defp person(_person), do: nil

  defp sprint(%{} = sprint) do
    OrderedObject.new([
      {"name", sprint[:name]},
      {"state", sprint[:state]},
      {"start_date", sprint[:start_date]},
      {"end_date", sprint[:end_date]}
    ])
  end

  defp sprint(_sprint), do: nil

  defp release(release),
    do: OrderedObject.new([{"name", release[:name]}, {"release_date", release[:release_date]}])

  # An epic's initiative is an item of its own; the bundle names it by key and
  # title only.
  defp initiative(%Item{external_key: key, title: title}),
    do: OrderedObject.new([{"key", key}, {"title", title}])

  defp initiative(_initiative), do: nil

  defp link(link) do
    OrderedObject.new([
      {"type", link[:type]},
      {"direction", link[:direction]},
      {"key", link[:external_key]}
    ])
  end

  defp description(body) do
    %{description: body}
    |> SourceIds.for_issue()
    |> Enum.map(&source/1)
  end

  defp source(%{id: id, text: text}), do: OrderedObject.new([{"id", id}, {"text", text}])

  defp attachment(attachment) do
    OrderedObject.new([
      {"id", attachment[:external_id]},
      {"filename", attachment[:filename]},
      {"mime_type", attachment[:mime_type]},
      {"size", attachment[:size]},
      {"created_at", attachment[:created_at]}
    ])
  end

  # -- the parts the cap may drop -------------------------------------------------

  defp visible_comment?(%{restricted?: true}), do: false

  defp visible_comment?(%{external_id: id, body: body}),
    do: (is_binary(id) or is_integer(id)) and is_binary(body)

  defp visible_comment?(_comment), do: false

  defp comments(comments) do
    comments
    |> Enum.filter(&visible_comment?/1)
    |> Enum.map(&comment/1)
  end

  defp fields(fields) do
    fields
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(&field/1)
  end

  # Jira logs each file added or removed with its id and name, so a change to
  # a file that is not among the visible ones (restricted, or deleted since)
  # is left out.
  defp visible_transitions(transitions, files) do
    ids = MapSet.new(files, & &1[:external_id])
    Enum.reject(transitions, &(file_change?(&1) and not only_of?(&1, ids)))
  end

  defp only_of?(transition, ids) do
    named = Enum.reject([transition[:from_id], transition[:to_id]], &is_nil/1)
    named != [] and Enum.all?(named, &(&1 in ids))
  end

  defp file_change?(%{field: field}) when is_binary(field),
    do: field |> String.trim() |> String.downcase() == "attachment"

  defp file_change?(_transition), do: false

  defp transitions(transitions) do
    transitions
    |> Enum.with_index()
    |> Enum.map(&transition/1)
  end

  defp comment(comment) do
    paragraphs =
      %{comments: [%{id: comment.external_id, body: comment.body}]}
      |> SourceIds.for_issue()
      |> Enum.map(&source/1)

    json =
      OrderedObject.new([
        {"id", comment.external_id},
        {"author", person(comment[:author])},
        {"created_at", comment[:created_at]},
        {"paragraphs", paragraphs}
      ])

    %{ref: to_string(comment.external_id), at: comment[:created_at], json: json}
  end

  defp field({id, field}) do
    json =
      OrderedObject.new([
        {"name", field[:name]},
        {"type", field[:type]},
        {"value", ordered(field[:value])}
      ])

    %{ref: id, at: nil, json: json}
  end

  defp transition({transition, index}) do
    json =
      OrderedObject.new([
        {"field", transition[:field]},
        {"from", transition[:from]},
        {"to", transition[:to]},
        {"at", transition[:at]},
        {"actor", person(transition[:actor])}
      ])

    %{ref: index, at: transition[:at], json: json}
  end

  # A custom field's value is JSON as Jira gave it; its objects are sorted by
  # key so the same value always encodes to the same bytes.
  defp ordered(map) when is_map(map) and not is_struct(map) do
    map
    |> Enum.sort_by(fn {key, _value} -> to_string(key) end)
    |> Enum.map(fn {key, value} -> {key, ordered(value)} end)
    |> OrderedObject.new()
  end

  defp ordered(values) when is_list(values), do: Enum.map(values, &ordered/1)
  defp ordered(value), do: value

  defp dropped_json(dropped) do
    OrderedObject.new([
      {"transitions", dropped.transitions},
      {"fields", dropped.fields},
      {"comments", dropped.comments}
    ])
  end
end
