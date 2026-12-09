defmodule Kanban.Workspaces.Export.Writer.HoldManifest do
  @moduledoc """
  The manifest, signature and README of a legal hold's export archive
  (W2884, `docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` sections 9.4 and
  9.5), written by `Kanban.Workspaces.Export.Writer` last, once the
  attachment files are copied and the ones left out are known. An ordinary
  export's manifest is unchanged and is not written here.

  The manifest keeps every field the importer reads and adds the schema
  `stride.legal-hold-export.v1`, so a verifier can tell it from a
  `stride.audit-export.v1` manifest the same key signs. It is encoded with
  `Jason.OrderedObject`, so the signed bytes keep this documented key order:

      format, format_version, schema, instance, exported_at, notes,
      app_version, workspace, legal_hold_id, board_ids, requested_by,
      requested_at, counts, files, skipped_attachments, entries, key_id

  `entries` lists every other file in the archive, `attachments/<id>`
  included, with its name, byte size and SHA-256, hashed as it sits in the
  build directory, so the hashes match the zip. `manifest.json.sig` and
  `README.txt` are never listed. The manifest names no matter and carries no
  reason.

  When `Kanban.AuditLog.signed_export_available?/0` is true the Writer takes
  the current key id when the build starts (`start_key_id/0`); the exact
  manifest bytes are then signed with `Kanban.AuditLog.Signing.sign/1`, and
  `manifest.json.sig` (64 raw bytes) and `README.txt`
  (`Kanban.LegalHolds.ExportReadme`) are written. If another key signs, or
  signing is off by then, the build throws `{:signing, :key_changed}` and
  fails as `signing_key_changed`, so a manifest never names a key that did
  not sign it. With no key the archive is unsigned: no signature, no README
  and `key_id` null, and every hash is still listed. The private key is only
  ever used through `Signing`.
  """

  alias Kanban.AuditLog
  alias Kanban.AuditLog.Signing
  alias Kanban.LegalHolds.ExportReadme
  alias Kanban.Workspaces.Export.Serializer

  @schema "stride.legal-hold-export.v1"
  @signature_name "manifest.json.sig"
  @readme_name "README.txt"

  @exported_at_note "exported_at is the start of the database snapshot; every JSON file is as of that moment, and a row written after it is not in the archive."
  @attachments_note "Attachment files are copied after the snapshot; a file changed or deleted by then is left out and listed in skipped_attachments."

  @type input :: %{
          workspace: %{id: pos_integer(), name: String.t()},
          exported_at: DateTime.t(),
          counts: %{atom() => non_neg_integer()},
          skipped: [%{id: pos_integer(), reason: :missing | :changed}],
          blob_names: [String.t()],
          board_ids: [pos_integer()],
          legal_hold_id: pos_integer(),
          requested_by: %{user_id: pos_integer(), email: String.t()} | nil,
          requested_at: DateTime.t() | nil,
          key_id: String.t() | nil
        }

  @doc "The manifest's schema name."
  @spec schema() :: String.t()
  def schema, do: @schema

  @doc "The names of the signature and README, which the manifest never lists."
  @spec unlisted_names() :: [String.t()]
  def unlisted_names, do: [@signature_name, @readme_name]

  @doc """
  The id of the key a hold's export will be signed with, taken when the
  build starts, or nil when signing is off and the archive is unsigned.
  """
  @spec start_key_id() :: String.t() | nil
  def start_key_id do
    with true <- AuditLog.signed_export_available?(),
         %{key_id: key_id} <- Signing.current_key() do
      key_id
    else
      _off -> nil
    end
  end

  @doc """
  Writes `manifest.json` into `tmp_dir`, and, when `input.key_id` names a
  key, `manifest.json.sig` and `README.txt`. Returns the names written
  besides the manifest and the id of the key that signed, or `{[], nil}`.
  Throws `{:storage, reason}` when a file can't be written and
  `{:signing, :key_changed}` when the key that signs is not `input.key_id`.
  """
  @spec write!(String.t(), input()) :: {[String.t()], String.t() | nil}
  def write!(tmp_dir, input) do
    bytes = input |> fields(entries(tmp_dir, input)) |> manifest_bytes()
    write_file!(tmp_dir, Serializer.file_name(:manifest), bytes)
    sign!(tmp_dir, bytes, input)
  end

  defp sign!(_tmp_dir, _bytes, %{key_id: nil}), do: {[], nil}

  defp sign!(tmp_dir, bytes, %{key_id: key_id} = input) do
    case Signing.sign(bytes) do
      {:ok, %{signature: signature, key_id: ^key_id}} ->
        write_file!(tmp_dir, @signature_name, signature)
        write_file!(tmp_dir, @readme_name, readme(key_id, input.blob_names))
        {unlisted_names(), key_id}

      _another_key_or_off ->
        throw({:signing, :key_changed})
    end
  end

  defp readme(key_id, blob_names),
    do:
      ExportReadme.text(%{
        key_id: key_id,
        keys_url: ExportReadme.keys_url(),
        attachments?: blob_names != []
      })

  # Jason.OrderedObject keeps the documented key order in the signed bytes,
  # as Kanban.AuditLog.SignedExport's manifest does.
  defp manifest_bytes(fields) do
    fields
    |> Jason.OrderedObject.new()
    |> Jason.encode!(pretty: true)
    |> Kernel.<>("\n")
  end

  defp fields(input, entries), do: header_fields(input) ++ content_fields(input, entries)

  # Which format, which instance, when and what the archive is of.
  defp header_fields(input) do
    [
      {"format", Serializer.format()},
      {"format_version", Serializer.hold_format_version()},
      {"schema", @schema},
      {"instance", KanbanWeb.Endpoint.host()},
      {"exported_at", DateTime.to_iso8601(input.exported_at)},
      {"notes",
       ordered([{"exported_at", @exported_at_note}, {"attachments", @attachments_note}])},
      {"app_version", Serializer.app_version()},
      {"workspace", ordered([{"id", input.workspace.id}, {"name", input.workspace.name}])},
      {"legal_hold_id", input.legal_hold_id},
      {"board_ids", input.board_ids},
      {"requested_by", requested_by(input.requested_by)},
      {"requested_at", iso8601(input.requested_at)}
    ]
  end

  # What the archive holds, file by file, and the key that signs it.
  defp content_fields(input, entries) do
    entities = Serializer.entities(Serializer.hold_format_version())

    [
      {"counts",
       ordered(Enum.map(entities, &{Atom.to_string(&1), Map.get(input.counts, &1, 0)}))},
      {"files", Enum.map(entities, &Serializer.file_name/1)},
      {"skipped_attachments", Enum.map(input.skipped, &skipped/1)},
      {"entries", entries},
      {"key_id", input.key_id}
    ]
  end

  defp ordered(pairs), do: Jason.OrderedObject.new(pairs)

  defp requested_by(nil), do: nil

  defp requested_by(%{user_id: user_id, email: email}),
    do: ordered([{"user_id", user_id}, {"email", email}])

  defp iso8601(nil), do: nil
  defp iso8601(%DateTime{} = at), do: DateTime.to_iso8601(at)

  defp skipped(%{id: id, reason: reason}),
    do: ordered([{"id", id}, {"reason", Atom.to_string(reason)}])

  # Every file of the archive but the manifest, the signature and the README:
  # the entity files, then the attachment files in archive order.
  defp entries(tmp_dir, %{blob_names: blob_names}) do
    names =
      (Serializer.file_names(Serializer.hold_format_version()) -- ["manifest.json"]) ++ blob_names

    Enum.map(names, &entry(tmp_dir, &1))
  end

  defp entry(tmp_dir, name) do
    {bytes, sha256} = hash_file(Path.join(tmp_dir, name))
    ordered([{"name", name}, {"bytes", bytes}, {"sha256", sha256}])
  end

  # Streamed, so a large attachment is never read into memory whole. A read
  # error raises File.Error, which the Writer reports as storage_unavailable.
  # Every path is the scratch directory plus a name the Writer wrote.
  # sobelow_skip ["Traversal.FileModule"]
  defp hash_file(path) do
    {size, state} =
      path
      |> File.stream!(65_536)
      |> Enum.reduce({0, :crypto.hash_init(:sha256)}, fn chunk, {size, state} ->
        {size + byte_size(chunk), :crypto.hash_update(state, chunk)}
      end)

    {size, state |> :crypto.hash_final() |> Base.encode16(case: :lower)}
  end

  # Every path is the scratch directory plus a fixed name.
  # sobelow_skip ["Traversal.FileModule"]
  defp write_file!(tmp_dir, name, data) do
    case tmp_dir |> Path.join(name) |> File.write(data) do
      :ok -> :ok
      {:error, reason} -> throw({:storage, reason})
    end
  end
end
