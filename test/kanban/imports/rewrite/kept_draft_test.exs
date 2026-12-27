defmodule Kanban.Imports.Rewrite.KeptDraftTest do
  use ExUnit.Case, async: true

  import Kanban.ImportsFixtures

  alias Kanban.Imports.Review.View
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Bundle
  alias Kanban.Imports.Rewrite.KeptDraft

  @review %{
    "ticks" => ["PAY-1"],
    "dropped" => [%{"key" => "PAY-3", "id" => nil, "reason" => "Later"}],
    "left_out" => [1]
  }

  # A draft of PAY-1 to PAY-3 whose only task cites PAY-1 as a whole.
  defp drafted(bundle_sha256) do
    %Rewrite{
      draft: %{
        "goal" => nil,
        "tasks" => [%{"title" => "Charge saved cards"}],
        "download_results" => [],
        "bundle_sha256" => bundle_sha256
      },
      coverage: %{
        "coverage_map" => %{"tasks" => [], "dropped" => []},
        "report" => %{"uncovered" => %{"keys" => ["OLD-1"], "ids" => []}},
        "reviewer_findings" => %{"note" => "kept"},
        "review" => @review
      }
    }
  end

  defp bundle, do: Bundle.build(payment_items(), [])

  # What a rewrite drafted from `bundle_sha256` keeps with the new bundle.
  defp kept(bundle_sha256, bundle \\ bundle()),
    do: bundle_sha256 |> drafted() |> KeptDraft.changes(bundle.bytes)

  test "a rewrite with no draft keeps nothing" do
    assert KeptDraft.changes(%Rewrite{}, bundle().bytes) == []
  end

  test "works the coverage out again against the new bundle" do
    changes = kept("old")

    assert %{uncovered: %{keys: keys}} = changes[:coverage]["report"]
    assert "PAY-2" in keys
    refute "OLD-1" in keys
    assert changes[:coverage]["coverage_map"] == %{"tasks" => [], "dropped" => []}
    assert changes[:coverage]["reviewer_findings"] == %{"note" => "kept"}
  end

  test "clears every Reviewed tick and keeps the drops and the tasks left out" do
    assert kept("old")[:coverage]["review"] == %{@review | "ticks" => []}
  end

  test "keeps the ticks when the bundle is byte for byte the one they were made on" do
    bundle = bundle()
    ticked = %{drafted("old") | bundle_sha256: bundle.sha256}
    changes = KeptDraft.changes(ticked, bundle.bytes)

    assert changes[:coverage]["review"] == @review
    # Written from another bundle than this one all the same.
    assert changes[:stale] == true
  end

  test "an issue dropped as a whole stays dropped with the text it gained" do
    assert %{uncovered: %{keys: keys}} = kept("old")[:coverage]["report"]
    assert "PAY-3" in keys

    # As the page and the sign-off apply the marks.
    changes = kept("old")
    report = changes[:coverage]["report"] |> Jason.encode!() |> Jason.decode!()
    uncovered = View.uncovered(report, changes[:coverage]["review"])

    refute "PAY-3" in uncovered["keys"]
    refute Enum.any?(uncovered["ids"], &(&1["key"] == "PAY-3"))
  end

  test "is stale only when the bundle differs from the one the draft was written from" do
    bundle = bundle()

    assert kept("old", bundle)[:stale] == true
    assert kept(bundle.sha256, bundle)[:stale] == false
  end

  test "a draft with no stored coverage gets one" do
    changes = KeptDraft.changes(%{drafted("old") | coverage: nil}, bundle().bytes)

    assert %{uncovered: %{keys: [_ | _]}} = changes[:coverage]["report"]
    assert %{"ticks" => []} = changes[:coverage]["review"]
  end
end
