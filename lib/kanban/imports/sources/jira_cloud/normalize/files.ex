defmodule Kanban.Imports.Sources.JiraCloud.Normalize.Files do
  @moduledoc """
  Decides which of an issue's attachments a restricted comment points at
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.5, 14.3 and 20).

  Jira never says which comment an attachment belongs to: a comment names a
  file, and the attachment list holds every file of the issue, those of
  restricted comments included. `mark/4` compares the two while the raw
  comments are in hand, and keeps only the outcome on each attachment:
  `restricted?`, and `comment_external_id` for a file shown by one visible
  comment. Nothing a restricted comment says is kept, apart from the ids and
  marks `elsewhere/3` takes from it.

  The description, the environment, the comments and the worklogs are read
  as documents; one with a visibility, or marked an internal note, is
  restricted. A document **shows** a file with a `media` or `mediaInline`
  node, whose `alt` is the file's name. A restricted one also **points at** it
  with the name anywhere in its text or its links, the name without its
  extension or the attachment's number as a word of its own (from four bytes
  on), or a link holding the attachment's id. Names are compared folded
  (`Kanban.Imports.FileName`): Unicode composition, any kind of space, dash or
  quote, invisible characters and case do not matter. A text that only
  describes a file ("the sheet Ann
  sent") points at none: nothing in it says which file it means.

  An attachment is restricted when a restricted document points at it, or
  may do so: some restricted document points at a file that cannot be told (a
  media node with no name, a name no attachment has or one under which the
  documents show more files than have it, a link to a file the issue does not
  list, a body of an unknown shape), or the comments or worklogs were not all
  read. What such a comment means may be another issue's
  file: `elsewhere/3` gives what is needed to find it there.

  **What opens a file.** Only this: a media node of a restricted document is
  passed over when a visible document has one with the same media id and the
  same name, because both show one file and that file is public. A visible
  document that shows the name alone opens nothing. It may still show a file
  that was deleted since, or its `alt` may have been typed by hand, while the
  attachment that has the name now is the restricted comment's. The rules
  prefer to leave out a harmless file over sending a restricted one.

  Everything here is untrusted Jira text: nothing raises on a malformed
  document, is logged or becomes an atom.
  """

  alias Kanban.Imports.FileName
  alias Kanban.Imports.Item
  alias Kanban.Imports.Sources.JiraCloud.Normalize.Activity
  alias Kanban.Imports.Sources.JiraCloud.Normalize.Mentions
  alias Kanban.Imports.Sources.JiraCloud.Normalize.Values
  alias Kanban.Imports.Text.Adf

  @media_types ~w(media mediaInline)

  # Attributes that hold one of the document format's own words, such as the
  # type "text", which a file may also be called.
  @format_keys ~w(type panelType layout color)

  # How many times over a link may be percent-encoded and still be read.
  @max_escapes 3

  # The shortest name without its extension, or attachment number, that a text
  # may point at a file with. A shorter one, such as "a" or "log", is in too
  # many texts to mean the file.
  @min_word_bytes 4

  @doc """
  Sets `restricted?` and `comment_external_id` on each of an issue's
  `attachments`.

  `comments` are its raw Jira comments and `fields` its raw fields, for the
  description, the environment and the worklogs. `complete?` says whether
  `comments` are all the issue has; when they are not, a restricted one may
  be missing. A worklog list Jira cut short says so itself and counts the
  same.
  """
  @spec mark([Item.attachment()], term(), map(), boolean()) :: [Item.attachment()]
  def mark([], _comments, _fields, _complete?), do: []

  def mark(attachments, comments, %{} = fields, complete?)
      when is_list(attachments) and is_boolean(complete?) do
    all_read? = complete? and all_worklogs?(fields["worklog"])
    seen = comments |> documents(fields) |> seen(attachments, all_read?)
    Enum.map(attachments, &mark_one(&1, seen))
  end

  @doc """
  What the restricted documents of an issue may point at that is not among
  its own `attachments`: files of other issues, which `mark/4` on those issues
  cannot know of. `comments` and `fields` are as for `mark/4`.

  `hidden_file_ids` are the attachment ids they link to, and
  `hidden_file_marks` the marks of the file names, numbers and archives they
  hold (`Kanban.Imports.Sources.JiraCloud.Normalize.Mentions`). Nothing else
  of them is kept. `Kanban.Imports.HiddenFiles` compares the files of the
  run's other issues with both.
  """
  @spec elsewhere([Item.attachment()], term(), map()) :: %{
          hidden_file_ids: [String.t()],
          hidden_file_marks: [String.t()]
        }
  def elsewhere(attachments, comments, %{} = fields) when is_list(attachments) do
    {restricted, visible} = comments |> documents(fields) |> Enum.split_with(& &1.restricted?)
    public = public_files(visible)
    bodies = Enum.map(restricted, &without_public(&1.body, public))

    %{
      hidden_file_ids: linked_elsewhere(bodies, attachments),
      hidden_file_marks: named_elsewhere(bodies, attachments)
    }
  end

  defp linked_elsewhere(bodies, attachments) do
    own = Enum.map(attachments, & &1.external_id)
    linked = Enum.flat_map(bodies, &(&1 |> text() |> linked_ids()))
    Enum.uniq(linked) -- [nil | own]
  end

  defp named_elsewhere(bodies, attachments) do
    own = Enum.map(attachments, &FileName.fold(&1.filename))
    shown = Enum.flat_map(bodies, &shown/1)
    bodies |> Enum.flat_map(&readings/1) |> Mentions.marks(shown, own)
  end

  defp seen(documents, attachments, all_read?) do
    {restricted, visible} = Enum.split_with(documents, & &1.restricted?)
    names = Enum.frequencies_by(attachments, &FileName.fold(&1.filename))
    pointers = restricted_pointers(restricted, visible)
    unknown? = any_unidentified?(pointers, sure_names(names, documents), attachments)

    %{
      names: names,
      pointers: pointers,
      shown: Enum.map(visible, &shown_in/1),
      unidentified?: not all_read? or unknown?
    }
  end

  # The attachments' names without those under which the documents show more
  # files, by their media ids, than have the name. One of these files is
  # attached under another name or gone, and nothing says which.
  defp sure_names(names, documents) do
    shown = documents |> files_shown() |> Enum.frequencies_by(fn {_id, name} -> name end)
    Map.reject(names, fn {name, count} -> Map.get(shown, name, 0) > count end)
  end

  defp files_shown(documents) do
    keys = for document <- documents, node <- file_nodes(document.body, []), do: media_key(node)
    keys |> Enum.uniq() |> Enum.reject(&is_nil/1)
  end

  defp shown_in(document), do: {document.comment_id, shown(document.body)}

  defp restricted_pointers(restricted, visible) do
    public = public_files(visible)
    Enum.map(restricted, &pointers(&1.body, public))
  end

  defp public_files(visible),
    do: visible |> Enum.flat_map(&file_nodes(&1.body, [])) |> MapSet.new(&media_key/1)

  defp any_unidentified?(pointers, names, attachments) do
    ids = MapSet.new(attachments, & &1.external_id)
    Enum.any?(pointers, &unidentified?(&1, names, ids))
  end

  defp mark_one(attachment, seen) do
    name = FileName.fold(attachment.filename)

    restricted? =
      seen.unidentified? or
        Enum.any?(seen.pointers, &points_at?(&1, attachment.external_id, name))

    Map.merge(attachment, %{
      restricted?: restricted?,
      comment_external_id: if(restricted?, do: nil, else: shown_by(name, seen))
    })
  end

  # The one visible comment that shows the file. A file with no name or a
  # shared one, or that the description shows too, or two comments, has none.
  defp shown_by(name, seen) do
    with true <- name != nil and Map.fetch!(seen.names, name) == 1,
         [{comment_id, _names}] <- Enum.filter(seen.shown, fn {_id, names} -> name in names end) do
      comment_id
    else
      _none_or_several -> nil
    end
  end

  # -- documents ----------------------------------------------------------------

  defp documents(comments, fields) do
    texts = Enum.map(["description", "environment"], &document(fields[&1], false, nil))
    texts ++ comment_documents(comments) ++ worklog_documents(fields["worklog"])
  end

  defp comment_documents(comments),
    do: comments |> maps() |> Enum.map(&comment(&1, "body", &1["id"]))

  defp worklog_documents(worklog),
    do: worklog |> worklogs() |> maps() |> Enum.map(&comment(&1, "comment", nil))

  defp comment(entry, body, id), do: document(entry[body], Activity.restricted?(entry), id)

  defp document(body, restricted?, id),
    do: %{body: body, restricted?: restricted?, comment_id: Values.numeric_id(id)}

  defp worklogs(%{"worklogs" => worklogs}), do: worklogs
  defp worklogs(_worklog), do: []

  # A search answer holds the first 20 worklogs of an issue and their total.
  # The rest is not read, so a restricted one may be missing.
  defp all_worklogs?(nil), do: true

  defp all_worklogs?(%{"worklogs" => worklogs, "total" => total})
       when is_list(worklogs) and is_integer(total),
       do: length(worklogs) >= total

  defp all_worklogs?(_worklog), do: false

  defp maps(values) when is_list(values), do: Enum.filter(values, &is_map/1)
  defp maps(_values), do: []

  # -- media nodes ----------------------------------------------------------------

  # The folded names of the files a document shows, nil for one with none.
  defp shown(body),
    do: body |> file_nodes([]) |> Enum.map(&(&1 |> alt() |> FileName.fold())) |> Enum.uniq()

  defp file_nodes(%{} = node, found) do
    found = if file_node?(node), do: [node | found], else: found
    node |> Map.values() |> file_nodes(found)
  end

  defp file_nodes(nodes, found) when is_list(nodes), do: Enum.reduce(nodes, found, &file_nodes/2)
  defp file_nodes(_value, found), do: found

  # A media node of type external shows another site's picture.
  defp file_node?(%{"type" => type, "attrs" => %{"type" => "external"}})
       when type in @media_types,
       do: false

  defp file_node?(%{"type" => type}), do: type in @media_types
  defp file_node?(_node), do: false

  defp alt(%{"attrs" => %{"alt" => alt}}), do: alt
  defp alt(_node), do: nil

  # Jira gives a file one media id, the same wherever the file is shown.
  defp media_key(%{"attrs" => %{"id" => id}} = node) when is_binary(id) and id != "",
    do: {id, node |> alt() |> FileName.fold()}

  defp media_key(_node), do: nil

  # The document without the media nodes of public files. What else such a
  # node holds, a link on it for one, is still read.
  defp without_public(%{} = node, public) do
    node = if public_node?(node, public), do: rest_of(node), else: node
    Map.new(node, fn {key, value} -> {key, without_public(value, public)} end)
  end

  defp without_public(nodes, public) when is_list(nodes),
    do: Enum.map(nodes, &without_public(&1, public))

  defp without_public(value, _public), do: value

  defp rest_of(%{"attrs" => attrs} = node),
    do: %{Map.delete(node, "type") | "attrs" => Map.drop(attrs, ["alt", "id"])}

  defp public_node?(node, public) do
    file_node?(node) and media_key(node) != nil and media_key(node) in public
  end

  # -- what a restricted document points at ------------------------------------------

  defp pointers(body, public) do
    body = without_public(body, public)
    text = text(body)

    %{
      known_shape?: is_nil(body) or is_binary(body) or is_map(body),
      shown: shown(body),
      text: text,
      linked_ids: linked_ids(text)
    }
  end

  defp unidentified?(pointers, names, ids) do
    not pointers.known_shape? or
      Enum.any?(pointers.shown, &(is_nil(&1) or not is_map_key(names, &1))) or
      Enum.any?(pointers.linked_ids, &(&1 not in ids))
  end

  # The name anywhere in the text, which has the name of each file shown. A
  # longer name that holds it counts: too much is safe here. People also write
  # a name without its extension, or the attachment's number.
  defp points_at?(pointers, id, name) do
    id in pointers.linked_ids or word?(pointers.text, id) or
      (name != nil and
         (String.contains?(pointers.text, name) or word?(pointers.text, Path.rootname(name))))
  end

  # Whether `word` stands in the text by itself, not inside a longer word. Only
  # Latin letters and digits make a longer one: some scripts write no spaces.
  defp word?(text, word) when is_binary(word) and byte_size(word) >= @min_word_bytes do
    String.contains?(text, word) and
      Regex.match?(~r/(?<![a-z0-9])#{Regex.escape(word)}(?![a-z0-9])/u, text)
  end

  defp word?(_text, _word), do: false

  # The attachment id of each link to a Jira file in a text, nil for one that
  # names none: all the files of an issue, or Atlassian's media store.
  defp linked_ids(text) do
    ~r{(?|/(?:attachment|thumbnail)/(?:content/|thumbnail/)?([0-9]+)|attachmentid=([0-9]+)|/attachmentzip/|\bmedia[a-z0-9.-]*\.atlassian\.com)}
    |> Regex.scan(text, capture: :all_but_first)
    |> Enum.map(&List.first/1)
    |> Enum.uniq()
  end

  # Every way a document may spell a file, folded.
  defp text(body), do: body |> readings() |> Enum.map_join("\n", &FileName.fold/1)

  # A document's text as Stride writes it, its text run together (a name partly
  # in bold is several nodes), and each string in it, links and attributes
  # included, with its escapes.
  #
  # A name can start after the end of a line or be split over it, so the lines
  # are joined with a space and with nothing. Each two that follow one another
  # are joined by themselves too: with all joined, the text around a split name
  # runs into it.
  defp readings(body) do
    Enum.concat(
      [Adf.to_text(body), run_together(body, " "), run_together(body, ""), line_pairs(body)],
      body |> strings([]) |> Enum.flat_map(&spellings/1)
    )
  end

  defp line_pairs(body) do
    body
    |> run_together("\n")
    |> String.split("\n")
    |> Enum.reject(&(String.trim(&1) == ""))
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.map_join("\n", &Enum.join/1)
  end

  # `break` stands for each line break, and around each paragraph, heading,
  # list item or cell.
  defp run_together(%{"text" => text}, _break) when is_binary(text), do: text
  defp run_together(%{"type" => "hardBreak"}, break), do: break

  defp run_together(%{"content" => nodes}, break),
    do: break <> run_together(nodes, break) <> break

  defp run_together(nodes, break) when is_list(nodes),
    do: Enum.map_join(nodes, &run_together(&1, break))

  defp run_together(_node, _break), do: ""

  defp strings(value, found) when is_binary(value), do: [value | found]
  defp strings(values, found) when is_list(values), do: Enum.reduce(values, found, &strings/2)

  defp strings(%{} = map, found) do
    map
    |> Enum.reject(&format_word?/1)
    |> Enum.map(fn {_key, value} -> value end)
    |> strings(found)
  end

  defp strings(_value, found), do: found

  defp format_word?({key, value}) when key in @format_keys and is_binary(value),
    do: value =~ ~r/\A[a-zA-Z]+\z/

  defp format_word?(_attribute), do: false

  # As given, with its percent escapes decoded, and with a plus for a space.
  defp spellings(string) do
    string
    |> Stream.iterate(&unescape/1)
    |> Enum.take(@max_escapes + 1)
    |> Enum.flat_map(&[&1, String.replace(&1, "+", " ")])
    |> Enum.uniq()
  end

  # `URI.decode/1` raises on a malformed escape.
  defp unescape(string) do
    Regex.replace(~r/%([0-9a-f]{2})/i, string, fn _escape, hex ->
      <<String.to_integer(hex, 16)>>
    end)
  end
end
