defmodule Kanban.Tasks.IdentifiersTest do
  use ExUnit.Case, async: true

  alias Kanban.Tasks.Identifiers

  # What the two generators number, and in which order, is tested through
  # Kanban.Tasks and Kanban.Imports.Writer.
  test "identifier/2 puts the letter of the type before the number" do
    assert Identifiers.identifier(:work, 1) == "W1"
    assert Identifiers.identifier(:defect, 12) == "D12"
    assert Identifiers.identifier(:goal, 3) == "G3"
  end
end
