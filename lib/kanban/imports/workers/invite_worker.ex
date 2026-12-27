defmodule Kanban.Imports.Workers.InviteWorker do
  @moduledoc """
  Sends one invitation to an unmatched person of a Jira import run
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 15.1), on the
  `notifications` queue: it sends one email, and must not wait behind the long
  jobs of the `imports` queue.

  Enqueued by `Kanban.Imports.People.Invites.invite/4` with the run's id, the
  person's Jira account id and the inviter's id, never the address or a token.
  `Kanban.Imports.People.Invites.deliver/3` reads the rest again, the inviter's
  rights included, and decides.

  Past the inviter's hourly limit the job snoozes, which uses up no attempt and
  has no cap: two hundred people take ten hours. It ends by itself when the run
  does, or when the run's staged issues are deleted.

  The job is not `unique`: two Jira accounts can share an address, which Oban
  cannot see. `invite/4` checks for a waiting job under a lock instead
  (`Kanban.Imports.People.Waiting`). A job that runs twice sends once, since
  the first run leaves an open invitation.
  """

  use Oban.Worker, queue: :notifications, max_attempts: 10

  alias Kanban.Imports.People.Invites

  @impl Oban.Worker
  def perform(%Oban.Job{
        args: %{"run_id" => run_id, "account_id" => account_id, "inviter_id" => inviter_id}
      })
      when is_integer(run_id) and is_binary(account_id) and is_integer(inviter_id),
      do: Invites.deliver(run_id, account_id, inviter_id)

  def perform(%Oban.Job{}), do: :ok
end
