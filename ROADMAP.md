# Stride Roadmap

This roadmap describes what we are considering for Stride next. What has already shipped is in the [CHANGELOG](CHANGELOG.md). Plans can change as we learn, so treat everything here as a direction rather than a promise.

**Status key:** ✅ Complete · 🚧 In progress · 🔜 Planned · 💡 Under consideration · 🔄 Ongoing

---

## ✅ Complete

- **Attachments**

  Add files such as screenshots, logs and designs to tasks and comments on Organization boards. Drag a file onto a task or a comment, or browse for one, and images show a preview inline. Agents working a task can read its files through the API, such as a screenshot of the bug or the log that shows it, so they start from the same evidence people see. Attachments follow the board's existing access rules, so only people who can see a task can open its files.

- **Audit log streaming**

  An Organization's org-admins can send its audit log, as it happens, to Splunk, Datadog or any HTTPS endpoint, so a security tool or SIEM receives the Organization's audit events within about a minute. Deliveries to an HTTPS endpoint are signed, and the org-admins are emailed when a destination is added, changed, paused, deleted, starts failing or recovers. When the Stride instance has a signing key, the audit log can also be exported as a signed zip that an auditor can check without trusting whoever handed it over.

- **Retention and legal hold**

  An Organization's org-admins can set how long its archived tasks are kept, from 30 to 3650 days or forever. A shorter period waits 7 days before it applies, and the org-admins are emailed about it. A legal hold on the whole Organization, one workspace or one board keeps the data on the boards it covers from being deleted, by a person or by retention, and keeps the earlier version of what is edited there, while everything else works as before. Releasing a hold waits 7 days, during which any org-admin can cancel the release, and a hold's data can be exported as a zip, signed when the Stride instance has a signing key. The [guide](docs/retention-and-legal-hold.md) covers both, and what a hold cannot do.

## 🚧 In progress

- **Native mobile apps**

  iPhone, iPad and Android apps for the human side of the loop: hear when work is waiting on you, review with the verdicts first, approve with Face ID or a fingerprint, and keep Ready full. The server side the apps call is in place, and the iPhone and iPad app is built and being tested before its first TestFlight beta; Android comes next. The [user guide](docs/mobile-apps.md) describes the iPhone and iPad app.

- **Import from Jira**

  Bring boards and tasks across with their titles, descriptions, comments, labels and status, so a team can move without losing its history.

- **Live agent view**

  See what each agent is doing right now: the task it holds, the workflow step it is in and how long it has been there, and whether each of its hooks passed or failed, with the command that failed. The `/agents` page becomes a page about agents, with target health and the reasons a target is at risk moving to the target page. It arrives in steps, each released to everyone as it is ready, starting with the right agent and the right working count on the web and in the mobile apps, then a heartbeat so an agent on a long task is no longer shown as stuck, then a session signal so an agent working between tasks, running its `after_review` or `after_goal` hook or a retro, is shown as Between tasks and counted as working on the `/agents` page and in the apps rather than idle. Next comes the current step (Phase 7): each live card on the `/agents` page shows a chip with the step each held task is in and the time in it, or "No live reporting - update the Stride plugin" for an agent that sends no signal, and the activity endpoint takes the workflow step events; the plugin sends them from version 1.97.0 and hook outcomes from version 1.99.0. Hook outcomes (Phase 8) are shipped: each hook's state, attempt and failing command, and **Failed** on the card. The live panel (Phase 9) is shipped: an agent's card opens its steps, hooks and activity on `/agents`, on a page of its own and as a replay, described in `docs/live-agent-view.md`. The wall view (Phase 12) is shipped: `/agents?view=wall` shows the counts, buttons that choose a status, one live tile for each task an agent holds, a card for each session between tasks, the idle agents and the latest activity, described in the same page. The actions (Phase 13) are shipped: from the live panel a board owner can release a task, any board member can comment on one, and anyone who sees an agent can follow it, described in the same page. The step, signal and between-tasks parts of the apps' own Agents screens (Phase 11), and push for the follow notifications, come with the mobile 1.1 release.

## 🔜 Planned

- **AI cost per task**

  Agents report the model and the tokens they used when they complete a task, so you can see what each task, goal and board cost.

- **Approval policies**

  Require human review automatically for chosen kinds of work, such as tasks that touch certain files, carry security considerations, or are large or critical.

- **Timeline view**

  See goals and delivery targets laid out over time.

## 💡 Import from other tools

Bring more of a team's existing work into Stride instead of starting from an empty board.

- **Import from Trello and CSV**

  Bring in Trello boards, or any list of work you can export as a CSV file.

## 💡 AI cost and agent performance

Show what AI work costs and how well each agent does it.

- **Monthly AI budgets**

  Set a monthly budget for a board or workspace, and get an alert as spending nears the limit.

- **Agent performance reports**

  Compare agents, models and plugin versions on rework rate, review rounds per task, how often reviews find real problems, time from claim to done, and expired claims.

## 💡 Agent controls and approvals

Give people firm control over what agents may do.

- **Two-person approval**

  Require a second person to approve sensitive work before it counts as done.

- **Agent permissions**

  Decide for each board which agents may claim which kinds of tasks, and how many tasks each may hold at once.

- **Stop switch**

  Pause every agent on a board at once.

## 💡 Everyday task management

Make day-to-day work on a board easier.

- **Templates**

  Start a board or goal from a template, hooks included.

- **Recurring tasks**

  Create work that comes back on a schedule, such as weekly dependency updates or security scans.

- **Saved views**

  Name a set of board filters and share it with the team.

- **Checklists**

  Track small steps inside a task when they don't need a task of their own.

## 💡 Enterprise administration

Meet more of what larger organisations ask for.

- **Self-serve billing**

  Buy the Organization plan online, manage seats and download invoices.

- **IP allowlists**

  Limit sign-in and API tokens to the networks you choose.

- **Passkeys and security keys**

  Use a passkey or a hardware security key as a second factor.

- **Custom roles**

  Define roles with finer permissions for each workspace.

- **Data region and uptime commitment**

  Choose where your data is stored, with a committed level of uptime.

- **Trust centre**

  Find Stride's security certifications and a ready-made security questionnaire in one place.

## 🔄 Ongoing plugin improvement

Continuous work on the Stride agent plugins to improve:

- **Accuracy**

  Agents follow the workflow correctly, produce better work, and need fewer review rounds.

- **Speed**

  Less time from claiming a task to completing it.

- **Token usage**

  Lower model cost per task, without losing quality.
