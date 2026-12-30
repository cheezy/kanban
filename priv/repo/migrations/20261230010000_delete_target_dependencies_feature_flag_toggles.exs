defmodule Kanban.Repo.Migrations.DeleteTargetDependenciesFeatureFlagToggles do
  @moduledoc """
  Removes the stored gates of the feature flag that hid dependencies between
  targets (W3249). It was on for everyone, and it is gone from
  `Kanban.FeatureFlags`. The `target_dependencies` table, which has the same
  name, holds the dependencies themselves and is not touched.

  Migrations run before the new release takes traffic, and servers still on
  the old release read the flag until the deploy ends, so this only schedules
  `Kanban.FeatureFlags.RetiredTogglesWorker` to delete the gates an hour
  later. A database with no gate for the flag gets no job. This follows the
  removal steps in `docs/feature-flags.md`.

  This calls application code (`RetiredTogglesWorker.insert_cleanup/2`), so a
  later rename of that module must keep this migration compiling and
  replayable on a fresh database.
  """

  use Ecto.Migration

  alias Kanban.FeatureFlags.RetiredTogglesWorker

  def up do
    case RetiredTogglesWorker.insert_cleanup(repo(), flag_name()) do
      {:ok, _job} -> :ok
      :skipped -> :ok
      {:error, changeset} -> raise "toggle cleanup insert failed: #{inspect(changeset.errors)}"
    end
  end

  # One-way: the flag no longer exists, so there is nothing to restore.
  def down, do: :ok

  def flag_name, do: "target_dependencies"
end
