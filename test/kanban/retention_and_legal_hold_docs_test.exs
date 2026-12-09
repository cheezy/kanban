defmodule Kanban.RetentionAndLegalHoldDocsTest do
  @moduledoc """
  Guards how docs/retention-and-legal-hold.md describes what a legal hold
  protects (W2885).

  A hold is enforced by the application and by database triggers the
  application's own role owns, so it guards against bugs and mistakes, not
  against whoever controls the application or the database. The guide must
  say so, point org-admins at audit log streaming, and never promise more.
  """
  use ExUnit.Case, async: true

  @root Path.expand("../..", __DIR__)
  @guide "docs/retention-and-legal-hold.md"

  # Wording that would promise more than a hold can deliver.
  @overpromises [
    ~r/(cannot|can't|can not) be deleted by anyone/i,
    ~r/nobody can (delete|remove|get around)/i,
    ~r/no one can (delete|remove|get around)/i,
    ~r/tamper[- ]?proof/i,
    ~r/impossible to (delete|remove)/i,
    ~r/can never be (deleted|removed)/i
  ]

  describe "docs/retention-and-legal-hold.md" do
    test "never promises that held data cannot be deleted by anyone" do
      text = read(@guide)

      for pattern <- @overpromises do
        refute text =~ pattern, "#{@guide} overpromises: #{inspect(pattern)}"
      end
    end

    test "says a hold does not guard against whoever controls the application or database" do
      section = section(read(@guide), "## What a hold cannot do")

      assert section =~ "A hold guards against bugs, mistakes"

      assert section =~
               "It does not guard against whoever controls the application or the database"

      assert section =~
               "The audit log of every hold, release and refused deletion is the evidence"
    end

    test "recommends audit log streaming for Organizations that rely on holds" do
      section = section(read(@guide), "## What a hold cannot do")

      assert section =~ "### Stream the audit log"
      assert section =~ "[Audit Log Streaming](audit-log-streaming.md)"
    end
  end

  defp read(relative), do: @root |> Path.join(relative) |> File.read!()

  # The text from `heading` up to the next level-two heading.
  defp section(text, heading) do
    [_, rest] = String.split(text, heading <> "\n", parts: 2)
    rest |> String.split(~r/^## /m, parts: 2) |> hd()
  end
end
