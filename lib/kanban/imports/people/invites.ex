defmodule Kanban.Imports.People.Invites do
  @moduledoc """
  Inviting the unmatched people of a fetched run
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 15.1), for the People tab
  of the Mapping page.

  An invitation is a **workspace invitation** as a guest, through
  `Kanban.Workspaces.Invitations`, with no board: nobody joins a board before
  they accept. `Kanban.Imports.People.match/3` finds whoever accepts before
  Import, since it matches again each time.

    * `load/3` lists the unmatched people and where each one stands.
    * `invite/4` checks the caller and the person and queues one job,
      `Kanban.Imports.Workers.InviteWorker`. It sends nothing itself.
    * `deliver/3`, called by that job, checks everything again and sends. Past
      the inviter's hourly limit the job waits and tries again.

  **One invitation per person.** The check for an earlier invitation and the
  insert of the job happen under a lock on the workspace's invites
  (`Kanban.Imports.People.Waiting`), so a double click, two open pages and two
  runs of the workspace queue one job. Both compare addresses, not Jira
  accounts, so two accounts with one address count once. An address with an
  open invitation to the workspace, wherever it was sent from, is not invited
  again, not even when it was sent while the job was about to send
  (`renew: false`); one whose invitation expired or was revoked can be.

  Nothing is stored here. *Waiting* is a job that has not finished and whose
  inviter may still invite, and *invited* is an open invitation. A job holds
  ids only: the address is read from the staged issues when it is sent. The
  invitation is saved before its email goes out, as everywhere in Stride: when
  the mail server refuses the email, the person shows as invited, and the
  workspace settings can send it again.

  A job that waits ends when its invitation would undo a later decision: the
  person was removed or their invitation revoked, the inviter was removed as an
  org-admin, or the workspace was archived
  (`Kanban.Workspaces.InvitationRevocation`).

  The address comes from Jira and is not verified: whoever holds the mailbox
  can accept.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Imports
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Mapping.Overview
  alias Kanban.Imports.Paths
  alias Kanban.Imports.People
  alias Kanban.Imports.People.Waiting
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Run
  alias Kanban.Imports.Staging
  alias Kanban.Imports.Workers.InviteWorker
  alias Kanban.RateLimit
  alias Kanban.Repo
  alias Kanban.Workspaces.Invitation
  alias Kanban.Workspaces.Invitations
  alias Kanban.Workspaces.Workspace

  @typedoc """
  Where an unmatched person stands: they can be invited, their invitation
  waits to be sent, it was sent and is still open, or they cannot be invited
  because Jira hides their address or it is not a valid one.
  """
  @type state :: :invitable | :waiting | :invited | :no_email | :bad_email

  @type row :: %{id: String.t(), person: People.person(), state: state()}

  @typedoc """
  What the People tab shows. `people` is everyone the issues name, to pass to
  the next `load/3`, which then need not read every staged issue again.
  """
  @type view :: %{people: [People.person()], matched: non_neg_integer(), rows: [row()]}

  @typedoc "Why a person was not invited: something about them, or a run error."
  @type error ::
          Imports.run_error()
          | :not_fetched
          | :unknown_person
          | :already_matched
          | :already_invited
          | :already_waiting
          | :email_hidden
          | :email_invalid

  @role "guest"

  # Import does not end a wait: the person asked for the invitation, and the
  # addresses stay staged for a while after it. A run that failed, was
  # cancelled or was undone sends nothing more.
  @sending_statuses [:fetched, :importing, :imported]

  # A place frees when the limiter's window ends, which it does not say, so
  # look again every ten to fifteen minutes. The spread keeps a long queue from
  # waking all at once.
  @wait_seconds 600
  @wait_spread_seconds 300

  @doc """
  The unmatched people of the run `run_id`, most issues first, or nil once the
  run is no longer `fetched`. `{:error, :not_found}` as for
  `Kanban.Imports.get_run/2`. `known` is the `people` of an earlier load;
  without it this reads every staged issue, so call it from a task.
  """
  @spec load(Scope.t() | nil, integer(), [People.person()] | nil) ::
          {:ok, view() | nil} | {:error, :not_found}
  def load(scope, run_id, known \\ nil) when is_integer(run_id) do
    with {:ok, run} <- Imports.get_run(scope, run_id), do: {:ok, view(run, scope.user, known)}
  end

  defp view(%Run{status: :fetched} = run, actor, known) do
    people = known || collect(run)
    # The jobs are read before the invitations, so one that finishes in
    # between shows as invited, not as never asked for.
    waiting = Waiting.addresses(run, people, @sending_statuses)
    {matched, rows} = rows(run, people, actor, waiting)

    %{people: people, matched: matched, rows: rows}
  end

  defp view(%Run{}, _actor, _known), do: nil

  @doc """
  Queues the invitation of the person with the Jira account `account_id` of
  `run`. The caller's role is read again
  (`Kanban.Imports.Paths.authorize_choice/3`), and so are the person and any
  earlier invitation, while the run's row is locked. Tells the open pages of
  the run. Options: `:surface` (default `:context`).
  """
  @spec invite(Scope.t() | nil, Run.t(), String.t(), keyword()) :: :ok | {:error, error()}
  def invite(scope, %Run{} = run, account_id, opts \\ []) when is_binary(account_id) do
    with {:ok, actor} <- Paths.authorize_choice(scope, run, opts),
         {:ok, current} <- Queries.update_fetched_run(run, &enqueue(&1, account_id, actor)) do
      Fetch.broadcast(current)
    end
  end

  # Runs inside the run's transaction, so the job commits with the check and
  # before the workspace's next invite looks.
  defp enqueue(run, account_id, actor) do
    people = collect(run)
    :ok = Waiting.lock(run.workspace_id)
    waiting = Waiting.addresses(run, people, @sending_statuses)

    with {:ok, _email} <- address(run, people, account_id, actor, waiting),
         {:ok, _job} <- insert_job(run, account_id, actor) do
      {:ok, []}
    end
  end

  defp insert_job(run, account_id, actor) do
    %{run_id: run.id, account_id: account_id, inviter_id: actor.id}
    |> InviteWorker.new()
    |> Oban.insert()
  end

  @doc """
  Sends the invitation a job waits to send. `{:snooze, seconds}` while the
  inviter is past the hourly limit; `:ok` when it was sent, and when there is
  nothing left to send: the run ended without an import, its staged issues are
  gone, the inviter may no longer invite, or the person was matched or invited
  meanwhile.
  """
  @spec deliver(integer(), String.t(), integer()) :: :ok | {:snooze, pos_integer()}
  def deliver(run_id, account_id, inviter_id)
      when is_integer(run_id) and is_binary(account_id) and is_integer(inviter_id) do
    case Queries.get_run_by_id(run_id) do
      %Run{status: status} = run when status in @sending_statuses ->
        run |> send_invitation(account_id, inviter_id) |> settle(run)

      _ended ->
        :ok
    end
  end

  # The limit is looked at first: a queue that waits for hours should neither
  # read the staged issues nor audit a refusal each time it wakes.
  defp send_invitation(run, account_id, inviter_id) do
    scope = Scope.for_user(%User{id: inviter_id})

    with :ok <- RateLimit.peek(:invite, identity: "user:#{inviter_id}"),
         {:ok, inviter} <- Paths.authorize_choice(scope, run, surface: :oban),
         {:ok, email} <- address(run, collect(run), account_id, inviter, MapSet.new()) do
      Invitations.invite_to_workspace(
        inviter,
        run.workspace_id,
        %{"email" => email, "role" => @role},
        &accept_url/1,
        # Somebody may have invited the person since `address/5` looked.
        renew: false
      )
    end
  end

  defp settle({:error, {:rate_limited, _window}}, _run), do: wait()
  # Another invitation took the last place since the limit was looked at.
  defp settle({:error, :rate_limited}, _run), do: wait()
  defp settle(_sent_or_refused, run), do: Fetch.broadcast_by_id(run.id)

  defp wait, do: {:snooze, @wait_seconds + :rand.uniform(@wait_spread_seconds)}

  defp accept_url(token), do: KanbanWeb.Endpoint.url() <> "/invitations/" <> token

  # -- where a person stands ---------------------------------------------------

  # The address to invite, or why not. A job passes no waiting addresses: its
  # own would be one of them.
  defp address(run, people, account_id, actor, waiting) do
    {_matched, rows} = rows(run, people, actor, waiting)

    cond do
      row = Enum.find(rows, &(&1.person.account_id == account_id)) -> invitable(row)
      Enum.any?(people, &(&1.account_id == account_id)) -> {:error, :already_matched}
      true -> {:error, :unknown_person}
    end
  end

  defp invitable(%{state: :invitable, person: person}), do: {:ok, person.email}
  defp invitable(%{state: :waiting}), do: {:error, :already_waiting}
  defp invitable(%{state: :invited}), do: {:error, :already_invited}
  defp invitable(%{state: :no_email}), do: {:error, :email_hidden}
  defp invitable(%{state: :bad_email}), do: {:error, :email_invalid}

  defp rows(run, people, actor, waiting) do
    workspace = Repo.get!(Workspace, run.workspace_id)
    %{matched: matched, unmatched: unmatched} = People.match(workspace, people, actor)
    invited = invited_addresses(actor, workspace)

    rows =
      for person <- unmatched do
        state = state(person, invited, waiting)
        %{id: Overview.row_id(person.account_id), person: person, state: state}
      end

    {length(matched), rows}
  end

  # Invited comes before waiting: a job that has just sent is not finished yet.
  defp state(%{email: nil}, _invited, _waiting), do: :no_email

  defp state(%{email: email}, invited, waiting) do
    address = Invitation.normalize_email(email)

    cond do
      not valid?(email) -> :bad_email
      address in invited -> :invited
      address in waiting -> :waiting
      true -> :invitable
    end
  end

  defp valid?(email),
    do: Invitations.change_workspace_invitation(%{"email" => email, "role" => @role}).valid?

  defp invited_addresses(actor, workspace) do
    now = DateTime.utc_now()

    for invitation <- Invitations.list_pending(actor, workspace),
        Invitation.pending?(invitation, now),
        into: MapSet.new(),
        do: Invitation.normalize_email(invitation.email)
  end

  defp collect(run), do: run |> Staging.people_items() |> People.collect()
end
