defmodule Kanban.Imports.Rewrite.CitedFilesTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.Rewrite.CitedFiles

  doctest CitedFiles

  defp map(entries) do
    %{
      "tasks" =>
        Enum.map(entries, fn {index, files} -> %{"task_index" => index, "files" => files} end)
    }
  end

  defp results(pairs),
    do: Enum.map(pairs, fn {id, result} -> %{"file_id" => id, "result" => result} end)

  defp split(entries, results, listed), do: entries |> map() |> CitedFiles.split(results, listed)

  describe "split/3" do
    test "gives each file every task citing it, once and in order" do
      results = results([{7, "downloaded"}])

      assert split([{2, [7]}, {0, [7, 7]}, {2, [7]}], results, [7]) ==
               %{downloaded: %{7 => [0, 2]}, not_downloaded: %{}}
    end

    test "only the downloaded result counts, and no result is not downloaded" do
      ids = [1, 2, 3, 4, 5]

      results =
        results([{1, "downloaded"}, {2, "skipped"}, {3, "failed"}, {4, "not_fetched"}])

      assert %{downloaded: %{1 => [0]}, not_downloaded: not_downloaded} =
               split([{0, ids}], results, ids)

      assert not_downloaded == %{2 => [0], 3 => [0], 4 => [0], 5 => [0]}
    end

    test "a file the bundle does not list is not downloaded, whatever the agent says" do
      results = results([{9, "downloaded"}])

      assert split([{0, [9]}], results, [1]) ==
               %{downloaded: %{}, not_downloaded: %{9 => [0]}}
    end

    test "entries of the wrong shape cite nothing" do
      none = %{downloaded: %{}, not_downloaded: %{}}
      read = results([{7, "downloaded"}])

      for map <- [
            nil,
            %{},
            %{"tasks" => "7"},
            %{"tasks" => [nil, %{"files" => [7]}, %{"task_index" => 0}]},
            map([{-1, [7]}, {"0", [7]}, {0, ["7", nil, 7.0]}])
          ],
          do: assert(CitedFiles.split(map, read, [7]) == none)

      for results <- [nil, "downloaded", [nil, %{"file_id" => 7}]],
          do: assert(split([{0, [7]}], results, [7]) == %{none | not_downloaded: %{7 => [0]}})
    end
  end

  describe "warnings/4" do
    test "names each listed file no task cites, whatever the agent says of it" do
      map = map([{0, [1, 3]}])
      results = results([{1, "downloaded"}, {2, "downloaded"}, {4, "failed"}])

      assert CitedFiles.warnings(map, results, [4, 3, 2, 1, 2], 1) == [
               %{type: "file_not_downloaded", file_id: 3, task_indexes: [0]},
               %{type: "file_not_cited", file_id: 2},
               %{type: "file_not_cited", file_id: 4}
             ]
    end

    test "a file marked not needed with a reason is accounted for" do
      not_needed = [
        %{"file_id" => 1, "reason" => "An earlier version"},
        %{"file_id" => 2, "reason" => "  "},
        %{"file_id" => 3, "reason" => nil},
        %{"file_id" => 4},
        nil
      ]

      map = %{"tasks" => [], "files_not_needed" => not_needed}
      warnings = CitedFiles.warnings(map, [], [1, 2, 3, 4], 0)
      assert Enum.map(warnings, & &1.file_id) == [2, 3, 4]

      # A malformed list accounts for nothing.
      map = %{map | "files_not_needed" => "1"}
      assert [%{type: "file_not_cited", file_id: 1}] = CitedFiles.warnings(map, [], [1], 0)
    end

    test "is empty when every listed file reaches a task" do
      map = map([{0, [1]}])
      assert CitedFiles.warnings(map, results([{1, "downloaded"}]), [1], 1) == []
      assert CitedFiles.warnings(nil, nil, [], 0) == []
    end
  end

  describe "refresh/5" do
    @thin %{"type" => "thin_citation", "key" => "PAY-1", "task_indexes" => [0]}
    @old %{"type" => "file_not_cited", "file_id" => 9}

    test "keeps the other warnings and works the file ones out again" do
      report = %{"warnings" => [@old, @thin, nil]}
      draft = %{"tasks" => [%{}], "download_results" => []}
      bundle = %{"files" => [%{"id" => 1}, %{"id" => 2}]}

      assert CitedFiles.refresh(report, map([{0, [1]}, {1, [2]}]), draft, bundle, []) == [
               @thin,
               %{"type" => "file_not_downloaded", "file_id" => 1, "task_indexes" => [0]},
               %{"type" => "file_not_cited", "file_id" => 2}
             ]
    end

    test "gives the stored warnings as they are with no report or no bundle" do
      bundle = %{"files" => [%{"id" => 1}]}
      assert CitedFiles.refresh(%{}, nil, %{}, bundle, []) == []
      assert CitedFiles.refresh(%{"warnings" => [@old]}, nil, %{}, %{}, []) == [@old]
    end

    test "names a file only tasks left out cite, and no task left out beside a kept one" do
      # 1: kept and left out. 2: both left out. 3: left out, not downloaded.
      # 4: kept and left out, not downloaded. 5: left out, not listed.
      map = map([{0, [1, 4]}, {1, [1, 2, 3, 4, 5]}, {2, [2]}])
      results = results([{1, "downloaded"}, {2, "downloaded"}, {3, "failed"}, {4, "failed"}])
      draft = %{"tasks" => [%{}, %{}, %{}], "download_results" => results}
      bundle = %{"files" => for(id <- 1..4, do: %{"id" => id})}

      assert CitedFiles.refresh(%{"warnings" => []}, map, draft, bundle, [1, 2]) == [
               %{"type" => "file_not_downloaded", "file_id" => 4, "task_indexes" => [0]},
               %{"type" => "file_left_out", "file_id" => 2, "task_indexes" => [1, 2]},
               %{"type" => "file_left_out", "file_id" => 3, "task_indexes" => [1]}
             ]
    end

    test "says nothing of a file marked not needed, and survives a malformed map" do
      draft = %{"tasks" => [%{}]}
      bundle = %{"files" => [%{"id" => 1}]}
      not_needed = [%{"file_id" => 1, "reason" => "An earlier version"}]
      map = [{0, [1]}] |> map() |> Map.put("files_not_needed", not_needed)

      assert CitedFiles.refresh(%{"warnings" => []}, map, draft, bundle, [0]) == []

      for map <- [nil, %{"tasks" => nil}, %{"tasks" => [nil]}],
          do:
            assert(
              [%{"type" => "file_not_cited"}] =
                CitedFiles.refresh(%{"warnings" => []}, map, draft, bundle, [0])
            )
    end
  end

  test "names/1 reads the bundle's file names, by id" do
    files = [
      %{"id" => 1, "filename" => "a.png"},
      %{"id" => 2, "filename" => nil},
      %{"filename" => "b.png"},
      nil
    ]

    assert CitedFiles.names(%{"files" => files}) == %{1 => "a.png"}
    for bundle <- [%{}, nil, %{"files" => nil}], do: assert(CitedFiles.names(bundle) == %{})
  end

  test "listed_ids/1 reads the bundle's file ids" do
    assert CitedFiles.listed_ids(%{"files" => [%{"id" => 1}, %{"id" => "2"}, nil]}) == [1]
    for bundle <- [%{}, nil, %{"files" => nil}], do: assert(CitedFiles.listed_ids(bundle) == [])
  end
end
