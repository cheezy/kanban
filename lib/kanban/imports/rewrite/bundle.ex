defmodule Kanban.Imports.Rewrite.Bundle do
  @moduledoc """
  Builds, serialises and hashes the bundle of one epic's rewrite
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.5, 6A.8, 12, 17 and
  20): what the team's agent reads to rewrite the epic.

  `build/3` takes the epic's not-started items to rewrite and the
  context-only items of a split epic (its started and done issues, which
  the agent reads but does not cover), as `Kanban.Imports.Item`s. Each
  becomes one JSON object (`Kanban.Imports.Rewrite.Bundle.Entry`), with
  source ids on its description and comment paragraphs, and is capped at
  64 KB on its own by dropping whole entries
  (`Kanban.Imports.Rewrite.Bundle.Cap`). Items are ordered by key.

  Two kinds of item never reach the bundle's text:

    * A restricted issue (one with a Jira security level, or restricted to
      some people) is left out entirely, key included, as section 20 skips
      it. With `restricted?: true`, for a run that opted in to it
      (`Kanban.Imports.RestrictedOptIn.rewrite?/1`), one being rewritten is
      sent like any other; a context-only one never is. Restricted comments
      are left out of every item, whatever the run chose.
    * An issue whose text is credential-shaped, by the preview's scan
      (`Kanban.Imports.Planner.CredentialScan`) or by any string the item
      or its file list would send (`Kanban.Tasks.CredentialShapes`), is **held out**: only
      its key is listed, under `held_out` for an item being rewritten, so
      the coverage check still sees it and it blocks sign-off, or under
      `context_held_out` for a context-only item, which coverage does not
      check.

  With `sources`, `build/3` also lists the source files of the items being
  rewritten (`Kanban.Imports.Rewrite.Bundle.Files`): `files`, those Stride
  holds for the rewrite, and `files_not_copied`, those left as links to
  Jira, each with its reason. A file marked `restricted?` is in no list of
  the bundle. The files are the attachments of the items
  `sent_items/1` returns.

  The bundle is serialised once, and the bytes `build/3` returns are what
  is stored in `import_rewrites.bundle_json` and served byte for byte;
  `sha256` is the hash of exactly those bytes (`Kanban.Imports.Rewrite.sha256_hex/1`),
  which `Kanban.Imports.Rewrite.transition_changes/4` computes again when
  it stores them. The bundle is never decoded and re-encoded: a reader is
  given the stored bytes, so the hash it computes matches.

  Bundle is a pure function and stores nothing. Every string it reads is
  untrusted Jira text.
  """

  alias Jason.OrderedObject
  alias Kanban.Attachments.Filename
  alias Kanban.Imports.Item
  alias Kanban.Imports.Planner.CredentialScan
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Bundle.Cap
  alias Kanban.Imports.Rewrite.Bundle.Entry
  alias Kanban.Imports.Rewrite.Bundle.Files
  alias Kanban.Imports.Rewrite.Split
  alias Kanban.Tasks.CredentialShapes

  @version 1

  @typedoc """
  A built bundle: its exact `bytes`, their `sha256`, the keys held out of
  the items being rewritten (`held_out`) and of the context-only items
  (`context_held_out`), and the keys of the items the cap cut
  (`truncated`).
  """
  @type t :: %{
          bytes: String.t(),
          sha256: String.t(),
          held_out: [String.t()],
          context_held_out: [String.t()],
          truncated: [String.t()]
        }

  @typedoc "`restricted?: true` lets the restricted issues being rewritten in."
  @type option :: {:restricted?, boolean()}

  @doc """
  The bundle of an epic's `rewrite_items` and its `context_items`, with the
  files `sources` describes (`t:Kanban.Imports.Rewrite.Bundle.Files.sources/0`);
  without them both file lists are empty.

      iex> %{bytes: bytes, sha256: sha256} = Bundle.build([], [])
      iex> Jason.decode!(bytes)
      %{
        "version" => 1,
        "items" => [],
        "context_items" => [],
        "held_out" => [],
        "context_held_out" => [],
        "files" => [],
        "files_not_copied" => []
      }
      iex> sha256 == Kanban.Imports.Rewrite.sha256_hex(bytes)
      true
  """
  @spec build([Item.t()], [Item.t()], Files.sources() | nil, [option()]) :: t()
  def build(rewrite_items, context_items, sources \\ nil, opts \\ [])
      when is_list(rewrite_items) and is_list(context_items) do
    sent = rewrite_items |> candidates(opts) |> section(true)
    context = context_items |> candidates([]) |> section(false)
    files = rewrite_items |> sent_items(opts) |> Files.sections(sources)

    built(sent, context, files)
  end

  defp built({items, held_out}, {context, context_held_out}, files) do
    bytes = encode(items, context, {held_out, context_held_out}, files)

    %{
      bytes: bytes,
      sha256: Rewrite.sha256_hex(bytes),
      held_out: held_out,
      context_held_out: context_held_out,
      truncated: truncated_keys(items ++ context)
    }
  end

  @doc """
  The items of `rewrite_items` a bundle built with the same `opts` sends, in
  key order: not restricted, unless those are let in, and not held out. Only
  their files may be copied.
  """
  @spec sent_items([Item.t()], [option()]) :: [Item.t()]
  def sent_items(rewrite_items, opts \\ []) when is_list(rewrite_items) do
    rewrite_items
    |> candidates(opts)
    |> Enum.reject(&held_out?(&1, Entry.build(&1, true)))
  end

  @doc """
  Whether the `files` of a stored bundle list the source file `file_id`
  (`Kanban.Imports.RewriteFile`). Decodes `bundle_json` to read it, and never
  changes the bytes.
  """
  @spec lists_file?(String.t(), pos_integer()) :: boolean()
  def lists_file?(bundle_json, file_id) when is_binary(bundle_json) and is_integer(file_id) do
    bundle_json
    |> Jason.decode!()
    |> Map.get("files", [])
    |> Enum.any?(&(&1["id"] == file_id))
  end

  # Serialised once: these are the bytes that are stored and hashed.
  defp encode(items, context, {held_out, context_held_out}, {files, not_copied}) do
    [
      {"version", @version},
      {"items", Enum.map(items, &Entry.to_json/1)},
      {"context_items", Enum.map(context, &Entry.to_json/1)},
      {"held_out", held_out},
      {"context_held_out", context_held_out},
      {"files", files},
      {"files_not_copied", not_copied}
    ]
    |> OrderedObject.new()
    |> Jason.encode!()
  end

  # The capped entries of the candidates that are sent, and the keys held out,
  # both in key order.
  defp section(candidates, hints?) do
    {sent, held} = Enum.reduce(candidates, {[], []}, &place(&1, &2, hints?))

    {Enum.reverse(sent), Enum.reverse(held)}
  end

  defp candidates(items, opts) do
    items
    |> Enum.reject(&(&1.restricted? and not restricted_allowed?(opts)))
    |> Enum.sort_by(&Split.key_order(&1.external_key))
  end

  defp restricted_allowed?(opts), do: Keyword.get(opts, :restricted?, false) == true

  defp place(%Item{} = item, {sent, held}, hints?) do
    entry = Entry.build(item, hints?)

    if held_out?(item, entry),
      do: {sent, [item.external_key | held]},
      else: {[Cap.fit(entry) | sent], held}
  end

  @doc """
  Why `item`, to be rewritten, would be held out of its bundle: a warning for
  each field with credential-shaped text, or one for `:other` when the text is
  only somewhere else in what the bundle sends, a file's name included. Empty
  for an item that is sent, and for a restricted one, which no bundle names
  unless `opts` lets those in.
  """
  @spec credential_warnings(Item.t(), [option()]) :: [CredentialScan.warning()]
  def credential_warnings(%Item{} = item, opts \\ []) do
    if item.restricted? and not restricted_allowed?(opts), do: [], else: warnings(item)
  end

  defp warnings(item) do
    case CredentialScan.scan(item, item.labels) do
      [] -> other_warnings(item)
      warnings -> warnings
    end
  end

  # The description and the comments were scanned, whole, before this. An entry
  # only splits them into paragraphs, which is most of what it costs to build.
  defp other_warnings(item) do
    item = %{item | body: nil, comments: Enum.map(item.comments, &without_text/1)}

    if held_out?(item, Entry.build(item, true)),
      do: [%{key: item.external_key, field: :other, name: nil}],
      else: []
  end

  # A comment with no text at all is not sent, so its author is not either.
  defp without_text(%{body: body} = comment) when is_binary(body), do: %{comment | body: ""}
  defp without_text(comment), do: comment

  # Checked before the cap, so a credential in a part the cap would drop
  # still holds the issue out.
  defp held_out?(%Item{} = item, entry) do
    CredentialScan.scan(item) != [] or Entry.credential_text?(entry) or
      item |> Entry.visible_files() |> Enum.any?(&credential_name?/1)
  end

  # `files` gives a file the cleaned name it was stored under, and cleaning
  # can join what an invisible character kept apart.
  defp credential_name?(file) do
    case Filename.sanitize(file[:filename]) do
      {:ok, name} -> CredentialShapes.match?(name)
      {:error, _reason} -> false
    end
  end

  defp truncated_keys(entries) do
    entries
    |> Enum.filter(&Entry.truncated?/1)
    |> Enum.map(&entry_key/1)
  end

  defp entry_key(%{head: head}), do: head |> List.keyfind!("key", 0) |> elem(1)
end
