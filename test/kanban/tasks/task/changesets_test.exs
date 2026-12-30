defmodule Kanban.Tasks.Task.ChangesetsTest do
  @moduledoc """
  Tests for what the three pipelines of `Kanban.Tasks.Task.Changesets` say of a null
  flag and of a stored capability that has left the vocabulary (D587).
  """
  use Kanban.DataCase, async: true

  alias Kanban.Tasks.Task
  alias Kanban.Tasks.Task.Changesets

  @stored %Task{title: "Stored", position: 0, column_id: 1, required_capabilities: ["retired"]}

  for {name, build} <- [
        changeset: &Changesets.changeset/2,
        api_create_changeset: &Changesets.api_create_changeset/2,
        api_update_changeset: &Changesets.api_update_changeset/2
      ] do
    describe "#{name}/2" do
      setup do
        %{build: unquote(Macro.escape(build))}
      end

      for flag <- [:human_task, :needs_review] do
        test "refuses a null #{flag} on that field, and takes false", %{build: build} do
          flag = unquote(flag)
          errors = @stored |> build.(%{to_string(flag) => nil}) |> errors_on()
          assert errors == %{flag => ["can't be blank"]}
          assert build.(@stored, %{to_string(flag) => false}).valid?
        end
      end

      test "a retired capability that is stored does not stop another edit", %{build: build} do
        assert build.(@stored, %{"title" => "Renamed"}).valid?
        assert build.(@stored, %{"required_capabilities" => ["retired"]}).valid?
      end

      test "capabilities that are no list of strings are invalid", %{build: build} do
        for value <- ["testing", ["testing", 1]] do
          changeset = build.(@stored, %{"required_capabilities" => value})
          assert errors_on(changeset) == %{required_capabilities: ["is invalid"]}
        end
      end

      test "a changed list that keeps a retired capability is refused", %{build: build} do
        changeset = build.(@stored, %{"required_capabilities" => ["retired", "testing"]})
        assert %{required_capabilities: [message]} = errors_on(changeset)
        assert message =~ "invalid capability: 'retired'"

        assert build.(@stored, %{"required_capabilities" => ["testing"]}).valid?
      end
    end
  end
end
