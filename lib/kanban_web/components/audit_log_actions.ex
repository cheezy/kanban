defmodule KanbanWeb.AuditLogActions do
  @moduledoc """
  Translated display labels for the audit-log action names, shared by the
  site-admin viewer (`KanbanWeb.Admin.AuditLogLive.Index`) and the
  Organization viewer (`KanbanWeb.OrgLive.AuditLog`).

  The stored action is the atom passed to `Kanban.AuditLog.event/2`, saved as
  a string and declared in `Kanban.Telemetry.Catalog.Families`. This module
  only decides how it is *shown*: the action filter still submits, and the
  exports still carry, the raw action string. An action with no label here,
  such as one an older release recorded, is shown as its raw string.
  """
  use Gettext, backend: KanbanWeb.Gettext

  @doc """
  `{label, value}` option tuples for the action filter, in the order given.
  """
  @spec action_options([String.t()]) :: [{String.t(), String.t()}]
  def action_options(actions) when is_list(actions) do
    Enum.map(actions, &{action_label(&1), &1})
  end

  # Each action is matched literally so gettext can extract every msgid; a
  # runtime-interpolated pgettext/2 would extract nothing.
  @doc """
  Translated label for a stored action string; unknown actions pass through
  unchanged.
  """
  @spec action_label(String.t()) :: String.t()
  def action_label("login_failed"), do: pgettext("audit action", "Sign-in failed")

  def action_label("password_reset_requested"),
    do: pgettext("audit action", "Password reset requested")

  def action_label("api_token_auth_failed"), do: pgettext("audit action", "API token rejected")
  def action_label("api_token_created"), do: pgettext("audit action", "API token created")
  def action_label("api_token_revoked"), do: pgettext("audit action", "API token revoked")

  def action_label("comment_deleted_by_owner"),
    do: pgettext("audit action", "Comment deleted by board owner")

  def action_label("attachment_deleted_by_owner"),
    do: pgettext("audit action", "Attachment deleted by board owner")

  def action_label("task_released_by_owner"),
    do: pgettext("audit action", "Task released by board owner")

  def action_label("completion_notes_credential_suspected"),
    do: pgettext("audit action", "Possible credential in completion notes")

  def action_label("security_considerations_credential_suspected"),
    do: pgettext("audit action", "Possible credential in security considerations")

  def action_label("agent_activity_credential_redacted"),
    do: pgettext("audit action", "Credential redacted from agent activity")

  def action_label("two_factor_enabled"),
    do: pgettext("audit action", "Two-factor authentication enabled")

  def action_label("two_factor_disabled"),
    do: pgettext("audit action", "Two-factor authentication disabled")

  def action_label("recovery_codes_regenerated"),
    do: pgettext("audit action", "Recovery codes regenerated")

  def action_label("two_factor_recovery_code_used"),
    do: pgettext("audit action", "Signed in with a recovery code")

  def action_label("login_succeeded_two_factor"),
    do: pgettext("audit action", "Two-factor sign-in succeeded")

  def action_label("two_factor_challenge_failed"),
    do: pgettext("audit action", "Two-factor challenge failed")

  def action_label("permission_denied"), do: pgettext("audit action", "Permission denied")
  def action_label("sudo_mode_entered"), do: pgettext("audit action", "Sudo mode entered")
  def action_label("audit_log_exported"), do: pgettext("audit action", "Audit log exported")

  def action_label("org_audit_log_exported"),
    do: pgettext("audit action", "Organization audit log exported")

  def action_label("organization_created"), do: pgettext("audit action", "Organization created")
  def action_label("organization_updated"), do: pgettext("audit action", "Organization updated")
  def action_label("org_admin_appointed"), do: pgettext("audit action", "Org-admin appointed")
  def action_label("org_admin_removed"), do: pgettext("audit action", "Org-admin removed")

  def action_label("org_member_removed"),
    do: pgettext("audit action", "Organization member removed")

  def action_label("org_member_added"),
    do: pgettext("audit action", "Organization member added")

  def action_label("org_workspace_created"),
    do: pgettext("audit action", "Organization workspace created")

  def action_label("org_workspace_renamed"),
    do: pgettext("audit action", "Organization workspace renamed")

  def action_label("org_workspace_archived"),
    do: pgettext("audit action", "Organization workspace archived")

  def action_label("organization_policy_updated"),
    do: pgettext("audit action", "Organization security policy changed")

  def action_label("archived_task_retention_changed"),
    do: pgettext("audit action", "Archived task retention changed")

  def action_label("archived_task_retention_change_scheduled"),
    do: pgettext("audit action", "Archived task retention change scheduled")

  def action_label("archived_task_retention_change_cancelled"),
    do: pgettext("audit action", "Archived task retention change cancelled")

  def action_label("archived_task_retention_change_applied"),
    do: pgettext("audit action", "Archived task retention change applied")

  def action_label("legal_hold_placed"), do: pgettext("audit action", "Legal hold placed")

  def action_label("legal_hold_release_requested"),
    do: pgettext("audit action", "Legal hold release requested")

  def action_label("legal_hold_release_cancelled"),
    do: pgettext("audit action", "Legal hold release cancelled")

  def action_label("legal_hold_released"), do: pgettext("audit action", "Legal hold released")

  def action_label("legal_hold_deletion_refused"),
    do: pgettext("audit action", "Legal hold deletion refused")

  def action_label("import_action_refused"),
    do: pgettext("audit action", "Import action refused")

  def action_label("import_bundle_fetched"),
    do: pgettext("audit action", "Jira rewrite bundle fetched")

  def action_label("import_rewrite_file_downloaded"),
    do: pgettext("audit action", "Jira rewrite file downloaded")

  def action_label("import_draft_submitted"),
    do: pgettext("audit action", "Jira rewrite draft submitted")

  def action_label("import_connection_created"),
    do: pgettext("audit action", "Jira connection saved")

  def action_label("import_connection_deleted"),
    do: pgettext("audit action", "Jira connection deleted")

  def action_label("import_run_started"),
    do: pgettext("audit action", "Jira import fetch started")

  def action_label("import_restricted_opted_in"),
    do: pgettext("audit action", "Restricted Jira issues allowed")

  def action_label("import_run_imported"),
    do: pgettext("audit action", "Jira import written")

  def action_label("import_archive_downloaded"),
    do: pgettext("audit action", "Jira data archive downloaded")

  def action_label("import_report_downloaded"),
    do: pgettext("audit action", "Jira import report downloaded")

  def action_label("import_run_undone"),
    do: pgettext("audit action", "Jira import undone")

  def action_label("import_undo_refused"),
    do: pgettext("audit action", "Undo of a Jira import refused")

  def action_label("import_rewrite_signed_off"),
    do: pgettext("audit action", "Jira rewrite signed off")

  def action_label("import_rewrite_sent_back"),
    do: pgettext("audit action", "Jira rewrite sent back")

  def action_label("import_rewrite_rebuilt"),
    do: pgettext("audit action", "Jira rewrite bundle rebuilt")

  def action_label("import_rewrite_draft_discarded"),
    do: pgettext("audit action", "Jira rewrite draft discarded")

  def action_label("import_rewrite_left_in_jira"),
    do: pgettext("audit action", "Jira epic left in Jira")

  def action_label("legal_hold_export_requested"),
    do: pgettext("audit action", "Legal hold data export requested")

  def action_label("legal_hold_custodian_removed"),
    do: pgettext("audit action", "Legal hold custodian account deleted")

  def action_label("retention_purge"), do: pgettext("audit action", "Retention purge ran")

  def action_label("user_deleted"), do: pgettext("audit action", "Account deleted")

  def action_label("user_delete_refused"),
    do: pgettext("audit action", "Account deletion refused")

  def action_label("account_self_deleted"),
    do: pgettext("audit action", "Account deleted by its owner")

  def action_label("board_given_to_site_admin"),
    do: pgettext("audit action", "Board given to a site admin")

  def action_label("sso_login"), do: pgettext("audit action", "Single sign-on login")

  def action_label("sso_login_refused"),
    do: pgettext("audit action", "Single sign-on login refused")

  def action_label("sso_user_provisioned"),
    do: pgettext("audit action", "Account created by single sign-on")

  def action_label("sso_account_linked"),
    do: pgettext("audit action", "Account linked to single sign-on")

  def action_label("organization_domain_verified"),
    do: pgettext("audit action", "Organization domain verified")

  def action_label("organization_domain_unverified"),
    do: pgettext("audit action", "Organization domain no longer verified")

  def action_label("sso_connection_updated"),
    do: pgettext("audit action", "Single sign-on connection changed")

  def action_label("saml_assertion_replayed"),
    do: pgettext("audit action", "Replayed SAML sign-in refused")

  def action_label("scim_token_created"), do: pgettext("audit action", "SCIM token created")
  def action_label("scim_token_revoked"), do: pgettext("audit action", "SCIM token revoked")
  def action_label("scim_auth_failed"), do: pgettext("audit action", "SCIM token rejected")

  def action_label("scim_user_provisioned"),
    do: pgettext("audit action", "User provisioned by SCIM")

  def action_label("scim_user_updated"), do: pgettext("audit action", "User changed by SCIM")

  def action_label("scim_user_deprovisioned"),
    do: pgettext("audit action", "User deprovisioned by SCIM")

  def action_label("scim_group_updated"),
    do: pgettext("audit action", "Group members changed by SCIM")

  def action_label("audit_stream_destination_created"),
    do: pgettext("audit action", "Streaming destination added")

  def action_label("audit_stream_destination_updated"),
    do: pgettext("audit action", "Streaming destination changed")

  def action_label("audit_stream_destination_paused"),
    do: pgettext("audit action", "Streaming destination paused")

  def action_label("audit_stream_destination_resumed"),
    do: pgettext("audit action", "Streaming destination resumed")

  def action_label("audit_stream_destination_deleted"),
    do: pgettext("audit action", "Streaming destination deleted")

  def action_label("audit_stream_signing_secret_rotated"),
    do: pgettext("audit action", "Streaming signing secret rotated")

  def action_label("audit_stream_batch_skipped"),
    do: pgettext("audit action", "Rejected streaming batch skipped")

  def action_label("audit_stream_test_sent"),
    do: pgettext("audit action", "Streaming test event sent")

  def action_label("audit_stream_failing"),
    do: pgettext("audit action", "Streaming destination failing")

  def action_label("audit_stream_recovered"),
    do: pgettext("audit action", "Streaming destination recovered")

  def action_label("audit_stream_gap"), do: pgettext("audit action", "Streaming gap recorded")

  def action_label("audit_stream_gap_dismissed"),
    do: pgettext("audit action", "Streaming gap dismissed")

  def action_label("audit_stream_cursors_reseeded"),
    do: pgettext("audit action", "Streaming cursors re-seeded")

  def action_label("device_signed_in"), do: pgettext("audit action", "Device signed in")

  def action_label("device_refresh_reuse_detected"),
    do: pgettext("audit action", "Device refresh token reused")

  def action_label("device_revoked"), do: pgettext("audit action", "Device revoked")

  def action_label("device_push_token_moved"),
    do: pgettext("audit action", "Device push notifications moved to another install")

  def action_label("feature_flag_enabled"),
    do: pgettext("audit action", "Feature flag turned on")

  def action_label("feature_flag_disabled"),
    do: pgettext("audit action", "Feature flag turned off")

  def action_label("review_approved"), do: pgettext("audit action", "Review approved")

  def action_label("review_changes_requested"),
    do: pgettext("audit action", "Review changes requested")

  def action_label("approval_signature_rejected"),
    do: pgettext("audit action", "App approval signature rejected")

  def action_label("approval_limit_refused"),
    do: pgettext("audit action", "App approval refused by the size limit")

  def action_label(action) when is_binary(action), do: action
end
