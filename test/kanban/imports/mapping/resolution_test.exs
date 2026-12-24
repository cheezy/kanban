defmodule Kanban.Imports.Mapping.ResolutionTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.Mapping.Resolution

  doctest Resolution

  test "reason/1 names each resolution that closes an issue without doing it" do
    reasons = %{
      "Won't Do" => :wontdo,
      "Won’t Fix" => :wontdo,
      "Declined" => :wontdo,
      "Cannot Reproduce" => :wontdo,
      "Cancelled" => :cancelled,
      "CANCELED" => :cancelled,
      " Duplicate " => :duplicate,
      "Done" => nil,
      "" => nil
    }

    for {name, reason} <- reasons, do: assert(Resolution.reason(name) == reason, name)
  end
end
