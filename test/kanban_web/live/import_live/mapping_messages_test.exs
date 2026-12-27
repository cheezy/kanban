defmodule KanbanWeb.ImportLive.MappingMessagesTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.Mapping
  alias KanbanWeb.ImportLive.MappingMessages

  test "reason/1 says why, naming the value, for every reason there is" do
    reasons = [
      {:ready_column, "Shipped"},
      {:unknown_column, "Shipped"},
      {:goal_not_allowed, "Shipped", :sub_task},
      {:goal_not_allowed, "Shipped", :has_parent},
      {:epic_not_goal, "Shipped"},
      {:unknown_type, "Shipped"},
      {:unknown_priority, "Shipped"},
      {:label_blank, "Shipped"},
      {:label_too_long, "Shipped"},
      {:label_unstorable, "Shipped"},
      {:label_color, "Shipped"},
      {:label_merged, "Shipped"},
      {:label_taken, "Shipped", "other", "Other"},
      {:label_loop, "Shipped", "Other"},
      {:label_target_gone, "Shipped", "Other"},
      {:label_clash, "Shipped"}
    ]

    messages = Enum.map(reasons, &MappingMessages.reason/1)

    assert Enum.all?(messages, &(&1 =~ "Shipped"))
    assert messages |> Enum.uniq() |> length() == length(reasons)
    assert MappingMessages.reason({:label_taken, "a", "other", "Other"}) =~ "the label Other"
    assert MappingMessages.reason({:label_too_long, "a"}) =~ "40 characters"
    assert MappingMessages.reason(:unknown_value) =~ "Reload"
  end

  test "reason/2 hides the names the page hides, and any that looks like a credential" do
    # Built at run time, so no literal token is in the source.
    token = "ghp_" <> String.duplicate("a", 20)
    hidden = [token, "deploy ghp_aa"]

    message = MappingMessages.reason({:label_taken, token, "key", "deploy ghp_aa"}, hidden)
    assert message == "(hidden) cannot be called that: the label (hidden) already is."

    assert MappingMessages.reason({:label_clash, token}, []) =~ "a label called (hidden)"
    assert MappingMessages.reason({:label_loop, "api", "Web"}, hidden) =~ "api cannot be merged"

    assert MappingMessages.reason(:unknown_value, hidden) ==
             MappingMessages.reason(:unknown_value)
  end

  test "read_only/1 says why for every status but fetched" do
    messages =
      for status <- Kanban.Imports.Run.statuses(), status != :fetched, into: %{} do
        {status, MappingMessages.read_only(status)}
      end

    assert messages.draft == messages.fetching
    assert messages.fetching =~ "once the fetch has finished"
    assert messages.cancelled =~ "cancelled"
    assert messages.failed =~ "failed"

    for status <- [:importing, :imported, :undone],
        do: assert(messages[status] =~ "Import has been pressed")
  end

  test "every value a table can hold has a name" do
    assert Enum.map(Mapping.columns(), &MappingMessages.column/1) == Mapping.columns()
    assert Enum.map(Mapping.types(), &MappingMessages.type/1) == ["Work", "Defect", "Goal"]

    assert Enum.map(Mapping.priorities(), &MappingMessages.priority/1) ==
             ["Low", "Medium", "High", "Critical"]
  end

  test "role/1 and person_state/1 have a name for each" do
    roles = Enum.map([:assignee, :reporter, :commenter, :actor], &MappingMessages.role/1)
    assert length(Enum.uniq(roles)) == 4

    states =
      Enum.map([:waiting, :invited, :no_email, :bad_email], &MappingMessages.person_state/1)

    assert length(Enum.uniq(states)) == 4
    assert MappingMessages.person_state(:no_email) =~ "Jira hides"
  end

  test "not_invited/1 says why for every reason the People tab shows" do
    reasons = [
      :unknown_person,
      :already_matched,
      :already_invited,
      :already_waiting,
      :email_hidden,
      :email_invalid,
      :forbidden,
      :not_fetched
    ]

    messages = Enum.map(reasons, &MappingMessages.not_invited/1)
    assert length(Enum.uniq(messages)) == length(reasons)
    assert MappingMessages.not_invited(:stale) == MappingMessages.not_invited(:not_fetched)
  end

  test "category/1 and type_note/1 say nothing where there is nothing to say" do
    categories = Enum.map(["todo", "in_progress", "review", "done"], &MappingMessages.category/1)
    assert length(Enum.uniq(categories)) == 4
    assert MappingMessages.category(nil) == nil

    notes = Enum.map([:goal_only, :sub_task, :has_parent], &MappingMessages.type_note/1)
    assert length(Enum.uniq(notes)) == 3
    assert MappingMessages.type_note(:any) == nil
  end
end
