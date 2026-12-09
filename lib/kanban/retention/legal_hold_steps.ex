defmodule Kanban.Retention.LegalHoldSteps do
  @moduledoc """
  The legal hold steps of `Kanban.Retention.PurgeWorker`
  (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §6.5, §6.6, §12.3).

    * `apply_due_releases/1` runs first, before every other step, so the
      same run applies retention to what is no longer held. Each due release
      is its own step and transaction (`Kanban.LegalHolds.Releases`): one
      that fails rolls back, emails nobody, is named
      `legal_hold_release:<hold id>` in `failed_steps` and is tried again
      the next night, and the others still apply.
    * `purge_revisions/2` deletes the revisions whose holds were all released
      more than 30 days ago (`Kanban.LegalHolds.Revisions.purge_released/2`);
      a failure is named `legal_hold_revisions`.

  Both return the `failed_steps` entries they add, and nothing else: the
  `retention_purge` event keeps its keys.
  """

  alias Kanban.LegalHolds.Releases
  alias Kanban.LegalHolds.Revisions
  alias Kanban.Retention.Step

  @doc "Applies every release due at `now`; returns the failed steps."
  @spec apply_due_releases(DateTime.t()) :: [String.t()]
  def apply_due_releases(now) do
    case Step.run(:legal_hold_releases, fn -> {:ok, Releases.list_due(now)} end) do
      {:ok, hold_ids} -> Enum.flat_map(hold_ids, &apply_due_release(&1, now))
      :error -> ["legal_hold_releases"]
    end
  end

  defp apply_due_release(hold_id, now) do
    step = {:legal_hold_release, hold_id}

    case Step.run(step, fn -> Releases.apply_due(hold_id, now) end) do
      {:ok, _applied_or_not_due} ->
        []

      failure ->
        Step.log_refused(step, failure)
        ["legal_hold_release:#{hold_id}"]
    end
  end

  @doc "Purges the revisions released holds no longer keep; returns the failed steps."
  @spec purge_revisions(DateTime.t(), pos_integer()) :: [String.t()]
  def purge_revisions(now, batch_size) do
    case Step.run(:legal_hold_revisions, fn ->
           {:ok, Revisions.purge_released(now, batch_size)}
         end) do
      {:ok, _removed} -> []
      :error -> ["legal_hold_revisions"]
    end
  end
end
