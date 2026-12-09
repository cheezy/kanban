defmodule Kanban.LegalHolds.ExportReadmeTest do
  use ExUnit.Case, async: true

  alias Kanban.LegalHolds.ExportReadme

  @key_id "k-test-1234"

  defp text(attachments?) do
    ExportReadme.text(%{
      key_id: @key_id,
      keys_url: ExportReadme.keys_url(),
      attachments?: attachments?
    })
  end

  defp line_index(text, pattern) do
    text |> String.split("\n") |> Enum.find_index(&(&1 =~ pattern))
  end

  describe "keys_url/0" do
    test "is the endpoint's configured URL plus the published keys path" do
      assert ExportReadme.keys_url() ==
               KanbanWeb.Endpoint.url() <> "/.well-known/stride-audit-signing-keys"
    end
  end

  describe "text/1" do
    test "the README names the keys address from the endpoint's configured URL and gives the signature check before the file hashes" do
      text = text(true)
      query = URI.encode_query([{"format", "pem"}, {"kid", @key_id}])

      assert text =~ ~s(curl -fsS "#{ExportReadme.keys_url()}?#{query}" -o stride-audit.pem)

      assert [_pkeyutl] =
               Regex.run(
                 ~r/^openssl pkeyutl -verify -pubin -inkey stride-audit.pem -rawin -in manifest.json -sigfile manifest.json.sig$/m,
                 text
               )

      assert line_index(text, ~r/^curl /) < line_index(text, ~r/^openssl pkeyutl /)
      assert line_index(text, ~r/^openssl pkeyutl /) < line_index(text, ~r/^openssl dgst /)
      assert text =~ ~r/^openssl dgst -sha256 -r \*\.json attachments\/\*$/m
      assert text =~ "docs/audit-log-signed-exports.md"
      assert text =~ "OpenSSL 3"
      assert text =~ "skipped_attachments"
    end

    test "names no attachments glob when the archive has no attachment files" do
      text = text(false)

      assert text =~ ~r/^openssl dgst -sha256 -r \*\.json$/m
      refute text =~ "-r *.json attachments/*"
    end
  end
end
