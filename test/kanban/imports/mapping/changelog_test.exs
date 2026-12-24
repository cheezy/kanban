defmodule Kanban.Imports.Mapping.ChangelogTest do
  # Pure functions over hand-built changes: no Repo.
  use ExUnit.Case, async: true

  import Kanban.ImportsFixtures

  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Changelog

  doctest Changelog

  @at ~U[2026-10-02 09:00:00Z]
  @doing %{"column" => "Doing", "status" => "in_progress", "category" => "in_progress"}

  describe "entry/3 and category/3" do
    test "the mapping's own entry comes first" do
      mapping = %Mapping{statuses: %{"3" => %{@doing | "category" => "done"}}}
      move = jira_move(:todo, :in_progress, @at)

      assert Changelog.entry(mapping, move, :to)["column"] == "Doing"
      assert Changelog.category(mapping, move, :to) == "done"
    end

    test "a status the mapping does not name has the category the fetch gave it" do
      move = jira_move(:review, :in_progress, @at)

      for mapping <- [%Mapping{statuses: %{"9" => @doing}}, %Mapping{statuses: nil}] do
        assert Changelog.entry(mapping, move, :from) == %{"category" => "review"}
        assert Changelog.category(mapping, move, :to) == "in_progress"
      end
    end

    test "with no known category there is no entry" do
      move = %{
        jira_move(:review, :in_progress, @at)
        | from_category: nil,
          to_category: :elsewhere
      }

      assert Changelog.entry(%Mapping{}, move, :from) == %{}
      assert Changelog.entry(%Mapping{}, move, :to) == %{}
      assert Changelog.category(%Mapping{}, move, :to) == nil
    end

    test "a status with no id is looked up by its name" do
      move = %{jira_move(:todo, :in_progress, @at) | to_id: nil}

      assert Changelog.entry(%Mapping{statuses: %{"In Progress" => @doing}}, move, :to) == @doing
    end
  end
end
