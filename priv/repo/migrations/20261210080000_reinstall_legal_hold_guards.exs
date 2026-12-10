defmodule Kanban.Repo.Migrations.ReinstallLegalHoldGuards do
  @moduledoc """
  Brings the legal-hold guards and revision triggers to their current text.

  - A delete guard on `workspaces`, and move guards that refuse rewriting the
    id of a workspace, a column holding tasks, or a task on a held board.
    Under `session_replication_role = replica` the foreign keys stop nothing,
    and a held board whose workspace, column or task row had gone or been
    re-keyed was one the guards could no longer find.
  - The revisions guard allows an update that only adds hold ids, and refuses
    deleting a revision while an active hold covers its board, so a hold
    placed after an edit keeps that edit's earlier version.
  - A move into or out of a Done column (`completed_at`) keeps no revision.

  The text comes from `Kanban.LegalHolds.Guards` and
  `Kanban.LegalHolds.Guards.RevisionTriggers`; their `reinstall_statements/0`
  replace each function in place and recreate each trigger. Down leaves the
  current text in place: the earlier text no longer exists anywhere to
  restore, and the current guards refuse more, never less.
  """
  use Ecto.Migration

  alias Kanban.LegalHolds.Guards
  alias Kanban.LegalHolds.Guards.RevisionTriggers

  def up do
    Enum.each(Guards.reinstall_statements(), &execute/1)
    Enum.each(RevisionTriggers.reinstall_statements(), &execute/1)
  end

  def down, do: :ok
end
