# Native Mobile Apps 1.1: Plan

**Builds on:** [Native Mobile Apps, Phase 1](NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md), whose [§21](NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md#21-not-in-phase-1) lists what waits for 1.1.

**Status:** plan. Decision 1 (iOS 17.4) and decision 5 (the Organization limits stay in 1.1) in [§10](#10-decisions) were confirmed on 2026-12-30; decisions 2 to 4 are proposed until the user confirms them. Goals, tasks and titles were read from the board on 2026-12-30.

**Date:** 2026-12-30.

Version 1.1 is one release of the iPhone and iPad app and one of the Android app, with the server work both need. This document says what is in it, which goal and task on the board builds each part, in which order, and what stays out. The board's tasks hold the detail; where a task and this plan differ, the task is the newer one.

---

## 1. What is in 1.1

Section 21 of the Phase 1 design gives five areas to 1.1. Each has a server part in goal G679 and a goal in each app:

| Area | Server (G679) | iPhone and iPad | Android |
|---|---|---|---|
| Live agent view ([§2.1](#21-the-live-agent-view)) | W3440, W3441 | G681: W3458, W3459 | G687: W3475, W3476 |
| Goal progress outside the app ([§2.2](#22-goal-progress-outside-the-app)) | W3446, W3447, W3448 | G682: W3460, W3461 | G688: W3477, W3478 |
| Bug report with a photo and markup ([§2.3](#23-a-bug-report-with-a-photo)) | W3443, W3444, W3445 | G683: W3462, W3463, W3464 | G689: W3479, W3480, W3481 |
| Request changes from the notification ([§2.4](#24-request-changes-from-the-notification)) | W3442 | G680: W3455 | G686: W3474 |
| Organization approval limits, with device checks ([§2.5](#25-organization-approval-limits-with-device-checks)) | W3449, W3450, W3451, W3452 | G684: W3465, W3466 | G690: W3482, W3483 |

The smaller fixes that come along are in [§3](#3-smaller-fixes-that-come-along). The design boards for all of it are drawn (W3438 and W3439), as new boards in the Stride Mobile 1.0 design artifact.

## 2. The five areas

### 2.1 The live agent view

The contract, the screens and the rules are in [§21.1 of the Phase 1 design](NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md#211-the-live-agent-view-in-the-apps-11). This plan changes two things in it, the fifth state and the row order, and names the tasks for two that are already there:

- **A fifth state.** The server also knows an agent that waits for its user (`waiting_for_you`). It is proposed as a state beside Active, Quiet, Silent and Failed ([decision 3](#102-proposed)), and W3440 adds it to §21.1 with the fields it sends.
- **The row order is the server's.** `Kanban.Agents.Wall.order_agents/1` puts agents in this order: waiting for you, failed, silent, waiting for review, in Doing, between tasks, idle. The apps keep that order. When an app ages a row to Silent by itself, it moves the row to the silent ones.
- **Quiet ends when the agent is heard again.** The apps move an agent from Active to Quiet to Silent on their own clock. §21.1 asks for a push when a heartbeat ends Quiet, and the server sends it since W3441: a heartbeat that comes more than the Quiet limit after the one before it pushes, within five seconds. Heartbeats closer together than the limit still push nothing, so an app that counts from the last signal it was sent can draw a working agent Quiet. W3458 and W3475 have to allow for that, for example by reading the list again before a row turns Quiet, as the web page does.
- **The two pushes get their switches.** `agent_hook_failed` and `agent_silent` could only be turned on from the web. W3454 gave the iPhone and iPad app a switch for each, and a tap that opens Agents; W3472 does the same for Android.

A failed hook is shown by name only. The command and its output never leave through the API.

### 2.2 Goal progress outside the app

A person follows a goal from its screen and sees its progress without opening the app: a Live Activity on the iPhone's lock screen, in the Dynamic Island and on the iPad's lock screen, and one notification that updates in place on Android. It shows the goal's title (its identifier when the Organization hides titles in notifications), how many tasks are done of the total, and how many are in progress, in review and blocked.

- The server keeps which device follows which goal, at most five for a device (W3446).
- It sends a message when the counts change, and at most one for each goal and device every 30 seconds (W3448), through the message types W3447 adds for Apple and Google.
- Following ends when the goal is finished, archived or deleted, when the person stops it, signs out or loses the board, and after 12 hours.

### 2.3 A bug report with a photo

The New task sheet takes one photo or screenshot, from the library or the camera. The person can draw on it with a pen and an arrow, and cover something private with a box. The marks are drawn into the picture that is sent, so what was covered is gone and not only hidden.

- The task is saved first and the photo is sent to it after, so a failed upload never loses the task. An `Idempotency-Key` makes a repeated send of the task (W3443) or of the photo (W3444) count once.
- The upload goes through `Kanban.Attachments` with its type check, size limits and storage quota. Its larger body limit applies to that route only.
- A task's attachments can be seen in its detail and in the review (W3445, W3464, W3481).

### 2.4 Request changes from the notification

The review notification gets a text field. The person writes what to change and sends it without opening the app; the phone must be unlocked first.

- The push names the submission it was made for (`review_requested_at`, W3442). If the task was submitted again meanwhile, the server refuses the notes, so they never land on a newer submission.
- When sending fails, a notification says so and opens Request changes with the text filled in.
- **A notification still has no Approve.** Approving stays on the review screen, behind Face ID or BiometricPrompt.

### 2.5 Organization approval limits, with device checks

Today a phone may approve at most 10 files and 500 lines, and a tablet any size. In 1.1 an Organization can set files and lines for phones and for tablets (W3451), on its security page (W3452):

- an empty value keeps today's rule, so nothing changes for an Organization that sets none;
- a lower limit applies to every device, and zero means that kind of device can't approve;
- a phone limit above 10 files or 500 lines counts only on a device that passed Apple's App Attest (W3449, W3465) or Google's Play Integrity (W3450, W3482). This is [decision 2](#102-proposed).

A failed or missing check takes nothing away: the device keeps 10 files and 500 lines, or the Organization's lower limit. The server decides at approval time, and the app only explains the limit (W3466, W3483). The boards show whether the Organization set the limit and which part of it is set (files, lines or both). W3451 sends both with the review answer and with a refusal.

The server side of Apple's check (W3449) and of Google's (W3450) is built and described in [the device routes](../api/me_devices.md#check-a-device). The limits themselves (W3451) are built and described in [Approval limits](../organization-security-policies.md#approval-limits), and read the result. An org-admin sets them on the security page (W3452). The review answer and the refusal carry `device_limits`: `max_files` and `max_changed_lines`, each absent (`null`) when there is no limit, and who set each (`organization` or `stride`).

Both checks need a step in the store accounts that only the user can do: switching App Attest on for the app in Apple's developer account, and linking Play Integrity in Play Console ([the steps](../android-release.md#7-turn-on-play-integrity)).

This area stays in 1.1 and is built last ([decision 5](#101-confirmed)).

## 3. Smaller fixes that come along

| Fix | Server | iPhone and iPad | Android |
|---|---|---|---|
| Idle agents not seen in 24 hours fold under one line | W3365 | W3366 | W3367 |
| The Agents heading counts only open goals | | D636 | D637 |
| A tap on a notification opens the app | | D606 | |
| Notifications can be turned on after Not now | | D607 | W3473 |
| Settings links the privacy policy and how to delete an account | | W3456 | in 1.0 |
| Three faults Android already fixed: a stale time zone after a flight, Approve enabled before the review is read again, and the wording of a change with no changed lines | | D635 | in 1.0 |
| One sign-in path, over the `https` callback only | W3471 | W3457 | in 1.0 |
| A target's status push uses its owner's time zone, not UTC | W3453 | | |

W3457 and W3471 follow [decision 1](#101-confirmed).

## 4. The goals and tasks

### 4.1 Server: G679

*Mobile 1.1 - Web app: Give the apps what version 1.1 needs*

| Task | Title |
|---|---|
| W3437 | Write the plan for version 1.1 of the mobile apps |
| W3438 | Draw the 1.1 boards for the live agent rows and the settings |
| W3439 | Draw the 1.1 boards for goal progress, photos and approval limits |
| W3440 | Send each agent's step, signal and thresholds to the apps |
| W3441 | Tell the apps when a quiet agent is heard again |
| W3365 | Tell the mobile apps when an idle agent stops being current |
| W3442 | Name the submission in a review push so changes can be requested from it |
| W3443 | Save a captured task only once when the app sends it again |
| W3444 | Let the apps attach a photo to a task they made |
| W3445 | Show a task's attachments to the apps |
| W3446 | Let a device follow a goal's progress |
| W3447 | Send Live Activity and goal progress messages through Apple and Google |
| W3448 | Send a followed goal's progress when its tasks move |
| W3449 | Check an iPhone or iPad with Apple's App Attest |
| W3450 | Check an Android device with Google's Play Integrity |
| W3451 | Let an Organization set the size of change each device may approve |
| W3452 | Add the approval limits to the Organization's security page |
| W3453 | Work out a target's status in its owner's time zone |

### 4.2 iPhone and iPad: G680 to G685

| Goal | Task | Title |
|---|---|---|
| G680, Notifications, settings and sign-in | D606 | Fix tapping a notification not opening the iPhone app |
| | D607 | Let people turn on iPhone notifications after choosing Not now |
| | W3454 | Add the Hook failed and Agent silent switches and open Agents from their notifications |
| | W3455 | Request changes from the review notification |
| | W3456 | Link the privacy policy from the iPhone's Settings |
| | D635 | Bring three fixes from the Android app to the iPhone |
| | W3457 | Require iOS 17.4 and drop the old sign-in redirect from the iPhone app |
| G681, The live agent view | W3458 | Show a signal light on every agent row on the iPhone and iPad |
| | W3459 | Show each agent's step, its time, several tasks and work between tasks on the iPhone and iPad |
| | W3366 | Fold idle agents not seen in 24 hours on the iOS Agents tab |
| | D636 | Count only open goals in the Agents tab's heading on the iPhone and iPad |
| G682, Goal progress on the lock screen | W3460 | Draw a goal's progress as a Live Activity |
| | W3461 | Follow a goal's progress from its screen on the iPhone and iPad |
| G683, Report a bug with a photo | W3462 | Attach a photo to a new task on the iPhone and iPad |
| | W3463 | Mark up a photo before sending it from the iPhone and iPad |
| | W3464 | Show a task's attachments on the iPhone and iPad |
| G684, Organization approval limits | W3465 | Prove the iPhone and iPad app is genuine with App Attest |
| | W3466 | Explain the Organization's approval limit on the iPhone and iPad |
| G685, Release iOS 1.1 | W3467 | Update the iPhone docs, the privacy answers and the stale CI notes for 1.1 |
| | W3468 | Raise the iPhone app to 1.1.0 and test the build on TestFlight |
| | W3469 | Submit iOS 1.1 to the App Store with the new pictures |
| | W3470 | Tell the web app that iOS 1.1 is out |
| | W3471 | Stop accepting the old sign-in redirect on the server |

The App Store pictures are a goal of their own, G677 (*Show Stride in every language on the App Store*). W3469 waits for its last task, W3425.

### 4.3 Android: G686 to G691

| Goal | Task | Title |
|---|---|---|
| G686, Notifications and settings | W3472 | Add the Hook failed and Agent silent switches and open Agents from their notifications on Android |
| | W3473 | Turn notifications on from the Android app's Settings after Not now |
| | W3474 | Request changes from the Android review notification |
| G687, The live agent view | W3475 | Show a signal light on every agent row on Android |
| | W3476 | Show each agent's step, its time, several tasks and work between tasks on Android |
| | W3367 | Fold idle agents not seen in 24 hours on the Android Agents tab |
| | D637 | Count only open goals in the Agents tab's heading on Android |
| G688, Goal progress notification | W3477 | Show a followed goal's progress in an Android notification |
| | W3478 | Follow a goal's progress from its screen on Android |
| G689, Report a bug with a photo | W3479 | Attach a photo to a new task on Android |
| | W3480 | Mark up a photo before sending it from Android |
| | W3481 | Show a task's attachments on Android |
| G690, Organization approval limits | W3482 | Prove the Android app is genuine with Play Integrity |
| | W3483 | Explain the Organization's approval limit on Android |
| G691, Release Android 1.1 | W3484 | Update the Android docs, the Data safety answers and the release notes for 1.1 |
| | W3485 | Raise the Android app to 1.1.0 and test the build with testers |
| | W3486 | Release Android 1.1 in Google Play with new pictures |
| | W3487 | Tell the web app that Android 1.1 is out |

## 5. The order

1. **The server, G679, ships before either app.** Every new field and route is optional, so version 1.0 of both apps keeps working against a 1.1 server, and nothing has to be released on the same day.
2. **The iPhone and iPad goals, G680 to G684.** D606 comes first, because the notification reply is built on a tap that works.
3. **The App Store pictures, G677,** after G681 and G683, which change the Agents and New task screens the pictures show. The goal also waits until Android 1.0 is out on Google Play, which no dependency on the board enforces.
4. **The iPhone release, G685.** Its App Store step (W3469) waits for the pictures, and so for Android 1.0 too. W3471 comes last: it waits until no sign-in has used the old redirect for 30 days.
5. **The Android goals, G686 to G690, then the release, G691.** They start only when Android 1.0 is in production on Google Play (W2867). Until then a repair of 1.0 would be built from the same code, and must not carry half of 1.1. The board enforces this only for W3485, so whoever moves the goals to Ready keeps the rule.

The two 1.1 releases don't wait for each other. When iOS 1.1 is out and Android 1.1 is not, the web's Agents page says what each app shows at its own version (W3470, W3487).

## 6. What each app version gets

The server chooses by the version a device reports (`Kanban.Devices.AppPolicy`). A 1.0 app ignores a field it doesn't know, so it shows the text the server writes for it and nothing of the new fields.

| | Below 1.1.0 | From 1.1.0 |
|---|---|---|
| An agent's state | as text in front of the title of `current_task`, in the device's language, as today | the plain title; the app draws the light, the step and its time from the new fields |
| An agent between tasks | `status` is `working`, with a text in its row | `status` is `idle`; the app shows the session from `between_tasks` |
| Changes from a notification, following a goal, photos | not there | in the app |
| Organization limits | enforced by the server; the notice names no number | enforced by the server; the notice names the limit and who set it |
| A raised phone limit | never counts, because 1.0 can't prove the device | counts on a device that passed the check |

Two rules follow:

- **The live agent view must be in the 1.1.0 build of each app.** From that version the server stops writing the text, so an app without the new rows would show no state at all. If the view ships in another version, set that version on the server first (`live_agents_versions/0`).
- **No key is removed, renamed or made required.** `current_task`, `stuck`, `phone_max_files` and `phone_max_lines` stay for 1.0.

## 7. Rules for every task

- Both apps' copies of the contract change in the same task as the contract (`priv/openapi/stride-api.json`, then `mix mobile.api`), and each app decodes a new field as optional.
- Every new text goes in the `mobile` gettext domain, in all seven locales.
- Every screen is checked in light and dark, at the largest text size, and with VoiceOver or TalkBack. A colour never carries a meaning alone.
- Every edge case is a unit test.

## 8. Security and privacy

- **The page behind the sign-in callback must never show the authorization code.** `/oauth/callback` opens in a browser when the app doesn't take it. It reads nothing from its address today, and it must stay that way: no code and no state in the text, in a link or in a log.
- **Photos leave the phone without location data** ([decision 4](#102-proposed)). The app draws the photo again as a JPEG, turned upright, with no location or other data, and sends only that. The server stores the file as it was sent and doesn't clean it.
- **A push carries only what it needs.** A goal's progress carries counts, and the title only where the Organization allows titles in notifications. The submission's time is added to the review push, and it gives no right by itself: the server still checks who may decide.
- **A Live Activity's token is treated like the device's push token.** It is never logged, returned or put in telemetry.
- **A device class is never trusted for a raised limit.** The audit entry of an approval records the limit, the device class and whether the device was checked.
- **This repository is public.** No secret, signing key, team ID or internal host belongs in this plan or in the docs the tasks write. Account steps name the setting, never its value.

## 9. Not in 1.1

| Feature | When |
|---|---|
| Decisions made offline and sent later | 1.2 |
| More widgets (target status, weekly throughput), the share sheet | 1.2 |
| Siri and Shortcuts, App Actions | 1.2 |
| Notes on a line of the diff, pen notes, drag and drop between columns, several windows | Stage 3 |
| Planning mode, mission control, showing on a TV | Stage 3 |
| The watch | later |
| Syntax highlighting in the web review | separate task |
| The live agent panel's step tracker, hooks list and activity log; the Wall view; Release, Comment and Follow for an agent | web only |

Following a goal's progress ([§2.2](#22-goal-progress-outside-the-app)) is not the web's Follow for an agent. Drawing on a photo ([§2.3](#23-a-bug-report-with-a-photo)) is not pen notes on a diff.

## 10. Decisions

### 10.1 Confirmed

| # | Decision | Answer |
|---|---|---|
| 1 | Which iOS version is the lowest that 1.1 supports? | **Decided (2026-12-30): iOS and iPadOS 17.4,** up from 17.0, so the old sign-in redirect can go. Reason: 17.0 to 17.3 can't finish a sign-in through the `https` callback, and any app can register the old address ([decision 16 of Phase 1](NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md#24-decisions-needed)). Every device that runs 17.0 can update to 17.4. People who stay on 17.0 to 17.3 keep version 1.0; once W3471 ships they stay signed in, but can't sign in again without updating. Built by W3457 and W3471. |
| 5 | Do the Organization limits stay in 1.1 (G684, G690 and W3449 to W3452)? | **Decided (2026-12-30): yes, built last.** Reason: they are the largest security work in 1.1 and need steps in both store accounts, and no other feature depends on them. |

### 10.2 Proposed

These three are what the tasks are written to. **None is decided:** each stays proposed until the user confirms it, and then moves to the table above with its date.

| # | Decision | Proposal |
|---|---|---|
| 2 | May an Organization raise the phone limit for any device? | **Proposed: only for devices that passed Apple's or Google's check.** A lower limit applies to every device. Reason: a changed app could claim to be something it is not, and a raised limit is worth lying for. Built by W3451. |
| 3 | Do the apps show an agent that waits for its user as a state of its own? | **Proposed: yes, `waiting_for_you` joins the four states of §21.1.** Reason: the server and the web already know it, and it is the one state only the person can end. Built by W3440, W3458 and W3475. |
| 4 | Where is a photo's location data removed? | **Proposed: in the app, before the photo is sent.** Reason: what never leaves the phone can't leak from the server. Built by W3462 and W3479. |
