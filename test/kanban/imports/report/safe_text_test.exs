defmodule Kanban.Imports.Report.SafeTextTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.Report.SafeText

  @token "ghp_" <> String.duplicate("a", 24)
  # The same with an invisible character inside, which an upload's name loses.
  @split_token "ghp_\u200B" <> String.duplicate("a", 24)

  test "text/1 keeps text and drops what looks like a credential or is not text" do
    assert SafeText.text("Rotate the keys") == "Rotate the keys"
    assert SafeText.text("=1+1") == "=1+1"
    assert SafeText.text("Use #{@token} here") == nil
    assert SafeText.text(nil) == nil
    assert SafeText.text(%{"a" => 1}) == nil
  end

  test "text/1 finds a credential that invisible characters keep apart" do
    formats = ["\u200B", "\u200C", "\u200D", "\u00AD", "\u202E", "\u2060", "\x01"]
    # Letters and marks that show as nothing: a joiner, a filler and variation
    # selectors.
    others = ["\u034F", "\u115F", "\u3164", "\uFE0F", "\u{E0100}"]

    for unseen <- formats ++ others do
      split = "ghp_" <> unseen <> String.duplicate("a", 24)
      assert {unseen, SafeText.text("Use #{split} here")} == {unseen, nil}
      assert {unseen, SafeText.raw_file_name(split <> ".txt")} == {unseen, nil}
    end

    # Text with such characters and no credential is kept as it is.
    assert SafeText.text("👩\u200D💻 pairs") == "👩\u200D💻 pairs"
    assert SafeText.text("ghp_\n" <> String.duplicate("a", 24)) =~ "ghp_"
    assert SafeText.text(<<"a", 255>>) == <<"a", 255>>
  end

  test "raw_file_name/1 keeps the name as it is, checked as it would be stored too" do
    assert SafeText.raw_file_name("a/b.txt") == "a/b.txt"
    assert SafeText.raw_file_name("#{@token}.txt") == nil
    assert SafeText.raw_file_name("#{@split_token}.txt") == nil
    # A stored name loses its line breaks too.
    assert SafeText.raw_file_name("ghp_\n" <> String.duplicate("a", 24) <> ".txt") == nil
    assert SafeText.raw_file_name(nil) == nil
  end

  test "file_name/1 is the name an upload would be stored under" do
    assert SafeText.file_name("report.txt") == "report.txt"
    assert SafeText.file_name("re\u200Bport.txt") == "report.txt"
    assert SafeText.file_name("#{@split_token}.txt") == nil
    assert SafeText.file_name("") == nil
    assert SafeText.file_name(nil) == nil
  end
end
