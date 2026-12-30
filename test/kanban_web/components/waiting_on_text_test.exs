defmodule KanbanWeb.WaitingOnTextTest do
  @moduledoc """
  Tests for `KanbanWeb.WaitingOnText.line/1`, the "Waits on" line shared by
  the target header and the program rows (W3164).
  """
  use ExUnit.Case, async: true

  alias KanbanWeb.WaitingOnText

  @named %{target_id: 7, name: "Platform", estimate: ~D[2027-03-01]}
  @hidden %{target_id: nil, name: nil, estimate: ~D[2027-03-01]}

  test "WaitingOnText.line/1 returns the named and unnamed lines and nil without an estimate" do
    assert WaitingOnText.line(@named) == "Waits on Platform (est. Mar 1, 2027)"
    assert WaitingOnText.line(@hidden) == "Waits on another target (est. Mar 1, 2027)"
    assert WaitingOnText.line(%{@named | estimate: nil}) == nil
    assert WaitingOnText.line(nil) == nil
  end

  test "translates the line and the date" do
    line =
      Gettext.with_locale(KanbanWeb.Gettext, "de", fn -> WaitingOnText.line(@hidden) end)

    assert line =~ "Wartet auf eine andere Zielvorgabe"
    refute line =~ "Waits on"
  end
end
