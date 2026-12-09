defmodule Kanban.LegalHolds.ExportReadme do
  @moduledoc """
  The `README.txt` inside a signed held-data archive (W2884): what the archive
  is and the OpenSSL 3 commands that verify it, the signature on
  `manifest.json` first and then each listed file's SHA-256.

  The text is English and is not translated. It is written for whoever is
  handed the archive, not for the org-admin who downloaded it, and it reads
  the same whoever that was. It names no matter and carries no reason.

  The README itself is not signed (only `manifest.json` is) and is not in the
  manifest's file list. An unsigned archive has no README.

  The address of the published keys is built from the endpoint's configured
  URL (`keys_url/0`), because the export worker that writes the README has no
  request. Previous and revoked keys are explained in
  `docs/audit-log-signed-exports.md`, which the text points to.
  """

  @keys_path "/.well-known/stride-audit-signing-keys"
  @keys_doc "docs/audit-log-signed-exports.md"

  @doc """
  The absolute address of this instance's published signing keys, from the
  endpoint's configured URL.
  """
  @spec keys_url() :: String.t()
  def keys_url, do: KanbanWeb.Endpoint.url() <> @keys_path

  @doc """
  The README for a held-data archive signed with the key `key_id`, whose
  published PEM is fetched from `keys_url`. `attachments?` says whether the
  archive holds `attachments/<id>` files, so the hash command names only
  files that are there.
  """
  @spec text(%{key_id: String.t(), keys_url: String.t(), attachments?: boolean()}) ::
          String.t()
  def text(%{key_id: key_id, keys_url: keys_url, attachments?: attachments?})
      when is_binary(key_id) and is_binary(keys_url) and is_boolean(attachments?) do
    query = URI.encode_query([{"format", "pem"}, {"kid", key_id}])
    files = hashed_files(attachments?)

    """
    Stride held-data export
    =======================

    This archive is an export of the boards a legal hold covers in one
    workspace, made by Stride for an admin of the Organization. It holds:

      *.json
          The workspace's data on those boards, the hold's record and its
          release requests, and the earlier versions of edits the hold kept.
      attachments/<id>
          The files attached to the exported tasks, if any.
      manifest.json
          What the export is: the Stride instance, the workspace, the hold
          and boards, who asked for it and when, the row counts, and the
          name, size and SHA-256 of every other file in the archive.
      manifest.json.sig
          The Ed25519 signature over the exact bytes of manifest.json,
          as 64 raw bytes.
      README.txt
          This file.

    How to verify
    -------------

    The commands need OpenSSL 3.0 or later. Check with "openssl version".
    The openssl that ships with macOS is LibreSSL, which cannot check Ed25519
    signatures. On a Mac, install OpenSSL 3 (for example
    "brew install openssl@3") and run it by its full path. Run them in the
    directory the archive was unzipped into.

    1. Get the public key named by key_id in manifest.json, or use the
       one you recorded earlier. This export was signed with the key
       #{key_id}.

    curl -fsS "#{keys_url}?#{query}" -o stride-audit.pem

    2. Check the signature on the manifest. It prints
       "Signature Verified Successfully". Do not go on if it does not.

    openssl pkeyutl -verify -pubin -inkey stride-audit.pem -rawin -in manifest.json -sigfile manifest.json.sig

    3. Check every file against the manifest. Each file the command prints,
       apart from manifest.json, which step 2 checked, must be listed under
       "entries" in manifest.json with exactly the sha256 printed beside
       it, and every file listed there must be printed.

    openssl dgst -sha256 -r #{files}

       "shasum -a 256 #{files}" gives the same values.

    The URL in step 1 is quoted because some shells, such as zsh on macOS,
    treat "?" as a wildcard.

    Only manifest.json is signed. This README is not, so compare the
    host in step 1 with the Stride instance you expect before trusting the
    key it returns. Keys that were replaced, and keys that were revoked,
    are explained in #{@keys_doc} in the Stride repository.

    What the signature proves
    -------------------------

    It proves that this Stride instance produced the manifest, and through
    its hashes every listed file, as long as the key has not been revoked.
    exported_at is the start of the database snapshot: every JSON file is as
    of that moment, and a row written after it is not in the archive. The
    attachment files are copied after the snapshot; one that was changed or
    deleted by then is left out and listed in skipped_attachments.
    """
  end

  defp hashed_files(true), do: "*.json attachments/*"
  defp hashed_files(false), do: "*.json"
end
