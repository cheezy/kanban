defmodule Kanban.Organizations.SecurityPolicy do
  @moduledoc """
  One Organization's security policy (W2244).

  * `require_two_factor` — every member must use two-factor authentication.
  * `two_factor_grace_days` — days (1 to 30, default 7) a member without
    two-factor has before every authenticated browser request is redirected
    to the two-factor section of their settings.
  * `two_factor_enforced_at` — when `require_two_factor` was last turned on;
    each member's grace deadline counts from the later of this and the moment
    they first joined under it, recorded once per member
    (`Kanban.Organizations.TwoFactorGrace`). Set by `changeset/3`, never cast.
  * `audit_retention_days` — days (90 to 3650) to keep the Organization's
    audit events, or `nil` to keep them forever. The 90-day floor is also
    enforced by the database purge function.
  * `hide_titles_in_notifications` — push notifications to the
    Organization's members leave out task titles, so none shows on a lock
    screen (W2769). Off by default, so existing Organizations keep titles
    until an org-admin turns it on.
  * `refuse_code_diffs` — Stride stores no code diff for any of the
    Organization's boards, not even for a task waiting for review, and turning
    it on deletes the diffs already stored (W2991). Off by default.
  * `phone_max_files`, `phone_max_lines`, `tablet_max_files` and
    `tablet_max_lines` — the largest change, in files (0 to 10,000) and in
    changed lines (0 to 1,000,000), a phone and a tablet may approve on the
    Organization's boards (W3451). `nil`, the default, keeps Stride's rule and 0
    means that kind of device cannot approve. A phone limit above Stride's
    counts only on a checked phone: `Kanban.Reviews.MobileLimits` works out what
    counts for a device.
  * `archived_task_retention` — how long the Organization's archived tasks
    are kept: `:site` (follow the site setting, the default, so an unsaved
    policy follows it too), `:forever`, or `:days` with
    `archived_task_retention_days` (30 to 3650) set (W2868). A shorter period
    waits in the `pending_archived_task_retention*` fields until
    `archived_task_retention_effective_at`, recording who asked in
    `archived_task_retention_requested_by_id`. These fields are changed only
    through `archived_task_retention_changeset/2` and
    `pending_archived_task_retention_changeset/2`, never through
    `editable_fields/0`, so the shared policy form cannot change the period
    or skip the wait. The database enforces the same rules.

  An Organization with no row has the defaults: no two-factor requirement and
  audit events kept forever, titles shown in notifications, code diffs stored,
  Stride's own limits on approving in the app (`Kanban.Organizations.SecurityPolicies`).

  `organization_id` and `updated_by_id` are set by the context from the
  acting org-admin's own membership, never cast from params.
  """
  use Ecto.Schema

  import Ecto.Changeset

  alias Kanban.Accounts.User
  alias Kanban.AuditLog.Hardening.Purge
  alias Kanban.Organizations.Organization

  @min_grace_days 1
  @max_grace_days 30
  @max_retention_days 3650
  @min_archived_retention_days 30
  @max_archived_retention_days 3650
  @archived_retention_choices [:site, :forever, :days]
  @mobile_max_files 10_000
  @mobile_max_lines 1_000_000

  @type t :: %__MODULE__{}

  schema "organization_security_policies" do
    field :require_two_factor, :boolean, default: false
    field :two_factor_grace_days, :integer, default: 7
    field :two_factor_enforced_at, :utc_datetime
    field :audit_retention_days, :integer
    field :hide_titles_in_notifications, :boolean, default: false
    field :refuse_code_diffs, :boolean, default: false
    field :phone_max_files, :integer
    field :phone_max_lines, :integer
    field :tablet_max_files, :integer
    field :tablet_max_lines, :integer
    # Set by the server whenever the policy deletes stored diffs (W2991); never
    # cast from params.
    field :code_diffs_cleared_at, :utc_datetime

    # Archived task retention (W2868). Outside editable_fields/0: only the two
    # changesets of the setting's own cast these.
    field :archived_task_retention, Ecto.Enum,
      values: @archived_retention_choices,
      default: :site

    field :archived_task_retention_days, :integer
    field :pending_archived_task_retention, Ecto.Enum, values: @archived_retention_choices
    field :pending_archived_task_retention_days, :integer
    field :archived_task_retention_effective_at, :utc_datetime

    belongs_to :organization, Organization
    belongs_to :updated_by, User
    belongs_to :archived_task_retention_requested_by, User

    timestamps(type: :utc_datetime)
  end

  @doc "The fields an org-admin may change, which are also the fields audited."
  @spec editable_fields() :: [atom()]
  def editable_fields,
    do: [
      :require_two_factor,
      :two_factor_grace_days,
      :audit_retention_days,
      :hide_titles_in_notifications,
      :refuse_code_diffs,
      :phone_max_files,
      :phone_max_lines,
      :tablet_max_files,
      :tablet_max_lines
    ]

  @doc "The allowed range of `phone_max_files` and `tablet_max_files`."
  @spec mobile_max_files_range() :: Range.t()
  def mobile_max_files_range, do: 0..@mobile_max_files

  @doc "The allowed range of `phone_max_lines` and `tablet_max_lines`."
  @spec mobile_max_lines_range() :: Range.t()
  def mobile_max_lines_range, do: 0..@mobile_max_lines

  @doc "The allowed range of grace days."
  @spec grace_days_range() :: Range.t()
  def grace_days_range, do: @min_grace_days..@max_grace_days

  @doc "The allowed range of audit retention days."
  @spec retention_days_range() :: Range.t()
  def retention_days_range, do: Purge.retention_floor_days()..@max_retention_days

  @doc "The allowed range of archived task retention days."
  @spec archived_task_retention_days_range() :: Range.t()
  def archived_task_retention_days_range,
    do: @min_archived_retention_days..@max_archived_retention_days

  @doc """
  Casts the archived task retention period in force and its days.

  `archived_task_retention_days` is required for `:days`; for `:site` and
  `:forever` it is refused when given, even when it equals the stored value,
  and cleared when left over from an earlier `:days` period. A blank choice is
  refused rather than read as `:site`.
  """
  @spec archived_task_retention_changeset(t(), map()) :: Ecto.Changeset.t()
  def archived_task_retention_changeset(%__MODULE__{} = policy, attrs) do
    policy
    |> cast(attrs, [:archived_task_retention, :archived_task_retention_days], empty_values: [""])
    |> validate_required([:archived_task_retention])
    |> refuse_blank_param(:archived_task_retention)
    |> validate_inclusion(:archived_task_retention, @archived_retention_choices)
    |> validate_retention_days(:archived_task_retention, :archived_task_retention_days)
    |> check_constraint(:archived_task_retention, name: :archived_task_retention_choice)
    |> check_constraint(:archived_task_retention_days, name: :archived_task_retention_days_rule)
  end

  @doc """
  Casts a pending archived task retention change: the choice, its days, when
  it applies and who asked.

  With a pending choice, `archived_task_retention_effective_at` is required
  and the days follow the same rule as `archived_task_retention_changeset/2`.
  With no pending choice the change is withdrawn: the days, the effective
  date and the requester are all cleared.
  """
  @spec pending_archived_task_retention_changeset(t(), map()) :: Ecto.Changeset.t()
  def pending_archived_task_retention_changeset(%__MODULE__{} = policy, attrs) do
    policy
    |> cast(
      attrs,
      [
        :pending_archived_task_retention,
        :pending_archived_task_retention_days,
        :archived_task_retention_effective_at,
        :archived_task_retention_requested_by_id
      ],
      empty_values: [""]
    )
    |> validate_inclusion(:pending_archived_task_retention, @archived_retention_choices)
    |> validate_pending_change()
    |> foreign_key_constraint(:archived_task_retention_requested_by_id,
      name: :organization_security_policies_retention_requested_by_fkey
    )
    |> check_constraint(:pending_archived_task_retention,
      name: :pending_archived_task_retention_choice
    )
    |> check_constraint(:pending_archived_task_retention_days,
      name: :pending_archived_task_retention_days_rule
    )
    |> check_constraint(:pending_archived_task_retention,
      name: :pending_archived_task_retention_complete
    )
  end

  defp validate_pending_change(changeset) do
    case get_field(changeset, :pending_archived_task_retention) do
      nil ->
        changeset
        |> put_change(:pending_archived_task_retention_days, nil)
        |> put_change(:archived_task_retention_effective_at, nil)
        |> put_change(:archived_task_retention_requested_by_id, nil)

      _choice ->
        changeset
        |> validate_required([:archived_task_retention_effective_at])
        |> validate_retention_days(
          :pending_archived_task_retention,
          :pending_archived_task_retention_days
        )
    end
  end

  # Days are required and in range for :days, and absent for any other choice.
  defp validate_retention_days(changeset, choice_field, days_field) do
    case get_field(changeset, choice_field) do
      :days ->
        changeset
        |> validate_required([days_field])
        |> validate_number(days_field,
          greater_than_or_equal_to: @min_archived_retention_days,
          less_than_or_equal_to: @max_archived_retention_days
        )

      _other ->
        refuse_or_clear_days(changeset, days_field)
    end
  end

  # Read from the params, not the changes: days equal to the stored value make
  # no change, but were still submitted and must still be refused.
  defp refuse_or_clear_days(changeset, days_field) do
    if param_given?(changeset, days_field) do
      add_error(changeset, days_field, "must be blank unless the choice is days")
    else
      put_change(changeset, days_field, nil)
    end
  end

  # cast/4 replaces an empty value with the field's default, so a blank choice
  # would silently become :site rather than being refused.
  defp refuse_blank_param(changeset, field) do
    case Map.fetch(changeset.params || %{}, Atom.to_string(field)) do
      {:ok, value} when is_binary(value) ->
        if String.trim(value) == "",
          do: add_error(changeset, field, "can't be blank", validation: :required),
          else: changeset

      _not_blank ->
        changeset
    end
  end

  defp param_given?(changeset, field) do
    case Map.get(changeset.params || %{}, Atom.to_string(field)) do
      nil -> false
      value when is_binary(value) -> String.trim(value) != ""
      _value -> true
    end
  end

  @doc """
  Casts the editable fields and validates their ranges.

  `two_factor_enforced_at` follows `require_two_factor`: turning it on stamps
  `now` (so turning it off and on again starts a new grace period), turning it
  off clears it. Shortening the grace days while it stays on also restamps
  `now`, so a shorter grace period never puts members past their deadline the
  moment it is saved. A blank retention means keep forever, and a blank
  approval limit keeps Stride's rule.
  """
  @spec changeset(t(), map(), DateTime.t()) :: Ecto.Changeset.t()
  def changeset(%__MODULE__{} = policy, attrs, %DateTime{} = now) do
    policy
    |> cast(attrs, editable_fields(), empty_values: [""])
    |> validate_required([
      :require_two_factor,
      :two_factor_grace_days,
      :hide_titles_in_notifications,
      :refuse_code_diffs
    ])
    |> validate_number(:two_factor_grace_days,
      greater_than_or_equal_to: @min_grace_days,
      less_than_or_equal_to: @max_grace_days
    )
    |> validate_number(:audit_retention_days,
      greater_than_or_equal_to: Purge.retention_floor_days(),
      less_than_or_equal_to: @max_retention_days
    )
    |> put_enforced_at(policy, DateTime.truncate(now, :second))
    |> unique_constraint(:organization_id)
    |> check_constraint(:two_factor_grace_days, name: :two_factor_grace_days_range)
    |> check_constraint(:audit_retention_days, name: :audit_retention_days_range)
    |> check_constraint(:require_two_factor, name: :two_factor_enforced_at_when_required)
    |> validate_mobile_limit(:phone_max_files, @mobile_max_files, :phone_max_files_range)
    |> validate_mobile_limit(:phone_max_lines, @mobile_max_lines, :phone_max_lines_range)
    |> validate_mobile_limit(:tablet_max_files, @mobile_max_files, :tablet_max_files_range)
    |> validate_mobile_limit(:tablet_max_lines, @mobile_max_lines, :tablet_max_lines_range)
  end

  defp validate_mobile_limit(changeset, field, max, constraint) do
    changeset
    |> validate_number(field, greater_than_or_equal_to: 0, less_than_or_equal_to: max)
    |> check_constraint(field, name: constraint)
  end

  defp put_enforced_at(changeset, policy, now) do
    required? = get_field(changeset, :require_two_factor)

    cond do
      required? != true -> put_change(changeset, :two_factor_enforced_at, nil)
      policy.require_two_factor != true -> put_change(changeset, :two_factor_enforced_at, now)
      grace_shortened?(changeset, policy) -> put_change(changeset, :two_factor_enforced_at, now)
      true -> changeset
    end
  end

  defp grace_shortened?(changeset, policy) do
    case get_change(changeset, :two_factor_grace_days) do
      days when is_integer(days) -> days < policy.two_factor_grace_days
      _unchanged -> false
    end
  end
end
