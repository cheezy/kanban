defmodule Kanban.Imports.Sources.JiraCloud.Normalize.FilesTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.HiddenFiles
  alias Kanban.Imports.Sources.JiraCloud.Normalize
  alias Kanban.Imports.Sources.JiraCloud.Normalize.Files
  alias Kanban.JiraFixtures

  @visibility %{"type" => "role", "value" => "Administrators"}

  defp attachment(id, filename), do: %{external_id: id, filename: filename}

  defp media(alt, attrs \\ %{}) do
    %{
      "type" => "mediaSingle",
      "content" => [
        %{"type" => "media", "attrs" => Map.merge(%{"type" => "file", "alt" => alt}, attrs)}
      ]
    }
  end

  # A media node with the id Jira's media store gives the file.
  defp file(name, media_id), do: media(name, %{"id" => media_id})

  defp text(text),
    do: %{"type" => "paragraph", "content" => [%{"type" => "text", "text" => text}]}

  # Texts parted by a line break and by the end of a paragraph, alone and with
  # text on the lines around them.
  defp split_over_lines(parts) do
    for texts <- [parts, ["Look at"] ++ parts ++ ["Thanks"]],
        nodes <- [[broken(texts)], Enum.map(texts, &text/1)],
        do: nodes
  end

  defp broken(texts) do
    nodes = Enum.map(texts, &%{"type" => "text", "text" => &1})
    %{"type" => "paragraph", "content" => Enum.intersperse(nodes, %{"type" => "hardBreak"})}
  end

  defp card(url), do: %{"type" => "inlineCard", "attrs" => %{"url" => url}}

  # A worklog list as an issue's fields hold it, of `total` in all.
  defp worklogs(list, total \\ nil),
    do: %{"worklogs" => list, "total" => total || length(list)}

  defp doc(nodes), do: %{"type" => "doc", "version" => 1, "content" => List.wrap(nodes)}

  defp comment(id, nodes), do: %{"id" => id, "body" => doc(nodes)}
  defp hidden(id, nodes), do: id |> comment(nodes) |> Map.put("visibility", @visibility)

  defp mark(attachments, comments, opts \\ []) do
    fields = Map.new([:description, :environment, :worklog], &{Atom.to_string(&1), opts[&1]})
    Files.mark(attachments, comments, fields, Keyword.get(opts, :complete?, true))
  end

  # The ids of the restricted attachments.
  defp restricted(attachments, comments, opts \\ []) do
    for %{restricted?: true, external_id: id} <- mark(attachments, comments, opts), do: id
  end

  # What the restricted text of an issue points at on others.
  defp elsewhere_ids(attachments, comments, fields),
    do: Files.elsewhere(attachments, comments, fields).hidden_file_ids

  defp elsewhere_marks(attachments, comments),
    do: Files.elsewhere(attachments, comments, %{}).hidden_file_marks

  describe "elsewhere/3" do
    test "marks what restricted text names, embeds or links to as an archive" do
      zip = card("https://x.atlassian.net/secure/attachmentzip/50002.zip")

      for {nodes, mark} <- [
            {text("See zqother.txt"), HiddenFiles.mark(:name, "zqother.txt")},
            {media("ZQother.txt"), HiddenFiles.mark(:name, "zqother.txt")},
            {media("zqother"), HiddenFiles.mark(:name, "zqother")},
            {card("https://x.io/a%20b.txt"), HiddenFiles.mark(:name, "a b.txt")},
            {text("attachment 770021"), HiddenFiles.mark(:number, "770021")},
            {zip, HiddenFiles.mark(:issue, "50002")}
          ] do
        assert mark in elsewhere_marks([], [hidden("9", nodes)])
        assert elsewhere_marks([], [comment("9", nodes)]) == []
      end
    end

    test "marks a name that is partly formatted on any line" do
      parts = [
        %{"type" => "text", "text" => "Q3 "},
        %{"type" => "text", "text" => "Pay.txt", "marks" => [%{"type" => "strong"}]}
      ]

      name = %{"type" => "paragraph", "content" => parts}
      break = %{"type" => "text", "text" => "Look at"}
      list = %{"type" => "listItem", "content" => [name]}

      for nodes <- [
            [name],
            [text("Look at this"), name],
            [%{"type" => "bulletList", "content" => [list, list]}],
            %{"type" => "paragraph", "content" => [break, %{"type" => "hardBreak"} | parts]}
          ] do
        assert HiddenFiles.mark(:name, "q3 pay.txt") in elsewhere_marks([], [hidden("9", nodes)])
      end
    end

    test "marks a name that is split over two lines" do
      for parts <- [["See Q3 ", "Pay.txt"], ["See Q3", "Pay.txt"], ["Q3 Pa", "y.txt"]],
          nodes <- split_over_lines(parts) do
        assert HiddenFiles.mark(:name, "q3 pay.txt") in elsewhere_marks([], [hidden("9", nodes)])
      end
    end

    test "leaves out its own files, and one a visible comment shows too" do
      own = [attachment("1", "Image.png")]
      shown = file("deleted.png", "m1")
      name = HiddenFiles.mark(:name, "image.png")
      refute name in elsewhere_marks(own, [hidden("9", media("image.png"))])
      assert name in elsewhere_marks([], [hidden("9", media("image.png"))])
      assert elsewhere_marks(own, [hidden("9", shown), comment("8", shown)]) == []
      refute elsewhere_marks(own, [hidden("9", shown)]) == []
    end

    test "gives the ids restricted text links to that the issue does not list" do
      link = &card("https://x.atlassian.net/rest/api/3/attachment/content/#{&1}")

      comments = [
        hidden("9", [link.("11"), link.("20"), link.("20"), card("https://x/attachmentzip/1")]),
        comment("8", link.("30"))
      ]

      worklog = %{"visibility" => @visibility, "comment" => doc(link.("40"))}
      fields = %{"description" => doc(link.("50")), "worklog" => worklogs([worklog])}
      files = [attachment("11", "a.txt")]

      assert elsewhere_ids(files, comments, fields) == ["20", "40"]
      assert elsewhere_ids([], comments, fields) == ["11", "20", "40"]
      assert elsewhere_ids(files, nil, %{}) == []
    end
  end

  describe "mark/4 on a file a restricted comment points at" do
    test "a file only a restricted comment shows is restricted" do
      files = [attachment("1", "secret.png"), attachment("2", "plain.png")]
      assert restricted(files, [hidden("9", media("secret.png"))]) == ["1"]
    end

    test "a file only a restricted comment names in its text is restricted" do
      files = [attachment("1", "secret.txt"), attachment("2", "plain.txt")]
      assert restricted(files, [hidden("9", text("See Secret.TXT."))]) == ["1"]
    end

    test "so is one whose name the comment writes in another letter case" do
      for {name, words} <- [
            {"zqs1 ΟΔΟΣ.txt", "zqs1 οδος.txt"},
            {"zqs2 οδος.txt", "zqs2 ΟΔΟΣ.txt"},
            {"zqs3 straße.txt", "zqs3 STRASSE.txt"},
            {"zqs4 İzmir.txt", "zqs4 izmir.txt"}
          ] do
        assert restricted([attachment("1", name)], [hidden("9", text(words))]) == ["1"]
      end
    end

    test "so is one named without its extension, or by its number" do
      files = [
        attachment("10234", "Salaries-2026.csv"),
        attachment("10235", "給与.xlsx"),
        attachment("10236", "log.txt")
      ]

      for {words, ids} <- [
            {"See the salaries-2026 file.", ["10234"]},
            {"See old_salaries-2026!", ["10234"]},
            {"10234", ["10234"]},
            {"Attachment #10235, please", ["10235"]},
            {"最新の給与を確認", ["10235"]},
            # Part of a longer word or number, and too short a name.
            {"salaries-20267 and 102345 in the log", []}
          ] do
        assert restricted(files, [hidden("9", text(words))]) == ids
      end
    end

    test "a file only a restricted comment links to is restricted" do
      link = card("https://x.atlassian.net/rest/api/3/attachment/content/11")
      files = [attachment("11", "a.txt"), attachment("1", "b.txt"), attachment("111", "c.txt")]
      assert restricted(files, [hidden("9", link)]) == ["11"]
    end

    test "an internal note counts as a restricted comment" do
      note = "9" |> comment(media("secret.png")) |> Map.put("jsdPublic", false)
      assert restricted([attachment("1", "secret.png")], [note]) == ["1"]
    end

    test "a restricted worklog counts, and a visible one makes a file visible" do
      files = [attachment("1", "secret.png")]
      worklog = %{"comment" => doc(file("secret.png", "m1"))}
      hidden_worklog = Map.put(worklog, "visibility", @visibility)

      assert restricted(files, [], worklog: worklogs([hidden_worklog])) == ["1"]
      hidden = hidden("9", file("secret.png", "m1"))
      assert restricted(files, [hidden], worklog: worklogs([worklog])) == []
    end

    test "a file a visible comment, the description or the environment shows too is visible" do
      files = [attachment("1", "both.png")]
      both = file("both.png", "m1")
      hidden = hidden("9", both)

      assert restricted(files, [hidden]) == ["1"]
      assert restricted(files, [hidden, comment("8", both)]) == []
      assert restricted(files, [hidden], description: doc(both)) == []
      assert restricted(files, [hidden], environment: doc(both)) == []
    end

    test "a visible comment that shows another file of the same name opens nothing" do
      files = [attachment("22", "image.txt")]
      hidden = hidden("9", file("image.txt", "m22"))

      # The visible one was deleted since, or its media id is not known.
      for stale <- [file("image.txt", "m21"), media("image.txt"), file("other.txt", "m22")] do
        assert restricted(files, [comment("8", stale), hidden]) == ["22"]
        assert restricted(files, [hidden], description: doc(stale)) == ["22"]
        assert restricted(files, [hidden], worklog: worklogs([%{"comment" => stale}])) == ["22"]
      end

      unknown = hidden("9", media("image.txt"))
      assert restricted(files, [comment("8", media("image.txt")), unknown]) == ["22"]
    end

    test "a public file's node is passed over, but not a link on it or a name beside it" do
      files = [attachment("1", "both.png"), attachment("2", "secret.png")]
      both = file("both.png", "m1")
      url = "https://x.atlassian.net/rest/api/3/attachment/content/2"
      [node] = both["content"]
      linked = Map.put(node, "marks", [%{"type" => "link", "attrs" => %{"href" => url}}])

      assert restricted(files, [comment("8", both), hidden("9", linked)]) == ["2"]

      assert restricted(files, [comment("8", both), hidden("9", [both, text("both.png")])]) == [
               "1"
             ]
    end

    test "a visible name or link opens no file, whatever the restricted comment does with it" do
      files = [attachment("1", "report.pdf"), attachment("2", "final report.pdf")]

      visible = [
        text("see report.pdf."),
        text("https://other.example/x/report.pdf"),
        text("report.pdf.zip"),
        card("https://x.atlassian.net/rest/api/3/attachment/content/1"),
        media("final report.pdf")
      ]

      for node <- visible, hidden <- [media("report.pdf"), text("report.pdf")] do
        assert "1" in restricted(files, [hidden("9", hidden), comment("8", node)])
        assert "1" in restricted(files, [hidden("9", hidden)], description: doc(node))
      end
    end

    test "a name is found when only part of it is formatted" do
      bold = %{"type" => "text", "text" => "secret", "marks" => [%{"type" => "strong"}]}
      parts = [bold, %{"type" => "text", "text" => ".png"}]

      hidden = hidden("9", %{"type" => "paragraph", "content" => parts})
      assert restricted([attachment("1", "secret.png")], [hidden]) == ["1"]
    end

    test "a name is found when it is split over lines" do
      files = [attachment("1", "salary-review 3.png")]

      for parts <- [
            ["salary-", "review 3.png"],
            ["See salary-review", "3.png"],
            ["See salary-review ", "3.png"],
            ["salary", "-review", " 3.png"]
          ],
          nodes <- split_over_lines(parts) do
        assert restricted(files, [hidden("9", nodes)]) == ["1"]
      end
    end

    test "a link is read by the id in it, or by its name with its escapes decoded" do
      files = [attachment("11", "my file.png"), attachment("12", "plain.png")]

      for path <- [
            "/secure/thumbnail/11/_t.png",
            "/browse/PAY-1?focusedAttachmentId=11",
            "/login?to=%2Fsecure%2Fattachment%2F11%2Fx",
            "/wiki/My%20File.png",
            "/x/%zz/my%20file.png",
            "/x/my+file.png",
            "/x/my%2520file.png"
          ] do
        link = card("https://x.atlassian.net" <> path)
        assert restricted(files, [hidden("9", link)]) == ["11"]
      end
    end

    test "names match whatever their quotes and dashes" do
      files = [
        attachment("1", "Ann's \"pay\".txt"),
        attachment("2", "pay -- 2026.txt"),
        attachment("3", "plain.txt")
      ]

      hidden = hidden("9", text("Ann\u2019s \u201Cpay\u201D.txt and pay \u2013 2026.txt"))
      assert restricted(files, [hidden]) == ["1", "2"]
    end

    test "names match whatever their spaces, composition and case" do
      files = [
        attachment("1", "Screen 7.39\u202FPM.png"),
        attachment("2", "re\u0301sume\u0301.txt"),
        attachment("3", "\u2708\uFE0Ftrip.txt")
      ]

      comments = [
        hidden("9", [
          media("screen 7.39 pm.png"),
          text("r\u00E9sume\u200B\u0301.txt"),
          text("\u2708trip.txt")
        ])
      ]

      assert restricted(files, comments) == ["1", "2", "3"]
    end

    test "a file named like a word of the document format is not pointed at by it" do
      files =
        for {name, id} <- Enum.with_index(~w(text doc paragraph panel info strong)),
            do: attachment("#{id}", name)

      bold = %{"type" => "text", "text" => "hi", "marks" => [%{"type" => "strong"}]}
      attrs = %{"panelType" => "info"}
      panel = %{"type" => "panel", "attrs" => attrs, "content" => [bold]}

      assert restricted(files, [hidden("9", [text("hi"), panel])]) == []
      assert restricted(files, [hidden("9", text("the doc"))]) == ["1"]
    end

    test "files that share a name a restricted comment points at are all restricted" do
      files = [attachment("1", "image.png"), attachment("2", "image.png")]
      comments = [hidden("9", media("image.png")), comment("8", media("image.png"))]

      assert restricted(files, comments) == ["1", "2"]
    end
  end

  describe "mark/4 when a restricted comment may point at a file that cannot be told" do
    setup do
      %{
        files: [attachment("1", "loose.png"), attachment("2", "shown.png")],
        visible: comment("8", media("shown.png"))
      }
    end

    test "every file is restricted, one a visible comment shows too", ctx do
      unnamed = hidden("9", media(nil))
      renamed = hidden("9", media("old-name.png"))
      odd = %{"id" => "9", "body" => [1], "visibility" => @visibility}

      for hidden <- [unnamed, renamed, odd] do
        assert restricted(ctx.files, [ctx.visible, hidden]) == ["1", "2"]
      end
    end

    test "so is every file when more files are shown by a name than have it", ctx do
      hidden = hidden("9", file("shown.png", "m2"))
      other = comment("8", file("shown.png", "m1"))
      assert restricted(ctx.files, [other, hidden]) == ["1", "2"]

      both = hidden("9", [file("shown.png", "m1"), file("shown.png", "m2")])
      assert restricted(ctx.files, [both]) == ["1", "2"]

      # As many as have it, or the same one twice, can be told.
      again = comment("7", file("shown.png", "m2"))
      assert restricted(ctx.files, [hidden]) == ["2"]
      assert restricted(ctx.files, [again, hidden]) == []
      two = [attachment("3", "shown.png") | ctx.files]
      assert restricted(two, [other, hidden]) == ["3", "2"]
    end

    test "a file with no name that a visible comment shows too does not", ctx do
      unnamed = file(nil, "m3")
      assert restricted(ctx.files, [comment("8", unnamed), hidden("9", unnamed)]) == []
    end

    test "so does a link to a file the issue does not list", ctx do
      for url <- [
            "https://x.atlassian.net/rest/api/3/attachment/content/999",
            "https://x.atlassian.net/secure/attachmentzip/10001.zip",
            "https://api.media.atlassian.com/file/0a1b/binary",
            "https://media-cdn.atlassian.com/file/0a1b"
          ] do
        assert restricted(ctx.files, [ctx.visible, hidden("9", card(url))]) == ["1", "2"]
      end

      browse = hidden("9", card("https://x.atlassian.net/browse/PAY-1"))
      assert restricted(ctx.files, [ctx.visible, browse]) == []
    end

    test "comments that were not all read count the same", ctx do
      assert restricted(ctx.files, [ctx.visible], complete?: false) == ["1", "2"]
    end

    test "worklogs that were not all read count the same", ctx do
      worklog = %{"comment" => doc(text("Fixed"))}

      for cut_short <- [worklogs([worklog], 21), %{"worklogs" => [worklog]}, 1] do
        assert restricted(ctx.files, [ctx.visible], worklog: cut_short) == ["1", "2"]
      end

      assert restricted(ctx.files, [ctx.visible], worklog: worklogs([worklog])) == []
    end

    test "a picture from another site does not", ctx do
      external = hidden("9", media("far.png", %{"type" => "external", "url" => "https://x.io/a"}))
      assert restricted(ctx.files, [ctx.visible, external]) == []
    end
  end

  describe "mark/4 on visible files" do
    test "with no restricted comment every file is visible" do
      files = [attachment("1", "a.png"), attachment("2", nil), attachment("3", "a.png")]
      assert restricted(files, [comment("8", media(nil))]) == []
    end

    test "the comment is the one visible comment that shows the file" do
      files =
        for {id, name} <- [{"1", "one.png"}, {"2", "two.png"}, {"3", "desc.png"}, {"4", "x"}],
            do: attachment(id, name)

      comments = [
        comment("8", [media("one.png"), media("two.png"), media("desc.png")]),
        comment("7", media("two.png"))
      ]

      marked = mark(files, comments, description: doc(media("desc.png")))
      assert Enum.map(marked, & &1.comment_external_id) == ["8", nil, nil, nil]
    end

    test "a restricted file never names a comment" do
      assert [%{restricted?: true, comment_external_id: nil}] =
               mark([attachment("1", "a.png")], [hidden("9", media("a.png"))])
    end

    test "malformed comments and fields raise nothing" do
      assert [%{restricted?: false}] =
               Files.mark([attachment("1", "a.png")], [nil, 3, %{}], %{"description" => 1}, true)

      odd = for body <- [%{"content" => 1}, %{"text" => %{}}, "%", 3], do: hidden("9", body)
      assert [%{restricted?: false}] = mark([attachment("1", "a.png")], odd)

      assert Files.mark([], :none, %{}, false) == []
    end
  end

  describe "on a recorded issue" do
    setup do
      issue =
        "search_jql_media_and_cut_short"
        |> JiraFixtures.load!()
        |> Map.fetch!("issues")
        |> Enum.find(&(&1["key"] == "STRA-17"))

      %{issue: issue, ctx: Normalize.context(site_url: "https://example-site.atlassian.net")}
    end

    test "only the file its restricted comment names is restricted", %{issue: issue, ctx: ctx} do
      {:ok, item} = Normalize.issue(issue, ctx)
      by_id = Map.new(item.attachments, &{&1.external_id, &1})

      assert for({id, %{restricted?: true}} <- by_id, do: id) == ["10011"]
      assert by_id["10019"].comment_external_id == "10067"
      assert by_id["10018"].comment_external_id == nil
    end

    test "another issue's file a restricted comment links to is kept by its id", context do
      %{issue: issue, ctx: ctx} = context
      link = card("https://example-site.atlassian.net/rest/api/3/attachment/content/555")
      issue = put_in(issue, ["fields", "comment", "comments"], [hidden("9", link)])

      assert {:ok, %{hidden_file_ids: ["555"]}} = Normalize.issue(issue, ctx)
    end

    test "a cut-short comment list leaves no file visible", %{issue: issue, ctx: ctx} do
      {:ok, item} =
        issue |> put_in(["fields", "comment", "total"], 900) |> Normalize.issue(ctx)

      assert item.attachments != []
      assert Enum.all?(item.attachments, & &1.restricted?)
    end
  end
end
