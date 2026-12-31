defmodule Kanban.Repo.Migrations.AddMessagesToGoalProgressFollowers do
  @moduledoc """
  Lets a followed goal's progress be sent, and its end be told, once.

    * `message_due_at` is when the follow's waiting message is due, and nil when
      none waits. An ended row that has one is still owed its end message.
    * `last_turn_at` is when a message last had its turn, so the next one waits.
    * A row outlives its goal, because the device is still told that a deleted
      goal's progress is over. So `goal_id` keeps its index and loses its key;
      `Kanban.Push.GoalProgressEnding` deletes the rows of deleted goals.
    * An ended row keeps its token until its end message was sent.

  The table is new and nearly empty, so checking its rows is quick. The
  `lock_timeout` keeps a waiting lock from queueing every write to `tasks`
  behind it; when it runs out, nothing has changed and the migration can be run
  again.

  Rolling back deletes the rows whose goal is gone and clears the tokens of
  ended rows, neither of which the old table can hold.
  """
  use Ecto.Migration

  def after_begin do
    repo().query!("SET LOCAL lock_timeout TO '5s'")
  end

  def up do
    alter table(:goal_progress_followers) do
      add :message_due_at, :utc_datetime_usec
      add :last_turn_at, :utc_datetime_usec
    end

    drop constraint(:goal_progress_followers, :goal_progress_followers_goal_id_fkey)
    drop constraint(:goal_progress_followers, :goal_progress_followers_ended_token)

    create constraint(:goal_progress_followers, :goal_progress_followers_ended_token,
             check: "ended_at IS NULL OR activity_token IS NULL OR message_due_at IS NOT NULL"
           )

    create index(:goal_progress_followers, [:started_at], where: "ended_at IS NULL")
  end

  def down do
    execute """
    DELETE FROM goal_progress_followers f
    WHERE NOT EXISTS (SELECT 1 FROM tasks t WHERE t.id = f.goal_id)
    """

    execute """
    UPDATE goal_progress_followers SET activity_token = NULL, environment = NULL
    WHERE ended_at IS NOT NULL
    """

    drop index(:goal_progress_followers, [:started_at])
    drop constraint(:goal_progress_followers, :goal_progress_followers_ended_token)

    create constraint(:goal_progress_followers, :goal_progress_followers_ended_token,
             check: "ended_at IS NULL OR activity_token IS NULL"
           )

    execute """
    ALTER TABLE goal_progress_followers
      ADD CONSTRAINT goal_progress_followers_goal_id_fkey
      FOREIGN KEY (goal_id) REFERENCES tasks(id) ON DELETE CASCADE
    """

    alter table(:goal_progress_followers) do
      remove :message_due_at
      remove :last_turn_at
    end
  end
end
