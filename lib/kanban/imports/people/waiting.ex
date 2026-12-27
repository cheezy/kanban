defmodule Kanban.Imports.People.Waiting do
  @moduledoc """
  The invitations of `Kanban.Imports.People.Invites` that wait to be sent: the
  jobs of `Kanban.Imports.Workers.InviteWorker` that have not finished.

  `addresses/3` looks them up for the whole workspace, not for one run. An
  invitation is to the workspace, so two runs that name one person must queue
  one job, or two jobs could send at the same moment and the second email would
  end the link in the first. For the same reason `lock/1` makes the invites of
  a workspace queue one after the other, whichever run they are on.

  `withdraw/2` ends the ones a later decision overrules. A waiting invitation
  has no row in `workspace_invitations` to revoke, so
  `Kanban.Workspaces.InvitationRevocation` and
  `Kanban.Workspaces.Invitations.revoke/2` call it. Without it, somebody who
  was removed, or whose invitation was revoked, would be invited again hours
  later. A job that is sending at that very moment can still finish.
  """

  import Ecto.Query, warn: false

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Imports
  alias Kanban.Imports.People
  alias Kanban.Imports.Run
  alias Kanban.Imports.Staging
  alias Kanban.Imports.Workers.InviteWorker
  alias Kanban.Repo
  alias Kanban.Workspaces.Invitation
  alias Kanban.Workspaces.Workspace

  @live_states ["available", "scheduled", "retryable", "executing"]

  @typedoc "One workspace, or every workspace of an Organization, archived ones included."
  @type scope :: {:organization | :workspace, integer()}

  @typedoc "Whose waiting invitations: to one address, chosen by one user, or all."
  @type whose :: {:address, String.t() | nil} | {:inviter, integer()} | :everyone

  @doc """
  Makes any other caller for the workspace wait until this transaction ends.
  Call it inside one, after the run's row is locked and before `addresses/3`.
  """
  @spec lock(integer()) :: :ok
  def lock(workspace_id) when is_integer(workspace_id) do
    key = "import_invites:#{workspace_id}"
    Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [key])
    :ok
  end

  @doc """
  The addresses, normalized, that wait for an invitation to the workspace of
  `run`, whose people are `people`. Only jobs that would send when their turn
  comes count: their run is in one of `statuses`, and whoever chose Invite may
  still import. The others must not keep somebody else from inviting the
  person. The staged issues of another run are read only while one of its
  invitations waits.
  """
  @spec addresses(Run.t(), [People.person()], [atom()]) :: MapSet.t(String.t())
  def addresses(%Run{id: id, workspace_id: workspace_id}, people, statuses) do
    {:workspace, workspace_id}
    |> live_jobs()
    |> where([run: r], r.status in ^statuses)
    |> Repo.all()
    |> from_inviters(workspace_id)
    |> Enum.group_by(& &1.run_id, & &1.args["account_id"])
    |> Enum.flat_map(&waiting_on(&1, id, people))
    |> MapSet.new()
  end

  defp waiting_on({id, account_ids}, id, people), do: addresses_of(people, account_ids)

  defp waiting_on({run_id, account_ids}, _id, _people),
    do: run_id |> collect() |> addresses_of(account_ids)

  defp addresses_of(people, account_ids) do
    for %{account_id: account_id, email: email} when is_binary(email) <- people,
        account_id in account_ids,
        do: Invitation.normalize_email(email)
  end

  # Asked once for each inviter, however many invitations they have waiting.
  defp from_inviters(jobs, workspace_id) do
    jobs
    |> Enum.group_by(& &1.args["inviter_id"])
    |> Enum.filter(fn {inviter_id, _jobs} -> may_invite?(inviter_id, workspace_id) end)
    |> Enum.flat_map(fn {_inviter_id, jobs} -> jobs end)
  end

  defp may_invite?(inviter_id, workspace_id) when is_integer(inviter_id) do
    scope = Scope.for_user(%User{id: inviter_id})

    case Imports.reload(scope, workspace_id) do
      {:ok, scope, workspace} -> Imports.can_import?(scope, workspace)
      {:error, _reason} -> false
    end
  end

  defp may_invite?(_inviter_id, _workspace_id), do: false

  @doc """
  Cancels the invitations that wait in `scope` and are `whose`. Call it inside
  the transaction of the change that overrules them, so that they end only if
  it commits. The staged issues are read only to find an address, and only
  while an invitation waits in `scope`. Returns how many were cancelled.
  """
  @spec withdraw(scope(), whose()) :: non_neg_integer()
  def withdraw({kind, id} = scope, whose)
      when kind in [:organization, :workspace] and is_integer(id) do
    scope
    |> live_jobs()
    |> Repo.all()
    |> only(whose)
    |> Enum.map(& &1.id)
    |> cancel()
  end

  defp only(jobs, :everyone), do: jobs
  defp only(jobs, {:inviter, id}), do: Enum.filter(jobs, &(&1.args["inviter_id"] == id))
  defp only(_jobs, {:address, nil}), do: []

  defp only(jobs, {:address, email}) do
    address = Invitation.normalize_email(email)

    jobs
    |> Enum.group_by(& &1.run_id)
    |> Enum.flat_map(fn {run_id, jobs} ->
      account_ids = run_id |> collect() |> accounts_with(address)
      Enum.filter(jobs, &(&1.args["account_id"] in account_ids))
    end)
  end

  defp accounts_with(people, address) do
    for person <- people,
        Invitation.normalize_email(person.email) == address,
        do: person.account_id
  end

  defp cancel([]), do: 0

  defp cancel(ids) do
    jobs = from(j in Oban.Job, where: j.id in ^ids)
    {:ok, count} = Oban.cancel_all_jobs(jobs)
    count
  end

  defp live_jobs(scope) do
    from(j in Oban.Job,
      join: r in Run,
      as: :run,
      on: fragment("?->>'run_id'", j.args) == fragment("?::text", r.id),
      where: j.worker == ^Oban.Worker.to_string(InviteWorker) and j.state in @live_states,
      where: r.workspace_id in subquery(workspace_ids(scope)),
      select: %{id: j.id, args: j.args, run_id: r.id}
    )
  end

  defp workspace_ids({:organization, id}),
    do: from(w in Workspace, where: w.organization_id == ^id, select: w.id)

  defp workspace_ids({:workspace, id}), do: from(w in Workspace, where: w.id == ^id, select: w.id)

  defp collect(run_id), do: %Run{id: run_id} |> Staging.people_items() |> People.collect()
end
