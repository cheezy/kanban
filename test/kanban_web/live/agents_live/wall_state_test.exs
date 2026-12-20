defmodule KanbanWeb.AgentsLive.WallStateTest do
  @moduledoc """
  What the wall sends of its tiles when they change (W3301): only the tiles that
  changed, a moved tile at its new place, and the whole wall when the tiles that
  did not change moved too.
  """
  use ExUnit.Case, async: true

  alias KanbanWeb.AgentsLive.WallState

  defp tile(id, step \\ "claim"), do: %{id: id, step: step}

  describe "diff/2" do
    test "sends nothing for tiles that did not change" do
      assert WallState.diff([], []) == []
      assert WallState.diff([tile(1), tile(2)], [tile(1), tile(2)]) == []
    end

    test "sends a changed tile where it is, and only it" do
      old = [tile(1), tile(2), tile(3)]
      new = [tile(1), tile(2, "plan"), tile(3)]

      assert WallState.diff(old, new) == [{:insert, tile(2, "plan")}]
    end

    test "sends every tile that changed in the same places" do
      assert WallState.diff([tile(1), tile(2)], [tile(1, "plan"), tile(2, "plan")]) ==
               [{:insert, tile(1, "plan")}, {:insert, tile(2, "plan")}]
    end

    test "moves a tile that changed its place, deleting it and inserting it at the new place" do
      old = [tile(1), tile(2), tile(3)]
      new = [tile(2), tile(3), tile(1, "failed")]

      assert WallState.diff(old, new) == [{:delete, tile(1)}, {:insert, tile(1, "failed"), 2}]
    end

    test "moves a tile to the front" do
      old = [tile(1), tile(2), tile(3)]
      new = [tile(3, "failed"), tile(1), tile(2)]

      assert WallState.diff(old, new) == [{:delete, tile(3)}, {:insert, tile(3, "failed"), 0}]
    end

    test "inserts a tile that is new at its place" do
      assert WallState.diff([tile(1), tile(3)], [tile(1), tile(2), tile(3)]) ==
               [{:insert, tile(2), 1}]

      assert WallState.diff([], [tile(1)]) == [{:insert, tile(1), 0}]
    end

    test "deletes a tile that is gone" do
      assert WallState.diff([tile(1), tile(2), tile(3)], [tile(1), tile(3)]) ==
               [{:delete, tile(2)}]

      assert WallState.diff([tile(1)], []) == [{:delete, tile(1)}]
    end

    test "deletes a tile that is gone and inserts one that changed in the same send" do
      old = [tile(1), tile(2), tile(3)]
      new = [tile(3, "plan"), tile(1)]

      assert WallState.diff(old, new) ==
               [{:delete, tile(2)}, {:delete, tile(3)}, {:insert, tile(3, "plan"), 0}]
    end

    test "sends the whole wall again when tiles that did not change changed places" do
      assert WallState.diff([tile(1), tile(2), tile(3)], [tile(3), tile(2), tile(1)]) == :reset
      assert WallState.diff([tile(1), tile(2)], [tile(2), tile(1)]) == :reset
    end
  end
end
