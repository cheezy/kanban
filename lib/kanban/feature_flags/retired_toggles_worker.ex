defmodule Kanban.FeatureFlags.RetiredTogglesWorker do
  @moduledoc """
  Deletes the stored gates of a feature flag that has been removed from
  `Kanban.FeatureFlags`, an hour after the release that removed it was
  migrated (W2913).

  Migrations run before the new release takes traffic, while servers on the
  old release still read the flag. Deleting its gates in the migration would
  make those servers read it as off for the rest of the deploy, so the
  migration only schedules this job with `insert_cleanup/2`, and the gates
  stay until every server runs code that no longer reads them. A rollback
  inside that hour finds the gates still there.

  The job refuses a flag that is still registered, or a name that is not a
  flag name, so it can never delete a live flag's gates. Running it twice
  deletes nothing the second time. It uses plain SQL on the
  `fun_with_flags_toggles` table, because only `lib/kanban/feature_flags.ex`
  may name the library.
  """

  # The migration inserts the job straight through its repo, which skips
  # Oban's uniqueness check, so the worker declares none.
  use Oban.Worker, queue: :maintenance, max_attempts: 5

  import Ecto.Query

  alias Kanban.FeatureFlags
  alias Kanban.Repo

  @table "fun_with_flags_toggles"
  @delay {1, :hour}
  @name ~r/\A[a-z][a-z0-9_]{0,63}\z/

  @doc """
  Schedules the cleanup of `flag_name`'s gates an hour from now through
  `repo`, which is the migration's `repo()`, since Oban is not running
  during `bin/migrate`. A database holding no gate for
  the flag gets no job, so a fresh database stays clean.
  """
  @spec insert_cleanup(module(), String.t()) ::
          {:ok, Oban.Job.t()} | {:error, Ecto.Changeset.t()} | :skipped
  def insert_cleanup(repo, flag_name) when is_binary(flag_name) do
    if flag_name |> gates() |> repo.exists?() do
      %{"flag" => flag_name}
      |> new(scheduled_in: @delay)
      |> repo.insert()
    else
      :skipped
    end
  end

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"flag" => flag_name}}) when is_binary(flag_name) do
    cond do
      not Regex.match?(@name, flag_name) -> {:cancel, :invalid_flag}
      registered?(flag_name) -> {:cancel, :registered_flag}
      true -> delete_gates(flag_name)
    end
  end

  def perform(%Oban.Job{}), do: {:cancel, :invalid_flag}

  defp registered?(flag_name),
    do: Enum.any?(FeatureFlags.flags(), &(Atom.to_string(&1) == flag_name))

  defp delete_gates(flag_name) do
    {_deleted, _} = flag_name |> gates() |> Repo.delete_all()
    :ok
  end

  defp gates(flag_name), do: from(t in @table, where: t.flag_name == ^flag_name)
end
