defmodule Kanban.Imports.FileNameTest do
  use ExUnit.Case, async: true

  import Kanban.Imports.FileName, only: [fold: 1]

  describe "fold/1" do
    test "two names that differ only by letter case are one, in any script" do
      for {one, other} <- [
            {"ΟΔΟΣ.txt", "οδος.txt"},
            {"straße.txt", "STRASSE.txt"},
            {"GROẞ.txt", "groß.txt"},
            {"İzmir.txt", "izmir.txt"},
            {"ILGIN.txt", "ılgın.txt"},
            {"ÉTÉ.txt", "été.txt"},
            {"ОТЧЁТ.txt", "отчёт.txt"},
            {"ΐ.txt", "Ϊ́.txt"},
            {"ŉ.txt", "ʼN.txt"}
          ] do
        assert {one, fold(one)} == {one, fold(other)}
      end
    end

    test "composition, spaces, dashes, quotes and invisible characters do not matter" do
      for {one, other} <- [
            {"re\u0301sume\u0301.pdf", "résumé.pdf"},
            {"a\u00A0 b.txt", "a b.txt"},
            {"q3\u2014final.txt", "q3--final.txt"},
            {"ann\u2019s.txt", "ann's.txt"},
            {"\u201Cx\u201D.txt", "\"x\".txt"},
            {"se\u200Bcret.txt", "secret.txt"},
            {" a.txt ", "a.txt"}
          ] do
        assert {one, fold(one)} == {one, fold(other)}
      end
    end

    test "different names stay different" do
      refute fold("resume.pdf") == fold("résumé.pdf")
      refute fold("a.txt") == fold("a.text")
    end

    test "a name with nothing left, or that is not text, is nil" do
      for value <- [nil, 3, %{}, "", "  ", "\u200B", <<0>>], do: assert(fold(value) == nil)
    end

    test "bytes that are not text raise nothing" do
      assert fold(<<"a", 255, ".txt">>) == "a.txt"
    end
  end
end
