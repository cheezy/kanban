# Native Mobile Apps, Phase 1 — Implementation Design

**Roadmap item:** *Native mobile apps*, under *Planned*: "iPhone, iPad and Android apps for the human side of the loop: hear when work is waiting on you, review with the verdicts first, approve with Face ID or a fingerprint, and keep Ready full." ([ROADMAP](../../ROADMAP.md))

**Status:** proposal; the decisions in [§24](#24-decisions-needed) were settled on 2026-11-15, including decision 13, which added the status screens. Nothing in this document is built yet. The statements about today's code were checked against the source on 2026-11-11. The status sections ([§6.16](#616-targets-status-at-a-glance)–§6.19) and the fixes from the review of this document were checked on 2026-11-15. References are given as `path:line` so they can be re-checked.

**Date:** 2026-11-11.

Phase 1 is the first release of two native apps, **Stride for iOS and iPadOS** (Swift and SwiftUI) and **Stride for Android** (Kotlin and Jetpack Compose), plus the Phoenix backend they need. Both apps have the same scope, and both live in this repository beside the web app.

Stride's agents do the work; people decide. Today a decision waits until someone opens a laptop and looks. Phase 1 makes the phone the place where a person:

1. **hears** that something is waiting on them, but only when it holds agents up;
2. **understands** it in a minute, with the evidence before the code;
3. **decides**: approve, request changes, unblock a released task or fill an empty Ready column.

Anything that doesn't shorten that wait isn't in Phase 1 ([§21](#21-not-in-phase-1)). The one exception is the status screens ([§6.16](#616-targets-status-at-a-glance)–§6.19): read-only target, goal and task status, so a person can see where delivery stands from the phone ([decision 13](#24-decisions-needed)).

**The apps are an Organization plan feature,** like notifications today ([§10](#10-plans-and-access)).

**Designs.** The screens below are drawn in three Claude artifacts. They're private: others can open them only after they're shared from each page's Share menu.

- [Stride Mobile 1.0](https://claude.ai/artifact/28fhXeqYUYDc9XAqZC3mze) is the Phase 1 design. It has an iPhone row and an Android row with the same 14 screens and the four status screens ([§6.16](#616-targets-status-at-a-glance)–§6.19), plus iPad and Android-tablet review workspaces. Each screen is one design with a Platform setting, so the two rows can't drift apart. Every screen has a light and a dark version.
- [Stride Design System](https://claude.ai/artifact/Ps58y4mD5Y8iURPZnXsiJ2) holds the tokens, fonts and components the screens use. They're taken from the web app's `assets/css/app.css` and its Phoenix components.
- [Stride Mobile](https://claude.ai/artifact/DPsk9WsC9iPX1gKxikTMUn) is the first exploration. It includes features planned for after Phase 1.

The task, agent and metric data in the designs are realistic examples, not real data.

---

## Table of contents

1. [Goals and non-goals](#1-goals-and-non-goals)
2. [Terms](#2-terms)
3. [What exists today](#3-what-exists-today)
4. [At a glance](#4-at-a-glance)
5. [Navigation and platform conventions](#5-navigation-and-platform-conventions)
6. [Screens](#6-screens)
7. [Backend changes](#7-backend-changes)
8. [Database changes](#8-database-changes)
9. [Security and privacy](#9-security-and-privacy)
10. [Plans and access](#10-plans-and-access)
11. [Offline and caching](#11-offline-and-caching)
12. [The iOS and iPadOS app](#12-the-ios-and-ipados-app)
13. [The Android app](#13-the-android-app)
14. [Repository structure](#14-repository-structure)
15. [CI, signing and releases](#15-ci-signing-and-releases)
16. [Telemetry](#16-telemetry)
17. [Translations, accessibility and dark mode](#17-translations-accessibility-and-dark-mode)
18. [Docs](#18-docs)
19. [Testing strategy](#19-testing-strategy)
20. [Phased delivery](#20-phased-delivery)
21. [Not in Phase 1](#21-not-in-phase-1)
22. [Risks](#22-risks)
23. [How to judge it](#23-how-to-judge-it)
24. [Decisions needed](#24-decisions-needed)

---

## 1. Goals and non-goals

### Goals

- **Shorter waits on people.** That means time in Review, time a released task or an expired claim sits unattended, and time a failed `after_goal` hook goes unnoticed.
- **A phone review that judges the evidence.** The agent's summary, the checks, the reviewer verdicts, the acceptance criteria, the security review and the exploratory findings come first. The code for flagged files comes after.
- **No rubber-stamping.** Approval needs a biometric check. The server refuses a phone approval of a large change. Every approval is recorded in the audit log with the device that sent it.
- **Keep Ready full.** Show when agents are idle because nothing is Ready, and let a person promote Backlog tasks from the phone.
- **See where delivery stands.** Target, goal and task status, matching the web, so a person can tell whether a target is on track without a laptop ([§6.16](#616-targets-status-at-a-glance), [decision 13](#24-decisions-needed)).
- **One scope on two platforms.** iOS and Android ship the same features, each using its own platform's conventions.
- **A backend that's useful without the apps.** User sign-in for devices, the decisions endpoint, review over the API and push delivery could also serve a web app, a desktop menu-bar app or Slack actions.

### Non-goals for Phase 1

- **Running agents or hooks on the phone.** Hooks run on developers' machines by design.
- **Board configuration.** Columns, hooks, API tokens, integrations, members, the org console, SSO, SCIM and security policies all stay on the web. The app links to the right web page.
- **Writing full tasks.** The phone captures short tasks. Agents and ideation write the rich specification.
- **Metrics.** Beyond the status of targets, goals and tasks ([§6.16](#616-targets-status-at-a-glance)), the apps show no metrics and no charts: no cycle time, throughput or wait times. Counts that say what's waiting or in progress are fine, on Now, Boards, Agents and the widget.
- **Everything in [§21](#21-not-in-phase-1):** Live Activities, screenshot bug capture, offline decisions, pen notes, planning mode, mission control and the watch.
- **An installable web app (PWA) with web push.** The analysis behind this plan proposed one as a cheaper first step. The backend here would serve it too, but this document covers the native apps ([decision 1](#24-decisions-needed)).

---

## 2. Terms

| Term | Meaning |
|---|---|
| **Decision** | One thing waiting on the signed-in person: a review, a released task, an expired claim, a failed goal hook, or an empty Ready column. Each one is a card on Now. |
| **Holds up** | How many unfinished tasks are waiting on a decision, through `dependencies` ([§7.4](#74-decisions-api)). Now is sorted by it. |
| **Device** | One installation of the app, signed in as one person. A device has its own tokens and push token, and the person or an org-admin can revoke it. |
| **Device class** | `phone` or `tablet`. The large-change guard applies to phones only, until an Organization sets a limit for tablets (1.1, [§7.6](#76-large-change-guard-and-highlighted-diffs)). |
| **Large change** | A task whose changed files are more than 10 files or more than 500 changed lines, or whose diff was cut at the per-diff cap ([§7.6](#76-large-change-guard-and-highlighted-diffs)). |
| **Verdicts** | The sections of `reviewer_result`: acceptance criteria, project checks, testing strategy, patterns, pitfalls and security considerations. The app shows a fixed four as pills and tiles: Acceptance, Testing, Patterns and Security ([§6.4](#64-review-verdicts-first)). |
| **Flagged file** | A changed file that a reviewer issue or the security section points at. Flagged files are listed first. |
| **Captured task** | A task created on the phone with only a title and one sentence. It's saved in Backlog like any other task, with `created_via: "mobile"` ([§8](#8-database-changes)). There's no draft flag ([decision 6](#24-decisions-needed)). |

---

## 3. What exists today

### 3.1 Notifications

- **The event types.** `Kanban.Notifications.Preference` defines 12 event types (`lib/kanban/notifications/preference.ex:15-28`): `review_requested`, `task_assigned`, `task_reviewed`, `task_unclaimed`, `claim_expired`, `goal_completed`, `after_goal_failed`, `board_access_changed`, `target_status_changed`, `weekly_digest`, `comment_added` and `mentioned`. Nothing emits `comment_added` yet.
- **The emitter.** `Kanban.Notifications.Events` (`lib/kanban/notifications/events.ex:1`) turns lifecycle moments into notifications, for example `review_requested` at `:74` and `after_goal_failed` at `:205`.
- **One entry point.** Every event goes through `Kanban.Notifications.notify/3` (`lib/kanban/notifications.ex`, implemented in `lib/kanban/notifications/delivery.ex:91-101`).
  - It checks the plan (`check_board_plan`, `:180-185`).
  - In one transaction it resolves the recipients (`Recipients.resolve/4`, `recipients.ex:29`), inserts a row for each, and enqueues the email jobs (`enqueue_emails!`, `:129-140`).
  - After the commit it broadcasts on `"user:<id>:notifications"` (`topic/1`, `notifications/broadcaster.ex:18-20`; `broadcast_created`, `delivery.ex:151-157`).
- **Two channels today, with no channel abstraction.**
  - **In app:** the bell (`lib/kanban_web/components/notification_bell.ex:19`) and `/notifications`.
  - **Email:** `Kanban.Notifications.EmailWorker` on the Oban `:notifications` queue (`lib/kanban/notifications/email_worker.ex:36-39`). It checks the plan again when it runs (`check_plan`, `:126-133`): the user always, and the board when the notification has one.
  - **The weekly digest** is a separate Oban cron path. It doesn't go through `notify/3`.
- **Privacy is already right for a lock screen.** Titles carry only the task identifier and title, never agent free text (`events.ex:11-16`). The only stored free text is review notes and the unclaim reason, cut to 500 characters (`:63`, `:313-331`). `after_goal_failed` stores the exit code and duration, never the hook output (`:464-474`).
- **Preferences.** `notification_preferences` has `in_app` and `email` for each event type (`preference.ex:32-40`). A row exists only once a setting has been changed; defaults come from `default_preference/1` (`notifications/preferences.ex:59-72`). **There are no quiet hours, no snooze and no "only when it blocks" mode.**

### 3.2 Reviews

- **The web review.** `KanbanWeb.ReviewLive` at `/review` (`lib/kanban_web/router.ex:418`).
  - **Approve:** `handle_event("approve")` (`lib/kanban_web/live/review_live.ex:83-102`) calls `Kanban.Reviews.approve_review/3` (`lib/kanban/reviews.ex:234`).
  - **Request changes:** goes through `submit_request_changes` (`review_live.ex:115-144`) to `Reviews.request_changes_review/3` (`reviews.ex:254`). Notes are required (`:273-291`).
- **The shared path.** Both actions run `perform_review` → `commit_review!` (`reviews.ex:293-352`), which:
  - re-reads the pending review;
  - checks board write access (`:361`);
  - stamps `reviewed_at` and `reviewed_by_id` (`:374-383`).
- **What each outcome does.**
  - **Approve** then moves the task to Done (`lib/kanban/tasks/agent_workflow/review.ex:108-153`).
  - **Request changes** leaves it in the Review column (`reviews.ex:264-269`).
- **Pending reviews.** A pending review is a task with `needs_review` true, `review_status` nil or `:pending`, in a column named "Review" (`reviews.ex:167-176`).
- **Reviews write no audit event.** Neither `reviews.ex` nor `agent_workflow/review.ex` calls `Kanban.AuditLog`.
- **The API has no human verdict.** `review_status` and `review_notes` are refused on `PATCH /api/tasks/:id` (`lib/kanban_web/controllers/api/task_param_filter.ex:158`, `:195-198`). `mark_reviewed` (`router.ex:221`) is an agent call that only acts on a verdict a person has already recorded.
- **Review evidence on the task** (`lib/kanban/tasks/task.ex`):

  | Field | Line | What it holds |
  |---|---|---|
  | `completion_summary` | `:288` | the agent's summary |
  | `completion_notes` | `:296` | long-form notes, including exploratory-testing findings |
  | `review_report` | `:345` | the review as markdown |
  | `reviewer_result` | `:360` | the verdicts; required sections at `lib/kanban/tasks/completion_validation/review_contract.ex:53-71` |
  | `acceptance_criteria` | `:171` | a string |
  | `behaviour_test_matrix` | `:246` | the behaviour matrix |
  | `security_considerations` | `:262` | an array of strings |

  The security review's findings arrive inside `reviewer_result["security_considerations"]`.
- **Changed files and diffs.** `changed_files` is an array of `{path, diff, diff_url}` (`task.ex:354`). It's written only by `PUT /api/tasks/:id/changed_files` (`router.ex:220`). Each diff is capped at 500 lines (`lib/kanban/tasks/completion_validation/changed_files.ex:26`).
- **The web shows diffs** in `KanbanWeb.ReviewDiffPanel` (`lib/kanban_web/components/review_diff_panel.ex:107`), **with no syntax highlighting.** Lines are only classed by their first character (`:27-53`). **Makeup isn't a dependency** (nor is `ex_doc`).

### 3.3 Dependencies, claims and goals

- **Dependencies.** A task's `dependencies` is an array of identifiers (`task.ex:301`), with no join table. `Kanban.Tasks.Dependencies.get_dependent_tasks/1` (`lib/kanban/tasks/dependencies.ex:189-201`) finds a task's dependents. The agent API exposes them at `GET /api/tasks/:id/dependents` (`router.ex:225`). **Nothing counts or ranks by dependents today.**
- **Claims.**
  - A claim lasts 60 minutes, written inline at `lib/kanban/tasks/agent_workflow/claiming.ex:87`.
  - Nothing releases an expired claim: the claim queries just treat it as claimable again (`claiming.ex:109`, `lib/kanban/tasks/agent_queries.ex:131`).
  - `Kanban.Notifications.ClaimExpiryWorker` sends `claim_expired`.
- **Released tasks.** The unclaim reason is not stored on the task. It's logged, then copied into the notification body (`claiming.ex:244-262`, `events.ex:298-308`).
- **`after_goal` failures.** They're recorded by `Goals.record_after_goal_failure/2` (`lib/kanban/tasks/goals.ex:275-280`). Each attempt `{exit_code, output, duration_ms}` is kept on the goal (`task.ex:378-387`).
- **Empty Ready columns.** Nothing detects them.
  - `Kanban.Agents.Roster` derives each agent's status (`:working`, `:waiting` or `:idle`) from the columns its tasks are in (`lib/kanban/agents/roster.ex:148-157`).
  - **Idle** means the agent has no task in Doing or Review, not that Ready is empty.
- **Drafts.** There's no draft concept, and Phase 1 doesn't add one ([decision 6](#24-decisions-needed)). Backlog tasks can't be claimed only because the claim queries require a column named "Ready" (`agent_queries.ex:127`, `:203`).

### 3.4 Sign-in and access

- **The web sign-in.** `KanbanWeb.UserAuth` follows the `phx.gen.auth` layout (`lib/kanban_web/user_auth.ex:1`).
  - **Sudo mode** on the sudo-gated pages is a 10-minute window: `Accounts.sudo_mode?(user, -10)` (`:373`). The function's default window is 20 minutes (`lib/kanban/accounts.ex:169`).
  - **Two-factor sign-in** uses TOTP, in `Kanban.Accounts.TwoFactor` (`lib/kanban/accounts/two_factor.ex:1`).
  - **Company SSO** supports both OIDC and SAML (`lib/kanban/sso.ex:1-18`).
  - **An Organization can require two-factor.** `OrganizationTwoFactorGate` enforces it (`lib/kanban_web/user_auth/organization_two_factor_gate.ex:1`).
  - There are no idle-timeout or session-length policies.
- **API tokens are for agents.** `Kanban.ApiTokens.ApiToken` (`lib/kanban/api_tokens/api_token.ex:17-32`) is scoped to a user plus one board or one Organization workspace. It's authenticated by `KanbanWeb.Plugs.AuthenticateApiToken` (`lib/kanban_web/plugs/authenticate_api_token.ex:1`). **There is no person-level token.**
- **Plan checks.** `Kanban.Plans` makes every paid-or-free decision (`lib/kanban/plans.ex:1`).
  - `:notifications` is a paid feature (`:89-99`).
  - `check_user/3` (`:284`) and `check_board/3` (`:270`) return `{:error, {:plan_required, feature}}`.
  - Enforcement is behind `:plans_enforced` (`:129`).

### 3.5 Live updates, the API contract and the audit log

- **Sockets and channels.**
  - The endpoint declares only the LiveView socket (`lib/kanban_web/endpoint.ex:21-22`). **There is no `UserSocket` and no Phoenix Channel.**
  - `KanbanWeb.AgentsPresence` (`lib/kanban_web/channels/agents_presence.ex:1`) is a Presence on the topic `"agents"`.
- **PubSub topics** are inline strings: `"board:#{id}"` (`lib/kanban/tasks/broadcaster.ex:40`) and `"agents:#{id}"` (`:99`).
- **The OpenAPI contract.** `priv/openapi/stride-api.json` is OpenAPI 3.1.0. It's served at `/api/openapi.json` (`router.ex:208`). `test/kanban_web/controllers/api/open_api_contract_test.exs` keeps it in step with the router: every route documented, nothing extra, `bearerAuth` matching the pipeline.
- **The audit log.** `Kanban.AuditLog.event/2` (`lib/kanban/audit_log.ex:119-129`) does three things: it emits telemetry, writes a log line, and inserts an `audit_events` row (`lib/kanban/audit_log/audit_event.ex:40-54`). Keys that look like secrets are dropped (`audit_log.ex:98`).
- **Telemetry.** New events go through `Kanban.Telemetry.emit` (`lib/kanban/telemetry.ex:84-85`) and are declared in `Kanban.Telemetry.Catalog` ([`docs/telemetry.md`](../telemetry.md)).
- **Oban** is in place (`mix.exs:97`). **Pigeon isn't.**
- **Gettext** covers seven locales: de, en, es, fr, ja, pt and zh.

### 3.6 Metrics: Review wait reads as zero today

The measure that judges Phase 1 is how long tasks wait in Review. As written today, that metric comes out as zero for approved tasks:

- `fetch_review_wait_times` measures `reviewed_at - completed_at`, clamped with `GREATEST(0, ...)` (`lib/kanban/metrics.ex:419-442`, the clamp at `:432`).
- On a `needs_review` task, completion doesn't stamp `completed_at` (`lib/kanban/reviews.ex:12-14`).
- At approval, `persist_review_fields` stamps `reviewed_at` first (`reviews.ex:374-383`). `move_to_done` stamps `completed_at` afterwards (`lib/kanban/tasks/agent_workflow/review.ex:145`).

So `completed_at` is never earlier than `reviewed_at`, the difference is zero or negative, and the clamp makes the measured wait exactly 0. The real wait runs from `review_requested_at` (`task.ex:368`), which completion stamps, to `reviewed_at`. **This has to be fixed before Phase 1 starts, so there's a baseline to compare against** ([§20](#20-phased-delivery), task 0).

### 3.7 CI and packaging

- **CI.** `.github/workflows/elixir.yml` is the only workflow, and it has no `paths` filter (`:9-16`).
- **Docker.** `.dockerignore` doesn't mention `mobile/`. The Dockerfiles copy only named folders (`Dockerfile.production:49-81`), so the apps would be sent in the build context but would never land in the image.
- **`.gitignore`.** Its `package.json`, `package-lock.json` and `node_modules` entries aren't anchored (`:64-66`). They would also match inside `mobile/`.

---

## 4. At a glance

```text
 iPhone / iPad (SwiftUI)          Android phone / tablet (Compose)
 ───────────────────────          ────────────────────────────────
 StrideKit: API client,           core: API client, auth,
 auth, cache, channel, push       cache, channel, push
        │   ▲                              │   ▲
 HTTPS  │   │ WebSocket            HTTPS   │   │ WebSocket
        ▼   │                              ▼   │
 ┌────────────────────────── Phoenix (this repo) ──────────────────────────┐
 │ /oauth/*        sign-in for a device: PKCE, rotating refresh tokens     │
 │ /api/me/*       the person API: decisions, reviews, boards, tasks,      │
 │                 agents, targets, goals, capture, settings, devices      │
 │ /api/socket     UserSocket: me:inbox and me:agents channels             │
 │ Kanban.Decisions    builds and ranks Now                                │
 │ Kanban.Devices      devices, tokens, approval keys                      │
 │ Kanban.Push         a delivery channel in notify/3, Oban PushWorker     │
 │ Kanban.Reviews      approve and request changes (existing), plus audit  │
 └─────────────────────────────────────────────────────────────────────────┘
        │                              │
        ▼                              ▼
      APNs                            FCM
```

**The person API is separate from the agent API.**
- A device token works only on `/api/me/*` and `/api/socket`, plus the refresh token on `/oauth/token` and `/oauth/revoke`, where it's sent in the body ([§9.2](#92-two-kinds-of-token-never-mixed)).
- An agent's API token works only on the existing agent routes.
- A phone can never claim, complete or `mark_reviewed` a task ([§9.2](#92-two-kinds-of-token-never-mixed)).

---

## 5. Navigation and platform conventions

### 5.1 One navigation on both platforms

| Area | What it is |
|---|---|
| **Now** | The home screen: everything waiting on you, ranked by how much it holds up. It carries a badge with the count. |
| **Review** | The review queue, verdicts first. |
| **Boards** | One board, one column at a time; promote Backlog to Ready. |
| **Agents** | Who is on what, each goal's progress, and the status of targets, goals and tasks ([§6.16](#616-targets-status-at-a-glance)). |
| **New task** | Quick capture. On iOS it's a top-corner button; on Android it's an extended floating button. |
| **Settings** | Opened from the avatar on Now: notifications, this device, sign-out, and the links to the privacy policy and to deleting the account. |

The analysis proposed four tabs: Now, Agents, Boards and Me. The design puts **Review** in Me's place. Review is the screen Phase 1 is built around, so it gets one tap. Settings is used rarely, so it moved to the avatar. **This document follows the design.**

**Status lives in Agents,** behind a switch with three options, Agents, Targets and Goals, not in a fifth tab. The web shows targets on `/agents` (the delivery health band), and a fifth tab would crowd a phone's tab bar ([decision 13](#24-decisions-needed)).

**No current workspace.** The web keeps a current workspace in the session, `current_workspace_id`, switched by `POST /workspace/switch` (`lib/kanban/workspaces/current.ex:1-23`, `router.ex:505`). A device's scope has none: `Scope.for_user` leaves `workspace` nil (`lib/kanban/accounts/scope.ex:74-76`). Visibility doesn't depend on it anyway, because board access goes through `Policy.accessible_board_ids/1` across every workspace (`lib/kanban/workspaces/policy.ex:174`). So the app follows one rule:
- every list spans all the boards the person can see: Now, Boards, Agents, Targets and Goals;
- each row that comes from a board names it;
- the board picker groups boards by workspace: one group per Organization workspace, then Personal, then other boards shared with the person. `/boards` also loads every accessible board (`Boards.list_boards_with_metrics/1`), then splits them into the current workspace, Personal and the rest (`current.ex:96-122`). The app has no current workspace, so it gives each workspace its own group.

### 5.2 iOS and iPadOS conventions

- Large titles.
- A tab bar with Now, Review, Boards and Agents.
- New task and Settings in the top corner.
- Sheets with a grabber.
- Face ID or Touch ID for Approve.
- A WidgetKit widget.

These come from the canvas's iOS notes.

### 5.3 Android conventions (Material 3)

- A top app bar.
- A navigation bar with a pill indicator.
- An extended floating button for New task.
- Filter chips.
- Sheets with 28 dp corners.
- `BiometricPrompt` for Approve.
- A Glance widget.

**Stride's own colours, not Material You.** The app uses Stride's colours from the generated tokens, not the wallpaper-based dynamic colour, so it looks like Stride on both platforms.

### 5.4 Tablets

Tablets get the same app with a split layout: navigation, then the review queue, then the selected task's spec beside its diff.
- **iPad** uses a sidebar (`NavigationSplitView`).
- **Android** uses `NavigationSuiteScaffold` (a rail at this width) with `ListDetailPaneScaffold`.

The layout switches on the available width, not the device, so an iPad in narrow split view gets the phone layout. The phone size limit doesn't apply on a tablet ([§6.15](#615-tablet-review-workspace)).

**Status on a tablet.** The sidebar's Agents entry opens status as a list and a detail:
- the list column holds Agents, Targets or Goals, picked with the same switch as on a phone;
- the detail column holds the Target ([§6.17](#617-target-goal-status)) or the Goal ([§6.18](#618-goal-task-status)) picked in the list;
- a task opens over the detail column, as a sheet on iPad and a pane on Android.

---

## 6. Screens

Each section gives the screen's job, what it shows, its actions and states, and the endpoint behind it. Names in quotes are the design's copy. They're English source strings, translated into all seven locales ([§17](#17-translations-accessibility-and-dark-mode)).

### 6.1 Sign in

- **Shows:**
  - the Stride logo and the line "Your agents do the work. Stride tells you when one of them is waiting on you";
  - three points: review verdicts first and approve with Face ID (on Android, "your fingerprint or face"); unblock released tasks, expired claims and failed goal hooks; keep Ready full.
- **Action:** **Sign in** opens a secure browser window: `ASWebAuthenticationSession` on iOS, a Custom Tab through AppAuth on Android.
  - The note under it says "Your company sign-in and two-step check work as they do on the web".
  - "New to Stride? Create an account on the web" opens the sign-up page in the system browser. The app creates no accounts.
- **Behind it:** the OAuth flow in [§7.1](#71-sign-in-for-a-device).
- **States:**
  - **Cancelled:** the user is back on the screen, with no error.
  - **Network error:** "Couldn't reach Stride. Check your connection and try again."
  - **No Organization plan:** a panel saying the app is part of the Organization plan, with a link to the pricing page ([§10](#10-plans-and-access)).

### 6.2 Turn on notifications

- **When:** shown once, right after the first sign-in, before the system permission prompt.
- **Shows:**
  - three sample notifications: "W2701 is ready for review now · Holds up 3 tasks", "Codex's claim on W2702 expired" and "G509 goal hook failed";
  - the promise: "Stride only sends a notification when something holds up your agents. Each one opens the app. Nothing is approved from a notification."
- **Choices** ([§7.9](#79-notification-settings-for-push)):
  - **"Decisions only"** (Recommended): the four decision events, which are reviews, released tasks, expired claims and failed goal hooks.
  - **"Every event"**: those four, plus a recorded review, a finished goal, a target's status change, a mention and a waiting agent, and from 1.1 a followed agent's failed hook and a followed agent gone silent. The iPhone prompt names all eleven switches when a choice is tapped, since a mode alone leaves those last two as they were ([§7.9](#79-notification-settings-for-push)).
  - **Quiet hours:** 22:00 to 07:00 by default, in your time zone. It starts as this device's zone and can be changed in Settings.
- **Actions:**
  - **Turn on notifications** asks for the system permission: iOS authorization; on Android 13 and later, `POST_NOTIFICATIONS`. It then registers the push token ([§7.8](#78-push-delivery)).
  - **Not now** skips the prompt; it can be turned on later in Settings.

### 6.3 Now: the decisions inbox

- **Header:**
  - "Now" with the avatar, which opens Settings;
  - "5 waiting on you · 6 tasks held up";
  - "3 agents working".
- **Filter chips:** All, Reviews, Problems (released, expired and hook failed) and Ready.
- **Order:** "Sorted by how much each one holds up" ([§7.4](#74-decisions-api)).

| Card | Shows | Actions |
|---|---|---|
| **Review** | "holds up 3", age, identifier and title, agent avatar, "Claude · 6 files · +41 −6", verdict pills (Acceptance, Testing, Patterns, Security, the same four as the review tiles in §6.4) and the first failed verdict's note | **Open review** |
| **Claim expired** | "holds up 2", "Codex held it for 60 minutes with no update. It is back in Ready for another agent." | **Move to Backlog**, **Open on the web** |
| **Goal hook failed** | "holds up 1", the goal, "after_goal failed · exit 1 · 4s" | **View attempt** (exit code and duration; the output only once the web goal page shows it, [decision 9](#24-decisions-needed)), **Open on the web** |
| **Released by agent** | the agent's reason in quotes, from the `task_unclaimed` notification body | **Reply** (adds a comment), **Move to Backlog** |
| **Ready is empty** | "Ready is empty · Sales", "1 agent idle. 5 tasks in Backlog to choose from." | opens that board on Backlog |

- **Not in 1.0:** swipe to approve. Approval always goes through the review screen and a biometric check. Swiping to open a review is fine.
- **Live:** the list updates over the `me:inbox` channel ([§7.7](#77-live-updates)). A card leaves the list when its cause clears, for example when another reviewer approves the task or an agent claims the released task.
- **States:**
  - **Empty:** "Nothing is waiting on you. Your agents have what they need."
  - **Loading:** skeleton cards.
  - **Offline:** a banner, "Offline · showing what you had at 14:02", with the actions disabled ([§11](#11-offline-and-caching)).

### 6.4 Review: verdicts first

**What the screen shows, in order:**

1. **The header:** identifier and title, the priority dot, "holds up W2702, W2703, W2710", the agent and the time it took, and the goal.
2. **"What the agent says it did":** `completion_summary`.
3. **"Reviewer verdicts":** "3 of 4 passed", with one tile each for the fixed four: Acceptance (4/4), Testing, Patterns and Security. Here Patterns failed. A failed tile shows its note, for example "The member query is written in OrgLive.Show. Project rule: queries belong in the context module." Now's pills (§6.3) use the same four.
4. **"Tests and checks":** below the tiles, the `pitfalls` verdict and the `project_checks` result ("All passed").
5. **"Security review":** the detail behind the Security tile, from the `security_considerations` section ("No findings", or the count by severity).
6. **"Exploratory testing":** the findings count ("1 low finding").
7. **"Files · 6 · Flagged first":** flagged files first, each with `+`/`−` counts. A row opens the diff (§6.5).
8. **Bottom bar:** **Request changes** and **Approve** (with the Face ID or fingerprint glyph).

**States:**

| State | What happens |
|---|---|
| **Approving** | the biometric prompt (§6.6) |
| **Approved** | "Approved. W2702, W2703 and W2710 can start." with **Next**, which opens the next review |
| **Requesting changes** | the sheet (§6.7) |
| **Changes sent** | "Changes requested. W2701 is waiting for Claude to pick up the changes." with **Next** |
| **Large change** | Approve is replaced by "Approve on tablet or web" (§6.8) |
| **Already decided** | "Sam approved this 2 minutes ago." The card leaves the queue (an HTTP 409 from the server) |
| **Resubmitted** | "Claude sent a new version. Reload to review it." (409, `review_requested_at` changed) |

**About the "Changes sent" copy.** Request changes leaves the task in the Review column today (§3.2), and the agent moves it when it calls `mark_reviewed`. So the copy has to match what the server actually reports. It reads "is waiting for Claude to pick up the changes" ([decision 10](#24-decisions-needed), decided). Changing where the task goes is a separate workflow decision.

**Behind it:**
- `GET /api/me/reviews/:task_id` for the screen ([§7.5](#75-review-api));
- `POST .../approve` and `POST .../request_changes` for the actions.

**Exploratory findings.** These come from `completion_notes` today, which is free text. The count shown is the number of findings the structured exploratory block reports, when there is one. Otherwise the row says "See notes on the web". The free text isn't parsed on the phone.

### 6.5 Flagged file

- **Header:** the file name, "1 of 6", "flagged", "+11 −2", the language, and the full path.
- **The diff:**
  - read-only and unified, with line numbers;
  - syntax-highlighted by the server ([§7.6](#76-large-change-guard-and-highlighted-diffs));
  - long lines wrap.
- **The reviewer's note** sits inline at the line it names, for example "Patterns reviewer: this query belongs in the Organizations context, not the LiveView", when the issue carries a file and line ([§7.5](#75-review-api)).
- **Footer:** "Highlighted on the server. Long lines wrap. Notes on a single line come later; for now, put them in Request changes."
- **Actions:**
  - **Back to verdicts**;
  - **Next file**, or a swipe between files;
  - with a keyboard, F.

### 6.6 Approve with Face ID or BiometricPrompt

- **On iOS:** the system Face ID sheet, with the reason "Approve W2701".
- **On Android:** `BiometricPrompt` with the title "Approve W2701" and the subtitle "Moves it to Done and lets 3 waiting tasks start". It accepts "Touch the fingerprint sensor" or a face, with **Use PIN** and **Cancel**. Android 9 and 10 offer no PIN, since the approval key there takes only a biometric (W2829).

**Approval key: an Approve the server can verify.**

- **The key.** At sign-in, the app creates an approval key in the Secure Enclave (iOS) or the Android Keystore. The key is non-exportable, P-256, and needs user authentication for each use. The server stores its public key on the device row.
- **Approve:**
  1. The app asks for a one-time challenge.
  2. It unlocks the key with a biometric (or, as a fallback, the passcode).
  3. It signs the challenge plus the task, `review_requested_at` and the decision.
  4. It sends the signature with the approval.
- **The server** checks the signature against the device's public key ([§7.5](#75-review-api)), and the audit entry records `approval_key: true`.

A biometric check on its own happens only in the app. A compromised app could skip it and the server would never know. The signature proves that the device's protected key was unlocked for this exact approval. Phase 1 uses the approval key ([decision 4](#24-decisions-needed), decided).

### 6.7 Request changes

- **What it is:** a sheet titled "Request changes", with **Cancel** and **Send**.
- **The field:**
  - "What needs to change" is required, as on the web (`reviews.ex:273-291`);
  - the keyboard's microphone is the dictation path, with no extra code;
  - the placeholder says "Dictate with the keyboard's microphone".
- **"Add the Patterns finding"** (one chip per failed verdict) inserts that verdict's note into the text, so the agent sees the finding it has to fix.
- **Send** calls `POST /api/me/reviews/:task_id/request_changes`. It needs no biometric: requesting changes only returns work to the agent.

### 6.8 Large change: not on a phone

- **The banner** sits above the verdicts: "Too large to approve on a phone. 14 files and 652 changed lines; a phone can approve up to 10 files or 500 lines. Approve it on a tablet or on the web. You can still request changes here."
- **The button.** Approve becomes **Approve on tablet or web**. It opens the review on the web in the system browser, at `/review` with that task selected.
- **The server decides.** The app reads `approvable_here` and the reason from the review response. It doesn't compute the limit itself, and the server refuses a phone approval above the limit even when an app asks ([§7.5](#75-review-api)).

### 6.9 Boards: promote to Ready

- **Header:**
  - the board name;
  - "1 agent idle · Ready is empty";
  - a board picker for every board the user can see, grouped by workspace ([§5.1](#51-one-navigation-on-both-platforms)).
- **Column chips:** "Backlog 5", "Ready 0", "Doing 1" and "Review 1". Done is behind "Done", read-only.
- **Backlog cards:**
  - identifier and title, the priority dot and the first label;
  - "3 criteria · 2 files · 2 security notes", which reads "0 criteria · 0 files" for a captured task.
  - Tapping the checkbox selects the card; tapping the card opens the read-only task (title, description, acceptance criteria, key files, security considerations and comments).
- **Choose what agents can pick up:**
  - **"Review them before Done"** is a switch that sets `needs_review` on the selected tasks.
  - **"Move 3 to Ready"** promotes them.
- **Captured tasks** can be selected and promoted like any other task. There's no draft flag to block them ([decision 6](#24-decisions-needed)), so the person promoting decides whether a task is ready.
- **Behind it:** `GET /api/me/boards`, `GET /api/me/boards/:id/columns/:name` and `POST /api/me/boards/:id/promote`.

### 6.10 Agents: goal progress

- **"Working now · 3 of 4 busy":** one row per agent, from `Kanban.Agents.Roster`. Each row shows the avatar, the name, the current task and a status chip:
  - **Review** ("W2701 waiting for your review");
  - **Doing** ("W2711 implementing · 22 min");
  - **Idle** ("Idle · Sales has nothing in Ready");
  - **Stuck**: holding a Doing or Review task with no activity for 60 minutes (`roster.ex:35-38`).
- **"Goals · 3 open":** the open goals that have an agent on them now. The full list of goals, with or without an agent, is the Goals side of the switch ([§6.19](#619-goals-every-goal)). Each goal shows its progress ("4/9"), what's waiting on you, what's in progress, and "Hook failed" when its last `after_goal` attempt failed.
- **Switch at the top:** Agents | Targets | Goals. Targets opens [§6.16](#616-targets-status-at-a-glance), and Goals opens [§6.19](#619-goals-every-goal). Tapping a goal here opens the goal's task status ([§6.18](#618-goal-task-status)).
- **Live:** `me:agents` ([§7.7](#77-live-updates)).
- **Gap: the hook chip.** The design shows "running checks · after_doing". The roster doesn't know which hook an agent is running: it derives status from columns. **1.0 shows the column and time on task**, and the hook chip waits until the server records the running hook. It comes in 1.1 with the live agent view ([§21.1](#211-the-live-agent-view-in-the-apps-11)).

### 6.11 New task (Capture)

- **The form:**
  - the board ("Sales");
  - the type, a segmented control with Work and Defect;
  - "Title";
  - "One sentence about it", with dictation.
- **Save** creates the task in that board's Backlog with `created_via: "mobile"`.
- **The confirmation:** "Saved in Sales Backlog. Add acceptance criteria and key files on the web before you move it to Ready."
- **Behind it:** `POST /api/me/tasks`.

### 6.12 Settings

- **Account:** "Sam Rivera · Northwind · Organization plan".
- **Notify me:** "Decisions only" (Recommended) or "Every event". The mode sets the switches below to its defaults; each switch can then be changed ([§7.9](#79-notification-settings-for-push)).
- **Events:** a switch for each event, in two groups, with the one-line explanations from the design. 1.0 has nine; the iPhone app has eleven from 1.1 (W3454), and Android gets its two in W3472:
  - **Decisions:** Review requested, Task released, Claim expired and Goal hook failed;
  - **Updates:** Review recorded, Goal completed, Target status changed, Mentioned and Agent waiting, and from 1.1 Hook failed and Agent silent.
- **Quiet hours:** a switch, a time range and the time zone they follow, `user_push_settings.time_zone`. It starts as the first device's zone; changing the phone's zone doesn't move it.
- **The system setting for sounds:** "Sounds and banners in iOS Settings", or on Android "Sound and vibration for each event in Android settings", which opens the app's notification settings.
- **This device:** "iPhone 15" or "Pixel 8", and **Sign out of this device**, which revokes the device on the server and wipes the cache.
- **Your account:** links to the privacy policy and to deleting the account on the web, on Android from 1.0 and on the iPhone and iPad from 1.1 (W3456).
- **Language and theme:** "Language and light or dark follow your iOS settings" (Android on Android).
- **A link to manage other devices** opens the web settings page.
- **Behind it:**
  - `GET/PUT /api/me/notification_settings` ([§7.9](#79-notification-settings-for-push));
  - `DELETE /api/me/devices/current`.

### 6.13 Push notifications and the widget

- **The notification:**
  - title "W2701 is ready for review";
  - body "Add seat count to org admin page. Tests pass, 1 pattern finding. Holds up 3 tasks.";
  - one action, **Open review**. From 1.1 there is a second, **Request changes**, with a text field ([the 1.1 plan, §2.4](NATIVE-MOBILE-APPS-1.1-PLAN.md#24-request-changes-from-the-notification)).
- **Every notification opens the app,** and in 1.0 that is all it does. "There is no Approve on a notification: approving needs the review screen and Face ID." That stays so in 1.1: only a request for changes can be sent from the notification of a review.
  - The push names the submission it is about in `review_requested_at`, stored on the notification when it is made. The app sends it with the notes, and the server answers 409 `resubmitted` when the task was submitted again since ([§7.5](#75-review-api)).
  - A push without that value, from a notification made before the server stored it, offers no reply and opens the review.
  - On iOS (W3455) the phone must be unlocked to send, and the note goes out in the background, only under the sign-in the push arrived under. A note that was not sent is kept on the device, readable only after the first unlock, out of backups, until it is sent, used or the person signs out; a notice says why, without the note, and opens Request changes with it filled in ([iOS Push Registration](../ios-push-registration.md#replying-to-a-review)). Android's is W3474.
  - On iOS each event type has its own notification category.
  - On Android each event type has its own notification channel, so it can be muted in system settings. The quiet-hours summary has one too, and so does any event the app does not know.
- **The body's facts come from structured fields only:** verdict counts, the holds-up count and the identifier and title ([§9.4](#94-what-a-notification-and-the-widget-may-show)).
- **Where a tap goes** is set per event in [§6.20](#620-routes-where-a-tap-opens).
- **The widget:**

  | Size | Shows |
  |---|---|
  | Small | "5 waiting on you · 1 review · 3 problems" |
  | Medium | the top three decisions by identifier and kind, for example "W2701 Review · holds up 3" |

  Tapping the small widget opens Now. Tapping a row of the medium widget opens that decision ([§6.20](#620-routes-where-a-tap-opens)).

### 6.14 Dark theme

- **Both themes on every screen,** following the system setting.
- **Colours come from the generated tokens,** which come from the `.stride-screen` tokens in `assets/css/app.css`. The same contrast rules apply as on the web ([`docs/dark-mode-contract.md`](../dark-mode-contract.md)): text at least 4.5:1, form-control borders at least 3:1.
- **Snapshot tests** cover each screen in both themes ([§19](#19-testing-strategy)).

### 6.15 Tablet review workspace

```text
┌────────────┬─────────────────────────┬──────────────────────────────────────────┐
│ Now      5 │ Review · 3 waiting      │ W2701 Review · holds up W2702, W2703, W2710│
│ Review   3 │ ● W2701  2m  holds up 3 │ Add seat count to org admin page          │
│ Boards     │   Acc Tst Pat✗ Sec      │ [Request changes  R]  [Approve  A]        │
│  Sales     │ ● W2705  40m  14 files  │ ┌ spec ────────────┐ ┌ diff ─────────────┐ │
│  Platform  │   Approve here, not on  │ │ summary          │ │ show.ex  1 of 6   │ │
│ Agents   4 │   a phone               │ │ criteria 4 of 4  │ │ 15 seat_count =   │ │
│            │ ○ W2699  2h   3 files   │ │ verdicts 3 of 4  │ │ 16   from(m in …) │ │
│ Settings   │                         │ │ checks, security │ │ ▸ reviewer note   │ │
│            │                         │ └──────────────────┘ └───────────────────┘ │
│            │                         │ J K next and previous · F next file        │
│            │                         │ A approve · R request changes              │
└────────────┴─────────────────────────┴──────────────────────────────────────────┘
```

- **The spec stays pinned beside the diff:** the summary, each acceptance criterion as a line, the verdicts, the checks and the security review. Each change can then be checked against what was asked.
- **The phone limit doesn't apply.** W2705 (14 files) can be approved here. Approve still asks for the biometric, and the device class on the approval is `tablet`.
- **Keyboard shortcuts** on both platforms, shown in the footer and in the iPad's ⌘ menu:
  - J and K for the next and previous task;
  - F for the next file;
  - A to approve;
  - R to request changes.
- **Portrait.** The sidebar folds away; in landscape all three columns show.
- **Status.** The sidebar's Agents entry uses the same three columns for status: Agents, Targets or Goals in the list column, the Target or Goal in the detail column, and a task opened over the detail ([§5.4](#54-tablets)).

### 6.16 Targets: status at a glance

- **Reached from** the Targets side of the switch at the top of Agents (§6.10).
- **Header:** "Targets · 2 at risk", with a count for each status, as the web's delivery health band shows them: On-track, At-risk, Missed and Complete (`lib/kanban_web/components/delivery_health_band.ex:172-175`).
- **Which targets.** The same targets as the web: every active target with at least one member goal on a board the person can see (`Targets.list_targets/1`, `lib/kanban/targets/queries.ex:60`). Ownership doesn't limit the list. Archived targets stay on the web.
- **One row per target**, in the web's order, soonest target date first:
  - the name and the status pill;
  - the target date;
  - task progress across its goals, "6 of 20 tasks · 5 goals". The task counts are `completed` and `total` from the target's summary, which count child tasks, not goals (`lib/kanban/targets/progress.ex:351-359`). The goal count is the number of member goals;
  - the estimated completion date, when there is one.
- **Tapping a row** opens the target ([§6.17](#617-target-goal-status)) when the row's `can_open` is true: for its owner and, read only, for anyone who can reach the board of every member goal, archived goals included, as the web's target page opens it (`Targets.get_viewable_target/2`, W2961; the API followed in W2975).
  - **Rows that open** have a chevron.
  - **Other rows** have no chevron, and a line under the row that points to Goals. Those goals can still be reached from the Goals list ([§6.19](#619-goals-every-goal)).
- **The status is the web's, never the app's.** The list reads `Kanban.Targets.DeliveryRollup.build/2` (`lib/kanban/targets/delivery_rollup.ex:147-161`), the same call behind the web's delivery health band and risk explanation on `/agents` (`lib/kanban_web/live/agents_live/data_loader.ex:63`). It's built with `timezone:` set to the device's time zone from `PUT /api/me/devices/current`, as `/agents` passes the browser's. `Kanban.Targets.Status` derives the status at read time against that local time, so the badge agrees with the web's pages (D123, D212). The app never computes a status.
- **Behind it:** `GET /api/me/targets` ([§7.10](#710-boards-tasks-agents-and-capture)).

### 6.17 Target: goal status

- **Who opens it** follows the web ([§6.16](#616-targets-status-at-a-glance)). It was owner-only until W2975; it now opens for the owner and, read only, for anyone who can reach the board of every member goal, archived goals included (`Targets.get_viewable_target/2`). A viewer gets `owner` false and no owner action; editing, archiving and goal assignment stay owner-only. The endpoint answers 404, never 403, to anyone else, as `/targets/:id` shows its not-found page (`lib/kanban_web/live/target_live/show.ex`).
- **Header:** the name, the status pill, the target date and the estimated completion.
- **Why it's at risk.** A box appears only when the target is at risk and there's a reason to give: stalled goals, or an estimate that has slipped past the target date (`lib/kanban_web/components/target_risk_explainer.ex:270-287`). It uses the web's words:
  - a slipped estimate gives the estimate and the target date (`:139-141`);
  - each stalled goal is named with the agents stalling it, each marked Stuck or Dormant (`:147`, `:226-248`).

  The data is the target's `stalled_details` and `estimated_completion_date` from `DeliveryRollup.build/2` (`delivery_rollup.ex:200-214`). The web shows this explanation only on `/agents`; `/targets/:id` gives no reason. The web's Reassign and Reprioritize buttons stay on the web.
- **A missed target** shows its date and the estimate only, with no box. An on-track or complete target has no box either.
- **Progress:** "6 of 20 tasks" across the target's goals, from `Targets.get_target_progress/3` (`targets.ex:566-577`), as on `/targets/:id`.
- **One row per member goal:** the identifier and title, its board, its progress ("4/9" tasks), what's waiting on you, and "Hook failed" when its last `after_goal` attempt failed. The app draws it like the Agents goal rows (§6.10). The data is new, though: the web's `TargetGoalRow` shows the identifier, title, progress and owner only (`lib/kanban_web/components/target_goal_row.ex:1-18`), so the board, "waiting on you" and "Hook failed" are added fields ([§7.10](#710-boards-tasks-agents-and-capture)).
- **Tapping a goal** opens its task status ([§6.18](#618-goal-task-status)).
- **From a push:** tapping a `target_status_changed` notification opens this screen. That event goes only to the target's owner (`lib/kanban/notifications/events.ex:156-166`), who can always open it ([§6.20](#620-routes-where-a-tap-opens)).
- **On the web only:** editing the target, assigning goals and archiving. The screen links to the web page.
- **Behind it:** `GET /api/me/targets/:id`.

### 6.18 Goal: task status

- **Reached from** a goal on a target (§6.17), on the goals list ([§6.19](#619-goals-every-goal)) or on Agents (§6.10). All three open this one screen.
- **Header:** the identifier and title, the board, the progress and the agents who worked on it, as on `/boards/:id/goals/:goal_id`.
- **The header's counts are the target's counts.** Target progress credits archived done work and drops archived unfinished work (D124, `lib/kanban/targets/progress.ex:40-50`, `:476-481`). The task list leaves archived tasks out, as the web goal page does (`list_children_for_goal/2`, `lib/kanban/tasks/queries.ex:399`). So "4/9" on this screen matches the same goal's row on the Target, even when some of its done work is archived.
- **Tasks grouped by status,** in the web's order: Backlog, Ready, Doing, Review and Done (`lib/kanban_web/live/goal_live/show.ex:30`). Each row shows the identifier, the title, the agent on it and the time in its column. The time in column is a new field ([§7.10](#710-boards-tasks-agents-and-capture)).
- **Archived work.** When some of the goal's done tasks are archived, the Done section ends with a line, "2 archived". The archived tasks themselves stay on the web.
- **Tapping a task** opens the read-only task (§6.9). A task in Review opens its review (§6.4) instead, but only when it's a pending review the viewer can review. A task in Review with `needs_review` false, or one the viewer can't review, opens the read-only task.
- **Behind it:** `GET /api/me/goals/:id`.

### 6.19 Goals: every goal

- **Why it's here.** Not every goal belongs to a target, and Agents lists only the goals agents are working on now. Without this list, a goal with no target drops off the phone once agents leave it.
- **Reached from** the Goals side of the switch at the top of Agents (§6.10).
- **Filters:** Open (the default), Done and No target, each with its count.
- **One row per goal** on every board the person can see, across all their workspaces, as for targets ([§5.1](#51-one-navigation-on-both-platforms)). Newest first, each row labelled with its board:
  - the identifier, the title and its progress ("4/9"), or "Hook failed" when its last `after_goal` attempt failed;
  - the progress bar;
  - what's waiting on you, or what's in progress;
  - its board, and its target or "No target".
- **Tapping a goal** opens its task status ([§6.18](#618-goal-task-status)).
- **The web has no page like this.** Each board's goals strip shows that board's goals (`lib/kanban_web/live/board_live/goals.ex`). `/targets/:id` lists a target's goals, and `/agents` lists the goals agents are on. No page lists all of them. This list puts them together across boards.
- **Behind it:** `GET /api/me/goals`.

**What the four status screens share:**

- **Read-only.** Nothing on them changes a target, a goal or a task.
- **Pull to refresh.** 1.0 has no live channel for them. The Agents goal rows stay live through `me:agents`.
- **Cached for offline reading** ([§11](#11-offline-and-caching)).
- **The web's access rules.** Each endpoint calls the same context functions as the web page with the device's scope, so a person sees only the targets, goals and tasks the web shows them. A target's detail follows the web's viewer rule: its owner, or read only anyone who can reach the board of every member goal (W2975). The plan check of [§10](#10-plans-and-access) applies.
- **Accessible text.** A status pill reads its status in words ("At-risk"). A progress bar reads its counts, for example "4 of 9 done, 1 in review, 2 in progress" ([§17](#17-translations-accessibility-and-dark-mode)).

### 6.20 Routes: where a tap opens

One route table covers push taps, widget taps and web links that open the app. When a destination no longer applies (the review was decided, the card cleared), the app opens the next screen in the row.

**Push notifications,** one row per event that can push ([§7.9](#79-notification-settings-for-push)):

| Event | Group | Opens |
|---|---|---|
| `review_requested` | Decisions | the review (§6.4); if it's already decided, the read-only task with the "Already decided" state |
| `task_unclaimed` | Decisions | Now, on the "Released by agent" card; if the card has cleared, the read-only task |
| `claim_expired` | Decisions | Now, on the "Claim expired" card; if the card has cleared, the read-only task |
| `after_goal_failed` | Decisions | Now, on the "Goal hook failed" card; if a later attempt succeeded, the Goal (§6.18) |
| `task_reviewed` | Updates | the read-only task (§6.9) |
| `goal_completed` | Updates | the Goal (§6.18) |
| `target_status_changed` | Updates | the Target (§6.17), or the Goals list (§6.19) if you may not see it |
| `mentioned` | Updates | the read-only task, scrolled to its comments |
| `agent_waiting` | Updates | Agents (§6.10), as there is no screen for one agent |
| `agent_hook_failed`, `agent_silent` | Updates | Agents (§6.10); the 1.0 apps do not know them and open Now |
| the quiet-hours summary | — | Now |

**The widget:** the small widget opens Now. A row of the medium widget opens what that decision's push would open.

**Web links.** Universal links (iOS) and App Links (Android) open the app on the web's existing paths, the ones notifications already link to (`events.ex:237`, `:383`, `:403`):

| Web path | Opens in the app |
|---|---|
| `/review` | the Review queue |
| `/boards/:id/tasks/:task_id/edit` | the review, when it's a pending review the person can review; otherwise the read-only task |
| `/boards/:id/goals/:goal_id` | the Goal (§6.18) |
| `/targets/:id` | the Target for anyone who may view it (its owner, or a read-only viewer); the Targets list for anyone else |
| `/boards/:id` | Boards, on that board |
| `/agents` | Agents |
| any other path | stays in the system browser, on the web |

- **Falling back to the web.** A link to something the app can't show (an archived task, a board outside the plan, a page with no app screen) opens in the system browser.
- **The site files.** The server serves `/.well-known/apple-app-site-association` and `/.well-known/assetlinks.json`, listing only the paths above and the sign-in callback, `/oauth/callback` (§7.1, W2964), so other web pages never open the app.
- **Android 9 to 11.** Those releases cannot tell `/boards/:id` from `/boards/new` in a manifest, so a board, goal or target link stays in the browser there; the Review queue, Agents and a task open the app (W2856).

---

## 7. Backend changes

All of this lives in the Phoenix app and ships before the apps. Each item follows the existing patterns: contexts take `scope` first, there are no queries in controllers, and new telemetry is declared in the catalog.

### 7.1 Sign-in for a device

OAuth 2.0 for native apps (RFC 8252) with PKCE (RFC 7636). Stride is both the authorization server and the only client.

**Clients.** There are two fixed clients, `stride-ios` and `stride-android`, configured in code rather than in a table: Phase 1 has no third-party clients. Each accepts two redirect URIs: the claimed HTTPS callback `<server URL>/oauth/callback` and the legacy private-use scheme `com.stridelikeaboss.app:/oauth/callback`. The iOS app sends the HTTPS one from iOS 17.4 (W2965), and only that one from version 1.1, whose lowest version is 17.4 (W3457); the Android app sends it from its first release, through a verified App Link (W2966). The scheme stays for version 1.0 of the iOS app on iOS 17.0 to 17.3 and for an Android debug build signed in to a local server ([decision 16](#24-decisions-needed)).

**Authorize:** `GET /oauth/authorize`, in the `:browser` pipeline behind `:require_authenticated_user`.
- It runs in the system browser, so the person signs in exactly as on the web: password, SSO, two-factor, and the Organization's two-factor gate.
- It requires `code_challenge_method=S256`, a `state`, and `device_name` and `device_class` hints.
- **A confirmation page** says "Sign in to Stride on iPhone 15?" with **Allow** and **Cancel**. Without it, a link someone else sent could start a sign-in in a browser that's already signed in, and the code would go to an app that isn't the person's.
- **Allow** issues a one-time authorization code, valid for 60 seconds and stored hashed, and redirects to the app.

**Token:** `POST /oauth/token`, in a new `:oauth` API pipeline.

- **The `authorization_code` grant** takes the code, the `code_verifier`, the client id, and the device details: platform, model, OS version, app version, device class, locale, time zone and the approval public key ([§6.6](#66-approve-with-face-id-or-biometricprompt)). It:
  - creates the device;
  - returns an **access token** (opaque, 1 hour);
  - returns a **refresh token** (opaque, rotating, expiring after 30 days without use and 90 days after sign-in).
  - takes the approval public key as the uncompressed P-256 point, base64url with no padding (87 characters), and refuses any other curve or encoding.
- **The `refresh_token` grant** rotates the refresh token. **Reusing an old refresh token revokes the device** and records `:device_refresh_reuse_detected` in the audit log, because that's the sign of a stolen token.
- **Refresh is refused** when the user is disabled, the device is revoked, or the user no longer meets the Organization's two-factor requirement: their grace period is over, the same line the web sign-in draws. The app then returns to Sign in.
  - **The single sign-on exemption carries to the device** (decided 2026-11-19). The web exempts a session signed in through the member's own Organization's single sign-on from that Organization's requirement. When **Allow** is pressed in such a session, the authorization code records the Organization (`sso_organization_id`) and the device takes it at the exchange. Each refresh is exempt only while that Organization is still the member's own, read again at the refresh, as the web gate reads the session's mark on every request (`Kanban.Devices.SsoExemption`). A device allowed from a password sign-in keeps the plain rule.

The request and error reference for both endpoints is [POST /oauth/token](../api/post_oauth_token.md).

**Revoke:** `POST /oauth/revoke` revokes the device's tokens. It takes the refresh token in the body, as RFC 7009 describes, with no bearer header ([§7.11](#711-the-openapi-contract)). Sign out of this device calls it.

**The person-API pipeline.** A new plug, `KanbanWeb.Plugs.AuthenticateDeviceToken`, reads `Authorization: Bearer`, looks the token up by its hash, and builds the same `Scope` the web uses (`Scope.for_user`). It also adds `current_device`. Every `/api/me/*` route then calls the same scope-first context functions as the LiveViews.

**Who sees devices, and where:**
- **People** see their devices on `/users/settings`: name, platform, app version, last seen, and **Revoke**.
- **Org-admins** see members' devices on the Organization members page, and can revoke one or all of a member's devices.
- Every sign-in and revoke writes an audit event ([§9.5](#95-audit-log)).

### 7.2 App version and minimum version

- **The version header.** Every request carries `X-Stride-App: ios/1.0.0 (42)` or `android/1.0.0 (42)`.
- **The minimum.** A plug compares the header with `config :kanban, :mobile_min_versions` (runtime config). Below the minimum it answers `426 Upgrade Required` with `{"error": "app_update_required", "store_url": ...}`, and the app shows a full-screen "Update Stride" with a store link.
- **The contract.** The `/api/me` API only adds fields; it never removes or renames one while a supported app version reads it. A breaking change gets a new path and a new minimum version.

### 7.3 `GET /api/me`

Returns:
- the user's display name and avatar initials;
- their Organization and its workspaces, which the board picker groups by. There's no current workspace ([§5.1](#51-one-navigation-on-both-platforms));
- the plan status (`app_unlocked`);
- the minimum app versions;
- the guard limits (`phone_max_files: 10`, `phone_max_lines: 500`; since 1.1 the Organization's own, with `tablet_max_files` and `tablet_max_lines`);
- the device record.

The app calls it at launch and after every sign-in.

### 7.4 Decisions API

`GET /api/me/decisions` is built by a new `Kanban.Decisions` context (`build(scope)`). It's the one query behind Now, the badge, the widget and the inbox channel.

**Sources:**

| Kind | Source | Clears when |
|---|---|---|
| `review` | pending reviews the person can approve, using the same query and access check as `/review` (`reviews.ex:167-176`, `:361`) | the review is decided, or the task leaves Review |
| `released` | the person's unread or unresolved `task_unclaimed` notifications; the reason comes from the notification body | the task is claimed again (any claim after the notification, kept in `task_claims`, even one that later expires or is released without a new notification), moved, or the card is acted on |
| `claim_expired` | the person's `claim_expired` notifications whose task is still unclaimed | the task is claimed, moved, or completed |
| `hook_failed` | goals on the person's boards whose last `after_goal` attempt failed (`task.ex:381-387`) | a later attempt succeeds |
| `ready_empty` | boards the person can write to with no Ready tasks, at least one Backlog task, and an agent that worked on the board in the last 24 hours and is idle now (`roster.ex:148-157`) | a task reaches Ready, or no agent is idle |

**Holds up:** the number of unfinished, unarchived tasks that depend, directly or through a chain, on the decision's task or goal. A goal counts as held up when its own `after_goal` failed.
- The count follows `dependencies` (`dependencies.ex:189-201`) to a depth of 5, capped at 50.
- It's computed in one query per board, using a recursive CTE over identifiers.
- `ready_empty` has no holds-up count. It carries the number of idle agents.

**Order:** by holds up, highest first, then by waiting time, oldest first. `ready_empty` cards come after every other card, because they invite a choice rather than unblock a specific task.

**Response, for each item:**
- `id`, a stable string such as `"review:task:4812"`;
- `kind`;
- `holds_up`, plus the identifiers of up to 5 of the held tasks;
- `since`;
- the task or goal summary: identifier, title, priority, agent and board;
- the kind's fields: verdict pills and the first failed note for a review, the reason for a release, the exit code for a hook;
- `actions`, the list of actions the server allows this person to take;
- `web_url`.

Plus a summary: `waiting`, `held_up` and `agents_working`.

**Size and cost.** At most 100 items. Pending reviews and notifications are already indexed by board and user; the `ready_empty` check is two counts per board.

### 7.5 Review API

**Reading:**

- **`GET /api/me/reviews`** is the review queue: the same items as the `review` decisions, in the same order.
- **`GET /api/me/reviews/:task_id`** returns everything §6.4 shows:
  - the summary;
  - the verdict sections, with each one's status and note;
  - the acceptance criteria;
  - the security considerations;
  - the exploratory count;
  - the behaviour matrix;
  - the file list: path, additions, deletions, `flagged`, the flag reason, and whether the diff was cut at the cap;
  - the size: files and changed lines;
  - `approvable_here` with a reason;
  - `review_requested_at`;
  - `holds_up`.
- **`GET /api/me/reviews/:task_id/files/:index`** returns one file's highlighted diff ([§7.6](#76-large-change-guard-and-highlighted-diffs)).

**Flagged files and inline notes.** A file is flagged when:
- a `reviewer_result` issue names its path, or
- the security section names it.

An issue with a line number is anchored to that line in the diff.

The issue entries' file and line fields must be checked against `review_contract.ex` when this is built. If the issue schema has no file field, add an optional `file` and `line` to it, and have the reviewer agent's prompt fill them. Without them, files are listed in diff order and the note shows only on the verdict tile.

**Acting:**

- **`POST /api/me/reviews/:task_id/approval_challenge`** returns a single-use nonce, valid for 2 minutes, bound to the device, the task and `review_requested_at`.
  It is also bound to what the review screen showed, through a fingerprint of the task stored with the nonce. The fingerprint covers the task fields the screen shows (title, priority, time spent, and the task's own acceptance criteria and security considerations), the task's description, and the submission's completion fields (the summary, notes, files, review report and reviewer result). It also covers the status of each section verdict the screen shows, since a verdict can change when a field the screen doesn't show is edited. The review detail returns the fingerprint as `review_fingerprint`, and the challenge request must send it back: a missing or malformed value is `400`, and one that differs from the task's when the challenge is asked for is `409 edited`, so the app reloads the review. That binds the nonce to what the screen rendered, not to the task as it stands when the challenge is issued. An edit to any of them after the challenge refuses the approval as `invalid` at check 5, and the app fetches a fresh challenge. Fields that change on unrelated writes, such as `updated_at` and `position`, are left out, so they never void a challenge ([decision 17](#24-decisions-needed)).
- **`POST /api/me/reviews/:task_id/approve`** takes `review_requested_at`, the nonce and the signature. The server checks, in order:
  1. the person can review the task: the existing `authorize_review_write`;
  2. the review is still pending, and its `review_requested_at` matches. Otherwise it answers 409 with `already_decided` or `resubmitted`, and the current state;
  3. the plan: `app_unlocked`;
  4. the large-change guard, for the device class ([§7.6](#76-large-change-guard-and-highlighted-diffs)). A phone above the limit gets `422 too_large_for_phone`, and so does a tablet above a limit its Organization set (1.1);
  5. the signature, against the device's approval public key, with the nonce not yet used and the task's fingerprint unchanged since the challenge.

  Then it calls `Reviews.approve_review/3` unchanged and writes the audit event ([§9.5](#95-audit-log)).
- **`POST /api/me/reviews/:task_id/request_changes`** takes `review_requested_at` and `notes` (required). It runs the same checks 1–3, then calls `Reviews.request_changes_review/3` and writes the audit event.
- **Under the lock.** Both actions run checks 1–3 again inside the transaction that records the decision, under the task's row lock, and check that the device isn't revoked. The plan is read from the database there, not from the membership the request was admitted with, so a downgrade committed between the first checks and the lock refuses the decision with the same `plan_required` answer ([decision 20](#24-decisions-needed)).
- **Idempotency.** Both actions take an `Idempotency-Key` header. A retried request with the same key returns the first result instead of a 409, so a dropped response on a train doesn't look like a conflict. The first result is kept in `device_nonces` for 24 hours ([§8](#8-database-changes)). The key is bound to the request it was sent with: an approval's `review_requested_at` and a SHA-256 hash of its signature, and a request for changes' `review_requested_at` and notes. The same key with another request runs as a new request, so an approval resent with other signature bytes, or none, is refused rather than answered with the first 200. A replay answers the first result as it was, without checking that the review is still current ([§24](#24-decisions-needed), decision 18).

### 7.6 Large-change guard and highlighted diffs

#### Large-change guard

A task is a **large change** when any of these holds:

- it changed more than **10 files**, counted from `changed_files`, or from `actual_files_changed` when `changed_files` is empty;
- it changed more than **500 lines**, counted as added plus deleted lines across all diffs;
- any diff was cut at the 500-line per-diff cap (`changed_files.ex:26`), because the true size is then unknown.

**Where the limit applies.**
- A device whose class is `phone` can't approve a large change.
- A tablet or the web can.
- Request changes is always allowed.

The device class is reported by the app at sign-in and stored on the device. An iPhone can't register as a tablet without a modified app. App Attest and Play Integrity came with the per-device limits in 1.1 ([§22](#22-risks)): a raised phone limit needs them, and a tablet's limit does not, so a modified app that claims to be a tablet gets the tablet's limit.

The limits are constants in Phase 1, `Kanban.Reviews.MobileGuard`, and are returned in `GET /api/me`.

**Since 1.1 (W3451)** the Organization of the task's board can set files and lines for phones and for tablets, and the constants hold where it sets none. Zero means that kind of device can't approve. A phone limit above 10 files or 500 lines counts only on a phone that passed App Attest or Play Integrity. `Kanban.Reviews.MobileLimits` works the limits out for a board and a device, and the server does so again when the approval is made. The review answer and the refusal carry them as `device_limits`, with who set each. [Approval limits](../organization-security-policies.md#approval-limits) has the rules.

#### Highlighted diffs

A new module, `Kanban.Reviews.DiffHighlighter`, turns one file's unified diff into display lines.

- **Each line has:**
  - its kind: `add`, `del`, `ctx` or `hunk`;
  - the old and new line numbers;
  - `spans`, a list of `{class, text}` pairs.
- **The classes** are a small fixed set: `keyword`, `string`, `atom`, `comment`, `function`, `module`, `number`, `operator` and `plain`. Each app maps them to the generated token colours, so iOS, Android and later the web highlight code the same way.
- **The highlighter** is Makeup (`makeup` and `makeup_elixir`, plus lexers for Erlang, HEEx, JavaScript and CSS where a maintained one is on Hex). Every other language is plain text ([decision 11](#24-decisions-needed)).
  - These are **new dependencies**. Check each one's maintenance and run `mix deps.audit` and `mix hex.audit` when adding them.
  - The file extension picks the language. Unknown languages get `plain` spans with the add and delete colours only.
- **Lexing.** Diff lines are lexed one hunk at a time, with the `+` or `−` prefix stripped. A string or comment that starts outside a hunk may be coloured wrongly; that's acceptable for a review.
- **Caching.** Results are cached in ETS by task id, file index and a hash of the diff, with a one-hour expiry. A resubmitted task has a new diff hash.
- **Limit.** Responses are capped at the 500-line per-diff cap that already exists.

The web review could use the same highlighter later. That's a separate task, not part of Phase 1.

### 7.7 Live updates

**A new socket,** `KanbanWeb.UserSocket`, at `/api/socket`.

- **Connecting.** The app first calls `POST /api/me/socket_token` with its access token. That returns a single-use socket token valid for 60 seconds, which the app passes as the `token` connect parameter. Its id is recorded in `device_nonces` when it's used, so it can't connect twice ([§8](#8-database-changes)). `filter_parameters` keeps it out of the logs. The socket assigns the scope and the device.
- **Dropped devices.** When a device is revoked, the socket is disconnected through the device's own topic, `"device:<id>"`, which is broadcast on revoke.

**`me:inbox` channel:**
- **On join,** it subscribes the channel process to `Notifications.topic(user_id)` (`notifications/broadcaster.ex:18-20`) and to `"board:<id>"` for each board the person can see, in every workspace ([§5.1](#51-one-navigation-on-both-platforms)).
- **On any message,** it schedules a rebuild of `Kanban.Decisions.build/1`, coalesced to one per second. It then pushes `decisions` with the full list, or nothing when nothing changed.
- **Board access.** When `board_access_changed` arrives, it re-reads the person's boards and re-subscribes.

**`me:agents` channel:**
- It subscribes to `"agents:<id>"` (`broadcaster.ex:99`) for those boards.
- It pushes the roster and goal progress, coalesced the same way.

**Reconnecting.** After a reconnect, both channels send a full state on join, so the app never has to merge missed events.

### 7.8 Push delivery

**A third delivery channel** inside `Kanban.Notifications`, beside in-app and email.

- **Where it hooks in.** In `notify/3`, in the same transaction that inserts the rows and enqueues the emails (`insert_for_recipients`, `notifications/delivery.ex:105-122`; `enqueue_emails!`, `:129-140`), a new `enqueue_pushes!` enqueues one `Kanban.Push.PushWorker` job per recipient. It does so only when:
  - the recipient has at least one active device with a push token,
  - push is on for that event type, and
  - the recipient has paid access, as `enqueue_emails!` checks (`Plans.unlocked_user_ids/1`, `notifications/delivery.ex:131`).
- **The worker** runs on a new Oban queue, `:push` (5 attempts, backoff). It:
  1. re-checks the plan, as `EmailWorker` does: the user always, and the board when there is one (`check_plan`, `email_worker.ex:126-133`; [§10](#10-plans-and-access));
  2. re-checks the person's push settings and quiet hours ([§7.9](#79-notification-settings-for-push));
  3. for the four decision events only, checks that the decision is still open. A review that was approved in the meantime isn't pushed. Update events have no decision to check, so they're sent as they are, apart from `agent_waiting`, `agent_hook_failed` and `agent_silent`, which are dropped once the wait, the failure or the silence is over;
  4. builds the payload in the device's locale ([§9.4](#94-what-a-notification-and-the-widget-may-show));
  5. sends it to each of the person's active devices.
- **The senders** go through Pigeon, a new dependency: APNs with token-based (`.p8`) authentication, and FCM HTTP v1 with a service account.
  - The Pigeon calls sit behind a behaviour, `Kanban.Push.Adapter`, so tests use a Mox double.
  - The credentials come from runtime config and secrets ([§15](#15-ci-signing-and-releases)).
- **Dead tokens.** An APNs `410 Unregistered` or an FCM `UNREGISTERED` clears that device's push token.
- **Refused refreshes.** A token refresh the server refuses for an expired token, a disabled account or two-factor now required clears that device's push token too, since the app signs out on the refusal (W2811).
- **The Android message** is data-only, and the app builds every notification itself (decided on 2026-12-22). There is no `notification` block, neither at the top nor under `android`, because Android shows such a message by itself in the background and never calls the app's handler, so the app's channels, count and private lock-screen version would not apply. The title and body the server built, with hide titles already applied, travel in the string data beside the kind, the ids and the count. A visible message has the Android priority `high`, so it arrives while the device sleeps; a silent one, with no title or body, stays at normal. The app shows these messages from W2855 on ([Push Notifications](../push-notifications.md#the-android-message)).
- **Collapsing.** iOS uses `apns-collapse-id`. Android uses FCM's `collapse_key`, and the app tags its notification with the `collapse_id` in the data. For a decision event both are set to the decision id, such as `review:task:4812`. For an update event they're `event_type:subject_id`, such as `goal_completed:977`. A newer push about the same thing then replaces the older one.
- **Where a tap goes:** the route table in [§6.20](#620-routes-where-a-tap-opens).
- **The badge** is set to the decisions count on iOS. On Android the same number travels as the string `count` in the data, whenever the payload has a badge; with `0` the notification has no number.
- **The widget** is refreshed on each push: through the iOS Notification Service Extension, and on Android through `onMessageReceived` updating the Glance state. On iOS the extension reloads the widget's timelines but fetches nothing, because an extension must not use the API client and only the app writes the cache, so the widget shows a new decision once the app has fetched the list ([iOS Widget](../ios-widget.md#when-it-updates)).

### 7.9 Notification settings for push

- **The eleven push events,** in two groups:
  - **Decisions:** `review_requested`, `task_unclaimed`, `claim_expired` and `after_goal_failed`;
  - **Updates:** `task_reviewed`, `goal_completed`, `target_status_changed`, `mentioned`, `agent_waiting` (added on 2026-12-25), `agent_hook_failed` and `agent_silent` (both added on 2026-12-27, W3417).

  The other six event types (`task_assigned`, `board_access_changed`, `weekly_digest`, `comment_added`, `program_status_changed` and `agent_task_completed`) never push.
- **Per event type:** a new `push` column on `notification_preferences`, beside `in_app` and `email` (`preference.ex:32-40`). `default_preference/1` (`notifications/preferences.ex:59-72`) gives:
  - `push: true` for the four decision events;
  - `false` for everything else.
- **Per person:** a new table, `user_push_settings`, holds:
  - `mode`: `decisions` (the default) or `every`;
  - `quiet_hours_enabled`, `quiet_start` and `quiet_end`;
  - `time_zone`, the one time zone quiet hours follow. It's set from the first device's zone when the row is created, and Settings changes it ([§6.12](#612-settings)). A later device, or a phone that changes zone, doesn't move it.
- **The modes are presets for the switches.** The web and, from 1.1, the iPhone app show all eleven switches ([§6.12](#612-settings)), and choosing a mode sets them to its defaults. The 1.0 apps, and Android until W3472, show nine, all but `agent_hook_failed` and `agent_silent`. A mode they save leaves the two they do not know as they are, since the server changes those two only by name. Each switch can then be changed on its own, and the worker reads only the switches.
  - **"Decisions only"** turns on the four decision events and turns off the updates.
  - **"Every event"** turns them all on.
- **Two time zones, two jobs.** Quiet hours use only `user_push_settings.time_zone`, and so does the hourly check behind the target status push (W3453). A device's own `time_zone` (`user_devices`, [§8](#8-database-changes)) is used only to anchor target status for that device ([§6.16](#616-targets-status-at-a-glance)).
- **Quiet hours.** Decision pushes are held. When quiet hours end, the person gets **one** summary push if anything is still waiting, for example "3 things waited overnight", rather than a burst. Update pushes due inside quiet hours are sent one by one once they end (decided 2026-11-30). A small Oban cron job (every 15 minutes) sends the summaries. Held pushes are never dropped ([decision 5](#24-decisions-needed), decided).
- **The endpoints:** `GET/PUT /api/me/notification_settings`, which read and write the mode, the eleven switches, quiet hours and the time zone. The web preferences page `/users/notifications` (`router.ex:425`) gets a Push column and the quiet-hours setting, so the two never disagree.

### 7.10 Boards, tasks, agents and capture

All of these call existing context functions with the device's scope. Each one checks board access exactly as the web does.

| Endpoint | Calls | Notes |
|---|---|---|
| `GET /api/me/boards` | every board the person can see, as `/boards` loads them (`Boards.list_boards_with_metrics/1`) | name, workspace (for the picker's groups, [§5.1](#51-one-navigation-on-both-platforms)), per-column counts, idle agents |
| `GET /api/me/boards/:id/columns/:name` | tasks in one column, by position | the card fields from §6.9; 100 per page |
| `POST /api/me/boards/:id/promote` | the existing move-to-column path, for several tasks in one transaction | sets `needs_review` when asked; needs board write access |
| `GET /api/me/tasks/:id` | the task, read-only | title, description, acceptance criteria, key files, security considerations, last 20 comments; the attachments, without their bytes (1.1) |
| `POST /api/me/tasks/:id/comments` | the existing comment path | Reply on a released card |
| `POST /api/me/tasks/:id/move_to_backlog` | the existing move path | released and expired cards |
| `POST /api/me/tasks` | the existing task creation, into Backlog | `created_via: "mobile"`, type `work` or `defect` only; an optional `Idempotency-Key` makes a retry answer with the first task |
| `POST /api/me/tasks/:id/attachments` | `Kanban.Attachments.create_attachment/4`, the web's upload path (1.1) | one photo per call as multipart, up to the attachment limit, which no other route takes; the device, the task and write access are checked before the body is read; an optional `Idempotency-Key` stores a retried photo once |
| `GET /api/me/tasks/:id/attachments/:attachment_id` | `Kanban.Attachments.fetch_for_download_on_task/4` and the agents' download response (1.1) | the bytes of one of the task's files, for any member of the board, always as a download; 60 a minute per device |
| `GET /api/me/agents` | `Kanban.Agents.Roster` and the goal trees (`goals.ex:83-104`) | the Agents screen. The tree counts include the goal itself (`total = 1 + children`, `goals.ex:84`), so the endpoint subtracts it to give the goal's task counts |
| `GET /api/me/goals/:id/after_goal` | the goal's last attempt | exit code, duration, and the output only if the web goal page shows it ([decision 9](#24-decisions-needed)) |
| `GET /api/me/targets` | `DeliveryRollup.build/2` with `timezone:` set to the device's time zone, as `/agents` calls it (`agents_live/data_loader.ex:63`) | every target the web lists ([§6.16](#616-targets-status-at-a-glance)): name, status, target date, the estimate, the member-goal count, `completed` and `total` task counts, `owner`, true when `Targets.owner?/2` holds, and `can_open`, true exactly when `GET /api/me/targets/:id` answers 200 to the person, read for the whole list in one query (`Targets.viewable_target_ids/2`, W2975). The rollup's entries don't carry `completed` and `total` today (`delivery_rollup.ex:200-214`), so it passes them through from the summary it already builds. Archived targets are left out (`targets.ex:59-63`) |
| `GET /api/me/targets/:id` | `Targets.get_viewable_target/2` (W2975; owned-only `Targets.get_owned_target/2` before it), then `Targets.get_target_progress/3` for the task counts and member goals, and that target's `DeliveryRollup.build/2` entry for the status, the estimate and `stalled_details` | the owner, or read only anyone who can reach the board of every member goal, with `owner` from `Targets.owner?/2`: 404, never 403, for anyone else, as `/targets/:id` (`target_live/show.ex`). `risk` is structured data, present only when the status is `at_risk` and there are stalled goals or a slipped estimate: `slipped` with the estimate and target date, and `stalled` with each goal's identifier and title and its agents' names and reasons (`stuck`, `dormant`). The rollup builds every visible target; a one-target version can come later if it's slow |
| `GET /api/me/goals` | a new query in `Kanban.Tasks.Goals`: the goals on every board the person can see, across workspaces (`BoardScope` and `Policy.accessible_board_ids/1`, `policy.ex:174`), with their progress and target | `filter` is `open` (the default), `done` or `no_target`; newest first; 100 per page; each goal names its board |
| `GET /api/me/goals/:id` | `Tasks.list_children_for_goal/2` (`tasks/queries.ex:272`), as `GoalLive.Show` does (`goal_live/show.ex:38`). It takes the user, not a scope. The header counts use the target's rule instead: `Tasks.get_task_children_including_archived/2` with D124's crediting (`progress.ex:466-481`) | the goal, its tasks grouped by status, its counts, and `archived_done`, the number of archived done tasks for the "N archived" line ([§6.18](#618-goal-task-status)). The children list leaves archived tasks out (`tasks/queries.ex:399`) |
| `GET /api/me/devices`, `DELETE /api/me/devices/:id` | `Kanban.Devices` | `DELETE .../current` signs out |
| `PUT /api/me/devices/current` | `Kanban.Devices` | updates the push token, locale, time zone and app version |

**New fields for the status screens.** The web functions these endpoints call don't return the following, so they're new work, not reuse:
- on goal rows (the Target and Goals screens): the board name, "waiting on you" and "Hook failed". The web's `TargetGoalRow` shows the identifier, title, progress and owner only (`target_goal_row.ex:1-18`);
- on task rows (the Goal screen): the time in its column, from the task's latest `:move` row in `task_history` (`lib/kanban/tasks/task_history.ex:6-8`). The web's `GoalChildRow` shows no time (`lib/kanban_web/components/goal_child_row.ex:1-9`);
- on the targets list: the `completed` and `total` task counts, `owner` and `can_open`;
- on a target: the structured `risk` reason.

**Plans on cross-board lists.** The targets and goals lists span boards, so they leave out goals on boards outside the plan (`Plans.unlocked_board_ids/1`, `plans.ex:343`), as the digest does (`digest.ex:234`). A target's status and counts stay the web's.

Drag-and-drop ordering, edits beyond `needs_review`, goal promotion and editing targets stay on the web.

### 7.11 The OpenAPI contract

- **Documented first.** Every route in §7.1–§7.10 goes into `priv/openapi/stride-api.json`, with its request and response schemas, before the apps are built against it.
- **A second security scheme.** Add `deviceAuth` (bearer) beside `bearerAuth`. Extend `open_api_contract_test.exs` so that each route's scheme matches its pipeline: `deviceAuth` for `/api/me/*`, `bearerAuth` for agent routes, none for `/oauth/token` and `/oauth/revoke`. `/oauth/revoke` takes the refresh token in the body, as RFC 7009 describes, with no bearer.
- **Fixtures.** `mobile/shared/fixtures/*.json` holds example responses for previews, tests and screenshots. A new ExUnit test checks each fixture against its schema in the contract, so the fixtures can't drift from the API.

---

## 8. Database changes

New tables:

| Table | Columns | Notes |
|---|---|---|
| `user_devices` | `id`, `user_id`, `client_id`, `platform` (`ios`, `android`), `device_class` (`phone`, `tablet`), `name`, `model`, `os_version`, `app_version`, `locale`, `time_zone`, `push_token`, `push_environment` (`sandbox`, `production`), `approval_public_key`, from 1.1 (W3449) `attestation_kind`, `attestation_checked_at`, `attestation_environment`, `app_attest_key_id`, `app_attest_public_key` and `app_attest_counter`, `last_seen_at`, `revoked_at`, `revoked_by_id`, timestamps | index on `user_id`; unique on `push_token` where not null; `time_zone` anchors target status only, never quiet hours ([§7.9](#79-notification-settings-for-push)) |
| `device_tokens` | `id`, `device_id`, `kind` (`access`, `refresh`), `token_hash`, `family_id`, `expires_at`, `used_at`, `inserted_at` | unique on `token_hash`; a refresh token family is revoked as a whole on reuse |
| `oauth_authorization_codes` | `id`, `user_id`, `client_id`, `code_hash`, `code_challenge`, `redirect_uri`, `device_name`, `expires_at`, `used_at`, `inserted_at` | purged daily |
| `approval_challenges` | `id`, `device_id`, `task_id`, `nonce_hash`, `review_requested_at`, `expires_at`, `used_at` | purged daily |
| `user_push_settings` | `user_id` (primary key), `mode` (`decisions`, `every`), `quiet_hours_enabled`, `quiet_start`, `quiet_end`, `time_zone`, `last_summary_at`, timestamps | one row per person, created on first change or when the first device registers; `time_zone` starts as that device's zone and is the only zone quiet hours use |
| `device_nonces` | `id`, `device_id`, `kind` (`idempotency`, `socket_token`, `attestation_challenge`), `key_hash`, `response_status`, `response_body`, `expires_at`, from 1.1 (W3449) `used_at`, `inserted_at` | short-lived; unique on (`device_id`, `kind`, `key_hash`). An `idempotency` row keeps the first result of an approve or request changes for 24 hours ([§7.5](#75-review-api)), or, for a task captured with a key, its id and a digest of the request, never its title or text; a photo attached with a key keeps the attachment's id and a digest, never its file name. A `socket_token` row records a used socket token's id until it expires, 60 seconds after issue ([§7.7](#77-live-updates)). An `attestation_challenge` row holds the hash of a challenge a device was given for its App Attest or Play Integrity check until it expires, 5 minutes after it was given; `used_at` is set when it is answered, so it works once (W3449, W3450). An Oban cron job deletes expired rows every hour |

Changed tables:

| Table | Change |
|---|---|
| `notification_preferences` | add `push` boolean, default false; the defaults come from `default_preference/1` as today |
| `tasks` | add `created_via` string, nullable (no `draft` flag, [decision 6](#24-decisions-needed)) |
| `organization_security_policies` | add `hide_titles_in_notifications` boolean, default false (`lib/kanban/organizations/security_policy.ex:37-41`; [§9.4](#94-what-a-notification-and-the-widget-may-show), [decision 8](#24-decisions-needed)) |

The token, code and nonce values are stored only as SHA-256 hashes, as `api_tokens` stores its tokens today. `users_tokens` is not a precedent: it hashes only the tokens it emails, and stores session tokens as they are, because a session token reaches the browser only inside the signed session cookie. A device token is a bearer token the app sends itself, so it is hashed. Every table cascades on user delete.

Migrations need no backfill. Following the dev-database practice, run them as soon as they're written.

---

## 9. Security and privacy

### 9.1 Sign-in

- **The browser does the sign-in.** It goes through the system browser, never an embedded web view, so the app never sees a password. SSO, two-factor and the Organization's two-factor gate all apply unchanged.
- **The OAuth protections:**
  - PKCE `S256` is required;
  - codes are single-use and live 60 seconds;
  - `state` is checked;
  - the confirmation page names the device.
- **Token lifetimes.** Access tokens last an hour. Refresh tokens rotate, and reuse revokes the whole family and the device.
- **Rate limits.** Requests to `/oauth/token` and `/api/me/*` are limited per IP, like the existing API, and refresh and revoke requests per presented refresh token as well.
  - **The per-token limit is uniform** (decided 2026-11-19). It is keyed on a digest of the presented token, checked before any lookup, so an unknown, a revoked and a live token reach the `429` after the same number of attempts and the limit cannot be used to tell which tokens were real.
  - **An expired access token is not a failure** (decided 2026-11-19). A device access token Stride recognises that has only expired answers the same `401` as any invalid token but does not count toward the per-IP failure limit agent tokens share, so phones refreshing on schedule never lock their office's agents out.
- **Caching.** No route sets an `ETag` yet, so every `/api/me` response is `cache-control: private, no-store` today, errors and the device plug's refusals included. The rule follows the header, not the route: a response that carries an `ETag` is `private, max-age=0, must-revalidate`, so a read that adds one later (the review reads are the likely first) can be revalidated with no change to the plug (decided 2026-11-19; `KanbanWeb.Plugs.DeviceApiCacheControl`).

### 9.2 Two kinds of token, never mixed

- **A device token** works only on `/api/me/*` and `/api/socket`, as a bearer access token. The device's refresh token is sent only in the body of `/oauth/token` and `/oauth/revoke` (RFC 7009), never as a bearer.
- **An agent's API token** is refused on those routes.
- **The agent routes** (claim, complete, `mark_reviewed`, `after_goal` and the rest) refuse device tokens.

That keeps the rule that a phone never becomes an agent, and the rule that an agent never records a human verdict (`task_param_filter.ex:158`).

### 9.3 On the device

| | iOS | Android |
|---|---|---|
| **Tokens** | Keychain, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` | encrypted with a key in the Android Keystore |
| **Approval key** | the Secure Enclave, `.biometryCurrentSet` with the passcode as fallback | the Keystore, `setUserAuthenticationRequired(true)` |

- **Re-enrolled biometrics.** On iOS, `.biometryCurrentSet` means a newly added face or fingerprint invalidates the key. The app then asks the person to sign in again.
- **The cache:**
  - iOS: Data Protection class `completeUntilFirstUserAuthentication` for the decisions list, which the widget reads while the phone is locked, and `complete` for everything else, such as reviews and their diffs ([iOS Cache](../ios-cache.md));
  - Android: app-private storage;
  - on both, it's wiped on sign-out, on a `device_revoked` answer, and when the person changes.
- **Hidden in the app switcher.** Review screens are covered by a blur on iOS and `FLAG_SECURE` on Android, so code doesn't show in the app switcher.
- **No third-party SDKs** for analytics, crash reporting or ads in Phase 1. Crash reports come from Xcode Organizer and Play Console vitals.

### 9.4 What a notification and the widget may show

- **Allowed:** the event kind, the identifier, the task or goal title, a target's name and date, counts (holds up, verdicts passed and failed, files), and agent names. A target's name follows the same rule as a task or goal title.
- **Never:**
  - agent free text: summaries, reasons and notes;
  - review notes;
  - hook output;
  - code;
  - comment text.

  This matches the existing rule (`events.ex:11-16`). The released-task reason appears only inside the app, after sign-in.
- **Hiding titles.** An Organization security policy, a new `hide_titles_in_notifications` on `organization_security_policies` (`lib/kanban/organizations/security_policy.ex:37-41`), replaces the title with the kind alone: "W2701 is ready for review". It hides target names too, so a `target_status_changed` push reads "A target is at risk". The widget follows the same setting.

### 9.5 Audit log

New `Kanban.AuditLog.event/2` actions:

| Action | When | Metadata |
|---|---|---|
| `:review_approved` | any approval, **web or app** | `task_id`, `identifier`, `board_id`, `via` (`web`, `ios`, `android`), `device_id`, `device_class`, `app_version`, `approval_key` (boolean), `files`, `changed_lines`; since 1.1, for the app, also `device_checked`, `max_files`, `max_changed_lines` and who set each (`max_files_set_by`, `max_changed_lines_set_by`) |
| `:review_changes_requested` | any change request, web or app | the same, without `approval_key` and the limits |
| `:device_signed_in` | a device is created | `device_id`, `platform`, `device_class`, `app_version` |
| `:device_revoked` | sign-out, revoke by the person, by an org-admin, or by reuse detection | `device_id`, `reason` |
| `:device_refresh_reuse_detected` | an old refresh token is reused | `device_id` |
| `:approval_signature_rejected` | an approval's signature is missing, doesn't verify, or its nonce is expired or already used ([§7.5](#75-review-api)) | `task_id`, `board_id`, `device_id`, `device_class`, `reason` (`missing`, `invalid`, `expired`, `reused`) |
| `:approval_limit_refused` (1.1) | the large-change guard refuses an approval or its challenge ([§7.6](#76-large-change-guard-and-highlighted-diffs)) | `task_id`, `board_id`, `device_id`, `device_class`, `device_checked`, `files`, `changed_lines`, `size_unknown`, `max_files`, `max_changed_lines` and who set each |

Reviews write no audit event today (§3.2), so **web reviews start writing one too.** Then "approved from a phone" can be compared with "approved on the web". These rows follow the existing Organization scoping and redaction (`lib/kanban/audit_log/organization_scope.ex:1`), and appear on `/org/audit`.

### 9.6 Security review

Phase 1 adds an authorization server, a new token type, a socket and a push path. It gets a security review before the beta. It's also a good candidate for an exploratory-testing charter campaign on the token lifecycle and the review actions ([§19](#19-testing-strategy)).

Three questions from the Phase 1a security review were decided on 2026-11-23 to need no change. Each is recorded with its reason in [§24](#24-decisions-needed):

- **Removal from an Organization doesn't revoke the member's devices** ([decision 14](#24-decisions-needed)). A device belongs to the person, and removal already ends the Organization's board access. The person can still revoke a device, and an org-admin can revoke a member's devices before removing them ([§7.1](#71-sign-in-for-a-device)).
- **An approval signature's high-s twin is accepted** ([decision 15](#24-decisions-needed)). Each nonce is single-use ([§7.5](#75-review-api)) and signatures are never stored, so a second valid form of the same signature can't approve anything twice. Any future use of a signature as an identifier must normalize it to low-s first.
- **The redirect URI is the claimed `https` callback** ([decision 16](#24-decisions-needed)), revised from the private-use scheme on 2026-12-08: any app can register a private-use scheme and start its own sign-in, with its own PKCE pair, so PKCE does not stop it taking the code. The server accepts both (W2963, W2964); the iOS app sends the HTTPS callback from iOS 17.4 (W2965), and only that from version 1.1 (W3457), and the Android app from its first release (W2966), and the scheme remains only where the HTTPS one cannot work: version 1.0 of the iOS app on iOS 17.0 to 17.3, and an Android debug build on a local server.

---

## 10. Plans and access

**The apps are an Organization feature,** as notifications are today (`plans.ex:89-99`). Phase 1 adds a new plan feature, `:mobile_app`, next to `:notifications`.

- **Signing in.** Anyone can sign in. `GET /api/me` returns `app_unlocked: false` for a person who isn't in an Organization while enforcement is on. The app then shows the locked panel: what the app does, that it's part of the Organization plan, and a link to the pricing page.
- **The server checks every call.** Each `/api/me/*` route except `/api/me` and the device routes calls `Plans.check_user(scope, :mobile_app, ...)`. Board routes also call `check_board`, so a person in an Organization still can't use the app on a board outside it.
- **Push respects the plan too, with its own per-user check.** `notify/3` drops only events whose `board_id` is on a free board (`check_board_plan`, `notifications/delivery.ex:180-185`). Events with no board aren't dropped there. The code that sends them does its own gating: `board_access_changed` (`events.ex:351`), `weekly_digest`'s recipients query (`digest_recipients.ex:66-67`) and the `target_status_changed` sweeper (`target_status_worker.ex:60`). `EmailWorker.check_plan` then checks the user before any email goes out (`email_worker.ex:126-133`). Push needs the same per-user check, so `enqueue_pushes!` and `PushWorker` both check the recipient's paid access, and the board's when there is one ([§7.8](#78-push-delivery)).
- **Without enforcement.** With `:plans_enforced` off (dev and review), everything is unlocked, as for the other features.

Free users don't get a read-only app in Phase 1. They can sign in and see the locked panel ([decision 2](#24-decisions-needed), decided).

---

## 11. Offline and caching

**Reading works offline; acting needs a connection.**

- **What's cached:**
  - the decisions list;
  - the review queue;
  - the last 20 reviews opened, with their highlighted diffs;
  - the last 20 read-only tasks opened;
  - the board list with each board's column counts, and the first page of the last 20 board columns read;
  - the agents list;
  - the targets and goals lists, and the last 20 targets and goals opened;
  - the device's settings.
- **Where it's kept:**
  - iOS: SwiftData, or GRDB if SwiftData's migration story proves weak in the spike;
  - Android: Room;
  - on both, keyed by the API's ids, with each response's fetch time.
- **Offline:**
  - a banner says when the data is from: "Offline · showing what you had at 14:02";
  - Approve, Request changes, Move to Ready, Move to Backlog, Reply and Save are disabled, with "Needs a connection";
  - nothing is queued.
- **Back online:**
  - the app refetches the open screen and rejoins its channels;
  - a review that changed while offline shows the 409 states from §6.4.

Decisions made offline and sent later are 1.2 ([§21](#21-not-in-phase-1)). They need their own design for stale decisions.

---

## 12. The iOS and iPadOS app

| Area | Choice |
|---|---|
| Minimum version | iOS and iPadOS 17.4 from version 1.1, 17.0 in version 1.0 ([decision 16](#24-decisions-needed), W3457) |
| Language and UI | Swift 6 and SwiftUI; `@Observable` view models; no business logic in views |
| Layout | `TabView` on iPhone; `NavigationSplitView` on iPad, switching on horizontal size class; the iPhone Duo gets the tabs on its outer display and the split view on its inner one, keeping each tab's screens and their state across a fold ([iOS App Shell](../ios-app-shell.md#the-tabs), W2972) |
| Project | XcodeGen (or Tuist) `project.yml`; the `.xcodeproj` is generated and not committed |
| Modules | `Stride` (app target), `StrideKit` (Swift package), `StrideWidgets` (WidgetKit extension), `StrideNotificationService` (Notification Service Extension) |
| API | client generated by swift-openapi-generator from `priv/openapi/stride-api.json`, on `URLSession` with async/await |
| Sign-in | `ASWebAuthenticationSession` with `prefersEphemeralWebBrowserSession = false`, so an existing web sign-in is reused |
| Tokens | Keychain, shared with the extensions through an app group keychain access group |
| Approval key | `SecKeyCreateRandomKey` in the Secure Enclave with `SecAccessControl` `.biometryCurrentSet` or `.devicePasscode`; signing through `LAContext` |
| Live updates | SwiftPhoenixClient (pinned at 5.3.5), one socket, `me:inbox` and `me:agents` ([iOS Live Channel](../ios-live-channel.md)) |
| Cache | SwiftData (or GRDB) in the app group container, so the widget can read the count |
| Push | APNs; one `UNNotificationCategory` per event type with an Open action; the service extension updates the badge and the widget |
| Widget | WidgetKit, small and medium; timeline refresh every 30 minutes and on push |
| Keyboard | `.keyboardShortcut` for J, K, F, A and R, with a ⌘ menu |
| Strings | an Xcode string catalog generated from gettext ([§14](#14-repository-structure)) |
| Colours and type | asset-catalog colours (light and dark) and type styles generated from the tokens; Geist and Geist Mono bundled |
| Accessibility | Dynamic Type up to the accessibility sizes, VoiceOver labels on every control, 44-point targets, `accessibilityAudit` in UI tests |

**StrideKit owns everything shared by the app and its extensions:**
- the generated client and an `APIClient` wrapper that adds the version header, refresh and retry;
- `AuthStore`, the Keychain;
- `ApprovalSigner`;
- `Cache`;
- `LiveChannel`;
- `PushRegistration`.

The view models depend on protocols, so previews and tests run against the shared fixtures.

---

## 13. The Android app

| Area | Choice |
|---|---|
| Minimum version | Android 9 (API 28), targeting the current API level |
| Language and UI | Kotlin and Jetpack Compose with Material 3; view models with `StateFlow`; Hilt for injection |
| Layout | `NavigationSuiteScaffold` (bottom bar on phones, rail on tablets and foldables) and `ListDetailPaneScaffold` for Review |
| Modules | `app`; `core:network` (generated client), `core:auth`, `core:data` (Room), `core:designsystem`, `core:push`; `feature:now`, `feature:review`, `feature:boards`, `feature:agents`, `feature:capture`, `feature:settings`; `widget` |
| API | Kotlin client generated by openapi-generator from the same contract, on OkHttp with kotlinx.serialization |
| Sign-in | AppAuth for Android with Custom Tabs and PKCE |
| Tokens | encrypted with an AES key in the Android Keystore, stored with DataStore |
| Approval key | an EC P-256 key in the Keystore with `setUserAuthenticationRequired(true)` and, from Android 11, `BIOMETRIC_STRONG or DEVICE_CREDENTIAL`; on Android 9 and 10, which can ask at every use only for a biometric, the key takes a strong biometric alone and a device with none cannot sign in (W2829); signed through `BiometricPrompt.CryptoObject` |
| Live updates | JavaPhoenixClient (pinned at 1.3.1), one socket, `me:inbox` and `me:agents`, its own reconnect and rejoin turned off (W2835, [Android Live Channel](../android-live-channel.md)) |
| Cache | Room |
| Push | FCM; one notification channel per event type, created at first launch; the `POST_NOTIFICATIONS` permission asked on Android 13 and later from §6.2 |
| Widget | Glance, small and medium; updated from the cache and on push |
| Keyboard | `onKeyEvent` handlers for J, K, F, A and R on tablets and with a hardware keyboard |
| Strings | `strings.xml` for each locale, generated from gettext without the strings only iOS shows; the per-app language list (`locales_config.xml`), generated with them, for Android 13 and later |
| Colours and type | a Compose colour scheme and typography generated from the tokens; no dynamic colour |
| Accessibility | TalkBack content descriptions, font scaling to 200%, 48 dp targets, Accessibility Test Framework checks in UI tests |

---

## 14. Repository structure

Both apps live in this repository, so one task can change the API and both apps together. **The Phoenix app stays at the root.** Moving it would break the Dockerfiles, the Fly configs, CI, the `.stride.md` hooks and the compile-time reads from `priv/`.

```text
kanban/
├── lib/ test/ assets/ config/ priv/     the web app and API
│   ├── priv/openapi/stride-api.json     the contract both apps generate from
│   └── lib/mix/tasks/mobile.*.ex        mobile.tokens, mobile.strings, mobile.api
├── mobile/
│   ├── CLAUDE.md                        rules for work across both apps
│   ├── shared/
│   │   ├── tokens.json                  generated from assets/css/app.css
│   │   ├── strings/                     generated from priv/gettext, seven locales
│   │   └── fixtures/                    example API responses, checked against the contract
│   ├── ios/
│   │   ├── CLAUDE.md  project.yml
│   │   ├── Stride/ (App/, Features/, DesignSystem/)
│   │   ├── StrideKit/  StrideWidgets/  StrideNotificationService/
│   │   ├── StrideTests/  StrideUITests/
│   │   └── fastlane/
│   └── android/
│       ├── CLAUDE.md  settings.gradle.kts  gradle/libs.versions.toml
│       ├── app/  core/  feature/  widget/
└── .github/workflows/  elixir.yml  ios.yml  ios-rerun.yml  ios-release.yml  android.yml  android-rerun.yml  android-release.yml
```

**Shared sources of truth.** The web app stays the source. Generators make the app copies, and a test fails when a copy is out of date, the same pattern as `test/kanban/telemetry_docs_test.exs`.

| Source | Generator | Copies | Check |
|---|---|---|---|
| `assets/css/app.css` (the `.stride-screen` tokens) | `mix mobile.tokens` | `mobile/shared/tokens.json`, iOS colour assets, the Compose colour and type file, the widget's colour resources | an ExUnit test regenerates in memory and compares |
| `priv/gettext/*/LC_MESSAGES/mobile.po` (a new `mobile` domain) | `mix mobile.strings` | the Xcode string catalog, Android `strings.xml` for each locale and the per-app language list | a test fails when a string is missing in any locale, or a copy is stale |
| `priv/openapi/stride-api.json` | `mix mobile.api` | `mobile/shared/openapi.json`, `mobile/ios/StrideKit/Sources/StrideKit/openapi.json`, derived for the Swift generator, and `mobile/android/core/network/openapi.json`, derived for the Kotlin generator | `test/kanban/mobile/api_contract_test.exs`, `test/kanban/mobile/swift_contract_test.exs` and `test/kanban/mobile/kotlin_contract_test.exs` fail when a copy is stale; the fixture test (§7.11); both app CI jobs run when the contract changes |

`mix mobile.api` checks the contract, copies it (W2779) and derives the documents the Swift generator (W2783) and the Kotlin generator (W2826) read. It does not run the client generators: the Swift OpenAPI Generator and openapi-generator (through core:network's `stride.android.openapi` convention plugin) run in each app's own build, added in Phase 1b and 1c, so no client generator enters the Elixir build.

**The app strings in gettext.** They go in their own gettext domain, `mobile`, so `mix gettext.extract --merge` keeps them with the web's. They're translated in the same pass as web strings. Placeholders use gettext's `%{name}` form, and the generator converts them to each platform's format.

**Other repository changes:**
- **CI:** `paths-ignore: ['mobile/**']` on `elixir.yml` pull requests, so app-only pull requests don't run the Elixir suite. Pushes keep no path filter: GitHub checks a newly created branch only against commits it hasn't seen, so a `release` branch recreated on a commit already on main would never deploy to production.
- **Docker:** `/mobile/` in `.dockerignore`.
- **`.gitignore`:**
  - anchor `/package.json`, `/package-lock.json` and `/node_modules` (`:64-66`);
  - add the Xcode and Gradle build folders, `*.xcodeproj` under `mobile/ios`, `local.properties`, and keystores.
- **Agent instructions:** `mobile/CLAUDE.md`, `mobile/ios/CLAUDE.md` and `mobile/android/CLAUDE.md` carry each platform's rules, the way `AGENTS.md` does for the web:
  - both themes;
  - all seven locales;
  - accessibility labels;
  - no business logic in views;
  - regenerate after changing the contract, tokens or strings.
- **Stride hooks:** `after_doing` keeps its 120-second limit. It adds only fast checks for `mobile/` files a task touched (swift-format lint, ktlint and the generator checks). Full builds and UI tests run in `ios.yml` and `android.yml`.

---

## 15. CI, signing and releases

### 15.1 CI

| Workflow | Runner | Runs on changes to | Jobs |
|---|---|---|---|
| `elixir.yml` | Linux | every push; pull requests except `mobile/**` | the existing suite, plus the new contract, fixture and generator tests |
| `ios.yml` | macOS | `mobile/ios/**`, `mobile/shared/**`, `priv/openapi/**`, except Markdown under `mobile/`; nightly on main | on one iPhone and one iPad simulator, each found or created and named by UDID: the `gate` suite (pushes and pull requests) generates the project, builds, and runs Swift Testing, the snapshot tests, `SmokeUITests` and one UI test for each flow of section 19.2, with no accessibility audit; the nightly `full` suite runs every XCUITest suite with its audits and blocks nothing ([docs/ios-ci.md](../ios-ci.md#where-each-test-is-a-gate)) |
| `ios-rerun.yml` | Linux | an `ios.yml` run that ends failed or cancelled | rerun the run once when every job that did not pass never got a runner; never a job that started ([docs/ios-ci.md](../ios-ci.md)) |
| `ios-release.yml` | macOS | a pushed `ios-v*` tag, or a manual run from main | the one iOS workflow that reads secrets: checks the tag and the secrets, then signs the Release build with fastlane `match` and uploads it to TestFlight; a manual run renews the certificate and the profiles and uploads nothing ([docs/ios-release.md](../ios-release.md)) |
| `android.yml` | Linux | `mobile/android/**`, `mobile/shared/**`, `priv/openapi/**`, except Markdown under `mobile/` | Gradle build, ktlint, unit tests, screenshot tests, instrumented UI tests on an emulator |
| `android-release.yml` | Linux | a pushed `android-v*` tag, or a manual run from main | the one Android workflow that reads secrets: checks the tag and the secrets, then signs the release bundle with the upload key and uploads it to Play's internal testing track as a draft with Gradle Play Publisher; a manual run does everything but the upload ([docs/android-release.md](../android-release.md)) |

**Pinned toolchains.** Each app job pins its toolchain: the Xcode version, the JDK, and the Android Gradle Plugin through the version catalog.

**Where the iOS audits gate.** The accessibility audits judged differently on CI's pinned Xcode than on the Macs the app is built on (2026-11-30), so they gate each change through `mix ios.test` in the iOS `after_doing` hook, which prints a record line of the commit, Xcode, simulator and counts, and not through CI's pull request gate.

### 15.2 Signing and secrets

- **Where secrets live:** in the GitHub Actions secrets, never in the repository.
  - iOS: an App Store Connect API key, with fastlane `match` or Xcode Cloud managed signing. As built (W2822): fastlane `match`, with the key and match's passphrase as secrets of a `testflight` environment ([docs/ios-release.md](../ios-release.md#what-signs-the-build)).
  - Android: the upload keystore, with Play App Signing holding the release key. As built (W2865): the upload key, its passwords and the Play service account's key are secrets of a `google-play` environment ([docs/android-release.md](../android-release.md#the-secrets)).
- **Server-side push credentials:** the APNs `.p8` key and the FCM service account are Fly secrets, read in `config/runtime.exs`.
- **Separate push sandboxes.** The review app (`kanban-review`) uses the APNs sandbox and a separate Firebase project, so test pushes never reach production devices.

### 15.3 Releases

| Platform | Beta | Production | Notes |
|---|---|---|---|
| iOS and iPadOS | TestFlight; internal testers first, then external testers, which needs Apple's beta review | App Store | privacy manifest (`PrivacyInfo.xcprivacy`); App Privacy answers: account data and identifiers only, no tracking (as built, W2822: the manifest also lists other user content, since the app sends what the person types, and other data types, for the device details sent at sign-in and the notification settings; [docs/ios-release.md](../ios-release.md#the-privacy-manifest-and-the-encryption-flag)); `ITSAppUsesNonExemptEncryption` false (HTTPS only) |
| Android | Play Console internal testing, then closed testing | production, with a staged rollout | Data safety form; released from a **personal** developer account (decided 2026-12-28, in place of an organization's), so an account created after 13 November 2023 first runs a closed test with at least 12 testers for 14 days in a row ([docs/android-release.md](../android-release.md#before-production-the-closed-test)) |

**Store rules to remember:**
- The app creates no accounts (sign-up stays on the web), so it needs no in-app account deletion.
- The web offers email and password plus company SSO (OIDC and SAML). Company SSO doesn't trigger Apple's Sign in with Apple rule. If a consumer social login is added to the web later, revisit this.
- An old app version stays in use for months. The API rules in §7.2 apply, and the minimum version is raised only for security fixes.

---

## 16. Telemetry

New events, named by the rule in [`docs/telemetry.md`](../telemetry.md) and declared in `Kanban.Telemetry.Catalog` with their `metrics` and `persist` fields. Metadata carries only ids, fixed labels and counts.

| Event | Measurements | Metadata | Why |
|---|---|---|---|
| `[:kanban, :device, :signed_in]` | `count` | `platform`, `device_class` | adoption |
| `[:kanban, :device, :revoked]` | `count` | `platform`, `reason` | sign-outs, revokes and reuse detection |
| `[:kanban, :push, :sent]` | `count` | `platform`, `event_type` | push volume by event |
| `[:kanban, :push, :failed]` | `count` | `platform`, `event_type`, `reason` | APNs and FCM errors, dead tokens |
| `[:kanban, :push, :held]` | `count` | `event_type`, `reason` (`quiet_hours`, `mode`, `resolved`) | how often pushes are held back |
| `[:kanban, :review, :approved]` | `count`, `files`, `changed_lines` | `via`, `device_class`, `board_id` | phone versus web approvals ([§23](#23-how-to-judge-it)) |
| `[:kanban, :review, :changes_requested]` | `count` | `via`, `device_class`, `board_id` | the same for change requests |
| `[:kanban, :review, :phone_approval_refused]` | `count`, `files`, `changed_lines` | `task_id`, `board_id`, `device_class` | how often the guard stops a phone or, since 1.1, a tablet, and, through `task_id`, whether that review is finished elsewhere ([§23](#23-how-to-judge-it)) |
| `[:kanban, :review, :approval_signature_rejected]` | `count` | `task_id`, `board_id`, `device_class`, `reason` (`missing`, `invalid`, `expired`, `reused`) | signatures the server refuses; the audit event in [§9.5](#95-audit-log) records the same |
| `[:kanban, :decision, :acted_on]` | `count`, `wait_seconds` | `kind`, `action`, `via` (`web`, `ios`, `android`), `task_id`, `board_id` | a decision's first action only, with the time since the decision began; time to act on released tasks, expired claims, failed hooks and empty Ready ([§23](#23-how-to-judge-it)) |
| `[:kanban, :push, :settings_changed]` | `count` | `mode` (`decisions`, `every`), `fields` (the names of the settings changed), `via` | push opt-in, and people turning push off ([§23](#23-how-to-judge-it)) |
| `[:kanban, :status, :viewed]` | `count` | `surface` (`targets`, `target`, `goals`, `goal`), `via` (`ios`, `android`) | how often the status screens are opened, to test the reason for [decision 13](#24-decisions-needed) |
| `[:kanban, :decisions, :built]` | `duration`, `count` | `source` (`api`, `channel`) | the cost of Now |
| `[:kanban, :api, :outdated_app_refused]` | `count` | `platform` | who is stuck below the minimum |

- **Following the rules in [`docs/telemetry.md`](../telemetry.md#naming-rule).** Each name is `[:kanban, domain, past_tense_action]` with a singular domain. Metadata carries only row ids, fixed labels, field names and counts, never a title, a target name or notes. A metric's tags come only from the [tag rule](../telemetry.md#tag-rule)'s list, such as `via`, `source`, `reason`, `surface` and `kind`, and never from an id.
- **When the decision event fires.** A person's first action on a decision emits it, from the app or the web: approve, request changes, move, promote or reply. `wait_seconds` runs from the decision's `since` ([§7.4](#74-decisions-api)). `task_id` is left out for `ready_empty`, which has no task.
- **Where the status event comes from.** The four status endpoints emit `[:kanban, :status, :viewed]`, so a pull to refresh counts as a view.

- **Request telemetry.** The `/api/me/*` routes are covered by the existing API request telemetry through `ApiTelemetry` in the new pipeline.
- **The docs.** After changing the catalog, refresh the event reference in `docs/telemetry.md`; `test/kanban/telemetry_docs_test.exs` fails until it matches.

---

## 17. Translations, accessibility and dark mode

- **Every visible string** in both apps, every server-built push text, and every new web string (the device list, the confirmation page and the push settings) is in gettext. Each is translated into de, en, es, fr, ja, pt and zh in the same task. Run `mix gettext.extract --merge` and check for new fuzzy entries.
- **Push text** is built on the server in the device's locale, so a notification arrives in the language the phone uses even when the web account is set to another. A regional tag falls back to its base language (`de-AT` is German, `pt-BR` Portuguese, `zh-Hant-TW` Chinese) and a language Stride is not translated into falls back to English (`ko`), through `Kanban.Locales.resolve/1`.
- **Layouts survive longer translations.** German and Portuguese labels run long, so the screens are checked at the largest text size in German.
- **Dark mode on the new web pages** follows [`docs/dark-mode-contract.md`](../dark-mode-contract.md), with `mix dark_mode.scan` as part of precommit.
- **Status values arrive as data, not text.** The server sends a target's status as an enum, `on_track`, `at_risk`, `missed` or `complete`, and the risk reason as structured data ([§7.10](#710-boards-tasks-agents-and-capture)). The app shows the web's labels, "On-track", "At-risk", "Missed" and "Complete" (`delivery_health_band.ex:172-175`), and the risk explainer's sentences, as copies in its `mobile` strings. They're translated with the web's, so the two never read differently.
- **Accessibility:**
  - every control has a label;
  - verdict pills say their state in words ("Patterns failed"), not by colour only;
  - status pills say their status in words ("At-risk");
  - progress bars read their counts, for example "4 of 9 done, 1 in review, 2 in progress";
  - the diff reads line by line with "added" or "removed";
  - nothing depends on swipes alone.

---

## 18. Docs

- **A user guide,** `docs/mobile-apps.md`: what the apps do, signing in, notifications and quiet hours, reviewing on a phone and the size limit, the status screens (targets, a target's goals, a goal's tasks and the goals list, and who can open a target), devices and revoking them, and the Organization plan.
- **API reference:** `docs/api/` pages for the `/api/me` endpoints and the OAuth flow, linked from `docs/api/README.md`. They say the endpoints are for the Stride apps, not for agents.
- **Telemetry:** `docs/telemetry.md`, as in §16.
- **The developer README:** a mobile section with the Mac, Xcode, JDK and Android SDK setup, and how to run each app against a local server.
- **The release notes:** CHANGELOG entries for the backend changes as they ship, and for each app release.
- **The roadmap:** ROADMAP moves *Native mobile apps* from Planned to In progress when Phase 1 starts.
- **The docs index:** every new doc under `docs/` gets an entry in `docs/README.md`. Links follow [`docs/doc-link-contract.md`](../doc-link-contract.md).

---

## 19. Testing strategy

### 19.1 Backend (ExUnit)

- **OAuth:**
  - PKCE mismatch;
  - a reused code;
  - an expired code;
  - a wrong redirect URI;
  - refresh rotation;
  - reuse detection revoking the family and the device;
  - a disabled user;
  - a revoked device;
  - an Organization requiring two-factor for a person without it;
  - an agent token refused on `/api/me/*`, and a device token refused on agent routes.
- **Decisions:**
  - each kind appears and clears under its rule;
  - holds-up counts with chains, cycles, archived tasks, the depth limit and the cap;
  - the order;
  - boards the person can't see never show;
  - the free-board plan check.
- **The review API:**
  - approve and request changes through the existing `Reviews` functions;
  - 409 for already decided and for resubmitted;
  - idempotent retries;
  - the guard at 10 and 11 files, 500 and 501 lines, and a capped diff;
  - a tablet approving a large change;
  - a missing, wrong, reused or expired signature, each refused with an `:approval_signature_rejected` audit row;
  - audit rows for web and app.
- **The diff highlighter:** Elixir, HEEx and an unknown language; a hunk starting inside a string; caching by diff hash.
- **Channels:** `Phoenix.ChannelTest` for join, the coalesced rebuild, re-subscribing after `board_access_changed`, and the disconnect on revoke.
- **Push:**
  - the worker against a Mox `Kanban.Push.Adapter`;
  - modes as presets for the switches, and the "decision still open" check skipped for update events;
  - quiet hours follow `user_push_settings.time_zone`, not the device's, across daylight-saving changes;
  - collapse keys: the decision id for decisions, `event_type:subject_id` for updates;
  - `device_nonces` rows expire and the sweep deletes them;
  - the morning summary;
  - dead-token cleanup;
  - holding a push for an already-resolved decision;
  - a payload test that fails if a title field ever carries a summary, a reason or notes.
- **The contract:** the extended OpenAPI contract test, plus the fixture schema test.
- **The generators:** the tokens and strings staleness tests, and a missing translation in one locale.
- **Status:**
  - a target's status matches the web's for the same viewer time zone, including across the local day boundary (D123);
  - targets and goals on boards the person can't see never show;
  - the plan check: a person without paid access gets the locked answer on every status endpoint;
  - the targets list shows targets the person doesn't own, with `owner` false; `can_open` is true exactly when the detail answers 200, and the detail answers 404 to anyone but the owner and those who can reach every member goal's board;
  - a goal on a Free board is left out of the goals list and a target's goal rows;
  - the risk reason appears only for an at-risk target with stalled goals or a slipped estimate, and never for a missed one;
  - a goal's header counts match its target row when some done tasks are archived, and `archived_done` counts them;
  - a goal's tasks are grouped in the web's order;
  - the goals list covers every board the person can see, across workspaces, and none they can't, and `no_target` returns only goals outside every target.
- **Telemetry:** each new event through `Kanban.TelemetryHelpers.attach_telemetry/2`.

### 19.2 iOS

- **Unit tests:** Swift Testing for view models and StrideKit, against the shared fixtures: refresh on 401, the 426 update screen, offline states, and the 409 states.
- **Snapshot tests:** each screen in light and dark, at the default and the largest accessibility text size, on an iPhone and an iPad.
- **UI tests:** XCUITest for sign-in (against a stub authorization page), approve (with a simulated Face ID match and no-match), request changes, the large-change guard, and promote to Ready. `performAccessibilityAudit()` runs on each screen.

### 19.3 Android

- **Unit tests:** JUnit and Turbine for view models and `core`, against the shared fixtures.
- **Screenshot tests:** Roborazzi (or Paparazzi) in light and dark, at 100% and 200% font scale, on a phone and a tablet.
- **UI tests:** Compose UI tests for the same flows as iOS, with `BiometricPrompt` faked behind an interface. Accessibility Test Framework checks run on each screen.

### 19.4 Exploratory and beta

- **Exploratory charters** before the beta: the token lifecycle (sign-in, refresh, revoke, two devices), approving at the guard boundaries, Now under rapid change (two reviewers on one task), push during quiet hours after the phone changes time zone (quiet hours stay on `user_push_settings.time_zone`, while target status follows the device), and offline-then-online on the review screen.
- **The beta:** with the first Organizations, through TestFlight and a Play closed test, before the stores.

---

## 20. Phased delivery

**The order:** Phase 1 ships in three parts, each its own goal. The backend comes first and is useful on its own. iOS follows, then Android with the same scope.

### Phase 1a — Backend

0. **Fix the Review wait metric** to measure `review_requested_at → reviewed_at`, and start collecting a baseline ([§3.6](#36-metrics-review-wait-reads-as-zero-today)). This is a defect on its own; do it now, whatever happens to the apps.
1. `Kanban.Devices`: the tables, OAuth authorize (with the confirmation page), token and revoke, `AuthenticateDeviceToken`, the version plug, and `GET /api/me`.
2. Devices on `/users/settings` and on the Organization members page, with revoke and the device audit events.
3. The review API: detail, approve, request changes, the 409 rules, idempotency, the approval challenge and signature, `MobileGuard`, and the review audit events for web and app.
4. `Kanban.Reviews.DiffHighlighter` (Makeup) and the file endpoint.
5. `Kanban.Decisions` with holds-up ranking, and `GET /api/me/decisions` and `/reviews`.
6. Boards, column reads, promote with `needs_review`, task detail, comment, move to Backlog, capture with `created_via`, the agents endpoint, the status endpoints for targets and goals with their new fields ([§7.10](#710-boards-tasks-agents-and-capture)), and the universal-link and App Links site files ([§6.20](#620-routes-where-a-tap-opens)).
7. `UserSocket` with the `me:inbox` and `me:agents` channels.
8. Push: Pigeon, `Kanban.Push`, `PushWorker`, the `push` preference column, `user_push_settings`, quiet hours with the summary job, the web preferences page, the lock-screen policy, and `device_nonces` with its sweep job.
9. The OpenAPI additions, `deviceAuth` in the contract test, and the fixtures with their schema test.
10. Telemetry events and `docs/telemetry.md`.
11. The monorepo groundwork:
    - the `mobile/` skeleton with its `CLAUDE.md` files;
    - `mix mobile.tokens`, `mix mobile.strings` and `mix mobile.api` with staleness tests;
    - the `mobile` gettext domain;
    - CI `paths-ignore` and the `ios.yml` and `android.yml` workflows;
    - `.dockerignore` and `.gitignore`.
12. Docs: the API reference, `docs/mobile-apps.md` (marked as coming), and the CHANGELOG.

### Phase 1b — iOS and iPadOS 1.0

1. The project from `project.yml`, StrideKit with the generated client, `AuthStore`, `APIClient` with refresh and the version header, and sign-in (§6.1).
2. The design system from the generated tokens and strings, and shared views (pills, cards, avatars and the diff line).
3. Now with the live channel, the cache and its states (§6.3).
4. Review, the flagged file, the approval key and approve, request changes, and the large-change guard (§6.4–§6.8).
5. Boards and promote (§6.9), Agents (§6.10), the status screens (§6.16–§6.19), New task (§6.11).
6. Push registration, notification categories, the service extension, the onboarding prompt, and the routes for push, widget and web-link taps (§6.2, §6.13, §6.20).
7. Settings (§6.12) and the widget (§6.13).
8. The iPad split layout, the review workspace and keyboard shortcuts (§6.15).
9. The accessibility and localisation pass, snapshot tests in both themes, and UI tests.
10. TestFlight beta with the first Organizations, then App Store review and release.

### Phase 1c — Android 1.0

Phase 1c starts when the iOS beta is with the first Organizations ([decision 3](#24-decisions-needed)). It runs the same ten steps on Android: Gradle modules, the generated Kotlin client, AppAuth, the design system, then Now, Review, Boards, Agents, the status screens, New task, push channels, Settings, the Glance widget, the tablet layout, the quality pass, then a Play internal test, a closed test and production.

**What the backend doesn't change for Android.** Android adds only FCM credentials, its data-only push message ([§7.8](#78-push-delivery)) and Play-specific store work. If a screen needs a server change during Phase 1c, it's made contract-first, and both apps are updated in the same task.

**Turning this into Stride work.** Each phase becomes a Stride goal with one task per numbered item, split further where an item is larger than about three hours. Each Phase 1b and 1c task names the design screen it builds.

---

## 21. Not in Phase 1

The rows marked 1.1 are planned in [Native Mobile Apps 1.1: Plan](NATIVE-MOBILE-APPS-1.1-PLAN.md), with the goals and tasks that build each, the order and the decisions still to be confirmed.

| Feature | When | Why it waits |
|---|---|---|
| Goal progress outside the app: Live Activity on iOS, a progress notification on Android | 1.1 | needs the server's push-to-update path |
| Bug capture with a screenshot or photo and markup | 1.1 | needs JSON upload on the attachment pipeline (`lib/kanban/attachments/pipeline.ex:78`); today the API can only download (`router.ex:243`) |
| Request changes from the notification's text field | 1.1 | 1.0 keeps every decision on the review screen |
| Org-set approval limits for each device class, with App Attest and Play Integrity | 1.1 | 1.0 has one fixed limit |
| The live agent view in both apps: signal light, current step and time in it, sessions between tasks | 1.1 | needs Phases 6 to 10 of the live agent view on the server; see [§21.1](#211-the-live-agent-view-in-the-apps-11) |
| Decisions made offline and sent later | 1.2 | needs a stale-decision design |
| More widgets (target status, weekly throughput), the share sheet | 1.2 | |
| Siri and Shortcuts, App Actions | 1.2 | |
| Notes on a line of the diff, pen notes, drag and drop between columns, several windows | Stage 3 | tablet work beyond the review workspace |
| Planning mode, mission control, showing on a TV | Stage 3 | |
| The watch | later | |
| Syntax highlighting in the web review | separate task | can reuse the highlighter from §7.6 |

### 21.1 The live agent view in the apps (1.1)

**The tasks that build this section are in [the 1.1 plan](NATIVE-MOBILE-APPS-1.1-PLAN.md#21-the-live-agent-view).** The server sends five states since W3440: the four of the live agent view and `waiting_for_you`, for an agent that waits for its user. The apps keep the row order the server sends. How they draw the fifth state is still proposed ([decision 3 of the plan](NATIVE-MOBILE-APPS-1.1-PLAN.md#102-proposed)).

Phase 11 of the live agent view ([`LIVE-AGENT-VIEW-DESIGN.md` §23](LIVE-AGENT-VIEW-DESIGN.md#23-phased-delivery)) is the app side of that effort. Decided on 2026-12-16: it is not built with the live agent view. It ships in the **mobile 1.1 release stream**, as part of an app release of each app. The contract changes are those of [`LIVE-AGENT-VIEW-DESIGN.md` §13.4](LIVE-AGENT-VIEW-DESIGN.md#134-the-mobile-apps), restated here so the 1.1 work can be planned from this document.

**It starts after Phase 10 of the live agent view (goal G653).** By then the server records workflow steps (Phase 7) and hook outcomes (Phase 8), tracks sessions between tasks (Phase 6), and the web uses the names Active, Quiet and Silent (Phase 10). None of it is a plan feature: the live view is free on every plan.

**What 1.0 already gets with no app release.** The apps render what the server sends, so these reach them before 1.1:

- the roster fixes of Phase 1: the right agent on each task, subagents rolled up to their parent's name, and Working counted by claim;
- the heartbeat rule of Phase 5: an agent that sends heartbeats is flagged `stuck` only after 30 minutes without a signal, not 60 minutes after its newest timestamp;
- Phase 6's count: `agents_working` includes sessions between tasks (`after_review`, `after_goal` or a retro).

An agent between tasks is counted in "Working now". `status` keeps its existing values (`working`, `waiting`, `idle`) that the shipped apps decode, so for app versions below 1.1.0 the server sends `working` for such an agent, with the text *Between tasks* in its row (W3414). From 1.1 on it stays `idle`, and the app shows the session from `between_tasks`.

**What 1.0 already has of 1.1, as text** (goal G675, W3412 to W3416). For app versions below 1.1.0 the server writes the state into the title of `current_task`, in the device's language, so these parts of the screen changes below reach the released apps without a release:

- the workflow step, without the time in it;
- a failed hook, a silent agent and an agent that waits for its user, as words in place of a light;
- a session between tasks, with what it runs, and *Finished today* for an idle agent;
- the order of the rows, with the agents that need someone first, and the channel pushes when a step, a wait or a silence changes.

What is left for 1.1 is to show these itself: the signal light and its colours, the time in the step, and Quiet, which 1.0 has no text for. Folding the idle agents away is goal G663.

**Switches for two pushes come with 1.1.** `agent_hook_failed` and `agent_silent` push since W3417. The iPhone app has a switch for each and opens Agents on a tap since W3454; on Android they are turned on from the web until W3472 does the same there ([§7.9](#79-notification-settings-for-push)).

**The release that shows the live fields itself must be the configured version.** `Kanban.Devices.AppPolicy.live_agents_versions/0` (1.1.0 for each platform, or what `STRIDE_IOS_LIVE_AGENTS_VERSION` and `STRIDE_ANDROID_LIVE_AGENTS_VERSION` say) decides which app gets the text. If the live view ships in another version, set that version there first: an app below it that shows the state itself would show it twice, and an app at or above it that does not would show none. Change `@released_version` in `KanbanWeb.AgentsLive.AppsView` with each release too, since it is what the web shows a person with no device.

**Contract changes.** All are additive, on `GET /api/me/agents` and the `me:agents` channel ([§7.7](#77-live-updates)). No key is removed or renamed, so a 1.0 app keeps working against a 1.1 server.

| Change | Detail |
|---|---|
| `agents` stays one entry per agent | Rows are keyed by owner and name, so two entries with one name would collide. |
| New `current_tasks` | One per claimed task: `identifier`, `title`, `via` (the subagent part of the claimer's name, or null), `step`, `step_started_at`, `signal`, `last_signal_at`, `failed_hook` and `waiting` (the `kind` of the wait, `permission` or `question`, and its `started_at`, or null). The step fields are null when the plugin sends no signals. A task in Review keeps its step, as a rule `review_gate`. `current_task` stays. |
| New `signal` on the agent | Its worst task's: `waiting_for_you`, `failed`, `silent`, `quiet` or `active`, in that order, or null when none has one. |
| New `live_reporting` on the agent | False for an agent whose plugin sends no signals, and for an idle one. |
| `stuck` stays | True when any current task is Silent (an agent sending heartbeats) or past the 60-minute rule (an agent on an older plugin). |
| New `between_tasks` | A list of the agent's sessions between tasks, each with `activity` and `last_signal_at`. The session key is never sent. |
| New `signal_minutes`, once per answer | The Quiet and Silent thresholds, `quiet` and `silent` (2 and 30 minutes by default; configurable on the server). |
| Channel pushes | On a claim, a completion or a step change, when a task goes silent, and when a heartbeat is the first of its claim or ends a Quiet or a silence (W3441). Never on every heartbeat, and not when a task turns Quiet. |
| Hook outcomes | `failed_hook`, the name of the hook that failed, and the signal `failed`. The command that failed is never sent, and no hook output exists to send. |

**Screen changes.** The Agents screen ([§6.10](#610-agents-goal-progress)), and the status list on a tablet ([§6.15](#615-tablet-review-workspace)), change in four ways:

1. **Each row gets a signal light** with the web's states ([`LIVE-AGENT-VIEW-DESIGN.md` §10.1](LIVE-AGENT-VIEW-DESIGN.md#101-signal-states)):
   - Active is green;
   - Quiet is amber;
   - Silent is grey;
   - Failed is red;
   - Waiting for you, for an agent that waits for its user, is the fifth state the server sends. Its look is proposed, not decided ([decision 3 of the plan](NATIVE-MOBILE-APPS-1.1-PLAN.md#102-proposed)).

   The rows keep the server's order: waiting for you, failed, silent, waiting for review, in Doing, between tasks, idle.

   The app moves a task from Active to Quiet to Silent as time passes. It works this out from `last_signal_at` and the thresholds, with no push.
2. **The status chip shows the workflow step and the time in it**, such as "W2711 · running checks · after_doing · 4 min", in place of the column and time on task. This closes the hook-chip gap that §6.10 records.
3. **Silent replaces Stuck** for agents that send heartbeats. Agents on an older plugin keep Stuck, with a "No live reporting" label.
4. **A session between tasks gets its own row:** "Between tasks · after_review", for example.

**Rules the work follows:**

- both apps change in the same task as the contract (`priv/openapi/stride-api.json`, then `mix mobile.api`);
- the server part ships before either app;
- the apps decode every new field as optional;
- the step names and signal states go in the `mobile` gettext domain in all seven locales;
- the signal light has an accessibility label, because colour alone carries no meaning to a screen reader;
- every change is checked in both themes.

**Not in 1.1.** These stay web-only:

- the live agent panel's step tracker, hooks list and activity log;
- the Wall view;
- the Release, Comment and Follow actions.

---

## 22. Risks

- **Approving without looking.** This is the main risk. The mitigations:
  - verdicts first;
  - the server-enforced size limit;
  - a biometric-protected approval key;
  - an audit entry naming the device;
  - the measure in §23 that compares later change requests on phone and web approvals.
- **The guard trusts the app's device class.** A modified app could claim to be a tablet. In 1.0 the approval key still proves which device approved, and the audit log records it. 1.1 adds App Attest and Play Integrity, which a phone must pass to get a limit an Organization raised. The claim itself is still trusted for everything else, so an Organization that wants a bound on every device sets a tablet limit too, which 1.1 makes possible.
- **Too many notifications.** If every event pushes, people mute the app within a week. The mitigations:
  - "Decisions only" is the default;
  - pushes are collapsed per decision;
  - quiet hours end with a single summary;
  - resolved decisions aren't pushed.
- **A target's status push runs on its owner's day, not the phone's.** `TargetStatusWorker` derives status in the owner's `user_push_settings.time_zone`, and in UTC when there is none (W3453; until then it was UTC for everyone). The status screens use the device's local time ([§6.16](#616-targets-status-at-a-glance)). So while the phone is in another zone than the settings, a `target_status_changed` push can arrive hours before or after the badge on the phone changes. The mitigations:
  - the push is an update event, off by default and on only in "Every event" or by its own switch ([§7.9](#79-notification-settings-for-push));
  - the push opens the Target, which derives the status fresh in local time, so the person sees the current status, not the push's;
  - a change of zone alone never sends a second push about the same slip ([the day a status is judged on](../dates-and-times.md#the-day-a-status-is-judged-on)).
- **Two clients to maintain.** Every API change, string and policy now has two more consumers. Contract-first changes, generated clients, generated tokens and strings, and the staleness tests keep that cost down.
- **Old app versions.** A store release can't be rolled back like a deploy. The API stays additive, and the minimum version is a last resort.
- **App store review** slows fixes compared with the web. Keep logic on the server where it's cheap, such as the guard, the ranking and the push text.
- **Competing with sales time.** Phase 1a task 0 is worth doing now. The rest should start when the baseline shows real waits ([decision 12](#24-decisions-needed)).

---

## 23. How to judge it

**Before:** four weeks of baseline from the fixed metric (task 0), on the boards of the beta Organizations.

**After,** comparing boards whose reviewers use the app with the baseline and with boards whose reviewers don't:

Each measure names its source.

- **The median and 90th-percentile Review wait,** `review_requested_at → reviewed_at`. Source: `fetch_review_wait_times` in `Kanban.Metrics` once task 0 fixes it ([§3.6](#36-metrics-review-wait-reads-as-zero-today)).
- **Time from `claim_expired`, `task_unclaimed` or `after_goal_failed` to the first action on that task.** Source: `wait_seconds` on `[:kanban, :decision, :acted_on]` ([§16](#16-telemetry)). The baseline, from before the event exists, is the notification's `inserted_at` to the task's next `task_history` row.
- **Time Ready sits empty while an agent is idle.** Source: `wait_seconds` on `[:kanban, :decision, :acted_on]` with `kind: ready_empty`. Nothing records it today, so it has no baseline and is measured from launch.
- **The share of approvals made on a phone,** and how often changes are later requested, or a defect is filed, against tasks approved on a phone compared with on the web. If phone approvals do worse, the guard needs tightening. Source: the `:review_approved` and `:review_changes_requested` audit rows, by `via` and `task_id` ([§9.5](#95-audit-log)). A defect has no link to the task it's about, so defects are matched by hand.
- **How often the guard refuses a phone approval,** and how often that review is then finished on a tablet or the web within the hour. Source: `[:kanban, :review, :phone_approval_refused]`, joined by `task_id` to the next `:review_approved` audit row.
- **Push opt-in, and how many people turn push off within two weeks.** Source: `[:kanban, :push, :settings_changed]` and the `push_token` on `user_devices`.
- **How often the status screens are opened,** to check the reason for [decision 13](#24-decisions-needed). Source: `[:kanban, :status, :viewed]`, by `surface`.
- **Organizations that name the app as a reason to buy.** Source: the sales notes for each Organization; there's no telemetry for this.

---

## 24. Decisions needed

Decisions 1 to 13 were decided on 2026-11-15; decision 13 was added after the first twelve. Decisions 14 to 16 were decided on 2026-11-23: they are questions from the Phase 1a security review that need no change, recorded so the reason stays written down ([§9.6](#96-security-review)). Decision 17 was decided the same day, from the same review, and does change the approval challenge. Decision 18 was decided the same day too, and binds an approval's `Idempotency-Key` to its signature. Decision 19 was decided the same day as well, and adds a `www-authenticate` challenge to every `401` the agent API and the person API send. Decision 20 was decided the same day, and adds the plan to the checks a review decision runs again under the task's row lock. Decision 21 was decided the same day, and caps the notes of a request for changes at 10,000 characters. Each row keeps the question and records the choice and the reason.

| # | Decision | Outcome |
|---|---|---|
| 1 | Build an installable web app with web push first, as the analysis suggested, or go straight to native? | **Decided (2026-11-15): native, after Phase 1a.** Ship 1a and collect the baseline first, and stop after 1a if waits are already short. Reason: a web app can't do biometric-signed approvals or a widget, and iOS web push needs a home-screen install, so it would not prove the phone flow. |
| 2 | Organization only, or a read-only app for Free users to discover the plan? | **Decided (2026-11-15): Organization only.** Free users can sign in and see the locked panel. Reason: it matches how notifications are gated, and it keeps Phase 1 to one access rule with no read-only mode to build and test. |
| 3 | How long after iOS 1.0 should Android 1.0 ship? | **Decided (2026-11-15): start Phase 1c when the iOS beta is with the first Organizations.** Reason: the screens are settled by then, the backend is shared, and Android doesn't fall far behind. |
| 4 | A server-verified approval key, or a biometric check in the app only? | **Decided (2026-11-15): the approval key.** Reason: it's a small amount of work, and it makes "approved with a biometric on this device" something the audit log can prove, which an in-app check can't. |
| 5 | Quiet hours: drop held pushes, or send one summary when they end? | **Decided (2026-11-15): one summary push when quiet hours end.** Reason: silence overnight shouldn't mean the morning starts with no signal, and one summary avoids a burst. |
| 6 | Captured tasks: add a `draft` flag, and refuse to promote drafts from the phone? | **Decided (2026-11-15): no draft flag.** Captured tasks are ordinary Backlog tasks with `created_via: "mobile"`, and the phone can promote them. Backlog tasks already can't be claimed (§3.3), so the person who moves a task to Ready decides when it's ready. |
| 7 | Who sees a review on Now: everyone who can review the board, or an assigned reviewer? | **Decided (2026-11-15): everyone who can review the board,** as `/review` works today. Reason: it needs no new data. Assigned reviewers are a separate feature, outside Phase 1. |
| 8 | Include the Organization setting that hides titles in notifications in 1.0? | **Decided (2026-11-15): yes, in 1.0** (`hide_titles_in_notifications`, [§9.4](#94-what-a-notification-and-the-widget-may-show)). Reason: it's small, titles can leak customer or project names onto a lock screen, and security buyers will ask. |
| 9 | Show a failed `after_goal` hook's output on the phone? | **Decided (2026-11-15): follow the web.** Show the exit code and duration, plus the output only if the web goal page shows it, with the same redaction. Never in a push. No web page shows the output today, so 1.0 shows the exit code and duration only. Reason: the output can hold secrets or internal paths, and the phone shouldn't be a new way to see it. |
| 10 | Request changes leaves the task in Review today (§3.2). Should the phone copy say "back in Doing", or match what happens? | **Decided (2026-11-15): match what happens.** The copy says the task is waiting for the agent to pick up the changes. Reason: "back in Doing" would be wrong, and the web board would contradict the phone. Changing where the task goes is a separate workflow decision. |
| 11 | Which languages does the diff highlighter cover at launch? | **Decided (2026-11-15): Elixir, HEEx, Erlang, JavaScript and CSS,** only where the Makeup lexer is maintained; plain text otherwise. Reason: each lexer is a dependency to keep up, and plain text still reads fine for the rest. |
| 12 | Start the backend now, or after the five-Organization sales goal? | **Decided (2026-11-15): task 0 now.** The rest of Phase 1a starts when the baseline shows real waits on paying boards. Reason: the metric is a defect worth fixing anyway, and gating the rest protects sales time until the waits are proven. |
| 13 | Add a status section to Phase 1: targets, then a target's goals, then a goal's tasks, each matching the web, plus a list of every goal? | **Decided (2026-11-15): yes, in Phase 1, inside Agents,** behind a switch with Agents, Targets and Goals ([§6.16](#616-targets-status-at-a-glance)–§6.19). The screens are read-only, refresh by pulling, and have no live channel in 1.0. Access follows the web: the targets list shows every target with a member goal on a board the person can see, but only a target's owner can open its detail, as `/targets/:id` is owner-only. Others see the row without a chevron and reach its goals from the Goals list. Lists span every board the person can see; the app has no current workspace ([§5.1](#51-one-navigation-on-both-platforms)). Reason: high-level status is what a person checks most between decisions, and the web already shows targets on `/agents`. The backend reuses `DeliveryRollup.build/2`, `Kanban.Targets` and the goal page's functions for three read endpoints, plus a few new fields ([§7.10](#710-boards-tasks-agents-and-capture)). The goals list needs one new query, because no web page lists every goal. The cost is four read endpoints and four screens. The goals list was added because a goal with no target would otherwise drop off the phone once agents leave it. This widens the metrics non-goal in [§1](#1-goals-and-non-goals). **Revised (2026-12-01, W2975):** the detail follows the viewer rule W2961 gave the web's `/targets/:id`: its owner and, read only, anyone who can reach the board of every member goal, archived goals included, get the Target, with `owner` false for a viewer. Everyone else still gets 404, never 403. Every Targets list row carries `can_open`, so the app shows a chevron on exactly the rows that open. Editing, archiving and goal assignment stay owner-only, as do the `target_status_changed` push and the target status email. |
| 14 | Should removing a member from an Organization revoke that member's devices? | **Decided (2026-11-23): no.** Removal leaves the member's devices signed in. Reason: a device belongs to the person, not to the Organization, and removal already ends the Organization's board access, so the device can't reach that Organization's boards afterwards. The person can still revoke it, and an org-admin can revoke a member's devices before removing them ([§7.1](#71-sign-in-for-a-device)). |
| 15 | Should the server refuse the high-s twin of a valid ECDSA approval signature? | **Decided (2026-11-23): no, it's accepted.** Reason: each approval nonce is single-use ([§7.5](#75-review-api)) and signatures are never stored, so a second valid form of the same signature can't approve anything a second time. Any future use of a signature as an identifier, such as storing it or deduplicating on it, must normalize it to low-s first. |
| 16 | Keep the private-use redirect scheme for sign-in, or move to a claimed `https` callback? | **Revised (2026-12-08): move to the claimed `https` callback in Phase 1.** It was decided on 2026-11-23 to keep the scheme, since PKCE is mandatory ([§9.1](#91-sign-in)). Finding C2 of the 2026-12-08 review showed PKCE does not stop another app that registers the scheme and starts its own sign-in. W2963 to W2966 moved the server, the iOS app (from iOS 17.4) and the Android app (from its first release) to the HTTPS callback; the scheme stays accepted for iOS 17.0 to 17.3 and Android debug builds against a local server, and is retired once no sign-in uses it. **Revised (2026-12-30):** version 1.1 of the iOS app needs iOS 17.4 and no longer sends or accepts the scheme (W3457, [the 1.1 plan](NATIVE-MOBILE-APPS-1.1-PLAN.md#10-decisions)); the server still accepts it for version 1.0 on iOS 17.0 to 17.3. |
| 17 | Should the approval challenge cover the task fields the review screen shows, as well as the submission? | **Decided (2026-11-23): yes.** The fingerprint covers the title, description, priority, time spent, and the task's own acceptance criteria and security considerations, as well as the completion fields it already covered ([§7.5](#75-review-api)). An edit to any of them during the challenge's 2 minutes refuses the approval, and the app fetches a fresh challenge. An edit reverted before the approval still approves, because the fingerprint is the same again. **Revised (2026-11-23):** the fingerprint also covers the status of each section verdict the screen shows, and it binds what the screen rendered, not the task when the challenge is issued: the review detail returns it as `review_fingerprint`, the challenge request must send it back, and the server answers `400` when it is missing or malformed and `409 edited` when it differs from the task's. So the apps send that field when they ask for a challenge. The signing string and `signing_version` don't change. A challenge issued before this change is voided when it ships, which costs at most a fresh 2-minute challenge. Reason: a signed approval must cover what the reviewer was shown, or an edit after the challenge is approved unseen. The description isn't on the review screen today ([§6.4](#64-review-verdicts-first)), but it is bound too, so a later screen that shows it is covered. Fields that change on unrelated writes (`updated_at`, `position`) and fields the screen doesn't show (such as `why` and `complexity`) are left out, so they never void a challenge. The board name, the goal title and the titles of held-up tasks belong to other records and are not bound. |
| 18 | An approval retried with the same `Idempotency-Key` within 24 hours is answered with the stored 200 without its signature being checked, so a resend with a bad signature gets the 200 too. Check that the review is still current on a replay, or bind the key to the signature? | **Decided (2026-11-23): bind the key to a hash of the original signature,** as a request for changes' key is bound to its notes, and keep replays as a record of the past result, with no check that the review is still current ([§7.5](#75-review-api)). An identical retry, with the same nonce and signature bytes, still replays the first 200, so a response lost on the way back still never turns into a 409. A resend with other signature bytes, or with none, is a new request: it runs its checks and is refused, as `409 already_decided` on a decided review or `422 signature_rejected` once its nonce is used. Only the signature's SHA-256 enters the binding, which is hashed again before it is stored, and neither the signature nor its hash is logged. The binding uses the signature's bytes as sent and does not normalize it to low-s, so the high-s twin of the first signature (decision 15) is a new request and is refused. That is the safe direction for the rule in decision 15: a twin that fails to match is checked in full rather than let through. Reason: a replay should only answer the exact request that was made. Binding the signature closes the bad-signature replay and keeps lost-response retries working, while a check that the review is still current would change what a replay is for. The apps must resend the same body when they retry, not a fresh challenge. |
| 19 | RFC 6750 section 3 says a Bearer-protected resource answers `401` with a `www-authenticate` challenge, and only SCIM sends one today. Should the agent API, `POST /api/mcp` and the person API send it too? | **Decided (2026-11-23): yes.** Every `401` from `KanbanWeb.Plugs.AuthenticateApiToken` (the agent API, `POST /api/mcp` included) and `KanbanWeb.Plugs.AuthenticateDeviceToken` (`/api/me`, [§7.1](#71-sign-in-for-a-device)) sends `www-authenticate: Bearer`, and `Bearer error="invalid_token"` when a token was sent and refused, whatever the cause. A device revoked while its request is in flight gets the same challenge, on a read (the plug) and on a write (`KanbanWeb.API.Me.FallbackController`). The header names no realm, never echoes the token and says no more than the body, so it discloses nothing new ([§9.6](#96-security-review)). The JSON bodies, which requests are refused, and the `403`, `429` and other non-`401` responses don't change, and SCIM keeps its own `Bearer realm="SCIM"`. No RFC 9728 discovery document is added. Reason: MCP and other HTTP clients use the challenge to tell "this route needs a token" from any other failure, and the RFC expects it. |
| 20 | A phone approval or request for changes checks the person's and the board's `:mobile_app` plan before it takes the task's row lock, and under the lock it re-checks access, the device and the review state, but not the plan. Should the plan be re-checked under the lock too? | **Decided (2026-11-23): yes.** `DecisionChecks.recheck_locked/4` checks the person's plan and then the board's after the access, device and state checks, inside the decision's transaction ([§7.5](#75-review-api)). It reads both from the database: the person's Organization membership as it is now, not the one the request's scope was built with, and the board's workspace as it is now. A downgrade committed before that read, including one committed while the decision waits on the row lock, refuses the decision with the same `{:plan_required, :mobile_app}` the earlier check returns, so the answer reveals nothing new. Replays keep their own plan check, which is unchanged. The plan rows aren't locked, so a downgrade committed after the re-check and before the commit still lets that one decision through. Reason: access and the plan should be checked with the same consistency, and a plan check made only before the lock can be raced. Locking the membership and workspace rows would make every decision wait on Organization edits, and the window that is left is a few milliseconds long. |
| 21 | The notes of a request for changes (`tasks.review_notes`) have no length cap: only the 8 MB body limit bounds them, and they go to the agent and into the task's history. Should they be capped? | **Decided (2026-11-23): yes, at 10,000 codepoints,** the task comment cap. `Kanban.Reviews.request_changes_review/3` refuses longer notes with `:review_notes_too_long`, so the web review page, the app ([§7.5](#75-review-api)) and any other caller enforce it, and the device API answers `422 {"errors": {"notes": ["should be at most 10000 character(s)"]}}` before its transaction, so the refusal stores no `Idempotency-Key`. Codepoints are counted, not bytes, and blank notes of any length are still refused as blank. The notes are refused, never truncated, and never echoed. The web form shows a counter, as a convenience only. Reason: one request should not be able to store megabytes that every agent and history view then carries, and 10,000 is already the cap on what a person can write in a comment. |


## Breakdown of goal G532:
Here’s a breakdown into seven increments, built from the dependencies between G532’s tasks. The order puts the review loop first: an agent finishes, the phone gets a push saying a review is waiting, and you approve it on the phone. Shortening the Review wait is the reason for the app, so that loop is the smallest thing worth shipping. Browsing boards and goals, live updates, and the contract work come after it.

## Increment	Tasks	When it’s done
1	Device sign-in	W2744, W2745, W2746, W2747, W2748, W2749	A device signs in with OAuth and PKCE, refreshes and revokes its tokens, and calls GET /api/me. Users can see and revoke their devices on /users/settings and the Organization members page. Every other endpoint depends on W2747.

2	Reviews from the phone	W2750, W2752, W2751, W2753, W2754, W2755	A phone can open a review, page through highlighted file diffs, and approve with a signed approval or request changes. Review audit events are written for web approvals too.

3	Decisions inbox	W2756, W2757, W2758	GET /api/me/decisions and GET /api/me/reviews return what is waiting on you, ranked by how much work each item holds up.

4	Push	W2769, W2770, W2767, W2768, W2771, W2772	Notifications reach APNs and FCM, with quiet hours, a summary push when they end, the web Push column, and the policy to hide titles. The review loop is complete at this point.

5	Rest of the person API	W2759, W2760, W2761, W2762, W2763, W2764, W2773	Boards, promote, task detail, comment, move to Backlog, capture, agents, goals and targets. Also the app-link site files and the decision.acted_on event.

6	Live updates	W2765, W2766	UserSocket with the me:inbox and me:agents channels.

7	Contract, docs, security gate	W2774, W2775, W2776, W2777, W2778, W2779, W2780, W2781	The mobile/ folder setup, the OpenAPI fixtures, mix mobile.api, the docs, and the final security review.

Notes on running it:

Increment 7’s first four tasks can run any time. W2774 to W2777 depend only on each other, so they can run alongside increment 1. One catch: W2777 changes priv/gettext/, and W2745 and W2749 do too, so don’t run W2777 at the same time as those two.
Inside an increment, the endpoint tasks run one at a time. Almost every endpoint task edits priv/openapi/stride-api.json. Increment 2 also shares review_controller.ex across all four of its endpoint tasks. Parallel runners in one checkout would collide on those files. The independent cores can still overlap: W2750, W2752, W2756 to W2757 and W2770 don’t depend on each other, so they can run alongside whichever increment is in progress.
Increments 3 to 6 can be reordered a little. Push needs increment 3 first, because W2771 depends on W2758. Increments 5 and 6 can swap, except W2766 needs W2761 from increment 5.
Each increment can be its own deploy, if the new routes are hidden. W2747 adds a :mobile_app plan feature. If the /api/me routes check it, half-built increments can go to production without users seeing them. Confirm that while doing W2747.
Don’t leave the security review of sign-in and approvals until the end. W2781 waits for all 36 earlier tasks, but increments 1 and 2 hold the riskiest code: tokens, PKCE and signed approvals. Have their task reviews run the deep security check as each one lands, so a design flaw shows up before 30 tasks are built on it.
Increment 4 is a natural stopping point. The design says to stop after Phase 1a if review waits are already short. After increment 4 you have the whole loop and can measure the Review wait before building the browsing features.