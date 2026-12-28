defmodule KanbanWeb.AttachmentResponseTest do
  use ExUnit.Case, async: true

  alias Kanban.Attachments.ContentType
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Imports.RewriteFile
  alias Kanban.Imports.RunArchive
  alias KanbanWeb.AttachmentResponse

  doctest KanbanWeb.AttachmentResponse

  @rlo <<0x202E::utf8>>
  @zwj <<0x200D::utf8>>
  @zwnj <<0x200C::utf8>>

  # Printable ASCII only: no CR, LF or other control character.
  @printable_ascii ~r/\A[\x20-\x7E]+\z/

  describe "safe_filename/1" do
    test "replaces quotes and slashes and drops control characters in the ASCII filename" do
      # Control characters are removed, as in filename*, not replaced.
      assert AttachmentResponse.safe_filename(~s(a"b\r\n;c.pdf)) == "a_b_c.pdf"
      assert AttachmentResponse.safe_filename("../../etc/passwd") == "_.._etc_passwd"
      assert AttachmentResponse.safe_filename("a\\b\tc.txt") == "a_bc.txt"
      assert AttachmentResponse.safe_filename("résumé.pdf") == "r_sum_.pdf"
      # Format characters are removed before the ASCII pass, as in filename*,
      # so the two names agree.
      assert AttachmentResponse.safe_filename("evil#{@rlo}fdp.exe") == "evilfdp.exe"

      assert AttachmentResponse.safe_filename("Q3 report-final_v2.pdf") ==
               "Q3 report-final_v2.pdf"

      for hostile <- [~s(a"b\r\n;c.pdf), "../../etc/passwd", "evil#{@rlo}fdp.exe", "\r\n\"\"\""] do
        header = AttachmentResponse.content_disposition(:attachment, hostile)
        assert header =~ @printable_ascii
        assert header |> String.graphemes() |> Enum.count(&(&1 == ~s("))) == 2
      end
    end
  end

  describe "filename_star/1" do
    test "strips control and bidi format characters from the filename* value" do
      assert AttachmentResponse.filename_star("evil#{@rlo}fdp.exe") == "evilfdp.exe"
      assert AttachmentResponse.filename_star("résumé.pdf") == "r%C3%A9sum%C3%A9.pdf"
      assert AttachmentResponse.filename_star("a/b\\c\r\n.txt") == "a_b_c.txt"
      assert AttachmentResponse.filename_star("a#{@zwj}b.txt") == "a%E2%80%8Db.txt"
      assert AttachmentResponse.filename_star(~s(x"y;z.txt)) == "x%22y%3Bz.txt"

      assert AttachmentResponse.content_disposition(:attachment, "résumé.pdf") ==
               "attachment; filename=\"r_sum_.pdf\"; filename*=UTF-8''r%C3%A9sum%C3%A9.pdf"

      assert AttachmentResponse.content_disposition(:inline, "photo.png") ==
               "inline; filename=\"photo.png\"; filename*=UTF-8''photo.png"
    end
  end

  describe "joiners" do
    # Kanban.Attachments.Filename keeps U+200C and U+200D because emoji
    # sequences and scripts such as Persian need them; the served name must
    # keep them too, or the saved file is named differently from the stored
    # one.
    test "filename* keeps the zero-width joiner and non-joiner the stored name has" do
      family = "family" <> "👨" <> @zwj <> "👩" <> @zwj <> "👧" <> ".png"
      persian = "نامه" <> @zwnj <> "ها.txt"

      for name <- [family, persian] do
        assert name |> AttachmentResponse.filename_star() |> URI.decode() == name
      end
    end

    test "the ASCII fallback drops a joiner, like every format character" do
      assert AttachmentResponse.safe_filename("a#{@zwj}b.txt") == "ab.txt"
    end
  end

  describe "extension-only names" do
    test "a name that is only an extension keeps it after a base name" do
      for {name, expected} <- [
            {".txt", "attachment.txt"},
            {"...png", "attachment.png"},
            {". .pdf", "attachment.pdf"},
            {".hidden", "attachment.hidden"}
          ] do
        assert AttachmentResponse.safe_filename(name) == expected
        assert AttachmentResponse.filename_star(name) == expected
      end
    end

    test "a hidden name with its own extension only loses the leading dot" do
      assert AttachmentResponse.safe_filename(".notes.txt") == "notes.txt"
      assert AttachmentResponse.filename_star(".notes.txt") == "notes.txt"
    end

    test "a format character before the dot gives both names the same base" do
      assert AttachmentResponse.safe_filename("#{@rlo}.txt") == "attachment.txt"
      assert AttachmentResponse.filename_star("#{@rlo}.txt") == "attachment.txt"
    end

    test "a leading joiner gives both names the same base" do
      for joiner <- [@zwj, @zwnj],
          {name, expected} <- [
            {"#{joiner}.txt", "attachment.txt"},
            {".#{joiner}txt", "attachment.txt"},
            {"#{joiner}notes.txt", "notes.txt"},
            {joiner, "attachment"}
          ] do
        assert AttachmentResponse.safe_filename(name) == expected
        assert AttachmentResponse.filename_star(name) == expected
      end
    end
  end

  describe "fallback" do
    test "falls back to attachment when the sanitised name is empty" do
      for name <- ["", "....", "  ", " . . ", <<0xFF>>, nil, 42] do
        assert AttachmentResponse.safe_filename(name) == "attachment"
        assert AttachmentResponse.filename_star(name) == "attachment"
      end

      assert AttachmentResponse.filename_star("#{@rlo}\r\n") == "attachment"
    end
  end

  describe "truncation" do
    test "truncates a long name and keeps its extension" do
      long = String.duplicate("a", 300) <> ".pdf"
      ascii = AttachmentResponse.safe_filename(long)
      assert String.length(ascii) == 150
      assert String.ends_with?(ascii, ".pdf")

      no_extension = "b" |> String.duplicate(300) |> AttachmentResponse.safe_filename()
      assert no_extension == String.duplicate("b", 150)

      # A dot followed by a long run is part of the name, not an extension.
      long_tail = AttachmentResponse.safe_filename("x." <> String.duplicate("c", 300))
      assert String.length(long_tail) == 150

      unicode = String.duplicate("é", 200) <> ".txt"
      assert byte_size(unicode) > 255

      unicode_ascii = AttachmentResponse.safe_filename(unicode)
      assert byte_size(unicode_ascii) == 150
      assert String.ends_with?(unicode_ascii, ".txt")

      star = AttachmentResponse.filename_star(String.duplicate("é", 400) <> ".txt")
      assert String.ends_with?(star, ".txt")
      assert star |> URI.decode() |> String.length() == 255
    end

    test "counts code points, so one huge grapheme cannot grow the header" do
      # One grapheme of 5,001 code points: a base and 5,000 combining marks.
      grapheme = "e" <> String.duplicate(<<0x0301::utf8>>, 5_000)
      assert String.length(grapheme) == 1

      star = AttachmentResponse.filename_star(grapheme <> ".txt")
      assert star |> URI.decode() |> String.codepoints() |> length() == 255
      assert String.ends_with?(star, ".txt")
    end
  end

  describe "inline_image?/1" do
    test "inline_image? is true only for png, jpeg, gif and webp" do
      for type <- ~w(image/png image/jpeg image/gif image/webp) do
        assert AttachmentResponse.inline_image?(type)
      end

      for type <- [
            "image/svg+xml",
            "text/html",
            "application/pdf",
            "image/bmp",
            "IMAGE/PNG",
            "image/png; charset=binary",
            nil
          ] do
        refute AttachmentResponse.inline_image?(type)
      end
    end
  end

  describe "served_content_type/1 and headers" do
    test "serves a type outside the allow-list as application/octet-stream" do
      for type <- ContentType.allowed() -- ["application/json"] do
        assert AttachmentResponse.served_content_type(type) == type
      end

      assert AttachmentResponse.served_content_type("application/json") ==
               "application/json; charset=utf-8"

      for type <- ["image/svg+xml", "text/html", "application/x-msdownload", nil] do
        assert AttachmentResponse.served_content_type(type) == "application/octet-stream"
      end

      assert AttachmentResponse.security_headers() == [
               {"x-content-type-options", "nosniff"},
               {"content-security-policy", "default-src 'none'; frame-ancestors 'none'; sandbox"},
               {"cache-control", "private, no-store"},
               {"cross-origin-resource-policy", "same-origin"}
             ]

      attachment = %TaskAttachment{filename: "page.html", content_type: "text/html"}

      assert AttachmentResponse.response_headers(attachment, :attachment) == [
               {"content-type", "application/octet-stream"},
               {"content-disposition",
                "attachment; filename=\"page.html\"; filename*=UTF-8''page.html"}
               | AttachmentResponse.security_headers()
             ]
    end

    test "gives a rewrite's source file the same headers" do
      fields = %{filename: "shot.png", content_type: "image/png"}

      source = struct!(RewriteFile, fields)
      attachment = struct!(TaskAttachment, fields)

      assert AttachmentResponse.response_headers(source, :inline) ==
               AttachmentResponse.response_headers(attachment, :inline)
    end

    test "sends a Jira data archive as a gzip download" do
      archive = %RunArchive{run_id: 42}

      assert AttachmentResponse.response_headers(archive, :attachment) == [
               {"content-type", "application/gzip"},
               {"content-disposition",
                "attachment; filename=\"stride-jira-data-42.jsonl.gz\"; " <>
                  "filename*=UTF-8''stride-jira-data-42.jsonl.gz"}
               | AttachmentResponse.security_headers()
             ]
    end
  end

  describe "the API docs" do
    @pages ~w(get_import_rewrites_id_files_file_id.md get_tasks_id_attachments_attachment_id.md)

    # The value the header table of a docs page's 200 section gives for each
    # header, by its lower-case name.
    defp documented_headers(page) do
      text = "docs/api" |> Path.join(page) |> File.read!()
      [_, rest] = String.split(text, "\n### Success (200 OK)\n")
      [success | _] = String.split(rest, "\n### ", parts: 2)

      for [_, name, value] <- Regex.scan(~r/^\| `([A-Za-z-]+)` \| (.+) \|$/m, success),
          into: %{},
          do: {String.downcase(name), value}
    end

    test "name the charset a JSON file is sent with" do
      sent = AttachmentResponse.served_content_type("application/json")

      for page <- @pages, do: assert(documented_headers(page)["content-type"] =~ "`#{sent}`")
    end

    test "list every security header a file is sent with, and its value" do
      for page <- @pages, {name, value} <- AttachmentResponse.security_headers() do
        assert documented_headers(page)[name] == "`#{value}`", "#{page} misses #{name}"
      end
    end
  end

  describe "the OpenAPI contract" do
    # Each download operation's path in the spec, with the docs page that
    # describes the same route.
    @downloads %{
      "/api/import_rewrites/{id}/files/{file_id}" => "get_import_rewrites_id_files_file_id.md",
      "/api/tasks/{id}/attachments/{attachment_id}" => "get_tasks_id_attachments_attachment_id.md"
    }

    defp contract, do: "priv/openapi/stride-api.json" |> File.read!() |> Jason.decode!()

    defp contract_success(path), do: contract()["paths"][path]["get"]["responses"]["200"]

    # The description of each header a download operation's 200 response lists,
    # by the header's name.
    defp contract_headers(path) do
      for {name, header} <- contract_success(path)["headers"],
          into: %{},
          do: {name, header["description"]}
    end

    test "both download operations document every security header AttachmentResponse sends" do
      for path <- Map.keys(@downloads),
          {name, value} <- AttachmentResponse.security_headers() do
        assert contract_headers(path)[name] in [value, "Always #{value}."],
               "GET #{path} does not document #{name}: #{value}"
      end
    end

    # OpenAPI ignores a Content-Type entry among a response's headers, so the
    # contract gives that one in the response's description instead.
    test "both download operations name the same headers as their docs page" do
      for {path, page} <- @downloads do
        documented = page |> documented_headers() |> Map.delete("content-type")

        assert path |> contract_headers() |> Map.keys() |> Enum.sort() ==
                 documented |> Map.keys() |> Enum.sort(),
               "GET #{path} and #{page} name different headers"
      end
    end

    test "both download operations say what a HEAD gets" do
      for path <- Map.keys(@downloads) do
        assert contract_success(path)["description"] =~
                 "A HEAD gets the same headers and no body.",
               "GET #{path} does not mention HEAD"
      end
    end

    # Every operation shares one 406 response, and the downloads are the ones
    # KanbanWeb.Plugs.AttachmentDownloadAccept lets serve any Accept header.
    test "the shared 406 response leaves both download operations out of its Accept rule" do
      description = contract()["components"]["responses"]["NotAcceptable"]["description"]
      assert description =~ "A file download serves any Accept header"

      for path <- Map.keys(@downloads) do
        assert description =~ contract()["paths"][path]["get"]["operationId"]
      end
    end
  end
end
