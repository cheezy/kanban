defmodule Kanban.Tasks.AgentNameTest do
  use ExUnit.Case, async: true

  alias Kanban.Tasks.AgentName

  doctest AgentName, import: true

  describe "sanitize/1 (W3168)" do
    test "keeps an ordinary name unchanged" do
      assert AgentName.sanitize("Claude Opus 5.5") == "Claude Opus 5.5"
      assert AgentName.sanitize("ai_agent:claude-opus") == "ai_agent:claude-opus"
    end

    test "removes control characters, never rejecting the name" do
      assert AgentName.sanitize("Cl\u0000au\tde\n\e[31m\u007F") == "Claude[31m"
    end

    test "removes bidi, zero-width and line-separator characters" do
      # U+202E right-to-left override, U+2066/U+2069 isolate, U+200B zero
      # width space, U+FEFF BOM, U+2028 line and U+2029 paragraph separators.
      name = "Cl\u202Eau\u2066de\u2069 \u200BOp\uFEFFus\u2028x\u2029"
      assert AgentName.sanitize(name) == "Claude Opusx"
    end

    test "keeps letters and marks outside the removed categories" do
      assert AgentName.sanitize("Agent Ñandú 机器人 e\u0301") == "Agent Ñandú 机器人 e\u0301"
    end

    test "cuts a 300-character name to its first 255 code points" do
      name = String.duplicate("a", 300)
      assert AgentName.sanitize(name) == String.duplicate("a", 255)
    end

    test "counts code points, not bytes or graphemes, at the 255 edge" do
      # "é" as e + combining acute: two code points, one grapheme.
      name = String.duplicate("a", 254) <> "é" <> "tail"
      sanitized = AgentName.sanitize(name)

      assert length(String.codepoints(sanitized)) == 255
      assert sanitized == String.duplicate("a", 254) <> "e"
    end

    test "drops invalid UTF-8" do
      assert AgentName.sanitize("Clau" <> <<0xFF>> <> "de") == "Claude"
    end

    test "removes letters and marks that render as nothing" do
      # U+3164 Hangul filler, U+034F grapheme joiner, U+FE0F variation selector.
      assert AgentName.sanitize("Cl\u3164au\u034Fde\uFE0F") == "Claude"
    end

    test "a name with only spaces left is Unknown" do
      assert AgentName.sanitize("\u200B \u200B") == "Unknown"
    end

    test "a missing, non-text or empty-after-cleaning name is Unknown" do
      for name <- [nil, 42, :claude, "", "\u0000\n\t", <<0xFF, 0xFE>>] do
        assert AgentName.sanitize(name) == "Unknown", "#{inspect(name)} should be Unknown"
      end
    end
  end

  describe "clean/1 (D595)" do
    test "cleans a name as sanitize/1 does" do
      assert AgentName.clean("Cl\u202Eaude\u0000 Opus\u200B") == "Claude Opus"
    end

    test "a missing name stays missing" do
      assert AgentName.clean(nil) == nil
    end

    test "a name of only invisible characters is missing" do
      assert AgentName.clean("\u200B\u0000\u202E") == nil
    end
  end
end
