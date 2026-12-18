defmodule Kanban.HookOutcomeDocsTest do
  @moduledoc """
  Pins the W3277 note on the claim, complete, mark_reviewed and after_goal
  API pages: each says its hook result is recorded as a hook outcome without
  its output, and that a refused request records nothing. The in-app guide
  serves the `priv/docs/api` copies, so both copies are read.
  """
  use ExUnit.Case, async: true

  # page => {the text that opens the note, the hook it records}
  @pages %{
    "post_tasks_claim.md" => {"### Recorded as a hook outcome", "before_doing"},
    "patch_tasks_id_complete.md" => {"### Recorded as hook outcomes", "after_doing"},
    "patch_tasks_id_mark_reviewed.md" => {"### Recorded as a hook outcome", "after_review"},
    "patch_tasks_id_after_goal.md" =>
      {"Each stored report is also recorded as an `after_goal` hook outcome", "after_goal"}
  }

  defp note(path, opening) do
    text = path |> File.read!() |> String.replace(~r/\s+/, " ")
    assert [_before, rest] = String.split(text, opening, parts: 2), "#{path} has no #{opening}"
    rest |> String.split(" #", parts: 2) |> hd()
  end

  for dir <- ["docs/api", "priv/docs/api"], {page, {opening, hook}} <- @pages do
    @path Path.join(dir, page)
    @opening opening
    @hook hook

    test "#{@path} says the result is recorded as a hook outcome without its output" do
      note = note(@path, @opening)

      assert note =~ "`#{@hook}`" or @opening =~ "`#{@hook}`"
      assert note =~ ~r/The `output` is never (stored|part of the outcome)/
      assert note =~ ~r/refused/
      assert note =~ "records nothing"
    end
  end
end
