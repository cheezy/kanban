defmodule KanbanWeb.WaitingOnTextTest do
  @moduledoc """
  Tests for `KanbanWeb.WaitingOnText.line/2`, the "Waits on" line shared by
  the target header and the program rows (W3164).
  """
  use ExUnit.Case, async: true

  alias KanbanWeb.WaitingOnText

  describe "line/2" do
    test "names a visible predecessor with its estimate" do
      assert WaitingOnText.line(%{target_id: 7, name: "Platform", estimate: ~D[2027-03-01]}, true) ==
               "Waits on Platform (est. Mar 1, 2027)"
    end

    test "names no target when the predecessor is hidden" do
      assert WaitingOnText.line(%{target_id: nil, name: nil, estimate: ~D[2027-03-01]}, true) ==
               "Waits on another target (est. Mar 1, 2027)"
    end

    test "is nil with nothing waiting, no estimate, or dependencies off" do
      assert WaitingOnText.line(nil, true) == nil
      assert WaitingOnText.line(%{target_id: 7, name: "Platform", estimate: nil}, true) == nil

      assert WaitingOnText.line(
               %{target_id: 7, name: "Platform", estimate: ~D[2027-03-01]},
               false
             ) ==
               nil
    end

    test "translates the line and the date" do
      line =
        Gettext.with_locale(KanbanWeb.Gettext, "de", fn ->
          WaitingOnText.line(%{target_id: nil, name: nil, estimate: ~D[2027-03-01]}, true)
        end)

      assert line =~ "Wartet auf eine andere Zielvorgabe"
      refute line =~ "Waits on"
    end
  end
end
