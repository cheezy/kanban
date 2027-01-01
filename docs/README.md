# Stride documentation

This is the index of every markdown file under `docs/`. Each file appears once,
under the audience it is written for, with one line saying what it is for.

## How to use this index

- Find the group that describes you and read it from the top. Board owners
  start with Getting Started with AI Agents, the first entry under End users,
  which walks from a new board to a connected agent. Whoever builds or
  maintains the agent integration goes on to the AI agent integrators group.
- The last group, Historical records, holds plans, requirements, findings,
  validation runs and retired instruction files. They are records of a point
  in time, not current guidance.
- Adding a doc? Add one entry for it under exactly one group, with a link
  written relative to this `docs/` directory and a one-line purpose.
  `test/kanban/docs_index_test.exs` fails until every doc under `docs/` is
  listed here.
- Folders that `.gitignore` excludes under `docs/` (today `docs/blog/`) hold
  local drafts. They are not committed, so they are not listed here. The one
  exception is `docs/blog/README.md`, force-added so the repository says where
  the posts are published (https://cheezyworld.ca/tags/stride/).

## End users (board owners and members)

Board owners deciding whether to move their boards to an Organization should
read Organizations and Workspaces, the first entry under Organization admins.

- [Getting Started with AI Agents](GETTING-STARTED-WITH-AI.md) — Start here: set up a board and connect your first AI agent to it.
- [Task Writing Guide](TASK-WRITING-GUIDE.md) — How to write tasks an AI agent can finish without guessing.
- [Review Workflow](REVIEW-WORKFLOW.md) — How tasks that need review move through the Review column and how to approve or reject them.
- [Task Form Field Visibility](TASK-FORM-FIELD-VISIBILITY.md) — Which fields the task form shows and how a board owner turns optional fields on or off.
- [Webhooks and Slack](webhooks.md) — Send a board's task events to your own systems or a Slack or Discord channel, and verify webhook signatures.
- [Two-Factor Authentication](TWO-FACTOR-AUTHENTICATION.md) — Add a second sign-in factor to your account.
- [Programs](programs.md) — Group delivery targets into a program with one date, a pooled status and estimate, and where programs show on the web, in email and in the API.
- [Target Dependencies](target-dependencies.md) — Make one target wait on another: who can add a dependency, its limits, how it moves the dependent's and its program's estimates, the Waits on line and hidden predecessors.
- [The Live Agent View](live-agent-view.md) — What an agent's live panel shows on /agents and on its own page: steps, hooks, the command that failed, the signal lights, Failed and Stuck, and why hook output stays on the agent's machine.
- [The Stride Mobile Apps](mobile-apps.md) — The iPhone and iPad app, built and not yet released: what it does, signing in, notifications and quiet hours, reviewing on a phone, the status screens, devices and the Organization plan. The Android app is still to come.

## AI agent integrators

### Guides

- [AI Workflow Guide](AI-WORKFLOW.md) — The complete API workflow an agent follows, from claiming a task to completing it.
- [Authentication Guide](AUTHENTICATION.md) — Creating and using the API tokens agents authenticate with.
- [Agent Capabilities](AGENT-CAPABILITIES.md) — How capabilities on a token match agents to the tasks they may claim.
- [Agent Hook Execution Guide](AGENT-HOOK-EXECUTION-GUIDE.md) — How agents run the client-side hooks at each point in a task's lifecycle.
- [Unclaim Tasks Guide](UNCLAIM-TASKS.md) — When and how an agent releases a task it has claimed.
- [Estimation Feedback](ESTIMATION-FEEDBACK.md) — Reporting actual complexity and time when completing a task, so future estimates improve.
- [Stride MCP Server](MCP.md) — Using Stride through its Model Context Protocol server instead of hand-built API calls.
- [Multi-Agent Instructions](MULTI-AGENT-INSTRUCTIONS.md) — Which instruction files each supported AI coding assistant uses and how to set them up.
- [Windows Setup Guide](WINDOWS-SETUP.md) — Running Stride agents on Windows with WSL2, PowerShell or Git Bash.
- [How Agents Remember Stride Context](AGENT-MEMORY-SOLUTION.md) — How agents keep the Stride workflow in mind from one session to the next.

### API reference

- [API Documentation](api/README.md) — Overview of the API for AI agents and the place to start.
- [GET /api/agent/onboarding](api/get_agent_onboarding.md) — Public onboarding information for a new agent.
- [GET /api/boards](api/get_boards.md) — List the boards a token can reach.
- [GET /api/openapi.json](api/get_openapi_json.md) — The machine-readable OpenAPI description of the whole API.
- [GET /api/tasks](api/get_tasks.md) — List tasks, with filters and cursor pagination.
- [GET /api/tasks/:id](api/get_tasks_id.md) — Fetch one task.
- [GET /api/tasks/next](api/get_tasks_next.md) — Find the next task an agent can claim.
- [GET /api/tasks/:id/comments](api/get_tasks_id_comments.md) — List a task's comments.
- [GET /api/tasks/:id/attachments/:attachment_id](api/get_tasks_id_attachments_attachment_id.md) — Download a task attachment's bytes.
- [GET /api/import_rewrites/:id](api/get_import_rewrites_id.md) — Read a Jira import rewrite's status, bundle hash and board.
- [GET /api/import_rewrites/:id/bundle](api/get_import_rewrites_id_bundle.md) — Download a Jira import rewrite's frozen bundle.
- [GET /api/import_rewrites/:id/files/:file_id](api/get_import_rewrites_id_files_file_id.md) — Download a source file of a Jira import rewrite.
- [POST /api/import_rewrites/:id/draft](api/post_import_rewrites_id_draft.md) — Submit an agent's draft of a Jira import rewrite and get its coverage report.
- [GET /api/tasks/:id/dependencies](api/get_tasks_id_dependencies.md) — List the tasks a task depends on.
- [GET /api/tasks/:id/dependents](api/get_tasks_id_dependents.md) — List the tasks that depend on a task.
- [GET /api/tasks/:id/tree](api/get_tasks_id_tree.md) — Fetch a goal or task with its children.
- [GET /api/tasks/:id/after_goal_status](api/get_tasks_id_after_goal_status.md) — Check whether completing a task armed its goal's `after_goal` hook.
- [PATCH /api/tasks/:id](api/patch_tasks_id.md) — Update a task's fields.
- [PATCH /api/tasks/:id/complete](api/patch_tasks_id_complete.md) — Complete a claimed task.
- [PATCH /api/tasks/:id/mark_done](api/patch_tasks_id_mark_done.md) — Move a task from Review straight to Done.
- [PATCH /api/tasks/:id/mark_reviewed](api/patch_tasks_id_mark_reviewed.md) — Record the outcome of a human review: approved, changes requested or rejected.
- [PATCH /api/tasks/:id/after_goal](api/patch_tasks_id_after_goal.md) — Report the result of a goal's `after_goal` hook.
- [POST /api/tasks](api/post_tasks.md) — Create a task, in an existing goal if you name one, or a goal with nested tasks.
- [POST /api/tasks/batch](api/post_tasks_batch.md) — Create several goals in one request.
- [POST /api/tasks/claim](api/post_tasks_claim.md) — Claim a task.
- [POST /api/tasks/:id/comments](api/post_tasks_id_comments.md) — Add a comment to a task.
- [POST /api/tasks/:id/unclaim](api/post_tasks_id_unclaim.md) — Release a claimed task.
- [POST /api/tasks/:id/activity](api/post_tasks_id_activity.md) — Send a heartbeat as the claim holder.
- [POST /api/agent_sessions/signal](api/post_agent_sessions_signal.md) — Signal that a session is still working between tasks.
- [PUT /api/tasks/:id/changed_files](api/put_tasks_id_changed_files.md) — Upload the per-file diff snapshot for a task.
- [Device sign-in: the OAuth flow](api/oauth.md) — How a Stride app signs a device in, from the browser confirmation to the tokens and signing out; for the apps, not agents.
- [The person API: /api/me](api/me.md) — The map of every /api/me route the Stride apps call: plan gating, the version header, the shared errors and caching; for the apps, not agents.
- [POST /oauth/token and POST /oauth/revoke](api/post_oauth_token.md) — Device sign-in for the mobile apps: redeem an authorization code, rotate a refresh token, sign a device out.
- [GET /api/me](api/get_me.md) — The person API's first route for the mobile apps: the person, their Organization and workspaces, the plan status, the minimum app versions and the device.
- [The device routes: /api/me/devices](api/me_devices.md) — List, sign out and revoke a person's devices, update the current device's push token, locale and time zone, and check a device with Apple's App Attest or Google's Play Integrity.
- [GET /api/me/decisions and GET /api/me/reviews](api/me_decisions.md) — The decisions waiting on the person for the app's Now screen, with the summary counts, and the review queue in the same order.
- [GET and PUT /api/me/notification_settings](api/me_notification_settings.md) — The person's push settings: the mode, the eleven push switches, quiet hours and their time zone.
- [GET /api/me/reviews/:task_id](api/me_reviews.md) — One pending review for the app's review screen: verdicts, criteria, security, flagged files, size and whether this device may approve it.
- [GET /api/me/reviews/:task_id/files/:index](api/me_review_file.md) — One changed file of a pending review: its highlighted diff, its flag and the reviewer's inline notes.
- [Approve a review in the app](api/me_review_approval.md) — The approval challenge and the signed approve route: the check order, the signing string and the refusals.
- [Request changes on a review in the app](api/me_review_request_changes.md) — The request changes route and the Idempotency-Key header that makes a retried review decision safe.
- [The Boards tab: /api/me/boards](api/me_boards.md) — The person's boards with their column counts and idle agents, one column's cards, and promoting several Backlog tasks to Ready in one step.
- [Task actions: /api/me/tasks](api/me_tasks.md) — Reading one task with its last 20 comments and its attachments, replying on it, moving a released card back to Backlog, and capturing a new task into Backlog, once also when the app sends it again.
- [POST /api/me/tasks/:id/attachments](api/me_task_attachments.md) — Attaching one photo to a task from the app: the body, the 25 MB limit of this route alone, the check order, the Idempotency-Key and every refusal; and downloading any of a task's files, with its headers and refusals.
- [The Agents tab: /api/me/agents](api/me_agents.md) — The person's agents with their status and current task, the open goals they work on or whose after-goal step failed with their task counts, and a goal's last after_goal attempt without its output.
- [The Goals list and Goal screen: /api/me/goals](api/me_goals.md) — Every goal on every board the person can see, with the open, done and no-target filters, and one goal's tasks grouped by column with the time each entered its column; and following a goal's progress on one device's lock screen or in its notifications.
- [The Targets list and Target screen: /api/me/targets](api/me_targets.md) — Every target the person can see with its status, estimate, task counts, owner and whether it opens, and one target the person may view with its goals and why it is at risk.
- [The Programs list and Program screen: /api/me/programs](api/me_programs.md) — Every program the person can see with its status, estimate, task counts and owner, and one owned program's member targets.
- [The live-updates socket: POST /api/me/socket_token](api/me_socket_token.md) — A single-use socket token for the app's socket at /api/socket, and how revoking the device closes it.
- [The live channels: me:inbox and me:agents](api/me_channels.md) — The app's live Now and Agents updates: full state on join, at most one push a second, only when something changed, and only for the boards the person can see.

### Multi-agent instruction files

The onboarding endpoint serves these files to tools that have no Stride
plugin: the seven skills to Cursor, Windsurf and Continue.dev, and `AGENTS.md`
to Kimi Code CLI. They are snapshots, edited here; the per-tool Stride plugins
are the maintained source of the skills (see "Served skill copies and the
plugins" in Multi-Agent Instructions, under Guides above).

- [AGENTS.md instructions](multi-agent-instructions/AGENTS.md) — Stride integration instructions for assistants that read an `AGENTS.md` file.
- [stride-workflow skill](multi-agent-instructions/skills/stride-workflow/SKILL.md) — The orchestrator skill that runs a task from claim to completion.
- [stride-claiming-tasks skill](multi-agent-instructions/skills/stride-claiming-tasks/SKILL.md) — The skill for claiming a task.
- [stride-completing-tasks skill](multi-agent-instructions/skills/stride-completing-tasks/SKILL.md) — The skill for completing a task.
- [stride-creating-tasks skill](multi-agent-instructions/skills/stride-creating-tasks/SKILL.md) — The skill for creating work tasks and defects.
- [stride-creating-goals skill](multi-agent-instructions/skills/stride-creating-goals/SKILL.md) — The skill for creating goals with nested tasks.
- [stride-enriching-tasks skill](multi-agent-instructions/skills/stride-enriching-tasks/SKILL.md) — The skill for filling in a sparse task before work starts.
- [stride-subagent-workflow skill](multi-agent-instructions/skills/stride-subagent-workflow/SKILL.md) — The skill that decides when to dispatch subagents during a task.

### Plugin contracts

- [Completion Review Report Contract](completion-contract.md) — What a fully-populated review report on a completion payload must contain.
- [Per-File Diff Contract](diff-contract.md) — The shape of the per-file diff carried on a completion payload.
- [Matrix Row Refusal Contract](matrix-row-refusal-contract.md) — What every agent does with a behaviour/test matrix row it must not follow.

## Organization admins

- [Organizations and Workspaces](organizations.md) — What Organizations and workspaces are, the Free and Organization plans, roles, invitations, moving a board into a workspace and account deletion.
- [Single Sign-On](single-sign-on.md) — Letting an Organization's members sign in through your identity provider.
- [SCIM Provisioning](scim-provisioning.md) — Creating and removing an Organization's members from your identity provider.
- [Organization Security Policies](organization-security-policies.md) — Requiring two-factor authentication for members, setting how long audit events and archived tasks are kept, and limiting the size of change a phone and a tablet may approve.
- [Workspace Export](workspace-export.md) — Downloading an Organization workspace as a zip archive, and importing one into a self-hosted instance.
- [Signed Audit Log Exports](audit-log-signed-exports.md) — Verifying a signed audit log export with OpenSSL 3 or Python, and setting up, rotating and revoking the signing key.
- [Audit Log Streaming](audit-log-streaming.md) — Sending the Organization audit log to Splunk, Datadog or an HTTPS endpoint, verifying a delivery, lag, failures and gaps, and the operator settings.
- [Retention and Legal Holds](retention-and-legal-hold.md) — How long an Organization keeps archived tasks, placing, releasing and exporting a legal hold, and what a hold can't do.
- [Importing from Jira (pilot)](imports.md) — The Jira import pilot behind the `jira_import` flag: who can use it, each step from connecting a site to Undo import, rewriting with your team's agent, and its limits.

## Self-hosting operators

Operators of an instance whose Organizations stream their audit log should
read the operator section of Audit Log Streaming, under Organization admins.

- [Attachments](attachments.md) — Where attachment files are stored, the storage and limit environment variables, and the local-disk caveats for self-hosting.
- [Push Notifications](push-notifications.md) — How Stride sends iOS and Android pushes, the APNs and FCM environment variables, and how dev and tests stay off Apple and Google.
- [Universal Links and App Links](universal-links.md) — The two `/.well-known` files that let a Stride link open the mobile app, the seven paths they list (six app pages and the sign-in callback), and their environment variables.
- [Fly Attachment Storage Runbook](attachments-fly-setup.md) — The commands that set up, verify and roll back Tigris attachment storage for the kanban-prod and kanban-review Fly apps.
- [Audit Log Database Roles](audit-log-database-roles.md) — Which database roles the audit log needs and the one-time step that hardens production.
- [Audit Log Ownership Hardening](audit-log-hardening.md) — Why the audit log's table owner matters and how ownership keeps it append-only.
- [Error Pages and Error Responses](error-pages.md) — What a browser, API or SCIM client gets when a request fails, and which module renders it.
- [Organizations Launch Runbook](organizations-launch-runbook.md) — The launch-day steps for enforcing plans, the verification checklist and rollback.
- [Forecasting](forecasting.md) — How target and program forecasts are simulated, stored and recomputed after completions and on the hourly sweep, the load that causes, and how to backfill throughput history.
- [Telemetry Events](telemetry.md) — Every telemetry event, its privacy rule, attaching a handler and metrics retention.
- [Feature Flags](feature-flags.md) — The flag registry, adding and checking a flag, the `/admin/feature-flags` page that turns a flag on for chosen users or for everyone, its audit events, how a flag is rolled out and removed, and how a retired flag's stored settings are deleted after the deploy.

## Contributors to Stride

- [Stride development guidelines skill](multi-agent-instructions/stride-development-guidelines/SKILL.md) — Points contributors to the development-guidelines skill Claude Code loads, and lists what `mix precommit` runs. Not served to agents.
- [Documentation Link Contract](doc-link-contract.md) — How links inside these docs are written and checked.
- [Documentation Example Enum Contract](doc-example-enum-contract.md) — Rules for enum values in the JSON examples of the API docs and guides.
- [Dark Mode Contract](dark-mode-contract.md) — Theme tokens, prohibited patterns and the dark-mode scanner.
- [Local Dates and Times](local-time.md) — How every page formats an absolute date or time in the viewer's zone and language, and how to add a style or locale.
- [Dates and Times](dates-and-times.md) — The rule that every shown date or time goes through `KanbanWeb.LocalTime`, the guard test that enforces it, its allow-list, and the day an owner's targets and programs are judged on.
- [Search and Social Tags](seo.md) — How a page sets its title, description and noindex, how canonical, robots.txt and its AI crawler policy, the sitemap and llms.txt work, the Open Graph image, and how structured data is escaped.
- [Analytics](analytics.md) — How Umami analytics is configured, which pages load the tracker, the CSP it widens, the events it sends, how to add one, and the dashboard funnel and goal setup.
- [Google Ads Conversion Tracking](google-ads.md) — The consent-gated Google Ads tag on the four landing pages: its configuration and flag, the ad final URL rule, the CSP, Consent Mode v2, the sign-up conversion, what is never sent to Google, and how to verify, roll out and roll back.
- [Meta Pixel Conversion Tracking](meta-pixel.md) — The consent-gated Meta Pixel on the same four landing pages: its configuration and flag, the ad destination URL rule, the CSP, the shared consent prompt, the `CompleteRegistration` conversion, what is never sent to Meta, the Events Manager settings that must stay off, and how to verify, roll out and roll back.
- [Slack Community Invite](slack-community.md) — The Join the Stride community step on the account confirmation page: the default invite link and the `STRIDE_SLACK_INVITE_URL` override, how it is checked, why Stride sends no invite itself, and how to rotate the link.
- [Demo Board](demo-board.md) — The public read-only `/demo` board that replays agents working tasks: how the replay runs, how to change its script and translate its text, and why it can change nothing.
- [Publishing Guides on the Site](docs-site.md) — Which guides are published at `/docs`, how they are copied, rendered and link-rewritten, and how to publish another one.
- [Writing Blog Posts](blog.md) — How to add a post, an author and images to the flag-gated `/blog` experiment, what fails the build, how to preview a post, and what the experiment does not support yet.
- [Agent Integration Pages](integrations-pages.md) — The `/integrations` page for each agent runtime, where its install commands come from, the test that checks them against the plugin READMEs, and how to update one.
- [Comparison Pages](compare-pages.md) — The `/compare` pages that set Stride against GitHub Projects, Linear and Jira, the sourcing rule every claim about another product follows, and how to refresh or add a comparison.
- [Hook Time Budget](hook-time-budget.md) — How this repository's `after_doing` and `after_goal` hooks fit the Stride plugin's time budget, and how to measure them.
- [iOS App Shell](ios-app-shell.md) — The tabs, corner buttons and Now badge the iOS app shows once a device is signed in, and how a sign-out clears them.
- [iOS Cache](ios-cache.md) — What the iOS app caches for reading offline, where each kind is kept and how it is protected, the fetch times, the 20-item limits and the wipe on sign-out.
- [iOS CI](ios-ci.md) — How the iOS workflows build and test the app, which tests gate a pull request and which run by hand, and how a run whose jobs never got a runner is rerun.
- [iOS Release](ios-release.md) — How a pushed `ios-v*` tag signs the iOS app and uploads it to TestFlight, what a person sets up first, the six secrets and how each is handled, the privacy manifest, and what to do when a release fails.
- [iOS Approval Signer](ios-approval-signer.md) — How the iOS app signs an approval with the Secure Enclave key, what the signing string holds, and how a changed enrolment leads to a new key through a new sign-in.
- [iOS Live Channel](ios-live-channel.md) — How the iOS app receives live Now and Agents updates over one socket, connects again with a new single-use token, and signs out when a revoked device's token is refused.
- [iOS Mix Tasks](ios-mix-tasks.md) — How `mix ios.test` and `mix ios.deploy` test the native iOS app and start it on a simulator or a connected device.
- [Android Lessons Check](android-lessons.md) — How `mix android.lessons` checks the Kotlin, Gradle and Elixir test lines a branch adds against the stride-android skills' lessons before Gradle starts, what each lesson catches, and how to add one.
- [Claude Code Skill Gate](claude-skill-gate.md) — The hooks that warn on an edit until the skills it needs are loaded, the skill maps of both apps, the review gate and its agents, and how to read a warning or turn the gate off.
- [iOS Push Registration](ios-push-registration.md) — The Turn on notifications prompt the iOS app shows once after the first sign-in, how it asks for permission and the push token, and how the token reaches only the device endpoint.
- [iOS Screen Drawings](ios-screen-drawings.md) — How `ScreenSnapshotTests` draws every screen and state of the iOS app in both themes, at the largest text and on iPad without stored images, and how to add a screen or a state.
- [iOS Widget](ios-widget.md) — The Home Screen widget's small and medium sizes, what each state shows, why it shows no titles, where it reads the decisions and when it reloads.
- [iOS Settings](ios-settings.md) — The Settings sheet the iOS app opens from the avatar: the notification settings, quiet hours in their zone, Sign out of this device, which revokes the device and wipes what it keeps, and the links to the privacy policy and to deleting the account.
- [Android Accessibility](android-accessibility.md) — How the accessibility audit opens every Android screen on the emulators, how `mobile/android/audit.sh` makes it a local gate that `after_doing` checks, the coverage, wrapping and fade guards, the exceptions with their reasons, and what a new screen needs to pass
- [Android CI](android-ci.md) — How the Android workflows build and test the app, which emulator flows gate a pull request and which tests run by hand, how a run whose jobs never got a runner is rerun, and what to do after a failed run.
- [Android App Shell](android-app-shell.md) — What the Android app shows once it starts: the root's order of Update required, Sign in, blank and the shell, the four destinations and their back stacks, Now's badge, Settings, the New task sheet, and what sign-out clears.
- [Android Live Channel](android-live-channel.md) — How the Android app keeps Now and Agents live over one Phoenix socket with JavaPhoenixClient, asks for a new single-use token for each connect, backs off, stops in the background and signs out when a revoked device's refresh is refused.
- [Android Now](android-now.md) — How the Android app's Now screen loads the decisions, stays live on `me:inbox`, shows the server's cards, filters and buttons, keeps a late answer from replacing a newer one, and shows its loading, empty and offline states.
- [Android Review Queue](android-review-queue.md) — How the Android app's Review queue loads `GET /api/me/reviews`, fetches again on each `me:inbox` push, shows each row, the header and the empty, loading and offline states, lays out beside the rail on a tablet, and prunes the cache to the reviews the queue lists.
- [Android Diff](android-diff.md) — How the Android app's file screen loads `GET /api/me/reviews/{task_id}/files/{index}`, shows the server's highlighted lines and the reviewers' notes as text, pages between files with buttons, stacks its bar under 375 dp or at 200% text, shows a 409 as a moved review and the cached copy offline.
- [Android Review](android-review.md) — How the Android app's Review screen loads `GET /api/me/reviews/{task_id}`, shows its parts in the design's order with flagged files first, shows a 409 as decided or resubmitted, keeps the window out of screenshots and the recent apps with FLAG_SECURE, and shows the cached copy offline.
- [Android Review Workspace](android-review-workspace.md) — How the Android app shows a picked review beside the queue on a tablet or an unfolded foldable: the phone's view models behind it, its layouts, what a decision keeps, and how a fold or a rotation keeps the pick.
- [Android Foldables](android-foldables.md) — How the Android app looks on a foldable's outer and inner displays, what a fold and an ended process keep, the accepted limits, and how to run `FoldableTest` on a foldable emulator.
- [Android Task](android-task.md) — How the Android app's read-only task screen opens over any destination as `ShellRoute.Task`, loads `GET /api/me/tasks/{id}`, shows the spec and the last 20 comments, shows a 404 as gone and forgets the cached copy, reads offline from the cache and opens the task on the web in a Custom Tab.
- [Android New task](android-capture.md) — How the Android app's New task sheet offers the boards the person can change from `GET /api/me/boards`, saves to a board's Backlog with `POST /api/me/tasks`, shows each refusal, remembers the board it last saved to until sign-out, and waits for a connection offline.
- [Android Boards](android-boards.md) — How the Android app's Boards screen loads `GET /api/me/boards` and a column's pages, groups the picker by workspace, sets a column's tasks under their goal cards, shows the server's counts and never an older one, pages with Show more, shows a gone board and forgets its cache, and reads the cache offline.
- [Android Agents](android-agents.md) — How the Android app's Agents screen loads `GET /api/me/agents`, stays live on `me:agents`, shows each agent's task, last activity and pill and the goals it works on, keeps the switch's side, drops a late answer and reads the cache offline.
- [Android Release](android-release.md) — How a build of the Android app is signed and uploaded to Google Play's internal testing track, what a person sets up once (the personal developer account, the upload key, the first bundle, the service account and the secrets), how to cut a release, the closed test before production, and what each failure means.
- [Android Push Registration](android-push-registration.md) — The Turn on notifications prompt the Android app shows once after the first sign-in, how it asks for the permission on Android 13 and later, how the Firebase token reaches only the device endpoint and only when it changed, what a push that arrives shows and on which notification channel, and where a debug and a release build get their own Firebase projects.
- [Android Widget](android-widget.md) — The home screen widget's small and medium layouts, what each state shows, why it shows no titles, how it reads only what the phone holds, when it is drawn again and where a tap goes.
- [Android Settings](android-settings.md) — The Settings screen the Android app opens from the avatar: the notification settings saved one at a time, quiet hours in their zone, the time zone search, the offline and plan states, and Sign out of this device, its order and what it wipes.
- [Android Cache](android-cache.md) — What the Android app caches for reading offline in Room, where it is kept and left out of backups, the fetch times, the 20-item limits, the scrub of a forgotten review, the wipes on a refused refresh and a new sign-in, and `Connectivity`.
- [Android Sign-in](android-sign-in.md) — How the Android app signs a device in: the Sign in screen, the browser tab, the approval key, the OAuth redirect, its verified App Link callback, the callback checks, the token exchange, the web=1 fallback and the stub sign-in.
- [iOS Sign-in](ios-sign-in.md) — How the iOS app signs a device in with PKCE and the approval key, where each part lives, and how to see the Sign in screen without a server.
- [Responsive Audit Baseline](responsive-audit.md) — The breakpoints, test widths and layout rules every page follows.
- [Organizing Tailwind CSS](TAILWIND_ORGANIZATION.md) — Keeping Tailwind classes readable in HEEx templates with function components.

## Historical records

> **These are point-in-time records, not current guidance.** Each file records
> what was planned, decided, found or checked on the date it was written.
> Stride has changed since: features may have shipped differently, been renamed
> or never been built, and findings may already be fixed. Do not follow them as
> instructions; for how Stride works today, use the groups above.

### Top-level records

- [Stride Claude Code Skills Implementation Plan](STRIDE-SKILLS-PLAN.md) — The completed January 2026 plan for the first Stride Claude Code skills.
- [Stride Plugin Workflow Enforcement Recommendations](stride-plugin-enforcement-recommendations.md) — Recommendations written after an agent skipped mandatory workflow steps.
- [Security Review Baseline](security-review-baseline.md) — The attack-surface inventory and tooling baseline for the G309 security review.

### Retired instruction files

No endpoint serves these files and they are no longer maintained. Use the
Stride plugin for the tool instead, as Multi-Agent Instructions describes.

- [GitHub Copilot instructions](multi-agent-instructions/copilot-instructions.md) — Former Stride instructions for GitHub Copilot, replaced by the stride-copilot plugin.
- [Gemini Code Assist instructions](multi-agent-instructions/GEMINI.md) — Former Stride instructions for Gemini, replaced by the stride-gemini extension.
- [Stride skill (single file)](multi-agent-instructions/SKILL.md) — The former single-file `stride` skill, replaced by the seven per-skill files and the stride-opencode plugin.
- [Cursor rules](multi-agent-instructions/cursorrules.txt) — Former `.cursorrules` content for Cursor, replaced by the seven Stride skills in `.cursor/skills/`.
- [Windsurf rules](multi-agent-instructions/windsurfrules.txt) — Former `.windsurfrules` content for Windsurf, replaced by the seven Stride skills in `.windsurf/skills/`.

### Plans

- [Audit Log Streaming: Implementation Design](plans/AUDIT-LOG-STREAMING-DESIGN.md) — Design for sending an Organization's audit log to a security tool such as Splunk, Datadog or a SIEM, and signing audit exports, written 2026-11-09 and revised 2026-11-10.
- [Import from Jira: Implementation Design](plans/IMPORT-FROM-JIRA-DESIGN.md) — Design for bringing a team's existing Jira work into Stride, with not-started epics rewritten by an agent and checked for coverage, written 2026-10-28 and revised 2026-10-30.
- [Jira import test site](plans/jira-import-test-site.md) — The purpose-built Jira Cloud site the Jira import is tested against: its projects, epics, special issues and settings, what each exercises, what it does not cover yet and how to rebuild it, written 2026-12-11.
- [Native Mobile Apps 1.1: Plan](plans/NATIVE-MOBILE-APPS-1.1-PLAN.md) — Plan for version 1.1 of the iOS, iPadOS and Android apps: what is in it, the goals and tasks that build each part, the order, what each app version gets and the decisions still open, written 2026-12-30.
- [Native Mobile Apps, Phase 1: Implementation Design](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md) — Design for the first release of the iOS, iPadOS and Android apps and the backend they need: device sign-in, the decisions inbox, review over the API with a phone size limit, and push, written 2026-11-11.
- [Retention and Legal Hold: Implementation Design](plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md) — Design for how long an Organization keeps archived tasks and for holding them when a legal matter requires it, written 2026-11-10.
- [Search baseline: 2026-11-23](plans/SEARCH-BASELINE-2026-11-23.md) — Where Stride stood in search, links and AI assistants on the day the site was registered with Google and Bing, the "before" that later checks compare against, written 2026-11-23.
- [Search visibility: our plan compared with Ahrefs and Umami](plans/SEARCH-VISIBILITY-GAP-ANALYSIS.md) — Comparison of goals G559 and G560 with what Ahrefs sells and what Umami measures, with the gaps in the plan and what closing each would take, written 2026-11-21.
- [Teams and Google Chat Webhooks Evaluation](plans/TEAMS-AND-GOOGLE-CHAT-WEBHOOKS-EVALUATION.md) — Research into Microsoft Teams and Google Chat webhook support.

### Ideation requirements

- [Task-reviewer review data structure (2026-05-19)](ideation/2026-05-19T150732-task-reviewer-review-data-structure-improvements-requirements.md) — Requirements for a structured task-reviewer review report.
- [Review Queue code diffs (2026-05-20)](ideation/2026-05-20T143845-review-queue-code-diffs-requirements.md) — Requirements for showing code diffs in the Review queue.
- [Agents view usefulness (2026-06-19)](ideation/2026-06-19T123205-agents-view-usefulness-requirements.md) — Requirements for making the Agents view useful to ops, product and developers.
- [Agents page delivery value (2026-07-06)](ideation/2026-07-06T115536-agents-page-delivery-value-requirements.md) — Requirements for making the agents page useful to delivery organizations.
- [Agents page delivery value (2026-07-08 12:13)](ideation/2026-07-08T121351-agents-page-delivery-value-requirements.md) — A later revision of the same agents page requirements.
- [Agents page delivery value (2026-07-08 17:37)](ideation/2026-07-08T173722-agents-page-delivery-value-requirements.md) — A continuation of the agents page requirements covering cost and return on investment.
- [G442 Workspaces UI briefing (2026-10-17)](ideation/2026-10-17T112210-g442-workspaces-ui-briefing.md) — What changes on screen when goal G442 is complete.
- [Paying organizations and free-tier limits (2026-10-17)](ideation/2026-10-17T154403-paying-organizations-and-free-tier-limits-for-stride-requirements.md) — Requirements for paying Organizations and free-tier limits.

### Security findings

- [Security Remediation Plan (G310)](security-findings/REMEDIATION-PLAN.md) — Triage and remediation plan for the G309 security review findings.
- [W1592 Authentication and sessions](security-findings/W1592-auth-and-sessions.md) — Findings from the G309 security review: authentication and session management.
- [W1593 API authentication and authorization](security-findings/W1593-api-authz.md) — Findings from the G309 security review: API tokens and capability checks.
- [W1594 IDOR and cross-board scoping](security-findings/W1594-idor-scoping.md) — Findings from the G309 security review: record access across boards.
- [W1595 Injection](security-findings/W1595-injection.md) — Findings from the G309 security review: injection and data-access safety.
- [W1596 XSS and CSP](security-findings/W1596-xss-csp.md) — Findings from the G309 security review: output encoding and content security policy.
- [W1597 Input validation](security-findings/W1597-input-validation.md) — Findings from the G309 security review: input validation and file-path handling.
- [W1598 Secrets, config and deployment](security-findings/W1598-secrets-config-deploy.md) — Findings from the G309 security review: secrets, configuration and deployment hardening.
- [W1599 Dependencies](security-findings/W1599-dependencies.md) — Findings from the G309 security review: dependencies and supply chain.
- [W1600 SSRF and hooks](security-findings/W1600-ssrf-hooks.md) — Findings from the G309 security review: server-side requests and hook execution.
- [W1676 Authentication LiveView flows](security-findings/W1676-auth-liveview-flows.md) — Security findings for the authentication LiveView flows.
- [W1677 LiveView event authorization sweep](security-findings/W1677-liveview-handle-event-authz-sweep.md) — Security findings from a sweep of LiveView event authorization.

### Specs

- [after_goal hook requirements (2026-05-14)](superpowers/specs/2026-05-14T110423-after-goal-hook-requirements.md) — Requirements for a hook that runs when a goal's last task completes.

### Validation runs

- [G67 multi-agent port validation (2026-04)](validation/2026-04-multi-agent-g65.md) — Validation of the Cursor, Windsurf, Continue.dev and Kimi Code ports against the G65 completion gate.
- [G72 onboarding and docs validation (2026-04)](validation/2026-04-onboarding-docs-g65.md) — Validation that the onboarding endpoint and docs cover G65 completion validation.
- [iOS pre-beta exploratory charters (2026-12)](validation/2026-12-ios-pre-beta-charters.md) — The five charters of the phase 1 design's section 19.4, run in the test environment before the beta: what each explored, what held and the findings that are fixed.
- [Android pre-closed-test exploratory charters (2026-12)](validation/2026-12-android-pre-closed-test-charters.md) — The section 19.4 charters and one on process death, run for the Android app before the Play closed test: what each explored, what held, the findings that are fixed and what is still owed.
