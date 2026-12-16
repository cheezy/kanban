defmodule Kanban.Repo.Migrations.DeleteBlogFeatureFlagToggles do
  @moduledoc """
  Deletes the stored gates of the blog feature flag (W3017), which hid the
  blog at `/blog` while it was an experiment. The blog is now public and the
  flag is gone from `Kanban.FeatureFlags`, so any row left in
  `fun_with_flags_toggles` for it is dead data that nothing reads.

  It predates the step in `docs/feature-flags.md` that defers the deletion
  until after the deploy (W2913), and deletes in the migration. It is plain SQL
  rather than a fun_with_flags call, because only `lib/kanban/feature_flags.ex`
  may name the library. `cleanup_statements/0` is public so
  `test/kanban/feature_flags/delete_blog_toggles_migration_test.exs` runs
  exactly the statements `up/0` does. Running them twice changes nothing.
  """

  use Ecto.Migration

  def up do
    Enum.each(cleanup_statements(), &execute/1)
  end

  # One-way cleanup: the flag no longer exists, so there is nothing to restore
  # its gates for.
  def down, do: :ok

  def cleanup_statements do
    ["DELETE FROM fun_with_flags_toggles WHERE flag_name = 'blog'"]
  end
end
