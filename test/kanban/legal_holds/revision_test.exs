defmodule Kanban.LegalHolds.RevisionTest do
  use Kanban.DataCase, async: true

  alias Kanban.LegalHolds.Revision

  # Revisions are written only by the database triggers; inserting one
  # directly here, inside the sandbox, checks how the schema loads a row.
  defp insert_revision!(entity_type, before) do
    {1, [%{id: id}]} =
      Repo.insert_all(
        "legal_hold_revisions",
        [
          %{
            board_id: 1,
            entity_type: entity_type,
            entity_id: 2,
            hold_ids: [3, 4],
            before: before,
            changed_by_id: nil
          }
        ],
        returning: [:id]
      )

    id
  end

  test "the Revision schema loads before as a map and entity_type as one of its six values" do
    assert Revision.entity_types() == [
             :task,
             :comment,
             :history,
             :attachment,
             :label,
             :task_label
           ]

    for type <- Revision.entity_types() do
      id = insert_revision!(Atom.to_string(type), %{"title" => "Earlier", "assigned_to_id" => 7})
      revision = Repo.get!(Revision, id)

      assert revision.entity_type == type
      assert revision.before == %{"title" => "Earlier", "assigned_to_id" => 7}
      assert revision.hold_ids == [3, 4]
      assert revision.board_id == 1
      assert revision.entity_id == 2
      assert revision.task_id == nil
      assert revision.changed_by_id == nil
      assert %DateTime{} = revision.inserted_at
    end

    refute inspect(Repo.get!(Revision, insert_revision!("task", %{"title" => "Secret"}))) =~
             "Secret"

    assert_raise Postgrex.Error, ~r/legal_hold_revisions_entity_type_check/, fn ->
      insert_revision!("board", %{})
    end
  end
end
