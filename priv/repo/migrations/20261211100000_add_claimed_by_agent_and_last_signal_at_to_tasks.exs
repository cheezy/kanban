defmodule Kanban.Repo.Migrations.AddClaimedByAgentAndLastSignalAtToTasks do
  @moduledoc """
  Adds the claiming agent and the last sign of life to `tasks` (W3167, live
  agent view design §14.1).

  - `claimed_by_agent` is the agent that claimed the task, so the roster stops
    attributing a claimed task to whoever created it.
  - `last_signal_at` is the last time a claimed task showed signs of life.

  Both are null on every existing row; old claims are not backfilled from
  `created_by_agent`, and the roster falls back to its earlier rule for them.

  Both are claim state rather than content, so the legal-hold revision trigger
  excludes them beside `claimed_at` and `claim_expires_at`, and a claim or a
  signal on a held task keeps no revision. `up` reinstalls the guards and the
  revision triggers from `Kanban.LegalHolds.Guards` and
  `Kanban.LegalHolds.Guards.RevisionTriggers`, as
  `20261210080000_reinstall_legal_hold_guards.exs` does. `down` drops the two
  columns and leaves the trigger text in place: excluding a column that does
  not exist changes nothing, and the earlier text exists nowhere to restore.
  """
  use Ecto.Migration

  alias Kanban.LegalHolds.Guards
  alias Kanban.LegalHolds.Guards.RevisionTriggers

  def up do
    alter table(:tasks) do
      add :claimed_by_agent, :string
      add :last_signal_at, :utc_datetime_usec
    end

    flush()

    Enum.each(Guards.reinstall_statements(), &execute/1)
    Enum.each(RevisionTriggers.reinstall_statements(), &execute/1)
  end

  def down do
    alter table(:tasks) do
      remove :claimed_by_agent
      remove :last_signal_at
    end
  end
end
