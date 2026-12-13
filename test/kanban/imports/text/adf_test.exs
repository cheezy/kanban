defmodule Kanban.Imports.Text.AdfTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.Text.Adf

  doctest Adf

  @zero %{unknown_nodes: 0, unmatched_media: 0, macros: 0}

  defp text_of(content), do: content |> doc() |> Adf.to_text()

  defp doc(content), do: %{"type" => "doc", "version" => 1, "content" => content}

  defp n(type, content \\ [], attrs \\ %{}),
    do: %{"type" => type, "content" => content, "attrs" => attrs}

  defp t(text, marks \\ []),
    do: %{"type" => "text", "text" => text, "marks" => Enum.map(marks, &mark/1)}

  defp mark({type, attrs}), do: %{"type" => type, "attrs" => attrs}
  defp mark(type), do: %{"type" => type}
  defp p(text) when is_binary(text), do: n("paragraph", [t(text)])
  defp p(content), do: n("paragraph", content)
  defp li(content), do: n("listItem", content)
  defp leaf(type, attrs), do: %{"type" => type, "attrs" => attrs}

  defp media(alt),
    do: leaf("media", %{"type" => "file", "id" => "f-1", "collection" => "", "alt" => alt})

  defp cell(text, attrs \\ %{}), do: n("tableCell", [p(text)], attrs)
  defp row(cells), do: n("tableRow", cells)

  defp assert_cases(cases) do
    for {label, input, opts, expected_text, expected_counts} <- cases do
      {text, counts} = Adf.convert(input, opts)
      assert text == expected_text, "#{label}: got #{inspect(text)}"
      assert counts == Map.merge(@zero, expected_counts), "#{label}: counts #{inspect(counts)}"
    end
  end

  describe "Appendix B" do
    test "Each Appendix B node converts as the table says" do
      eleven = Enum.map(1..11, &cell("c#{&1}"))

      assert_cases([
        {"paragraph", doc([p("a"), p("b")]), [], "a\n\nb", %{}},
        {"heading 1", doc([n("heading", [t("Title")], %{"level" => 1})]), [], "# Title", %{}},
        {"heading 3", doc([n("heading", [t("Sub")], %{"level" => 3})]), [], "### Sub", %{}},
        {"bulletList", doc([n("bulletList", [li([p("a")]), li([p("b")])])]), [], "- a\n- b", %{}},
        {"orderedList", doc([n("orderedList", [li([p("a")]), li([p("b")])])]), [], "1. a\n2. b",
         %{}},
        {"orderedList order",
         doc([n("orderedList", [li([p("a")]), li([p("b")])], %{"order" => 3})]), [], "3. a\n4. b",
         %{}},
        {"nested listItem",
         doc([n("bulletList", [li([p("a"), n("bulletList", [li([p("b")])])])])]), [],
         "- a\n  - b", %{}},
        {"taskList",
         doc([
           n("taskList", [
             n("taskItem", [t("todo")], %{"state" => "TODO"}),
             n("taskItem", [t("done")], %{"state" => "DONE"})
           ])
         ]), [], "- [ ] todo\n- [x] done", %{}},
        {"nested taskList",
         doc([
           n("taskList", [
             n("taskItem", [t("a")], %{"state" => "TODO"}),
             n("taskList", [n("taskItem", [t("b")], %{"state" => "DONE"})])
           ])
         ]), [], "- [ ] a\n  - [x] b", %{}},
        {"codeBlock with language",
         doc([n("codeBlock", [t("x = 1\ny = 2")], %{"language" => "elixir"})]), [],
         "```elixir\nx = 1\ny = 2\n```", %{}},
        {"codeBlock without language", doc([n("codeBlock", [t("plain")])]), [], "```\nplain\n```",
         %{}},
        {"blockquote", doc([n("blockquote", [p("a"), p("b")])]), [], "> a\n>\n> b", %{}},
        {"panel info", doc([n("panel", [p("Heads up")], %{"panelType" => "info"})]), [],
         "> **Note:** Heads up", %{}},
        {"panel note", doc([n("panel", [p("Mind it")], %{"panelType" => "note"})]), [],
         "> **Note:** Mind it", %{}},
        {"panel warning", doc([n("panel", [p("Careful")], %{"panelType" => "warning"})]), [],
         "> **Note:** Careful", %{}},
        {"panel error", doc([n("panel", [p("Broken")], %{"panelType" => "error"})]), [],
         "> **Note:** Broken", %{}},
        {"panel success, two paragraphs",
         doc([n("panel", [p("Done"), p("Really")], %{"panelType" => "success"})]), [],
         "> **Note:** Done\n>\n> Really", %{}},
        {"panel custom drops colour",
         doc([n("panel", [p("x")], %{"panelType" => "custom", "panelColor" => "#ff0000"})]), [],
         "> **Note:** x", %{}},
        {"decisionList",
         doc([n("decisionList", [n("decisionItem", [t("Ship it")], %{"state" => "DECIDED"})])]),
         [], "- Decision: Ship it", %{}},
        {"layoutSection",
         doc([
           n("layoutSection", [n("layoutColumn", [p("left")]), n("layoutColumn", [p("right")])])
         ]), [], "left\n\nright", %{}},
        {"bodiedExtension",
         doc([n("bodiedExtension", [p("inside")], %{"extensionKey" => "details"})]), [], "inside",
         %{}},
        {"extension", doc([leaf("extension", %{"extensionKey" => "toc"})]), [], "[macro: toc]",
         %{macros: 1}},
        {"inlineExtension",
         doc([p([t("see "), leaf("inlineExtension", %{"extensionKey" => "jira"})])]), [],
         "see [macro: jira]", %{macros: 1}},
        {"placeholder", doc([p([t("a"), leaf("placeholder", %{"text" => "Type here"})])]), [],
         "a", %{}},
        {"rule", doc([p("a"), %{"type" => "rule"}, p("b")]), [], "a\n\n---\n\nb", %{}},
        {"table", doc([n("table", [row([cell("h1"), cell("h2")]), row([cell("a"), cell("b")])])]),
         [], "| h1 | h2 |\n| --- | --- |\n| a | b |", %{}},
        {"table tableHeader",
         doc([
           n("table", [
             row([n("tableHeader", [p("H")]), n("tableHeader", [p("I")])]),
             row([cell("a"), cell("b")])
           ])
         ]), [], "| H | I |\n| --- | --- |\n| a | b |", %{}},
        {"table colspan repeated",
         doc([n("table", [row([cell("h1"), cell("h2")]), row([cell("ab", %{"colspan" => 2})])])]),
         [], "| h1 | h2 |\n| --- | --- |\n| ab | ab |", %{}},
        {"table rowspan repeated",
         doc([
           n("table", [
             row([cell("h1"), cell("h2")]),
             row([cell("x", %{"rowspan" => 2}), cell("b")]),
             row([cell("c")])
           ])
         ]), [], "| h1 | h2 |\n| --- | --- |\n| x | b |\n| x | c |", %{}},
        {"table wider than 10 columns", doc([n("table", [row(eleven), row(eleven)])]), [],
         Enum.map_join(1..11, " | ", &"c#{&1}") <> "\n" <> Enum.map_join(1..11, " | ", &"c#{&1}"),
         %{}},
        {"strong", doc([p([t("b", ["strong"])])]), [], "**b**", %{}},
        {"em", doc([p([t("i", ["em"])])]), [], "_i_", %{}},
        {"code mark", doc([p([t("x()", ["code"])])]), [], "`x()`", %{}},
        {"strike", doc([p([t("old", ["strike"])])]), [], "~~old~~", %{}},
        {"link", doc([p([t("site", [{"link", %{"href" => "https://example.com"}}])])]), [],
         "[site](https://example.com)", %{}},
        {"marks combined in fixed order",
         doc([p([t("x", [{"link", %{"href" => "https://e.x"}}, "strong", "em"])])]), [],
         "[**_x_**](https://e.x)", %{}},
        {"dropped marks",
         doc([
           p([
             t("plain", [
               "underline",
               {"textColor", %{"color" => "#f00"}},
               {"backgroundColor", %{"color" => "#0f0"}},
               {"subsup", %{"type" => "sub"}}
             ])
           ])
         ]), [], "plain", %{}},
        {"mention with @",
         doc([p([leaf("mention", %{"id" => "1", "text" => "@Test Importer"})])]), [],
         "@Test Importer", %{}},
        {"mention without @", doc([p([leaf("mention", %{"id" => "1", "text" => "Jane Doe"})])]),
         [], "@Jane Doe", %{}},
        {"emoji unicode", doc([p([leaf("emoji", %{"shortName" => ":smile:", "text" => "😄"})])]),
         [], "😄", %{}},
        {"emoji shortName", doc([p([leaf("emoji", %{"shortName" => ":party-parrot:"})])]), [],
         ":party-parrot:", %{}},
        {"inlineCard",
         doc([p([leaf("inlineCard", %{"url" => "https://jira.example/browse/PAY-1"})])]), [],
         "https://jira.example/browse/PAY-1", %{}},
        {"blockCard", doc([leaf("blockCard", %{"url" => "https://example.com/b"})]), [],
         "https://example.com/b", %{}},
        {"embedCard", doc([leaf("embedCard", %{"url" => "https://example.com/e"})]), [],
         "https://example.com/e", %{}},
        {"mediaSingle copied", doc([n("mediaSingle", [media("a.png")])]),
         [media: %{"a.png" => :attached}], "[image: a.png] (attached)", %{}},
        {"mediaSingle not copied", doc([n("mediaSingle", [media("a.png")])]),
         [media: %{"a.png" => {:link, "https://jira.example/a"}}],
         "[image: a.png](https://jira.example/a)", %{}},
        {"mediaGroup", doc([n("mediaGroup", [media("r.pdf"), media("s.png")])]), [],
         "[file: r.pdf] (attached)\n[image: s.png] (attached)", %{}},
        {"media without extension under mediaSingle", doc([n("mediaSingle", [media("diagram")])]),
         [], "[image: diagram] (attached)", %{}},
        {"bare media", doc([media("notes.txt")]), [], "[file: notes.txt] (attached)", %{}},
        {"mediaInline",
         doc([p([t("see "), leaf("mediaInline", %{"type" => "file", "alt" => "spec.docx"})])]),
         [], "see [file: spec.docx] (attached)", %{}},
        {"external media",
         doc([
           n("mediaSingle", [
             leaf("media", %{"type" => "external", "url" => "https://i.example/x.png"})
           ])
         ]), [], "[image](https://i.example/x.png)", %{}},
        {"status", doc([p([leaf("status", %{"text" => "DONE", "color" => "green"})])]), [],
         "[DONE]", %{}},
        {"date string", doc([p([leaf("date", %{"timestamp" => "1765497600000"})])]), [],
         "2025-12-12", %{}},
        {"date integer", doc([p([leaf("date", %{"timestamp" => 0})])]), [], "1970-01-01", %{}},
        {"expand", doc([n("expand", [p("body")], %{"title" => "More"})]), [], "**More**\n\nbody",
         %{}},
        {"nestedExpand", doc([n("nestedExpand", [p("inner")], %{"title" => "Inner"})]), [],
         "**Inner**\n\ninner", %{}},
        {"expand without title", doc([n("expand", [p("body")])]), [], "body", %{}},
        {"hardBreak", doc([p([t("a"), %{"type" => "hardBreak"}, t("b")])]), [], "a\nb", %{}},
        {"hardBreak in list item",
         doc([n("bulletList", [li([p([t("a"), %{"type" => "hardBreak"}, t("b")])])])]), [],
         "- a\n  b", %{}},
        {"unknown node", doc([n("mysteryBlock", [p("kept")])]), [], "kept", %{unknown_nodes: 1}},
        {"text not escaped", doc([p("# not a heading"), p("- not a list | [x]")]), [],
         "# not a heading\n\n- not a list | [x]", %{}}
      ])
    end

    test "converts a description from the Jira fixture" do
      description =
        "search_jql_media_and_cut_short"
        |> Kanban.JiraFixtures.load!()
        |> Map.fetch!("issues")
        |> hd()
        |> get_in(["fields", "description"])

      assert {text, @zero} = Adf.convert(description)

      assert text ==
               "In progress story with comments, worklogs and attachments. " <>
                 "In progress story with comments, worklogs and attachments.\n\n" <>
                 "[image: photo.jpeg] (attached)\n\n" <>
                 "[image: Screenshot 2026-12-11 at 7.37.14 PM.png] (attached)"
    end

    test "to_text/1 returns the text alone" do
      assert text_of([p("hello")]) == "hello"
    end
  end

  describe "code fences" do
    test "A code block holding a run of backticks" do
      cases = [
        {"no backticks", "plain", "```"},
        {"one backtick", "a`b", "```"},
        {"two backticks", "``", "```"},
        {"three backticks", "```", "````"},
        {"five backticks", "x ````` y", "``````"},
        {"run at the start", "````start", "`````"},
        {"run at the end", "end````", "`````"}
      ]

      for {label, code, fence} <- cases do
        text = text_of([n("codeBlock", [t(code)], %{"language" => "sh"})])
        assert text == "#{fence}sh\n#{code}\n#{fence}", "#{label}: got #{inspect(text)}"
      end
    end

    test "a backtick run split across two text nodes is measured whole" do
      text = text_of([n("codeBlock", [t("a``"), t("``b")])])
      assert text == "`````\na````b\n`````"
    end

    test "the language cannot break the fence line" do
      text = text_of([n("codeBlock", [t("x")], %{"language" => "py ```\nthon"})])
      assert text == "```python\nx\n```"
    end

    test "an inline code mark holding a backtick gets a longer fence" do
      assert text_of([p([t("a`b", ["code"])])]) == "``a`b``"
      assert text_of([p([t("`x", ["code"])])]) == "`` `x ``"
    end
  end

  describe "unknown and malformed nodes" do
    test "Unknown node type keeps its text" do
      assert_cases([
        {"unknown block holding paragraphs", doc([n("futureBlock", [p("one"), p("two")])]), [],
         "one\n\ntwo", %{unknown_nodes: 1}},
        {"unknown inline node", doc([p([t("a "), n("futureInline", [t("b")]), t(" c")])]), [],
         "a b c", %{unknown_nodes: 1}},
        {"unknown leaf with a text attribute",
         doc([leaf("futureLeaf", %{"text" => "leaf text"})]), [], "leaf text",
         %{unknown_nodes: 1}},
        {"missing type", doc([%{"content" => [p("x")]}]), [], "x", %{unknown_nodes: 1}},
        {"type that is not a string", doc([%{"type" => 42, "content" => [p("y")]}]), [], "y",
         %{unknown_nodes: 1}},
        {"list elements that are not maps", doc([42, nil, p("z")]), [], "z", %{unknown_nodes: 2}},
        {"content that is not a list", doc([%{"type" => "paragraph", "content" => "oops"}]), [],
         "", %{}},
        {"date with a junk timestamp", doc([p([leaf("date", %{"timestamp" => "soon"})])]), [], "",
         %{unknown_nodes: 1}},
        {"status with no text", doc([p([leaf("status", %{})])]), [], "", %{unknown_nodes: 1}},
        {"card with no url", doc([p([leaf("inlineCard", %{"data" => %{}})])]), [], "",
         %{unknown_nodes: 1}},
        {"text whose text is not a string", doc([p([%{"type" => "text", "text" => 5}])]), [], "",
         %{unknown_nodes: 1}},
        {"a document that is not a map", [1, 2], [], "", %{unknown_nodes: 1}},
        {"unknown child of a code block",
         doc([n("codeBlock", [t("a "), n("futureInline", [t("kept")]), t(" b")])]), [],
         "```\na kept b\n```", %{unknown_nodes: 1}},
        {"code block text whose text is not a string",
         doc([n("codeBlock", [t("x"), %{"type" => "text", "text" => 5}])]), [], "```\nx\n```",
         %{unknown_nodes: 1}}
      ])
    end
  end

  describe "media names" do
    test "A media node with no file name" do
      assert_cases([
        {"no alt under mediaSingle",
         doc([n("mediaSingle", [leaf("media", %{"type" => "file", "id" => "x"})])]), [],
         "[image] (attached)", %{unmatched_media: 1}},
        {"empty alt under mediaGroup", doc([n("mediaGroup", [media("")])]), [],
         "[file] (attached)", %{unmatched_media: 1}},
        {"name missing from the media map", doc([n("mediaSingle", [media("edited.png")])]),
         [media: %{"other.png" => :attached}], "[image] (attached)", %{unmatched_media: 1}},
        {"two unmatched nodes", doc([n("mediaGroup", [media(""), leaf("media", %{})])]), [],
         "[file] (attached)\n[file] (attached)", %{unmatched_media: 2}}
      ])
    end
  end

  describe "edge cases" do
    test "Deeply nested lists" do
      nested =
        Enum.reduce(11..0//-1, nil, fn level, inner ->
          children = if inner, do: [p("level #{level}"), inner], else: [p("level #{level}")]
          n("bulletList", [li(children)])
        end)

      lines = nested |> List.wrap() |> doc() |> Adf.to_text() |> String.split("\n")

      assert length(lines) == 12

      for {line, level} <- Enum.with_index(lines) do
        assert line == String.duplicate("  ", level) <> "- level #{level}"
      end

      mixed =
        doc([n("bulletList", [li([p("a"), n("orderedList", [li([p("b")]), li([p("c")])])])])])

      assert Adf.to_text(mixed) == "- a\n  1. b\n  2. c"

      deep =
        Enum.reduce(1..300, p("bottom"), fn _level, inner -> n("bulletList", [li([inner])]) end)

      # Past the depth limit the rest of the subtree is its text, counted once.
      {text, counts} = [deep] |> doc() |> Adf.convert()
      assert String.valid?(text)
      assert String.ends_with?(text, "bottom")
      assert counts == %{@zero | unknown_nodes: 1}
    end

    test "deep nesting keeps the output linear in the document" do
      levels = 5_000
      leaf = p("bottom")

      for wrap <- [
            &n("bulletList", [li([p("x"), &1])]),
            &n("blockquote", [p("x"), &1]),
            &n("panel", [p("x"), &1]),
            &n("futureBlock", [&1]),
            &p([n("futureInline", [&1])])
          ] do
        {text, counts} =
          1..levels
          |> Enum.reduce(leaf, fn _level, inner -> wrap.(inner) end)
          |> List.wrap()
          |> doc()
          |> Adf.convert()

        assert byte_size(text) < 30 * levels, "#{byte_size(text)} bytes"
        assert text =~ "bottom"
        assert counts.unknown_nodes >= 1
      end
    end

    test "An empty document" do
      for input <- [doc([]), nil, %{"type" => "doc"}, doc([n("paragraph")]), doc([n("table")])] do
        assert Adf.convert(input) == {"", @zero}, "input #{inspect(input)}"
      end
    end

    test "NUL bytes and invalid UTF-8 are removed" do
      assert text_of([p("a\0b" <> <<0xFF>> <> "c")]) == "abc"
      assert Adf.to_text("plain\0 string") == "plain string"
    end

    test "table spans are bounded" do
      huge =
        doc([
          n("table", [
            row([cell("x", %{"colspan" => 1_000_000, "rowspan" => 1_000_000})]),
            row([cell("y")])
          ])
        ])

      # The colspan is cut to 64 and the rowspan to the one row left, so the
      # second row's cell lands in column 65.
      assert huge |> Adf.to_text() |> String.split("\n") == [
               Enum.join(List.duplicate("x", 64) ++ [""], " | "),
               Enum.join(List.duplicate("x", 64) ++ ["y"], " | ")
             ]
    end

    test "a table whose repeated merged cells would be too large keeps each cell once" do
      # Every row spans 64 columns down to the last row, so laid out the grid
      # would repeat each cell across 64 columns and every row below it.
      staircase =
        doc([
          n(
            "table",
            Enum.map(1..400, fn _row ->
              row([cell("abcdefgh", %{"colspan" => 64, "rowspan" => 400})])
            end)
          )
        ])

      assert {text, @zero} = Adf.convert(staircase)
      assert text == "abcdefgh" |> List.duplicate(400) |> Enum.join("\n")

      # One cell with text big enough that repeating it 64 times is over the
      # budget is written once.
      long = String.duplicate("z", div(Adf.Table.max_expanded_bytes(), 64) + 1)

      wide =
        doc([n("table", [row([cell(long, %{"colspan" => 64})]), row([cell("a"), cell("b")])])])

      assert Adf.to_text(wide) == long <> "\na | b"
    end
  end

  describe "contract" do
    @alphabet [
      "a",
      "`",
      "``",
      "\0",
      <<0xFF>>,
      <<0xC3>>,
      "é",
      "😀",
      "\n",
      "\r",
      "|",
      "#",
      "]",
      " ",
      " "
    ]
    @types ~w(paragraph heading bulletList orderedList listItem taskList taskItem codeBlock blockquote panel
              decisionList decisionItem layoutSection layoutColumn extension bodiedExtension inlineExtension
              placeholder rule table tableRow tableCell tableHeader text mention emoji inlineCard blockCard
              embedCard mediaSingle mediaGroup media mediaInline status date expand nestedExpand hardBreak
              futureNode)
    @attr_keys ~w(level order state language panelType extensionKey title timestamp alt text shortName url
                  href colspan rowspan type)

    test "Property test: output is valid UTF-8 without NUL for generated documents" do
      :rand.seed(:exsss, {101, 102, 103})

      for iteration <- 1..500 do
        document = doc(Enum.map(1..Enum.random(0..4)//1, fn _ -> gen(5) end))

        opts = [
          media:
            Enum.random([
              nil,
              %{random_string() => :attached},
              %{random_string() => {:link, random_string()}}
            ])
        ]

        {text, counts} = Adf.convert(document, opts)

        assert String.valid?(text), "iteration #{iteration}: invalid UTF-8"
        refute String.contains?(text, <<0>>), "iteration #{iteration}: NUL byte"

        assert counts |> Map.values() |> Enum.all?(&(is_integer(&1) and &1 >= 0)),
               "iteration #{iteration}"
      end
    end

    defp gen(0), do: leaf_node()

    defp gen(depth) do
      case :rand.uniform(10) do
        1 ->
          Enum.random([nil, 42, "s", [], %{}])

        n when n <= 4 ->
          leaf_node()

        _ ->
          %{
            "type" => random_type(),
            "attrs" => random_attrs(),
            "content" => Enum.map(1..:rand.uniform(3), fn _ -> gen(depth - 1) end)
          }
      end
    end

    defp leaf_node do
      marks =
        Enum.take_random(
          [
            %{"type" => "strong"},
            %{"type" => "code"},
            %{"type" => "link", "attrs" => %{"href" => random_string()}}
          ],
          :rand.uniform(3) - 1
        )

      Enum.random([
        %{"type" => "text", "text" => random_string(), "marks" => marks},
        %{"type" => random_type(), "attrs" => random_attrs()}
      ])
    end

    defp random_type, do: Enum.random([nil | @types])

    defp random_attrs do
      @attr_keys
      |> Enum.take_random(:rand.uniform(4))
      |> Map.new(fn key -> {key, random_value()} end)
    end

    defp random_value do
      Enum.random([
        random_string(),
        :rand.uniform(20),
        -5,
        10_000_000_000_000,
        nil,
        ["x"],
        %{"y" => 1},
        "DONE"
      ])
    end

    defp random_string do
      Enum.map_join(1..:rand.uniform(8), fn _ -> Enum.random(@alphabet) end)
    end
  end
end
