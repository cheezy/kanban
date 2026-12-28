defmodule Kanban.CSVTest do
  use ExUnit.Case, async: true

  alias Kanban.CSV

  describe "neutralize_formula/1" do
    test "prefixes every formula trigger with a single quote" do
      for trigger <- ["=", "+", "-", "@", "\t", "\r"] do
        assert CSV.neutralize_formula(trigger <> "SUM(A1)") == "'" <> trigger <> "SUM(A1)"
      end
    end

    test "does so for a line feed, a full-width trigger and one after spaces" do
      for start <- ["\n", "＝", "＋", "－", "＠", " =", "   +", " \t", " ＝"] do
        assert CSV.neutralize_formula(start <> "SUM(A1)") == "'" <> start <> "SUM(A1)"
      end
    end

    test "does so for a trigger after blank or invisible characters" do
      for unseen <- [
            "\v",
            "\f",
            "\u00A0",
            "\u0085",
            "\u200B",
            "\u202E",
            "\u2060",
            "\u3000",
            "\uFEFF",
            "\u00AD",
            "\u034F",
            "\u115F",
            "\u180B",
            "\u2800",
            "\u3164",
            "\uFE0F",
            <<0xE0020::utf8>>,
            <<0xE0100::utf8>>
          ] do
        for start <- [unseen <> "=", " " <> unseen <> unseen <> "@"],
            do: assert(CSV.neutralize_formula(start <> "SUM(A1)") == "'" <> start <> "SUM(A1)")
      end
    end

    test "does so after a separator or a line break inside the cell" do
      for separator <- [";", "|", "\t", "\r", "\n", "\r\n", "; ", ";\u200B"] do
        [mark | unseen] = Regex.run(~r/^([;|\t\r\n]+)(.*)$/su, separator, capture: :all_but_first)

        assert CSV.neutralize_formula("Pay" <> separator <> "=1+1") ==
                 "Pay" <> mark <> "'" <> Enum.join(unseen) <> "=1+1"
      end

      assert CSV.neutralize_formula("=1;=2;x;-3") == "'=1;'=2;x;'-3"
      assert CSV.neutralize_formula("\t=1") == "'\t'=1"
      assert CSV.neutralize_formula(~s(x; "=1)) == ~s(x;' "=1)
      assert CSV.neutralize_formula(~s(x;"a"=1)) == ~s(x;"a"=1)
    end

    test "leaves ordinary and empty cells unchanged" do
      for cell <- [
            "  two spaces",
            " ",
            "a =1",
            "a; b | c\td\r\ne",
            ";",
            "\u200B",
            <<255, "=1">>,
            <<"a;", 255, "=1">>
          ],
          do: assert(CSV.neutralize_formula(cell) == cell)

      assert CSV.neutralize_formula("hello") == "hello"
      assert CSV.neutralize_formula("a=b") == "a=b"
      assert CSV.neutralize_formula("") == ""
    end
  end

  describe "encode_field/1" do
    test "renders nil as an empty cell and stringifies other terms" do
      assert CSV.encode_field(nil) == ""
      assert CSV.encode_field(42) == "42"
      assert CSV.encode_field(:work) == "work"
    end

    test "quotes cells containing commas, quotes, CR or LF and doubles quotes" do
      assert CSV.encode_field("a,b") == ~s("a,b")
      assert CSV.encode_field(~s(say "hi")) == ~s("say ""hi""")
      assert CSV.encode_field("line1\nline2") == ~s("line1\nline2")
      assert CSV.encode_field("a\rb") == ~s("a\rb")
    end

    test "quotes cells containing a semicolon or a tab" do
      assert CSV.encode_field("a;b") == ~s("a;b")
      assert CSV.encode_field("a\tb") == ~s("a\tb")
      assert CSV.encode_field("a|b") == "a|b"
    end

    test "no cell starts a formula for a spreadsheet that splits on semicolons" do
      for text <- [~s(x;=1+1), ~s(x";=1+1;"), ~s(x;"=1+1"), ~s(a,b;=1+1), "x\n=1+1;y"] do
        # Split on every semicolon and line break, with no regard for quoting.
        cells = ["PAY-1", text, "PAY"] |> CSV.encode_row() |> String.split(~r/[;\r\n]/)
        assert length(cells) > 1
        for cell <- cells, do: refute(cell =~ ~r/^["\s]*[=+\-@]/)
      end
    end

    test "neutralises before quoting, so a quoted formula stays inert" do
      assert CSV.encode_field(~s|=HYPERLINK("http://evil")|) ==
               ~s|"'=HYPERLINK(""http://evil"")"|
    end

    test "passes unicode through untouched" do
      assert CSV.encode_field("Grüße 日本") == "Grüße 日本"
    end
  end

  describe "encode_row/1 and encode/1" do
    test "joins cells with commas and rows with CRLF, without a trailing break" do
      assert CSV.encode_row(["a", nil, 1]) == "a,,1"
      assert CSV.encode([["h1", "h2"], ["x", "-1"]]) == "h1,h2\r\nx,'-1"
      assert CSV.encode([]) == ""
    end
  end
end
