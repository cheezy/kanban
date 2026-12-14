defmodule Kanban.Telemetry.Catalog.Families do
  @moduledoc """
  The two runtime-named event families in `Kanban.Telemetry.Catalog`.

  `[:kanban, :api, action]` and `[:kanban, :audit, action]` build their event
  name from an action atom at runtime. Each action is one tuple in
  `@api_actions` or `@audit_actions` below, and `events/0` turns every tuple
  into a full catalog entry. `Kanban.Telemetry.Catalog` appends these entries
  to its own list; nothing else should call this module.
  """

  # Keys `KanbanWeb.API.TaskActions.emit_telemetry/3` adds to every API event.
  # Kanban.Metrics.UserActivity counts stored kanban.api.task_* events by
  # user_id, so user_id must stay declared.
  @api_common_metadata [:board_id, :user_id, :path, :method]

  # {action, extra metadata keys, description} for [:kanban, :api, action].
  @api_actions [
    {:next_task_fetched, [:task_id, :priority], "An agent fetched its next task."},
    {:task_claimed, [:task_id, :priority, :api_token_id, :specific_task],
     "An agent claimed a task."},
    {:task_completed, [:task_id, :time_spent_minutes], "An agent completed a task."},
    {:task_listed, [:count], "An agent listed tasks."},
    {:comments_listed, [:task_id, :count], "An agent listed a task's comments."},
    {:comment_created, [:task_id], "An agent added a comment to a task."},
    {:attachment_downloaded, [:task_id, :attachment_id],
     "An agent downloaded a task attachment's bytes through the REST API. Emitted once the stored file is open, before the first byte; a HEAD is not counted."},
    {:task_created, [:task_id], "An agent created a task."},
    {:goal_created, [:goal_id, :child_task_count, :batch, :batch_index],
     "An agent created a goal with its child tasks."},
    {:batch_goals_created, [:total_goals], "An agent created goals in one batch."},
    {:task_create_forbidden_fields_filtered, [:goal_fields, :child_fields],
     "Fields an agent may not set were dropped from a create request."},
    {:task_updated, [:task_id], "An agent updated a task."},
    {:task_update_column_change_forbidden, [:task_id],
     "An agent tried to move a task to another column with an update."},
    {:task_update_forbidden_fields_filtered, [:task_id, :fields],
     "Fields an agent may not set were dropped from an update request."},
    {:task_unclaimed, [:task_id], "An agent released a claimed task."},
    {:task_marked_done, [:task_id, :review_status], "A reviewed task was marked done."},
    {:task_returned_to_doing, [:task_id, :review_status],
     "A reviewed task was sent back to Doing."},
    {:after_goal_reported, [:task_id, :exit_code], "An agent reported its after_goal result."},
    {:task_changed_files_persisted, [:task_id, :file_count],
     "An agent's changed files were stored on a task."},
    {:dependencies_fetched, [:task_id], "An agent fetched a task's dependencies."},
    {:dependents_fetched, [:task_id, :count], "An agent fetched a task's dependents."},
    {:task_tree_fetched, [:task_id], "An agent fetched a task tree."},
    {:after_goal_status_fetched, [:task_id], "An agent fetched a goal's after_goal status."},
    {:mcp_tool_called, [:tool, :is_error], "An agent called an MCP tool."}
  ]

  # {action, metadata keys, description} for [:kanban, :audit, action]. The
  # telemetry copy never carries email, ip, filters, destination_name or
  # url_host, so they are not declared here; see Kanban.AuditLog.
  @audit_actions [
    {:login_failed, [], "A browser sign-in failed."},
    {:password_reset_requested, [], "A password reset was requested."},
    {:api_token_auth_failed, [:reason], "An API request presented a bad bearer token."},
    {:api_token_created, [:user_id, :board_id, :workspace_id, :organization_id, :token_id],
     "An API token was created."},
    {:api_token_revoked, [:user_id, :token_id, :organization_id], "An API token was revoked."},
    {:comment_deleted_by_owner,
     [:user_id, :organization_id, :board_id, :task_id, :comment_id, :author_user_id],
     "A board owner deleted someone else's comment. organization_id is set when the board is in an Organization, so the row is listed in that Organization's audit log."},
    {:attachment_deleted_by_owner,
     [
       :user_id,
       :organization_id,
       :board_id,
       :task_id,
       :comment_id,
       :attachment_id,
       :uploaded_by_id
     ],
     "A board owner or org-admin deleted someone else's attachment. organization_id is set when the board is in an Organization, so the row is listed in that Organization's audit log."},
    {:completion_notes_credential_suspected, [:task_id, :agent_name],
     "Completion notes looked like they contained a credential."},
    {:security_considerations_credential_suspected, [:task_id, :agent_name],
     "A security consideration in a reviewer result looked like it contained a credential."},
    {:two_factor_enabled, [:user_id], "A user turned on two-factor authentication."},
    {:two_factor_disabled, [:user_id, :method], "A user turned off two-factor authentication."},
    {:recovery_codes_regenerated, [:user_id], "A user regenerated their recovery codes."},
    {:two_factor_recovery_code_used, [:user_id], "A user signed in with a recovery code."},
    {:login_succeeded_two_factor, [:user_id, :method], "A user completed a two-factor sign-in."},
    {:two_factor_challenge_failed, [:user_id, :method], "A two-factor challenge failed."},
    {:permission_denied, [:user_id, :gate, :organization_id],
     "A user was refused access by a permission gate. organization_id is set when the gate knows the Organization, such as a refused API token's."},
    {:sudo_mode_entered, [:user_id], "A recently authenticated user passed a sudo-mode check."},
    {:audit_log_exported, [:user_id, :format], "An admin exported the audit log."},
    {:org_audit_log_exported,
     [:user_id, :organization_id, :format, :truncated, :signed, :key_id, :sha256],
     "An org-admin exported their Organization's audit log. user_id is the org-admin; truncated is true when the row cap cut the file. signed is true for a signed zip, which also carries key_id, the signing key's id, and sha256, the SHA-256 of the export file inside the zip."},
    {:organization_created, [:user_id, :organization_id],
     "A site admin created an Organization. user_id is the site admin."},
    {:organization_updated, [:user_id, :organization_id],
     "A site admin changed an Organization's details. user_id is the site admin."},
    {:org_admin_appointed, [:user_id, :organization_id, :member_user_id, :account_created],
     "A site admin made a user an org-admin. user_id is the site admin, member_user_id the appointee. account_created is true when the appointee's account was created for the appointment."},
    {:org_admin_removed, [:user_id, :organization_id, :member_user_id],
     "A site admin removed an org-admin. user_id is the site admin, member_user_id the removed user."},
    {:org_member_removed, [:user_id, :organization_id, :member_user_id],
     "An org-admin removed an ordinary member from their Organization. user_id is the org-admin, member_user_id the removed user."},
    {:org_member_added, [:user_id, :organization_id, :member_user_id, :invitation_id],
     "A user joined an Organization by accepting an invitation. user_id and member_user_id are the joining user, invitation_id the accepted invitation. Recorded only when the acceptance created the membership."},
    {:org_workspace_created, [:user_id, :organization_id, :workspace_id],
     "An org-admin created a workspace for their Organization. user_id is the org-admin."},
    {:org_workspace_renamed, [:user_id, :organization_id, :workspace_id],
     "An org-admin renamed one of their Organization's workspaces. user_id is the org-admin."},
    {:org_workspace_archived, [:user_id, :organization_id, :workspace_id],
     "An org-admin archived one of their Organization's workspaces. user_id is the org-admin."},
    {:organization_policy_updated, [:user_id, :organization_id, :old_values, :new_values],
     "An org-admin changed their Organization's security policy. user_id is the org-admin; old_values and new_values hold only the fields that changed (require_two_factor, two_factor_grace_days, audit_retention_days, hide_titles_in_notifications, refuse_code_diffs)."},
    {:archived_task_retention_changed, [:user_id, :organization_id, :from_period, :to_period],
     "An org-admin changed how long their Organization keeps archived tasks to a period no shorter than the one in force, which applied at once. user_id is the org-admin; a period is \"site\", \"forever\" or the number of days."},
    {:archived_task_retention_change_scheduled,
     [:user_id, :organization_id, :from_period, :to_period, :effective_at, :estimated_count],
     "An org-admin chose a shorter archived task retention period, which waits 7 days, or replaced a waiting one and restarted the wait. effective_at (ISO 8601, UTC) is when the next nightly run may apply it; estimated_count is about how many archived tasks it would delete then."},
    {:archived_task_retention_change_cancelled, [:user_id, :organization_id, :to_period],
     "An org-admin cancelled the waiting archived task retention change, or replaced it with a period no shorter than the one in force. to_period is the cancelled change's period."},
    {:archived_task_retention_change_applied, [:organization_id, :from_period, :to_period],
     "The nightly retention job applied an Organization's waiting archived task retention change once its 7 days were up. No actor: Stride applied it; a period is \"site\", \"forever\" or the number of days."},
    {:legal_hold_placed,
     [:user_id, :organization_id, :hold_id, :scope_type, :scope_id, :pauses_audit_retention],
     "An org-admin placed a legal hold on their Organization, one of its workspaces or one of its boards. user_id is the org-admin; scope_type is \"organization\", \"workspace\" or \"board\" and scope_id that row's id. The matter name and reason are never recorded."},
    {:legal_hold_release_requested,
     [
       :user_id,
       :organization_id,
       :hold_id,
       :release_request_id,
       :scope_type,
       :scope_id,
       :effective_at
     ],
     "An org-admin asked to release a legal hold, which waits 7 days. effective_at (ISO 8601, UTC) is when the next nightly run may release it. The note is never recorded."},
    {:legal_hold_release_cancelled, [:user_id, :organization_id, :hold_id, :release_request_id],
     "An org-admin cancelled a legal hold's waiting release request; the hold stays in place."},
    {:legal_hold_released,
     [:organization_id, :hold_id, :release_request_id, :scope_type, :scope_id],
     "The nightly retention job released a legal hold once its release request's 7 days were up. No actor: Stride applied it."},
    {:legal_hold_deletion_refused,
     [:user_id, :organization_id, :entity_type, :entity_id, :board_id, :hold_ids],
     "A delete on a board under an active legal hold was refused. user_id is who tried; entity_type is \"task\", \"comment\", \"attachment\", \"label\", \"column\" or \"board\" and entity_id that row's id; hold_ids are the active holds covering board_id. Recorded after the rollback, so an attempt always leaves a trace. The matter name and reason are never recorded."},
    {:legal_hold_export_requested,
     [:user_id, :organization_id, :hold_id, :workspace_ids, :board_ids],
     "An org-admin started an export of a legal hold's data: one workspace export for each workspace the hold covers, limited to its boards, recorded once per request. user_id is the org-admin; workspace_ids are those workspaces and board_ids the boards the hold covered when it was requested. The matter name and reason are never recorded."},
    {:legal_hold_custodian_removed, [:organization_id, :removed_user_id],
     "An account was deleted while an Organization it belonged to, by membership or as its managing Organization, had an active legal hold; one event per such Organization, written inside the deleting transaction before the user row went. removed_user_id is the deleted account; there is no actor. Its name and email are in the audit row only, never in telemetry or the log line."},
    {:import_action_refused, [:user_id, :organization_id, :workspace_id, :run_id, :action],
     "A Jira import action was refused because the person is not, or is no longer, an enabled org-admin of the destination workspace's Organization. user_id is who tried; action is the fixed name of the action from Kanban.Imports.Policy.actions/0; run_id is set when the action was on a run. No free text is recorded."},
    {:import_connection_created, [:user_id, :organization_id, :workspace_id, :connection_id],
     "An org-admin saved a Jira connection for a workspace on the Connect page. user_id is the org-admin; connection_id is the saved connection. The site, the account email and the API token are never recorded."},
    {:import_connection_deleted,
     [:user_id, :organization_id, :workspace_id, :connection_id, :reason],
     "A Jira connection's stored credential was deleted. reason by_user: an org-admin deleted the connection on the Connect page, and user_id is the org-admin. reason expired: the daily import cleanup deleted a credential unused for 30 days, keeping the connection, and there is no user_id. Archiving a workspace deletes its connections without this event. The site, the account email and the API token are never recorded."},
    {:import_run_started, [:user_id, :organization_id, :workspace_id, :run_id],
     "An org-admin started the fetch of a draft Jira import run (Save and fetch on its Scope page), which queued the job that reads its issues from Jira. user_id is the org-admin; run_id is the run. The site, the chosen projects and the API token are never recorded."},
    {:import_rewrite_left_in_jira,
     [:user_id, :organization_id, :workspace_id, :run_id, :rewrite_id],
     "An epic's not-started work, or a project's work with no epic, was left in Jira instead of rewritten. Written when an org-admin leaves a pending or drafted rewrite in Jira on the run page, and when Import creates the rewrite of a group left in Jira on the Rewrite or import page, then with the user who chose it (none when that account was deleted). rewrite_id is the rewrite; it is absent when the group's project had nothing else to import, so Import wrote no board for it and the row is written when Import starts. The reason given, left_in_jira_reason, is kept in the audit row only, never in telemetry or the log line; no Jira key or title is recorded."},
    {:retention_purge,
     [
       :organization_counts,
       :site_count,
       :archived_task_count,
       :archived_task_counts,
       :saml_count,
       :release_signup_count,
       :failed_steps,
       :audit_stream_skipped
     ],
     "The daily retention job ran. organization_counts maps each Organization id with a retention period to the audit events removed; site_count (audit events with no Organization) is nil when that purge is not configured; archived_task_count is the archived tasks removed across every Organization's boards and the boards outside one, nil when no board had a retention period or the Organizations' periods could not be read; archived_task_counts lists one organization_id, archived_count and held_count (the archived tasks past the cutoff kept because a legal hold covers their board) for each Organization whose archived tasks were removed or kept by a hold; saml_count is the expired SAML requests and assertion IDs removed; release_signup_count is the unconfirmed release-list signups removed; failed_steps names any step that failed; audit_stream_skipped lists the Organization ids whose audit purge was skipped for the day because a streaming destination's lease could not be taken."},
    {:user_deleted, [:user_id, :member_user_id],
     "A site admin deleted an account. user_id is the site admin, member_user_id the deleted account."},
    {:user_delete_refused, [:user_id, :member_user_id, :reason],
     "An account deletion was refused. user_id is the acting user, member_user_id the target account, reason why: unauthorized, cannot_delete_self, user_has_boards, last_admin, last_org_admin, owns_shared_board, personal_workspace_has_boards or not_found."},
    {:account_self_deleted, [:user_id],
     "A user deleted their own account from the account settings. user_id is the deleted account; no email is recorded."},
    {:board_given_to_site_admin, [:user_id, :board_id, :member_user_id],
     "An account deletion left a board that no enabled member could reach, so the earliest enabled site admin was made its owner. user_id is the deleted account, member_user_id the site admin."},
    {:sso_login, [:user_id, :organization_id, :sso_connection_id, :protocol],
     "A user signed in through their Organization's single sign-on connection. protocol is oidc or saml."},
    {:sso_login_refused, [:organization_id, :sso_connection_id, :reason, :protocol],
     "A single sign-on sign-in was refused. protocol is oidc or saml. reason is why: missing_flow, flow_expired, idp_error, state_mismatch, missing_code, connection_unavailable, provider_unreachable, unsafe_url, invalid_discovery, issuer_mismatch, unsupported_algorithms, invalid_jwks, unsupported_client_auth, token_exchange_failed, token_expired, invalid_token, invalid_claims, email_not_verified, domain_not_verified, user_disabled, membership_conflict (the user belongs to another Organization), scim_deprovisioned (SCIM ended the membership and has not re-activated it), site_admin (site admins never sign in through an identity provider) or plan_required; for SAML also missing_request, request_expired, request_used, response_too_large, invalid_response, unsafe_xml, unsupported_algorithms, status_not_success, destination_mismatch, signature_invalid, audience_mismatch, recipient_mismatch, in_response_to_mismatch, assertion_not_yet_valid, assertion_expired, unsupported_name_id (a transient NameID), assertion_replayed or browser_mismatch (the response was posted from a browser that did not start the sign-in). organization_id and sso_connection_id are set when the connection is known."},
    {:saml_assertion_replayed, [:organization_id, :sso_connection_id],
     "A SAML assertion that had already been accepted was posted again and refused."},
    {:sso_user_provisioned, [:user_id, :organization_id, :sso_connection_id],
     "Single sign-on created an account and an Organization membership for a new user. user_id is the new account."},
    {:sso_account_linked, [:user_id, :organization_id, :sso_connection_id],
     "Single sign-on linked an existing account to its identity provider and made it an Organization member if it was not one. An account with two-factor turned on is linked only after its code is accepted."},
    {:organization_domain_verified, [:user_id, :organization_id, :domain],
     "An org-admin verified an email domain for their Organization through its DNS TXT record. user_id is the org-admin."},
    {:organization_domain_unverified, [:organization_id, :domain],
     "A verified email domain stopped being verified because the daily re-check did not find its DNS TXT record three times in a row. Single sign-on and SCIM stop accepting addresses on it until it is verified again."},
    {:sso_connection_updated,
     [
       :user_id,
       :organization_id,
       :sso_connection_id,
       :protocol,
       :enabled,
       :issuer_changed,
       :credentials_changed
     ],
     "An org-admin created or changed their Organization's single sign-on connection. user_id is the org-admin; protocol is oidc or saml; issuer_changed and credentials_changed say whether the issuer (the IdP entity id for SAML) and the client id or secret (the signing certificates for SAML) changed, never their values."},
    {:scim_token_created, [:user_id, :organization_id, :scim_token_id],
     "An org-admin created a SCIM provisioning token for their Organization. user_id is the org-admin; the token value is never recorded."},
    {:scim_token_revoked, [:user_id, :organization_id, :scim_token_id],
     "An org-admin revoked one of their Organization's SCIM provisioning tokens. user_id is the org-admin."},
    {:scim_auth_failed, [:reason],
     "A SCIM request presented a missing, unknown or revoked bearer token. reason is missing_token, not_found or revoked."},
    {:scim_user_provisioned, [:organization_id, :scim_token_id, :member_user_id, :outcome],
     "A SCIM client provisioned a user. outcome is created (a new account managed by the Organization), linked (an existing account joined it) or reactivated (a deprovisioned user was restored)."},
    {:scim_user_updated, [:organization_id, :scim_token_id, :member_user_id, :fields],
     "A SCIM client changed a user's attributes. fields names what changed (name, external_id), never the values."},
    {:scim_user_deprovisioned,
     [
       :organization_id,
       :scim_token_id,
       :member_user_id,
       :reason,
       :disabled,
       :api_credentials_revoked
     ],
     "A SCIM client deprovisioned a user: their Organization membership, workspace memberships and board access there were removed. reason is deactivated or deleted; disabled is true when the account, managed by the Organization, was disabled with every session and API token revoked."},
    {:scim_group_updated,
     [:organization_id, :scim_token_id, :workspace_id, :added_count, :removed_count],
     "A SCIM client changed the members of a Group, one of the Organization's workspaces."},
    {:audit_stream_destination_created,
     [:user_id, :organization_id, :destination_id, :kind, :start_from, :include_personal_data],
     "An org-admin added an audit log streaming destination. start_from is where its first batch begins; include_personal_data is true when its events keep actor emails and IPs. The destination's name and host are stored, never sent to telemetry."},
    {:audit_stream_destination_updated,
     [:user_id, :organization_id, :destination_id, :kind, :changed],
     "An org-admin changed an audit log streaming destination. changed names the fields that changed, never their values."},
    {:audit_stream_destination_paused, [:user_id, :organization_id, :destination_id, :kind],
     "An org-admin paused an audit log streaming destination."},
    {:audit_stream_destination_resumed, [:user_id, :organization_id, :destination_id, :kind],
     "An org-admin resumed an audit log streaming destination."},
    {:audit_stream_destination_deleted, [:user_id, :organization_id, :destination_id, :kind],
     "An org-admin deleted an audit log streaming destination."},
    {:audit_stream_signing_secret_rotated, [:user_id, :organization_id, :destination_id],
     "An org-admin rotated a streaming destination's signing secret. The secret is never recorded."},
    {:audit_stream_batch_skipped,
     [
       :user_id,
       :organization_id,
       :destination_id,
       :kind,
       :events,
       :http_status,
       :first_event_id,
       :last_event_id
     ],
     "An org-admin skipped a batch a streaming destination rejected. events is how many were skipped, first_event_id and last_event_id the range, and http_status the destination's last response."},
    {:audit_stream_test_sent, [:user_id, :organization_id, :destination_id, :outcome],
     "An org-admin sent a test event to a streaming destination. outcome is the coarse result of the request."},
    {:audit_stream_failing, [:user_id, :organization_id, :destination_id, :kind, :reason],
     "A streaming destination was marked Failing. Recorded by the system, so user_id is not set; reason is the fixed cause."},
    {:audit_stream_recovered, [:user_id, :organization_id, :destination_id, :kind, :reason],
     "A Failing streaming destination accepted a batch again. Recorded by the system, so user_id is not set."},
    {:audit_stream_gap,
     [:user_id, :organization_id, :destination_id, :events, :reason, :from, :to],
     "Audit events a streaming destination will never receive were recorded as a gap. events is how many; from and to bound the lost range; reason is the fixed cause."},
    {:audit_stream_gap_dismissed, [:user_id, :organization_id, :destination_id, :gap_id],
     "An org-admin dismissed a streaming destination's recorded gap."},
    {:audit_stream_cursors_reseeded, [:user_id, :organization_id, :destinations],
     "An operator's release command re-seeded the Organization's streaming cursors after a database move. destinations is how many were re-seeded; user_id is not set."},
    {:device_signed_in,
     [:user_id, :organization_id, :device_id, :platform, :device_class, :app_version],
     "A phone or tablet signed in: POST /oauth/token redeemed an authorization code and created the device. platform, device_class and app_version are what the app reported."},
    {:device_refresh_reuse_detected, [:user_id, :organization_id, :device_id],
     "A device's used refresh token was presented again, the sign of a stolen token, so Stride revoked the device and expired all of its tokens."},
    {:device_revoked, [:user_id, :organization_id, :device_id, :device_user_id, :reason],
     "A device was revoked and its tokens expired. reason is sign_out (the app signed itself out), user (the person revoked it), org_admin (an Organization admin revoked it), reuse_detected (an old refresh token, or an authorization code that was already redeemed, was presented again), password_changed (the person reset or changed their password, which signs every device out) or account_disabled (a site admin disabled the account, or SCIM deprovisioning did, which signs every device out for good). user_id is who revoked it, or no one on a SCIM account_disabled row, or the device's owner on a reuse_detected row; device_user_id is whose device it was."},
    {:device_push_token_moved, [:user_id, :organization_id, :device_id],
     "Another app install registered a push token one of this person's devices held, such as a phone handed to someone else without signing out, so the token moved to that install and this device gets no more pushes. user_id is the person who held it and device_id their device; who registered it is not recorded."},
    {:feature_flag_enabled, [:user_id, :flag, :target_user_id, :scope],
     "A site admin turned a feature flag on at /admin/feature-flags. flag is its name; scope is user (target_user_id is whose gate was added) or everyone (target_user_id is not set)."},
    {:feature_flag_disabled, [:user_id, :flag, :target_user_id, :scope],
     "A site admin turned a feature flag off at /admin/feature-flags. flag is its name; scope is user (target_user_id is whose gate was removed) or everyone (the everyone gate was turned off and every user's own gate kept; target_user_id is not set)."},
    {:review_approved,
     [
       :user_id,
       :organization_id,
       :task_id,
       :identifier,
       :board_id,
       :via,
       :device_id,
       :device_class,
       :app_version,
       :approval_key,
       :files,
       :changed_lines
     ],
     "A reviewer approved a task, on the web or in the app. via is web, ios or android; device_id, device_class and app_version are set only for the app; approval_key is true when the device's approval signature was verified; files and changed_lines are the change size. Review notes and titles are never recorded."},
    {:review_changes_requested,
     [
       :user_id,
       :organization_id,
       :task_id,
       :identifier,
       :board_id,
       :via,
       :device_id,
       :device_class,
       :app_version,
       :files,
       :changed_lines
     ],
     "A reviewer requested changes to a task, on the web or in the app. The same fields as review_approved, without approval_key. The review notes are never recorded."},
    {:approval_signature_rejected,
     [:user_id, :organization_id, :task_id, :board_id, :device_id, :device_class, :reason],
     "An approval made in the app was refused at its signature check. reason is missing (no nonce or signature), invalid (the nonce was not issued to this device for this review, or the signature does not verify), expired or reused. The nonce and the signature are never recorded."}
  ]

  # The API actions whose metrics existed, and were stored in metrics_events,
  # before the catalog generated them. They keep their sum or counter type and
  # stay stored. Kanban.Metrics.UserActivity counts every stored
  # kanban.api.task_* row as admin activity, so storing another task_* action
  # (task_listed, task_updated, ...) would change those counts. Every other API
  # action is a per-request read or write and is shown live only.
  @stored_api_actions [
    :next_task_fetched,
    :task_claimed,
    :task_completed,
    :task_created,
    :task_unclaimed,
    :task_marked_done,
    :task_returned_to_doing
  ]
  @summed_api_actions [:task_created, :task_completed]

  @api_events (for {action, keys, description} <- @api_actions do
                 %{
                   name: [:kanban, :api, action],
                   kind: :event,
                   domain: :api,
                   measurements: [:count],
                   metadata: keys ++ @api_common_metadata,
                   description: description,
                   legacy: true,
                   metrics:
                     if(action in @summed_api_actions,
                       do: [sum: :count],
                       else: [counter: :count]
                     ),
                   persist: action in @stored_api_actions
                 }
               end)

  @audit_events (for {action, keys, description} <- @audit_actions do
                   %{
                     name: [:kanban, :audit, action],
                     kind: :event,
                     domain: :audit,
                     measurements: [:count],
                     metadata: keys,
                     description: description,
                     legacy: true,
                     metrics: [counter: :count],
                     persist: false
                   }
                 end)

  @doc """
  Returns the generated API and audit entries, in declaration order.
  """
  @spec events() :: [Kanban.Telemetry.Catalog.entry()]
  def events, do: @api_events ++ @audit_events
end
