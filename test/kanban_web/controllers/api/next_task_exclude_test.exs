defmodule KanbanWeb.API.NextTaskExcludeTest do
  use ExUnit.Case, async: true

  alias KanbanWeb.API.NextTaskExclude

  describe "parse/1" do
    test "absent or blank means no exclusions" do
      for raw <- [nil, "", " ", ",", " , ,"] do
        assert NextTaskExclude.parse(raw) == {:ok, []}, inspect(raw)
      end
    end

    test "normalises spaces, case, duplicates and trailing commas" do
      assert NextTaskExclude.parse("W19,W21") == {:ok, ["W19", "W21"]}
      assert NextTaskExclude.parse(" w19 ,W19, d7 ,") == {:ok, ["W19", "D7"]}
      assert NextTaskExclude.parse("G1") == {:ok, ["G1"]}
    end

    test "accepts exactly 50 distinct identifiers, and 51 that collapse to 50" do
      fifty = Enum.map(1..50, &"W#{&1}")

      assert fifty |> Enum.join(",") |> NextTaskExclude.parse() == {:ok, fifty}
      assert (fifty ++ ["w50"]) |> Enum.join(",") |> NextTaskExclude.parse() == {:ok, fifty}
      assert NextTaskExclude.max_identifiers() == 50
    end

    test "rejects malformed, non-UTF-8, NUL, over-cap and non-string values" do
      over_cap = Enum.map_join(1..51, ",", &"W#{&1}")

      for raw <- [
            "W",
            "19",
            "W-19",
            "W19;DROP TABLE tasks",
            "W 19",
            "W19x",
            "ẞ19",
            "W19,%",
            <<0xFF>>,
            "W19" <> <<0>>,
            over_cap,
            ["W1"],
            %{"a" => "W1"},
            19
          ] do
        assert NextTaskExclude.parse(raw) == {:error, :invalid_exclude}, inspect(raw)
      end
    end

    test "bounds each entry at 10 letters and 10 digits" do
      longest = String.duplicate("W", 10) <> String.duplicate("9", 10)

      assert NextTaskExclude.parse(longest) == {:ok, [longest]}

      for raw <- [String.duplicate("W", 11) <> "1", "W" <> String.duplicate("1", 11)] do
        assert NextTaskExclude.parse(raw) == {:error, :invalid_exclude}, inspect(raw)
      end
    end
  end

  describe "parse_request/2" do
    test "parses the value when exclude appears at most once in the query" do
      assert NextTaskExclude.parse_request("", nil) == {:ok, []}
      assert NextTaskExclude.parse_request("wait=5", nil) == {:ok, []}

      assert NextTaskExclude.parse_request("exclude=W1,w2&wait=5", "W1,w2") ==
               {:ok, ["W1", "W2"]}

      assert NextTaskExclude.parse_request("excluded=W1&exclude=W2", "W2") == {:ok, ["W2"]}
      assert NextTaskExclude.parse_request("exclude=W", "W") == {:error, :invalid_exclude}
    end

    test "rejects exclude named more than once, in any form" do
      for query <- [
            "exclude=W1&exclude=W2",
            "exclude=W1&wait=5&exclude=W1",
            "exclude[]=W1&exclude=W2",
            "exclude[a]=W1&exclude[b]=W2",
            "exclude=W1&excl%75de=W2"
          ] do
        assert NextTaskExclude.parse_request(query, "W2") == {:error, :invalid_exclude},
               query
      end
    end
  end
end
