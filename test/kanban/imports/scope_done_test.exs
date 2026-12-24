defmodule Kanban.Imports.ScopeDoneTest do
  # Done work in a run's scope, in the split and in the mapping: pure
  # functions over hand-built data, so no Repo.
  use ExUnit.Case, async: true

  import Kanban.ImportsFixtures, only: [jira_item: 2, jira_move: 3, jira_status: 1]

  alias Kanban.Imports.Mapping.Apply
  alias Kanban.Imports.Mapping.Defaults
  alias Kanban.Imports.Rewrite.Split
  alias Kanban.Imports.Run
  alias Kanban.Imports.Scope
  alias Kanban.Imports.StagedItem

  @projects ~s|(project in ("STRA"))|

  defp scope(overrides \\ %{}),
    do: Map.merge(%{"projects" => ["STRA"], "epics" => []}, overrides)

  defp closing(choice), do: scope(%{"closed_work" => choice})

  defp recent_jql(date) do
    ~s|#{@projects} AND (statusCategory != Done OR resolved >= "#{date}" OR | <>
      ~s|(resolved is EMPTY AND statusCategoryChangedDate >= "#{date}")) AND level is EMPTY|
  end

  # The cutoff to_jql/1 writes for a fetch that starts at `now`.
  defp cutoff(now) do
    {:ok, jql} = "recent" |> closing() |> Scope.freeze(now) |> Scope.to_jql()
    [date] = Regex.run(~r/resolved >= "([^"]+)"/, jql, capture: :all_but_first)
    Date.from_iso8601!(date)
  end

  describe "the done work in the query" do
    test "Default 90-day window" do
      assert {:ok, %{"closed_work" => "recent"} = stored} = Scope.new(%{"projects" => ["STRA"]})

      frozen = Scope.freeze(stored, ~U[2026-12-24 15:00:00Z])

      assert frozen["closed_since"] == "2026-09-25"
      assert Scope.to_jql(frozen) == {:ok, recent_jql("2026-09-25")}
    end

    test "an issue resolved exactly 90 days ago is inside the window in every time zone" do
      # Jira reads the date as midnight in the account's own zone. From
      # UTC-12 to UTC+14, the issue's local date is never before it.
      for hour <- 0..23, zone <- -12..14 do
        now = DateTime.new!(~D[2026-12-24], Time.new!(hour, 30, 0))

        resolved_on =
          now |> DateTime.add(-90, :day) |> DateTime.add(zone, :hour) |> DateTime.to_date()

        assert Date.compare(resolved_on, cutoff(now)) in [:gt, :eq], "#{hour}:30, UTC#{zone}"
      end
    end

    test "the window reaches back about two days more, and no further" do
      for hour <- 0..23 do
        now = DateTime.new!(~D[2026-12-24], Time.new!(hour, 30, 0))
        assert Date.diff(~D[2026-12-24], cutoff(now)) in 90..91
      end
    end

    test "before the fetch starts, the window is counted from now" do
      # Read the clock on both sides, so midnight cannot fall between them.
      before = cutoff(DateTime.utc_now())
      {:ok, jql} = "recent" |> closing() |> Scope.to_jql()
      later = cutoff(DateTime.utc_now())

      assert jql in [recent_jql(before), recent_jql(later)]
    end

    test "None excludes done" do
      assert {:ok, stored} = Scope.new(%{"projects" => ["STRA"], "closed_work" => "none"})

      assert Scope.to_jql(stored) ==
               {:ok, "#{@projects} AND statusCategory != Done AND level is EMPTY"}
    end

    test "All includes done" do
      assert {:ok, stored} = Scope.new(%{"projects" => ["STRA"], "closed_work" => "all"})
      assert Scope.to_jql(stored) == {:ok, "#{@projects} AND level is EMPTY"}
    end

    test "a scope saved before the choice existed still brings open work only" do
      assert Scope.to_jql(scope()) ==
               {:ok, "#{@projects} AND statusCategory != Done AND level is EMPTY"}
    end

    test "with chosen epics the window applies to the epics and their issues alike" do
      stored = %{
        "projects" => ["STRA"],
        "epics" => ["STRA-1"],
        "closed_work" => "recent",
        "closed_since" => "2026-09-25"
      }

      assert {:ok, jql} = Scope.to_jql(stored)
      assert String.starts_with?(jql, ~s|(key in ("STRA-1") OR parent in ("STRA-1")) AND (|)
    end

    test "a stored date or choice that is not one gives no query" do
      for bad <- [
            %{"closed_work" => "recent", "closed_since" => ~s|2026-09-25" OR project = "X|},
            %{"closed_work" => "recent", "closed_since" => "2026-13-01"},
            %{"closed_work" => "recent", "closed_since" => 20_260_925},
            %{"closed_work" => "recent", "closed_since" => nil},
            %{"closed_work" => "everything"},
            # Blank too: the page reads it as none, so it must not query the
            # default window.
            %{"closed_work" => ""},
            %{"closed_work" => " "},
            %{"closed_work" => nil}
          ] do
        assert bad |> scope() |> Scope.to_jql() == {:error, :invalid_scope}, inspect(bad)
      end
    end
  end

  describe "the choice" do
    test "new/1 refuses a choice that is not one, and keeps no date a caller sends" do
      for bad <- ["everything", "RECENT", 90, nil] do
        assert {:error, changeset} = Scope.new(%{"projects" => ["STRA"], "closed_work" => bad})
        assert Keyword.has_key?(changeset.errors, :closed_work), inspect(bad)
      end

      assert {:ok, stored} =
               Scope.new(%{"projects" => ["STRA"], "closed_since" => "1990-01-01"})

      refute Map.has_key?(stored, "closed_since")
    end

    test "closed_work_choices/0 lists what new/1 accepts" do
      assert Scope.closed_work_choices() == ["none", "recent", "all"]

      for choice <- Scope.closed_work_choices() do
        assert {:ok, %{"closed_work" => ^choice}} =
                 Scope.new(%{"projects" => ["STRA"], "closed_work" => choice})
      end
    end

    test "chosen/1 reads the choice, the default when nothing is saved, and none for an old scope" do
      for choice <- Scope.closed_work_choices() do
        assert %{closed_work: ^choice} = choice |> closing() |> Scope.chosen()
      end

      assert Scope.chosen(%{}).closed_work == "recent"
      assert Scope.chosen(nil).closed_work == "recent"
      assert Scope.chosen(scope()).closed_work == "none"
      assert %{closed_work: "none"} = "everything" |> closing() |> Scope.chosen()
    end

    test "epics_in/2 keeps the epics of the given projects, in order" do
      epics = ["STRB-3", "STRA-1", "STRAB-2", "STRB-10"]

      assert Scope.epics_in(epics, ["STRB", "STRA"]) == ["STRB-3", "STRA-1", "STRB-10"]
      assert Scope.epics_in(epics, []) == []
    end

    test "freeze/2 fixes the date once, and only for the 90-day window" do
      frozen = "recent" |> closing() |> Scope.freeze(~U[2026-12-24 15:00:00Z])
      assert Scope.freeze(frozen, ~U[2027-03-01 15:00:00Z]) == frozen

      for other <- [
            %{},
            scope(),
            closing("none"),
            closing("all")
          ] do
        assert Scope.freeze(other, ~U[2026-12-24 15:00:00Z]) == other
      end
    end
  end

  describe "the split" do
    test "Done work never rewritten" do
      items = [
        # A not-started epic, a started one, a done one and one not staged,
        # each with a done story and a not-started one.
        staged("STRA-1", "todo", "epic"),
        staged("STRA-2", "in_progress", "epic"),
        staged("STRA-3", "done", "epic"),
        staged("STRA-11", "done", "issue", "STRA-1"),
        staged("STRA-12", "todo", "issue", "STRA-1"),
        staged("STRA-21", "done", "issue", "STRA-2"),
        staged("STRA-22", "todo", "issue", "STRA-2"),
        staged("STRA-31", "done", "issue", "STRA-3"),
        staged("STRA-32", "todo", "issue", "STRA-3"),
        staged("STRA-91", "done", "issue", "STRA-9"),
        staged("STRA-92", "todo", "issue", "STRA-9"),
        # Sub-tasks: done under a not-started story and under a done one, and
        # a story and a sub-task with no epic.
        staged("STRA-121", "done", "subtask", nil, "STRA-12"),
        staged("STRA-111", "done", "subtask", nil, "STRA-11"),
        staged("STRA-50", "done", "issue"),
        staged("STRA-51", "done", "subtask", nil, "STRA-99")
      ]

      entries = Split.split(%Run{id: 1}, items)
      imported = Enum.flat_map(entries, & &1.import)
      rewritten = Enum.flat_map(entries, & &1.rewrite)

      done = for %{status_category: "done", key: key} <- items, do: key

      assert done -- imported == []
      assert Enum.sort(rewritten) == ["STRA-12", "STRA-22", "STRA-32", "STRA-92"]
    end
  end

  defp staged(key, category, kind, epic_key \\ nil, parent_key \\ nil) do
    %StagedItem{
      run_id: 1,
      key: key,
      status_category: category,
      epic_key: epic_key,
      parent_key: parent_key || epic_key,
      data: %{"kind" => kind}
    }
  end

  describe "the completion date" do
    @first_done ~U[2026-10-05 10:00:00Z]
    @reopened ~U[2026-10-06 10:00:00Z]
    @last_done ~U[2026-10-07 10:00:00Z]
    @updated ~U[2026-12-01 10:00:00Z]

    defp done_item(overrides) do
      jira_item(
        "STRA-1",
        [
          status: jira_status(:done),
          updated_at: @updated,
          transitions: [
            jira_move(:in_progress, :done, @first_done),
            jira_move(:done, :in_progress, @reopened),
            jira_move(:in_progress, :done, @last_done)
          ]
        ]
        |> Keyword.merge(overrides)
      )
    end

    defp mapped(item, others \\ []), do: Apply.apply(item, Defaults.from_items([item | others]))

    defp repaired(result), do: Enum.find(result.warnings, &(&1.code == :completed_at_repaired))

    test "No resolution date uses changelog" do
      result = mapped(done_item([]))

      assert result.valid?
      assert {result.column, result.attrs.status} == {"Done", :completed}
      assert result.attrs.completed_at == @last_done

      assert %{field: "completed_at", message: "no resolution date, the last move to Done used"} =
               repaired(result)
    end

    test "the resolution date wins over the changelog, with nothing to repair" do
      result = mapped(done_item(resolved_at: ~U[2026-10-07 09:00:00Z]))

      assert result.attrs.completed_at == ~U[2026-10-07 09:00:00Z]
      assert repaired(result) == nil
    end

    test "an issue reopened after its resolution date and closed again uses the last close" do
      result = mapped(done_item(resolved_at: @first_done))

      assert result.attrs.completed_at == @last_done

      assert repaired(result).message ==
               "reopened after its resolution date, the last move to Done used"
    end

    test "a resolved issue moved on after its resolution date, but not reopened, keeps it" do
      closed = %{jira_move(:done, :done, @last_done) | to: "Closed", to_id: "9"}
      unknown = %{jira_move(:done, :todo, @reopened) | to_id: "404", to_category: nil}

      for moves <- [
            # Between two Done statuses.
            [closed],
            # Reopened with no later close in the changelog.
            [jira_move(:done, :in_progress, @reopened)],
            # Into a status nothing gives a category.
            [unknown, jira_move(:in_progress, :done, @last_done)],
            # Another field.
            [
              %{jira_move(:done, :in_progress, @reopened) | field: "resolution"},
              jira_move(:in_progress, :done, @last_done)
            ]
          ] do
        result = mapped(done_item(resolved_at: @first_done, transitions: moves))

        assert result.attrs.completed_at == @first_done
        assert repaired(result) == nil
      end
    end

    test "a later move into another Done-category status counts" do
      closed = %{id: "9", name: "Closed", category: :done}
      at = ~U[2026-10-09 10:00:00Z]
      move = %{jira_move(:done, :done, at) | to: closed.name, to_id: closed.id}
      item = done_item(status: closed)
      result = mapped(%{item | transitions: item.transitions ++ [move]})

      assert result.attrs.completed_at == at
    end

    test "a move with no time, and a changelog with no move to Done, leave the last update" do
      for transitions <- [
            [],
            nil,
            [jira_move(:todo, :in_progress, @first_done)],
            [jira_move(:in_progress, :done, nil)],
            [%{jira_move(:in_progress, :done, @last_done) | field: "resolution"}]
          ] do
        # Another item puts In Progress in the mapping, so a move into it is
        # known not to be a move to Done.
        started = jira_item("STRA-2", status: jira_status(:in_progress))
        result = mapped(done_item(transitions: transitions), [started])

        assert result.attrs.completed_at == @updated
        assert repaired(result).message == "no resolution date, the last update time used"
      end
    end

    test "a refused mapping status that falls back to completed is dated the same way" do
      item = done_item([])
      mapping = Defaults.from_items([item])
      mapping = put_in(mapping.statuses["5"]["status"], "nonsense")

      result = Apply.apply(item, mapping)

      assert result.valid?
      assert result.attrs.status == :completed
      assert result.attrs.completed_at == @last_done
    end
  end
end
