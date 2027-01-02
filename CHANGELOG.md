# Changelog

All notable changes to the Kanban Board application will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- **Set the approval limits on your Organization's security page.** The security page (`/org/security`) has a new card, **Mobile approvals**, where an org-admin sets how many changed files and changed lines a phone and a tablet may approve in the Stride app. An empty field keeps Stride's rule, and zero stops every approval on that kind of device. The card says when a phone limit above Stride's counts. A value that is not a whole number in the allowed range is refused beside its field. The audit log records the old and the new values. The card is translated in all seven languages, and `docs/organization-security-policies.md` describes it.
- **An Organization can set the size of change a phone and a tablet may approve.** For version 1.1 of the apps, an Organization has a limit of files and of lines for phones and for tablets, and the server applies them to the reviews on its boards. Where it sets none, nothing changes: a phone approves up to 10 files and 500 lines and a tablet any change. A lower limit applies to every device, and zero stops that kind of device from approving. A phone limit above 10 files or 500 lines counts only on a phone that passed Apple's or Google's check. The server decides when the approval is made, so a limit lowered while a review is open on a phone refuses it. `GET /api/me/reviews/:task_id` and a refusal carry `device_limits`, the limits and who set each, and `GET /api/me` adds `tablet_max_files` and `tablet_max_lines`. The audit log records the limits with each approval made in the app, and a refused one as **App approval refused by the size limit**. `docs/organization-security-policies.md` describes the rules.
- **An Android device can prove it runs the real Stride app.** For version 1.1 of the apps, `POST /api/me/devices/current/attestation` now also takes an integrity token from Google Play, and Stride has Google check it. A changed app, a device that fails Google's check, and an old or reused token are refused. When Google cannot be reached, the device stays as it was and the app is told to try later. The check is optional: a device that never sends one, or whose check is refused, signs in and approves as before. Stride keeps that the device passed and when, never the token or Google's answer. The check is off until a deployment sets `PLAY_INTEGRITY_SERVICE_ACCOUNT_JSON`. The app's messages are translated in all seven languages. `docs/api/me_devices.md` describes the check and `docs/android-release.md` how to turn it on.
- **An iPhone or iPad can prove it runs the real Stride app.** For version 1.1 of the apps, `POST /api/me/devices/current/attestation_challenge` gives a signed-in device a one-time challenge, valid for 5 minutes, and `POST /api/me/devices/current/attestation` checks Apple's App Attest statement about it. A device that passes shows `attestation_kind` and `attestation_checked_at` in `GET /api/me/devices`. The check is optional: a device that never sends one, or whose check is refused, signs in and approves as before. Stride keeps the key's id, its public key and a counter, never Apple's statement. `docs/api/me_devices.md` describes it.
- **A followed goal's progress now reaches the phone.** When a task of a goal that a device follows is added, removed, moved, finished, blocked or unblocked, by a person or an agent, Stride sends the goal's new counts to that device within 30 seconds. Changes close together arrive as one message with the newest counts, and a change that leaves the counts the same sends nothing. When the goal is finished, archived or deleted, when the person loses the board and after 12 hours, one last message ends it. A person who can no longer see the board gets no counts and no title. A goal that is reopened after that is followed again from the app. When Apple or Google asks to slow down, Stride tries again with the counts of that moment. This is for version 1.1 of the Stride apps. `docs/push-notifications.md` describes it.
- **Keep a goal's progress on your lock screen.** For version 1.1 of the Stride apps, `POST /api/me/goals/:id/follow` makes one device follow an open goal, for a Live Activity on an iPhone or a progress notification on Android. `PUT` on the same address stores the Live Activity's new push token, and `DELETE` stops. A device follows at most five goals at once, and a sixth is refused with its own sentence in the person's language. A follow ends by itself after 12 hours, when the device is signed out or revoked, when the person loses the board, and when the goal is finished, archived or deleted. The activity's token is kept like the device's push token and is sent to nobody but Apple. `docs/api/me_goals.md` describes it.
- **See a task's files in the Stride app.** `GET /api/me/tasks/:id` and `GET /api/me/reviews/:task_id` now list the task's attachments, oldest first, with each file's name, type and size, who added it and when, for version 1.1 of the apps. The new `GET /api/me/tasks/:id/attachments/:attachment_id` downloads one, for the same people who can download it on the web, and always as a file, never as a page. A device can make 60 downloads a minute. `docs/api/me_task_attachments.md` describes it.
- **Attach a photo to a task from the Stride app.** The new `POST /api/me/tasks/:id/attachments` lets version 1.1 of the apps add a photo to a task: a PNG, JPEG, GIF or WebP of up to 25 MB, one per call. It goes through the same upload as the web, so the same people may do it, the same limits and storage apply, and the photo shows on the task's page at once. A photo that is too large, of another type, empty, or over the files or storage a task has room for is refused with its own sentence in the person's language, and nothing is stored. An optional `Idempotency-Key` header stores a photo sent twice only once, and a device can send 20 a minute. Every other route keeps its 8 MB limit. `docs/api/me_task_attachments.md` describes it.
- **A task sent twice from an app is saved once.** `POST /api/me/tasks` accepts an optional `Idempotency-Key` header, for version 1.1 of the apps. When a phone loses the answer and sends the same task again with the same key within 24 hours, Stride answers with the task it already made. The same key with another task is refused with `409 idempotency_key_reused`. A key belongs to one device, and a repeat never shows a task the person can no longer read. Stride keeps only hashes and the task's id with the key, never the title or text. Without the header, and so for version 1.0 of the apps, nothing changes. `docs/api/me_tasks.md` describes it.
- **Make one target wait for another.** Every target can now depend on other targets. Its owner adds and removes them on the **Edit Target** page. The target's page lists what it **Depends on** and what it **Blocks**, and, while it is still open, warns when it is due before one of them is estimated to finish. When another target moves an estimate, a **Waits on** line says which one. A target you cannot see is only counted, never named.
- **Get a push when an agent you follow goes silent or its hook fails.** The Stride app can now tell you with your phone locked, with no app update. Both start off: turn on the push switches of *Followed agent silent* and *Followed agent hook failures* on your notification preferences page (`/users/notifications`). The push names the task and the hook, never the task's title or the command that failed, and one that is over before it is sent is not sent. If you chose *Every event* before, the page now shows *Custom* until you turn the two on. The iPhone and iPad app gets switches for them in version 1.1, and the Android app later. `docs/push-notifications.md` describes it.
- **Read the privacy policy and find how to delete your account from the iPhone app.** The Settings of the Stride app for iPhone and iPad now ends with an **Account** group of two links, in all seven languages. **Privacy Policy** opens the policy in your browser, and **Delete your account** opens its section that says how to delete your account and leads to the page where you do it. Both show even when you are offline or your settings could not be loaded. The Android app already has both links. They come with version 1.1 of the app. `docs/ios-settings.md` describes them.
- **Turn on the Hook failed and Agent silent notifications in the iPhone app.** The Settings of the Stride app for iPhone and iPad now has a switch for each, under **Updates**, in all seven languages. **Every event** turns both on and **Only when it blocks something** turns both off, as on your notification preferences page, and the app and the page show the same choice for the same switches. If you chose *Every event* before, both show *Custom* until you turn the two on. Opening either notification shows the Agents tab. These come with version 1.1 of the app. `docs/ios-settings.md` describes it.
- **See each agent's signal light on the iPhone and iPad.** The **Agents** tab of the Stride app for iPhone and iPad now shows the light the web's Agents page shows: **Active**, **Quiet**, **Silent**, **Failed** or **Waiting for you**, each with its own shape and word, in all seven languages. An agent that stops sending signals goes from Active to Quiet and Silent on the screen by itself, at the same limits as on the web. Before that, the app asks the server once, so an agent that is still working stays Active. An agent on an older plugin keeps its pill, such as **Stuck**, and its row says **No live reporting**. An agent whose only task waits in Review keeps its **Review** pill unless it failed or waits for you. A list shown offline never says Active. The light comes with version 1.1 of the app.
- **See each agent's tasks, step and time on the iPhone and iPad.** A row on the **Agents** tab of the Stride app for iPhone and iPad now lists every task the agent holds, each with the step it is in and for how long, such as *Implementing · 8 min*. The minutes rise by themselves. A failed hook is named, such as *after_doing failed*, never with its command or output, and a step the app does not know shows its name as it was sent. Tap a task to open it. An agent that runs something between two tasks has a row of its own, **Between tasks**, and counts as busy. VoiceOver reads a row as one sentence. The texts are in all seven languages. For this, each of an agent's `current_tasks` in `GET /api/me/agents` and the `me:agents` channel now carries the task's `id` and `board_id`, as `docs/api/me_agents.md` describes. This comes with version 1.1 of the app, and `docs/ios-app-shell.md` describes the rows.
- **Agents not seen for a day stand under one line on the iPhone and iPad.** The **Agents** tab of the Stride app for iPhone and iPad keeps **Working now** to the agents that work, wait or were seen in the last 24 hours. The idle ones not seen for longer stand under one line at the end, such as *Show 3 not seen in 24 hours*, as on the web. Tap the line to open their list, and again to close it. An agent moves there by itself when its time passes, also offline, and comes back when it works again. *1 of 2 busy* counts only the agents listed above the line. VoiceOver says whether the list is open. In all seven languages.
- **See what each agent is doing in the Stride app.** The app's Agents tab now says it in front of the task's title, with no app update: the step the agent is in, such as *W2711 · Implementing · Add the member table*, *Needs your permission* or *Has a question for you* when your agent waits for you (*Needs permission* or *Asked a question* for another person's), *after_doing failed* when a hook failed, and *Silent* when its signals have stopped. With several tasks in Doing the row shows the most urgent one and ends with *+2 more*. The text is in the device's language. An agent on a plugin that does not report live keeps the plain title. An agent with no task in Doing has a text too: *W2711 · Waiting for review · Add the member table* for the task that has waited longest, *Changes requested* when a reviewer sent it back, *Between tasks · Running after_review*, now with the pill Doing instead of Idle, and *Finished today · 3* for an idle agent. This is for app versions before 1.1.0; `GET /api/me/agents` and the `me:agents` channel give later ones the plain title. A deployment changes the version with `STRIDE_IOS_LIVE_AGENTS_VERSION` and `STRIDE_ANDROID_LIVE_AGENTS_VERSION`. See `docs/api/me_agents.md`.
- **The Stride apps can show the live state of each agent themselves.** `GET /api/me/agents` and the `me:agents` channel now carry it as fields, for version 1.1 of the apps. Each agent has a `signal` (`active`, `quiet`, `silent`, `failed` or `waiting_for_you`) and `live_reporting`. Each of its current tasks has the subagent, the step and when it started, the signal and its time, the name of a failed hook, and what its agent waits for from you. The command that failed and the question itself are never sent. `signal_minutes` has the minutes after which a signal turns Quiet and Silent. Version 1.0 of the apps shows what it showed before. `docs/api/me_agents.md` describes the fields.
- **The app's Agents tab keeps up by itself.** While the tab is open in the Stride app, it now changes when an agent goes silent or gets stuck, with nothing from the agent and no pull to refresh, and again when the agent is back, also after more than two quiet minutes. A new step shows within about five seconds, and several steps close together arrive as one update. A failed hook, and an agent that starts or stops waiting for you, show within about a second. No app update is needed. `docs/api/me_channels.md` describes it.
- **As the apps see it shows what your own app gets.** This section of an agent's page now shows the entry as the Stride app on your most recently used device gets it, with the same text and language and the device's own "today", and says which app version it is for. If you are not signed in to the app on any device, it shows what the released app gets. `docs/live-agent-view.md` and `docs/mobile-apps.md` describe what the apps show.
- **Hear when an agent you follow waits for its user.** Two minutes after an agent you follow has asked for permission or asked a question, Stride notifies you if it still waits. An agent that is answered sooner notifies nobody, one wait notifies you once, and a later wait notifies you again. The notification says that the agent needs permission or asked a question, never what was asked, and opens the agent's details. **Followed agent waiting for you** on the notification preferences page (`/users/notifications`) has a switch for in-app, email and push. In-app and email start on. Push starts off, also for people who chose **Every event** before, and is called **Agent waiting** in the Settings of the Stride apps; a tap on it opens the app's **Agents** tab. Only members of the task's board are told, on free boards too. An app installed before this change keeps working and does not show the new switch. The texts are translated in all seven languages, and `docs/live-agent-view.md` and `docs/push-notifications.md` describe it.
- **See when an agent waits for you.** When an agent stops until its user answers and reports it, its task on the Agents page (`/agents`) now has the light **Waiting for you** and moves to the top of **Needs you**, the longest waiting first. The tile and the task's card in the agent's details say **Needs permission** or **Asked a question** and how long ago the wait started, and the time moves on by itself. Stride never gets the question, so you answer it where the agent runs. The tile moves when the wait starts and when it ends, without a reload, and **Needs you** counts it. The status button **Waiting for you** shows only those agents; **Waiting** still means a task that waits for a review. A task that waits and has a failed hook shows as waiting until the wait ends. The Stride apps and `GET /api/me/agents` still show such an agent as working. The labels are translated in all seven languages, and `docs/live-agent-view.md` describes it.
- **An agent can report that it waits for its user.** `POST /api/tasks/:id/activity` accepts a new event, `user_wait`: `started` with the kind `permission` or `question` when the agent has asked its user something, and `finished` when the user has answered. The task keeps the kind and the start time and nothing about the prompt; any text sent along is ignored. A heartbeat does not end the wait. An end report, a completion, an unclaim or release, a new claim and a move out of Doing do. Only the holder of the claim can report it. `docs/api/post_tasks_id_activity.md` describes it.
- **See what is up next on the Agents page.** Below **Finished today**, the Agents page (`/agents`) has a new card, **Up next**. It says how many tasks are ready to start and lists the next 3 in the order agents take them, with the priority of each and the person it is assigned to. Then it says how many tasks in Ready cannot start yet and lists the first 3 with the reason: the task it waits for, or the task in progress that it shares files with. When tasks are ready and nobody takes them, it says *No agent is working.* It follows the board menu, shows with every status and updates without a reload, and names only tasks on boards you can see. The labels are translated in all seven languages, and `docs/live-agent-view.md` describes it.
- **Hear when an agent you follow finished a goal whose after-goal step failed.** Until now only the goal's creator and the person it is assigned to were told that a goal's `after_goal` hook failed. The followers of the agent that completed the goal's last task now get the notification for a failed hook too, and it opens the goal. Several failures in a row notify once, and a failure after a success, or after someone marked the goal as finished, notifies again. Whoever gets the goal's own notification is not told twice, only members of the goal's board are told, and the notification never holds the command or its output. `docs/live-agent-view.md` describes it.
- **Mark a goal as finished after its after-goal step failed.** When you have fixed a refused push yourself, you can now close the goal from its tile on the Agents page (`/agents`). People with owner or modify access to the goal's board see **Mark as finished** there. It asks first, and says that Stride will not push anything itself. The goal then moves to Done, its tile goes, and its attempts record who closed it and when, with no exit code or duration because no hook ran. Stride checks the access and the goal again when you confirm, and changes nothing when an agent has finished the goal in the meantime or the goal has a task that is not done. The labels are translated in all seven languages, and `docs/live-agent-view.md` describes it.
- **A goal whose after-goal step failed shows under Needs you.** When the last task of a goal is done and the goal's `after_goal` hook then fails, usually because a push was refused, the Agents page (`/agents`) now shows a tile for the goal under **Needs you**, with the failed hooks and the oldest first. It names the goal, the agent or person that finished its last task, the number of attempts, the time of the last one and the command that failed when one was reported, and **Open goal** opens the goal's page. The tile counts in the **Needs you** number, shows with **All** and **Failed hook**, and appears and goes without a reload: it stays until a later attempt succeeds. The labels are translated in all seven languages, and `docs/live-agent-view.md` describes it.
- **Add a task to an existing goal through the API.** `POST /api/tasks` accepts `parent_goal`, the identifier of an open goal on the token's board such as `"G344"`, and creates the `work` or `defect` task under it, so an agent that finds more work for a goal no longer has to ask a person to move the task. An identifier that names no goal on the board, a task that is not a goal, or a goal that is archived, Done or waiting for its `after_goal` result is refused with a `422` naming `parent_goal`, and nothing is created. So is a task created straight in the Done column, or one whose dependencies wait for the goal it would join. The task starts unassigned, whoever the goal is assigned to. `parent_id` stays read-only, and `PATCH /api/tasks/:id` now refuses `parent_goal` with a `422` instead of ignoring it.
- **Release, comment on and follow from the live agent panel.** The live panel on `/agents` and `/agents/live/:agent_key` now has three actions. **Release task** lets a board owner take back a task in Doing: after a confirmation the task goes back to Ready, and the agent is told on its next signal, which is answered `409 claim_released`. An agent that sends no signals finds out when it tries to complete the task. Releasing another member's claim is written to the audit log and that member is notified. **Comment on task** lets any board member, read-only members included, add to the task's own comments; an agent sees them only when its workflow reads comments. **Follow** notifies you when an agent reports a failed hook, goes **Silent** or completes a task on a board you are a member of, in the app and, for a failed hook and **Silent**, by email unless you change it on the notification preferences page. A failed hook and **Silent** can push to the iPhone and Android apps once you turn that on there; a completed task does not push. The labels are translated in all seven languages. `docs/live-agent-view.md` and the Resources guide *Watch Your Agents Work* explain all three.
- **Watch every claimed task on one wall.** The Agents page (`/agents`) is now a wall of tiles, made for leaving open on a second screen. At its top are the board menu, a card with the **Needs you**, **Working**, **Waiting**, **Idle**, **Silent** and **Failed hook** counts, a card with the tasks created, claimed, completed and approved today, and a button for each status, which changes the tiles and the idle agents but not the counts or the activity. Below them is one tile for each task an agent holds in Doing or Review, with the agent and its owner, its signal light, its step and the time in it, one line with its goal, delivery target and subagent when they are known, a strip of the steps and the last hook outcome with any failed command. A Doing task without live reporting says so in place of its step and time. Each session between tasks has a card of its own that names the agent, what it is running and its last signal. Failed hooks come first, then silent or stuck tasks, then tasks waiting for review, then the other tasks in Doing, then sessions between tasks. A strip below the tiles counts the idle agents and gives each one's name, owner and last activity, and the **Latest activity** panel lists the last 10 claims, steps, hooks, moves to Review and completions. The wall updates as agents report, the lights are worked out again every 15 seconds, and selecting a tile, a card or an idle agent opens the agent's live panel. `docs/live-agent-view.md` describes it.
- **Open an agent's live panel beside the wall.** On the wall, selecting a tile, a card between tasks or an idle agent now opens that agent's live panel at the right of the tiles, in place of **Latest activity**, with **Follow**, **Comment on task** and, for a board owner, **Release task**. The tile you selected is marked while it is open, and **Close** shows **Latest activity** again. The panel follows each step and hook with the tiles and stays open when you choose another status. Opening it doesn't scroll the page or move a tile, and it stays in view while the tiles scroll. Where the wall has no room for it, such as on a phone, a tile opens the agent's own page as before. The live panel's header now also shows, everywhere it opens, how many tasks the agent completed today and in the last 7 days and its success rate, and its link to the agent's own page is called **Open details**. The labels are translated in all seven languages. `docs/live-agent-view.md` describes it.
- **What needs you comes first on the wall.** The wall's tiles are now in two groups. **Needs you** holds the tasks with a failed hook, then the silent or stuck ones, then those waiting for review, the longest waiting first. **Working** holds the other tasks in Doing, then the sessions between tasks. Each tile under **Needs you** has one button: **See the failure** or **Check on it** opens the agent's live panel, or the agent's own page where the wall has no room for it, and **Review** opens the task on the Review page, for anyone who may review on its board. The first card counts the tasks under **Needs you** on the boards shown, whatever status you choose, and the caption under **Failed hook** is gone. A tile moves between the groups without a reload, within 15 seconds when a task goes silent. A task whose reviewer asked for changes no longer counts as waiting. The labels are translated in all seven languages. `docs/live-agent-view.md` describes it.
- **See what was finished today on the wall.** Below the idle agents, **Finished today** lists the tasks that **Completed** counts, the newest first: the task, who completed it, the time from claim to completion, and how it ended, **Approved**, **No review needed** or **Waiting for review**. Selecting a task that an agent completed opens its replay. One completed by a person names the person, or says *A person* when it was moved to Done by hand. The newest 10 show, and a line as in *Show 1 more finished task* opens the rest. The list follows the board menu and your timezone, and no status changes it. The labels are translated in all seven languages. `docs/live-agent-view.md` describes it.
- **The live agent view is explained.** `docs/live-agent-view.md` describes the live panel that opens from an agent's tile on `/agents`, on a page of its own and in the replay of an earlier task: the header, each task's **Steps** and **Hooks**, what **Done**, **Running**, **Failed** and **Timed out** mean, the command that failed, when an agent is **Failed**, **Silent** or **Stuck** and what clears it, why a hook's output is never shown and that it stays on the agent's machine, in `.stride/.hook-result-<hook>.json`, how an agent on an older plugin looks, and that its events are kept for 30 days. The new Resources guide *Watch Your Agents Work* walks through it, and *Watching Your Agents* now describes the live panel.
- **Watch one agent on a page of its own.** `/agents/live/:agent_key` shows one agent: each task it holds with its steps, its hook runs and its activity, what it finished earlier today, and the agent as the Stride apps see it. Each task under **Earlier today** opens a read-only replay of its steps, hooks and activity. The page follows the agent by itself: each step, hook outcome and activity entry appears as the agent reports it. Anyone who can see the task's board can open the link while the agent is on the Agents page; for anyone else, and for an agent that does not exist, it goes to the Agents page with the same message.
- **See a failed hook on the agent's tile.** On the Agents page (`/agents`), the tile of each task an agent holds now shows its last hook outcome: the hook, its attempt and its state, such as **after_doing #2 running** or **after_doing #2 passed · 48s**. A hook that failed or timed out shows the command that failed in monospace, such as **after_doing #1 failed:** `mix credo --strict` or **after_doing #1 timed out:** `mix test`, and the tile moves to the top of **Needs you** until a newer attempt starts. The agent's live panel lists each hook run under its task. Hook output is never shown, a task with no hook outcome shows no line, and every member who can see the board sees it, read-only members included. The labels are translated in all seven languages; the hook names and commands are not. The Resources guide *Watching Your Agents* explains the line.
- **Hook outcomes on the activity endpoint.** For agent authors, `POST /api/tasks/:id/activity` now takes hook outcomes: a step event on `before_doing`, `after_doing`, `before_review` or `after_review` with the hook's `attempt`, its `duration_ms` and, when it failed, the `failed_command`. A hook that timed out is reported as `failed` with `reason_code: "timed_out"`. Every `failed_command` and `reason` is redacted before it is stored: control characters are removed, anything shaped like a credential becomes `[redacted: <kind>]`, and a redaction is written to the audit log with the kind only. Hook output is never accepted. `attempt` or `failed_command` on any other step, `failed_command` on a hook that did not fail or over 200 characters, and `timed_out` on anything but a failed hook are answered `422 invalid_event`. Each finished or failed hook raises the `[:kanban, :api, :hook_outcome_recorded]` telemetry event with the hook, its status and its source, never the command. The hook results agents already send are now recorded as hook outcomes too, so agents on older plugins have them: `before_doing_result` on a claim, `after_doing_result` and `before_review_result` on a completion (plus `after_review_result` when the task needs no review), `after_review_result` on an approved `mark_reviewed`, and every report to `PATCH /api/tasks/:id/after_goal`, on the goal. Only the exit status and duration are kept, never the output, a live outcome for the same hook during the claim takes precedence, and a refused request records nothing. See `docs/api/post_tasks_id_activity.md`, `docs/api/post_tasks_claim.md`, `docs/api/patch_tasks_id_complete.md`, `docs/api/patch_tasks_id_mark_reviewed.md`, `docs/api/patch_tasks_id_after_goal.md`, `docs/AI-WORKFLOW.md` and `docs/AGENT-HOOK-EXECUTION-GUIDE.md`.
- **See which step each agent is in.** Each tile on the Agents page (`/agents`) now shows the step its agent is in, with the task's identifier, the step and the time in it, such as **Implementing · 14m**, or **Waiting for review · 2h** for a task in Review, so an agent holding two tasks shows two steps. A Doing task whose agent sends heartbeats but no steps shows **Working**, and one whose claim has sent no signal at all shows **No live reporting - update the Stride plugin** instead. The labels are translated in all seven languages and the time moves on by itself. For agent authors, `POST /api/tasks/:id/activity` now also takes workflow step events for `claim`, `explorer`, `planner`, `implementation`, `reviewer`, `complete` and `review_gate`, each `started`, `finished`, `failed` or `skipped`, and stores them for 30 days, and a failed report is never fatal. The Stride plugin for Claude Code sends step events from version 1.97.0. See `docs/AI-WORKFLOW.md`, `docs/AGENT-HOOK-EXECUTION-GUIDE.md` and `docs/api/post_tasks_id_activity.md`; the Resources guide *Watching Your Agents* explains the steps.
- **Long polling for the next task.** `GET /api/tasks/next` accepts `?wait=N` (1 to 50 seconds). When no task is claimable it holds the request open and answers as soon as one becomes claimable for the token, or with the usual 404 when the time runs out, so agents in continuous mode pick up new work within seconds and with fewer requests. Only changes on the token's own board wake it, no database connection is held while waiting, and one token may hold up to 10 waiting requests at once (a 429 beyond that). Any other `wait` is a 422, and without `wait` the endpoint is unchanged. Its 200, 404, 422 and 429 responses carry `x-stride-wait: 1` so plugins can detect support. See `docs/api/get_tasks_next.md`.
- **An Organization can refuse all code diffs.** The Organization security page (`/org/security`) has a new **Code diffs** card with **Refuse all code diffs**, for companies that will not let any code leave the company. While it is on, `PUT /api/tasks/:id/changed_files` stores no diff for any of the Organization's boards, even for a task that needs review, and answers `200` with `discarded: true` so plugins do not retry; turning it on also deletes the diffs already stored on its boards, including those of tasks waiting in Review. The review queue and the task view say the Organization has turned off code diffs instead of showing a diff panel or the "Diff not uploaded" banner, and the missing-diff checks skip those tasks. Only an org-admin can change it, and each change is recorded in the audit log like the other policies. Turning it off restores nothing; later uploads are stored again, and a task still in Review whose diff it deleted says so rather than calling the upload lost. A board moved into the Organization while it is on has its diffs deleted as it moves. Boards in personal workspaces are not affected. See `docs/organization-security-policies.md`.
- **Meta ads sign-up conversions, with consent.** Stride can now tell Meta when a visitor who came from a Facebook or Instagram ad signs up, through the Meta Pixel's standard `CompleteRegistration` event. It runs only on the home, pricing, resources and sign-up pages, and only after the visitor accepts the ad measurement prompt, which now covers Google Ads and Meta in one choice, in wording that names no vendor; `/privacy` names Meta, its `_fbp` and `_fbc` cookies and how to withdraw. Nothing loads from Meta before a visitor accepts, nothing loads on any other page or inside the app, and the pixel does not load when the page address carries any query parameter other than `fbclid` and `utm_` tags, or when the visitor reached it from a page of the site other than those landing pages. Meta never receives an email address, account details or board data: advanced matching and automatic events are off. A sign-up sends one conversion, and a reload sends none. The Content Security Policy is widened for Meta's exact origins on those five routes only. Everything stays off until `META_PIXEL_ID` is set and the `meta_pixel_conversion` flag is on, which switches on and rolls back without a deploy, apart from Google Ads. See `docs/meta-pixel.md`.
- **The Stride app for iPhone and iPad is in the App Store.** The native app for the people who own, work on and review boards is in the App Store as version 1.0.0, released in December 2026, and its source is in the repository under `mobile/ios/`. It has four tabs: Now lists the decisions waiting on you, Review shows a task's verdicts before its code and approves with Face ID, a fingerprint or the device passcode, Boards moves Backlog tasks to Ready, and Agents shows the agents with the Targets and Goals screens. It also adds tasks and defects, sends push notifications with quiet hours, has a Home Screen widget and reads what you opened while offline. A phone approves a change of up to 10 files and 500 changed lines, and a larger one on a tablet or the web. Every plan can use the app; push and email notifications stay with the plans that include notifications. Developers build and test it with `mix ios.test` and `mix ios.deploy` on a Mac with Xcode and XcodeGen. The Android app is still to come. See `docs/mobile-apps.md` and `README.md`.
- **See an agent as the Stride apps see it.** An agent's own page has a new **As the apps see it** section at its foot, closed until you open it. Open, it shows the agent's entry exactly as the iPhone and Android apps get it from `GET /api/me/agents`, as labelled values rather than JSON: its name, owner, status, whether it is stuck or dormant, its current task and every task it holds in Doing or Review, the subagents it works through, its tasks today and in the last 7 days, when it was last active, and how many agents are working. Every time shows in your own time zone with its UTC value beside it. When your plan has no app access, or the apps don't list the agent, the section says so in one line. It refreshes by itself while open, so when the web and an app disagree you can see exactly what the app was sent.
- **See why a target is at risk on its own page.** An at-risk target's page (`/targets/:id`) has a new **Why this target is at risk** section under its header, the same explainer the Agents page shows, for that one target. It gives each reason that applies: the estimate lands after the target date, and then the predecessor it waits on and when that is estimated to finish, since its own work is counted from that date; or there is no forecast yet and its work trails the time gone by. It lists each stalled goal with its **Silent**, **Stuck** or **Dormant** agents, and only goals you can see. Next to each stalled goal, the target's owner, if they belong to the goal's board, and the board's owner get **Reassign** and **Reprioritize**, with the same dialogs, checks and **Undo** as the Agents page; everyone else reads the reasons without the buttons. A target that isn't at risk, or is archived, shows no section. The *Planning With Targets* guide in Resources describes it.

#### Retention and legal hold

- **Archived task retention.** The new **Archived task retention** card on the Organization security policy page (`/org/security`) sets how long the Organization's archived tasks are kept: follow the site setting, forever, or a number of days from 30 to 3650. It has its own **Save archived task retention** button. The nightly retention job, at 03:47 UTC, deletes the archived tasks archived longer ago than the period, with their attachment files, and they can't be recovered. An Organization that has never saved the card follows the site setting, `archived_task_retention_days`, which keeps everything unless the instance sets it.
- **A shorter period waits 7 days.** A period that keeps as much as the current one, or more, applies as soon as it is saved. A shorter one asks **Schedule a shorter period?** with an estimate of how many archived tasks it would delete, then waits 7 days, and until then any org-admin can **Cancel change**. Every enabled org-admin is emailed when a shorter period is scheduled, replaced or cancelled and when it takes effect, and the took-effect email estimates how many archived tasks that night's run deletes. They are security emails, so notification settings do not turn them off. A board moved into the Organization in the last 7 days keeps the longer of the site setting and the Organization's period, so moving a board in is not a way around the wait.
- **Legal holds.** An org-admin places a hold from **Legal holds** on the Organization console (`/org/legal-holds`), on the whole Organization, one workspace or one board, with a matter name and a reason. The reason is stored encrypted and shown only to org-admins on the hold's page; it is never logged, sent in telemetry, put in an audit event or exported. Every enabled org-admin is emailed when a hold is placed. An Organization can have up to 100 active holds, and a hold can't be edited: release it and place a new one. A member sees only that deleting is turned off on the board, and agents get no hold information through the API.
- **What a hold blocks and keeps.** While a hold is active, on the boards it covers a task, a comment, an attachment, a label a task carries, a column that holds any task and the board itself can't be deleted, and retention deletes no archived task. The database also refuses a cascade, a bulk delete or a `TRUNCATE` that reaches a held row, and moving a held row to another board, workspace or Organization. Each refusal the application sees records a `legal_hold_deletion_refused` audit event that does not name the matter. Everything else works as before. When something on a held board is changed, the database keeps the earlier version, such as a task's content, labels and cleared assignee or a comment's content and author, until 30 days after the last hold that kept it is released. A hold on the whole Organization can also pause audit log retention, and does unless that box is cleared. A hold guards against bugs and mistakes, not against whoever controls the application or the database; the audit log of every hold, release and refused deletion is the record that the controls were in place.
- **Releasing a hold waits 7 days.** **Release** on a hold's page takes a short note on why and estimates how many archived tasks past the retention period will be deleted once the hold is gone. The hold applies in full for 7 days, and until then any org-admin can **Cancel release**. On the date, the nightly job releases the hold and then applies retention to what is no longer held, in the same run. Every enabled org-admin is emailed when a release is requested, when it is cancelled and when it takes effect.
- **Exporting held data.** **Export held data** on a hold's page builds one zip archive for each workspace the hold covers, with the boards' data, the earlier versions the hold kept and the hold's record and release requests, but never its reason. Only the Organization's org-admins can download it, and it is kept for 7 days. When the Stride instance has an audit signing key, the archive's `manifest.json` is signed and lists the SHA-256 of the archive's data and attachment files, apart from the signature and a `README.txt` that explains how to verify it; with no signing key the archive is unsigned, and the hold's page says it can't be verified.
- **A record when a custodian deletes their account.** A hold never stops an account from being deleted. Each way of deleting an account first writes a `legal_hold_custodian_removed` audit event, in the same transaction, for every Organization with an active hold that the person belonged to. It keeps their user id, name and email in the audit row only, so the matter can still tell who wrote what on held boards after their name is gone.
- **For operators.** `Kanban.Release.legal_hold_status/0`, run with `bin/kanban eval` after a deploy, reports whether the database guards that refuse a held delete are intact and which Organizations have audit retention paused by a hold. It carries ids only and changes nothing.

[Retention and Legal Holds](docs/retention-and-legal-hold.md) covers the retention period, placing, releasing and exporting a hold, and what a hold cannot do. The Resources section has a new guide, *Keeping and Holding Your Organization's Data*.

### Changed

- **The iPhone app needs iOS 17.4 and signs in through one address.** Version 1.1 of the Stride app for iPhone and iPad needs iOS or iPadOS 17.4, which every device that runs version 1.0 can install. It signs in only through Stride's own web address, which no other app can take. The older address, which another app could register, is gone from it. If you are signed in, you stay signed in after the update. Version 1.0 keeps working as before, also on iOS 17.0 to 17.3. `docs/ios-sign-in.md` describes it.
- **The privacy policy covers the mobile apps.** The [privacy policy](https://www.stridelikeaboss.com/privacy) has a new **Mobile apps** section: what your phone or tablet sends when you sign in, what a notification contains, that Apple or Google delivers it, what the app keeps on the device, and how to delete your account. The sentences about Google Ads now say what ad measurement sends, since Google also delivers notifications to Android.
- **What needs you comes first in the apps' Agents tab.** The Stride apps now list your agents in the order of the tiles on the Agents page (`/agents`): an agent that waits for you, then a failed hook, a silent or stuck agent, a task waiting for review, the agents that work, the ones between tasks and last the idle ones. Until now the most recently active agent was first, so the one that needed you could be far down the list. The new order works in the version of the app you have. `GET /api/me/agents` returns the agents in this order with the same fields as before.
- **The Agents page fits more finished and upcoming tasks on the screen.** The rows of **Finished today** and **Up next** now sit close together on a tablet or computer. On a phone they keep their height, so they stay easy to tap.
- **Live pages send much less data.** What a live page receives while it is open is now compressed. A refresh of an Agents page with 40 working agents went from about 290 KB to 7 KB, which helps most on a slow connection.
- **A task stays with its agent while the agent waits for you.** When an agent reports that it waits for its user (`user_wait`, `POST /api/tasks/:id/activity`), its claim is kept for up to four hours from the start of the wait, so a task whose agent asked you something is not given to another agent after 60 minutes. Nothing the agent sends during the wait moves the four hours on. When the wait ends the claim has 60 minutes from then, and after four hours it runs out as before. A waiting agent is not **Silent** or **Stuck**, and sends no silence notice. A claim with no wait still lasts 60 minutes. The `409 claim_expired` message no longer names the 60 minutes. `docs/api/post_tasks_id_activity.md` has the rules.
- **OpenCode install steps for OpenCode 1 and 2.** The OpenCode page under `/integrations`, the plugin picker shown after sign-up, the Resources guide on installing the Stride plugin, the docs and the onboarding answer agents read now give the `opencode.json` entry for each version: `plugin` on OpenCode 1 (1.18.29 or newer) and `plugins` on OpenCode 2. They also say how to check that your hooks are running, and that installs of stride-opencode 1.52.1 or older may never have run them.
- **The step an agent is on stands out in its Steps list.** In an agent's details, at the right of the tiles on `/agents`, on the agent's own page and in a replay, the step that is **Running** now has a tinted background, a solid border, a larger and bolder name and the word **Running** in a filled badge. The other steps look as before, the steps stay lined up, and with nothing running no step is highlighted. The strip of steps on each tile is unchanged. `docs/live-agent-view.md` and the Resources guide *Watch Your Agents Work* describe it.
- **The Agents page has one layout.** The roster of agent cards, the activity feed beside it and the toggle that chose between them and the wall are gone: `/agents` always opens the wall. The feed's filters went with it, and **Latest activity** lists the last 10 events in its place. An old link such as `/agents?view=roster` opens the wall and keeps its board and status. **As the apps see it** is now only on an agent's own page, which **Open details** opens. `GET /api/me/agents`, the live updates of the Stride apps and the apps themselves are unchanged. The Resources guides *Watching Your Agents* and *Watch Your Agents Work* and `docs/live-agent-view.md` describe the one page.
- **Idle agents leave the Agents page after 24 hours.** An idle agent stays on `/agents` for 24 hours after its last activity, where it used to stay for 14 days. After that the Idle count no longer includes it, and the page folds it into a last line, as in *Show 4 not seen in 24 hours*, that opens a list with each one's name, owner and last activity. An agent that holds a task or has a session between tasks always stays, and one that starts work again is back at once. An agent's own page, following an agent, stalled delivery targets and the Stride apps are unchanged. `GET /api/me/agents` still lists every agent, with the same keys, and adds when each idle one stops being current (`idle_until`) and the limit (`idle_hours`), for the apps to fold them later. Whoever runs the Stride server can change the limit: `idle_hours` (24) under `config :kanban, Kanban.Agents`.
- **Silent replaces Stuck for agents that report live.** Each live card on the Agents page (`/agents`) now shows a signal light under the agent's name for each task it holds, with how long ago its last signal came: **Active** under 2 minutes, **Quiet** 2 to 30 minutes, **Silent** over 30 minutes (only while the task is in Doing), and **Failed** when its latest hook failed or timed out and no newer attempt has started. A card holding more than one task names the task on each light. An agent whose plugin sends no signals has no light: it still reads **Stuck** after 60 minutes without activity, with *No live reporting - update the Stride plugin*, and only an agent that reports live is counted Silent or Failed hook. A task in Review is never Silent or Stuck. The header's **of which** counts are now **Silent** and **Failed hook**, always shown, then **Stuck** when an agent without live reporting is stuck, then **Between tasks** when above 0, and each agent counts once, under its worst light. A target's **Why this target is at risk** names a stalled agent **Silent** when it reports live and **Stuck** when it doesn't, and the live panel's header shows the light beside its last signal. The minutes are defaults that whoever runs the Stride server can change: `active_minutes` (2), `silent_minutes` (30) and `stuck_minutes` (60) under `config :kanban, Kanban.Agents`. The Stride apps and `GET /api/me/agents` keep `stuck` as it was, and keep saying Stuck for both kinds of agent until the apps change in a later release. `docs/live-agent-view.md`, `docs/api/me_agents.md` and the Resources guides *Watching Your Agents* and *Watch Your Agents Work* explain the states.
- **The Agents page has a status menu and keeps time by itself.** Beside the board menu on the Agents page (`/agents`), a status menu narrows the list to one status: Active, Quiet, Silent, Failed hook, Between tasks, Waiting or Idle. The counts in the header do not change with it, and a line names the status when no agent has it. The board and the status are kept in the page address (`?board_id=…&status=…`), so a filtered page can be reloaded or shared; an unknown status, or a board you cannot see, is ignored. Every 15 seconds the Agents page and an agent's live page move the signal lights, the ages and, on the Agents page, the header counts on by themselves, without reading the data again. An **Active** agent that stops reporting turns **Quiet** after 2 minutes and **Silent** after 30, while its task is in Doing. The replay of a past task does not tick.
- **Working counts each task an agent holds in Doing.** **Working** on the Agents page (`/agents`) and the apps' count of working agents (`agents_working` of `GET /api/me/decisions`) now count one for each task an agent holds in Doing, plus one for each session between tasks, in place of one for each agent. An agent holding three tasks in Doing counts three, so Working can be higher than the number of agents. A task in Review or an archived task counts nothing. Waiting, Idle, Stuck, Silent and Failed hook still count agents.
- **An agent's tile opens its live panel.** Selecting an agent on the Agents page (`/agents`) now opens the live agent panel in place of the old details: who the agent is and its last signal, each task it holds with its steps, hooks and activity, what it last completed when it holds none, and the tasks it completed today. **Open details** opens the agent on a page of its own at `/agents/live/:agent_key`, with **As the apps see it** at its foot, closed until you open it. The panel and the agent's tiles follow each step and hook the agent reports as it happens, without reloading the page. The panel follows the board filter, and selecting the agent again or **Close** closes it. The old details' throughput chart, claims, failures and recent activity lists are gone.
- **The app's controls show for everyone.** Now that the Stride app is in the App Store, the Devices tab in Settings, the Push switches with their push mode and quiet hours on the notification preferences page, and the **Notification privacy** card on the Organization security page show for everyone, with or without a phone or tablet signed in. The `:mobile_app_preview` feature flag that hid them before the launch is gone, and its stored settings are deleted an hour after the deploy, once no server still reads them. A member's **Devices** button on the Organization members page still shows only while they have a device signed in. The Resources guides no longer say these controls appear later. See `docs/feature-flags.md`.
- **The Agents page shows who is really working.** A task in Doing or Review now counts for the agent that claimed it, not the one that created it, so an agent's card, its current work and the **Working** count follow the claim. A task waiting in Review is never **Stuck**; only a Doing task that hasn't moved for over an hour is.
- **Subagents roll up under their agent.** A subagent, named after the agent that started it with its own name in brackets, such as `Claude Opus 5.5 (stride:task-runner)`, is no longer hidden: its work counts as its parent's, and the task's tile names it as **via stride:task-runner**. Agents run by different people are never rolled together. The web page and the Stride apps count working agents the same way. The Resources guide *Watching Your Agents* describes it.
- **For agent authors.** `POST /api/tasks/claim` returns a `claim_id` naming the claim in the task's claim history; it grants nothing. `GET /api/me/agents` adds `current_tasks` and `via`. See `docs/api/post_tasks_claim.md` and `docs/api/me_agents.md`.
- **The Agents page is about agents.** The Agents page (`/agents`) no longer shows delivery. The delivery trends, the header's average cycle time and its time-range menu are gone: completions over time and cycle time are on the Metrics page (`/metrics`), and the success rate is dropped, not moved. The delivery health counts are gone too, since each target shows its own status on its page and in the **Targets** strip. **Why targets are at risk**, with **Reassign**, **Reprioritize** and their **Undo**, is on each at-risk target's page (`/targets/:id`) as **Why this target is at risk**. A tile still names the delivery goal and target its task is advancing. The Resources guides *Watching Your Agents* and *Planning With Targets* describe the pages as they are now.
- **Diffs are stored only for tasks that need review.** `PUT /api/tasks/:id/changed_files` no longer stores the diff of a task whose `needs_review` is `false`, since no human will ever look at it and some companies will not let code leave the company. The upload is still authorized and validated, so a malformed one is still a 422, and is then answered with a 200 carrying `discarded: true`, so existing plugins treat it as delivered and do not retry. The server decides from the stored task, never from the request body. Tasks that need review behave exactly as before. See `docs/api/put_tasks_id_changed_files.md`.
- **A task's diff is removed once its review is decided.** Approving a task or requesting changes, from the review queue, the Stride app or `PATCH /api/tasks/:id/mark_reviewed`, now clears its stored `changed_files` in the same transaction that records the decision, so no diff outlives its review and a decision that fails or rolls back keeps it. The review report, reviewer result and review notes are kept, and the audit row still records the size of the diff that was reviewed. A diff uploaded after the queue page loaded is cleared too. An upload to an approved task is now discarded (`200` with `discarded: true`), so a late or retried upload can no longer put a diff back on a Done task; after a request for changes the agent's next upload is stored as before. `mix kanban.scan_missing_diffs` now checks only undecided reviews, so a task left in Review with changes requested is no longer reported as missing its diff. See `docs/diff-contract.md`.
- **A task's diff is removed when it leaves review without a decision.** Switching `needs_review` off, moving a task into a Done column by any path (a board drag, a bulk move, an edit that changes the task's column, completion with `needs_review: false`, or the after-goal grace window), and archiving a task, a goal's children, a bulk selection or old completed tasks now clear its stored `changed_files` in the same write, so no diff outlives the review it was kept for. Moves between columns that are not Done, including into and within Review, keep the diff, and a write that fails keeps it. An upload to a task in a Done column or to an archived task is now discarded (`200` with `discarded: true`), so a late or retried upload cannot put a diff back. See `docs/api/put_tasks_id_changed_files.md`.
- **Diffs are no longer shown or returned once a review is over.** The task view shows the Changed files panel only while the task waits in Review, which it now does for every task in Review rather than only once a verdict was recorded; a task that needed review and is past it shows a short translated note that diffs are removed after review instead of an empty panel. The task API renders `changed_files` as `[]` unless the task waits in Review for a decision, even for its owner, so a task in Doing, one sent back for changes and a Done task still holding an old diff no longer hand it out; the upload endpoint echoes only the diff its own request carried. The workspace export no longer includes `changed_files` at all, and an import ignores it in older archives. The review queue and the Stride app's review endpoints are unchanged. See `docs/diff-contract.md`.
- **Diffs stored before these rules can be removed in one run.** `mix kanban.purge_reviewed_diffs`, or `Kanban.Release.purge_reviewed_diffs/1` with `bin/kanban eval` in a release, clears `changed_files` on every task that is not waiting in Review for a decision, so Done, decided and no-review tasks stop holding diffs uploaded before the rules above. Tasks waiting in Review keep theirs. Run it with `--dry-run` (`dry_run: true`) first: it prints how many tasks would be cleared and changes nothing. It clears in small batches, prints counts only and is safe to run again. Database backups taken before the run still contain the diffs until they expire. See `docs/diff-contract.md`.
- **The missing-diff checks skip tasks whose diff was removed on purpose.** The completion-time missing-diff warning, `mix kanban.scan_missing_diffs` and the review queue's "Diff not uploaded" banner now apply only to tasks still waiting in Review for a decision, so a task that does not need review (including one whose `needs_review` was switched off while in Review), a decided review and a Done task are never reported as missing a diff. `mix kanban.backfill_changed_files` skips those tasks too and uploads nothing, so it can never put back a diff removed by these rules. Tasks waiting for a review decision are still checked and backfilled as before.

### Fixed

- **The Agents tab on the iPhone and iPad counts only open goals.** The heading over the goals, such as "Goals · 3 open", also counted a completed goal that is listed because its after-goal step failed. It now counts only the goals that are not completed, as the **Open** filter on the Goals side does. The completed goal stays in the list with its **Hook failed** notice. The fix comes with version 1.1 of the app.
- **The iPhone app keeps up when you change time zone.** The Stride app for iPhone and iPad told Stride your time zone only when you signed in, so after a trip a target's dates kept counting from the day at home. The app now sends the new zone when you come back to it, or when it is online again, and only when the zone changed. The fix comes with version 1.1 of the app.
- **The iPhone app reads a review again before you can approve it.** When the connection came back, Approve and Request changes were on at once, over the review saved before the connection was lost. Both now stay off until the app has read the review again, also when you come back to the app, so you never decide a version that was replaced meanwhile. Notes you have typed stay. The fix comes with version 1.1 of the app.
- **A change that only renames files no longer counts changed lines on the iPhone.** The notice on a change too large to approve on a phone said, for example, "14 files and 0 changed lines". It now says "14 files". The fix comes with version 1.1 of the app.
- **Tapping a notification opens the iPhone and iPad app.** A tap on a notification, or on its **Open review** or **Open** button, closed the Stride app instead of opening it. The app now opens on the screen the notification is about, whether it was closed, in the background or already open. Dismissing a notification still opens nothing. The fix comes with version 1.1 of the app.
- **You can turn on notifications on your iPhone or iPad after choosing Not now.** After **Not now** in the app's first notifications prompt, nothing in the app or in iOS Settings could turn notifications on. The app's Settings now has **Turn on notifications**, which has iOS ask you; once you have answered, the row is the link to iOS Settings as before. When you allow notifications in iOS Settings, the app starts to receive them as soon as you return to it, without a restart. None of this changes which notifications you chose. The fix comes with version 1.1 of the app.
- **At-risk and missed messages follow your own day.** The hourly check that tells you a target or program of yours is at risk or has missed its date used the day in UTC for everyone, so in Auckland or Vancouver the message could come on the wrong day. It now uses the time zone of your push settings, which your first phone or tablet sets and you can change on the notification preferences page (`/users/notifications`). Without one it uses UTC as before. Changing your time zone does not send the same message again. The web and the apps show the same statuses as before.
- **The security page says when a save was refused.** On the Organization's security page (`/org/security`), "Security policy saved." from an earlier save stayed for a few seconds when the next save was refused, as if that one was saved too. It now goes at once. And when two org-admins saved an Organization's first security policy at the same moment, one of the saves was dropped with no message. Both are now saved, one after the other.
- **A task finished from a form opened earlier finishes the right goal.** When a task moved to another goal while someone had its edit form open, and that person then saved the task as completed, Stride updated the goal the task had left, and the goal it was now in stayed open with all of its tasks done. The save now concerns the goal the task is in at that moment.
- **A goal's page shows the goal's files.** Files attached to a goal showed only in its edit form, so a member with read-only access never saw them. The goal's page now has the same **Attachments** section as a task's details, above **History**: everyone on the board can see and download the goal's files, owners and members with modify access can upload more, and a file can be deleted by the same people as on a task. The section follows changes made elsewhere without a reload.
- **A step that runs a second time shows as running.** When an agent started its review, its exploration or its plan again after the first one had ended, the Agents page (`/agents`) and the Stride apps went on showing the task without a step, or as implementing. They now show that step again, with the time since it started again, until the agent reports a later step.
- **Up next follows a review that sends a task back.** When a review sent back a task that no agent had claimed, an open Agents page went on listing the tasks that share its files as ready. It now shows that they have to wait.
- **A goal in Doing no longer holds up its own tasks.** Moving a goal to Doing or Review made its key files count as being worked on. A task that listed one of the same files was then never handed out, and Up next said that it shared files with the goal. Only tasks and defects hold files now.
- **A task without a capability list is offered to every agent.** A task saved with no list of required capabilities at all, instead of an empty one, was shown as ready, but an agent whose token declares capabilities was never given it. It now counts as a task without requirements, as the documentation says.
- **A task with an old capability can be edited again.** A task that still required a capability Stride no longer has could not be renamed, assigned or changed in any other way, and the form did not say why. The list is now checked only when it is changed.
- **`null` for `human_task` or `needs_review` gets a clear answer.** The task API answered with a server error. It now answers with a 422 error that names the field.
- **A goal whose tasks wait for each other is refused.** A goal could be created through the API with tasks that depend on each other in a circle, or on the goal itself. None of them could ever start. Such a request is now answered with a 422 error on `dependencies` that says "creates a circular dependency", as an edit of a single task is, and neither the goal nor its tasks are created.
- **A restored task no longer waits for a deleted one.** A task could be deleted while an archived task still depended on it. Once restored, that task waited for a task that was gone, or for a new one that had been given the same identifier. Deleting a task or a column now removes it from the dependencies of archived tasks, and restoring a task drops any dependency that is no longer on the board.
- **Tasks that wait for a goal start when the goal is finished.** A task that depends on a goal could stay blocked for good, so no agent was ever given it. This happened when an agent or a review completed the goal's last task after its `after_goal` hook had already succeeded, when the goal's last open task was moved to another goal or deleted with its column, when a task that was already completed was moved to Done, and when a goal was restored after its last open task had been deleted from the archive. On a board whose Done column has a space around its name, completing the last task in its edit form did not finish the goal either. The goal is now finished in all these cases, and the tasks that wait for it are unblocked, as they are when you drag the goal's last task to Done. A task that is already stuck is not changed: set its status to Open in its edit form.
- **The server log no longer holds the text of your tasks.** Every card move wrote the whole task to Stride's server log, with its title, description and notes and the name and email of the person it is assigned to. When an agent gave up a task, its reason was written there too. The log now says only which task moved, to which column and position and with which status, and whether a reason was given. The reason still reaches the people who are notified. Lines already in a log are not changed.
- **What agents report is no longer kept with a server error.** When a request ends in a server error, Stride stores the error so it can be fixed, and with it the data the request had sent. For an agent's report that was the failing command, the reason, the claim's number and the session key, before any password or key in them was hidden. The data of a claim, an activity report, a completion, a review and a goal's after-goal step is now left out, through the MCP server too. The address and the kind of the request are still stored, and so is the error's own message, which in rare cases quotes a value.
- **A hidden character can no longer make one agent look like another.** The names of agents were cleaned of control, direction and invisible characters when they claimed a task, but not in activity reports or on a task they created. Every one of those names is now cleaned the same way when it is stored, and a name with nothing left counts as no name. Names already stored are not changed. A null character in an agent name no longer ends an activity report in a server error, and one in a plugin's name or version is answered with a clear `422`.
- **The output of a goal's after-goal step no longer leaves in an export.** Stride stores what a goal's `after_goal` hook printed but never shows it, because it can hold secrets or internal paths. A workspace export and a legal hold's export carried it all the same, a hold's earlier versions included. Both now leave it out and keep the exit code, the duration, the time and who closed the goal, and importing an older archive drops it. A newly reported output is also cleaned of passwords and keys and cut to 2,000 characters before it is stored. `docs/workspace-export.md` and `docs/retention-and-legal-hold.md` say what is left out and why.
- **An agent that keeps failing no longer floods its followers.** Every failed attempt of a hook sent the agent's followers a notification, and by default an email, with no limit. Now at most 5 failed attempts of one hook notify you while an agent holds a task, and Stride stores at most 2,000 of its steps and hooks for that claim. A report past a limit is still accepted and still keeps the claim, and a new claim starts from zero. `docs/api/post_tasks_id_activity.md` and `docs/live-agent-view.md` describe both limits.
- **Passwords and keys in a failing command are hidden in more of the ways people write them.** An agent's failing commands and skip reasons are cleaned before Stride stores them, because everyone on the board can read them. Many usual forms came through unchanged: a password after `--password` or `mysql -p`, `curl -u user:password`, Basic authorization, short passwords in a database URL, variables such as `DB_PASS`, passwords in JSON, and the current keys of GitHub, GitLab, OpenAI, Anthropic, Stripe, npm, Google, SendGrid and temporary AWS access. They are now replaced, and the flag, name or host stays readable. A task's completion notes and security considerations are checked for the new key formats too. This is still a safety net, not a guarantee, so keep secrets out of your commands.
- **Removing the last row of a list in the task form is saved.** Removing the only key file, verification step or behaviour/test matrix row and saving said the task was updated, but the row came back. It is now removed.
- **Clearing an agent name or an actual metric keeps its section open.** When you cleared the only value in **Agent Tracking** or **Actual Metrics**, the whole section went away and everything you had changed in it was lost on save. The section now stays, and its changes are saved.
- **The task form saves only the fields it shows.** A member who altered the request behind the form could name any other person as a task's creator or as the one who completed it, change when it was claimed, or link a goal to another organization's delivery target. These values are now ignored when you create or edit a task, and an edit leaves a goal's target as it is. Everything you can see in the form is saved as before.
- **For operators: a report of links stored before these fixes.** `Kanban.Release.report_suspicious_links/0`, run with `bin/kanban eval`, lists tasks whose creator or completer shows no sign of ever having had access to the board, and goals linked to a target that has nothing in common with their board. It prints ids and counts only and changes nothing. A former member can appear, so check each link by hand.
- **A task's creator is always the person whose API token created it.** When a goal was created through the API together with its tasks, a request could name any other person as the creator of those tasks. The Agents page then showed that person's name or email and credited them with the work, even when they belonged to another organization. The creator in a request is now ignored, and the attempt is logged.
- **Archiving or deleting a goal's last open task finishes the goal.** When every other task of a goal was completed and you archived or deleted the last open one, the goal stayed unfinished, and the tasks waiting for the goal stayed blocked. The goal now moves to Done, as it does when its last task is moved there: the usual notification is sent and the tasks waiting for it are unblocked. It works for one task and for several archived together. A goal with another open task stays where it is.
- **Restoring a task from the archive updates its goal.** A goal in Done stayed finished when you restored an open task of it, and a goal whose restored tasks were all completed stayed unfinished. The goal is now reopened in the first case, and leaves Done unless the task itself lies there. In the second case it moves to Done.
- **Tasks waiting for a goal are unblocked when its after-goal step succeeds.** When a goal moved to Done because the step was reported as passed, its waiting time ran out or a person marked it as finished, the tasks that depend on it stayed blocked. They can now be claimed.
- **A task that needs no review no longer passes through Review for others to see.** Completing it moved it to Review and then to Done in two steps, so a page or app that looked in between showed it waiting for review for a moment. Both moves are now saved together. If the move to Done fails, the task stays in Doing and can be completed again.
- **A board deleted at the wrong moment no longer stops the apps' live updates.** When a board with a task waiting for review was deleted just as the app's Now list was being built, the app lost its live connection and showed the deleted board's review until it connected again. Stride now leaves that review out.
- **Closing a dialog keeps your place on the page.** Closing the **Release task** dialog with Escape or its close button put the keyboard focus on the agent's tile instead of the button, and closing a dialog on a board, such as **Edit task**, put it nowhere. However you close a dialog, the focus now goes back to what opened it. After a release, whose button is gone, it goes to the panel's column or the agent's page.
- **Three more dialogs work better by keyboard.** Escape in an attachment's preview closes only the preview, not the task dialog behind it. **Keep editing** in an agent's comment dialog puts the focus back in your text. The **Date range** dialog of the archive has a name for screen readers, closes with Escape, and returns the focus to its button after **Apply** or **Clear**.
- **A comment edited in two tabs no longer loses the first change.** When the same comment was open for editing in two tabs, the second **Save** replaced the first one without a word. Stride now keeps your text in the box, shows the newer text above it, and replaces it only when you click **Save** again.
- **The Agents page shows an agent once after it claims a task.** An agent that claimed a task through a subagent, such as `stride:task-runner`, could keep a **Between tasks** card beside its new tile for up to 30 minutes, and **Working** counted it twice. A subagent and its parent now count as one agent when Stride checks a session's signal against the tasks in progress, and a late signal removes the leftover card.
- **Moving a task from Review back to Doing on the board gives its agent a fresh hour.** When a review took longer than the claim's 60 minutes, dragging the task back left the claim expired: the agent's reports were refused and the agent showed twice on the Agents page. The claim is now renewed for 60 minutes, as it already was when a review sends the task back.
- **Restoring a goal brings its tasks back.** Archiving a goal archives its tasks too, but **Restore** on the board's **Archive** tab brought back the goal alone, so it looked as if its work was gone. The tasks that were archived with the goal now come back with it. A task archived on its own before the goal stays in the archive.
- **Latest activity names the agent of an after-goal step.** Every attempt of a goal's `after_goal` hook was listed under **Unknown** on the Agents page. A new attempt now names the agent that reported it or, when the report names none, the agent that finished the goal's last task. The goal's tile names the same agent, also when another agent finishes more work after the failure. Attempts from before this change stay as they were. `PATCH /api/tasks/:id/after_goal` takes an optional `agent_name`.
- **The apps list a goal whose after-goal step failed.** The Agents tab of the iPhone and Android apps listed only the goals an agent works on now. A goal's after-goal step runs when its last task is done, so a goal with a failed step was usually missing. It is now on the list, marked as failed, until the step passes or someone marks the goal as finished, as on the Agents page. `GET /api/me/agents` returns these goals in `goals`, in the same shape as before.
- **The agent pages are easier to read by headings.** The Earlier task page went from its own heading to a third-level one, so people who move by headings in a screen reader could think a part was missing. The task's title is now a second-level heading. The two number cards on the Agents page and the **As the apps see it** section of an agent now have a heading too. The pages look the same.
- **More of the task form and the task view is in your language.** The titles **New Task** and **Edit Task**, the messages that say why a key file, a verification step, a behaviour/test matrix row, a dependency or the technical details were refused, and the names of the workflow steps on a task were in English whatever language you use. They are now translated. In English, the workflow steps now read **Explore**, **Plan**, **Implement** and **Review**, as on the Agents page.
- **Two buttons have a name in your language.** Screen readers announced the × that closes a dialog and the button that shows a password in English, whatever language you use. Both names are now translated.
- **Up next says when a task waits for an archived one.** A task that depends on a task archived before it was done can never start, and the Agents page only named the task it waits for. It now says that the task is archived. A task that waits for several tasks also says when one of the others is archived or was deleted.
- **Finished today keeps up with who completed a task.** An open Agents page kept the old name in its **Finished today** list when someone changed **Completed By Agent** on a task, when the person who completed it got a new name, or a new email if they have no name, and when that person deleted their account after leaving the board. The list now updates by itself.
- **Resending an invitation no longer says it was sent.** **Resend** in the workspace settings said **Invitation sent again.** even when the mail server refused the email. It now says that a new link is being emailed and that the earlier link no longer works, so you know to choose **Resend** again if nothing arrives.
- **An agent that only sends heartbeats is no longer called Silent.** An open Agents page did not hear of heartbeats, so an agent busy with one long piece of work turned Quiet after 2 minutes and Silent after 30, and asked for your attention for nothing. The page now checks the agent's last signal before it changes the light, and an agent that starts to report again is Active within 15 seconds.
- **The app's Agents screen follows a task that is given to someone else.** While the screen was open, a task an agent held stayed with its old holder after someone changed its assignee, on its own, with its goal or together with other tasks. A goal's counts also stayed as they were when someone changed the goal or the status of a held task, or when a dependency blocked or unblocked it, and a goal completed in its form stayed on the list. The screen now shows these changes.
- **The open Agents pages show new names, targets and holders at once.** A task an agent made that someone moved into Doing did not show as the agent's, and in the app it stayed the agent's after someone moved it out, archived it or deleted it. A new name of an agent's owner, a goal's new or changed delivery target and a new board name also showed only after the page read its data again. The app's Agents screen now follows a new holder and a new owner's name too.
- **The Agents pages show only the message of your last action.** An earlier error stayed on the page beside the success of a later release, comment, follow or **Mark as finished**. Each action now takes the earlier message away. An agent's own page also no longer says that its data could not be refreshed once it has been, and a failed refresh no longer hides that an action was refused.
- **More browser titles are in your language.** The titles of the archive, the metrics pages and the dialogs for columns, tasks, members and board settings were in English for everyone. The heading of the column dialog follows your language too.
- **The page for submitting an issue has its own title.** Its tab and its search result only said **Stride**. They now say **Submit an Issue**, with a short description of what you can send, in your language.
- **The Review queue and Settings have their own browser titles.** Their tabs only said **Stride**. They now say **Review queue** and **Settings**, in your language.
- **The Agents page has its own browser title.** Its tab only said **Stride**, or kept the name of the agent's page you came from. It now says **Agents**, in your language.
- **Open pages follow a task that leaves Review.** When an agent took a task back to Doing after a review, an open board started again from scratch. It now just moves the card and leaves an open task form alone. A board also moves the card of a task that someone approves, where it could leave it in Review. A task you have open on its board now follows its moves between columns and the edits other people make to it. A goal's page follows a bulk action on several tasks even when the last of them belongs to another goal, and an agent's own page follows a renamed column and the archive of old completed tasks.
- **The notification bell no longer counts a deleted task.** Deleting a task deletes its notifications, but open pages kept counting them in the bell and kept them in the notifications list until you loaded the page again. Both now follow at once.
- **The Agents page shows a task's new title at once.** When someone renamed a task an agent was working on and nothing was waiting in Ready, its tile kept the old title until something else refreshed the page. The tile, the agent's open panel, the **Finished today** list and the agent's own page now follow such an edit within a second, whatever is in Ready. So do a new or a deleted goal, a new assignee, a finished task that someone reopens in its form and every other detail of a task they show. An edit of something they don't show, such as the description, makes the Agents page read the data again only while a task is in Ready, because **Up next** then depends on every task an agent holds.
- **The Agents page uses much less data while agents work.** Each step an agent reported sent the tile of every other agent with a running step to your browser again: 328 KB for 60 tiles. The page now sends only the tiles of the agent that reported, about 11 KB however many agents are at work, and sends nothing until there is something to show. When you choose one board, what agents do on your other boards no longer makes the page read and send everything again. The times on the tiles still move on every 15 seconds.
- **A claimed task keeps its files when someone saves it as Open or Blocked.** While an agent works on a task, no other agent is given a task that shares a key file with it. That stopped as soon as someone saved the claimed task as Open or Blocked in the task form, so a second agent could start on the same files. The task now keeps its files until it is completed or released, or its claim expires, both for the tasks agents are given and on the **Up next** card.
- **Up next shows a task in Ready that has the wrong status.** Agents never take a task in Ready that someone saved as In Progress or Completed in the task form, and the **Up next** card on the Agents page did not show it either, so it waited without anyone being told. The card now lists it with the tasks that cannot start yet, with the reason *Marked as in progress* or *Marked as completed*, translated in all seven languages. It counts as ready again once its status is set back to Open. Agents are still not given such a task.
- **Up next leaves out boards that agents cannot work on.** The **Up next** card on the Agents page listed and counted tasks on boards that are not AI optimized. Agents cannot connect to those boards, so nobody would ever take the tasks. The card now covers AI optimized boards only, and says *Nothing is ready to start.* when you choose another board. It also leaves out a task assigned to someone whose account is disabled or who may no longer change the board, and the tasks of a board where nobody is left who may. What agents are given has not changed.
- **Undoing a goal reassignment no longer assigns tasks to someone who lost access.** When a person was removed from the board, made read-only or disabled within the seconds that **Undo** is offered, undoing gave them their tasks back, and no agent could take those. Such a task is now left unassigned.
- **A comment you were writing is not lost when its task is deleted.** When somebody deleted a task while you were writing a comment on it, sending the comment removed your text. A comment that is still open now says that the task was deleted and shows your text so that you can copy it, with the names of the files that were not sent. The same goes when you are removed from a public board while a task is open there, and for the new text of a comment you were editing when the task or the comment itself was deleted. A private board you are removed from still closes, and so does the comment dialog on the Agents page. A task open on its board still closes when it is deleted. Text not sent by then is lost. The messages are translated in all seven languages.
- **Other ways a comment being written was lost.** Deleting the label, or removing the member, that a board was filtered by closed the task you had open and dropped your comment; the task now stays open. Pressing **Edit** on a second comment dropped the changes to the first; Stride now asks you to save or cancel those first. Saving a task's edit form dropped a comment written below it; the task is now saved only once that comment is added or cleared, and a message says so.
- **Release task appears as soon as you become an org-admin.** A board member who was made an org-admin while the Agents page or an agent's own page was open could release the tasks on the Organization's boards, but saw **Release task** only after a reload. The button now appears on both pages at once, and goes when the person stops being an org-admin. **Mark as finished** on a goal's tile appears the same way for a read-only member, about a quarter of a second later.
- **The sidebar follows the org-admin role without a reload.** When someone became an org-admin, or stopped being one, the pages they had open kept the old sidebar: a new org-admin saw no **Organization** link and no workspaces of the Organization in the switcher, and a former one kept a link that Stride refused. Open pages now show both as the role changes. The notification bell's lock still changes on the next page.
- **A goal leaves Doing when its last task in progress is released.** Claiming a goal's only open task moves the goal to Doing with it. When the agent gave the task back, the board's owner released it, or the person who held it lost access to the board, the task went back to Ready and the goal stayed in Doing, although nobody was working on it. The goal now goes back too, to the column a drag of the task would put it in, and open boards show the move. A goal with another task in progress in Doing stays there.
- **A release no longer takes a task from a person it was given to in the meantime.** When a task in Doing was assigned to someone else while its board's owner had **Release task** open on the Agents page, confirming took the task from the new person, although the confirmation named the earlier agent. The task now stays where it is, and the message says that it was claimed again or its assignee was changed. The same goes for a task whose assignee was removed. The task's tile then shows who has it now. The message is translated in all seven languages.
- **Marking a goal as finished no longer closes work you have not checked.** When the after-goal step was reported again, or another of the goal's tasks was finished, while **Mark as finished** was open on the Agents page, confirming closed the goal all the same. The goal now stays open and a message says why, so you can check the new work and press the button again. The message is translated in all seven languages.
- **Reassigning or reprioritizing a goal works on the goal as it is now.** When a goal was changed while its **Reassign** or **Reprioritize** dialog was open on a target's page, confirming could report success and leave the goal as it was, and **Undo** could give the goal or its tasks an older owner or priority, or fail. The change now always reaches the goal, and **Undo** restores what each task had just before it.
- **The comment dialog no longer asks about an edit you have saved.** After you pressed **Close** in **Comment on task** on the Agents page with an edit open, the question whether to discard your unsaved comment stayed when you saved the edit. It now goes once nothing is unsaved.
- **The real step shows while an agent reworks a task sent back for changes.** After a review asked for changes and the task went back to Doing, its tile, the panel and the agent's page said **Review gate** for the whole second round, with a time counted from the first, and a hook that was running said **No result reported**. They now show the step the agent is in and its own time, and no step until the agent reports one. The steps, hooks and results of the first round stay listed. The same goes for a third round, and for a task moved back by hand. An open page now also follows a task that goes back to Doing, and a hook that failed before the review no longer keeps the agent **Failed** afterwards. For a task in Review, the strip on the tile now shows the same steps as the panel, where it could say **Review** was still running.
- **Today's finished tasks stay on the Agents page on very large boards.** The page read the 5,000 tasks that changed last. When that many others changed later, for example when old tasks were archived in bulk, the tasks finished today, their count and the idle agents disappeared, though nothing had happened to them. The page now always reads the tasks agents hold, those finished in the last 8 days, those created, claimed or approved today, and each agent's latest task from the last 14 days, whatever changed since. Each of these has its own limit, so the page still loads quickly. An agent's own page and the agents list in the Stride apps do the same. An agent is also listed now when every task it finished was planned by another person's agent of the same name.
- **The Agents page keeps up when many agents report at once.** On boards with thousands of finished tasks, each step an agent reported made the page work out every agent again. When several agents reported many steps, the page fell further and further behind. Steps and hook results that arrive close together are now shown in one update, about a fifth of a second after the first of them, and only the agents that reported are worked out again. An agent's own page does the same.
- **A Blocked task that an agent holds can be released.** When a task in Doing was Blocked, the panel on the Agents page had no **Release task** button for its board's owner, and a release was refused with a message that the task was no longer held, which was not true. An owner can now release it like any task held in Doing. It goes back to Ready with nobody assigned, stays Blocked while a task it depends on is unfinished, and can be claimed once they are all done. A task that somebody set to Blocked by hand stays Blocked until its status is changed. A held task that somebody set to Open can be released the same way. `POST /api/tasks/:id/unclaim` accepts such a task from the agent that holds it too. A task that is released while a task it depends on is unfinished is now Blocked in Ready, where it used to be Open although nobody could claim it.
- **The message for a task that was not released is true.** When an agent moved its task to Review, or somebody archived the task, while its owner confirmed **Release task** on the Agents page, the page said that the task was no longer held, although the agent still held it. When the task had been deleted, the page told the board's owner that only a board owner can release it. The messages now say that the task was not released and what may have happened to it. They are translated in all seven languages.
- **A hook result names the agent that ran the hook when a task changes agents.** When one agent finished a task, a reviewer asked for changes and another agent then claimed it, the new agent's `before_doing` result was stored under the first agent's name. **Latest activity** on the Agents page showed it that way, and the first agent's *Earlier task* page could show the second agent's work. The results of `before_doing`, `after_doing` and `before_review` that come with a claim or a completion now name the agent that holds the claim, and the result of `after_review` names the agent that completed the task. Results stored before this change keep the name they were stored with.
- **A task sent back by a review no longer stays in the name of an agent that gave it up.** When a reviewer asked for changes and the agent then released the task, a person who finished it by hand finished it in that agent's name, also after another agent had taken it over. The task, **Finished today** and the metrics all credited the first agent, and **Latest activity** could say that it had moved the task to Review. Releasing such a task, or claiming a task that has an earlier completion, now clears who completed it, and the task's **History** keeps it. The verdict and the reviewer's notes stay for whoever works on the task next. Tasks finished this way before this change keep the name they have.
- **A reopened task no longer names its earlier agent and review.** A completed task that was moved out of Done, or given another status in its edit form, and then moved to Done by hand still named the agent that had completed it the first time, and could still say **Approved** although nobody had reviewed the new work. Reopening a task or a goal now clears who completed it, the review's verdict, reviewer and time, and the finished claim, and the next completion records its own. The task's **History** keeps the first completion and its review: it now has an entry for each. The reviewer's notes, the completion's summary and the reports stay on the task until an agent completes it again, which clears those it does not send. A task a reviewer sends back for changes keeps its review, and approving it later clears the notes of that request. **Latest activity** on the Agents page no longer says that the next agent moved the task to Review before it claimed it. Tasks reopened before this change keep the old agent and review until an agent completes them again, or until they are completed and reopened once more.
- **A task reopened in the edit form loses its completion time.** Changing a completed task back to Open, In Progress or Blocked in the edit form kept the time it had been completed at. The Agents page went on listing it under **Finished today**, and when it was really completed the old date stayed, also in the metrics. The time is now cleared with the status, and completing the task again records the new time. Saving a completed task without changing its status keeps its time. Tasks reopened this way before this change keep their old time until their status is changed in the form or they are moved to a column other than Done.
- **A goal follows a status changed in a task's edit form.** Reopening a task of a finished goal in its edit form left the goal, and its delivery target, complete. The goal is now reopened too, and completed again with a new time once all its tasks are completed. Completing a goal's last open task in the form now moves the goal to Done, as moving that task to Done does. A goal that is reopened while it stays in Done is no longer listed under **Completed Goals** in the metrics.
- **An open Agents page follows a status changed in the edit form.** **Finished today** and its count kept showing a task that was reopened in its edit form, and left out one that was completed there, until something else changed. The page now updates by itself.
- **A blocked task moved to Done is completed.** Dragging a blocked task to Done, or moving it there with others from the board, left it Blocked without a completion time, so it was missing from **Finished today** on the Agents page and the tasks waiting for it could not be claimed. It is now completed like any other task moved to Done, also when it still waits for another task itself, and the tasks waiting only for it are unblocked. A blocked task moved to any other column stays Blocked, as before. A task that was moved to Done while blocked before this change is completed when you move it out of Done and back.
- **Saving an edit form no longer reopens a task finished in the meantime.** Changing a task's dependencies in a form that was opened before someone moved the task to Done could put the task back to In Progress while it stayed in Done. It now stays completed.
- **A new task can be saved as Completed.** The New task form offered the status Completed and then refused it without saying why. The task is now created with the time of saving as its completion time, as the edit form already did.
- **A task created in Done is completed.** A task or goal created straight into the Done column on the website was stored Open without a completion time. It is now completed at the time of saving, like a task moved to Done, and its goal follows. The API refuses such a create instead: `POST /api/tasks` and `POST /api/tasks/batch` return 422 with a message that says what to do, and create nothing, so an agent claims and completes its work and its hooks run. `docs/api/post_tasks.md` describes it.
- **The Agents page tries again by itself when it could not read its data.** After a short database fault the Agents page (`/agents`) stayed out of date, with a message that its data could not be refreshed, until something changed on one of your boards. It now tries again after 2 to 3 seconds and waits longer after each further failure, up to 60 to 90 seconds. The message goes once the data is read. Selecting an agent or choosing another board during the fault no longer empties the page, hides the message or closes an idle agent's panel. `docs/live-agent-view.md` describes it.
- **The Agents page no longer follows a board you lost while it was opening.** If you were removed from a board in the moment the Agents page (`/agents`) or an agent's live page was opening, the open page could go on receiving that board's activity, on the Agents page with the text of a failed command, until you reloaded it. Both pages now check your boards again once they are listening, so a board you lost meanwhile is not followed and nothing of it is shown.
- **A goal whose `after_goal` hook failed stays open.** Five minutes after a goal's last task was finished, Stride marked its `after_goal` hook as succeeded and moved the goal to Done even when an agent had reported that the hook failed, so work that was never pushed looked finished. That now happens only when no report has arrived. A goal whose last attempt failed stays where it is, with its attempts kept, until an attempt succeeds, and the Stride apps keep listing it under the decisions waiting for you. See `docs/api/patch_tasks_id_after_goal.md`.
- **A task sent back for changes no longer counts as completed.** A task in Review that already had a completion time kept it when a reviewer sent it back to Doing, so the Agents page still counted it as completed. The time is now cleared, as on every other move to Doing.
- **A released agent can no longer complete a task another agent of the same member has claimed.** When a board owner released a task and another agent of the same member claimed it, the first agent could still complete it, and the second agent's own completion was then refused. `PATCH /api/tasks/:id/complete` and the `stride_complete_task` tool now take the optional `claim_id` the claim returned. A completion that names a claim that is over (released, claimed again, finished or expired) is refused with `409 not_claim_holder`, says nothing about who holds the task, and changes nothing. A completion that sends no `claim_id` works as before, so the check protects only tasks whose agent sends it. See `docs/api/patch_tasks_id_complete.md`.
- **Followers of an agent hear about each completed task once.** The notification for a completed task could go missing when the task was moved by hand between Review and Doing, reassigned in Review, or finished by a person after the agent's own move to Done failed, and could arrive twice when **Needs review** was switched off before the completion was sent again. Each completion is now announced once, whichever way the task gets to Done.
- **Open agent pages follow a claimed task that is archived, deleted or moved by hand.** The Agents page, its wall, an agent's live page and the Agents tab of the Stride apps kept showing such a task until the next agent event on its board. They now update by themselves within about a second, also when the task is restored from the archive, so two open pages show the same numbers.
- **Changing a task's dependencies no longer leaves it stuck.** A blocked task whose dependencies are removed is unblocked, a task an agent is working on stays in progress when its dependencies are complete, and a task can no longer be made to wait for the goal it belongs to, which neither could ever finish. The API answers with the status the task ends up with.
- **A goal is not moved to Done over open work.** A goal that was given another task while it waited for its `after_goal` hook stays where it is when the hook succeeds, and moves to Done once that task is finished.
- **An agent working on a long task is no longer shown as Stuck.** The Stride plugin for Claude Code now sends a heartbeat about once a minute while it holds a claim, on any tool call and between the commands of a `.stride.md` hook section, to `POST /api/tasks/:id/activity` with the `claim_id` the claim returned. Each accepted heartbeat extends the claim to 60 minutes after it, so a claim expires only after an hour without one, and an agent that sends them is Silent on the Agents page after 30 minutes without a signal (the Stride apps and `GET /api/me/agents` still say Stuck). An agent whose claim sends no heartbeat, on an older plugin or with `STRIDE_LIVE_REPORTING=0` set before the claim, is Stuck after an hour without its task moving, as before. Both are defaults that whoever runs the Stride server can change. A heartbeat answered `409 not_claim_holder`, `claim_released` or `claim_expired` means the task is no longer the agent's: the plugin stops sending them and tells the agent once to stop and move on to the next task. See `docs/AI-WORKFLOW.md` and `docs/AGENT-HOOK-EXECUTION-GUIDE.md`; the Resources guide *Watching Your Agents* gives the new Silent and Stuck rules.
- **An agent working between tasks is no longer shown as Idle.** After a task is completed, an agent may still run the `after_review` or `after_goal` hook, or a retro, while it holds no claim. The Stride plugin for Claude Code now sends a session signal on the heartbeat path while no task is claimed, at most once a minute, to the new `POST /api/agent_sessions/signal` with the SHA-256 of the session id and never the id; it is answered `202` with `{"directive": null}`. A session that has signalled in the last 30 minutes is **Between tasks**: on the Agents page (`/agents`) it has a card of its own on its agent's row and counts toward Working, never Idle, and the header shows how many of the working agents are between tasks. In the Stride apps the working count includes it, and `GET /api/me/agents` adds `between_tasks`. The session ends when it claims a task, or 30 minutes after its last signal. See `docs/AI-WORKFLOW.md`, `docs/AGENT-HOOK-EXECUTION-GUIDE.md` and `docs/api/post_agent_sessions_signal.md`; the Resources guide *Watching Your Agents* explains Between tasks.

## [3.4.0] - 2026-11-29

### Added

- **Programs: group targets that have to land together.** A program holds delivery targets the way a target holds goals, for an effort such as a launch that needs the web, iPhone and Android releases at once. It has a name, a target date and an optional description, and shows one status, one progress bar and one estimate pooled from every goal of every member target. A target is in at most one program, and programs never nest. The boards page has **New Program** and **Archived programs** links and a Programs strip above the Targets strip, soonest first. The owner's program page lists each member target with its own status and progress, and a complete program can be archived and later unarchived. The owner is emailed, **Program status changed**, when a program becomes at risk or misses its date, and can turn that email off under **Program status** in notification settings. The Stride app reads programs through `GET /api/me/programs` and `GET /api/me/programs/:id`, which are part of the app plan. Only the owner can edit a program, archive it or open its page; anyone who can see one of its targets sees its card. A program can take a target you own or one with a goal on a board you can edit, and a target's owner can always take it out of a program with **Remove from program** on the target's page. See `docs/programs.md` and `docs/api/me_programs.md`.
- **A half-day session band on the home page.** The home page has a small copy of the `/HitMe` flyer card, **Book a half-day session**, linking to the `/HitMe` page.
- **A blog, behind a flag.** `/blog` lists posts written as markdown files in the repository, five to a page, with tag filters, search, author pages and an RSS feed at `/blog/feed.xml`. The posts from cheezyworld.ca, including the 16-part AI Kanban series, have moved here. It stays hidden until the `blog` feature flag is turned on. See `docs/blog.md`.
- **Google Ads sign-up conversions, with consent.** Stride can now tell Google Ads when a visitor who came from an ad signs up, so campaigns can be measured by sign-ups. It runs only on the home, pricing, resources and sign-up pages, and only after the visitor accepts a new ad measurement prompt. The prompt offers Accept and Decline with equal weight, and the choice can be changed later from its pill or from `/privacy`. Nothing loads from Google before a visitor accepts, and nothing loads at all on any other page or inside the app. Google receives page addresses without their query string or fragment, and never an email address, account details or board data. The tag is never used for personalized ads or remarketing. A sign-up sends one conversion, and a reload sends none. The Content Security Policy is widened for Google's exact origins on those five routes only. `/privacy` names Google, its cookies and how to withdraw. Everything stays off until `GOOGLE_ADS_TAG_ID` and `GOOGLE_ADS_SIGNUP_CONVERSION_LABEL` are set and the `google_ads_conversion` flag is on, and turning the flag off rolls it back without a deploy. Umami analytics is unchanged. See `docs/google-ads.md`.
- **An email when a new device signs in.** Each time the Stride app signs in on a new phone or tablet, the account's owner is emailed the device's name and a link to revoke it under **Devices** in settings, so a sign-in they didn't start is noticed.

### Changed

- **Updates to the demo page.**
- **Viewers can open a target's page.** Someone who can access every board a target's goals are on can now open its page read-only, without the owner's edit and archive controls.
- **The Blog link left the site header.** The header and the mobile menu no longer link to the external blog.
- **Updates held in quiet hours arrive when they end.** A mention, a review of your task, a finished goal or a target's status change that came in during quiet hours used to be dropped. Each is now sent once quiet hours end. Decisions waiting on you still wait for the morning summary.
- **A phone's notifications follow the account signed in last.** When a second account signs in to the Stride app on a phone the first never signed out of, the phone's notifications now go to the second account, and the first account's device stops receiving them. The first account's audit log records that its notifications moved to another install.
- **A locked plan's decisions say why.** Approving or requesting changes on a review whose board your plan no longer covers now answers that the plan is required, as opening the review does, instead of Not found. A review you cannot see still answers Not found.
- **Review decisions check in one order.** Asking to approve, approving and requesting changes now check, in this order, that you can see the task, that your plan covers it, that the request is well formed, that the review is still waiting, and then the notes.
- **The app API says when a target or program was archived.** Target and program responses carry `archived_at`, empty while they are live, so the app can mark an archived one.

### Fixed

- **A board modal opens again after browser Back and Forward** are pressed before its close finishes.
- **A failed metrics export returns to the same filters**, built from the filters it parsed rather than the raw request.
- **Log out is visible in the sidebar on phones.**
- **The board's goal pills are in identifier order**, so G9 comes before G10.
- **An archived goal counts as done only when its work was done.** A goal archived without a reason, or as completed while its tasks were still open, no longer counts as complete in a target's progress, so a target can no longer be archived as complete over unfinished work.
- **At risk is measured on one calendar.** A target's pace now reads the day it was created in your time zone, like today, so people far east or west of UTC no longer see a new target badged At risk, or a slipping one badged On track.
- **Names that render as nothing are refused.** A name made only of variation selectors now counts as blank, like one made only of spaces.
- **Out-of-range input gets a form error instead of a crash.** A target date before year 1 and a target name over 255 characters are refused on the form.
- **A request for changes from the app no longer lands on newer work.** When an agent resubmitted a review within the same second as the last round, a request for changes sent from a phone or tablet still showing the earlier round was applied to the new work. Each review round is now stamped later than the one before it, so that request is refused as resubmitted.
- **The app forgets a deleted board at once.** When a board's owner deleted it, the Stride app's Now and Agents screens kept showing its decisions and agents until something else changed, and approving one of those reviews failed. Deleting a board now updates them straight away, and a web page open on the deleted board returns to the boards list.
- **An app sign-in ends exactly on time.** A device's sign-in lasts 90 days, but an access token issued in its last hour still worked for up to an hour after it ended. That token now expires when the sign-in does.
- **The app no longer shows an archived goal as open.** Opening an archived goal from a notification or a saved link showed it as a live, open goal, though the Goals list leaves archived goals out. The app now gets the same Not found it gets for any goal that has gone.

## [3.3.0] - 2026-11-25

### Added

- **A live demo board anyone can watch.** The new public page `/demo` shows a sample board on which AI agents claim tasks, run their hooks and move cards from Ready to Done, with a feed of what each agent just did, including a hook that fails and is fixed. A sample goal moves with its tasks, and the goals strip above the columns fills as its children are done. When the script ends the replay starts again. It needs no account, nothing on it can be changed, and it never touches real boards or tasks. It has the marketing header and footer, like the home page, and looks the same signed in or out. The home page links it from a new band under the hero. See `docs/demo-board.md`.
- **Turn the app preview on from an admin page.** Site admins can now open `/admin/feature-flags` to turn the mobile app preview on for chosen users, by email, and later for everyone, without a console. The page shows each flag's state and the users who have it, removes a user with one click, and asks for a confirmation before turning a flag on or off for everyone; turning it off for everyone keeps each user's own gate. A change applies the next time those users load a page, with no restart, and every open copy of the page updates at once. Each change is written to the audit log as **Feature flag turned on** or **Feature flag turned off**, with the flag's name, whose gate changed and the scope, never an email address. Only site admins can reach the page, which has no link yet. See `docs/feature-flags.md`.
- **Sign in to the Stride app through the browser.** The Stride mobile apps sign a phone or tablet in through the system browser. `GET /oauth/authorize` asks you to sign in as on the web, with your Organization's single sign-on and two-factor rules, then shows a confirmation naming the device and your email, with **Allow** and **Cancel**. **Allow** hands the app a code that works once, for 60 seconds, and is stored only as a hash; a request that fails any check gets an error page and never returns to the app. `POST /oauth/token` trades the code for an access token that lasts an hour and a refresh token that lasts 30 days, never past 90 days from sign-in, and is replaced on every use. A refresh token or code used twice signs the device out. `POST /oauth/revoke` signs a device out. Both are rate limited. Device tokens are not for agents: every agent route that takes an API token refuses one, and the app's routes refuse an agent's API token. Signing in is written to the audit log as **Device signed in**. See `docs/api/oauth.md`.
- **`GET /api/me` and the app's version check.** The first route the Stride app calls returns you, your Organization and its workspaces, whether your plan includes the app, the minimum app versions, the phone review limits and the signed-in device. An app below the minimum version for its platform gets `426 app_update_required` with a store link, even when its token has expired; a deployment sets the minimums with `STRIDE_IOS_MIN_VERSION` and `STRIDE_ANDROID_MIN_VERSION` and the links with `STRIDE_IOS_STORE_URL` and `STRIDE_ANDROID_STORE_URL`. The app is a new Organization plan feature, `mobile_app`: while plans are enforced, every app route except `GET /api/me` and the device routes answers `403 plan_required` without it. No app response is ever cached. See `docs/api/me.md`.
- **See and revoke your signed-in devices.** Four `/api/me/devices` routes let the app list your devices, keep the current one's push token, language and time zone up to date, sign itself out and revoke another device. They never need the plan, so anyone can sign out. On the web, the Devices section of Settings lists your devices with **Revoke**, and an org-admin can revoke a member's devices from the member's **Devices** button on the Organization page. Every revocation closes the device's live connection and is written to the audit log as **Device revoked** with its reason. See `docs/api/me_devices.md`.
- **The decisions waiting on you, for the Stride app.** `GET /api/me/decisions` returns what is waiting on you for the app's Now screen: reviews, released tasks, expired claims, failed goal hooks and empty Ready columns with idle agents, ordered by how much each holds up, at most 100, with summary counts. `GET /api/me/reviews` returns only the reviews, in the same order. Both need the Organization plan and leave out boards outside it. See `docs/api/me_decisions.md`.
- **Review a task in the Stride app.** `GET /api/me/reviews/:task_id` returns one pending review: its summary, the reviewer's verdicts, the acceptance criteria, the security review, the behaviour matrix, the changed files with the flagged ones first, the size of the change and whether this device may approve it. `GET /api/me/reviews/:task_id/files/:index` returns one changed file's diff, highlighted on the server, with the reviewer's notes on it. A review on a board you cannot write to answers not found, as an unknown task does. See `docs/api/me_reviews.md`.
- **Approve or request changes from the Stride app.** An approval takes a single-use challenge signed with a key the device keeps behind Face ID, a fingerprint or its passcode, and the server checks the signature against the key registered at sign-in. A phone cannot approve a change of more than 10 files or 500 changed lines, which answers `422 too_large_for_phone`; a tablet or the web can approve any size, and a phone can still request changes on it. Requesting changes sends the task back with your notes. An `Idempotency-Key` header makes a retried decision safe for 24 hours. Both decisions, on the web or in the app, are written to the audit log as **Review approved** or **Review changes requested**, with where they were made and the change size, never the notes or the title. See `docs/api/me_review_approval.md` and `docs/api/me_review_request_changes.md`.
- **Push settings for the Stride app.** `GET` and `PUT /api/me/notification_settings` read and change your push settings: the mode, **Decisions only** by default or **Every event**, the eight push switches, quiet hours and the time zone they follow. The web's notification preferences page shows the same settings in a new Push column, saved through the same path, so a change on either side is what the other shows. See `docs/api/me_notification_settings.md`.
- **Push notifications to the Stride app.** Stride can now send push notifications to the app through Apple's and Google's push services, only with the Organization plan and only to a device that can receive them. A push shows only what kind of event it is, the task's identifier and title, a target's name and date, and counts; never review notes, hook output, code or comment text. Quiet hours are off until you turn them on; during them, 22:00 to 07:00 unless you choose others, pushes are held, not sent later, and one summary push follows when decisions still wait. Each platform stays off until its production settings are in place, and development and tests never contact Apple or Google. See `docs/push-notifications.md`.
- **Hide task titles in push notifications.** An Organization's org-admins can turn on **Hide task titles in push notifications** in the **Notification privacy** card on the Organization security page. Pushes to its members then read, for example, "W2701 is ready for review", and a target's name is replaced too. It is off by default, and each change is written to the audit log. See `docs/organization-security-policies.md`.
- **Boards, columns and promoting for the Stride app.** The person API the Stride mobile app calls has three new routes for its Boards tab. `GET /api/me/boards` returns the boards you can see, across your workspaces, with each one's task counts per column and how many of its agents are idle. `GET /api/me/boards/:id/columns/:name` returns one column's tasks, 100 to a page. `POST /api/me/boards/:id/promote` moves up to 100 Backlog tasks to Ready in one step, as the web's Backlog arrow does, and can set whether they need review; a task already in Ready is reported, not moved again. When two columns share a name, the leftmost one is the one counted and read. All three take a device token and need the Organization plan, and the promote needs edit access to the board. See `docs/api/me_boards.md`.
- **Tasks, replies and capture for the Stride app.** The person API the Stride mobile app calls has four new task routes. `GET /api/me/tasks/:id` returns one task. `POST /api/me/tasks/:id/comments` adds a reply. `POST /api/me/tasks/:id/move_to_backlog` moves a released task in Ready, or a task in Doing whose claim has expired, back to Backlog and clears the expired claim. `POST /api/me/tasks` captures a new work task or defect into a board's Backlog, marked as created from the app. All four take a device token and need the Organization plan; a move and a capture need edit access to the board. A task on a board you cannot see answers not found, as an unknown id does. See `docs/api/me_tasks.md`.
- **A live-updates socket for the Stride app.** The Stride mobile app can now open a socket at `/api/socket` to get updates while it is open. It first calls `POST /api/me/socket_token` with its device token, which returns a socket token that works once, for 60 seconds, for that device only. The socket refuses a token that is expired, already used, or from a device that was signed out, and never accepts the device token itself. Signing a device out, from the app, another device or the web, closes its socket. Only a hash of each used token is stored. The route needs the Organization plan. See `docs/api/me_socket_token.md`.
- **Live Now and Agents updates for the Stride app.** The Stride app's socket now carries two channels, so the Now screen and the Agents tab update while the app is open instead of polling. `me:inbox` pushes the decisions waiting on you, exactly as `GET /api/me/decisions` returns them, and `me:agents` pushes your agents and the goals they work on, exactly as `GET /api/me/agents` returns them. Each sends everything when the app joins, so a reconnect never misses a change, then sends everything again at most once a second, and only when something changed. They follow only the boards you can see that the plan unlocks: when you are added to a board or removed from one, they start or stop following it. Joining checks again that the device is still signed in and needs the Organization plan. See `docs/api/me_channels.md`.
- **Agents and goal hook results for the Stride app.** The person API the Stride mobile app calls has two new read routes for its Agents tab. `GET /api/me/agents` returns the agents `/agents` shows, with each one's status, current task and completed counts, and the open goals they are working on now, with each goal's task counts, which never count the goal itself, and whether its `after_goal` hook failed. `GET /api/me/goals/:id/after_goal` returns a goal's last `after_goal` attempt: its exit code, duration and report time. It never returns the hook's output, which can hold secrets and which no web page shows. Both take a device token, need the Organization plan, and leave out boards outside it. See `docs/api/me_agents.md`.
- **Goals and goal status for the Stride app.** The person API the Stride mobile app calls has two new read routes for its Goals list and Goal screen. `GET /api/me/goals` returns the goals on every board you can see, across your workspaces, newest first and 100 to a page, filtered to open (the default), done or no target, with each filter's count. Each row names its board and target, counts its tasks the way target progress does, and says how many of its reviews are waiting on you and whether its `after_goal` hook failed. `GET /api/me/goals/:id` returns a goal with its tasks grouped by column, each with the agent on it and when it entered its column, and the number of done tasks that are archived. Both take a device token, need the Organization plan, and leave out boards outside it. See `docs/api/me_goals.md`.
- **Targets and target status for the Stride app.** The person API the Stride mobile app calls has two new read routes for its Targets list and Target screen. `GET /api/me/targets` returns every target you can see, as `/agents` lists them, soonest first, with its status, target date, estimated completion, number of goals, completed and total task counts, and whether you own it. The status is the web's, worked out in your phone's time zone, and arrives as a fixed value the app translates. `GET /api/me/targets/:id` returns a target you own, with a row for each of its goals and, when it is at risk, why: an estimate that slipped past the target date, or the goals whose agents are stuck or dormant. Anyone else gets not found. Both take a device token, need the Organization plan, and leave out goals on boards outside it, while a target's status and counts stay the web's. See `docs/api/me_targets.md`.
- **Stride links can open the Stride app.** The site now serves `/.well-known/apple-app-site-association` and `/.well-known/assetlinks.json`, which iOS and Android check before a link opens an app instead of the browser. Only six pages open the app: the review queue, Agents, a board, a goal, a task and a target. Every other link stays in the browser. Both files are public and need no sign-in. The app ids come from four new variables, `STRIDE_IOS_TEAM_ID`, `STRIDE_IOS_BUNDLE_ID`, `STRIDE_ANDROID_PACKAGE` and `STRIDE_ANDROID_CERT_FINGERPRINTS`; with none set, both files list no apps. See `docs/universal-links.md`.
- **Time to act on decisions is measured.** The first time someone approves or asks for changes on a review, moves a released or expired task, fills an empty Ready column, or replies on a released task or a failed goal, from the Stride app or the web, Stride now records how long that decision waited. Only the first action on each decision counts, and actions by agents never do. Operators see it as the `[:kanban, :decision, :acted_on]` telemetry event, stored with the other metrics; see `docs/telemetry.md`.
- **Guides and API reference on the site.** The new page `/docs` publishes five agent guides, *Getting Started with AI*, *AI Workflow*, *MCP*, *Authentication* and *Agent Hook Execution*, with the API index and the agent endpoint pages. Resources, the footer and the mobile menu link it. See `docs/docs-site.md`.
- **A page for each agent runtime.** `/integrations` lists the six coding agents Stride has a plugin for, Claude Code, Codex CLI, Gemini CLI, GitHub Copilot, OpenCode and Pi. Each has its own page with what the plugin adds, its install commands and a first task. The footer links the list. See `docs/integrations-pages.md`.
- **A feed of releases.** `/changelog/feed.xml` is an Atom feed of Stride's releases, for a feed reader.
- **A signup for release announcements.** The changelog page has a form that takes an email address. Nothing is added to the list until you confirm the emailed link, which works for 7 days, and a signup that is not confirmed is deleted. Every email carries an unsubscribe link.
- **Better search results and link previews.** Public pages have their own titles and descriptions, in all seven languages except for the English guides, a preview image when a link is shared, structured data, a `sitemap.xml`, a `robots.txt` that allows crawling only on the host it is turned on for, and an `/llms.txt` summary for AI assistants. Signed-in pages, and pages with a token in their address, ask search engines to leave them out. See `docs/seo.md`.
- **Cookie-free visitor counts, for operators.** An operator can connect a Umami server to count visits to public pages. It is off unless `UMAMI_SCRIPT_URL`, `UMAMI_WEBSITE_ID` and `UMAMI_HOST_URL` are all set, sets no cookie, identifies nobody, and leaves query strings out of what is recorded. Signed-in pages and pages with a token in their path don't load it. See `docs/analytics.md`.

### Changed

- **Task comment times now end in `Z`.** A task comment's `inserted_at` and `updated_at` were sent with no offset, such as `2026-10-07T15:40:52`, while its `edited_at` already ended in `Z`, so a client reading them as ISO 8601 date-times could reject them or read them as local time. `GET` and `POST /api/tasks/:id/comments`, the comments on `GET /api/me/tasks/:id` and `POST /api/me/tasks/:id/comments`, and the MCP `stride_add_comment` tool now send both in UTC with a `Z`, such as `2026-10-07T15:40:52Z`, and the API contract marks them as date-times. The stored values are unchanged, so a client that strips the `Z` reads the same time as before. A task's own `inserted_at` and `updated_at` are not changed. See `docs/api/get_tasks_id_comments.md`.
- **The push settings show only when they can matter.** Pushes reach only the Stride app, which hasn't shipped, so the Push switches, the push mode and quiet hours on the notification preferences page, and the **Notification privacy** card on the Organization security page, could change nothing anyone would see. The notification preferences page now shows the push settings only while the app preview is turned on for you, or while you have a device that can receive pushes. The security page shows **Notification privacy** only while the app preview is turned on for the org-admin viewing it, or while hiding titles is already on, so a policy in force can always be turned off. Saving the security page without the card keeps the stored setting. Email and in-app switches are unchanged. See `docs/api/me_notification_settings.md` and `docs/organization-security-policies.md`.
- **The device lists show only when they can matter.** Until the Stride app ships, nobody has a phone or tablet signed in, so the Devices tab in Settings and a member's **Devices** button on the Organization members page could only ever be empty. Settings now shows Devices only while the app preview is turned on for you, or while you still have a device signed in, so a device that exists can always be revoked. The members page shows a member's **Devices** button only while they have a device signed in. Revoking the last one closes the list and removes the button. See `docs/api/me_devices.md`.
- **The help pages say when the app's controls appear.** The Resources guides for your account, your notifications and your Organization now say that the Devices tab, the Push switches with their push mode and quiet hours, a member's **Devices** button and the **Notification privacy** card appear once the Stride app is in use, so nobody goes looking for a control they can't see yet. For developers, the feature flags guide now covers checking a flag, the three screens the preview hides, what it leaves alone, and how it is opened up and later removed. See `docs/feature-flags.md`.
- **Dates and times show in your time zone and language.** Tasks, boards, goals, the archive, the review queue, agents, targets, metrics and their PDF and Excel exports, settings, the Organization console and the admin pages show dates and times in your own time zone, in your language's format, instead of UTC with English month names. See `docs/dates-and-times.md`.
- **A `401` names the sign-in scheme.** A `401` from the agent API, the Stride app's API or MCP now carries a `www-authenticate` header: `Bearer` when no token was sent, and `Bearer error="invalid_token"` when one was refused. The response bodies are unchanged. See `docs/api/README.md`.
- **Request-changes notes are limited to 10,000 characters.** The web and the Stride app's API refuse longer notes and say so; they are never cut short. A workspace import with longer notes is refused too. Longer notes already stored are kept, and the task can still be edited. See `docs/api/me.md`.
- **A board API token needs an AI Optimized board.** A token can be created only on an AI Optimized board, and a board's tokens stop working, with a `401`, when the board is switched to another mode. They are not revoked and work again when it is switched back, the rule workspace tokens already follow. See `docs/AUTHENTICATION.md`.
- **A young goal's throughput chart covers only its own life.** The chart in the goal page's sidebar showed 12 bars even for a goal younger than that. It now shows 2 to 12, as many as the goal's age calls for.

### Security

- **Error pages for a refused form carry the security headers.** A browser form refused for a missing or foreign CSRF token got a `403` without the Content Security Policy and the other headers that normal pages carry. It now gets them. See `docs/error-pages.md`.
- **A new API token is kept out of crash reports.** The value shown once when a board or workspace token is created is now hidden in logs and crash reports.
- `db_connection` is upgraded to 2.10.3 for [EEF-CVE-2026-133555](https://osv.dev/vulnerability/EEF-CVE-2026-133555) and `plug` to 1.20.4 for [EEF-CVE-2026-120287](https://osv.dev/vulnerability/EEF-CVE-2026-120287).
- `plug` is upgraded to 1.21.0 for [EEF-CVE-2026-155471](https://osv.dev/vulnerability/EEF-CVE-2026-155471). API clients can still send a JSON body of up to 8 MB. The parts of a multipart body that are not files are now limited to 1 MB, as form bodies already were, and a JSON body made of very many tiny values can be refused with a `413` below 8 MB. See `docs/api/README.md`.

### Fixed

- **A `HEAD` on the board archive export is no longer counted as an export.** A `HEAD` on a board's archive export read every archived task, built the whole CSV, was counted in the export metrics and then had its body dropped. It now gets the same status and headers with no body, builds nothing and is not counted, and it is refused exactly as a `GET` would be. A `GET` is unchanged. See `docs/telemetry.md`.
- **A `HEAD` on the metrics exports is no longer counted as an export.** A `HEAD` on a board's metrics export or on the workspace metrics export built the whole PDF or workbook, was counted in the export metrics and then had its body dropped. It now gets the same status and headers with no body, builds nothing and is not counted, and it is refused exactly as a `GET` would be. A `GET` on both is unchanged. See `docs/telemetry.md`.
- **A `HEAD` on the audit log export no longer records an export.** A `HEAD` on the site-admin audit log export got the download's headers and no body, as it should, but it also read the whole filtered audit log, wrote an `audit_log_exported` row and was counted in the export metrics, so the audit log recorded an export that never happened. It now gets the headers alone: nothing is read, recorded or counted. A `HEAD` on a workspace export download is no longer counted as a download in the export metrics either. A `GET` on both is unchanged. See `docs/telemetry.md`.
- **A column whose tasks others depend on can't be deleted.** Deleting a column deleted its tasks even when a task in another column still depended on one of them. That task then stayed blocked for good, agents could never claim it, and nothing on the board said why. The column's delete confirmation now says how many tasks in other columns depend on tasks in it and offers only **Cancel**, and the delete is refused if such a dependency is added while the confirmation is open. Dependencies inside the column, and archived tasks that depend on it, don't block the delete.
- **Deleting a column now says how many tasks go with it.** Deleting a column also deletes every task in it, archived ones included, but the old prompt gave no count and never mentioned the archived tasks, which the board doesn't show. A column's **Delete** now opens a confirmation that names how many open and archived tasks will be deleted with it, counted when you click it. An empty column's confirmation only asks whether to delete it.
- **Workspace exports keep tasks captured in the Stride app marked as such.** A task captured in the Stride app is stored as created from the app, but a workspace export left that out, so the task lost it on import. Each task in an export now carries `created_via`, and an import keeps it. An archive written before this imports as before, with no `created_via` on its tasks. See `docs/workspace-export.md`.
- **A task's history now shows every move an agent's task makes.** When an agent claims a task, unclaims it or completes it, when a task that skips review moves on to Done, when a claim is released because its holder loses access to the board, and when a review approves a task, asks for changes or rejects it, the task's history now shows the move, such as "Moved from Ready to Doing" or "Moved from Doing to Ready". Before, none of these moves left a line in the history, so a task could show a move back to Ready with no move into Doing before it, and the Stride app's Goal screen could show a task as in its column since an earlier move.
- **The `/boards` cards and the Now screen count a repeated column name once.** On a board with two columns of the same name, the `/boards` card, the board header and the weekly digest email added both columns up, and the Now screen's "Ready is empty" card read both Ready and both Backlog columns, while the Stride app's Boards tab counts only the leftmost, the column a claim, a promote and the web's Backlog arrow use. The web now counts only the leftmost column of a name too, so the web and the app show the same numbers.
- **An archived task no longer makes its agent look busy or stuck.** A task archived while still in Doing or Review kept its agent shown as working, waiting or stuck on `/agents` and in the Stride app's Agents tab, showed as the agent's current task, and, as a stuck agent, could list its goal as stalled under an at-risk target. The agent's status, stuck flag and current task now leave archived tasks out, everywhere the roster is shown, including the idle-agent counts on the Now screen and the Boards tab. An archived task is still work the agent did, so it still counts toward the agent's completed counts and last activity. See `docs/api/me_agents.md`.
- **The goal page updates live.** A change to a goal or its child tasks now shows on an open goal page without a reload, and deleting the goal takes its viewers to the board.
- **Review wait is measured from the review request.** The metrics now measure how long a task waits for review from when review was requested to when it was reviewed. A task with no request time is left out instead of counted.
- **A failed metrics PDF says so.** When the PDF of a metrics page can't be printed, you are taken back to the page with a message that the export failed, instead of an error page, and the report's content stays out of the log.
- **A webhook secret and a new API token are forgotten when you leave.** A webhook's secret could still be shown if the Integrations window was closed and reopened at once, and a new API token could still be shown after leaving the API tokens view and coming back. Both are now cleared. A malformed token name no longer crashes either token page.
- **Creating a task on a board with no columns answers `404`.** `POST /api/tasks` and `POST /api/tasks/batch` crashed on such a board. They now answer `column_not_found` and create nothing. See `docs/api/post_tasks.md`.
- **A workspace import converts times with an offset to UTC.** A created or updated time such as `2026-10-07T15:40:52+02:00` was stored as if it were UTC. It is now converted. See `docs/workspace-export.md`.
- **The audit streaming form keeps the secrets you typed after a failed save.** They no longer have to be typed again when another field is refused.
- **Request-changes notes keep a leading blank line** when the review page shows them again.
- **Easier to see:** checkboxes have a 3:1 border, the labels on success badges have more contrast, and links inside text on the changelog and integration pages are underlined.

## [3.2.0] - 2026-11-15

### Added

- **Language and theme inside the app.** The bottom of the side menu now has a language menu and a **System**, **Light** and **Dark** theme switch, on your boards, in Settings, in Resources and on the rest of the signed-in app. Before, signed-in users could change language only from the public pages, and there was no way to choose a theme: it followed the device, unless an earlier version of Stride had stored a choice in that browser. A language chosen there is saved to your account; the theme is kept in that browser only. On a phone both are in the side menu, which a theme click leaves open.
- **Six new Resources guides** for features that had no help page:
  - *Installing the Stride Plugin* covers installing the plugin in Claude Code, GitHub Copilot CLI, Gemini CLI, Codex CLI, OpenCode and Pi, the lite plugins, and keeping it up to date.
  - *Working With Goals* covers creating a goal and adding tasks to it, the goal card and goal page, when a goal is done, archiving it, and how goals relate to targets and dependencies.
  - *Turning an Idea Into Tasks* walks through Stride Ideation: shaping an idea into a requirements document, then creating tasks from it, which land in the Backlog.
  - *Reviewing Changes for Security* covers Stride Security Review: running a review by hand, reading its report, and what a reviewer sees when the Stride workflow runs it.
  - *Exploratory Testing With Agents* covers Stride Exploratory Testing: its commands, its safety rules, writing a task's **Manual Tests** as charters, and what a reviewer sees once an agent has run them.
  - *Choosing Your Language and Theme* covers the seven languages, where the language menus are, where your choice is saved and which emails use it, and the System, Light and Dark theme switch.

  The plugin guides sit together in the Resources catalog, and *Writing Effective Tasks for AI Agents* now links to the exploratory testing guide.
- **An email for an existing account made org-admin.** When a site admin appoints an org-admin whose email address already has a Stride account, that person is now emailed that they are an org-admin of the Organization. Before, they were told nothing. Appointing someone who is already its org-admin sends nothing.

#### Audit log streaming and signed exports

- **Audit log streaming.** An Organization's org-admins can send its audit log, as it happens, to Splunk HTTP Event Collector, Datadog or any HTTPS endpoint from **Audit streaming** on the Organization console, or **Streaming** on the Organization audit log page. Events arrive within about a minute, in the order they were committed, in batches of at most 500. A batch can arrive more than once, so each event carries an `id` and the Stride `instance` for the receiver to drop duplicates by. Only the Organization's org-admins can see its destinations; Stride's site admins cannot.
- **Splunk, Datadog and HTTPS destinations.** A Splunk destination takes a HEC URL ending in `/services/collector` or `/services/collector/event`, a token, an optional index and a source type, and warns when the URL looks like the Splunk Cloud web address rather than its collector. A Datadog destination takes one of nine Datadog sites, an API key, a service and up to 90 tags. An HTTPS destination takes a URL, a format, JSON batch or NDJSON, and an optional authorization header. A saved URL, token, API key or header value is never shown again: the pages show only its host and last 4 characters, and leaving its field blank on the edit form keeps it.
- **Where a destination starts and what it sends.** **Send events from** starts a new destination with new events only, or catches it up on the last 24 hours, the last 7 days or the whole audit log. A Datadog destination starts now or from the last 17 hours, because Datadog drops older logs. **Include email and IP addresses** and **Leave out these actions** choose what is sent; changes to audit streaming itself are always sent. Every destination receives the same event, schema `stride.audit.v1`, and an actor from outside the Organization is hidden as it is on the audit page.
- **Signed deliveries.** Each batch sent to an HTTPS endpoint carries an HMAC signature made with the destination's own signing secret, which is shown once, and an Ed25519 signature when the Stride instance has a signing key. **Rotate signing secret** makes a new secret, and the old one keeps working for 24 hours. The streaming guide has receivers in Python and Node.js that check both.
- **Status, retries and gaps.** The list shows each destination as Healthy, Retrying, Failing, Paused or Needs attention, with how far behind it is, and offers **Pause**, **Resume** and **Send test event**. Timeouts, failed connections, `429` and `5xx` answers are retried with a growing wait, a `413` halves the batch, and refused credentials or a Splunk setting problem says how to fix it. A batch rejected three times stops the destination until an org-admin chooses **Retry now** or **Skip this batch**. Each destination's page lists its last 50 attempts and its gaps: runs of events it will never receive, because audit retention deleted them first, they passed Datadog's 17-hour limit or a database move left them behind. A gap is dismissed once its events have been exported and loaded into the tool.
- **Limits.** An Organization has up to 3 destinations and can send 10 test events an hour. A destination's name is unique in the Organization ignoring case, so "Splunk" and "splunk" are the same name, and a Datadog service or Splunk source type is at most 100 characters.
- **Emails about audit streaming.** Every enabled org-admin of the Organization is emailed, in the language they chose for Stride, when a destination is created, changed, paused, resumed or deleted, when it starts failing or recovers, when a gap of events it will never receive opens, and when an operator must re-seed it after a database move. A catch-up is named in the subject, a change email lists what changed, and failing and recovered emails are sent at most once an hour. They are security emails, so they are sent whatever the notification settings are, and the org-admin who made a change receives one too. None contains a destination's URL, token, API key, header value or signing secret.
- **Signed audit exports.** **Export signed (.zip)** on the Organization audit log downloads the filtered events with a manifest and an Ed25519 signature when the Stride instance has a signing key, so an auditor can check the file without trusting whoever handed it over. The zip holds the same CSV as an unsigned export, or JSON when asked for by URL, a `manifest.json` describing it, the signature over the manifest and a `README.txt` with the three commands that verify it. The **Signing key** panel on the page shows the key's id and fingerprint to record outside Stride. A signed export counts towards the same 10 exports an hour and 50,000 events as an unsigned one, and on an instance with no signing key the button is disabled.
- **Published signing keys.** Each Stride instance publishes its audit signing keys, with any previous and revoked ones, at `/.well-known/stride-audit-signing-keys`, as a JSON Web Key Set or as one key in PEM. It needs no sign-in. Receivers of streamed batches and auditors of exports check signatures against it.
- **For operators.** `AUDIT_SIGNING_KEY` sets the signing key, and `AUDIT_SIGNING_KEYS_PREVIOUS` and `AUDIT_SIGNING_KEYS_REVOKED` keep a rotated key verifying or stop a leaked one. Stride refuses to boot on a value it can't read, naming the variable but never printing it. `AUDIT_STREAM_MAX_DESTINATIONS` changes the destination limit, from 1 to 50. After a logical database move, such as a dump and restore, `Kanban.Release.reseed_audit_stream_cursors/0` re-seeds streaming. On Fly, keep one machine running so the minute sweep that starts every delivery keeps running.

[Audit Log Streaming](docs/audit-log-streaming.md) covers setting up each type of destination, the payload, verifying a delivery, lag, failures, gaps and the operator settings, and [Signed Audit Log Exports](docs/audit-log-signed-exports.md) covers verifying an export and setting up, rotating and revoking the signing key. The Resources section has a new guide, *Streaming Your Audit Log to a Security Tool*.

### Changed

- **Setup guides in the org-admin emails.** The email to a new org-admin's account and the email to an existing one now link four Resources guides, *Accepting an Invitation*, *Administering Your Organization*, *Setting Your Organization's Security Policy* and *Reading the Organization Audit Log*, and ask the org-admin to keep them for setting the Organization up.
- **Guides in the sign-up email.** The email that asks a new user to confirm their account now links every *Getting started* guide in Resources, and has a *For developers* section linking every developer guide, from installing the Stride plugin to connecting an MCP client. The lists follow the Resources catalog, so a guide added to either group later is linked too.

### Fixed

- **A language link no longer changes your saved language.** Following a link that opens Stride in a language, such as one in a service announcement email, and then signing in used to save that language to your account, which also changed the language of later announcement emails. Now only a language you choose from a language menu before signing in is saved; a link's language is shown for the visit only. Being signed back in by **Keep me signed in on this device** now also uses the language saved to your account.

## [3.1.0] - 2026-11-08

### Added

#### Attachments

- **Files on tasks and comments.** Tasks and comments can now hold files such as screenshots, logs and designs. A task's details and its edit form have an **Attachments** section: drag files onto it, or browse for them, and click **Upload files**. Each file shows its name, size, uploader and age, with **Download**, and the list updates for everyone who has the task open.
- **Image previews.** PNG, JPEG, GIF and WebP files show a thumbnail, and clicking it opens the full image. Images waiting to upload show a preview too.
- **Attaching to comments and new tasks.** **Attach files** in the comment box stores files on the comment once it is posted, and the new-task form stores its files once the task is saved.
- **Who can do what.** The board's owner and members with modify access can upload; every member, read-only included, can see and download; the uploader or the board's owner can delete. Someone who is not a member of the board sees no files, and is told that only members can see them.
- **Limits and types.** Each file can be up to 25 MiB, a task can hold 20 files, counting the files on its comments, and an Organization's files share 10 GiB; an operator can change all three. PNG, JPEG, GIF, WebP, PDF, plain text, Markdown, CSV and JSON files are accepted; SVG, HTML and zip files are refused, and every file's contents are checked against its type.
- **Archived tasks' files.** The Archive page lists an archived task's files under its row, read-only, with **Download**.
- **Attachments for agents.** A task's JSON from `GET /api/tasks/:id` and from a claim carries `attachments`, each file's details with its download path. `GET /api/tasks/:id/attachments/:attachment_id` returns a file, and the MCP tool `stride_get_attachment` returns a file's details, with the contents inline for a text file of up to 256 KiB. Agents read files; they cannot upload or delete them.
- **Workspace export.** A workspace export archive carries the workspace's attachments, and a self-hosted import restores them.
- **Organization plan.** While plans are enforced, a free board shows Attachments as a locked feature, and any files it already has stay hidden until it moves into an Organization.

[Attachments](docs/attachments.md) covers using attachments and, for operators, storage, configuration and limits. The Resources section has a new guide, *Attaching Files to Tasks and Comments*, and [AI Workflow](docs/AI-WORKFLOW.md#task-attachments) covers reading attachments from an agent.

### Removed

- **The column-scoped task edit URL.** `/boards/:id/columns/:column_id/tasks/:task_id/edit` is gone. Nothing in Stride linked to it, and its form lacked the Attachments and Comments sections. A task is edited at `/boards/:id/tasks/:task_id/edit`.

## [3.0.0] - 2026-10-25

Stride now has **Organizations**: a paid plan for teams, with shared workspaces, org-admins, an Organization audit log, single sign-on, SCIM provisioning and security policies. Boards outside an Organization are on the new **Free** plan. This is a major version because the Free plan's limits change what a board can do once they are switched on, and because several API requests that used to succeed are now refused (see [Changed](#changed)).

> **The Free plan's limits are off until launch day.** Plans are enforced only when the operator sets `STRIDE_PLANS_ENFORCED` to exactly `true` and restarts Stride. Until then, and on any self-hosted instance that does not set it, every board keeps every feature and has no member limit. Organizations, workspaces, roles, invitations, board moves, the audit log and account deletion work the same either way. The [Organizations launch runbook](docs/organizations-launch-runbook.md) is the operator's checklist for turning enforcement on. Launch day was 1 November 2026: the hosted service at stridelikeaboss.com enforces plans from then on.

### Added

#### Organizations and workspaces

- **Organizations.** A Stride site admin creates an Organization from the new `/admin/organizations` screens and appoints its first org-admin by email. An address with no account gets a new one and an email with instructions to set a password. A person belongs to at most one Organization.
- **The Organization console.** Org-admins open `/org` from **Organization** in the side navigation. It shows the Organization's details and members, and lets org-admins create, rename and archive workspaces and remove members.
- **Workspaces.** Every account has a hidden personal workspace, and existing boards were moved into their owners' personal workspaces. An Organization can have several workspaces. Its people get a **workspace switcher** in the side navigation and a **Workspace settings** page, with Members and Boards for everyone, and Invitations, Tokens and Export for org-admins.
- **Invitations.** Org-admins invite people to a workspace by email, as a Member or a Guest, optionally with access to one board. Links work once and expire after 7 days. On a free board, the owner can invite someone to that one board from its members screen.
- **Moving a board into a workspace.** An org-admin moves a board they own into an Organization workspace from **Move a board here**. Everyone on the board must already belong to the Organization, and the move cannot be undone. Once moved, the board is a paid board.
- **Workspace tokens.** One API token for every AI Optimized board in a workspace, instead of one per board. Each request names its board. Tokens expire after 90 days and stop working when revoked or when the org-admin who created them leaves.
- **Workspace export.** Org-admins download a workspace as a zip of JSON files, built in the background and kept for 7 days. A self-hosted instance restores one with `mix kanban.import_workspace` (or `Kanban.Release.import_workspace/3` in a release). The archive never contains passwords, tokens or webhook secrets.
- **The Organization audit log** at `/org/audit` lists the Organization's security events, 50 to a page, filtered by action and date, with CSV and JSON export.

[Organizations and Workspaces](docs/organizations.md) covers all of this, and the Resources section has new guides for org-admins.

#### Single sign-on, SCIM and security policies

- **Single sign-on** with OpenID Connect or SAML 2.0, one identity provider per Organization. Org-admins verify their email domains with a DNS TXT record, and people on those domains use **Sign in with SSO**. Their first sign-in creates their account and makes them a member. Verified domains are re-checked daily, and a domain whose record is missing three days in a row stops being verified. See [Single Sign-On](docs/single-sign-on.md).
- **SCIM 2.0 provisioning** at `/scim/v2`. An identity provider creates, updates and deprovisions members and keeps workspace membership in step with its groups, using Organization-scoped tokens created on `/org/scim`. See [SCIM Provisioning](docs/scim-provisioning.md).
- **Security policies** on `/org/security`: require two-factor authentication for every member, with a grace period of 1 to 30 days (7 by default) that each person gets once, and set how long the Organization's audit events are kept (90 to 3,650 days, or forever). See [Organization Security Policies](docs/organization-security-policies.md).

#### The Free and Organization plans

When plans are enforced:

- **A free board holds at most 3 people.** AI agents never count. A board already over the limit keeps everyone, but nobody new can be added until there is room. Public read-only boards can still be read by any signed-in user; readers do not count.
- **Notifications, bulk actions, integrations, the task telemetry fields and MCP access are Organization-only.** On a free board each shows its name with "Available to organizations" and links to the pricing page. Webhook, Slack and Discord endpoints are paused rather than deleted, and send again once the board moves into an Organization. MCP requests for a free board get a JSON-RPC `-32001` error. The REST API and client-side hooks stay available on free boards; the REST API accepts the telemetry fields but does not store them, and says so in a `warnings` list.
- People without paid access stop getting notification emails. Tasks waiting for them are still listed in the Review queue and My Work.

Operators get a read-only report of boards over the member limit (`mix kanban.over_cap_boards`, or `Kanban.Release.report_over_cap_boards/0`), a release function that creates Stride's own internal Organization, and a one-time launch announcement email.

#### Account deletion

- **Anyone with a password can delete their own account** from **Delete account** in account settings. Deletion is refused while they own a board other people use, or while they are the last org-admin of an Organization that has other members. Their claimed tasks go back to Ready, and their tasks and comments are kept without their name.
- A site admin can delete an account that an Organization's identity provider deprovisioned, on its owner's request.
- Every account deletion, and every refused one, from `/admin/users` is recorded in the audit log.

#### Public pages

- **`/pricing`, `/terms` and `/privacy`** are rewritten for the Free plan and the sales-led Organization plan.
- **`/product` and `/workflows`** are redesigned around Stride's features, with current screenshots, and `/workflows` shows how Stride plugs into your coding agent.
- Stride is published under the MIT license that the pricing page and terms refer to.

#### Documentation

- **Every doc under `docs/` and the README was checked against the code** and corrected, and [docs/README.md](docs/README.md) indexes every doc by audience. A test keeps the index complete.
- **The in-app Resources guides were refreshed** against the current app, with new screenshots and new guides for account settings, board settings, labels, search and filters, bulk actions, the archive, task details, comments and mentions, the Agents page, My Work, Targets, notifications, integrations, MCP, free and paid boards, workspaces, invitations, and the org-admin pages. Guides are now grouped into Getting started, For developers, For non-developers and Best practices.
- The onboarding endpoint and the skills and setup templates it serves to agents were corrected to match the payloads the server accepts.

### Changed

These requests used to succeed and are now refused:

- **A `security_considerations` entry shaped like a real credential** is refused with a `422` on task create, batch create and update, and nothing is stored. The error names the entry's position and never echoes the value. `Kanban.Release.scan_credential_considerations/0` finds entries stored before this change.
- **A dependency that names no task on the task's board** is refused, in the API and the board form.
- **A repeated or conflicting `board_id`** (in the query string twice, or different in the query and the body) gets a `400`.
- **A board token whose user has lost access to the board** is refused on reads as well as writes, with the documented `403`.
- **Boards in an Organization workspace accept only members of that Organization.** Read-only members are no longer offered as assignees.
- Names made only of invisible characters, and text with NUL bytes or invalid UTF-8, are refused as form errors instead of being stored or crashing.

And these responses changed:

- A `column_id` that is not on the board answers `404` "Column not found" instead of "Task not found".
- `mark_done` and `mark_reviewed` for a token without write access answer the documented `403` instead of a `500` or `422`.
- A goal's `child_tasks` in a create response now include each child's `column_id`.

### Security

- **Site audit events are purged after 90 days**, as `/privacy` says. An Organization's own audit events follow its retention setting.
- **Single sign-on and SCIM refuse site-admin accounts**, so an Organization's identity provider can never sign in a site admin.
- **SSO and SCIM hardening:** SAML responses with a repeated attribute are refused, sign-in cannot be started from another site, provider requests are bounded in time and size, a SCIM-deprovisioned member stays out of single sign-on until SCIM re-activates them, and single sign-on asks for the two-factor code before it first links an existing account that has two-factor turned on.
- **API tokens in a request path are kept out of the request log and the error tracker**, and `security_considerations` is filtered from logged request parameters.
- **Losing access ends access everywhere:** removing someone from a board, a workspace or an Organization revokes their tokens and stale invitations there, returns their claimed tasks to Ready, and switches off webhook endpoints they added. A disabled account's endpoints send nothing until it is enabled again, and the Integrations tab shows who added each endpoint.
- **Workspace export downloads refuse symbolic links**, and the export directory gets a random, exclusive name.
- `plug_crypto` is upgraded to 2.2.1 for [EEF-CVE-2026-105963](https://osv.dev/vulnerability/EEF-CVE-2026-105963). HTTP/2 stays off on the web server.

### Fixed

- **Form fields have a 3:1 border in light mode**, so inputs are easy to see.
- **The Agents page roster and feed stay reachable** when a long list of at-risk targets is shown.
- **The language you choose before signing in is kept** after sign-in and stored on your account.
- **The language switcher opens** on the home, pricing, terms and privacy pages.
- **Background jobs left running when a server stops are retried** after an hour instead of being stuck.
- Task history entries with the same time are always shown in the same order.

## [2.21.0] - 2026-10-14

Boards can now tell other systems what happens to their tasks: board owners send task events to a signed webhook, a Slack channel or a Discord channel from a new **Integrations** tab. Stride also sends a monitoring event for most things people and agents do, charts every one of them on the admin Metrics page, documents them in a new reference, and keeps stored metrics for 90 days.

### Added

#### Webhooks and Slack notifications

Board owners have a new **Integrations** tab next to **Settings**. Each endpoint receives the task events ticked when it was added: created, updated, moved, claimed, unclaimed, completed, moved to review, reviewed and deleted.

- A **generic webhook** receives a signed JSON `POST`. Its signing secret is shown once, when the endpoint is added or its secret is rotated. **Copy** says whether the secret reached the clipboard, and asks you to copy it by hand if it did not.
- A **Slack** endpoint posts a short message to a channel through a Slack incoming webhook.
- A **Discord** endpoint posts a short message to a channel through a Discord channel webhook.
- Each endpoint has **Send test**, an on/off switch and a log of its 20 most recent deliveries.
- **Edit** changes which events an endpoint gets or where they go. Leave the URL blank to keep the current one; a new URL gets the same checks as a new endpoint. The kind cannot be changed. The endpoint keeps its delivery log, and a webhook keeps its signing secret, so use **Rotate secret** if the new address belongs to a different receiver. Deliveries already waiting to be retried go to the new address.
- Failed deliveries are retried for about an hour, up to 8 attempts. A `4xx` other than `408` or `429` is not retried.
- Stride never sends to a private or internal network address.

[Webhooks and Slack](docs/webhooks.md) explains how to set up each kind, what a delivery contains and how to verify its signature.

#### Monitoring events across the app

Stride now sends a monitoring event for:

- board settings, members and columns, including the API tokens revoked when a member is removed or made read only;
- task edits, moves, deletes, claims, released and expired claims, review decisions and comments, whether they come from the board, the API or MCP;
- goals: the last task finished, tasks unblocked, Backlog tasks promoted, after_goal hooks succeeding or failing, and goal reassignments and reprioritizations;
- sign-out, password and email changes, account confirmation, display names and user administration;
- notifications, notification email (sent, skipped or failed), weekly digests, delivery targets and broadcast messages;
- downloads, rate limiting, MCP messages, API requests with no token and GitHub issue reports.

Events carry ids, counts, types and the names of changed fields. They never carry email or IP addresses, names, titles, descriptions, comment or message text, tokens or hook output.

#### Stored metrics retention

A daily job removes stored metrics older than 90 days. The period is set with `retention_days` under `Kanban.Metrics.RetentionWorker`; an invalid value removes nothing. The admin users page counts activity within the same period. The audit log is not affected.

#### Telemetry reference

[Telemetry Events](docs/telemetry.md) lists every event with its measurements, labels and meaning, and explains how to receive the events, what they never contain and how long stored metrics are kept. A test fails whenever the list and the app disagree.

### Security

- **Monitoring events no longer carry personal data from security events.** Email and IP addresses, and the free-text reason an agent gives when it releases a task, are no longer sent. The audit log still records the email and IP address.
- **API metrics can no longer be flooded with made-up paths.** API request metrics are labelled by the route a request matched, such as `/api/tasks/:id/complete`, or by `unmatched`, never by the path the caller typed.
- **The new-task form checks the parent goal and assignee.** A crafted save can no longer put a task under a goal on another board, or assign it to someone without access to the board. A parent goal, column, assignee or label that is not a valid id is refused instead of crashing the form.
- **HTTP/2 is turned off on the web server.** Bandit 1.4.0 through 1.12.5 let an HTTP/2 client keep server processes busy indefinitely ([EEF-CVE-2026-105659](https://osv.dev/vulnerability/EEF-CVE-2026-105659)), and no fixed release is out yet. The app is served over HTTP/1.1 behind Fly's proxy, so nothing changes for visitors.

### Fixed

- **Column changes reach open boards.** Adding, renaming, reordering or deleting a column updates every open copy of the board without a reload.
- **Removing a member unassigns their tasks.** Their open tasks on the board show under **Unassigned**; archived tasks keep their assignee.
- **Board settings show why a save was refused.** A name longer than 50 characters, a blank name or a description longer than 255 characters now shows its error under the field. Before, **Save** did nothing and said nothing.
- **The Archive page no longer calls every archived task Completed.** A task archived without a reason shows **Archived** unless it was finished, and the Completed filter, the counts and the CSV export follow the same rule.
- **Dragging a card while someone else moves cards no longer crashes the board.** A drag that raced a bulk move or another drag could deadlock. If the card keeps moving while you drop it, the board refreshes and asks you to try again.
- **Claiming or finishing a task no longer clashes with a drag in its goal's column.** Moving the goal now waits for the drag. If the goal's tasks keep moving, the goal stays where it is and the claim or completion still succeeds.
- **An agent claiming, finishing or releasing a task no longer crashes a drag in the same column.** An agent can also no longer claim a card that a person has just dragged out of Ready; the card stays where it was dragged.
- **A goal waits for its after_goal hook.** When its last task is finished, a goal now waits up to 5 minutes for the agent's after_goal report, instead of half a second, before it moves to Done on its own.
- **A goal that moves to another column no longer leaves a gap.** The cards below it in the column it left move up.
- **An open task form keeps up with label changes.** Deleted, renamed and new labels show up, and anything already typed is kept.
- **Tasks created through the API appear on open boards with their labels.**
- **Task history no longer crashes the task form** when an assignment names a deleted user; the user shows as "Unknown". Reassigning or reprioritizing a goal's tasks no longer records changes such as "medium to medium".
- **Keyboard focus stays on the board after Move to Ready**, moving to the nearest Backlog card's arrow.
- **The GOAL badge and the Promote children to Ready button** meet the contrast minimum in light and dark mode.
- **Turning email off stops notification emails that were already queued.**
- **Metrics count what really happened:**
  - the sign-in count no longer counts quiet session renewals;
  - approving a task counts a completion only once the approval is saved;
  - `kanban.api.after_goal_delivered.count` counts only API responses that carry the after_goal hook;
  - the review report metrics count each time a report is shown, not each re-render;
  - live connection times are no longer stored for every page load.
- **The unclaim guide describes the monitoring events a release really sends.**

## [2.20.0] - 2026-10-09

Busy boards are faster to work with. A board can be searched and filtered, and the filtered view lives in the URL so it can be shared. Boards have coloured labels, shown on task cards and settable by agents through the API. A new **My Work** page lists everything assigned to you across your boards. Several tasks can be moved, assigned, labelled or archived at once, and `/` and `?` are keyboard shortcuts on the board.

### Added

#### Board search and filters

A filter bar above the columns searches a board by text and filters it by type, priority, assignee and label.

- Search matches a task's title or identifier, ignoring case.
- The assignee filter offers every board member, plus **Unassigned**.
- Filters combine, and **Clear filters** removes them all.
- A goal stays on the board when one of its child tasks that is not archived matches, so a matching task is never shown without its goal.
- Drag reordering is off while a filter is active, and the bar says so.

The filters are part of the page address (`?q=`, `?type=`, `?priority=`, `?assignee=`, `?label=`), so a filtered view can be bookmarked or shared. Opening a link with a value the board does not recognise shows the board without that filter instead of failing. If the label or member a filter names is deleted or removed while the board is open, the filter is dropped and the address updated. Read-only members can search and filter like everyone else.

#### Board labels

Owners and members with modify access manage a board's labels in the new **Labels** section of the board settings. They can add, rename, recolour and delete labels, and each change saves straight away.

- Each label has a name of up to 40 characters and one of nine colours. Names are unique on a board, ignoring case.
- Deleting a label removes it from its tasks; the tasks themselves are kept.
- Read-only members see the board's labels but cannot change them.

The task form has a label picker. Task cards show up to three label chips, then a `+N` count for the rest; goal cards show none. When a label is created, renamed, recoloured or deleted, every open copy of the board updates its cards and its label filter without a reload. A member added to or removed from the board appears in, or leaves, the assignee filter the same way.

#### My Work

A new **My Work** page (`/my-work`), linked from the sidebar, lists every open task assigned to you across the boards you belong to. Tasks are grouped by board and ordered by priority within each board, and each one links to the task on its board.

Archived and completed tasks are left out, and so are tasks sitting in a board's Done column. Tasks on a board you have been removed from are no longer listed.

#### Bulk actions

**Select** in the board header turns on selection mode for owners and members with modify access. Each card gets a checkbox, and each column gets a **Select all** button. A bar that stays at the top of the board shows how many tasks are selected and acts on all of them at once:

- **Move** them to another column;
- **Assign** them to a board member, or unassign them;
- **Add** or **Remove** a label;
- **Archive** them, after a confirmation.

Each action succeeds or fails as a whole. A move that would take a column past its WIP limit changes nothing. Move, assign and archive skip goals, because doing any of them to a goal also affects its child tasks; the board says how many goals were skipped. Labels can be added to and removed from goals.

A card that is filtered out, deleted, archived or moved off the board leaves the selection. So does a card that moves to another column, for example when someone else drags it, so a bulk action cannot quietly undo that move; the board says when this happens. **Clear selection**, **Done selecting** or Escape clears the selection.

#### Keyboard shortcuts

On a board, `/` puts the cursor in the search box and `?` opens a list of the shortcuts. Escape closes the list, or clears the selected tasks. The shortcuts are ignored while typing in a field or while another dialog is open. Closing the list puts focus back where it was. On wider screens, a `/ ?` hint in the filter bar opens the list too.

#### Labels in the API and MCP server

Agents work with labels by **name**. The API never exposes label ids and never creates labels.

- [POST /api/tasks](docs/api/post_tasks.md#labels) and [POST /api/tasks/batch](docs/api/post_tasks_batch.md#labels) attach existing labels with a `labels` list of names. [PATCH /api/tasks/:id](docs/api/patch_tasks_id.md#labels) replaces a task's labels, and `"labels": []` removes them all.
- Names are matched against the token's board, ignoring case and surrounding spaces. An unknown name returns 422 naming every unknown label, and nothing is written.
- Task responses include `labels` as `{name, color}` objects.
- [GET /api/tasks](docs/api/get_tasks.md#filtering-by-label) takes `?label=<name>`, which filters the same way as the board's label filter. The MCP server's `stride_list_tasks` tool takes the same `label` argument.

#### Move a Backlog task to Ready from its card

Task cards in the Backlog column have a **Move to Ready** arrow, shown on hover or keyboard focus (and always on touch screens). It moves the task to the bottom of the Ready column. It appears for owners and members with modify access on boards that have a Ready column, and never on goal cards.

### Fixed

- **The 2.19.0 metrics clean-up migration no longer fails on production data.** Some stored metrics events hold their `params` or `connect_info` as a list rather than an object, and the migration that removes session tokens from metrics stopped with an error on those rows. It now leaves list values alone and still removes the tokens.

## [2.19.0] - 2026-10-08

Accounts can now be protected with two-factor authentication: a 6-digit code from an authenticator app, plus single-use recovery codes. People who have not turned it on are reminded after they sign in, and a new Resources guide walks them through it. Production now needs an `ENCRYPTION_KEY` secret before it will boot.

### Added

#### Two-factor authentication

A new **Two-factor** tab under Settings turns on two-factor authentication. Stride shows a QR code and the same key as text; two-factor is on only once a code from the authenticator app is accepted with **Verify and turn on**. Stride then shows ten recovery codes, once. Leaving or cancelling before the code is accepted leaves two-factor off. Like the rest of Settings, the tab needs a recent sign-in.

From the same tab, **New recovery codes** replaces all ten codes after a current code from the app, and **Turn off two-factor** accepts a current code or an unused recovery code, which is then used up. Turning it off deletes the stored key and recovery codes. Recovery codes ignore spaces, dashes and capital letters when typed.

A code is accepted for its own 30-second window and one window either side, to allow for a phone clock that is slightly off, and each code works only once. API tokens are not affected: agents keep authenticating with their bearer token.

#### A second step at sign-in

With two-factor on, a correct email and password no longer signs a person in by itself. Stride sends them to a new **Two-factor authentication** page (`/users/two-factor`) for the code from their app, or a recovery code through **Use a recovery code instead**. The session token is issued only once a code is accepted. Until then the session holds only a pending-sign-in marker, which expires after five minutes.

- **Keep me signed in on this device** is honoured once the code is accepted, and someone sent to sign in from another page is returned to it.
- Signing in with a recovery code uses it up, and Stride suggests creating new codes.
- If the account is disabled or two-factor is turned off while a sign-in is pending, the code is refused and the person starts again.
- Re-authenticating to reach Settings asks for the second factor too. Changing the password from Settings, which already needed a recent sign-in, does not ask again.

#### A reminder for people without two-factor

When someone without two-factor signs in with their password, the page they land on shows a card above its content. That includes a page they were sent back to after signing in. The card links to **Settings → Two-factor** and to the setup guide. **Not now** hides it straight away and snoozes it for 10 days. The snooze is stored on the account, so it holds on every device, and once 10 days have passed the next sign-in shows it again.

The card belongs to that sign-in: it goes away when the person moves to another page or reloads, and it never shows once two-factor is on. Starting set-up without finishing it does not count as on. Re-entering the password to open Settings counts as a sign-in for someone without two-factor, so the card can appear on the Settings page then. Pages outside the signed-in app (the Resources pages, About and Changelog) do not show it.

#### A guide to setting up two-factor

**Resources → Setting Up Two-Factor Authentication** covers:
- turning two-factor on and saving the recovery codes;
- signing in, including with a recovery code;
- getting new codes and moving to a new phone;
- what to do if the authenticator is lost or a code is refused.

`docs/TWO-FACTOR-AUTHENTICATION.md` is the technical reference behind it.

#### Two-factor audit events

Each change is recorded in the audit log against the user:
- `two_factor_enabled`
- `recovery_codes_regenerated`
- `two_factor_disabled`
- `login_succeeded_two_factor`
- `two_factor_recovery_code_used`
- `two_factor_challenge_failed`

No code, key or recovery code is written to the audit log.

### Security

- **Secrets are encrypted at rest.** The authenticator key is stored encrypted with AES-256-GCM. Recovery codes are stored only as keyed HMAC-SHA256 digests bound to the user, and are compared in constant time. A database dump alone can neither generate codes nor be searched for recovery codes.
- **Codes cannot be replayed.** Accepting a code and recording its time step is one conditional database write, so two requests racing with the same code cannot both succeed.
- **Code attempts are throttled.** Each check counts, right or wrong, before the code is looked at, so requests sent at once cannot slip past the limits:
  - 10 attempts per user in 5 minutes;
  - 30 wrong sign-in codes per IP address in 5 minutes;
  - 30 wrong sign-in codes per account in 24 hours.
  A throttled sign-in gets the same message as a throttled password sign-in, so the response does not say which limit was hit.
- **Session tokens are no longer stored in metrics.** Phoenix socket telemetry carried the connecting user's session, including the raw session token, along with CSRF and socket tokens, and the metrics store saved all of it. Credential-shaped keys are now dropped at any depth before an event is stored, and a migration removes the same data from existing rows. That migration cannot be reversed.

### Fixed

- **Settings tabs and sign-in pages work better with screen readers.**
  - Only the selected settings tab points at its panel.
  - The profile, password and two-factor cards are tab panels labelled by their tab.
  - These pages now have a main landmark: sign-in, two-factor, registration, confirmation, password reset and unsubscribe.
- **Accessibility fixes across the app:**
  - The top bar is a banner landmark, and the sidebar's two navigation regions are named.
  - Dialogs are named by their title; they previously pointed at elements that did not exist.
  - Section headings no longer skip levels.
  - Definition lists hold only term and description pairs.
  - Labels sit only on elements that allow them.
  - The agent activity list can be reached and scrolled with the keyboard.
  - The Resources search box has a label.
- **Contrast fixes:** board badges, chart axis labels and the Workflows page text and links now meet the contrast floor in light and dark mode.

## [2.18.0] - 2026-10-08

Task comments are now a conversation between people and agents. Every comment shows who wrote it, authors can edit and delete their own comments, board members can be @mentioned and are notified, threads update live, and agents can read and post comments through the API and MCP.

### Added

#### Comment authorship, editing and deleting

Every comment now records who wrote it and, when it came through the API or MCP, the agent that wrote it. The thread shows the author's avatar and name, or the agent's name with the person whose token it ran under ("via Ada Lovelace"). Comments written before this release have no recorded author and show as "Unknown", rather than having one invented. Deleting a user keeps their comments and drops only the attribution.

Authors can edit their own comments, and an edited comment is marked as edited with the time of the edit on hover. Authors can delete their own comments, and board owners can delete any comment on their board. An owner deleting someone else's comment is recorded in the audit log as `comment_deleted_by_owner`. Any board member can comment, read-only members included, because commenting is discussion rather than a change to the task. These rights are checked live, so someone removed from a board loses them at once. The board UI, the REST API and the MCP tool share one permission check, so they cannot drift apart.

#### One live comment thread

The task view and the edit form now share one comment thread, in light and dark mode. New, edited and deleted comments appear for everyone viewing the task without a reload. Posting a comment scrolls it into view inside the thread; comments arriving from other people do not move your place. Posting a comment from the edit form keeps any unsaved changes to the task.

#### @mentions with suggestions as you type

Typing `@` in a comment suggests board members, matched by name or email. The list works with the arrow keys, Enter or Tab to pick and Escape to close, and is announced to screen readers as a combobox. A mention is stored as an `@[Name](user:ID)` token and shown as a chip with the member's current name. Mentions are checked on the server: only current members of the task's board whose accounts are not disabled count, at most 20 per comment, and anything else stays plain text.

Each newly mentioned member gets a **Mentioned** notification in the app and, by default, by email. The author is never notified of their own mention, and editing a comment notifies only the people the edit newly mentions. The notification links to the task's edit form and scrolls to the comment, which is outlined so it is easy to find. It never copies the comment's text, so someone who later leaves the board keeps no copy. When an agent wrote the comment, the notification names the agent and the person whose token it ran under, for example "Claude (Ada Lovelace)", and never shows an email address. Mention emails can be turned off under Settings like any other notification.

#### Task comments in the API and MCP

- `GET /api/tasks/:id/comments` lists a task's comments oldest first. `limit` (1 to 200, default 50) returns the most recent comments, and `meta.has_more` says whether there are older ones.
- `POST /api/tasks/:id/comments` adds a comment as the token's user. `content` is 1 to 10,000 characters and may carry mentions. The agent name shown on the comment is resolved in the same order as a created task's `created_by_agent`: the token's agent model, then the `agent_name` sent, then the agent name the token last sent.
- `GET /api/tasks/:id` and the MCP `stride_get_task` tool now include a `comment_count`, so an agent can tell when a thread is worth fetching.
- The MCP `stride_add_comment` tool now accepts `agent_name`, runs the same action as the REST endpoint and returns the comment in the REST shape, so a comment is attributed the same way over both.

Both endpoints are documented in `docs/api/`, described in the OpenAPI specification, and listed in the agent onboarding response.

### Changed

- Only info flashes now hide on their own, after 5 seconds. Error flashes stay until dismissed, so an error is not missed.

### Fixed

- Avatar initials skip punctuation, so a name such as "Bob [Bracket]" shows "BB" rather than "B[".
- Form error messages and input placeholder text now meet the contrast floor in both light and dark mode.

## [2.17.0] - 2026-10-06

MCP clients such as Claude Code can now work Stride tasks through typed tools. Security audit events are now stored in the database, site admins can browse and export them, and the stored log can be moved out of the application's reach: a separate owner role owns the table and its functions, retention runs through one owner-owned purge function, and an operator command finishes the job in production.

### Added

#### An MCP server at `/api/mcp`

Stride now serves a Model Context Protocol server at `POST /api/mcp`, so MCP clients such as Claude Code can use Stride through schema-checked tools instead of hand-built `curl` commands. It offers six tools: `stride_next_task`, `stride_claim_task`, `stride_complete_task`, `stride_get_task`, `stride_list_tasks` and `stride_add_comment`. Each tool's arguments match the REST API's OpenAPI specification. Claims and completions run through the same code as the REST endpoints, so hook results, `reviewer_result` and the completion gate are checked exactly as before. Hooks still run on the agent's machine; the server never runs one. `stride_list_tasks` always returns one page of slim summaries unless asked for whole tasks, so a large board cannot flood an agent's context.

The server speaks JSON-RPC 2.0 over Streamable HTTP and answers with JSON only. It opens no event stream and keeps no session, so `GET` and `DELETE /api/mcp` return `405`. It supports MCP protocol versions `2024-11-05` through `2025-11-25`. It uses the same API token as the REST API, acts as the token's user on the token's board, and counts failed authentication attempts toward the same rate limit. A request whose `Origin` header names any other site is refused with `403`, so a web page cannot drive the endpoint through a visitor's browser. A REST refusal comes back as a tool error carrying the same body plus `error_code` and `http_status`. `docs/MCP.md` covers setup in Claude Code and the full tool reference, and the API docs and OpenAPI specification now list the endpoint. REST responses are unchanged.

#### A persisted, append-only audit trail

Every security audit event is now also stored as a row in a new `audit_events` table, alongside the structured log line and telemetry event it already produced, so events can be queried, exported and kept. Each row records the action, the acting user, the IP address and the event's metadata. Values that look like credentials (passwords, raw tokens, secrets) are dropped before anything is logged or stored, and long values are cut to 2,000 characters.

The table is append-only. A database trigger rejects every change to a stored row, every `TRUNCATE`, and every delete outside the retention purge. The one exception: deleting a user clears the actor link on their events but keeps the events, and the user's id stays in the metadata.

Storing an event can never break the action being audited. If the insert fails, the failure is logged by action and error type only, never the values, and the caller carries on. Inside a transaction the insert runs under a savepoint, so a failed audit insert cannot roll back the caller's work. An event whose user no longer exists is stored without the actor link rather than lost.

#### An audit log viewer and export for site admins

Site admins have a new **/admin/audit-log** page, linked from the admin menu on desktop and mobile. It lists events newest first, 50 to a page, and filters by action, actor email, and a from and to date (whole UTC days, both inclusive). The filters live in the URL, so a filtered view can be bookmarked or shared with another admin. Filter values are checked strictly, and an invalid one is ignored rather than causing an error.

The same filters drive a download as CSV or JSON from `/admin/audit-log/export`. Large exports stream from the database in batches instead of loading at once. CSV cells are guarded against spreadsheet formula injection, using the same encoder as the board archive export. Every export is itself recorded as an `audit_log_exported` event, with its format and filters, before the first byte is sent, so even an aborted download leaves a record. Only site admins can reach the page or the export.

#### A separate owner role for the audit table

The `audit_events` table, its id sequence, its append-only trigger function and their schema can now belong to `kanban_audit_owner`, a role that cannot log in and that the application can never assume. The application keeps only the right to insert and read events. Until now the application's own role owned the table, so it could disable or drop the trigger that protects it. A migration hardens the table when it runs as a superuser and otherwise logs why and carries on, so a deploy never fails for lack of privilege. `docs/audit-log-hardening.md` describes the statements and every reason a database can be reported as degraded.

#### An owner-owned retention purge

Old events are now removed only through the `audit_events_purge` database function. It refuses any cutoff newer than 90 days in the function body itself, so even a compromised application cannot erase recent history. In a hardened database it runs with the owner's rights and is the only way the application can delete a row; the old session flag that let a delete through is ignored there.

## [2.16.0] - 2026-10-05

Agents and integrations can now page through a board's tasks and filter them on the server, and can discover the whole API from a machine-readable specification.

### Added

#### Cursor pagination and filters for `GET /api/tasks`

`GET /api/tasks` now accepts `limit` (1 to 200, default 50) and an opaque `cursor`. It also accepts filters on `status`, `type`, `priority`, `assigned_to_id`, `parent` (a goal identifier such as `G12`) and `updated_since` (an ISO 8601 timestamp), and they combine with the existing `column_id`. Archived tasks are left out. Each page is ordered by task id and carries a `meta` block with `next_cursor` and `limit`. Pass `next_cursor` back as `cursor` to get the next page, and stop when it is `null`. Following the pages with `updated_since` gives an incremental sync.

Pagination is opt-in. A request with none of the new parameters gets the same unpaginated response as before, byte for byte, so existing clients are unaffected. Once any new parameter is present, a blank or malformed value returns a 400 with the reason, never a silent fall back to the full list. Every doc that describes the endpoint, and the onboarding `api_reference`, now cover the new parameters.

#### An OpenAPI 3.1 specification at `/api/openapi.json`

The API is now described by a hand-written OpenAPI 3.1 specification, served without authentication at `GET /api/openapi.json` with a one-hour cache. It defines the bearer-token security scheme and shared `Task`, `TaskSummary`, `Error` and `PageMeta` schemas. The agent onboarding response links to it as `api_reference.openapi_url`, and `docs/api/get_openapi_json.md` documents it.

A contract test keeps the specification honest. It fails when a route exists in the router but not in the spec, or in the spec but not in the router, when an operation's authentication does not match its pipeline, or when the `Task` schema's keys and enum values drift from what the API actually renders.

## [2.15.0] - 2026-10-03

Stride now tells people when something needs their attention, in the app and by email, instead of waiting for them to go and look.

### Added

#### An inbox and a notification bell

Every page in the app shell now has a bell with a live unread count, linking to a new **/notifications** inbox. The inbox lists your notifications newest first, filters to unread, marks one or all as read, and opens a notification's page when you click it. New notifications and read-state changes arrive live, without a reload. A notification tied to a board is hidden once you leave that board; account-level notices, such as being removed from a board, stay visible.

Notification wording is rendered when it is shown, not when it is stored, so each person reads it in their own language. Agent free text that does reach a notification (review notes, an unclaim reason) is trimmed, capped at 500 characters and always shown escaped.

#### What you are notified about

- **Review requested:** when an agent completes a task that needs review, every board member with owner or edit access is told, with a link to the review queue.
- **Review results:** approving a task or requesting changes tells the person whose agent did the work, with the reviewer's notes on a change request, unless they reviewed it themselves.
- **Task assigned:** assigning a task to someone else tells them. Assigning one to yourself does not.
- **Task unclaimed:** an agent releasing a task back to Ready tells the user it was working for and the task's creator, with the reason when one was given.
- **Claim expired:** an agent claim that lapses before the task is finished tells the assigned user once. A sweeper checks every five minutes.
- **Goal completed:** a goal reaching Done tells its creator and assignee once per completion.
- **After-goal hook failed:** a failing after_goal hook tells the goal's creator and assignee once per run of failures, with the exit code and duration but never the hook's output.
- **Board access changed:** being added to a board, having your access changed or being removed tells you what changed. When the change revoked your API tokens for that board, it says how many, so failing agents are no longer a mystery.
- **Delivery target at risk or missed:** an hourly check tells a target's owner when the target becomes at risk of missing its date or misses it. The status matches the badge on the boards strip, and a target that recovers and slips again notifies again.

#### Email delivery with one-click unsubscribe

Notifications can also arrive by email. Emails are sent in the background, never on the request that caused them, so a slow mail server never slows the app down and a failed email never undoes the action that triggered it. Every kind of notification emails by default except completed goals.

Every notification email carries a signed unsubscribe link, plus the `List-Unsubscribe` and `List-Unsubscribe-Post` headers mail providers use for one-click unsubscribe. A link turns off that one kind of email without logging in, expires after 90 days, and shows the same response for any invalid link, so it never reveals whether an account exists.

#### Notification preferences

A new **/users/notifications** page lets each person turn in-app and email delivery on or off for every kind of notification, and turn the weekly digest on or off.

#### A weekly digest

On Mondays at 13:00 UTC, everyone who has opted in, confirmed their email and still has an active account gets a digest of the previous week. It covers what was finished on their boards, completed goals and what is waiting in their review queue. It only mentions boards they belong to, and quiet weeks send nothing.

## [2.14.0] - 2026-07-31

The cumulative flow diagram stopped being dominated by its own history, and the review contract stopped judging every project by Kanban's checklist.

### Added

#### A Done toggle for the cumulative flow diagram

The workspace cumulative flow diagram folds the entire pre-window completed history into its Done band, so that one band's magnitude compressed Backlog, Ready, Doing, and Review into a sliver at the bottom of the plot — the four bands you actually watch for flow problems were the four you could not read.

A **Show Done** checkbox now sits above the chart. Unchecking it drops the Done band, re-bases the remaining four onto the zero baseline, and rescales the y-axis to their own peak, so the in-flight bands use the full plot height. The legend drops its Done swatch to match. The toggle sits above that card rather than in the page's header toolbar because it changes only how that one chart is drawn, and it defaults to on — every existing view renders exactly as it did before.

#### Exploration evidence on the task view

An agent's review report and its workflow-step telemetry each have a panel on the task view. Its exploration record did not: an agent could claim it explored the codebase, or claim one of the five sanctioned reasons for skipping, and no reviewer had a way to see which — the field was captured, validated, and then invisible.

An **Explorer result** section now appears on the task view, between the review report and the workflow steps. It reads the two shapes the completion contract actually allows: a dispatched exploration shows its summary and how long it took, and a skipped one shows its summary alongside a translated label for the reason claimed, so "self-reported exploration" no longer reaches a human as `self_reported_exploration`. The summary, the duration and the reason are each rendered only when usable, since `explorer_result` is castable on the ordinary update changeset without validation — a direct `PATCH`, or a row predating the field's validation, can leave any of them missing.

The section is gated to tasks that have reached review or done. Exploration evidence is something a reviewer reads when judging finished work, and showing it earlier would present a half-written record as though it were a finished one — so a task that has not yet reached review does not render the section even when the field is populated. A task sent back to Doing for changes keeps its review status, and so keeps showing its exploration record, which is the point: the reviewer who asked for the changes is the one who still needs it. The gate is a pure predicate rather than a template condition, which is what lets the negative cases be tested directly.

## [2.13.0] - 2026-07-28

Agent-authored findings now reach a human, and a delivery target tells you it is going to be late before the date arrives.

### Added

#### Completion notes are persisted and shown on the Review queue

`completion_notes` had been documented as the place an agent records findings a human needs to read — exploratory-testing results, a refused behaviour-matrix row — but it was never a field on the task. The completion endpoint accepted it, the changeset silently discarded it, and the agent got a success response with no signal that its report had vanished. It is now a real column, cast on the completion path, returned by the API, and rendered on the Review queue beside the completion summary. It stays optional: omitting it leaves any stored value untouched.

Because the field is agent-authored free text now shown to humans, the completion path also scans it for credential *shapes* — token formats, key blocks, opaque secret assignments — and raises a security audit event without ever logging the matched text. The scan deliberately detects rather than blocks or rewrites: a legitimate refusal narrative is *about* credentials, so rejecting on that vocabulary would break the workflow the field exists to serve.

#### A target warns you when its own estimate slips past its date

A delivery target now derives `at_risk` from its estimated completion date rather than waiting for the target date to pass. When the estimate — projected from median lead time across the target's member goals — lands after the target date, the badge reads at risk, and the reason is surfaced wherever the status is explained rather than left as an unexplained colour change.

### Fixed

#### Matrix row text is confirmed escaped, and the rule that says so is now true

Behaviour-matrix row text is attacker-controlled at the API boundary — anyone posting directly to the API never sees the authoring guidance. Every render surface was read and confirmed to interpolate row values through auto-escaped templates with no raw-HTML helper anywhere on the path, and the seven category strings and four row statuses were confirmed to be hard-rejected server-side rather than merely documented as such. Escaping tests were added for the surfaces that lacked them, including attribute context and an unrecognized category. The agent-facing guidance was reworded to cite the real render-side control instead of implying the "don't type raw HTML" convention was the defense.

#### The matrix secret rule no longer contradicts itself

The implementation-driver guidance mandated recording a row's status advance by PATCHing the matrix, and in the same breath forbade letting a credential reach the PATCH body. On a task whose matrix carried a credential-bearing row those were unsatisfiable together: the PATCH replaces the whole array, and a partial matrix is rejected for not covering every category, so advancing any row re-sends them all. The guidance now states that re-sending already-stored row text back onto its own record is not a new copy, and names one correct action — scoped narrowly enough that it is not a general licence to put credential material in a request body.

## [2.12.0] - 2026-07-25

Tasks gained a behaviour/test matrix, and the workspace gained a navigation spine.

### Added

#### Behaviour/test matrix on tasks

A task can now carry a **behaviour/test matrix**: a list of rows pairing a behaviour the change must satisfy with the real test that covers it, or an explicit reason the row is waived. Each row carries a category drawn from seven fixed values (happy path, boundary, error/exception, null/empty, concurrency, lifecycle/wiring, contract/serialization), a status (planned, passing, failing, not applicable), and an optional test name and type.

The field is optional, but a non-empty matrix must cover all seven categories — a partial matrix is rejected naming the ones missing. It is editable from the task create/edit form, accepted and serialized through the JSON API, rendered on the task detail view, and echoed by the reviewer into a verdict shown on the Review queue.

#### A workspace navigation spine

The boards index gained a header showing aggregated workspace stats and an avatar stack of active agents, plus a nav strip linking the Agents page, Review queue, and Metrics from every page — so the workspace-level views are reachable without going through a board first.

#### Per-consideration security mitigation breakdown

When a task lists security considerations, the Review queue now shows an always-visible per-consideration breakdown of whether each one was actually mitigated, rather than a single rolled-up verdict.

### Changed

#### Admin pages became tabbed, with an agent view

The admin user administration page was converted into an in-page tabbed view, and gained an **Agents** tab showing completed-task counts per agent. A "hide users with zero boards" filter was added to the user list.

### Fixed

#### The dark-mode contrast checker had blind spots

The contrast tooling missed the pairs that hid a status-chip delineation defect, so a real visual problem passed the automated gate. The checked pair set was widened to close those gaps.

## [2.11.0] - 2026-07-19

Workspace metrics gained exports, better charts, and a large speed-up.

### Added

#### Export workspace metrics to PDF and Excel

The workspace metrics page gained an export dropdown that carries the page's active filters and the viewer's timezone into the generated file. Both a PDF report and an Excel workbook are produced, fully translated across all locales, behind a scope-authorized route. The existing board-level metrics export was translated to match.

#### Lead time charting and an exclude-weekends filter

A daily median (p50) lead-time series was added and rendered as its own chart below the cycle-time chart. Both charts gained a trend line and an auto-fitting rounded y-axis that picks readable tick values instead of arbitrary ones. A filter to exclude weekends was added, and the KPI strip's lead-time figure moved from p75 to p50 so it agrees with the chart.

#### Targets show an estimated completion date

A delivery target's pill now shows an estimated completion date derived from the median lead time of its member goals, so the target communicates a projection rather than only a deadline.

#### Plugin install picker during onboarding

The confirmation onboarding page gained a tabbed picker for installing the agent plugin matching the user's coding agent, backed by a registry of the supported runtimes.

### Changed

#### Workspace metrics load once, and read far less

The metrics pages were reading more than they rendered. Reads were consolidated into a single narrow fetch of completed tasks, the cumulative-flow view's full-table load was replaced with a bounded projection, the Agents page fetch was projected down to the fields it derives from and reused across both time windows, and a composite index was added for the board-scoped fetch. Metrics now load once per visit on the connected mount rather than on every mount.

### Fixed

#### Wait Time metrics reported zero for every summary value

The Wait Time page's summary figures were all zero regardless of data. They now reflect real measurements.

#### A goal's column no longer goes stale when its children change

Adding an existing task to a goal, or creating a child under a goal already in Done, left the parent goal in the wrong column. The parent's column is now recalculated in both cases.

#### Auth pages showed a stale top nav

The registration, login, and confirmation pages rendered the old root-layout navigation instead of the homepage nav.

## [2.10.0] - 2026-07-16

Operators gained the ability to act on the Agents page, administer users, and a large security-remediation wave landed.

### Added

#### Reassign and reprioritize a goal without leaving the Agents page

The Agents page gained in-page interventions: **Reassign** moves an unstarted goal to a different agent, and **Reprioritize** changes its priority, each behind a confirmation dialog and an undo window. Both operations are concurrency-safe and only apply to unstarted work, and both are gated on being the target owner or the board owner. Agent claim order was verified and regression-tested to respect priority, so a reprioritization actually changes what gets picked up next.

#### User administration

A new admin-only **User Administration** page lists every user with per-user actions: disable, enable, resend confirmation, and delete. Disabled accounts are blocked from logging in and have their existing sessions invalidated. The page shows per-user activity metrics and a Created column, and the older LiveDashboard user-activity report was removed in favour of it.

#### Archive a delivery target

Delivery targets can now be archived once complete, with a dedicated Archived Targets page and an Unarchive action, both owner-gated.

### Changed

#### Authentication surfaces are rate limited and audited

Rate limiting was added to the authentication surfaces, and security audit logging now records authentication and authorization events. A systematic authorization sweep went through every LiveView event handler, and a host allow-list was added for task diff URLs. A scheduled dependency-audit CI run was added.

### Fixed

#### A large security-remediation wave

Roughly two dozen findings from the security review were remediated. The most significant: sudo re-authentication was **restored** on account settings and password/email change — it had been defined but silently dropped from the router by an unrelated earlier change, so a borrowed session or stolen remember-me cookie could change a password or email with no re-auth. Beyond that: authentication emails are delivered asynchronously to close a timing-based user-enumeration channel; active LiveView sessions are disconnected on password reset; the session cookie is marked Secure in production; the audit-log sensitive-key filter became substring-based so credential-shaped keys it never anticipated are redacted; the numeric API task lookup is board-scoped, closing a 403-vs-404 existence oracle; and API token authentication returns a uniform error rather than distinct state strings. Dependency bumps cleared three CVEs in `mint`, including an HTTP response-smuggling issue.

#### Review diffs showed the wrong task's files

A hook-uploaded `changed_files` payload could surface another task's diffs in review. Alongside that fix, a review-bound task completing with an empty `changed_files` is now detected and flagged, the review UI renders an explicit diff-unavailable state with a re-fetch action instead of a blank panel, and a supported backfill path with alerting was added.

#### Confirmation emails never arrived

New users were not receiving the confirmation email after registration. The delivery failure is now surfaced rather than swallowed, and SMTP TLS hostname verification was corrected.

## [2.9.0] - 2026-07-09

**Delivery Targets** arrived: a way to group goals under a dated commitment and see whether it is going to be met.

### Added

#### Delivery Targets

A delivery target is a named, dated commitment owned by a user, to which goals are assigned. Targets are board-scoped with full CRUD, a strip on the boards page showing each target's status at a glance, a create/edit page for managing goal assignment, and a detail page with a progress hero — aggregate percentage, segmented progress bar, status badge — above a table of member goals showing per-goal progress, count, priority, and owner. On-track status is derived from the member goals rather than entered by hand.

#### The Agents page was restructured around delivery

The Agents page was reframed delivery-first: a delivery-health band at the top, an explainer for why a target is at risk, and a roster annotated with the targets each agent is working toward and ordered risk-first. A delivery rollup derives the agent-to-target bridge that makes this possible.

### Fixed

#### A second security-remediation wave

API tokens gained expiration — a nullable expiry with a 90-day default on new tokens, enforced at authentication, with existing tokens unaffected. Password-reset tokens were shortened to a dedicated one-day window. The email-confirmation gate is now enforced in admin and sudo authorization paths. Live board-write authorization was added to the API unclaim, create, update, and after-goal endpoints, and modify-access is enforced on the task create/edit save path. Path traversal in `changed_files` paths is rejected, the content-security policy was tightened with `base-uri`, `form-action`, and `object-src`, production database connections are guarded against cleartext to a public host, and the development secret-key placeholder now fails closed for a running server.

#### The Agents page was slow, reloaded continuously, and could crash

The Agents page suffered an unbounded fetch, a global refresh, and an N+1 — together producing slow loads, continuous re-loading, and a crash loop in production, plus a SQL error in the delivery rollup's task fetch. It also attributed tasks to the wrong goal for agents working across several goals. All were fixed.

#### Target status disagreed with itself

The boards page and the Agents delivery band reported different statuses for the same target, archived goals were not counted as complete in the progress view, and target goal rows showed unassigned instead of the agent who worked the goal.

#### Flash messages were unreadable

Flash messages rendered with a near-transparent, low-contrast background.

## [2.8.0] - 2026-07-03

A full security review of the application, a large internal refactor, and a responsive-layout sweep across every page.

### Added

#### A returning-user resend journey

An unconfirmed account attempting to log in is now redirected to a confirmation-pending page where the confirmation email can be resent, with an email-entry fallback and a link from the login page, so a user whose confirmation email went missing has a way back in.

### Changed

#### Ten-part security review

The application was reviewed end to end against a documented scope inventory: authentication and session management, API token authentication and capability authorization, IDOR and cross-board access scoping, injection and data-access safety, cross-site scripting and output encoding, input validation and file-path handling, secrets and deployment configuration, dependencies and supply-chain risk, and server-side request forgery in the hook and file transports. Findings were triaged and prioritized; remediation ran through the following releases.

The first remediation batch landed here: live board-access enforcement on agent claim and complete, a scheme allow-list on review diff URLs, metric-parameter validation in the PDF and Excel exports, `changed_files` write authorization scoped to the assignee or reviewer, an owner gate on board member search, a hardcoded audit credential moved to environment variables, and mass-assignment blocks on the column and message changesets. Base images in the Dockerfiles were digest-pinned and the Chrome install hardened.

#### Responsive layout audit across every page

Every surface was audited for responsive layout at the project's breakpoints — global navigation and the sidebar drawer, authentication pages, the boards index and board form, the kanban board view and its column scrolling, board modals, the task form and detail view, goal detail, the metrics landing and chart pages, agents and the review queue, and the archive, resources, issue, and admin pages — followed by a cross-page regression sweep.

#### Internal: large modules split along their seams

Several oversized modules were broken up: metrics queries moved out of LiveViews into a `Kanban.Metrics.TaskQueries` context and workspace functions into `Kanban.Metrics.Workspace`; the API `TaskController` shed its changed-files transport decoding, param filtering, and batch goal creation; `Kanban.Tasks.Task`'s validation helpers were split into focused modules; `BoardLive.Show` shed task-card presentation, goals-strip computation, and API token management; and `ReviewLive`'s inline render moved to a co-located template with its acceptance-criteria and verdict helpers extracted. `credo --strict` was added to the precommit alias.

#### Elixir 1.20 and Erlang 28.5

The project was upgraded to Elixir 1.20 on Erlang 28.5, with the compiler warnings the new version surfaced fixed.

### Fixed

#### Over-length field values crashed instead of returning a validation error

A value exceeding a length-bounded column raised a Postgrex error rather than a validation failure. Over-length values are now translated into a 422 at the task API boundary, and a regression guard ensures every length-bounded column has a matching changeset validator.

#### Agents throughput cards followed the wrong control

The Agents page throughput cards were driven by the page time-range selector when they should not have been. Board and time-range filter placement was also standardized across the Agents and Metrics views.

## [2.7.0] - 2026-06-26

The board **Archive** page (`/boards/:id/archive`) was reorganized around goals and gained real filtering, search, and a working CSV export.

### Added

#### Filter the archive by assignee, date range, and name

The archive filter row gained three working filters that compose with each other and with the existing reason filter. An **Assignee** chip opens a dropdown of the board's archived assignees — each with an avatar and name, plus an "Unassigned" option and an "All assignees" reset — and narrows the list to the chosen person. A **Date range** chip opens a popover with From/To date inputs and Apply/Clear buttons that limit the list to tasks archived within an inclusive range. And a live **name search** box filters by task title as you type (debounced), with a clear (×) affordance and a search-aware empty state that names the term you searched. All four dimensions — reason, assignee, date range, and search — apply together and survive live updates.

#### Export the archive to CSV

The footer's "Export CSV" button was a "coming soon" placeholder; it now downloads a real CSV of the board's archived tasks (Identifier, Title, Type, Goal, Assignee, Archive Reason, Archived At, Archived By). The export is an authenticated, board-scoped download that mirrors the existing metrics-export pattern, and the generated file is RFC-4180 quoted/escaped and neutralized against spreadsheet formula injection.

#### Expand or collapse every goal group at once

A control in the archive header collapses every goal group — including the "Tasks Without Goals" group — so you can scan the list of goals, or expands them all to see every archived task. It reuses the per-group chevron state, so it composes with collapsing or expanding individual groups, and hides itself when there are no collapsible groups.

### Changed

#### Archived tasks are grouped and collapsible by goal

The archive was reorganized around goals. Archived rows are grouped by their goal, the goal's own archived row carries a collapsible chevron (no more duplicated header line), and the "Tasks Without Goals" group sits at the top. Goal rows are tinted with the same soft violet as the board's goal cards for visual continuity. The earlier month-section grouping was removed in favor of this flat, goal-grouped list.

#### The filter row now shows only filters that work

The archive previously offered Cancelled, Won't do, Duplicate, and Deferred reason filters that nothing in the UI could ever populate, so they sat permanently empty; those were removed, leaving **All** and **Completed**. The decorative **Goal** placeholder chip was removed, and the **Date range** placeholder became the real filter described above. Tasks archived with any of the removed reasons still appear under "All" — no data is hidden.

#### Internal: the archive filter pipeline moved into its own module

As the filtering grew to four composed dimensions, the reason/assignee/date-range/search filters and their input coercion were extracted from the LiveView into a dedicated `KanbanWeb.ArchiveLive.Filters` module, keeping the LiveView under the size cap and making the pure filter logic unit-testable on its own.

### Fixed

#### The footer no longer claims a read-only rule the system doesn't enforce

The archive footer stated that items become "read-only after 180 days," but no such rule exists — archived tasks remain restorable and deletable by anyone with edit access regardless of age. The copy was corrected to describe the actual behavior.

## [2.6.0] - 2026-06-22

A two-week push reworked the **Agents** and **Metrics** pages from read-only summaries into usable operational consoles, and put every date they show on the viewer's local clock.

### Added

#### The Agents page is now a fleet console

`/agents` was redesigned around actually operating a fleet rather than glancing at a list. The roster now attributes each agent to its **human owner** (derived from the task's `created_by`/`completed_by`), so two agents that share a model name are no longer indistinguishable, and it is sorted by **most recent activity** instead of alphabetically. Roster cards are clickable with a selected state, and selecting an agent filters the activity feed; the kind filter and the per-agent filter compose, and a clear/deselect affordance resets either dimension.

A **fleet-health rollup** summarizes the fleet at a glance — working, idle, and *stuck* counts, with stuck surfaced as an explicit overlay — and a collapsible **Dormant agents** group classifies agents that have gone quiet, with their last-active time. The **Delivery-trends** band at the top was rebuilt to remove dead whitespace: a taller bar chart, enlarged stat values and labels, a prior-period trend indicator on the Completed-throughput figures, and the duplicated "Cycle time · avg" stat removed.

Selecting an agent opens a **per-agent detail panel** with collapsible category sections, a daily-activity sparkline, and a success-rate donut. The activity feed shows each row's avatar and owner, renders times in the user's timezone, and groups rows by date. The page is now mobile-friendly with a corrected scroll and a responsive layout.

#### The Workspace Metrics dashboard gained working controls and readable charts

`/metrics` picked up the controls its toolbar had only mocked. A **session-only board selector** scopes the workspace view to chosen boards (backed by a new `board_ids` filter on `Kanban.Metrics.scoped_board_ids/1`), and the **"Last 14 days" button is now a real time-range selector** driven by a configurable `:window_days` option threaded through the workspace metrics reads. The non-functional **Filter** placeholder button was removed.

The charts became legible: the **Throughput** chart now plots per-day values with **x-axis date labels** and a **y-axis scale**, the **Cumulative flow** chart gained a y-axis scale, and the workspace cycle-time chart was simplified to a single cycle-time series.

### Changed

#### Agents and Metrics compute every date on the viewer's local clock

Both pages previously bucketed by UTC / SQL `DATE(completed_at)`, so "today" and the day columns could be off by a day for anyone west or east of UTC. The browser timezone is now captured and threaded through the Agents and Metrics LiveViews and their context reads, and day-bucketing — throughput buckets, the dashboard's day grouping, the metrics window boundaries, and completion grouping — was converted to local time. The shared local-timezone helpers were extracted from `/agents` into reusable modules so both pages share one implementation. On `/agents`, the two "Completed today" figures that could disagree were reconciled to a single local-timezone computation, and the header today-counters were made timezone-aware (with cycle time scoped to today). A cross-timezone regression suite was added and every metrics calculation audited for correctness.

#### Internal: Agents and Metrics contexts refactored

`Kanban.Agents` was split into focused modules — `Roster`, `Events`, `Detail`, and `Metrics` — as the page's derivations grew. The per-metric LiveViews were deduplicated behind a shared `load_data` flow and a shared `legend_swatch` component, a shared board-scope query helper was extracted across the agents, archives, and reviews contexts, and the minutes-to-duration formatters were consolidated behind one shared helper with per-site variants.

### Fixed

- **Agents view didn't update live on task completion** — a missing `agents`-topic PubSub broadcast meant the roster and feed went stale until a manual refresh.
- **The Throughput chart over-counted "today"** — a timezone bug bucketed completions into the wrong day at the day boundary.
- **The roster mislabeled review-stage agents** as actively working on the wrong task, and **sorted alphabetically** instead of by recent activity.
- **The agent avatar was missing** from the All and Claims rows of the activity feed.
- **`/agents` loaded slowly on large production datasets** — the page's queries were profiled and fixed.

## [2.5.0] - 2026-06-12

### Added

#### Email confirmation is now required to sign in

Registration no longer logs the user in. Creating an account sends a confirmation email and lands the browser on a new public confirmation-pending page that shows the destination address, explains that the account has no access until the emailed link is clicked, and offers a resend button — throttled against abuse and deliberately neutral about whether an address has an account, so the endpoint cannot be used to enumerate emails or bomb arbitrary inboxes. The gate is enforced at every entry point: signing in with correct credentials is denied while the account is unconfirmed (with an explanatory message, and without issuing a session or remember-me cookie), and a pre-existing session for an unconfirmed account is turned away from authenticated pages by both the router plug and the LiveView mount hook, so neither full-page requests nor live navigation can slip past. The denial message appears only after the password has verified, keeping the login form enumeration-safe.

Accounts created before the gate shipped never needed to confirm, so a data migration grandfathers them in as confirmed — existing users sign in exactly as before, while every account registered after the deploy goes through the email step. An end-to-end integration test locks the whole journey together (register, pending page, blocked login, confirmation link, onboarding, successful sign-in), and `docs/AUTHENTICATION.md` now documents the flow.

#### The post-confirmation page is a getting-started onboarding experience

Clicking a valid confirmation link no longer dead-ends on a bare "account confirmed" message. The page now walks a new user through getting productive as ordered steps: a copy-paste prompt for their coding agent that points at the `/api/agent/onboarding` endpoint to scaffold the `.stride_auth.md` and `.stride.md` configuration files (with a one-click Copy button), signing in, creating a first board, generating an API token — with navigation copy matching the real UI (the Tokens tab on an AI-optimized board) and a reminder that the token value is shown only once — and inviting team members. The board-creation, API-authentication, and team-member steps each link to their resources guide, opening in a new tab so the user keeps their place. Invalid and already-used confirmation links still redirect to the login page with their existing messages, and the single-use confirmation token never appears in the page or its URLs.

### Fixed

#### Auth pages now display their status messages

The sign-in, registration, forgot/reset-password, confirmation, and confirmation-pending pages render inside a custom auth frame that never displayed flash messages — even the long-standing "Invalid email or password" denial was invisible, leaving every failed attempt looking like a silent bounce back to a blank form. The frame now renders error and info banners using the theme's contrast-checked status tokens, so denial reasons, confirmation notices, and resend feedback are actually visible in both light and dark mode.

All new user-facing copy across these flows is translated in the six non-English locales (de, es, fr, ja, pt, zh).

## [2.4.0] - 2026-06-11

### Added

#### Terms of Service and Acceptable Use Policy pages

The registration form's consent checkbox ("I agree to the Terms of Service and Acceptable Use Policy — including the agent-action attribution clause") previously pointed both policy links at the Privacy Policy page, and the clause it names was not written down anywhere. Two new public pages now back that checkbox: `/terms` and `/acceptable-use`, both rendered under the marketing layout alongside `/privacy` and covered by controller tests.

The Terms of Service carries the standard sections — the service, accounts, content ownership (with an explicit commitment that workspace content is never used to train AI models), acceptable use (incorporating the AUP by reference), fees, termination, disclaimers, and limitation of liability — plus the binding definition of the **agent-action attribution clause**: every action an AI agent takes with an API token issued from an account (claiming a task, completing work, running a hook, posting a comment) is attributed to that account, and the holder accepts responsibility for it as if they had performed it themselves. The Acceptable Use Policy enumerates prohibited uses (illegal activity, security compromise, harming others, spam and malware, IP infringement, impersonation) and restates the attribution rule from the enforcement side — an agent acting outside the policy is a violation by the token-issuing account, even when the behavior was unintended — alongside API fair-use limits and the enforcement and reporting process.

Both registration checkbox links now navigate to the real pages, and all visible copy on both pages is fully translated in the six non-English locales (de, es, fr, ja, pt, zh).

### Changed

#### Review queue: server-enforced review reports, richer detail pane, and reliable diffs

A series of changes since 2.3.0 hardened the review queue end to end. The "fully populated review report" guarantee moved off the agent plugins and onto the server: the completion endpoint now rejects a dispatched review whose structured report is incomplete or inconsistent with the task it describes — including project checks that don't cover the full `CODE-REVIEW.md` checklist — and the queue renders explicit warnings for any remaining gap. This closed the recurring defects where project checks arrived truncated and security considerations came back "not assessed" on tasks that had supplied them.

The detail pane became richer and more truthful: new Security considerations and Review checks sections render alongside acceptance criteria, the code-review panel shows every project-check row, review status is derived from the reviewer's structured verdict instead of inferred from legacy issue counts, approved reviews no longer repeat their summary and report body, and raw JSON payloads are no longer rendered.

Per-file diffs are now delivered reliably and read cleanly: an optional base64 transport envelope on the changed-files endpoint lets code-bearing diffs through the production edge filter that was silently rejecting them, and the diff panel's highlighting and line spacing were tightened so patches read like blocks of source.

## [2.3.0] - 2026-05-30

### Changed

#### Strict completion validation is now the production default

The `/complete` endpoint's hard gate on `explorer_result` and `reviewer_result` — the API-level enforcement that rejects completions lacking evidence that exploration and review happened — now runs in **strict** mode by default in production. Through the grace-period soak the `:strict_completion_validation` flag defaulted to `false`, so validation failures were logged but the request still proceeded; with the soak complete, `config/runtime.exs` now defaults the flag to `true` whenever the app boots in the `:prod` environment. Development and test environments are unaffected and continue to run in grace mode.

The `STRIDE_STRICT_COMPLETION_VALIDATION` environment variable remains an explicit override in both directions: setting it to `false` is the emergency rollback (production drops back to grace mode on restart, with no schema migration to reverse), and setting it to `true` forces strict mode in any environment. The rollout record and rollback plan are documented in `docs/stride-plugin-enforcement-recommendations.md`, where "API-Level Enforcement" has moved from Remaining Recommendations to the Implemented section.

## [2.2.0] - 2026-05-30

### Added

#### Stride plugin code-review results now display on the review queue

When the stride plugin's `task-reviewer` agent reviews a task before completion, the verdict it produces — submitted as the `reviewer_result` field on `PATCH /api/tasks/:id/complete` — is now rendered in the app instead of living only inside the API payload. A new shared component surfaces it on the Review Queue for the selected task, and the same panel is embedded in the task-detail review section and the agent-handoff completion view, so a reviewer sees the same report wherever a task is inspected.

The panel chooses one of three render branches from the task's review fields:

- **Structured** — when `reviewer_result` carries a structured payload, it renders the reviewer's findings grouped by severity (Critical / Important / Minor), each issue showing its category (correctness, security, testing, …) and description, so a human can scan what the automated review flagged at a glance.
- **Fallback** — when only the legacy `review_report` markdown is present, it renders that report as formatted HTML (via Earmark).
- **Empty** — when a task has neither field, the panel renders nothing, so callers can embed it unconditionally.

## [2.1.0] - 2026-05-24

### Added

#### `after_goal` hook gates goal completion on agent confirmation

Stride goals now stay out of the Done column until the agent that completed the goal's last child task reports back that its `after_goal` hook ran successfully. When a child completion (via `PATCH /api/tasks/:id/complete` or `PATCH /api/tasks/:id/mark_reviewed`) is detected as the goal's last open child, the parent goal flips into a new `:pending` after_goal state inside the same transaction as the child update — the goal is no longer auto-promoted to Done the instant its last child closes. The completion response includes an `after_goal` hook envelope so the agent knows to execute the project's `after_goal` script (e.g. release notes, deploy, post-goal cleanup) and POST the result back. A successful report (`exit_code: 0`) promotes the goal to Done and records the agent-reported result; a failure leaves the goal pending so a human can intervene.

Concurrent sibling completions are serialized by a row-level lock on the parent goal in `Kanban.Tasks.GoalCompletion`, so exactly one sibling sees `:last_child` even when many close simultaneously — duplicate `after_goal` envelopes are not possible.

For backwards compatibility with agent plugins that don't yet speak the `after_goal` protocol, an Oban-scheduled grace worker (`Kanban.AfterGoal.GraceWorker`, configurable via `:after_goal_grace_window_seconds`, default 5 minutes) promotes any still-pending goal to Done with a synthetic success result. This is a back-compat fallback, not the happy path — **the latest agent plugin (stride-marketplace ≥ 1.7.0) is required to participate in the hook proper and avoid the grace-window delay on goal closure.**

The workspace metrics dashboard gains two tiles for tracking the rollout: `after_goal` adoption over the trailing 7 days (distinct boards with at least one non-grace-worker report) and goal-to-Done latency percentiles (p50 / p95) over 14 days. Both queries structurally exclude the grace-worker synthetic attempt so adoption isn't inflated by the fallback path. A new `[:kanban, :api, :after_goal_delivered]` telemetry event fires from the single chokepoint reached by both completion endpoints; the grace worker bypasses it.

Database: new `after_goal_*` tracking columns on `tasks` (added by `20260522015833_add_after_goal_tracking_to_tasks`) and the standard Oban jobs table (`20260522015418_add_oban_jobs_table`).

## [2.0.3] - 2026-05-20

### Changed

#### Review queue diff panel now renders patch content

The per-file diff area on `/review` (`KanbanWeb.ReviewDiffPanel.diff_content`) now renders unified-patch text with terminal-style row spacing (`line-height: 1.1`) and theme-aware add/del highlighting. Added rows render against the existing green `--st-done-soft` token; deleted rows continue to use `--st-blocked-soft`. Both classes consume CSS custom properties (`--stride-diff-add-bg`, `--stride-diff-del-bg`) so the highlight reads strongly in light mode and switches to a higher-chroma overlay (`oklch(30% 0.09 155 / 0.55)` / `oklch(32% 0.10 25 / 0.55)`) under `[data-theme="dark"]` where the previous soft tokens were too desaturated to read against the dark sunken surface.

Diff-header lines (`---`, `+++`) now classify as `del` and `add` instead of a separate `file` class, so the file-pair header band itself shows the same red/green tinting as its hunk body — the eye picks up which side of the diff each line belongs to at a glance.

## [2.0.2] - 2026-05-19

### Added

#### Blocked indicator on task cards

Task cards in any column now show a small red 🚫 icon next to the priority dot in the top row when `Task.status` is `:blocked`. Renders only when the field is set to `:blocked` (the other `Task.status` values — `:open`, `:in_progress`, `:completed` — render nothing). The icon uses the existing `--st-blocked` accent token so it shares the visual language of WIP-limit-exceeded and changes-requested cues, sized to 10×10px so the top row stays compact. A `"Blocked"` tooltip and matching `aria-label` provide hover and screen-reader context. No new fields or context calls — `:status` already rides on the card via `Map.from_struct(task)` in `task_card_data/4`. Three new tests in `task_card_test.exs` cover the rendering (positive case, `:in_progress` negative, status-absent negative).

### Changed

#### Goal show page groups children by column instead of status

The per-section grouping on `/boards/:id/goals/:goal_id` now buckets each child by the workflow column it currently lives in (`Backlog / Ready / Doing / Review / Done`) rather than by `Task.status`. The dedicated "Blocked" section introduced in 2.0.1 is gone — blocked children now appear inside whichever column section they sit in (Backlog, Doing, etc.) with the new per-card "Blocked" pill flagging their state. This collapses two related but separate axes (workflow stage vs. blocked-ness) into the single visual layout the rest of the app already uses.

Implementation: `Tasks.Queries.list_children_for_goal/2` now preloads `:column` alongside `:assigned_to` and `:parent`. `KanbanWeb.GoalLive.Show` replaced `group_by_status/1`'s `Task.status` reducer with a new `bucket_for/1` helper that maps `task.column.name` to the section atom. The `:blocked` plumbing added to `@status_order`, `status_label/1`, `status_dot/1`, and `flow_key/1` in 2.0.1 has been reverted since blocked tasks no longer need a separate bucket. `build_flow/1` simplified back to `Map.new/2` (the multi-status-to-one-key collision the 2.0.1 reduce guarded against can't happen with the column-keyed groups).

## [2.0.1] - 2026-05-19

### Fixed

#### Goal show page hid blocked child tasks

Children of a goal whose `Task.status` was `:blocked` never rendered on `/boards/:id/goals/:goal_id`. The page's `@status_order` enumeration in `KanbanWeb.GoalLive.Show` included `[:backlog, :ready, :in_progress, :review, :completed]` but omitted `:blocked` — `status_sections/1` only emits a section for statuses in the order list, so any blocked child fell off the page silently even though the underlying `Tasks.list_children_for_goal/2` query returned it correctly.

`:blocked` is now in `@status_order` and renders as its own "Blocked" section using the existing `--st-blocked` accent token. `flow_key(:blocked)` rolls blocked work into the `:backlog` segment of the progress bar so the existing `GoalProgressHeader` flow-key contract (`backlog / ready / doing / review / done`) is preserved. `build_flow/1` was rewritten with `Enum.reduce` + `Map.update` so multiple statuses mapping to the same flow key now sum their counts instead of clobbering each other — without this, routing `:blocked` to `:backlog` would have silently overwritten the real backlog count.

No data, API, or storage changes — the database always had blocked children, the goal page just wasn't rendering them.

## [2.0.0] - 2026-05-19

The 2.0.0 release is a UI-tier overhaul. Two new workspace-level pages — `/agents` and `/review` — surface dimensions of the kanban data that previously required a board-by-board hunt, and the marketing and auth surfaces have been rebuilt against a shared design system with full theme-token and dark-mode support across all seven locales. The data, API, and workflow contracts are unchanged; clients that hit the JSON API see no behavior difference. The version bump reflects the surface-area shift, not a breaking API.

### Added

#### New Agents view at `/agents`

Workspace-level page that surfaces every AI agent active across the user's workspace in one place. Composes three new presentational components — `KanbanWeb.AgentsHeader`, `KanbanWeb.AgentRosterCard`, and `KanbanWeb.AgentActivityFeed` — into a two-column layout: the agent roster on the left (status, current task, recent throughput, capabilities) and a chronological activity feed on the right (claims, completions, hook results) windowed to the last 24 hours.

`KanbanWeb.AgentsLive` is a thin LiveView binding the `Kanban.Agents` context output to the components — no Ecto queries in the LiveView module per the project's separation rule. Real-time updates flow over the `"agents"` PubSub topic; a debounced refresh (`@refresh_debounce_ms` = 250ms) coalesces bursts of `{:agent_event, _}` broadcasts so a flurry of completions does not redrive the agent queries on every message. `KanbanWeb.AgentsPresence` powers a "live · N connected" indicator showing how many agent sessions are currently online.

The page supports filter tabs (`:all`, `:online`, plus per-capability filters) routed through `handle_event/3` and persisted in the URL via `push_patch`. Auth lives in the `:require_authenticated_user` live_session — workspace data is never served to anonymous visitors.

#### New Review queue at `/review`

Workspace-level review queue replacing the per-board "tasks in Review" scrolling list. A two-pane layout: the queue list on the left (one `KanbanWeb.ReviewQueueItem` per pending task with a stats strip showing acceptance-criteria coverage, issue count, and reviewer dispatch state), the selected task's full detail on the right (`KanbanWeb.ReviewDetailHeader`, `KanbanWeb.ReviewStatsStrip`, `KanbanWeb.ReviewDiffPanel`, the existing `KanbanWeb.AcceptanceChecklist`).

`KanbanWeb.ReviewLive` is a thin binding layer — all reads route through `Kanban.Reviews.list_pending_reviews/1` and `Kanban.Reviews.queue_stats/1`; approve and request-changes mutations route through `Kanban.Reviews.approve_review/3` and `Kanban.Reviews.request_changes_review/3`. No Ecto queries live in the LiveView module.

The Review page renders structured `reviewer_result` payloads (see the [1.30.0 — wait, see the structured review-report contract below]) when present, falling back to the legacy markdown `review_report` regex extraction for tasks completed before the rollout. Tasks completed via the no-subagent skip-form render via the existing summary-and-skip-reason layout. The render branch is detected via `if reviewer_result["issues"] is a list → structured; elsif review_report is non-empty → markdown fallback; else → empty` so old archived tasks keep displaying acceptably indefinitely.

Approve and request-changes are both single-click; request-changes opens an inline form (no modal navigation) that posts back into the same LiveView.

#### Marketing and auth surface refresh

Six marketing-site pages — landing, about, resources index, resources show, product, workflows, security, privacy — rebuilt against a shared editorial design language. New `KanbanWeb.AuthFrame` component standardizes the four auth surfaces (sign in, sign up, forgot password, reset password) on the same card-based layout. `KanbanWeb.UserLive.Settings` redesigned to use the same auth-card pattern. Every screen now passes dark-mode contrast verification: light text (oklch ~0.97) on dark backgrounds (oklch ~0.30) in dark mode, dark text (oklch ~0.21) on light backgrounds (oklch ~0.98) in light mode. The dark-mode color map (theme-aware daisyUI tokens — `text-base-content`, `bg-base-100`, `border-base-300`) replaces hard-coded greys across every converted template.

The login screen is now fully responsive (mobile-first layout, breakpoint-aware spacing). Avatars across the board view display the owner's name on hover. Drag-and-drop on the board has been substantially improved — fewer jitter cases on column boundary crossing, smoother re-flow of remaining cards.

#### Structured review-report contract (G143 server-side)

`Kanban.Tasks.CompletionValidation` now optionally accepts a structured `reviewer_result` payload alongside the legacy `summary` + integer-counts shape. New fields: `schema_version` (semver string), `status`, `issue_counts`, `issues[]` (with `severity` ∈ `critical|important|minor` and `category` ∈ `acceptance_criteria|pitfall|pattern|testing|code_quality`), `acceptance_criteria[]` (with `status` ∈ `met|not_met` — underscore form), and three section verdicts `testing_strategy` / `patterns` / `pitfalls` (each `{status, notes?}` with `status` ∈ `passed|failed|not_assessed`). All fields are optional — legacy payloads continue to validate unchanged. Unknown fields per entry are tolerated for forward compatibility. The `reviewer_result` jsonb column persists the full payload verbatim; `KanbanWeb.API.TaskJSON` round-trips it without filtering or allowlisting.

Full schema documented in [`docs/api/patch_tasks_id_complete.md`](docs/api/patch_tasks_id_complete.md#completion-validation-format-g65) and via `GET /api/agent/onboarding` → `api_schema.reviewer_result_format`. Plugin variants are tracked under G144 — the server accepts payloads from any client emitting the new shape, and the UI degrades to the markdown fallback for tasks completed by older clients.

### Compatibility

No breaking API or schema changes. All JSON contracts, all column transitions, all hook timings, and all plugin-side payloads remain byte-for-byte compatible with 1.29.x clients. The 2.0.0 bump reflects the UI surface-area shift (two new workspace-level pages, a marketing-site rebuild, an auth-card overhaul, a theme-token migration) rather than any backwards-incompatible change at the API layer. Clients on older plugin versions continue to work unchanged; the `/review` page renders their markdown `review_report` via the legacy regex fallback.

## [1.29.0] - 2026-05-08

### Added

#### Goal-Driven Assignment Workflow (G88, G89, G90)

Three coordinated changes that make a goal's `assigned_to_id` a meaningful boundary across the goal's full lifecycle. Previously, assigning a goal to a person was a no-op for the children — they stayed unassigned, were claimable by any agent, and a freshly added child created a new assignment hole. With this release, "the goal owner owns the goal's work" is a real invariant maintained automatically.

**Cascading goal assignment to existing children (G88)**

When a goal's `assigned_to_id` is changed via the UI or API, the new assignment cascades atomically to every non-completed child task whose `assigned_to_id` differs from the new value. The cascade is performed inside an `Ecto.Multi`: goal update, all child updates, and per-task `assignment_history` rows commit together or roll back together. Each affected child broadcasts a `task_updated` event over PubSub so connected board LiveViews refresh in real time. Completed children are intentionally not touched. Unassigning a goal (setting `assigned_to_id` to `nil`) also propagates `nil` to children — the goal-mirrors-children model holds in both directions.

The form_component LiveView now shows a flash after a goal save indicating how many children were also re-assigned: "Task updated successfully. 3 child tasks were also updated." Translated via `ngettext` for all 7 supported locales. Suppressed when zero children were affected.

**Restricting task claiming to the assigned user (G89)**

Tasks with a non-nil `assigned_to_id` are now visible and claimable ONLY by the named user. `GET /api/tasks/next` automatically filters out assigned-to-others tasks for each agent. `POST /api/tasks/claim` against an explicit identifier assigned to another user returns **403 Forbidden** with `{"error": "This task is assigned to a different user"}`. The gate is enforced atomically inside the SQL `update_query` of `perform_claim/4`, so two concurrent agents cannot race past it. Unassigned tasks (`assigned_to_id IS NULL`) remain claimable by anyone — fully backwards compatible.

A new error variant `:assigned_to_other_user` is documented in the agent onboarding catalog (`agent_json.ex` `common_mistakes_agents_make`) with a corresponding `ErrorDocs` clause linking to the AI workflow guide. Recommended remediation: skip the task and call `GET /api/tasks/next` again — the queue endpoint automatically excludes assigned-to-others tasks.

**Inheriting goal's assignment when a new child is added (G90)**

When `Tasks.create_task/2` is called with a `parent_id` referencing an assigned goal AND attrs do NOT explicitly set `assigned_to_id`, the new task inherits the goal's `assigned_to_id` at creation time. The same rule applies to children created inside `Tasks.create_goal_with_tasks/3`. Explicit `assigned_to_id` values in attrs always win — including explicit `nil` — so the inheritance only fills the gap when the caller did not specify an assignee. Defensive against missing parent rows and non-goal parents: both are silent no-ops.

### Changed

- `Kanban.Tasks.AgentQueries.get_next_task/3` and `get_specific_task_for_claim/4` accept an optional `user_id` parameter (defaults to `nil`). When supplied, the query filters out tasks assigned to other users. Passing `nil` preserves the legacy unfiltered behavior — existing callers are unaffected.
- `Kanban.Tasks.Lifecycle.update_task/2` now branches on `task.type == :goal AND assigned_to_id changed` to dispatch to a new atomic-`Multi` path. Non-goal updates retain the original `Repo.update`-then-side-effects flow exactly. Return shape (`{:ok, %Task{}} | {:error, %Ecto.Changeset{}}`) is unchanged so all existing callers (`form_component.ex`, `task_controller.ex`, `positioning.ex`) work without modification.
- `Kanban.Tasks.Creation.create_task/2` now calls `maybe_inherit_assignment_from_parent/1` before `insert_task_with_history`. Tasks without `parent_id` are unaffected.

## [1.28.1] - 2026-04-14

### Security

#### Prevent Agents from Bypassing Workflow via Column Reassignment

Agents were able to move tasks from Backlog directly to Ready by sending `PATCH /api/tasks/:id` with a new `column_id`, then claiming the task — bypassing the human review gate that gates which tasks are available for AI work. Two production incidents of this behavior were observed.

The API `update` endpoint now rejects any request that attempts to change a task's `column_id`, returning **403 Forbidden** with a message directing callers to the proper workflow endpoints (`claim`, `complete`, `mark_reviewed`, `mark_done`). Echoed matching values are silently stripped so honest round-trip clients are unaffected. A new `[:kanban, :api, :task_update_column_change_forbidden]` telemetry event fires on every rejected attempt for monitoring.

Column transitions for agents are now strictly limited to:

- `POST /tasks/claim` — Ready → Doing (still verifies the task is in Ready)
- `PATCH /tasks/:id/complete` — Doing → Review
- `PATCH /tasks/:id/mark_reviewed` — review approval
- `PATCH /tasks/:id/mark_done` — → Done

Human users dragging tasks in the LiveView UI are unaffected — that flow uses a separate code path and is not subject to the restriction.

## [1.28.0] - 2026-04-13

### Added

#### Stride Workflow Orchestrator and Enforcement Gates (All Plugins)

**New `stride-workflow` orchestrator skill** — A single skill that replaces the pattern of remembering to invoke 6+ separate skills at specific moments. Agents invoke it once and follow the complete lifecycle: claim → explore → implement → review → hooks → complete → loop. Includes a decision matrix for when to explore, plan, and review based on task complexity and key_files count. Platform-adaptive with dual paths for Claude Code (subagent dispatch) and other environments (manual exploration/review).

**Claiming gate** — All claiming skills now include a non-negotiable "YOUR NEXT STEP" section demanding `stride-workflow` invocation after claiming. Catches agents that skip the orchestrator.

**Completion verification checklist** — All completing skills now include a 4-item checklist before the completion endpoint: (1) Did you activate stride-workflow? (2) Did you explore the codebase? (3) Did you review changes against acceptance criteria? (4) Are you ready for the after_doing hook?

**Reframed automation notices** — All `AUTOMATION NOTICE` sections rewritten from "work continuously without stopping" to "the workflow IS the automation — every step exists because skipping it caused failures."

Three layers of defense-in-depth: orchestrator guides every step → claiming gate catches orchestrator skippers → completion checklist catches everyone else.

#### Plugin Releases

| Plugin | Version | Changes |
|--------|---------|---------|
| stride (Claude Code) | 1.7.0 | Orchestrator, reframed notices, claiming gate, verification checklist |
| stride-copilot | 2.3.0 | Same changes, adapted for Copilot's `activate` syntax |
| stride-gemini | 1.3.0 | Same changes, with tool.execute hook integration |
| stride-codex | 1.2.0 | Same changes, with graceful fallback for agents |
| stride-opencode | 1.2.0 | Same changes, with tool.execute hook integration |

#### Generic Skills for File-Based Platforms (Cursor, Windsurf, Continue.dev, Kimi Code)

Cursor, Windsurf, Continue.dev, and Kimi Code do not support dedicated plugin repos — they use file-based skill discovery. Previously, these platforms were told to install 4 generic Claude Code skills with no stride-workflow, no enforcement gates, and no enriching/subagent-workflow skills.

**7 generic SKILL.md files** hosted at `docs/multi-agent-instructions/skills/` — tool-agnostic versions of all Stride skills adapted from the v1.7.0 plugin, including stride-workflow orchestrator with all enforcement enhancements. Each file has `compatibility: cursor, windsurf, continue, kimi` frontmatter and dual-path design (Claude Code subagent dispatch vs. manual exploration/review).

**Onboarding endpoint enhanced** — The `GET /api/agent/onboarding` response now provides:
- **Cursor**: `skills_provided` with all 7 skills, curl download commands for `.cursor/skills/`, PowerShell Windows commands
- **Windsurf**: Same pattern with `.windsurf/skills/` paths
- **Continue.dev**: Same pattern with `.continue/skills/` paths (Continue.dev added SKILL.md support in Jan 2026), existing `config.json` preserved as supplemental
- **Kimi Code**: Enhanced AGENTS.md with condensed orchestrator steps, 4-item verification checklist, and process-over-speed messaging

**`claude_code_skills.skills_included`** updated from 4 to 7 skills. All `usage_notes` and `memory_strategy` entries updated. All "4 skills" references replaced throughout.

### Changed

- All documentation updated to reference stride-workflow as the primary entry point: AI-WORKFLOW.md, GETTING-STARTED-WITH-AI.md, MULTI-AGENT-INSTRUCTIONS.md, REVIEW-WORKFLOW.md, AGENT-HOOK-EXECUTION-GUIDE.md, STRIDE-SKILLS-PLAN.md, onboarding endpoint docs
- Enforcement recommendations document (`docs/stride-plugin-enforcement-recommendations.md`) updated to mark items 1-5 as completed across all plugins

## [1.27.0] - 2026-03-26

### Added

#### Stride OpenCode Plugin (`stride-opencode`)

Full Stride plugin for [OpenCode](https://opencode.ai), providing 6 skills, 4 agents, and a native TypeScript plugin for automatic hook execution. Published at [cheezy/stride-opencode](https://github.com/cheezy/stride-opencode).

- **TypeScript plugin** (`src/index.ts`) — Native hook execution engine using OpenCode's `tool.execute.before` and `tool.execute.after` events. Automatically detects Stride API calls, routes to the correct `.stride.md` section, and executes commands sequentially. Blocks completion on `after_doing` failure. No external shell scripts or `jq` dependency required.

- **`.stride.md` parser** (`src/parser.ts`) — Dedicated parser module handling CRLF/LF line endings, empty code blocks, comments, adjacent sections, and files without trailing newlines. Exported for testing and reuse.

- **Environment variable caching** — Automatically extracts task metadata (`TASK_ID`, `TASK_IDENTIFIER`, `TASK_TITLE`, etc.) from claim API responses and makes them available in subsequent hooks within the same session.

- **6 OpenCode-adapted skills** — All Stride workflow skills ported with OpenCode frontmatter (`name`, `description`, `license`, `compatibility: opencode`, `metadata`), OpenCode tool names (`grep`, `read`, `glob`, `bash`, `edit`, `write`), and `tool.execute.before`/`tool.execute.after` hook event references.

- **4 custom agents** — Task explorer, reviewer, decomposer, and hook diagnostician with OpenCode agent frontmatter (`description`, `mode: subagent`, `temperature`, `tools` object).

- **npm distribution** — Installable via `opencode.json` plugin array (`"plugin": ["github:cheezy/stride-opencode"]`) or locally via install script.

- **49 passing tests** — Comprehensive test suite using `bun:test` covering parser, hook routing, command filtering, and environment extraction.

#### Stride Codex CLI Plugin (`stride-codex`)

Full Stride plugin for [OpenAI Codex CLI](https://github.com/openai/codex), providing 6 skills and 4 subagents with manual hook execution. Published at [cheezy/stride-codex](https://github.com/cheezy/stride-codex).

- **6 Codex-adapted skills** — All Stride workflow skills ported with simple Codex frontmatter (`name`, `description`). All automatic hook sections removed — manual hook execution is the only path. Skills explicitly instruct the agent to read `.stride.md` and execute each command directly via shell, one at a time, without prompting.

- **4 subagents** — Task explorer, reviewer, decomposer, and hook diagnostician with Codex agent frontmatter (`name`, `description`, `tools` array).

- **Install script** — One-liner installation supporting global (`~/.agents/`) and project-local (`.agents/`) modes:
  ```bash
  curl -fsSL https://raw.githubusercontent.com/cheezy/stride-codex/main/install.sh | bash
  ```

- **AGENTS.md** — Codex configuration bridge with skill activation rules, tool name mapping, and manual hook execution instructions.

#### Stride Copilot Plugin Updates (`stride-copilot` v2.0.0 → v2.1.0)

Restructured the Copilot plugin for `copilot plugin install` support and added automatic hook execution.

- **Automatic hook execution** — Added `hooks/hooks.json` and `hooks/stride-hook.sh` that intercept Stride API calls and execute `.stride.md` sections automatically. Skills updated with "With Plugin (Automatic Hooks)" and "Without Plugin (Manual Hooks)" paths.
- **PowerShell support** — Added `hooks/stride-hook.ps1` companion script for native Windows. Platform detection auto-delegates from bash to PowerShell.
- **Test suites** — `test-stride-hook.sh` (67 tests) and `test-stride-hook.ps1` (70 assertions) covering JSON extraction, parsing, integration, and edge cases.
- **Repository restructured** for `copilot plugin install` — skills and agents moved from `.github/` to root-level directories. Supports `copilot plugin update` and `copilot plugin uninstall`.

#### Stride Gemini Extension Updates (`stride-gemini` v1.1.0)

Added automatic hook execution to the Gemini CLI extension.

- **Automatic hook execution** — Added `hooks/hooks.json` registering `BeforeTool`/`AfterTool` hooks on `run_shell_command`. Uses `GEMINI_PROJECT_DIR` with `CLAUDE_PROJECT_DIR` fallback. All non-JSON output goes to stderr (Gemini requires JSON-only stdout).
- **PowerShell support** — Added `hooks/stride-hook.ps1` for Windows compatibility with PowerShell 5.1+ and 7+.
- **Test suites** — `test-stride-hook.sh` (67 tests) and `test-stride-hook.ps1` (70 assertions) using `GEMINI_PROJECT_DIR`.
- **GEMINI.md updated** — Hook execution section now documents automatic hooks (BeforeTool/AfterTool via hooks.json) vs manual fallback, with `/hooks panel` reference.

### Changed

- **Onboarding endpoint updated** — `GET /api/agent/onboarding` now includes dedicated entries for OpenCode (with `plugin_repo`, `skills_provided`, `agents_provided`, and npm installation instructions) and Codex CLI (with install script and manual hook execution note). OpenCode entry no longer points to Claude Code skills as a fallback — it references the dedicated `stride-opencode` plugin.

- **Getting started guide updated** — `docs/GETTING-STARTED-WITH-AI.md` now includes "Install the Stride Plugin (OpenCode)" and "Install the Stride Plugin (Codex CLI)" sections with installation commands.

- **Hook execution guide updated** — `docs/AGENT-HOOK-EXECUTION-GUIDE.md` now documents OpenCode's TypeScript plugin automatic hook execution and Codex CLI's manual hook execution approach.

- **API documentation updated** — `docs/api/get_agent_onboarding.md` updated to reflect OpenCode and Codex formats in the response.

## [1.26.0] - 2026-03-24

### Added

#### Automatic Stride Hook Execution via Claude Code Hooks (Stride Plugin v1.5.0)

Stride `.stride.md` hooks now execute automatically through Claude Code's hook system, eliminating all permission prompts. Previously, every hook command (`git pull`, `mix test`, `mix credo`, `git commit`, etc.) triggered a CLI permission dialog because commands ran through Claude's Bash tool. The new system runs hooks as shell processes on the harness, bypassing the tool permission layer entirely.

- **`hooks/stride-hook.sh`** — Generic bridge script that parses any user's `.stride.md` file, detects Stride API calls in Bash tool commands, routes to the correct hook section, and executes each uncommented command sequentially. Exits 2 on failure to block tool calls in PreToolUse context.

- **`hooks/hooks.json`** — Plugin hook configuration that activates automatically when the Stride plugin is enabled. No user settings changes needed.

- **Environment variable caching** — Task metadata (`$TASK_IDENTIFIER`, `$TASK_TITLE`, `$TASK_ID`, etc.) is extracted from the claim API response and cached for use by all subsequent hooks in the lifecycle. Cache is cleaned up after the `after_review` hook.

- **Structured JSON diagnostics** — On both success and failure, the hook script emits structured JSON with hook name, command sequence, exit codes, and stdout/stderr. On failure, includes `commands_completed`, `commands_remaining`, and the specific `failed_command` for precise diagnosis.

- **Hook-diagnostician update** — The `stride:hook-diagnostician` agent now accepts both structured JSON from Claude Code hooks and raw text from the legacy agent-executed flow, with command sequence context (PASSED/FAILED/SKIPPED) in its fix plans.

**Hook routing:**

| Claude Code Event | API Pattern | Stride Hook |
|---|---|---|
| PostToolUse (Bash) | `/api/tasks/claim` | `before_doing` |
| PreToolUse (Bash) | `/api/tasks/:id/complete` | `after_doing` (blocks on failure) |
| PostToolUse (Bash) | `/api/tasks/:id/complete` | `before_review` |
| PostToolUse (Bash) | `/api/tasks/:id/mark_reviewed` | `after_review` |

#### Stride Copilot Extension (GitHub Copilot)

Stride skills have been ported to GitHub Copilot's agent mode, distributed as a `.github/copilot-instructions.md` configuration with prompt files. This enables Copilot-powered agents to follow the full Stride workflow (claim → implement → complete) with proper hook execution and API field formats.

- **6 Prompt Files** — All six Stride workflow skills adapted for Copilot's prompt file system:
  - `stride-claiming-tasks` — Task discovery and claiming with `before_doing` hook execution
  - `stride-completing-tasks` — Dual-hook completion workflow (`after_doing` + `before_review`)
  - `stride-creating-tasks` — Task creation with validated field formats
  - `stride-creating-goals` — Goal and batch creation with correct `"goals"` root key
  - `stride-enriching-tasks` — 4-phase codebase exploration for task enrichment
  - `stride-subagent-workflow` — Decision matrix for exploration, planning, and review phases

- **Copilot instructions file** — `.github/copilot-instructions.md` bridge file with mandatory skill activation rules, workflow sequence, API authorization, and hook execution guidelines.

#### Stride Gemini Extension (Google Gemini CLI)

Stride skills and custom agents have been ported to Google Gemini CLI's extension format, distributed as a standalone repository installable via `gemini extensions install`. This brings full Stride workflow support — including custom agents for codebase exploration, code review, goal decomposition, and hook failure diagnosis — to Gemini CLI users.

- **6 Skills** — All six Stride workflow skills adapted for Gemini CLI conventions:
  - `stride-claiming-tasks` — Task discovery and claiming with `before_doing` hook execution
  - `stride-completing-tasks` — Dual-hook completion workflow (`after_doing` + `before_review`) with optional `review_report` field
  - `stride-creating-tasks` — Task creation with validated field formats
  - `stride-creating-goals` — Goal and batch creation with correct `"goals"` root key
  - `stride-enriching-tasks` — 4-phase codebase exploration for task enrichment
  - `stride-subagent-workflow` — Decision matrix for dispatching custom agents based on task complexity

- **4 Custom Agents** — Specialized Gemini CLI agents for task lifecycle support:
  - `task-explorer` — Reads key_files, finds related tests, searches for patterns before implementation
  - `task-reviewer` — Reviews changes against acceptance criteria and pitfalls; produces structured review reports
  - `task-decomposer` — Breaks goals and large tasks into dependency-ordered child tasks
  - `hook-diagnostician` — Parses hook failure output and returns prioritized fix plans

- **`GEMINI.md` bridge file** — Always-on context with skill activation rules, custom agent references, workflow sequence, API authorization, and tool name mapping table.

- **Extension repository** — Published at `cheezy/stride-gemini` with README, LICENSE (MIT), and CHANGELOG.

### Changed

- **Multi-agent instructions updated** — `docs/MULTI-AGENT-INSTRUCTIONS.md` updated with Google Gemini CLI extension installation instructions, 6 skills and 4 custom agents listing, and format-specific adaptation notes for the Gemini extension.

- **Getting started guide updated** — `docs/GETTING-STARTED-WITH-AI.md` updated with a new "Install the Stride Extension (Gemini CLI)" subsection including `gemini extensions install` command and verification instructions.

## [1.25.0] - 2026-03-17

### Added

#### Review Report Field for Task-Reviewer Agent Traceability

- **Review Report database field** - Added `review_report` text column to the tasks table via Ecto migration, enabling structured review findings from the task-reviewer agent to be persisted on task records.

- **Task schema and changeset** - Added `field :review_report, :string` to the Task schema near existing review fields (`review_notes`, `review_status`). Included in both the general changeset cast list in `task.ex` and the `complete_task` cast list in `agent_workflow.ex` as an optional field (not in `validate_required`).

- **API JSON serializer** - Added `review_report` to the task JSON response in `task_json.ex`, placed between `review_notes` and `reviewed_at` for consistent grouping with other review fields. The field is returned in all task API responses (`GET /api/tasks`, `GET /api/tasks/:id`, `GET /api/tasks/next`, `PATCH /api/tasks/:id/complete`, etc.).

- **Complete endpoint accepts review_report** - The `PATCH /api/tasks/:id/complete` endpoint now accepts an optional `review_report` parameter, allowing agents to submit structured review findings at task completion time. Backward compatible — existing completions without `review_report` continue to work.

- **Task detail UI display** - Added a conditional review report section to the task detail `ViewComponent`, rendered between the Review Status and Completion sections. Features:

## [1.24.0] - 2026-03-12

### Added

#### Human Task Field

- **Human Task database field** - Added `human_task` boolean column to the tasks table (default: `false`), allowing tasks to be explicitly marked as requiring human workers rather than AI agents.

- **Agent query filtering** - AI agent task discovery (`GET /api/tasks/next`) now automatically excludes tasks marked as `human_task: true`, ensuring agents only claim work appropriate for automated processing. Both `get_next_task` and `get_specific_task_for_claim` queries enforce this filter.

#### Stride Plugin (Claude Code Marketplace)

Stride's Claude Code skills have been extracted from the project's `.claude/skills/` directory into a standalone plugin distributed via the Claude Code marketplace (`cheezy/stride-marketplace`). This enables any project using Stride to install the skills with two commands instead of manually copying files.

- **6 Skills** — The plugin ships with six mandatory workflow skills:
  - `stride-claiming-tasks` — Task discovery and claiming with `before_doing` hook execution and `before_doing_result` capture
  - `stride-completing-tasks` — Dual-hook completion workflow (`after_doing` + `before_review`) with all required API fields
  - `stride-creating-tasks` — Comprehensive task creation with validated field formats (verification_steps as objects, key_files as objects, testing_strategy with arrays)
  - `stride-creating-goals` — Goal and batch creation with correct `"goals"` root key and dependency management
  - `stride-enriching-tasks` — 4-phase codebase exploration that transforms minimal task specs into full implementation-ready specifications
  - `stride-subagent-workflow` — Decision matrix for dispatching exploration, planning, review, and decomposition agents based on task complexity

- **4 Custom Agents** (Claude Code only) — Specialized subagents that handle focused tasks autonomously:
  - `stride:task-explorer` — Reads key_files, finds related tests, searches for patterns, returns structured codebase context before implementation
  - `stride:task-reviewer` — Reviews git diff against acceptance criteria, pitfalls, and patterns; categorizes issues as Critical/Important/Minor
  - `stride:task-decomposer` — Breaks goals and large tasks into dependency-ordered child tasks with full specifications
  - `stride:hook-diagnostician` — Parses hook failure output across 6 failure categories and returns a prioritized fix plan

- **Mandatory skill chain** — Skills enforce a strict invocation order: `claiming → subagent-workflow → [implementation] → completing`. Each skill documents the exact API fields and hook results required at that lifecycle point. Skipping a skill results in API rejections or hours of rework.

### Changed

- **Onboarding endpoint updated** — `GET /api/agent/onboarding` now reflects the current skill requirements: `identifier` field (not `task_id`) for claims, `output` field (not `stdout`/`stderr`) for hook results, and all required completion fields (`completion_summary`, `actual_complexity`, `actual_files_changed`, `after_doing_result`, `before_review_result`).

- **Multi-agent instruction files updated** — All 7 flat instruction files in `docs/multi-agent-instructions/` (SKILL.md, AGENTS.md, copilot-instructions.md, GEMINI.md, cursorrules.txt, windsurfrules.txt, continue-config.json) synced with the current skill definitions: blocking hooks, correct claim/complete request formats, and all required fields.

## [1.23.0] - 2026-02-25

### Added

- **Promote Goal to Ready** - Goals in the Backlog column that have child tasks also in the Backlog now display a right-pointing arrow icon next to the priority badge. Clicking the arrow moves the goal and all of its backlog children to the Ready column in a single action, with proper status updates and move history tracking.

## [1.22.0] - 2026-02-08

### Added

#### Lean Metrics Dashboard System

- **Comprehensive Metrics Dashboard** - AI-optimized boards now feature a complete lean metrics tracking system for measuring and optimizing workflow performance:
  - **Metrics Dashboard** (`/boards/:id/metrics`) - Centralized overview displaying all key performance indicators with real-time data
  - **Summary Cards** - Four metric categories with at-a-glance statistics (average, median, P90)
  - **Quick Navigation** - Jump to detailed views for each metric category
  - **Board Navigation** - Easy return to kanban board from metrics views

- **Throughput Metrics** - Track task completion velocity over time:
  - **Daily Completion Count** - Number of tasks completed each day
  - **Completion Trend Visualization** - Line chart showing throughput patterns
  - **Day-by-Day Breakdown** - Expandable list of completed tasks grouped by date
  - **Task Details** - View identifier, title, complexity, agent, and completion time
  - **Statistics** - Average, median, and 90th percentile throughput calculations
  - **Empty State Handling** - Informative message when no completions exist

- **Cycle Time Metrics** - Measure time from work start to completion:
  - **Doing → Done Duration** - Track how long tasks spend in active development
  - **Distribution Analysis** - Understand typical cycle time patterns
  - **Task-Level Details** - View claimed time, completed time, and total duration
  - **Agent Attribution** - See which agent worked on each task
  - **Statistics** - Average, median, and P90 cycle time in hours/days
  - **Grouped Display** - Tasks organized by completion date

- **Lead Time Metrics** - Track total time from creation to completion:
  - **Created → Done Duration** - Full lifecycle tracking from backlog to done
  - **End-to-End Visibility** - Understand complete workflow efficiency
  - **Task Timeline** - View creation time, completion time, and total duration
  - **Agent Tracking** - Identify which agent completed each task
  - **Statistics** - Average, median, and P90 lead time calculations
  - **Date Grouping** - Tasks organized by completion date

- **Wait Time Metrics** - Identify human bottlenecks in the workflow:
  - **Review Wait Time** - Time tasks spend waiting for human review after completion
  - **Backlog Wait Time** - Time tasks spend in backlog before being claimed
  - **Bottleneck Identification** - Pinpoint where tasks wait for human intervention
  - **Dual Wait Type Tracking** - Separate views for review delays vs backlog delays
  - **Task Details** - View timestamps, durations, and responsible agents
  - **Statistics** - Average, median, and P90 wait times for each category

- **Advanced Filtering System** - Flexible data analysis across all metrics:
  - **Time Range Filter** - Today, last 7 days, last 30 days, last 90 days, or all time
  - **Agent Filter** - Filter metrics by specific AI agent (e.g., "Claude Sonnet 4.5")
  - **Weekend Exclusion** - Toggle to exclude weekends from calculations
  - **Persistent Filters** - Filter selections maintained across metric views
  - **Agent Dropdown** - Auto-populated with agents who have completed or created tasks

#### PDF Export for Metrics

- **Print-Optimized PDF Export** - Export all metrics to professionally formatted PDF documents:
  - **Data Tables** - Structured tables with all task details and metrics
  - **Statistics Summary** - Summary statistics prominently displayed in reports
  - **Filter Preservation** - Applied filters reflected in exported data
  - **One-Click Export** - Simple export button on each metrics page

## [1.21.2] - 2026-02-04

### Added

#### GitHub Copilot, Cursor, Windsurf, Gemini, OpenCode, and Kimi Code CLI AI Assistant Support

- **Multi-Agent Integration Expansion** - Added comprehensive support for GitHub Copilot agent skills, Cursor agent skills, Windsurf agent skills, Gemini Code Assist skills, OpenCode, and Kimi Code CLI (k2.5):

  **GitHub Copilot (Claude Code Skills Compatible):**
  - **Uses Claude Code Skills**: GitHub Copilot now automatically discovers skills in `.claude/skills/` directories, eliminating the need for separate Copilot-specific content
  - **4 Stride Skills**: Reuses the same skills as Claude Code (stride-claiming-tasks, stride-completing-tasks, stride-creating-tasks, stride-creating-goals)
  - **On-Demand Loading**: Skills are loaded when invoked, reducing token usage compared to always-active instructions
  - **Automatic Discovery**: GitHub Copilot discovers skills in `.claude/skills/` directories
  - **Zero Duplication**: One set of skills works for Claude Code, GitHub Copilot, Cursor, Windsurf, Gemini, and OpenCode users
  - **Agent Skills Feature**: Leverages GitHub Copilot's new agent skills capability announced December 2024

  **Cursor (Claude Code Skills Compatible):**
  - **Uses Claude Code Skills**: Cursor now automatically discovers skills in `.claude/skills/` directories, eliminating the need for separate Cursor-specific content
  - **4 Stride Skills**: Reuses the same skills as Claude Code (stride-claiming-tasks, stride-completing-tasks, stride-creating-tasks, stride-creating-goals)
  - **On-Demand Loading**: Skills are loaded when invoked, reducing token usage compared to always-active instructions
  - **Automatic Discovery**: Cursor discovers skills in `.claude/skills/` (and `.cursor/skills/` or `.codex/skills/`) directories
  - **Zero Duplication**: One set of skills works for Claude Code, GitHub Copilot, Cursor, Windsurf, Gemini, and OpenCode users
  - **Agent Skills Feature**: Leverages Cursor's agent skills capability

  **Windsurf (Claude Code Skills Compatible):**
  - **Uses Claude Code Skills**: Windsurf now automatically discovers skills in `.windsurf/skills/` directories, eliminating the need for separate Windsurf-specific content
  - **4 Stride Skills**: Reuses the same skills as Claude Code (stride-claiming-tasks, stride-completing-tasks, stride-creating-tasks, stride-creating-goals)
  - **On-Demand Loading**: Skills are loaded when invoked, reducing token usage compared to always-active instructions
  - **Automatic Discovery**: Windsurf discovers skills in `.windsurf/skills/` directories
  - **Zero Duplication**: One set of skills works for Claude Code, GitHub Copilot, Cursor, Windsurf, Gemini, and OpenCode users
  - **Agent Skills Feature**: Leverages Windsurf's agent skills capability

  **Gemini Code Assist (Claude Code Skills Compatible):**
  - **Uses Claude Code Skills**: Gemini Code Assist now automatically discovers skills in `.gemini/skills/` directories, eliminating the need for separate Gemini-specific content
  - **4 Stride Skills**: Reuses the same skills as Claude Code (stride-claiming-tasks, stride-completing-tasks, stride-creating-tasks, stride-creating-goals)
  - **On-Demand Loading**: Skills are loaded when invoked, reducing token usage compared to always-active instructions
  - **Automatic Discovery**: Gemini discovers skills in `.gemini/skills/` directories with three-tier discovery (workspace, user, extension)
  - **Zero Duplication**: One set of skills works for Claude Code, GitHub Copilot, Cursor, Windsurf, Gemini, and OpenCode users
  - **Agent Skills Feature**: Leverages Gemini's agent skills capability following the Agent Skills standard

  **OpenCode (Claude Code Skills Compatible):**
  - **Uses Claude Code Skills**: OpenCode automatically discovers skills in `.claude/skills/` directories, eliminating the need for separate OpenCode-specific content
  - **4 Stride Skills**: Reuses the same skills as Claude Code (stride-claiming-tasks, stride-completing-tasks, stride-creating-tasks, stride-creating-goals)
  - **On-Demand Loading**: Skills are loaded when invoked, reducing token usage compared to always-active instructions
  - **Automatic Discovery**: OpenCode searches `.claude/skills/`, `.opencode/skills/`, and `~/.config/opencode/skills/` directories
  - **Zero Duplication**: One set of skills works for Claude Code, GitHub Copilot, Cursor, Windsurf, Gemini, and OpenCode users

  **Kimi Code CLI (k2.5):**
  - **AGENTS.md Instruction File**: Uses existing AGENTS.md file (~15KB, ~400 lines) with complete Stride integration guidelines
  - **Always-Active Loading**: Instructions are loaded automatically when Kimi starts
  - **Append-Mode Installation**: Can append Stride instructions to existing AGENTS.md content
  - **Project-Local**: Installed in project root `./AGENTS.md`

  - **Onboarding Endpoint Integration**: Updated GitHub Copilot, Cursor, and Windsurf formats, and added OpenCode and Kimi formats to `/api/agent/onboarding` multi_agent_instructions section with appropriate installation commands

**Supported AI Assistants (8 Total):**
1. **Claude Code** (Skills - `claude_code_skills` section)
2. **GitHub Copilot** (`.claude/skills/<skill-name>/SKILL.md` - uses Claude Code skills)
3. **Cursor** (`.claude/skills/<skill-name>/SKILL.md` - uses Claude Code skills)
4. **Windsurf** (`.windsurf/skills/<skill-name>/SKILL.md` - uses Claude Code skills)
5. **Gemini Code Assist** (`.gemini/skills/<skill-name>/SKILL.md` - uses Claude Code skills)
6. **OpenCode** (`.claude/skills/<skill-name>/SKILL.md` - uses Claude Code skills)
7. Continue.dev (`.continue/config.json`)
8. **Kimi Code CLI (k2.5)** (`AGENTS.md`)

*Note: Claude Code has its own dedicated `claude_code_skills` section in the onboarding endpoint. The `multi_agent_instructions` section provides 7 formats for the other assistants. Claude Code, GitHub Copilot, Cursor, Windsurf, Gemini, and OpenCode share the same skill-based system with on-demand loading. Continue.dev and Kimi use traditional always-active instruction files.*

## [1.21.1] - 2026-01-26

### Fixed

#### Automatic Task Status Synchronization

- **Task Status Now Syncs Automatically When Moving Between Columns** - Fixed data inconsistency issue where task status could be out of sync with column position:
  - **Ready/Backlog Columns**: Automatically sets `status: :open` and clears `completed_at`
  - **Doing/Review Columns**: Automatically sets `status: :in_progress` and clears `completed_at`
  - **Done Column**: Automatically sets `status: :completed` and sets `completed_at` timestamp
  - **Preserves Timestamps**: When task already has `completed_at` set, preserves the original timestamp
  - **Impact**: Eliminates the inconsistency where agents sometimes failed to update status when completing tasks, ensuring column position and status always match

## [1.21.0] - 2026-01-23

### Added

#### Read-Only Board Sharing

- **Public Board Sharing** - Board owners can now share boards publicly for read-only access:
  - **Read-Only Checkbox** - Added "Make board publicly readable" checkbox to board edit form
  - **Public Access** - Any signed-in user can view boards marked as read-only

## [1.20.0] - 2026-01-19

### Added

#### Google Gemini Code Assist Support

- **Multi-Agent Integration Expansion** - Added comprehensive support for Google Gemini Code Assist as the fifth supported AI coding assistant:
  - **GEMINI.md Instruction File**: Created Markdown-formatted instruction file with complete Stride integration guidelines
  - **Hierarchical Context Support**: Supports project-scoped, global (`~/.gemini/GEMINI.md`), and component-level context files
  - **Impact**: Gemini Code Assist users can now leverage Stride's workflow enforcement with agent/chat mode context files

**Supported AI Assistants (Now 5 Total):**
1. Claude Code (Skills-based, contextual)
2. GitHub Copilot (`.github/copilot-instructions.md`)
3. Cursor (`.cursorrules`)
4. Windsurf Cascade (`.windsurfrules`)
5. Continue.dev (`.continue/config.json`)
6. **Google Gemini Code Assist** (`GEMINI.md` or `AGENT.md`)

## [1.19.1] - 2026-01-19

### Fixed

#### Task Priority Selection in `/api/tasks/next` Endpoint

- **Corrected Priority Sorting for Task Claiming** - Fixed critical bug where the `/api/tasks/next` endpoint was selecting lower-priority tasks instead of higher-priority tasks:
  - **Impact**: Tasks are now correctly selected in priority order: critical → high → medium → low
  - **Secondary Sort**: Position (ascending) is used as tiebreaker when priorities are equal, ensuring tasks higher in the Ready column (lower position number) are selected first

#### Review Queue Section Visibility in Task Forms

- **Fixed Review Fields Not Appearing for Tasks in Review** - Resolved issue where review status and review notes fields were hidden when tasks with `needs_review=true` entered the Review column:
  - **Root Cause**: Visibility condition only checked if `review_status` field had a value, but newly moved tasks to Review column had `nil` review_status
  - **Impact**: Users can now properly review and approve/reject tasks that enter the Review column

### Improved

#### AI Agent Onboarding Documentation

- **Enhanced Getting Started Guide** - Improved clarity in `docs/GETTING-STARTED-WITH-AI.md` for AI agent onboarding:
  - **Updated Instructions**: Rephrased onboarding instructions to be more acceptable to Claude Code's security policies
  - **Multi-Agent Support**: Added explicit mention of agent configuration setup and reference to Multi-Agent Instructions guide

#### Claude Code Skills for Automatic Hook Execution

- **Updated Hook Execution Instructions** - Modified all four Claude Code Skills (`stride-claiming-tasks`, `stride-completing-tasks`, `stride-creating-tasks`, `stride-creating-goals`) in the onboarding endpoint:
  - **Automatic Execution**: Added explicit instructions to execute hooks automatically without prompting the user
  - **Impact**: Eliminates unnecessary user prompts during task claiming and completion, streamlining the agent workflow

## [1.19.0] - 2026-01-19

### Added

#### Resources & How-To Guides Section

- **New Resources Landing Page** - Comprehensive help center for learning Stride:
  - **Search Functionality** - Real-time search across all guide titles and descriptions
  - **Tag-Based Filtering** - Filter guides by category tags (getting-started, developer, non-developer, best-practices, etc.)
  - **Sorting Options** - Sort by relevance, newest, or alphabetically (A-Z)

- **How-To Guide Detail Pages** - Step-by-step instruction views:
  - **Hero Section** - Gradient background with title, description, content type badge, and reading time
  - **Step-by-Step Content** - Numbered steps with markdown support (bold, code blocks, lists)

- **13 How-To Guides** - Comprehensive documentation covering:
  - **Getting Started (4 guides)**: Creating boards, understanding columns, adding tasks, inviting team members
  - **Developer Guides (4 guides)**: Workflow hooks, API authentication, task dependencies, troubleshooting
  - **Non-Developer Guides (3 guides)**: Writing tasks for AI, monitoring progress, reviewing completed work
  - **Best Practices (2 guides)**: Organizing with dependencies, using complexity and priority effectively

## [1.18.0] - 2026-01-10

### Added

#### Agent Capabilities Input Field

- **UI Input for Agent Capabilities** - Added agent capabilities input field to API token creation form:

#### Dark Mode Enhancements

- **Improved Task Card Styling** - Enhanced dark mode appearance for task cards:

### Changed

#### Agent Capabilities Management

- **Token Creation Workflow** - Capabilities now entered during token creation instead of configuration file:

#### Claude Code Skills Enhancement

- **Automatic Workflow Progression** - Skills updated to enable continuous agent operation:

## [1.17.1] - 2026-01-09

### Added

#### Multi-Agent Instructions for Non-Claude Code AI Assistants

- **Four AI Assistant Formats** - Always-active code completion guidance distributed as downloadable files:
  - **GitHub Copilot** (`.github/copilot-instructions.md`) - Repository-scoped instructions optimized for 4000 token limit
  - **Cursor** (`.cursorrules`) - Project-scoped rules with expanded examples for 8000 token limit
  - **Windsurf Cascade** (`.windsurfrules`) - Hierarchical rules that cascade from parent directories
  - **Continue.dev** (`.continue/config.json`) - JSON configuration with custom context providers and slash commands

- **Onboarding Endpoint Enhancement** - `GET /api/agent/onboarding` now includes `multi_agent_instructions` section:
  - Download URLs for all four instruction formats
  - Platform-specific installation commands (Unix/Linux/macOS and Windows)
  - Token limit information for each format
  - Usage notes explaining complementary relationship with Claude Code Skills
  - Safe installation guidance (backup, append, manual merge options)

- **Documentation Directory** - All instruction files stored in `docs/multi-agent-instructions/`:
  - `copilot-instructions.md` (9KB) - Markdown format with code examples
  - `cursorrules.txt` (15KB) - Plain text with detailed patterns
  - `windsurfrules.txt` (15KB) - Plain text with cascading rules
  - `continue-config.json` (4KB) - JSON with custom commands and context providers

- **Core Content Coverage** - All formats include essential Stride integration guidance:
  - Hook execution mandate (all four hooks and their requirements)
  - Top 5 critical mistakes agents make
  - Essential task field requirements
  - Code patterns for claiming, completing, and creating tasks
  - Batch creation examples
  - Documentation links

### Changed

#### Onboarding Endpoint Optimization

- **Multi-Agent Instructions Architecture** - Complementary approach to Claude Code Skills:
  - **Claude Code Skills**: Contextual workflow enforcement (1000+ lines per skill, embedded content)
  - **Multi-Agent Instructions**: Always-active code completion (200-400 lines, downloadable files)

## [1.17.0] - 2026-01-08

### Added

#### Claude Code Skills for AI Agent Workflow Enforcement

- **Four Workflow Enforcement Skills** - Complete set of Claude Code skills distributed via the onboarding endpoint to enforce Stride workflow discipline:
  - **stride-claiming-tasks** - Enforces proper task claiming workflow with hook execution before claiming
  - **stride-completing-tasks** - Ensures both after_doing and before_review hooks are executed before marking tasks complete
  - **stride-creating-tasks** - Requires comprehensive task specifications to prevent 3+ hour exploration failures
  - **stride-creating-goals** - Enforces proper goal structure with nested tasks and correct batch format

- **Onboarding Endpoint Distribution** - Skills automatically provided through `GET /api/agent/onboarding`:
  - Complete skill content embedded in JSON response
  - Step-by-step installation instructions with exact commands
  - Usage guidance explaining when to invoke each skill
  - Automatic discovery by Claude Code when installed

## [1.16.0] - 2026-01-08

### Added

#### Task Archive System

- **Archive Functionality** - Tasks can now be archived and later restored or permanently deleted:
  - **Archive Tasks** - Archive button added to task card menus on board view
  - **Archived Tasks Page** - Dedicated page (`/boards/:id/archive`) to view all archived tasks for a board
  - **Unarchive Tasks** - Restore archived tasks back to their original column
  - **Permanent Delete** - Delete archived tasks permanently from the database
  - **Archive Navigation** - "Archived Tasks" link added to board header for easy access
  - **Empty State** - Friendly empty state when no archived tasks exist

## [1.15.0] - 2026-01-07

### Changed

#### ⚠️ BREAKING CHANGE: All Four Hooks Now Blocking with Mandatory API Validation

All hooks (`before_doing`, `after_doing`, `before_review`, `after_review`) are now **blocking** and require **mandatory validation** at the API level. Agents must execute hooks before calling endpoints and include execution results in their requests.

**What Changed:**

- **`before_review` hook**: Changed from non-blocking to **blocking** (60s timeout)
- **`after_review` hook**: Changed from non-blocking to **blocking** (60s timeout)
- **API validation enforced**: All endpoints now reject requests (422 error) if required hook results are missing or hooks failed

**Updated API Endpoints:**

1. **`PATCH /api/tasks/:id/complete`** - Now requires BOTH hook results:
   - **Required parameters**: `after_doing_result` AND `before_review_result`
   - **Execution order**: Execute `after_doing` hook FIRST, then `before_review` hook SECOND, then call endpoint
   - **Validation**: Both hooks must succeed (exit_code 0) or request is rejected
   - **Error response**: 422 if either hook result is missing or hook failed

2. **`PATCH /api/tasks/:id/mark_reviewed`** - Now requires hook result:
   - **Required parameter**: `after_review_result`
   - **Execution order**: Execute `after_review` hook FIRST, then call endpoint
   - **Validation**: Hook must succeed (exit_code 0) or request is rejected
   - **Error response**: 422 if hook result is missing or hook failed

**New Workflow (All Hooks Blocking):**

```
1. Execute before_doing hook (blocking, 60s) → Capture result
2. POST /api/tasks/claim WITH before_doing_result
3. [Do work]
4. Execute after_doing hook (blocking, 120s) → Capture result
5. Execute before_review hook (blocking, 60s) → Capture result
6. PATCH /api/tasks/:id/complete WITH after_doing_result AND before_review_result
7. IF needs_review=true: Wait for human approval
8. Execute after_review hook (blocking, 60s) → Capture result
9. PATCH /api/tasks/:id/mark_reviewed WITH after_review_result
```

**Migration Guide for Agents:**

**Before (v1.14.x):**
```bash
# Old: Execute after_doing only before /complete
mix test
curl -X PATCH .../complete -d '{"after_doing_result": {...}}'
# Execute before_review AFTER /complete (non-blocking)
gh pr create ...
```

**After (v1.15.0):**
```bash
# New: Execute BOTH hooks BEFORE /complete
START_1=$(date +%s%3N)
OUTPUT_1=$(timeout 120 bash -c 'mix test' 2>&1)
EXIT_1=$?
DURATION_1=$(($(date +%s%3N) - START_1))

START_2=$(date +%s%3N)
OUTPUT_2=$(timeout 60 bash -c 'gh pr create ...' 2>&1)
EXIT_2=$?
DURATION_2=$(($(date +%s%3N) - START_2))

# Only call /complete if BOTH hooks succeeded
if [ $EXIT_1 -eq 0 ] && [ $EXIT_2 -eq 0 ]; then
  curl -X PATCH .../complete \
    -d "{
      \"after_doing_result\": {\"exit_code\": $EXIT_1, \"output\": \"$OUTPUT_1\", \"duration_ms\": $DURATION_1},
      \"before_review_result\": {\"exit_code\": $EXIT_2, \"output\": \"$OUTPUT_2\", \"duration_ms\": $DURATION_2}
    }"
fi
```

**Why This Change:**

- **Quality Enforcement**: Prevents tasks from entering review with failing PR creation or missing documentation
- **Consistency**: All four hooks now have identical blocking behavior - simpler mental model
- **Early Validation**: Catches issues (failing tests, PR creation failures, deployment failures) before state transitions
- **Audit Trail**: Complete record of all hook execution results in the database

**Updated Documentation:**

- `docs/AI-WORKFLOW.md` - Updated workflow steps and hook execution order
- `docs/api/README.md` - Updated endpoint requirements and examples
- `docs/api/patch_tasks_id_complete.md` - Added `before_review_result` requirement
- `docs/api/patch_tasks_id_mark_reviewed.md` - Added `after_review_result` requirement
- `docs/REVIEW-WORKFLOW.md` - Updated review workflow with new hook execution order
- `docs/GETTING-STARTED-WITH-AI.md` - Updated hook descriptions and examples
- `docs/AGENT-HOOK-EXECUTION-GUIDE.md` - Updated execution patterns
- `docs/STRIDE-SKILLS-PLAN.md` - Updated completion process
- `lib/kanban_web/controllers/api/agent_json.ex` - Updated onboarding endpoint

## [1.14.1] - 2026-01-06

### Fixed

#### WIP Limit Calculation - Goals Exclusion

- **Goals No Longer Count Toward WIP Limits** - Work In Progress (WIP) limits now correctly exclude goal tasks and only count work and defect tasks:

#### Goal Positioning During Drag Operations

- **Fixed Goal Display Order in LiveView** - Goals now consistently appear above their child tasks during live drag-and-drop operations:

#### Dependency Blocking Status in Bulk Upload

- **Dependencies Now Properly Block Tasks in Bulk Upload** - Tasks with dependencies are now correctly marked as blocked when created via bulk upload API endpoint (POST /api/tasks/batch):

## [1.14.0] - 2026-01-05

### Added

#### API Enhancements - Agent Onboarding Endpoint

- **Comprehensive Agent Memory System** - The `/api/agent/onboarding` endpoint has been significantly enhanced to help AI agents remember how to work with Stride across sessions and platforms:

  - **`memory_strategy` section** - Platform-agnostic and platform-specific instructions for maintaining context across sessions:
  - **`session_initialization` section** - Step-by-step checklist for starting new sessions:
  - **`first_session_vs_returning` section** - Different workflows for experience levels:
  - **`common_mistakes_agents_make` section** - Learning from collective experience:
  - **`quick_reference_card` section** - Ultra-condensed essentials for experienced agents:
  - **`quick_reference_card` section** - Ultra-condensed

- **Enhanced Documentation**:
  - `docs/AGENT-MEMORY-SOLUTION.md` - Detailed explanation of the multi-layered memory strategy

#### Why This Matters

This release solves the "agent memory problem" - where AI agents would forget how to work with Stride between sessions. The enhanced onboarding endpoint provides a universal, platform-agnostic solution that works for any AI coding agent (Claude Code, Cursor, Windsurf, Aider, Cline, etc.) in any project using Stride.

### Changed

#### Goal Movement Behavior Enhancement

- **Improved Goal Auto-Positioning** - When a task triggers its parent goal to move to a new column, the goal now positions itself **directly above the task that caused the movement** (instead of above the earliest child in the target column):


## [1.13.2] - 2026-01-05

### Changed

#### UI Improvements - Conditional Field Visibility

- **Conditional Visibility for Status & Agent Tracking Section** - The "Status & Agent Tracking" section in task forms now intelligently shows/hides based on agent interaction:
  - **Fields in Status & Agent Tracking Section**:
    - **Status** - Task status (Open, In Progress, Completed, Blocked)
    - **Created By Agent** - Name of AI agent that created the task
    - **Completed By Agent** - Name of AI agent that completed the task
    - **Completion Summary** - Summary provided by agent upon completion

- **Conditional Visibility for Review Queue Section** - The "Review Queue" section in task forms now only appears when a task has a review status:
  - **Fields in Review Queue Section**:
    - **Review Status** - Pending, Approved, Changes Requested, or Rejected
    - **Review Notes** - Notes from the reviewer about the task

- **Conditional Visibility for Actual Metrics Section** - The "Actual Metrics" section in task forms now only appears when actual metrics data exists:
  - **Fields in Actual Metrics Section**:
    - **Actual Complexity** - Actual complexity level (Small, Medium, Large)
    - **Actual Files Changed** - Number of files actually modified
    - **Time Spent (minutes)** - Actual time spent on the task

### Added

#### Documentation

- **TASK-FORM-FIELD-VISIBILITY.md** - New comprehensive guide explaining task form field visibility:
  - Board-level field visibility settings and configurable fields
  - Always-visible fields vs. conditionally visible fields
  - Detailed explanation of conditional visibility for Status & Agent Tracking, Review Queue, and Actual Metrics
  - API behavior vs. UI form behavior
  - Best practices for board owners, AI agents, and human users
  - Examples and scenarios demonstrating visibility logic

## [1.13.1] - 2026-01-04

### Fixed

#### Drag and Drop Improvements

- **Smoother Animation** - Enhanced drag and drop feel with improved visual feedback:
- **More Precise Positioning** - Improved accuracy when dropping tasks:
- **Better Scroll Behavior** - Enhanced dragging near column edges:
- **Prevented Premature DOM Updates** - Fixed jarring updates during drag operations:
- **Enhanced Touch Support** - Better mobile drag experience:
- **Position Index Bug Fix** - Resolved issue where tasks would return to wrong position:

## [1.13.0] - 2026-01-01

### Added

#### Enhanced New User Experience

- **Automatic Login After Registration** - New users are now automatically logged in after creating their account:
  - Eliminates the redundant step of requiring users to log in immediately after registration
  - Improved onboarding flow reduces friction for new users

- **AI Optimized Board Quick Start** - Added prominent call-to-action for new users without boards:
  - Displays helpful message: "You don't have any boards yet. Create your first board to get started!"
  - Large, centered "Create AI Optimized Board" button with orange gradient styling

### Changed

#### UI/UX Improvements

- **Enhanced Task Review Checkbox Visibility** - Made the "Needs Review" checkbox more obvious in task forms:
  - Changed from subtle gray label to prominent blue gradient styling
  - Added blue checkmark icon when enabled for better visual feedback
  - Increased text size and weight for better readability
  - Improved accessibility with clearer visual distinction

## [1.12.0] - 2025-12-29

### Added

#### Agent Onboarding Endpoint

- **GET /api/agent/onboarding** - Comprehensive onboarding endpoint for AI agents starting work with Stride:
  - **Critical first steps** - Immediate guidance on creating `.stride_auth.md` and `.stride.md` configuration files
  - **File templates** - Complete templates for both configuration files included in response
  - **Workflow overview** - Clear explanation of the Ready → Doing → Review → Done workflow
  - **Hook execution guide** - Complete documentation of all four hook points with environment variables
  - **API reference** - Full endpoint listing with categorization (discovery, management, creation)
  - **Documentation links** - Direct URLs to all agent-facing documentation guides
  - **Quick start guide** - Step-by-step instructions for getting started immediately
  - Returns all information needed for an agent to begin working without external documentation lookup

- **Comprehensive Agent Documentation** - Created complete documentation set for AI agents:
  - `AUTHENTICATION.md` - Bearer token authentication with `.stride_auth.md` format
  - `AGENT-CAPABILITIES.md` - Capability matching system with 12 standard capabilities
  - `AGENT-HOOK-EXECUTION-GUIDE.md` - Client-side hook execution with complete examples
  - `TASK-WRITING-GUIDE.md` - Task creation guide with structured JSON format rationale
  - `REVIEW-WORKFLOW.md` - Review workflow patterns and continuous work loop
  - `ESTIMATION-FEEDBACK.md` - Providing estimation feedback on task completion
  - `UNCLAIM-TASKS.md` - When and how to release tasks agents can't complete
  - `AI-WORKFLOW.md` - Complete agent workflow from authentication to task completion

### Changed

#### Homepage Redesign

- **Human-AI Collaboration Focus** - Completely redesigned the homepage to showcase Stride as a Human-AI collaboration platform:
  - **Hero section** - Updated badge to "Human-AI Collaboration Platform" and headline to emphasize AI agents working alongside humans
  - **Value proposition** - Rewritten to highlight workflow hooks, task delegation to AI, and human review control
  - **Feature cards** - Replaced generic kanban features with collaboration-focused features:
    - **AI Agent Integration** - REST API with capability matching and workflow hooks
    - **Automated Task Claiming** - Atomic claiming with optimistic locking and dependency handling
    - **Human Review Workflow** - Optional human review and approval process
    - **Client-Side Workflow Hooks** - Custom code execution at four key workflow moments

#### About Page Enhancement

- **Human-AI Collaboration Platform Section** - Added new section explaining Stride's collaborative features:
  - **Overview** - Describes how AI agents and humans work together through REST API and review workflows
  - **Five key features** - Capability matching, atomic task claiming, client-side hooks, human review, and API documentation
  - **Use case description** - Explains how teams delegate repetitive tasks to AI while humans focus on architecture and review

## [1.11.0] - 2025-12-28

### Added

#### Workflow Hooks System for AI Agent Integration

- **Client-Side Hook Execution Architecture** - Introduced a flexible hook system that enables AI agents to execute custom workflows at key points in the task lifecycle:
  - **Server provides hook metadata** - Server does NOT execute hooks; instead returns hook metadata (name, environment variables, timeout, blocking status) to the agent
  - **Agent executes locally** - Agents read `.stride.md` configuration file from their project root and execute hook commands on their local machine
  - **Language-agnostic** - Works with any programming language or environment (Elixir, Java, Python, etc.) since hooks run on agent's machine
  - **Four fixed hook points**:
    - `before_doing` - Executes before task is moved to Doing (blocking, 60s timeout)
    - `after_doing` - Executes after task completes to Review (blocking, 120s timeout)
    - `before_review` - Executes when task enters Review column (non-blocking, 60s timeout)
    - `after_review` - Executes after review approval/rejection (non-blocking, 60s timeout)

- **Hook Metadata System** - New `Kanban.Hooks` context provides hook information to agents:
  - **`get_hook_info/4`** - Returns hook metadata for a specific task and hook point
  - **`list_hooks/0`** - Returns all available hook configurations
  - **Environment variables** - Rich environment context provided for each hook:
    - Task metadata: `TASK_ID`, `TASK_IDENTIFIER`, `TASK_TITLE`, `TASK_DESCRIPTION`, `TASK_COMPLEXITY`, `TASK_PRIORITY`, `TASK_STATUS`, `TASK_NEEDS_REVIEW`
    - Board context: `BOARD_ID`, `BOARD_NAME`, `COLUMN_ID`, `COLUMN_NAME`
    - Agent context: `AGENT_NAME`, `HOOK_NAME`
  - **Timeout configuration** - Each hook has a configured timeout for safe execution
  - **Blocking behavior** - Hooks can be blocking (prevent action on failure) or non-blocking (log errors but continue)

- **API Integration** - Hook metadata returned in API responses:
  - **POST /api/tasks/claim** - Returns `before_doing` hook metadata along with claimed task
  - **PATCH /api/tasks/:id/complete** - Returns array of hook metadata: `[after_doing, before_review, after_review?]`
  - **PATCH /api/tasks/:id/mark_reviewed** - Returns `after_review` hook metadata
  - **Hook execution sequence** - Agents receive hooks in correct execution order for their workflow
  - **Conditional hook inclusion** - `after_review` hook included in complete response only when `needs_review=false`

- **Automatic Task Completion for No-Review Tasks** - Enhanced `complete_task/4` to handle tasks that don't require review:
  - When `needs_review=false`, task automatically moves from Review to Done after hook execution
  - Sets `status` to `:completed` and `completed_at` timestamp
  - Moves parent goal to Done column as well
  - Unblocks dependent tasks
  - Returns all three hooks (`after_doing`, `before_review`, `after_review`) for agent execution
  - Ensures proper workflow even when human review is skipped

## [1.10.1] - 2025-12-28

### Added

#### Bulk Task Creation with Nested Goals

- **POST /api/tasks with nested tasks** - Create a goal with multiple child tasks in a single atomic API call:
  - **Atomic transactions** - Uses `Ecto.Multi` to ensure all-or-nothing semantics (if any task fails, entire operation rolls back)
  - **Automatic parent_id assignment** - Child tasks automatically linked to parent goal
  - **Automatic identifier generation** - Goals get G prefix (G1, G2, etc.), tasks get W/D prefix based on type
  - **Position management** - Goal positioned first, child tasks positioned sequentially after
  - **Task history tracking** - Creation history entries created for goal and all child tasks
  - **PubSub broadcasting** - Real-time updates broadcast for goal and all children
  - **Telemetry events** - `[:kanban, :goal, :created_with_tasks]` event emitted with goal and task counts
  - **WIP limit enforcement** - Respects column WIP limits before creating goal
  - **Full field support** - Preserves all AI-optimized fields (complexity, verification_steps, key_files, etc.)
  - **Response format** - Returns `{goal: ..., child_tasks: [...]}` with complete task data

- **Request Format**:
  ```json
  POST /api/tasks
  {
    "title": "Implement search feature",
    "tasks": [
      {"title": "Add search schema", "type": "work", "complexity": "small"},
      {"title": "Build search UI", "type": "work", "complexity": "medium"},
      {"title": "Fix search bug", "type": "defect", "complexity": "small"}
    ]
  }
  ```

#### Automatic Goal Deletion

- **Smart goal cleanup** - Goals are automatically deleted when all their child tasks are removed:
  - **Cascade deletion** - When the last child task of a goal is deleted, the parent goal is automatically deleted as well
  - **Real-time updates** - Goal deletion broadcasts via PubSub for immediate UI updates
  - **Prevents orphaned goals** - Ensures goals without children don't remain on the board
  - **Proper reordering** - Tasks are reordered after goal deletion to maintain proper positioning

## [1.10.0] - 2025-12-28

### Added

#### Goal → Task Hierarchy System

- **2-Level Task Hierarchy** - Introduced goal-based task organization:
  - **Goals (G prefix)** - Large initiatives (25+ hours) that contain multiple related tasks
  - **Tasks (W/D prefix)** - Individual work items that can belong to a goal via `parent_id` field
  - Standalone tasks (no parent) remain fully supported

- **Goal Card UI** - Compact, visually distinct cards for goals:
  - **Yellow gradient styling** - `from-yellow-50 to-yellow-100` background with `border-yellow-300/60`
  - **Compact dimensions** - `min-h-[45px]` height with `p-1.5` padding (vs `p-3` for regular tasks)
  - **Reduced spacing** - `mt-1` between title and progress bar, `mt-1.5` between progress bar and badges
  - **Three-line layout**:
    - Line 1: Goal title (text-sm, leading-snug)
    - Line 2: Progress bar showing completion (e.g., "6/11")
    - Line 3: Badge row (G badge, priority, identifier)
  - **Non-draggable** - No drag handle displayed (goals move automatically)
  - **Type badge** - Yellow "G" badge with gradient background matching card style

- **Automatic Goal Movement** - Goals reposition based on child task status:
  - **Smart column detection** - When ALL child tasks are in same column, goal moves to that column
  - **Before-child positioning** - Goal positions BEFORE first child in target column
  - **Done column special handling** - Goal positions at END when all children complete
  - **Real-time updates** - Movement triggers immediately when last child task moves
  - **Position shifting** - Other tasks shift to maintain proper ordering

- **Goal Progress Tracking** - Real-time progress calculation and display:
  - **Progress bar** - Green gradient bar (`from-green-500 to-emerald-500`) on yellow background
  - **Completion count** - Shows "completed/total" (e.g., "6/11") next to progress bar
  - **Percentage calculation** - Computed via `calculate_goal_progress/1` helper
  - **PubSub updates** - Progress updates broadcast in real-time as child tasks complete
  - **Status tracking** - Counts completed vs total children for accurate progress

- **Parent Goal Selection** - Tasks can be assigned to goals during creation/edit:
  - **Goal dropdown** - New "Parent Goal" field in task form
  - **Goal options** - Shows all goals in format "G1 - Goal Title"
  - **Filtered by board** - Only shows goals from current board
  - **Self-exclusion** - Goals cannot be their own parent (prevents circular references)
  - **Ordered display** - Goals sorted by identifier (G1, G2, G3, etc.)

#### Hierarchical Task Tree API Endpoint

- **GET /api/tasks/:id/tree** - Returns nested JSON structure showing task hierarchy:
  - **For goals**: Returns goal data + array of child tasks + progress counts
  - **For tasks**: Returns just the task data (no children)
  - **Full field support** - Includes all rich task fields (complexity, dependencies, etc.)
  - **Progress statistics** - Includes total children and completed count for goals
  - **Ordered children** - Child tasks ordered by position ascending
  - **Scope enforcement** - Respects tasks:read scope, returns 401/404 appropriately
  - **Supports identifiers** - Accepts both numeric IDs and identifiers (e.g., "G1", "W14")

## [1.9.0] - 2025-12-27

### Added

#### Intelligent Review Workflow with mark_reviewed Endpoint

- **Smart Review Processing** - New `mark_reviewed` endpoint that intelligently routes tasks based on review status:
  - **PATCH /api/tasks/:id/mark_reviewed** - Process reviewed tasks with automatic routing
  - If `review_status == "approved"`: Moves task from Review to Done column, sets status to `:completed`
  - If `review_status in ["changes_requested", "rejected"]`: Moves task back to Doing column, keeps status as `:in_progress`
  - Returns 422 error if task not in Review column or review_status not set
  - Supports both numeric IDs and human-readable identifiers (e.g., "W14")

- **Enhanced Review Workflow** - Improved human-AI collaboration on task review:
  - Human reviews task in Review column and sets `review_status` field
  - Human adds `review_notes` to guide AI on required changes
  - Human notifies AI that review is complete
  - AI calls `/mark_reviewed` to automatically route task based on review outcome
  - Eliminates need for polling - explicit notification-based workflow
  - Agent can read `review_notes` to understand what needs to be fixed

- **Telemetry and Observability** - Comprehensive tracking of review outcomes:
  - Emits `[:kanban, :task, :completed]` when task approved and moved to Done
  - Emits `[:kanban, :task, :returned_to_doing]` when task needs changes
  - Tracks review status in telemetry metadata
  - Logs reviewer information with `reviewed_by_id` field

- **Backwards Compatibility** - Preserved existing endpoints:
  - `mark_done` endpoint still available but marked as deprecated
  - Both endpoints coexist for gradual migration
  - New workflow recommended for all new integrations

#### AI Agent Metadata Tracking

- **Agent Tracking on Task Creation** - Tasks created via API now track the AI agent model:
  - Added `created_by_agent` field to store agent information in format `"ai_agent:model_name"`
  - Automatically populated when API token has `agent_model` configured
  - Visible indicator (purple CPU chip icon) on task cards for AI-created tasks
  - Helps track which tasks were created by AI agents vs. human users

- **Agent Tracking on Task Completion** - Tasks completed via API now track the AI agent model:
  - Added `completed_by_agent` field to store agent information in format `"ai_agent:model_name"`
  - Automatically populated when API token has `agent_model` configured during task completion
  - Provides audit trail of which AI agent completed specific tasks

- **UI Enhancements** - Visual indicators for AI-created tasks:
  - Purple gradient CPU chip icon displayed on task cards
  - Hover tooltip shows full agent identifier

- **API Token Schema Updates** - Enhanced API token model to support agent metadata:
  - `agent_model` field stores the model identifier (e.g., "claude-sonnet-4")
  - Used by `maybe_add_created_by_agent/2` and `maybe_add_completed_by_agent/2` helpers
  - Only adds metadata when `agent_model` is present on the token

## [1.8.0] - 2025-12-26

### Added

#### Task Dependencies and Blocking Logic

- **Dependency Graph System** - Tasks can now have dependencies on other tasks with full validation:
  - Tasks can specify dependencies using task identifiers (e.g., "W14", "W15")
  - Circular dependency detection prevents invalid dependency relationships
  - Automatic task status management based on dependency completion
  - Visual blocked indicator on task cards when dependencies are incomplete

- **Automatic Blocking/Unblocking** - Task status automatically updates based on dependencies:
  - When a task has incomplete dependencies, status changes to `:blocked`
  - When all dependencies are completed, task automatically unblocks
  - Blocking status checked on task creation, update, and dependency completion
  - Dependent tasks automatically unblocked when a task is marked done

- **Dependency API Endpoints** - New endpoints for querying task relationships:
  - **GET /api/tasks/:id/dependencies** - Returns full dependency tree for a task
  - **GET /api/tasks/:id/dependents** - Returns all tasks that depend on this task
  - Supports both numeric IDs and human-readable identifiers
  - Recursive dependency tree structure with nested dependencies

- **Validation and Safety** - Comprehensive validation to ensure data integrity:
  - Circular dependency detection using depth-first search with visited tracking
  - Prevention of task deletion when other tasks depend on it
  - Prevention of self-dependencies
  - PostgreSQL array operations for efficient dependency queries

- **UI Enhancements** - Visual indicators for blocked tasks:
  - Blocked icon displayed in upper right of task cards
  - Clear visual distinction for tasks that cannot be started
  - Real-time updates when blocking status changes

### Fixed

- **Review Status Update** - Fixed issue preventing review status updates on tasks:
  - Added automatic population of `reviewed_at` and `reviewed_by_id` when review status changes
  - Added missing `handle_info` handler for `:task_reviewed` PubSub events
  - Form component now properly receives user context for review metadata

## [1.7.0] - 2025-12-26

### Added

#### Task Completion API Endpoint

- **Task Completion Workflow** - AI agents can now complete tasks and move them to Review column:
  - **PATCH /api/tasks/:id/complete** - Complete a task by moving it from Doing to Review column with completion summary
  - Supports both numeric IDs and human-readable identifiers (e.g., "W16") for task completion
  - Status remains "in_progress" (final completion to Done column handled by separate endpoint)
  - Stores detailed completion metadata including:
    - `completion_summary` - JSON string with comprehensive completion details (files changed, verification results, implementation notes)
    - `actual_complexity` - Actual complexity experienced (small, medium, large)
    - `actual_files_changed` - String count of files modified during implementation
    - `time_spent_minutes` - Integer minutes spent on the task
    - `completed_by_id` - User ID of the completer

- **Completion Summary Structure** - Supports rich completion data in JSON format:
  - `files_changed` - Array of file paths and what changed in each
  - `tests_added` - Array of test files created
  - `verification_results` - Commands run, status (passed/failed), and output
  - `implementation_notes` - Deviations, discoveries, and edge cases encountered
  - `estimation_feedback` - Comparison of estimated vs actual complexity, files, and time
  - `telemetry_added` - Array of telemetry events added
  - `follow_up_tasks` - Array of follow-up work identified
  - `known_limitations` - Array of limitations or constraints

#### Task Mark Done API Endpoint

- **Final Task Completion** - AI agents can now mark reviewed tasks as done and move them to Done column:
  - **PATCH /api/tasks/:id/mark_done** - Mark a task as done by moving it from Review to Done column
  - Supports both numeric IDs and human-readable identifiers (e.g., "W24") for marking done
  - Sets `status` to `:completed` and `completed_at` timestamp automatically
  - Only tasks in Review column can be marked as done (validation enforced)
  - Final step in the task workflow after review is complete
  - Broadcasts `{:task_completed, task}` PubSub event for real-time UI updates
  - Emits telemetry events: `[:kanban, :task, :completed]` and `[:kanban, :api, :task_marked_done]`
  - Returns 422 error if task is not in Review column
  - Returns 403 error if task belongs to different board

## [1.6.0] - 2025-12-25

### Added

#### Task Claiming API Endpoints

- **Intelligent Task Discovery & Claiming** - AI agents can now discover and claim tasks with advanced filtering:
  - **GET /api/tasks/next** - Retrieve the next available task from the Ready column matching agent capabilities
  - **POST /api/tasks/claim** - Atomically claim the next available task and move it to Doing column
  - **POST /api/tasks/:id/unclaim** - Release a claimed task back to Ready column with optional reason
  - Supports both numeric IDs and human-readable identifiers (e.g., "W14") for task unclaiming
  - Race condition prevention through atomic PostgreSQL operations ensuring tasks are never double-claimed

- **Capability-Based Task Filtering**:
  - Agents only see tasks matching their declared capabilities via `agent_capabilities` array on API tokens
  - Tasks can specify `required_capabilities` to restrict which agents can work on them
  - PostgreSQL array containment operations ensure efficient capability matching
  - Agents without specific capabilities see all tasks without requirements

- **Dependency-Aware Task Selection**:
  - Automatically skips tasks with incomplete dependencies
  - Uses PostgreSQL subqueries to verify all dependencies are completed before returning tasks
  - Ensures agents always receive tasks that are truly ready to be worked on
  - Prevents blocked tasks from being claimed

- **Key File Conflict Detection**:
  - Prevents concurrent work on the same files by different agents
  - Tasks with overlapping `key_files` are automatically excluded from next/claim operations
  - JSONB operations efficiently compare file paths across in-progress tasks
  - Reduces merge conflicts and ensures safe parallel work

- **Automatic Task State Management**:
  - Tasks claimed via `/api/tasks/claim` are automatically moved to Doing column
  - Sets `claimed_at`, `claim_expires_at` (24 hours), `assigned_to_id`, and `status` fields
  - Calculates correct position in Doing column to maintain sort order
  - Unclaimed tasks return to Ready column with all claim metadata cleared

- **Enhanced Telemetry**:
  - New telemetry events: `[:kanban, :api, :next_task_fetched]`, `[:kanban, :api, :task_claimed]`, `[:kanban, :api, :task_unclaimed]`
  - Tracks task priority, API token usage, and unclaim reasons
  - Provides insights into agent behavior and task workflow efficiency

## [1.5.0] - 2025-12-24

### Added

#### Task CRU API Endpoints

- **RESTful JSON API for Tasks** - AI agents can now programmatically create, read, and update tasks:
  - **POST /api/tasks** - Create tasks with all fields including nested associations (key_files, verification_steps)
  - **GET /api/tasks** - List all tasks for the authenticated board with optional column filtering
  - **GET /api/tasks/:id** - Retrieve a single task with all associations preloaded (supports both database IDs and human-readable identifiers like "W14")
  - **PATCH /api/tasks/:id** - Update task fields including nested associations (supports both database IDs and identifiers)
  - Board-scoped access control - tokens can only access tasks from their associated board
  - Automatic default column selection (Backlog > Ready > first column) when column_id not specified
  - Full field support for all 60+ task fields including metadata, observability, and AI context fields
  - Proper HTTP status codes (201 for create, 200 for update, 422 for validation errors, 403 for forbidden, 401 for unauthorized)
  - **Flexible Task Identification** - API endpoints accept both numeric database IDs (e.g., "73") and human-readable identifiers (e.g., "W14") for improved developer experience

- **Real-Time Integration**:
  - All API mutations automatically broadcast via Phoenix PubSub
  - LiveView clients receive instant updates when tasks are created or modified via API
  - Seamless integration between UI and API workflows

- **Telemetry & Observability**:
  - Emits telemetry events for all API operations (`[:kanban, :api, :task_created]`, `[:kanban, :api, :task_updated]`, `[:kanban, :api, :task_listed]`)
  - Tracks API usage including board_id, user_id, request path, and HTTP method
  - Provides metrics for monitoring API performance and usage patterns

## [1.4.0] - 2025-12-24

### Added

#### API Token Authentication for AI Agents

- **Bearer Token Authentication** - Enable AI agents and automation tools to interact with your boards programmatically:
  - Generate API tokens for AI Optimized Boards from the board's API Tokens page
  - Simple Bearer token authentication via HTTP headers
  - Each token is scoped to a specific board for security
  - One-time token display after creation with easy copy-to-clipboard functionality
  - Token name and optional metadata tracking (AI model, version, purpose)

- **Secure Token Management**:
  - Tokens are cryptographically hashed (SHA-256) before storage
  - Never stored in plaintext - shown only once at creation
  - Easy token revocation without affecting your login session
  - Usage tracking shows when each token was last used
  - Create multiple tokens for different AI agents or purposes

- **AI Optimized Board Integration**:
  - API Tokens feature available exclusively for AI Optimized Boards
  - Provides AI agents with programmatic access to the standardized 5-column workflow
  - Perfect for Claude Code, MCP servers, and other automation tools
  - Works with any HTTP client or programming language

### Changed

- API Tokens button now only appears on AI Optimized Boards

## [1.3.0] - 2025-12-23

### Added

#### AI Context Fields for Enhanced Task Intelligence

- **Three New Task Fields** - Added specialized fields to capture AI-relevant context for task execution:

  - **Security Considerations** (`security_considerations`):
    - Array field for documenting security-related requirements and notes
    - Examples: token hashing requirements, validation rules, security headers
    - Purple background color in UI for high visibility
    - Dynamic add/remove interface in task forms
    - Defaults to empty array when not provided

  - **Testing Strategy** (`testing_strategy`):
    - Map field with three standardized categories: `unit_tests`, `integration_tests`, `manual_tests`
    - Each category contains an array of test descriptions
    - Cyan background color in UI to distinguish from security considerations
    - Dynamic add/remove interface with category-specific sections
    - Defaults to empty map when not provided

  - **Integration Points** (`integration_points`):
    - Map field with four standardized categories:
      - `telemetry_events`: Phoenix telemetry events to emit
      - `pubsub_broadcasts`: PubSub topics to broadcast to
      - `phoenix_channels`: Phoenix channels to update
      - `external_apis`: External API integrations
    - Each category contains an array of integration descriptions
    - Indigo background color in UI to distinguish from other AI fields
    - Dynamic add/remove interface with category-specific sections
    - Defaults to empty map when not provided

## [1.2.0] - 2025-12-22

### Added

#### AI Optimized Boards

- **New Board Type** - Introduced AI Optimized Boards with predefined, immutable structure:
  - Automatically creates 5 standard columns: Backlog, Ready, Doing, Review, Done
  - Columns are locked and cannot be added, edited, deleted, or reordered
  - Designed for AI-driven workflows with consistent, predictable structure
  - Board owners retain full control over tasks, but column structure is fixed
  - Clear visual distinction from regular boards throughout the interface

## [1.1.0] - 2025-12-22

### Added

#### Rich Task Metadata System

- **Extended Task Schema** - Added 18+ new fields to support AI-optimized task management:
  - **Planning & Context**: complexity (small/medium/large), estimated_files, why, what, where_context
  - **Implementation Guidance**: patterns_to_follow, database_changes, validation_rules, required_capabilities
  - **Observability**: telemetry_event, metrics_to_track, logging_requirements
  - **Error Handling**: error_user_message, error_on_failure
  - **Collections**: key_files (JSONB), verification_steps (JSONB), technology_requirements (JSONB), pitfalls (JSONB), out_of_scope (JSONB)
  - **Metadata Tracking**: created_by, creator_name, completed_at, completed_by, completer_name, completion_summary
  - **Assignment Tracking**: claimed_at, claimed_by, claimer_name
  - **Review System**: needs_review (boolean), review_status (pending/approved/changes_requested), review_notes
  - **Dependencies**: dependencies (JSONB array) to track task relationships

#### Board-Level Field Visibility System

- **Field Visibility Toggles** - Board owners can control which task fields are visible to all users:
  - 12 toggleable fields: acceptance_criteria, complexity, context, key_files, verification_steps, technical_notes, observability, error_handling, technology_requirements, pitfalls, out_of_scope, required_capabilities
  - Stored in boards table as JSONB (field_visibility column)
  - Real-time PubSub broadcasts synchronize visibility changes across all connected clients
  - Owner-only access control - only board owners can modify field visibility settings
  - Default visibility: acceptance_criteria shown, all others hidden
  - Settings persist in database and apply to all users viewing the board

#### Enhanced Task Forms

- **Comprehensive Task Creation/Edit Form** - Support for all rich task fields with dynamic sections:
  - Dynamic key files editor with add/remove functionality
  - Dynamic verification steps editor with add/remove functionality
  - Embedded schema support for structured JSONB data
  - Validation for all new fields with proper error handling
  - Field visibility awareness - form fields show/hide based on board settings
  - Reduced code complexity (Credo compliant) through helper function extraction

#### Task Detail View Enhancements

- **Rich Task Display** - All 18 TASK.md categories displayed in organized, scannable format:
  - Planning context (Why/What/Where)
  - Implementation guidance section
  - Key files to read (with file paths and descriptions)
  - Verification steps checklist
  - Observability requirements
  - Error handling guidelines
  - Technology requirements
  - Known pitfalls
  - Out of scope clarifications
  - Dependencies visualization
  - Review status indicators
  - Assignment and completion tracking

### Technical Improvements

- **Real-Time Collaboration**:
  - PubSub broadcasts for field visibility changes
  - Instant synchronization of board settings across all connected clients

### Developer Experience

- **AI-Optimized Task Structure** - Tasks now contain comprehensive information for AI agents to:
  - Understand context and rationale (why/what/where)
  - Follow project patterns and conventions
  - Locate relevant code files
  - Verify implementation success
  - Handle errors appropriately
  - Track dependencies and review status

- **Flexible Board Configuration** - Teams can customize their workflow by:
  - Showing only relevant fields for their process
  - Reducing information overload on task cards
  - Maintaining consistent views across all team members
  - Adjusting visibility as workflow needs evolve

## [1.0.1] - 2025-12-21

### Fixed

- Updated all UI components to use theme-aware daisyUI color tokens for proper dark mode support
- Replaced hardcoded Tailwind gray colors with daisyUI semantic colors (base-100, base-200, base-300, base-content)
- Fixed text visibility issues in dark mode across all pages including:
  - Board list, show, and form views
  - Task view and form components
  - Column form component
  - Home, About, Changelog, and Tango pages
  - Authentication pages
  - Error pages (404, 500)
- Updated test expectations to match new dark mode compatible CSS classes
- All components now properly adapt to both light and dark themes using OKLCH color space

## [1.0.0] - 2025-12-15

### Core Features

#### User Authentication & Management

- User registration with email and password
- Secure user login and logout with session management
- Password hashing and security using bcrypt
- Protected routes requiring authentication
- User profiles with customizable display names
- Multi-language support with language switcher (English and French)

#### Board Management

- Create, view, edit, and delete kanban boards
- Each board has a name and description
- Board-level access control with three permission levels:
  - **Owner**: Full control over board, columns, and tasks
  - **Modify**: Can edit and move tasks, but cannot modify board structure
  - **Read-only**: Can only view the board
- Share boards with other users with granular permissions
- Beautiful board cards with responsive design
- Board listing with quick access to all user boards

#### Column Management

- Create, edit, and delete columns within boards
- Drag-and-drop column reordering
- Configurable Work-In-Progress (WIP) limits per column:
  - Set to 0 for unlimited tasks
  - Set to positive integer to enforce maximum tasks
  - Visual indicators when approaching or exceeding WIP limits
  - Prevents task creation/movement when limit is reached
- Visual task count display (e.g., "3/5" when limit is 5)
- Column deletion with cascade (removes all tasks in column)

#### Task Management

- Create, edit, and delete tasks within columns
- Rich task properties:
  - **Title**: Required task name
  - **Description**: Optional detailed description
  - **Acceptance Criteria**: Optional criteria for task completion
  - **Type**: Work or Defect
  - **Priority**: Low, Medium, High, or Critical
  - **Assigned To**: Assign tasks to specific users
  - **Identifier**: Auto-generated unique identifier (e.g., W1, W2, D1)
- Drag-and-drop task movement:
  - Move tasks within the same column (reorder)
  - Move tasks between columns
  - Respects WIP limits when moving
  - Visual feedback during drag operations
- Task comments:
  - Add comments to tasks for collaboration
  - Timestamp and display for all comments
  - View comment history
- Task history tracking:
  - Automatic tracking of task lifecycle events
  - Track creation, moves between columns, priority changes, and assignments
  - Display full history with timestamps
  - Visual icons for different event types

#### Real-Time Collaboration

- Phoenix PubSub integration for real-time updates
- Live synchronization across all connected browsers:
  - Task creation, updates, and deletion
  - Task movement between columns
  - Automatic board refresh when changes occur
- Multiple users can view and interact with the same board simultaneously

#### User Experience

- Modern, responsive design using TailwindCSS
- Smooth animations and transitions
- Drag-and-drop interfaces for intuitive task management
- Loading states for asynchronous operations
- Flash messages for user feedback
- Confirmation dialogs for destructive actions
- Empty states with helpful guidance
- Accessibility improvements throughout the application
- Mobile-responsive layout

#### Error Tracking & Monitoring

- Built-in error tracking with ErrorTracker
- Error dashboard for administrators
- Automatic error capture and reporting
- Stack trace and context information for debugging

#### Internationalization

- Full Gettext integration
- English translations (default)
- French translations
- Spanish translations
- German translations
- Portugese translations
- Japanese translations
- Mandarin Chinese translations
- Easy addition of new languages
- Context-aware translations

### Release Notes

This is the initial stable release of the Kanban Board application. All core features have been implemented, tested, and documented. The application is production-ready with comprehensive test coverage, security measures, and a polished user interface.

### Known Limitations

None identified. Please report any issues via the project's issue tracker. A form is available on the About page for easy submission.

### Credits

This application was completely Vibecoded by Jeff "Cheezy" Morgan with the help of Claude Code and TideWave.
