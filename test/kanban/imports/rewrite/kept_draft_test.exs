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

  describe "what a draft was written from that the bundle no longer has" do
    # A draft of the epic `epic`, whose coverage map has `tasks` and `dropped`,
    # against a bundle of PAY-1 with PAY-2 held out.
    defp gone_from(tasks, dropped \\ []) do
      %Rewrite{
        stale: true,
        epic_external_key: "PAY-10",
        draft: %{"goal" => %{"title" => "Payments"}},
        coverage: %{"coverage_map" => %{"tasks" => tasks, "dropped" => dropped}}
      }
    end

    defp task(index, keys),
      do: %{"task_index" => index, "covers" => Enum.map(keys, &%{"key" => &1, "ids" => []})}

    @bundle %{"items" => [%{"key" => "PAY-1"}], "held_out" => ["PAY-2"]}

    test "keys/1 has the items and those held out, and none of a bundle that is not one" do
      assert KeptDraft.keys(@bundle) == {["PAY-1"], ["PAY-2"]}
      odd = %{"items" => [%{"key" => 1}, "x"], "held_out" => [nil]}
      for bundle <- [%{"items" => nil}, odd], do: assert(KeptDraft.keys(bundle) == {[], []})
    end

    test "missing/2 names them by task, once each" do
      draft =
        gone_from([
          task(0, ["PAY-1", "PAY-2"]),
          task(1, ["PAY-1", "PAY-3"]),
          task(1, ["PAY-3"])
        ])

      assert KeptDraft.missing(draft, @bundle) == %{1 => ["PAY-3"]}
      assert KeptDraft.missing(%Rewrite{}, @bundle) == %{}
    end

    test "missing/2 has the epic under the goal, whether it was cited or dropped" do
      cited = gone_from([task(0, ["PAY-10"])])
      dropped = gone_from([], [%{"key" => "PAY-10", "id" => nil, "reason" => "Old"}])

      assert KeptDraft.missing(cited, @bundle) == %{0 => ["PAY-10"], :goal => ["PAY-10"]}
      assert KeptDraft.missing(dropped, @bundle) == %{goal: ["PAY-10"]}
    end

    test "epic_gone?/2 is false when the goal does not rest on an epic that left" do
      draft = gone_from([task(0, ["PAY-10"])])
      never_had = gone_from([task(0, ["PAY-1"])])

      assert KeptDraft.epic_gone?(draft, @bundle)
      refute KeptDraft.epic_gone?(never_had, @bundle)

      # Still there, or held out of the bundle.
      for bundle <- [%{"items" => [%{"key" => "PAY-10"}]}, %{"held_out" => ["PAY-10"]}],
          do: refute(KeptDraft.epic_gone?(draft, bundle))

      # Written from this bundle, a goal the import wrote, and no epic at all.
      for changes <- [%{stale: false}, %{goal_id: 1}, %{epic_external_key: nil}] do
        other = Map.merge(draft, changes)
        refute KeptDraft.epic_gone?(other, @bundle)
      end
    end
  end

  test "ever_held_out/1 is the keys any bundle held out, none without one" do
    json =
      Jason.encode!(%{
        "items" => [%{"key" => "PAY-1"}],
        "held_out" => ["PAY-2", "PAY-3"],
        "context_held_out" => ["PAY-4"]
      })

    held_out = &KeptDraft.ever_held_out(%Rewrite{bundle_json: &1, held_out_keys: &2})

    assert held_out.(json, nil) == ["PAY-2", "PAY-3", "PAY-4"]
    assert held_out.(json, ["PAY-9", "PAY-2"]) == ["PAY-9", "PAY-2", "PAY-3", "PAY-4"]
    assert held_out.(nil, ["PAY-9"]) == ["PAY-9"]
    for none <- [nil, "{}", "[]", "not JSON"], do: assert(held_out.(none, nil) == [])
  end

  test "a draft with no stored coverage gets one" do
    changes = KeptDraft.changes(%{drafted("old") | coverage: nil}, bundle().bytes)

    assert %{uncovered: %{keys: [_ | _]}} = changes[:coverage]["report"]
    assert %{"ticks" => []} = changes[:coverage]["review"]
  end
end
