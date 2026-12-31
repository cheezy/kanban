defmodule Kanban.Organizations.SecurityPolicies do
  @moduledoc """
  Reads and changes Organization security policies
  (`Kanban.Organizations.SecurityPolicy`) and answers what the two-factor
  requirement, and whether task titles are hidden in push notifications,
  mean for one user. Turning `refuse_code_diffs` on also clears the code
  diffs already stored on the Organization's boards
  (`Kanban.Organizations.CodeDiffPolicy`).

  Only an enabled org-admin changes a policy, and only their own
  Organization's: `update_policy/2` takes the Organization from the actor's
  membership, never from params, and re-reads the role from the database on
  every call. Each saved change records an `organization_policy_updated` audit
  event with the old and new values of the fields that changed.

  How long the Organization keeps archived tasks is not one of those fields
  (D12): it has its own functions, `set_archived_task_retention/2`,
  `cancel_archived_task_retention_change/1` and
  `preview_archived_task_retention/2`, whose 7-day wait for a shorter period,
  audit actions and emails live in `Kanban.Organizations.ArchivedTaskRetention`.

  ## Two-factor grace deadlines

  A member's deadline is the moment their grace started plus
  `two_factor_grace_days`. It started at the later of the moment the
  requirement was turned on (`two_factor_enforced_at`) and the moment they
  first joined under it, so existing members are never locked out the moment
  the policy is enabled, and someone who joins later gets their own grace
  period.

  Grace counts once per user per Organization (decided 2026-10-21): the start
  is recorded (`Kanban.Organizations.TwoFactorGrace`) for every member when the
  requirement is turned on, and for anyone else the first time their status
  is read, so leaving and re-joining (a SCIM deactivate and re-activate, being
  removed and re-added, a single sign-on rejoin) keeps it instead of starting
  again from the new membership. A record belongs to one
  `two_factor_enforced_at`: turning the requirement off and on again, or
  shortening the grace days (which restamps it), starts everyone's grace
  again, and someone who first joins after that gets their own. The record
  only fixes when grace started; whether the requirement applies is still read
  from the policy and the membership, so turning the policy off, or leaving
  the Organization, takes effect on the next request.
  """
  import Ecto.Query, warn: false

  alias Kanban.Accounts.TwoFactor
  alias Kanban.Accounts.User
  alias Kanban.AuditLog
  alias Kanban.Organizations
  alias Kanban.Organizations.ArchivedTaskCutoffs
  alias Kanban.Organizations.ArchivedTaskRetention
  alias Kanban.Organizations.CodeDiffPolicy
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Organizations.SecurityPolicy
  alias Kanban.Organizations.TwoFactorGrace
  alias Kanban.Repo

  @seconds_per_day 24 * 60 * 60

  @type two_factor_status ::
          :not_required | :enrolled | {:grace, DateTime.t()} | {:overdue, DateTime.t()}

  @doc """
  Returns the Organization's stored policy, or an unsaved one with the
  defaults (no two-factor requirement, audit events kept forever).
  """
  @spec policy_for_organization(pos_integer()) :: SecurityPolicy.t()
  def policy_for_organization(organization_id) when is_integer(organization_id) do
    Repo.get_by(SecurityPolicy, organization_id: organization_id) ||
      %SecurityPolicy{organization_id: organization_id}
  end

  @doc "Returns a changeset for the policy form."
  @spec change_policy(SecurityPolicy.t(), map()) :: Ecto.Changeset.t()
  def change_policy(%SecurityPolicy{} = policy, attrs \\ %{}) do
    SecurityPolicy.changeset(policy, attrs, DateTime.utc_now())
  end

  @doc """
  Saves `attrs` onto the actor's own Organization's policy.

  Returns `{:error, :unauthorized}`, writing nothing, unless `actor` is an
  enabled org-admin, read from the database.

  A save that changes no field is a no-op (D5): nothing is written, so
  `updated_by_id` still names the last admin who changed something and
  `updated_at` keeps its time, and no audit event or telemetry is recorded.
  It returns `{:ok, policy}` with the stored policy (or the unsaved defaults
  when the Organization has no row), so the page shows its saved flash as for
  any other save.
  """
  @spec update_policy(User.t(), map()) ::
          {:ok, SecurityPolicy.t()} | {:error, :unauthorized} | {:error, Ecto.Changeset.t()}
  def update_policy(%User{} = actor, attrs) when is_map(attrs) do
    with {:ok, organization_id} <- org_admin_organization_id(actor),
         {:ok, {policy, old}} <- save_policy(organization_id, actor, attrs) do
      record_update(policy, old, actor)
      {:ok, policy}
    end
  end

  @doc """
  Sets how long the actor's own Organization keeps archived tasks: a choice
  no shorter than the period in force applies at once, a shorter one waits 7
  days. See `Kanban.Organizations.ArchivedTaskRetention.set/3`.
  """
  @spec set_archived_task_retention(User.t(), map()) ::
          {:ok, SecurityPolicy.t()} | {:error, :unauthorized} | {:error, Ecto.Changeset.t()}
  def set_archived_task_retention(%User{} = actor, attrs),
    do: ArchivedTaskRetention.set(actor, attrs)

  @doc """
  Cancels the actor's own Organization's waiting archived task retention
  change. See `Kanban.Organizations.ArchivedTaskRetention.cancel/1`.
  """
  @spec cancel_archived_task_retention_change(User.t()) ::
          {:ok, SecurityPolicy.t()}
          | {:error, :unauthorized | :no_pending_change}
          | {:error, Ecto.Changeset.t()}
  defdelegate cancel_archived_task_retention_change(actor),
    to: ArchivedTaskRetention,
    as: :cancel

  @doc """
  What `set_archived_task_retention/2` would do, without writing. See
  `Kanban.Organizations.ArchivedTaskRetention.preview/3`.
  """
  @spec preview_archived_task_retention(User.t(), map()) ::
          {:ok, ArchivedTaskRetention.preview()}
          | {:error, :unauthorized}
          | {:error, Ecto.Changeset.t()}
  def preview_archived_task_retention(%User{} = actor, attrs),
    do: ArchivedTaskRetention.preview(actor, attrs)

  @doc """
  Returns a changeset for the archived task retention form, checked by
  `SecurityPolicy.archived_task_retention_changeset/2`. It writes nothing.
  """
  @spec change_archived_task_retention(SecurityPolicy.t(), map()) :: Ecto.Changeset.t()
  def change_archived_task_retention(%SecurityPolicy{} = policy, attrs \\ %{}),
    do: SecurityPolicy.archived_task_retention_changeset(policy, attrs)

  @typedoc "Who asked for the waiting archived task retention change."
  @type retention_requester :: nil | :deleted | {:user, String.t()}

  @doc """
  What the Security page's archived task retention card shows for the
  Organization: its policy (the unsaved defaults when it has no row), the
  site setting `archived_task_retention_days` (`nil` when unset), and who
  asked for the waiting change: `nil` when none waits, `{:user, label}` with
  their name (or email when they have none), or `:deleted` when their
  account is gone; and `held_count`, how many archived tasks past the period
  in force legal holds keep (a count only, never which hold). Callers must
  be the Organization's org-admins.
  """
  @spec archived_task_retention_view(pos_integer()) :: %{
          policy: SecurityPolicy.t(),
          site_days: pos_integer() | nil,
          requester: retention_requester(),
          held_count: non_neg_integer()
        }
  def archived_task_retention_view(organization_id) when is_integer(organization_id) do
    policy = policy_for_organization(organization_id)
    site_days = ArchivedTaskRetention.site_archived_task_retention_days()

    %{
      policy: policy,
      site_days: site_days,
      requester: requester(policy),
      held_count: held_count(organization_id, policy, site_days)
    }
  end

  # Only tasks past the period in force, with the join grace, as the nightly
  # job counts them.
  defp held_count(organization_id, policy, site_days) do
    organization_id
    |> ArchivedTaskCutoffs.organization_groups(
      {policy.archived_task_retention, policy.archived_task_retention_days},
      site_days,
      DateTime.utc_now()
    )
    |> ArchivedTaskCutoffs.held_count()
  end

  defp requester(%SecurityPolicy{pending_archived_task_retention: nil}), do: nil
  defp requester(%SecurityPolicy{archived_task_retention_requested_by_id: nil}), do: :deleted

  defp requester(%SecurityPolicy{} = policy) do
    case Repo.preload(policy, :archived_task_retention_requested_by).archived_task_retention_requested_by do
      %User{name: name} when is_binary(name) and name != "" -> {:user, name}
      %User{email: email} -> {:user, email}
      nil -> :deleted
    end
  end

  defp save_policy(organization_id, actor, attrs) do
    Repo.transact(fn ->
      policy = lock_policy(organization_id)
      old = Map.take(policy, SecurityPolicy.editable_fields())
      changeset = SecurityPolicy.changeset(policy, attrs, DateTime.utc_now())

      if unchanged?(changeset),
        do: {:ok, {policy, old}},
        else: write_policy(changeset, policy, old, actor)
    end)
  end

  # A valid changeset with no changes would only restamp updated_by_id and
  # updated_at (D5). The editable fields and two_factor_enforced_at are the
  # only fields the changeset can change.
  defp unchanged?(%Ecto.Changeset{valid?: true, changes: changes}), do: map_size(changes) == 0
  defp unchanged?(%Ecto.Changeset{}), do: false

  defp write_policy(changeset, policy, old, actor) do
    changeset
    |> Ecto.Changeset.put_change(:updated_by_id, actor.id)
    |> Repo.insert_or_update()
    |> case do
      {:ok, saved} ->
        start_grace_for_members(saved, policy.two_factor_enforced_at)
        clear_diffs_when_refused(saved, policy.refuse_code_diffs)
        {:ok, {saved, old}}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  # Turning refuse_code_diffs on deletes the diffs already stored on the
  # Organization's boards, in Review or not, in the transaction that saves the
  # policy, so the two commit or roll back together (W2991). The Organization
  # row lock orders this against a concurrent upload (CodeDiffPolicy).
  defp clear_diffs_when_refused(%SecurityPolicy{refuse_code_diffs: true} = saved, previous)
       when previous != true do
    CodeDiffPolicy.lock_organization(saved.organization_id)
    CodeDiffPolicy.clear_organization_diffs(saved.organization_id)
    :ok
  end

  defp clear_diffs_when_refused(%SecurityPolicy{}, _previous), do: :ok

  # A new two_factor_enforced_at starts every current member's grace now, so
  # someone removed and re-added before their status is next read keeps it.
  defp start_grace_for_members(%SecurityPolicy{two_factor_enforced_at: nil}, _previous), do: :ok

  defp start_grace_for_members(%SecurityPolicy{two_factor_enforced_at: same}, same), do: :ok

  defp start_grace_for_members(%SecurityPolicy{} = policy, _previous) do
    enforced_at = policy.two_factor_enforced_at
    now = DateTime.utc_now(:second)

    members =
      from(m in OrganizationMember,
        where: m.organization_id == ^policy.organization_id,
        select: %{
          organization_id: m.organization_id,
          user_id: m.user_id,
          enforced_at: type(^enforced_at, :utc_datetime),
          started_at: type(^enforced_at, :utc_datetime),
          inserted_at: type(^now, :utc_datetime),
          updated_at: type(^now, :utc_datetime)
        }
      )

    Repo.insert_all(TwoFactorGrace, members,
      on_conflict: {:replace, [:enforced_at, :started_at, :updated_at]},
      conflict_target: [:organization_id, :user_id]
    )

    :ok
  end

  # The policy row, locked for a save. With no row yet, FOR UPDATE locks
  # nothing, so the Organization row is locked instead and the policy read
  # again: a concurrent first save waits here and then sees the row the other
  # one committed, rather than both inserting. Shared with
  # Kanban.Organizations.ArchivedTaskRetention. Must run inside a transaction.
  @doc false
  @spec lock_policy(pos_integer()) :: SecurityPolicy.t()
  def lock_policy(organization_id) do
    case locked_policy(organization_id) do
      %SecurityPolicy{id: nil} ->
        CodeDiffPolicy.lock_organization(organization_id)
        locked_policy(organization_id)

      policy ->
        policy
    end
  end

  # Shared with Kanban.Organizations.ArchivedTaskRetention.NightlyApply.
  @doc false
  @spec locked_policy(pos_integer()) :: SecurityPolicy.t()
  def locked_policy(organization_id) do
    query =
      from(p in SecurityPolicy, where: p.organization_id == ^organization_id, lock: "FOR UPDATE")

    case Repo.one(query) do
      nil -> %SecurityPolicy{organization_id: organization_id}
      policy -> policy
    end
  end

  defp record_update(policy, old, actor) do
    new = Map.take(policy, SecurityPolicy.editable_fields())
    changed = for {field, value} <- new, Map.fetch!(old, field) != value, do: field

    if changed != [] do
      AuditLog.event(:organization_policy_updated,
        user_id: actor.id,
        organization_id: policy.organization_id,
        old_values: Map.take(old, changed),
        new_values: Map.take(new, changed)
      )
    end
  end

  # The actor's Organization comes from their own membership, and their
  # org-admin role and enabled account from org_admin?/2, both read from the
  # database on every call. Shared with
  # Kanban.Organizations.ArchivedTaskRetention.
  @doc false
  @spec org_admin_organization_id(User.t()) :: {:ok, pos_integer()} | {:error, :unauthorized}
  def org_admin_organization_id(actor) do
    with %OrganizationMember{role: :org_admin, organization_id: organization_id} <-
           Organizations.get_membership(actor),
         true <- Organizations.org_admin?(actor, organization_id) do
      {:ok, organization_id}
    else
      _not_an_enabled_org_admin -> {:error, :unauthorized}
    end
  end

  @doc """
  Returns the two-factor grace deadline under `policy` for a grace period
  that started at `started_at`, or, given a membership, for one that started
  at the later of `two_factor_enforced_at` and the membership's
  `inserted_at`.
  """
  @spec grace_deadline(SecurityPolicy.t(), OrganizationMember.t() | DateTime.t()) ::
          DateTime.t()
  def grace_deadline(%SecurityPolicy{} = policy, %OrganizationMember{} = membership),
    do: grace_deadline(policy, membership_start(policy, membership))

  def grace_deadline(%SecurityPolicy{} = policy, %DateTime{} = started_at),
    do: DateTime.add(started_at, policy.two_factor_grace_days * @seconds_per_day, :second)

  defp membership_start(
         %SecurityPolicy{two_factor_enforced_at: %DateTime{} = enforced_at},
         %OrganizationMember{inserted_at: %DateTime{} = joined_at}
       ) do
    if DateTime.compare(joined_at, enforced_at) == :gt, do: joined_at, else: enforced_at
  end

  # The start recorded for this enforcement, or, the first time, the
  # membership's start, recorded so a later re-join keeps it. A record for an
  # older enforcement is replaced; a concurrent first read records the same
  # start, so the conflict leaves the row as it is.
  defp grace_started_at(%SecurityPolicy{} = policy, %OrganizationMember{} = membership) do
    enforced_at = policy.two_factor_enforced_at

    case Repo.get_by(TwoFactorGrace,
           organization_id: membership.organization_id,
           user_id: membership.user_id
         ) do
      %TwoFactorGrace{enforced_at: recorded, started_at: started_at} ->
        if DateTime.compare(recorded, enforced_at) == :eq,
          do: started_at,
          else: record_grace_start(policy, membership)

      nil ->
        record_grace_start(policy, membership)
    end
  end

  defp record_grace_start(policy, membership) do
    enforced_at = policy.two_factor_enforced_at
    started_at = membership_start(policy, membership)
    now = DateTime.utc_now(:second)

    Repo.insert_all(
      TwoFactorGrace,
      [
        %{
          organization_id: membership.organization_id,
          user_id: membership.user_id,
          enforced_at: enforced_at,
          started_at: started_at,
          inserted_at: now,
          updated_at: now
        }
      ],
      on_conflict:
        from(g in TwoFactorGrace,
          where: g.enforced_at != ^enforced_at,
          update: [set: [enforced_at: ^enforced_at, started_at: ^started_at, updated_at: ^now]]
        ),
      conflict_target: [:organization_id, :user_id]
    )

    started_at
  end

  @doc """
  What the user's Organization's two-factor requirement means for them at
  `now`, given their membership (or `nil`):

    * `:not_required` — no membership, no policy, or the requirement is off;
    * `:enrolled` — required, and the user has two-factor on;
    * `{:grace, deadline}` — required, not on, and `now` is before the deadline;
    * `{:overdue, deadline}` — required, not on, and the deadline has passed.
  """
  @spec two_factor_status(User.t(), OrganizationMember.t() | nil, DateTime.t()) ::
          two_factor_status()
  def two_factor_status(user, membership, now \\ DateTime.utc_now())

  def two_factor_status(%User{}, nil, _now), do: :not_required

  def two_factor_status(%User{} = user, %OrganizationMember{} = membership, now) do
    policy = policy_for_organization(membership.organization_id)

    cond do
      policy.require_two_factor != true -> :not_required
      TwoFactor.enabled?(user) -> :enrolled
      true -> deadline_status(grace_deadline(policy, grace_started_at(policy, membership)), now)
    end
  end

  defp deadline_status(deadline, now) do
    if DateTime.compare(now, deadline) == :lt, do: {:grace, deadline}, else: {:overdue, deadline}
  end

  @doc """
  Like `two_factor_status/3`, reading the user's membership from the database.
  """
  @spec two_factor_status_for_user(User.t(), DateTime.t()) :: two_factor_status()
  def two_factor_status_for_user(%User{} = user, now \\ DateTime.utc_now()) do
    two_factor_status(user, Organizations.get_membership(user), now)
  end

  @doc """
  Returns true while the user's Organization requires two-factor, whether or
  not the user has it on yet.
  """
  @spec two_factor_required?(User.t()) :: boolean()
  def two_factor_required?(%User{id: user_id}) do
    from(p in SecurityPolicy,
      join: m in OrganizationMember,
      on: m.organization_id == p.organization_id,
      where: m.user_id == ^user_id and p.require_two_factor
    )
    |> Repo.exists?()
  end

  @doc """
  Returns true when the user's Organization's policy hides task titles in
  push notifications. False for a user in no Organization, and for an
  Organization with no policy row or with the policy off. A user belongs to
  at most one Organization, so there is never a second policy to consult.
  """
  @spec hide_titles?(User.t()) :: boolean()
  def hide_titles?(%User{id: user_id}) do
    from(p in SecurityPolicy,
      join: m in OrganizationMember,
      on: m.organization_id == p.organization_id,
      where: m.user_id == ^user_id and p.hide_titles_in_notifications
    )
    |> Repo.exists?()
  end

  @doc """
  Lists the Organizations that set an audit retention period, as
  `%{organization_id: id, audit_retention_days: days}` ordered by id.
  """
  @spec list_audit_retention() :: [
          %{organization_id: pos_integer(), audit_retention_days: pos_integer()}
        ]
  def list_audit_retention do
    from(p in SecurityPolicy,
      where: not is_nil(p.audit_retention_days),
      order_by: p.organization_id,
      select: %{organization_id: p.organization_id, audit_retention_days: p.audit_retention_days}
    )
    |> Repo.all()
  end
end
