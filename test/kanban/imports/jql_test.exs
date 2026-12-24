defmodule Kanban.Imports.JqlTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.Jql

  describe "prepare/1" do
    test "trims the text and keeps everything else, line breaks included" do
      assert Jql.prepare("  labels = api \n AND\tproject = STRA ") ==
               {:ok, "labels = api \n AND\tproject = STRA"}

      assert Jql.prepare(~S|summary ~ "日本語 \"x\""|) == {:ok, ~S|summary ~ "日本語 \"x\""|}
    end

    test "drops an ORDER BY and what follows it, in any case and spacing" do
      for order <- ["ORDER BY Rank", "order by created DESC, key", "Order\n\t bY key"] do
        assert Jql.prepare("labels = api #{order}") == {:ok, "labels = api"}, order
      end
    end

    test "keeps the words order by inside quotes, parentheses and other words" do
      for kept <- [
            ~s|summary ~ "order by date"|,
            ~s|summary ~ 'order by date'|,
            "(labels = api order by key)",
            "border by = x",
            "reorder by = x",
            "order = by"
          ] do
        assert Jql.prepare(kept) == {:ok, kept}, kept
      end
    end

    # A parenthesis after a quote that is never closed used to raise.
    test "keeps text with an unclosed quote as it is, for Jira to refuse" do
      for broken <- [~s|summary ~ "api (v2|, "it's (x)", ~s|a = "b) order by key|, "a = b\\"] do
        assert Jql.prepare(broken) == {:ok, broken}, broken
        refute Jql.closed?(broken), broken
      end
    end

    test "refuses blank text and what is not text" do
      for blank <- ["", " \n\t ", nil, 3, ["a"]] do
        assert Jql.prepare(blank) == {:error, :blank}, inspect(blank)
      end
    end

    test "refuses an ORDER BY alone, and says that is what it is" do
      for order <- ["ORDER BY key", " order by Rank ASC"] do
        assert Jql.prepare(order) == {:error, :only_order}, order
      end
    end

    test "refuses control characters and bytes that are not UTF-8" do
      for bad <- ["a = \0b", "a = b\e[0m", "a = " <> <<0xFF>>, "a = \u0085b"] do
        assert Jql.prepare(bad) == {:error, :unreadable}, inspect(bad)
      end
    end

    test "refuses text longer than max_length/0, and takes one just as long" do
      longest = String.duplicate("é", Jql.max_length())

      assert Jql.prepare(longest) == {:ok, longest}
      assert Jql.prepare(longest <> "é") == {:error, :too_long}
    end

    test "counts code points, so marks piled on one letter are not one character" do
      piled = "a" <> String.duplicate("\u0301", Jql.max_length())

      assert String.length(piled) == 1
      assert Jql.prepare(piled) == {:error, :too_long}
    end

    test "preparing a prepared text changes nothing" do
      for typed <- ["a = b order by c", "a = 'x order by y' ORDER BY z", " (a) or (b) "] do
        assert {:ok, prepared} = Jql.prepare(typed)
        assert Jql.prepare(prepared) == {:ok, prepared}
      end
    end
  end

  describe "closed?/1" do
    test "is true when every quote and parenthesis is closed" do
      for closed <- [
            "a = b",
            "(a = b OR (c = d))",
            ~s|summary ~ ") OR ("|,
            ~s|summary ~ ')'|,
            ~S|summary ~ "\") OR ("|,
            ~S|cf = a\)b|,
            ~s|summary ~ "it's"|
          ] do
        assert Jql.closed?(closed), closed
      end
    end

    test "is false for text that would leave parentheses put around it" do
      for open <- [
            "a) OR (b",
            ") OR (a",
            "(a",
            "a)",
            ~s|a = "b|,
            "a = 'b",
            ~S|a = "b\"|,
            ~S|"\\") OR ("|,
            "a = b\\"
          ] do
        refute Jql.closed?(open), open
      end
    end
  end
end
