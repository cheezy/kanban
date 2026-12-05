defmodule Kanban.Reviews.ApprovalChallengePurgeWorker do
  @moduledoc """
  Daily cron job (`Oban.Plugins.Cron`, at 03:53 UTC, on the `:maintenance`
  queue) that deletes old approval challenges
  (`docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md` §8): every challenge
  whose 2 minutes ran out more than a day ago, used or not, through
  `Kanban.Reviews.Approval.purge_challenges/2`. An expired challenge is kept
  for that day so a late retry is told its nonce expired. Running it twice
  deletes nothing the second time.
  """

  # A run that fails is simply re-run by the next day's cron tick.
  use Oban.Worker, queue: :maintenance, max_attempts: 1

  alias Kanban.Reviews.Approval

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    _deleted = Approval.purge_challenges(DateTime.utc_now())
    :ok
  end
end
