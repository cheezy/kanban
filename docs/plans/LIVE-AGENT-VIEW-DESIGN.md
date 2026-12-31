# Live Agent View — Implementation Design

**Roadmap item:** *Live agent view*, in progress since 2026-12-10 ([ROADMAP](../../ROADMAP.md)). The item first promised hook output; it now promises hook outcomes ([§11.3](#113-hook-runs)).

**Status:** being built phase by phase ([§23](#23-phased-delivery)); `CHANGELOG.md` records what has shipped. Every statement about today's code was checked against the source on 2026-10-28; references are given as `path:line` so they can be re-checked.

**Revised 2026-12-09**, after the iOS app showed the wrong agent states for two sessions working at once ([§3.4](#34-observed-on-2026-12-09)). The revision adds subagent roll-up, counting by claim, a claim id for reporting, the Review and silence rules ([§13.3](#133-roster-rules)) and the mobile apps ([§13.4](#134-the-mobile-apps)). The references in §3.2 to §3.4 were rechecked that day. The claim code has since moved to `lib/kanban/tasks/agent_workflow/claiming.ex`, and other references from October may have moved too.

**Revised 2026-12-10**, as the start of a full redesign of `/agents`. The page becomes a page about agents only:
- **Delivery trends and delivery health leave it.** Trends are already on the Metrics page. Target health, and the reasons a target is at risk or its work is stalled, move to the target page ([§4.1](#41-what-leaves-the-page)).
- **The heartbeat ships early,** as Phase 5, ahead of the rest of the live view ([§23](#23-phased-delivery)). It fixes the Stuck state the mobile apps show for agents that are working.
- **The rest of the page's requirements are being worked out with the product owner.** The first round of questions was answered the same day ([§4.3](#43-open-questions-for-the-redesign), [§24](#24-decisions-needed)). The answers make the live view free on every plan, add a signal for a session between tasks ([§11.5](#115-session-signals)), and stop sending hook output: the plugins report each hook's outcome, never what it printed ([§11.3](#113-hook-runs)).
- **Delivery is re-sequenced into thirteen phases,** each released to every user when it is complete, with no feature flags ([§23](#23-phased-delivery)).

The references added on 2026-12-10 were checked against the source that day.

**Revised 2026-12-22**, with a new layout for the wall view ([§8](#8-the-wall-view)): stat cards, status pills, a Latest activity panel, cards for sessions between tasks and an idle strip. It is built as a follow-up to Phase 12 ([§23](#23-phased-delivery)).

The live agent view turns the `/agents` page from a record of what agents **have done** into a window on what they **are doing**: which task each agent holds, which step of the Stride workflow it is in, how long it has been there, and how each of its hooks turned out: passed, failed or timed out, how long it took, and which command failed. Hook output itself is not sent (decided 2026-12-10, [§11.3](#113-hook-runs)).

It cannot be built on today's data alone. The server does not record which agent claimed a task, never hears about workflow steps until a task is completed, and throws away almost all hook output ([§3](#3-what-the-server-knows-today)). The first half of this design is therefore a **small, mechanical reporting channel** from the Stride plugins to the server; the second half is the screen.

---

## Table of contents

1. [Goals and non-goals](#1-goals-and-non-goals)
2. [Terms used in this document](#2-terms-used-in-this-document)
3. [What the server knows today](#3-what-the-server-knows-today)
4. [The view at a glance](#4-the-view-at-a-glance)
5. [Where it lives](#5-where-it-lives)
6. [Live roster cards](#6-live-roster-cards)
7. [The live agent panel](#7-the-live-agent-panel)
8. [The wall view](#8-the-wall-view)
9. [What a user can do](#9-what-a-user-can-do)
10. [Signals and liveness](#10-signals-and-liveness)
11. [The reporting channel](#11-the-reporting-channel)
12. [Plugin changes](#12-plugin-changes)
13. [Server architecture](#13-server-architecture)
14. [Database changes](#14-database-changes)
15. [Live delivery to the browser](#15-live-delivery-to-the-browser)
16. [Security and privacy](#16-security-and-privacy)
17. [Permissions and plans](#17-permissions-and-plans)
18. [Relationship to the Stop switch](#18-relationship-to-the-stop-switch)
19. [Agents on older plugins](#19-agents-on-older-plugins)
20. [Telemetry](#20-telemetry)
21. [Translations, dark mode and docs](#21-translations-dark-mode-and-docs)
22. [Testing strategy](#22-testing-strategy)
23. [Phased delivery](#23-phased-delivery)
24. [Decisions needed](#24-decisions-needed)

---

## 1. Goals and non-goals

### Goals

- Make `/agents` a page about agents. Delivery trends and delivery health leave it, for the Metrics page and the target page ([§4.1](#41-what-leaves-the-page)).
- Ship the heartbeat early, so a healthy agent on a long task stops showing as Stuck on the web page and in the mobile apps ([§23](#23-phased-delivery)).
- Show, for every agent that holds a task: the task, its goal and target, the current workflow step, time in that step, and whether the agent is still sending signals.
- Show each hook's **outcome**: which hook and attempt, passed, failed or timed out, its duration, and the command that failed ([§11.3](#113-hook-runs)).
- Replace the current "stuck" rule (no timestamp for 60 minutes) with a rule based on real signals, so long-running healthy work is no longer flagged.
- Record which agent claimed each task, so the roster and feed stop guessing.
- Count and show agents correctly when several sessions share an agent name, and when a session hands its task to a subagent ([§13.3](#133-roster-rules)).
- Give the iOS and Android apps the same states as the web page, from the same functions ([§13.4](#134-the-mobile-apps)).
- Give board owners the existing levers (release a task, reassign or reprioritize a goal) from where they watch, and host the Stop switch's controls when that item ships.
- Collect all of this **without relying on the agent remembering to report**: the plugins report from code they already run.

### Non-goals

- **A remote terminal.** The view never sends keystrokes or commands to an agent's machine.
- **Hook output.** Decided on 2026-12-10: every team's hooks print different things, the text often means something only to the team that wrote them, and it can hold secrets that redaction misses. The plugins send each hook's outcome and never its output ([§11.3](#113-hook-runs)).
- **Agent transcripts.** The view shows workflow steps and hook outcomes, not the agent's reasoning, prompts or tool calls. The existing detail panel's "no transcript or token-level detail" rule (`lib/kanban_web/components/agent_detail_panel.ex:6-9`) stays.
- **Chat with agents.** Comments remain task comments that agents read when their workflow tells them to.
- **The Stop switch itself.** Pausing and stopping agents is its own roadmap item; this design provides the channel it can use and the place its buttons live ([§18](#18-relationship-to-the-stop-switch)).
- **Cost and token accounting.**
- **Delivery reporting on `/agents`.** Throughput over time belongs on the Metrics page. Whether a target is on track, and why it is not, belongs on the target page.

---

## 2. Terms used in this document

| Term | Meaning |
|---|---|
| Agent | As today: a `{name, owner_key}` pair, where the name is the agent name the token sends and `owner_key` is the owning user's id or `"none"` (`lib/kanban/agents/agent.ex:9-13`). A subagent's name counts as its base name ([§13.3](#133-roster-rules)). |
| Subagent name | An agent name with a parenthesised part, such as `Claude Opus 5.5 (stride:task-runner)` (`Kanban.Agents.subagent?/1`, `lib/kanban/agents.ex:106-108`). Its base name is the text before the parenthesis. |
| Claim holder | The session that holds one claimed task. The server knows it by the claim, not by the session: two sessions with the same agent name and owner are one agent and two claim holders. |
| Claim id | The id of the `task_claims` row a claim writes, returned by the claim and sent with every report ([§11.1](#111-common-rules)). |
| Step | One stage of the Stride workflow: `claim`, `before_doing`, `explorer`, `planner`, `implementation`, `reviewer`, `after_doing`, `complete`, `before_review`, `review_gate`, `after_review`. The middle six match the canonical `workflow_steps` names (`lib/kanban/tasks/workflow_steps.ex:86`). |
| Activity event | A short record that a step started, finished, failed or was skipped. |
| Hook run | One execution of one hook (`before_doing`, `after_doing`, `before_review`, `after_review`, `after_goal`) for one task. A retried hook is a new run, with the next attempt number. |
| Hook outcome | How a hook run turned out: passed, failed or timed out, its duration and, on failure, the command that failed. Reported as activity events; the hook's output is never sent ([§11.3](#113-hook-runs)). |
| Signal | Any activity event (hook outcomes and heartbeats included), claim, complete or other agent API call for the task. |
| Live-capable agent | An agent whose plugin sends activity events. Others are "legacy" ([§19](#19-agents-on-older-plugins)). |
| Session key | A SHA-256 hash of the agent runtime's session id, sent with session signals so the server can tell one session from another. The raw session id is never sent ([§11.5](#115-session-signals)). |
| Between tasks | The state of a session that holds no task but has sent a session signal within the Silent threshold ([§11.5](#115-session-signals)). |

---

## 3. What the server knows today

### 3.1 The `/agents` page

`/agents` (`lib/kanban_web/live/agents_live.ex`, route at `lib/kanban_web/router.ex:700`) shows, top to bottom (`agents_live.ex:325-405`, checked on 2026-12-10):

- A header with today's counts, cycle time and a fleet-health row (Working, Waiting, Idle, plus Stuck as an "of which" count), with board and time-range selectors.
- The delivery-health band (`KanbanWeb.DeliveryHealthBand`): the targets the viewer can see, counted by status. Below it is the target risk explainer (`KanbanWeb.TargetRiskExplainer`). For each at-risk target, the explainer lists its stalled goals and the stuck or dormant agents stalling them. It also shows an estimate past the target date, or the predecessor the target waits on. It carries the Reassign and Reprioritize interventions. Both read `Kanban.Targets.DeliveryRollup.build/2`, which the page builds on every load (`agents_live/data_loader.ex:85`).
- A "live · N connected" indicator, which counts **page viewers**, not agents (`lib/kanban_web/channels/agents_presence.ex:26-35`).
- The delivery-trends band (`AgentsHeader.pm_trends`, `agents_header.ex:227`). It shows the tasks completed today, in 7 days and in 30 days, each with its change from the period before. It also shows the success rate, the average cycle time and a bar per day of completions.
- The roster of agent cards (`lib/kanban_web/components/agent_roster_card.ex:51-123`): name, owner, status dot, current-task pill when working, stats.
- An inline detail panel (`agent_detail_panel.ex`): current work, claims, rejected reviews, recent activity.
- The activity feed, capped at 200 events (`agents_live/data_loader.ex:32`).

Nothing about agents is stored: the context derives everything from task rows (`lib/kanban/agents.ex:1-9`, `agents/event.ex:5-7`). The page subscribes to `"agents:#{board_id}"` and, on any message, re-runs every query after a 250 ms debounce (`agents_live.ex:94-98, 304-306, 438-443`).

### 3.2 Gaps

| Gap | Evidence | Consequence |
|---|---|---|
| **The claiming agent is not recorded.** A claim sets status, `claimed_at`, `claim_expires_at`, `assigned_to_id`, column and position only. | `lib/kanban/tasks/agent_workflow/claiming.ex:120-131`; the name goes only to the hook info and to `api_token.last_agent_name` (`controllers/api/task_actions.ex:464-466`) | The roster gives a task to whoever created or completed it (`agents/roster.ex:87-95`, `agents.ex:391-397`), and the feed to `completed_by_agent \|\| created_by_agent` (`agents/events.ex:76`). A task in Doing has no completer, so it counts for its **creator**. When one agent created every task on a board, that agent is the only one ever shown working. |
| **Agent names are free text.** The model types `agent_name` on each claim and completion, and nothing checks it. | On 2026-12-09 one board's completions carried `Claude Opus 5.5`, `Claude Opus 5.5 (stride:task-runner)`, `Claude Code (stride:task-runner)` and `Claude Opus 5.5 (stride task runner)` | Each spelling is its own roster row, and a name cannot identify the claim holder. |
| **Subagents are hidden by name, in one place only.** `displayed_roster/1` drops every name with a parenthesised part (W3046). | `lib/kanban/agents.ex:97-108`; used by `/agents` (`agents_live/data_loader.ex:97`) and the app's Agents tab (`agents/app_agents.ex:78`), not by `Metrics.fleet_health/1` (`agents/metrics.ex:104`), which the app's Now count reads (`decisions.ex:359`) | The two screens can disagree. Once a task in Doing counts for its claimer, every task a task runner claims would vanish from the roster. |
| **One agent per name and owner.** Sessions are not told apart. | `agents/roster.ex:81-95` | Two sessions running as `Claude Opus 5.5` for one person are one row and count as one working agent. |
| **A task in Review counts toward stuck.** | `agents/roster.ex:215-221` | An agent is flagged stuck when a person takes over an hour to review its work. |
| **Signals would belong to a task.** Nothing is heard from a session that holds none. | — | Between tasks (`after_review`, `after_goal`, a retro) a working session is shown idle and counts toward the idle agents of `Kanban.Agents.Idle`. Session signals change that ([§11.5](#115-session-signals)). |
| **No step reporting.** `workflow_steps` arrives only in the completion payload. Agents cannot write it through `PATCH /api/tasks/:id`. | `agent_workflow.ex:650-661`, `controllers/api/task_param_filter.ex:90-153` | The server cannot say what an agent is doing between claim and complete. |
| **Hook output is dropped.** `before_doing_result`, `after_doing_result`, `before_review_result` and `after_review_result` are validated (keys present, exit code 0) and discarded. | `lib/kanban/hooks/validator.ex:40-74`; not in the cast list at `agent_workflow.ex:650-661` | The only copy of the output is `.stride/.hook-result-<hook>.json` on the agent's machine. |
| **`after_goal` output is stored but never shown.** | `task.ex:376-387`, `tasks/goals.ex:250-290`; no LiveView renders it | Owners cannot see why a goal's final hook failed without the API. |
| **No liveness signal.** No heartbeat, progress or claim-renew endpoint. | Claim expiry fixed at 60 minutes (`agent_workflow/claiming.ex:94`) | "Stuck" means "Doing or Review task whose newest timestamp is over 60 minutes old" (`agents/roster.ex:53, 211-227`), so any task longer than an hour is flagged regardless of health. "Last active" reads the same timestamps (`agents.ex:407-415`), so it does not move while an agent works. The expiry itself is shown and not enforced: both claim queries require the Ready column (`tasks/agent_queries.ex:131-135, 208-211`), so an expired claim on a task in Doing is never handed to another agent. |
| **No streaming transport for agents.** MCP is POST-only; the event-stream route exists only to answer 405. | `lib/kanban_web/mcp/server.ex`, `controllers/mcp_controller.ex:42-50` | Reporting must be plain HTTP posts. |
| **No pause or stop mechanism.** | `lib/kanban/boards/board.ex:8-13` | See [§18](#18-relationship-to-the-stop-switch). |

### 3.3 What the plugins already have

The Claude Code plugin's hook script (`stride/hooks/stride-hook.sh`) runs every `.stride.md` hook itself, as `PreToolUse` and `PostToolUse` handlers on the agent's Bash calls. It already:

- Knows which hook it is running, each command, its output, exit code and duration, and writes them to `.stride/.hook-result-<hook>.json`.
- Calls the server on its own (`PUT /api/tasks/:id/changed_files`, `GET /api/tasks/:id/after_goal_status`), with the agent's token and a curl User-Agent.
- Sees every claim and complete call the agent makes.
- Reads the runtime's `session_id` from its hook input (`stride-hook.sh:722`), today only for the loop state.
- Runs inside subagents too: a task runner's claim runs `before_doing` through the same handler.

That makes hook reporting a change to code that already holds the data, rather than a new instruction the agent must follow.

It is registered for `Bash` calls only (`stride/hooks/hooks.json`), so a stretch of reading and editing with no shell command fires nothing. The heartbeat needs a wider registration ([§12](#12-plugin-changes)).

### 3.4 Observed on 2026-12-09

Two Claude Code sessions worked one board at once, each handing its tasks to `stride:task-runner` subagents. Every task on the board had been created by `Claude Opus 5.5`. The iOS app, which shows what the server sends, reported:

| Seen in the app | Cause |
|---|---|
| Now: one agent working | Both tasks in Doing counted for their creator, which is one roster row. |
| Agents: one agent working, the other "last active 24 minutes ago" | A runner's name reaches a task only at completion, so its row showed its last completion while its current task counted for the creator. |
| Agents: Stuck, while the agent worked | The task had been claimed over 60 minutes before. Tasks on that board ran well over an hour that day. |

The first two are fixed by Phase 1 with no plugin release. The third needs the heartbeat ([§23](#23-phased-delivery)).

---

## 4. The view at a glance

```
 Agents                                                Board: Stride ▾    [ Roster | Wall ]
 Working 4 (1 between tasks) · Waiting 1 · Idle 3 · Silent 1 · Failed hook 1   live · 2 viewers

 ┌───────────────────────────────┐ ┌───────────────────────────────┐ ┌───────────────────
 │ ● claude-opus-5-5   Jeff       │ │ ◐ codex-gpt   Priya            │ │ ✕ gemini-pro   Sam
 │ W2516 Add attachment metadata │ │ W2522 Download attachments…    │ │ W2509 Oban cleanup…
 │ Implementing · 14m            │ │ after_doing · 1m 12s           │ │ after_doing failed
 │ ■■■■■□□□                      │ │ ■■■■■■■□                       │ │ ■■■■■■✕□
 │                               │ │ › after_doing #2 running       │ │ › #1 failed: mix credo --strict
 └───────────────────────────────┘ └───────────────────────────────┘ └───────────────────
```

Selecting a card opens the live agent panel ([§7](#7-the-live-agent-panel)).

### 4.1 What leaves the page

Decided on 2026-12-10: the delivery sections do not help someone watching agents, and other pages answer them better.

| Leaves `/agents` | Goes to | What the new home needs |
|---|---|---|
| Delivery trends band: completions today, in 7 and 30 days with their change, success rate, average cycle time, completions per day | The Metrics page (`/metrics`), which already has these | Nothing: the page has a throughput KPI with its change (`MetricsKpiStrip`), a throughput chart per day (`MetricsThroughputChart`) and cycle time. The **success rate** (first-pass approval) is dropped, not moved (question A). |
| The header's average cycle time | The Metrics page, which already shows cycle time | Nothing (question D) |
| The header's time-range menu (Today to All time) | Nowhere: the page is about now, and history is on the Metrics page | Nothing (question E) |
| Target risk explainer: per at-risk target, the stalled goals, the stuck or dormant agents stalling them, an estimate past the date, the predecessor it waits on | The target page (`/targets/:id`), as a "Why this target is at risk" section under the progress header | New on that page. Today it shows only the predecessor a target waits on (`target_live/show.ex:175`). Moving the section moves the explainer's data with it: one target's stalled goals and their agents, from the same rules `DeliveryRollup` uses. The page must not build the rollup for every target to show one. |
| Reassign and Reprioritize on a stalled goal | The same section of the target page | The existing dialogs and their undo (`agents_live/interventions.ex`, `InterventionDialogs`), with the same permission check (`reassignable_goal_ids`). |
| Delivery-health band: the targets counted by status | The targets themselves: each target's page shows its status today (`TargetProgressHeader`), and so does each card in the Targets strip on `/boards` (`TargetsStrip`) | Nothing. The counts across targets are dropped (question B). |

On `/agents`, removing the sections also removes:
- the `DeliveryRollup` build on every load. A roster card still names its task's target (question C), but it reads the name from the target of the task's goal, which needs no rollup;
- the risk-first ordering of the roster (W1589), replaced by the live ordering of [§6](#6-live-roster-cards);
- the `throughput_and_success` and `throughput_trends` loads;
- the `:target_dependencies` lookup that only the explainer used.

The page loads less on every refresh as a result.

The mobile apps are not affected. Their Agents tab never showed these sections. Their targets already carry their own reasons (`Kanban.Targets.AppTargets`).

### 4.2 What the page is for

`/agents` answers one question: **what are my agents doing right now, and does any of them need me?** Everything on the page should help answer it. After the answers of [§4.3](#43-open-questions-for-the-redesign), the page keeps these sections:

| Keeps | Changes |
|---|---|
| Header with the board selector | Keeps the agent counts and today's tiles (created, claimed, completed and approved today). Loses cycle time and the time-range menu. The fleet-health row gains Between tasks, Silent and Failed hook ([§6](#6-live-roster-cards)). |
| Roster of agent cards | Live cards ([§6](#6-live-roster-cards)), counted by claim ([§13.3](#133-roster-rules)), each naming its task's target, in the live ordering |
| Detail panel | Becomes the live agent panel ([§7](#7-the-live-agent-panel)), with an "As the apps see it" section ([§7.6](#76-as-the-apps-see-it)) |
| Activity feed | Shows the latest events, with no time range |
| Live indicator | Says "viewers", since it counts people watching the page and not agents |
| — | Gains the wall view ([§8](#8-the-wall-view)). Its layout of 2026-12-22 adds the same counts and today's tiles, and a Latest activity panel of its own |

### 4.3 Open questions for the redesign

Each question is settled with the product owner before the screens are decomposed into tasks. The answers go into this section and [§24](#24-decisions-needed). Questions A to G were answered on 2026-12-10.

| # | Question | Answer |
|---|---|---|
| A | Where does the **success rate** go: a fourth KPI on the Metrics page, the agent leaderboard there (`MetricsAgentLeaderboard`), or nowhere? | **Nowhere.** It is dropped. |
| B | Do the **counts of targets by status** need a home, given that every target shows its own status? | **No.** Each target's badge is enough. |
| C | Does a roster card keep **the target its agent is advancing**, and does the roster keep its **at-risk-first ordering** (W1589)? | **Keep the target name** on the current task ([§7.2](#72-current-task-card)). **Replace the ordering** with the live ordering of [§6](#6-live-roster-cards), which puts the agents that need attention first. |
| D | Which of the header's **agent counts, today's tiles and cycle time** stay? | **The agent counts and today's tiles stay.** Cycle time leaves; the Metrics page has it. |
| E | With the trends gone, does the **time-range selector** still earn its place? | **No.** The page is about now; history is on the Metrics page. |
| F | Is the **wall view** ([§8](#8-the-wall-view)) wanted, or is the roster enough? | **Yes**, built in Phase 12 as a grid of tiles. The fuller layout decided on 2026-12-22 follows it ([§23](#23-phased-delivery)). |
| G | What do the **mobile app problems** need from this page? | **The same rules everywhere:** the web header, the apps' Now count and the apps' Agents tab read one roster function (Phase 1). **And show what the apps get:** an "As the apps see it" section in the agent panel, shown to everyone who can see the agent ([§7.6](#76-as-the-apps-see-it)). |
| H | Should the plugins **send hook output** to the server at all, or only the steps and signals? | **No output; outcomes only.** Every team's hooks print different things, so the text is often only useful to the team that wrote them, and it can hold secrets. Each hook run's outcome is sent instead: hook, attempt, passed, failed or timed out, duration and the failing command ([§11.3](#113-hook-runs)). |

---

## 5. Where it lives

The live view **extends `/agents`**; it does not replace it.

| Route | What | Router placement |
|---|---|---|
| `/agents` | Today's page without its delivery sections ([§4.1](#41-what-leaves-the-page)), with live roster cards ([§6](#6-live-roster-cards)) and a Roster / Wall toggle. | Existing route in `live_session :require_authenticated_user` (`router.ex:700`). |
| `/agents?view=wall` | The wall view ([§8](#8-the-wall-view)): a grid of tiles, then the layout of 2026-12-22. | Same route; `handle_params/3` switches the layout. |
| `/agents/live/:agent_key` | The live agent panel as a shareable full page. `agent_key` encodes `{name, owner_key}` (URL-safe, not a database id). | New route in the same `live_session :require_authenticated_user` block, because it shows board data and must require a signed-in user and the Organization two-factor rule exactly like `/agents`. |
| `/agents/live/:agent_key/tasks/:task_id` | Replay of one past task's steps and hook outcomes. | Same block. |

The existing inline detail panel gains an **Open live view** link to `/agents/live/:agent_key`.

---

## 6. Live roster cards

Each card for an agent holding a task gains four things:

| Element | Content | Source |
|---|---|---|
| Step chip | Current step and time in it: "Implementing · 14m", "after_doing · 1m 12s", "Waiting for review · 2h" | Latest activity event ([§11.2](#112-activity-events)) |
| Step strip | Eight small segments (claim, before_doing, explore, plan, implement, review, after_doing, complete) filled as done, current, skipped or failed | Activity events for the task |
| Last hook outcome | The latest hook run: "after_doing #2 running", or on failure "after_doing #1 failed: mix credo --strict", with the failing command in monospace | Hook outcome events ([§11.3](#113-hook-runs)) |
| Signal light | Active, Quiet, Silent or Failed ([§10](#10-signals-and-liveness)) | Latest signal time |

The card's existing current-task pill now uses `claimed_by_agent` ([§14.1](#141-claimed_by_agent-on-tasks)), so it is correct for every task.

An agent that holds more than one task, as two sessions with one name do, gets one live card per task held, each with its own step chip, strip and signal light; the name, owner and stats repeat. A task claimed by a subagent shows on its parent's card with "via stride:task-runner" ([§13.3](#133-roster-rules)).

Ordering: Failed first, then Silent, then Active and Quiet by time in current step (longest first), then Between tasks, then Waiting, then Idle, then the dormant group as today. This replaces the at-risk-first ordering (question C of [§4.3](#43-open-questions-for-the-redesign)). Each card names the target of its task's goal, when it has one.

A session between tasks ([§11.5](#115-session-signals)) gets a card of its own on its agent's row. The card shows what the session is running when the plugin knows it (`after_review`, `after_goal`), and its last signal.

The header's fleet-health row adds **Silent** and **Failed hook** counts, and "Stuck" is retired for live-capable agents ([§10.2](#102-replacing-stuck)). **Working** counts claims, not names, so two sessions with one name count as two. It also counts sessions between tasks, shown as "of which N between tasks", so a session finishing a goal is not counted as Idle.

---

## 7. The live agent panel

```
 claude-opus-5-5 · owner: Jeff · plugin stride 1.87.0       ● Active · last signal 8s ago
 ┌ W2516  Add attachment metadata to task JSON       Goal G490 · Target Q4 Launch (at risk)
 │ claimed 10:42 (38m ago) · claim expires in 22m · medium · 6 key files
 └ [Open task] [Open goal] [Release task] [Comment]                     [Follow ☆]

 Claim ✓ ─ before_doing ✓ ─ Explore ✓ ─ Plan ✓ ─ Implement ● ─ Review ○ ─ after_doing ○ ─ Complete ○
   0:04        0:41          3:12       2:05       14:20…

 Hooks
 before_doing     ✓ passed     41s
 after_doing #1   ✕ failed     2m 3s     at: mix credo --strict
 after_doing #2   ● running    1m 02s

 Activity
 10:42:11 claimed W2516                    10:46:01 planner started
 10:42:15 before_doing started             10:48:06 planner finished (2m 5s)
 10:42:56 before_doing passed (41s)        10:48:07 implementation started
 10:43:01 explorer started                 11:02:27 after_doing #1 failed: mix credo --strict
 10:46:13 explorer finished (3m 12s)       11:04:30 after_doing #2 started

 Earlier today: W2514 (done 09:58, 47m) · W2511 (done 08:40, 1h 12m)
```

### 7.1 Header

Agent name, owner, plugin name and version (from the activity events' `client` field, [§11.2](#112-activity-events)), signal light with "last signal N ago", and a **Follow** toggle ([§9](#9-what-a-user-can-do)).

### 7.2 Current task card

Identifier and title (link), goal and target (with the target's status badge), claim time and age, time until the claim expires, complexity, number of key files, and the action buttons. When the agent holds no task, the card reads "Not working on a task" with the agent's last completed task and when. When it holds more than one, the panel shows one such card per task, each with its own step tracker, hooks list and log below it.

### 7.3 Step tracker

| Step | Starts when | Ends when |
|---|---|---|
| Claim | Claim request accepted | Immediately |
| before_doing | Hook run started | Hook run finished |
| Explore | `explorer` started | `explorer` finished or skipped |
| Plan | `planner` started | `planner` finished or skipped |
| Implement | `implementation` started (or Plan / Explore finished) | `reviewer` or `after_doing` started |
| Review | `reviewer` started | `reviewer` finished or skipped |
| after_doing | Hook run started | Hook run finished (retries shown as #2, #3) |
| Complete | Complete accepted | Immediately |
| before_review | Hook run started | Hook run finished |
| Review gate | Task moved to Review (`needs_review` true) | Human review recorded |
| after_review | Hook run started | Hook run finished |

Each step shows done (✓), running (●, pulsing), skipped (–, with the reason the agent gave, e.g. "small task, 0 key files"), failed (✕) or not reached (○), with its duration. Steps the workflow does not use for this task (no review gate when `needs_review` is false) are omitted.

### 7.4 Hook console

Replaced on 2026-12-10 by a **hooks list**, because hook output is not sent (question H of [§4.3](#43-open-questions-for-the-redesign)). There is no console, follow mode, copy or download.

- One row per hook run, oldest first: the hook name, the attempt number, its state (running, passed, failed or timed out) and its duration. A running row's duration counts up.
- A failed or timed-out row names the command that failed, as the plugin sent it, in monospace plain text after redaction ([§16.2](#162-redaction)).
- To see why it failed, the team looks where it does today: the agent's own report, or `.stride/.hook-result-<hook>.json` on the agent's machine. The row says so in a tooltip.
- A goal's `after_goal` runs appear on the panel of the agent that completed the goal's last task, as outcomes only. The output the server already stores on the goal (`task.ex:376-387`) is not shown by this design.

### 7.5 Activity log and earlier tasks

A timestamped list of every activity event and hook-run start or outcome for the current task, newest at the bottom. Below it, the agent's other tasks today, each linking to a replay page that shows the same step tracker, hooks list and log in read-only form, for as long as retention keeps them ([§16.4](#164-retention)).

### 7.6 As the apps see it

Asked for on 2026-12-10, to compare the web and the mobile apps while wrong agent states are being found in the apps (question G of [§4.3](#43-open-questions-for-the-redesign)). It ships first, in Phase 2, in the agent detail panel `/agents` has today, and moves into the live panel in Phase 9 ([§23](#23-phased-delivery)).

A collapsed section at the foot of the panel shows this agent's entry exactly as `GET /api/me/agents` sends it to the viewer's most recently used signed-in device, or to the released app when they have none, with the text an app below 1.1.0 gets in the current task's title ([§13.4](#134-the-mobile-apps)). That covers working, stuck, the current tasks and last active. The signal and step fields ([§13.4](#134-the-mobile-apps)) are left out, as the panel shows them itself. It also shows the decisions summary's `agents_working`.

- It shows what the viewer's own app would show, built by the same function as the API response (`KanbanWeb.API.Me.AgentJSON` over the shared roster). It never builds a copy of the payload that could drift from it.
- It is shown to everyone who can see the agent. It holds nothing the page does not already show, only in the apps' shape.
- Values are shown as labelled plain text, not as raw JSON. Times use `<.local_time>`, with the UTC value beside them, so they can be matched against an app's logs.

---

## 8. The wall view

`/agents?view=wall` is a page for leaving open on a second screen: the counts, every task being worked on and what just happened. The layout below was decided on 2026-12-22. It is to replace the tiles-only grid built in Phase 12, one part at a time; [§23](#23-phased-delivery) lists the work.

From top to bottom:

1. **Title row.** The heading "Agents" and the live indicator with its viewer count are at the left. The board filter and the Roster / Wall toggle are at the upper right, where the roster has them.
2. **Stat cards**, side by side:
   - The **fleet card** counts Working ("of which 1 between tasks"), Waiting ("on review"), Idle ("no task"), Silent ("over 30 min", from the configured threshold) and Failed hook ("needs you").
   - The **Today card** counts the tasks created, claimed, completed and approved in the viewer's own day.

   For the same boards, every number equals the one on the roster. As there, a Stuck count for agents on older plugins shows only when it is above 0.
3. **Status pills**: All, Active, Quiet, Silent, Failed hook, Between tasks, Waiting and Idle, one chosen at a time. They replace the status menu on the wall; the roster keeps its menu. A pill selects agents, as that menu does, and shows every card of the agents it selects, except Between tasks, which shows only the between-tasks cards.
4. **Cards**, with the idle strip below them, and the **Latest activity** panel to their right.

The cards:

- One tile per claimed task on the selected boards, so an agent holding two tasks has two tiles: agent, owner, signal light, task identifier and title, step chip, step strip and last hook outcome. One line under the title names the task's goal and target and the subagent doing the work ("via stride:task-runner"); a part that is not known is left out.
- One **between-tasks card** per live session between tasks ([§11.5](#115-session-signals)): agent, owner, "Between tasks", what the session is running when the plugin reported it, and its last signal. It has no step strip.
- Sort order: Failed, Silent, then Active and Quiet by time in step (longest first), then the between-tasks cards, then tasks waiting for review (longest waiting first). A stuck task of an agent on an older plugin sorts with Silent, and its tile says "No live reporting" ([§19](#19-agents-on-older-plugins)).
- Selecting a tile or a between-tasks card opens the live agent panel ([§7](#7-the-live-agent-panel)) in the same tab. The wall has no detail panel of its own.

The **idle strip** is one row that gives the number of idle agents and each one's name, owner and last activity, the most recently active first. An idle agent holds no task and has no session between tasks. Dormant agents are not in it. Selecting an agent opens its live agent panel in the same tab.

The **Latest activity** panel:

- Lists the latest 10 entries, newest first, each with its time, the agent and what happened: a claim, a workflow step started or finished, a hook started, passed, failed or timed out (with the failing command), a move to Review, and a completion. An `after_goal` outcome names its goal.
- Never lists a heartbeat: heartbeats are not stored as events; only the task's last-signal time is kept ([§11.2](#112-activity-events)). A last signal shows on the card instead.
- Shows no hook output, since none is sent ([§11.3](#113-hook-runs)).

What each filter changes:

- The board filter changes the whole page. Only boards the viewer can see are ever counted or listed ([§17](#17-permissions-and-plans)).
- The status pills change the cards and the idle strip, never the counts or the Latest activity panel. The idle strip shows for All and Idle only.

On phones the page is one column, in the same order, with Latest activity below the cards and the idle strip. The title row and the pills wrap, and nothing scrolls sideways.

---

## 9. What a user can do

| Action | Who | How it works |
|---|---|---|
| Watch steps and signal state | Any board member | Read only |
| See hook outcomes: each hook's attempt, result, duration and failing command | Any board member ([§17](#17-permissions-and-plans)) | Read only. No hook output is sent ([§11.3](#113-hook-runs)). |
| Open the task, goal or target | Any board member | Links |
| **Release task** | Board owner | The existing unclaim (`agent_workflow.ex:117`). The agent finds out on its next signal: the activity endpoint answers `409 claim_released` ([§11.2](#112-activity-events)), and the plugin tells the agent to stop work on that task. |
| **Comment** | Members who can comment | Existing task comments. Agents read them only when their workflow does, so the button is labelled "Comment on task", not "Message agent". |
| Reassign or reprioritize the goal | As today | The existing interventions (`agents_live/interventions.ex`). They move with the at-risk explainer to the target page ([§4.1](#41-what-leaves-the-page)), and the live panel offers them for the goal of the agent's current task. |
| **Follow** an agent | Any member | Creates a notification subscription: notify when the agent fails a hook, goes Silent, or completes a task. Uses the existing notifications system and its delivery preferences. |
| Filter | Any member | Board (existing), plus status: Active, Quiet, Silent, Failed hook, Between tasks, Waiting, Idle. The time range is removed (question E of [§4.3](#43-open-questions-for-the-redesign)). |
| **Pause after this step**, **Stop now** | Board owner | Only when the Stop switch ships ([§18](#18-relationship-to-the-stop-switch)). |

Every action goes through the existing task lifecycle or the Stop switch's instruction channel. Nothing reaches into an agent's machine directly.

---

## 10. Signals and liveness

### 10.1 Signal states

| State | Rule | Shown as |
|---|---|---|
| Active | A signal in the last 2 minutes | ● green |
| Quiet | Last signal 2–30 minutes ago | ◐ amber |
| Silent | Last signal over 30 minutes ago while the agent holds a task in Doing | ○ grey, sorted to the top |
| Failed | The latest hook outcome for the current task is failed or timed out, and no newer attempt has started | ✕ red |

Thresholds are configuration, not constants in templates.

A long `implementation` step sends no other report, so the plugins send a **heartbeat** activity event every 60 seconds while a task is claimed ([§12](#12-plugin-changes)). That is what keeps a healthy agent Active during long work.

A heartbeat can only be sent when a hook handler fires, at the start and the end of a tool call. One long command outside a Stride hook, such as a simulator or emulator test run, sends nothing until it ends. The Silent threshold must therefore be longer than the longest such command, which is why it is 30 minutes: simulator and emulator test runs can pass 20 ([§24](#24-decisions-needed)). A hook is no different, since no output is sent ([§11.3](#113-hook-runs)): one long command inside it, such as `mix test`, also sends nothing until it ends. The hook script runs the hook's commands itself, so it sends a heartbeat between them, and the 30-minute threshold covers the longest single command.

### 10.2 Replacing "stuck"

For live-capable agents, **Silent replaces Stuck**: an agent with steady signals is never flagged, however long the task takes. For legacy agents, the existing 60-minute rule stays, with a "No live reporting" label on the card.

**A task in Review is never Silent or Stuck**, for live-capable and legacy agents alike. It waits on a person, and its age already shows as "Waiting for review · 2h".

**Last active** becomes the newest of the task timestamps it reads today and `last_signal_at`, so it moves while an agent works.

The target risk explainer (`target_risk_explainer.ex`, on the target page after [§4.1](#41-what-leaves-the-page)), `DeliveryRollup`, the app's targets (`Kanban.Targets.AppTargets.reasons/1`) and the app's Agents tab (the `stuck` key of `GET /api/me/agents`) read the same per-agent flag, so they switch automatically.

---

## 11. The reporting channel

Two new API endpoints: the activity endpoint, which also carries hook outcomes ([§11.3](#113-hook-runs)), and the session signal ([§11.5](#115-session-signals)). Both use the existing Bearer token pipeline (`router.ex:193`, `[:api_json, :api]`), the existing per-token rate limiting (`Kanban.RateLimit`, with a new surface), and the board access checks every task endpoint already uses.

### 11.1 Common rules

- **Only the claim holder may report.** The task must be in Doing or Review and claimed through a token of the same user, and the report must carry the task's current **claim id**: the id of the `task_claims` row the claim wrote (`Kanban.Tasks.TaskClaim`), which the claim response returns as `claim_id`. The server checks it against the task's latest `task_claims` row while the task is still claimed. Anything else is `409 not_claim_holder`.
- **The agent name is not part of the check.** Names are free text, and a subagent's differs from its parent's ([§3.2](#32-gaps)). The claim id is not a secret; the token and board checks still decide who may write.
- **Released and expired claims are refused** with `409 claim_released` or `409 claim_expired`, which the plugins use as a stop signal.
- **Write-only for agents.** Agents never read other agents' activity through the API.
- **No `read_only` tokens or boards.**
- Times sent by clients are accepted only within ±5 minutes of server time; outside that, the server's receive time is used and the event is flagged `clock_skew: true`.

### 11.2 Activity events

`POST /api/tasks/:id/activity`

```json
{
  "claim_id": 48213,
  "agent_name": "Claude Opus 5.5",
  "events": [
    {"step": "explorer", "state": "started", "at": "2026-10-28T10:43:01Z"},
    {"step": "explorer", "state": "finished", "at": "2026-10-28T10:46:13Z", "duration_ms": 192000},
    {"step": "planner", "state": "skipped", "reason": "small task with one key file", "reason_code": "small_task"},
    {"step": "after_doing", "state": "failed", "attempt": 1, "duration_ms": 48000, "failed_command": "mix credo --strict"}
  ],
  "client": {"plugin": "stride", "version": "1.87.0"}
}
```

| Field | Rule |
|---|---|
| `claim_id` | Required; the task's current claim ([§11.1](#111-common-rules)) |
| `agent_name` | Optional; kept on the event's row for display and never used to decide the claim holder |
| `events` | 1–20 per request |
| `step` | One of the steps in [§2](#2-terms-used-in-this-document), or `heartbeat` |
| `state` | `started`, `finished`, `failed`, `skipped` (`heartbeat` takes none). A hook that timed out is `failed` with `reason_code` `timed_out`. |
| `reason`, `reason_code` | Optional; `reason` at most 200 characters, scanned for credential shapes; `reason_code` from the existing `workflow_steps` vocabulary |
| `duration_ms` | Optional, non-negative |
| `attempt` | Optional, hook steps only; a positive integer, the hook's attempt for this claim |
| `failed_command` | Optional, on a failed hook step only; the command that failed, at most 200 characters, redacted like `reason` ([§16.2](#162-redaction)). Never the command's output. |
| `client` | Optional; plugin name and version, each at most 40 characters |

Response `202` with `{"accepted": n}`. The body is where Stop switch instructions will be returned ([§18](#18-relationship-to-the-stop-switch)): `{"accepted": 3, "directive": null}`.

Heartbeats update the task's last-signal time and are **not stored as rows** beyond the latest one, so a long task does not produce thousands of rows.

**Claim extension** is a decision ([§24](#24-decisions-needed)). If adopted: any accepted activity event moves `claim_expires_at` to now + 60 minutes, so a task is never handed to a second agent while its holder is clearly working, and the 60-minute expiry becomes "60 minutes of silence".

Nothing enforces the expiry of a claim on a task in Doing today ([§3.2](#32-gaps)), so `409 claim_expired` is new behaviour. Without the extension it would tell every agent to stop 60 minutes into a task. Adopt the two together, or leave `claim_expired` out.

### 11.3 Hook runs

Decided on 2026-12-10 (question H of [§4.3](#43-open-questions-for-the-redesign)): **no hook output is sent**. Every team's hooks differ, so what they print is rarely useful to anyone but the agent that ran them, and sending it would carry secrets off the agent's machine. There are no hook-run endpoints and no `hook_runs` table ([§14.3](#143-hook_runs)).

A hook's **outcome** is sent instead, as activity events on the endpoint of [§11.2](#112-activity-events):

| Moment | Event |
|---|---|
| The hook starts | `{"step": "after_doing", "state": "started", "attempt": 2}` |
| It passes | `state` `finished`, with `duration_ms` |
| A command fails | `state` `failed`, with `duration_ms` and `failed_command`, such as `mix credo --strict` |
| It times out | `state` `failed`, with `reason_code` `timed_out`, `duration_ms` and the command that was running as `failed_command` |

Only `after_doing` and `before_review` run while the agent holds the claim, so only they are reported live. The others come from what the plugins already send:

- `before_doing` runs before the claim; its outcome is read from the claim's `before_doing_result`.
- `after_review` runs after the review; its outcome is read from `after_review_result` on mark_reviewed.
- `after_goal` runs after the goal's last task; its outcome is read from the result the server already stores on the goal (`task.ex:376-387`).

The existing `*_result` fields on claim, complete and mark_reviewed are also recorded as an outcome when no live event exists for that hook and attempt, so agents on older plugins still leave each hook's final outcome ([§19](#19-agents-on-older-plugins)). Only the outcome is taken from them: the live view never shows the output they carry.

### 11.4 Errors

| Status | Code | Meaning |
|---|---|---|
| 401 | `unauthorized` | Bad or revoked token |
| 403 | `forbidden` | No board access, or read-only ([§17](#17-permissions-and-plans)) |
| 404 | `not_found` | Task not visible to this token |
| 409 | `not_claim_holder`, `claim_released`, `claim_expired` | See above |
| 422 | `invalid_event` | Field validation, with per-field errors |
| 429 | `rate_limited` | With `Retry-After` |

Every endpoint is documented in `docs/api/`, the API README's endpoint table, the OpenAPI file and `EndpointDocs`, which the docs-coverage tests require.

### 11.5 Session signals

Added on 2026-12-10 (decision 10). Between tasks a session holds no claim, so a task heartbeat has nothing to belong to. The session is then shown as Idle while it runs `after_review`, `after_goal` or a retro. A session signal belongs to the session instead.

`POST /api/agent_sessions/signal`

```json
{
  "session_key": "3f9a…(64 hex characters)",
  "agent_name": "Claude Opus 5.5",
  "activity": "after_goal",
  "client": {"plugin": "stride", "version": "1.87.0"}
}
```

| Field | Rule |
|---|---|
| `session_key` | Required; the SHA-256 hex of the runtime's session id, which the hook already reads (`stride-hook.sh:722`). The raw id is never sent. |
| `agent_name` | Optional; for display only, rolled up to its base name like any other ([§13.3](#133-roster-rules)) |
| `activity` | Optional: `after_review`, `after_goal`, or absent when the plugin does not know. A retro is ordinary tool calls, so it shows with no activity. |
| `client` | As in [§11.2](#112-activity-events) |

- **When the plugin sends it.** On the heartbeat path, at most once every 60 seconds, but only while the session holds no claimed task. While it holds one, the task heartbeat covers it. A subagent sends none of its own; its parent's key is the session.
- **Where it shows.** On the board of the token that sent it, since every API token belongs to one board. The token must not be read-only, and its board must not be read-only.
- **What it means.** A session whose last signal is within the Silent threshold and that holds no claim is **Between tasks** ([§6](#6-live-roster-cards)). Past the threshold the session is forgotten, and its agent falls back to Idle or dormant as today. A session that claims a task stops being Between tasks at once; its card becomes the task's card.
- **Response** `202` with `{"directive": null}`, the same channel the Stop switch will use ([§18](#18-relationship-to-the-stop-switch)), since the Stop switch also needs to reach a session that holds no task.
- **Limits.** Per-token rate limit, and at most 20 live sessions per token. A further key is `429` until one expires.
- **Errors** as in [§11.4](#114-errors), without the claim codes.

---

## 12. Plugin changes

The reporting is done by **plugin code**, not by instructions the agent might skip.

| Signal | How the plugin produces it |
|---|---|
| Claim, complete | The hook script already intercepts these calls; it posts `claim` and `complete` activity events after a successful response. |
| Hook outcomes | The hook script already runs every hook command. It posts the hook's `started` event, a heartbeat between commands, and the outcome with the duration and, on failure, the failing command ([§11.3](#113-hook-runs)). It never sends what a command printed. On failure it posts the outcome before returning the failure to the agent. |
| Explorer, planner, reviewer | In Claude Code, a `PreToolUse` / `PostToolUse` handler on the `Agent` tool recognises `stride:task-explorer`, the planner and `stride:task-reviewer` dispatches and posts `started` / `finished`. Ports without subagents post these from their workflow skill at the matching step, as the workflow already requires recording them in `workflow_steps`. Under the dispatcher, the task runner makes these dispatches from inside a subagent, so the handler must be shown to fire there, as the `Bash` handler already does. |
| Implementation | Inferred: starts when Plan or Explore finishes, ends when Review or `after_doing` starts. No report needed. |
| Skipped steps | Posted with the same reason and reason code the agent already records for `workflow_steps`. |
| Heartbeat | While a task is claimed, any hook handler that fires posts a heartbeat if the last one is over 60 seconds old. The handlers are registered for `Bash` only today ([§3.3](#33-what-the-plugins-already-have)), so the plugin adds a `PreToolUse` and `PostToolUse` registration for every tool that runs a heartbeat-only path: it compares the age of a timestamp file and exits, and never reads the tool input, which can hold the token. This piggybacks on the agent's own tool calls, a subagent's included, so no background process is needed. |
| Session signal | On the same heartbeat path, when the session holds no claimed task, the handler posts a session signal ([§11.5](#115-session-signals)) at most once a minute. It sends the SHA-256 of the runtime's `session_id` and never the id itself. It names `after_review` or `after_goal` when the hook script is running one. |
| Claim id | The hook script reads `claim_id` from the claim response it already captures, keeps it with the task's cached environment, and sends it with every report. The agent never types it. |
| Agent name | The dispatcher passes its own agent name to the task runner, which claims and completes as `<name> (stride:task-runner)`, so a runner's name always rolls up to its dispatcher's ([§13.3](#133-roster-rules)). Today a runner picks its own name ([§3.2](#32-gaps)). |

**Rules for all ports:**

- Reporting is **never fatal**. A failed post is logged to `.stride/` and the workflow continues. Reports never block a hook.
- Reports go out in the background of the hook handler with a short timeout (2 s), so they never add noticeable time.
- A `409 claim_released` or `claim_expired` response is surfaced to the agent as "this task is no longer yours — stop and run the next-task step".
- Reporting can be turned off per project with `STRIDE_LIVE_REPORTING=0` in the environment or a setting in `.stride.md`; the view then treats the agent as legacy for that project.
- The `.sh` and `.ps1` hooks change in lockstep, with hermetic tests, as for every hook change.

Ports: stride, stride-copilot, stride-gemini, stride-codex, stride-opencode and stride-pi. Each needs the same reporting, adapted to how that runtime exposes hooks and subagents. A shared contract document in the stride repo (`stride/docs/porting-live-reporting.md`) defines payloads, batching, timeouts and the 409 handling, like the existing porting docs.

---

## 13. Server architecture

### 13.1 Modules

| Module | Responsibility |
|---|---|
| `Kanban.AgentActivity` | Context. `record_events/3`, `record_result_outcome/3` (an outcome from a `*_result` payload), `current_state/2` (per task: current step, last signal, latest hook outcome), `list_for_task/2`. Takes `%Scope{}` or the API token's scope first. |
| `Kanban.AgentActivity.ActivityEvent` | Schema and changeset for activity events. |
| `Kanban.AgentActivity.Redactor` | Credential-shape redaction for reasons and failing commands, built on `Kanban.Tasks.CredentialShapes`. |
| `Kanban.AgentActivity.Liveness` | Pure: signal state from last-signal time and latest hook outcome; thresholds from config. |
| `Kanban.AgentActivity.Steps` | Pure: builds the step tracker and hooks list from events, including inferred Implementation and omitted steps. |
| `Kanban.AgentActivity.Retention` | Oban cron worker deleting expired events and session rows. |
| `KanbanWeb.API.AgentActivityController` | The activity and session signal endpoints, using the existing JSON error helpers. |
| `KanbanWeb.AgentsLive` | Gains live cards, the wall layout and stream handling. |
| `KanbanWeb.AgentsLive.Live` | New LiveView for `/agents/live/:agent_key` and the replay route. |
| Components | `LiveRosterCard` additions, `StepTracker`, `HooksList`, `ActivityLog`, `SignalLight`, `WallTile`; for the wall's new layout, `WallStats`, `StatusPills`, `LatestActivity` and `IdleStrip`. |

`Kanban.Agents.Roster` reads `claimed_by_agent` and `Liveness` for status; no queries move into LiveViews.

### 13.2 Where data comes from

```
plugin ──POST activity / session signal──▶ AgentActivityController
                                         │ scope + claim-holder check, rate limit
                                         ▼
                                   Kanban.AgentActivity ──▶ Redactor ──▶ Repo
                                         │
                                         └── PubSub "agents:<board_id>"  {:agent_activity, payload}
                                                       │
                                     AgentsLive / AgentsLive.Live (stream inserts)
```

### 13.3 Roster rules

`Kanban.Agents.Roster` changes as follows. Every rule but the last two needs only the claim, so it ships in Phase 1 and holds for agents on older plugins too.

| Rule | Change |
|---|---|
| Whose task | A task in Doing or Review belongs to `claimed_by_agent`. A task claimed before the column existed has none and keeps today's rule (its creator or completer). Completed work keeps `completed_by_agent`. |
| Subagents | A subagent name rolls up to its base name: `Claude Opus 5.5 (stride:task-runner)` is counted and shown as `Claude Opus 5.5`, with "via stride:task-runner" beside the task. The roll-up happens once, in `Roster`, so every reader gets it, and `displayed_roster/1` drops dormant agents only. This replaces W3046's hiding ([§24](#24-decisions-needed)). |
| Current tasks | An agent holds a list of current tasks, one per claim, each with its own step and signal state. `current_task` stays as the first of them. |
| Working count | "Working" counts claims: unarchived tasks in Doing that an agent claimed, whatever its name. Two sessions with one name count as two. It adds the sessions between tasks ([§11.5](#115-session-signals)), so a session running `after_goal` counts as working and not idle. |
| Between tasks | An agent with a live session signal and no claim is Between tasks, not Idle, and is not counted toward the idle agents of `Kanban.Agents.Idle`. |
| One function | The web header, the app's Now count (the `Kanban.Decisions` summary) and the app's Agents tab read the same roster through the same function, so they cannot disagree. |
| Review | A task in Review sets neither Stuck nor Silent ([§10.2](#102-replacing-stuck)). |
| Last active | The newest of the task timestamps and `last_signal_at`. |
| Stuck and Silent | As [§10.2](#102-replacing-stuck) says, per current task; the agent's flag is set when any of its current tasks sets it. |

A runner that names itself after the tool rather than the model, such as `Claude Code (stride:task-runner)`, still lands on another row until the plugin passes the dispatcher's name down ([§12](#12-plugin-changes)).

### 13.4 The mobile apps

The iOS and Android apps show the roster through `GET /api/me/agents` and the `me:agents` channel, and the working count through the decisions summary's `agents_working` ([the mobile design](NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md)). They render what the server sends, so the Phase 1 rules reach them with no app release. So does the early heartbeat ([§23](#23-phased-delivery)): it changes how the server sets the existing `stuck` key and the existing last-active time, not the keys themselves. The rest is an additive change to the contract, since no key may be removed or renamed (`KanbanWeb.API.Me.AgentJSON`):

| Change | Detail |
|---|---|
| `agents` stays one entry per agent | The shipped iOS app keys a row by owner and name (`AgentRow.id`), so two entries with one name would collide. |
| New `current_tasks` | Each with `identifier`, `title`, `via` (the subagent part of the claimer's name, or null), and with the live view `step`, `step_started_at`, `signal`, `last_signal_at`, `failed_hook` (a name only) and `waiting` (W3440). `current_task` stays. |
| Text for old versions (W3413) | An app version below 1.1.0 gets the agent's state in front of `current_task`'s title, in the device's language, since it shows nothing else of it. No key changes, and `current_tasks` keeps the plain titles. An agent with no task in Doing gets a text too, and one between tasks gets `status` `working` (W3414). |
| `stuck` stays | True when any current task is Silent (live-capable) or past the 60-minute rule (legacy). A new `signal` on the agent is its worst task's. |
| `agents_working` | Counts claims and sessions between tasks ([§13.3](#133-roster-rules)). |
| New `between_tasks` | On each agent: a list of its sessions between tasks, each with `activity` and `last_signal_at`. The session key is never sent to the apps. |
| Channel | `me:agents` pushes when a claim, a completion or a step changes, when a heartbeat is the first of its claim or ends a silence, and, from W3441, when a heartbeat ends Quiet; never on every heartbeat. The apps move Active to Quiet and Silent with time, from `last_signal_at` and the thresholds the payload carries. |
| Hook output | None exists: the plugins send outcomes only ([§11.3](#113-hook-runs)). Of an outcome the apps get only the name of a hook that failed, as `failed_hook` on its task (W3440). |
| Strings and screens | Signal states and step names go in the `mobile` gettext domain in all seven locales. Both apps change in the same task as the contract (`priv/openapi/stride-api.json`, `mix mobile.api`). |

None of these fields is a plan feature: the live view is free on every plan ([§17](#17-permissions-and-plans)).

---

## 14. Database changes

### 14.1 `claimed_by_agent` on tasks

| Column | Type | Rule |
|---|---|---|
| `tasks.claimed_by_agent` | `string`, null | Set on claim from the same attribution the completion uses (`ai_agent:<model>` for agent tokens, otherwise `agent_name`); cleared on unclaim and claim release; kept on completion. Stored as sent; the roster rolls a subagent name up when it reads it ([§13.3](#133-roster-rules)) |
| `tasks.last_signal_at` | `utc_datetime_usec`, null | Updated by every accepted signal; drives liveness without scanning events. Written with an `update_all` that leaves `updated_at` alone and sends no board broadcast, so a heartbeat a minute neither marks the task as edited nor re-renders open boards |

No column is needed for the claim id: it is the id of the `task_claims` row the claim already writes, and a report is checked against the task's latest row ([§11.1](#111-common-rules)).

Index on `(column_id, last_signal_at)` is not needed; liveness is read for the handful of tasks in Doing and Review on the selected boards.

This change is useful on its own and ships first ([§23](#23-phased-delivery)).

### 14.2 `agent_activity_events`

| Column | Type |
|---|---|
| `id` | bigint |
| `task_id` | references tasks, on delete cascade |
| `board_id` | references boards, on delete cascade (for scoping and broadcast) |
| `agent_name` | string |
| `owner_id` | references users, nilify |
| `step` | string (validated vocabulary) |
| `state` | string |
| `reason`, `reason_code` | string, null |
| `duration_ms` | integer, null |
| `attempt` | integer, null (hook steps) |
| `failed_command` | string, null, at most 200 characters, redacted |
| `source` | string (`live`, `result_payload`) |
| `client_plugin`, `client_version` | string, null |
| `clock_skew` | boolean |
| `occurred_at`, `inserted_at` | utc_datetime_usec |

Indexes: `(task_id, occurred_at)`, `(board_id, inserted_at)` for retention.

### 14.3 `hook_runs`

**Not built.** Decided on 2026-12-10 (question H of [§4.3](#43-open-questions-for-the-redesign)): hook output is not sent, so there is nothing to store beyond the outcome events of [§14.2](#142-agent_activity_events). The heading stays so that links to it still resolve.

`agent_activity_events` and `agent_sessions` are excluded from workspace export ([§16.4](#164-retention)).

### 14.4 `agent_sessions`

One row per live session between tasks ([§11.5](#115-session-signals)).

| Column | Type |
|---|---|
| `id` | bigint |
| `api_token_id` | references api_tokens, on delete cascade |
| `board_id` | references boards, on delete cascade (the token's board) |
| `owner_id` | references users, on delete cascade |
| `session_key` | string, 64 hex characters |
| `agent_name` | string, null |
| `activity` | string, null (`after_review`, `after_goal`) |
| `client_plugin`, `client_version` | string, null |
| `last_signal_at`, timestamps | utc_datetime_usec |

Unique index on `(api_token_id, session_key)`, so a repeated signal updates its row. A row past the Silent threshold is ignored on read and deleted by the retention worker. A claim by the same token deletes the token's rows; the session key does not reach the claim, so all of the token's between-tasks rows go, and a session still between tasks signals again within a minute.

---

## 15. Live delivery to the browser

- New broadcast `{:agent_activity, payload}` on the existing `"agents:#{board_id}"` topic. The payload carries ids, step, state, times and, for a failed hook, the redacted failing command, so the page can update **without re-querying**.
- `AgentsLive` handles `{:agent_activity, _}` by updating the affected card through a stream insert, not the existing full re-query. The 250 ms debounced re-query stays for the existing `{:agent_event, _}` messages.
- Signal-light changes that happen without any message (Active turning Quiet with time) are driven by a 15-second `:tick` on the page, computing state from `last_signal_at`.
- Heartbeats are not broadcast; only a change of step, outcome or signal state is ([§13.4](#134-the-mobile-apps)). There is no output topic, since no output is sent ([§11.3](#113-hook-runs)).

---

## 16. Security and privacy

### 16.1 Untrusted content

Step reasons and failing commands come from agent machines and can contain anything, including text written to look like instructions or markup.

- Always rendered as escaped plain text through HEEx; never `raw/1`, Markdown or auto-linking.
- ANSI escape sequences and other control characters (except newline and tab) are stripped server-side before storage.
- Reasons and failing commands are never fed back to agents through the API or MCP.
- Hook output is not sent at all ([§11.3](#113-hook-runs)), which removes the largest source of untrusted text and leaked secrets.

### 16.2 Redaction

Every reason and failing command passes through `Kanban.AgentActivity.Redactor` **before** it is stored or broadcast:

- The patterns in `Kanban.Tasks.CredentialShapes` (Stride tokens, cloud keys, private-key headers and the rest) are replaced with `[redacted: <kind>]`.
- Lines matching `KEY=value` where the key looks secret (`TOKEN`, `SECRET`, `PASSWORD`, `API_KEY`, …) have the value replaced.
- A redaction raises the existing credential-suspected audit event with the task id and kind only, never the matched text.

Redaction reduces risk; it does not make text safe to publish. That is why a failing command is capped at 200 characters, hook output is never sent ([§11.3](#113-hook-runs)) and retention is short.

### 16.3 Abuse limits

Per-token rate limits on both endpoints, the length and count caps in [§11](#11-the-reporting-channel) (20 events per request, 200 characters per reason or failing command, 20 sessions per token), and the claim-holder rule, so a token can only write to tasks it is actively working.

### 16.4 Retention

| Data | Kept |
|---|---|
| Activity events | 30 days (decided 2026-12-10) |
| Session rows | Until their last signal is past the Silent threshold |
| `claimed_by_agent`, `last_signal_at` | With the task |

Retention is configuration. Neither `agent_activity_events` nor `agent_sessions` is included in workspace export or account data export; deleting a task or board deletes its rows by cascade.

---

## 17. Permissions and plans

| What | Who |
|---|---|
| Live cards, step tracker, signal state, hooks list with outcomes and failing commands, activity log | Anyone who can see the board on `/agents` today |
| Hook output | No one: it is not sent (question H of [§4.3](#43-open-questions-for-the-redesign)) |
| "As the apps see it" ([§7.6](#76-as-the-apps-see-it)) | Anyone who can see the agent |
| Release task, Pause, Stop | Board owner |
| Follow an agent | Any board member |
| Reporting endpoints | The claiming agent's token, on a board it can modify |
| Session signal endpoint | Any token that is not read-only, on its own board, if the board is not read-only |

**Plan.** Decided on 2026-12-10: the live view is **free on every plan** (decision 1). This covers attribution, the heartbeat, session signals, the live cards, the panel, the wall view and Follow. There is no `:live_agent_view` plan feature, no `Plans.check_board/3` call on the reporting endpoints and no `LockedFeature` on `/agents`. Unlike the other items in *Agent controls and approvals*, it is aimed at everyone who runs agents. It has no feature flag either: each phase is released to every user when it is complete ([§23](#23-phased-delivery), decision 20).

---

## 18. Relationship to the Stop switch

The Stop switch ("pause every agent on a board at once") needs a way to tell agents to stop. The live view provides it:

- The activity endpoint's response carries an optional `directive`: `null`, `"pause"` or `"stop"`.
- Plugins check it on every report (at least every 60 seconds through heartbeats) and, on `pause`, finish the current step, record a `paused` event and wait; on `stop`, unclaim and end the loop.
- The live panel and wall view host **Pause after this step**, **Stop now** and **Resume** for one agent; the board header hosts the board-wide switch.

If the Stop switch is built before or with this item, these controls appear from the start. If not, the `directive` field ships as always-`null` so plugins already handle it.

---

## 19. Agents on older plugins

Agents that send no activity events still appear:

- Their card shows the existing status and the existing 60-minute stuck rule, labelled "No live reporting — update the Stride plugin".
- `claimed_by_agent` still works, because it is set by the claim endpoint. So do the roster rules that need only the claim: subagent roll-up, counting by claim and the Review rule ([§13.3](#133-roster-rules)).
- Each hook's final outcome is read from the `*_result` fields and recorded as a `result_payload` outcome event ([§11.3](#113-hook-runs)), so the hooks list fills in once a claim or completion arrives, just not live. Their output is not shown.
- The panel shows the step tracker from `workflow_steps` after completion, the same data the task view's workflow-steps section shows today (`workflow_steps_section.ex`).

---

## 20. Telemetry

Declared in `Kanban.Telemetry.Catalog` with `metrics` and `persist`, emitted through `Kanban.Telemetry.emit/3`, tested with `attach_telemetry/2`, and added to the event reference in [Telemetry](../telemetry.md):

| Event | Measurements | Metadata |
|---|---|---|
| `[:kanban, :api, :agent_activity_recorded]` | `count` (events accepted) | `step`, `state` |
| `[:kanban, :api, :hook_outcome_recorded]` | `count`, `duration_ms` | `hook`, `status`, `source` |
| `[:kanban, :agent_activity, :redacted]` | `count` | `kind` |
| `[:kanban, :agent_activity, :retention_swept]` | `events`, `sessions` | — |
| `[:kanban, :api, :agent_session_signal_recorded]` | `count` | `activity` |

No agent names, task titles or commands in metadata.

---

## 21. Translations, dark mode and docs

- No feature flag (decision 20). Each phase of [§23](#23-phased-delivery) is released to every user when it is complete, so each one must be complete and useful on its own.
- Every visible string through `gettext`, including step names, signal states, hook states and aria labels; run `mix gettext.extract --merge` for all locales.
- The failing command uses the existing monospace and surface tokens; signal colours use the existing status tokens, with icons and text so colour is never the only signal; verified with `mix dark_mode.scan` and in both themes per [the dark-mode contract](../dark-mode-contract.md).
- The step tracker and hooks list have accessible names; the hooks list announces a hook's start, pass and failure through a polite live region.
- Docs:
  - API pages for the two new endpoints, the API README table, OpenAPI and `EndpointDocs`.
  - A user page, `docs/live-agent-view.md`: what each element means, why hook output is not shown, retention.
  - Agent-facing: `docs/AI-WORKFLOW.md` and `docs/AGENT-HOOK-EXECUTION-GUIDE.md` describe live reporting and the 409 handling.
  - A Resources how-to, "Watch your agents work".
  - The page redesign ([§4.1](#41-what-leaves-the-page)) touches two existing Resources how-tos, both in `resources_live/how_tos/agents_and_planning.ex`:
    - "Watching your agents" describes Delivery trends, Delivery Health and "Why targets are at risk" on `/agents`. It loses all three.
    - "Planning With Targets" gains the at-risk section of the target page.
  - `CHANGELOG.md` under `[Unreleased]`, mirrored in `priv/changelog/body.html`; ROADMAP status.

---

## 22. Testing strategy

### 22.1 Unit tests

| Module | Cases |
|---|---|
| `Liveness` | Each state at and around its thresholds; Failed overriding Active; no task held; clock skew. |
| `Steps` | Full workflow; skipped explorer and planner; inferred Implementation; review gate present and absent; `after_doing` retries as attempts #2 and #3; a timed-out hook; legacy task built from `workflow_steps` and `*_result` outcomes. |
| `Redactor` | Each credential shape in a reason and in a failing command, such as `curl -H "Authorization: Bearer stride_…"`; `KEY=value` arguments; no false positives on ordinary commands such as `mix credo --strict`; audit event without the matched text. |
| `ActivityEvent` changeset | Vocabulary, lengths, durations, batch size; `attempt` and `failed_command` only on hook steps; `failed_command` over 200 characters refused. |

### 22.2 API tests

- Claim holder can report; another token on the same board gets `409 not_claim_holder`; after unclaim `409 claim_released`; after expiry `409 claim_expired`.
- The claim returns `claim_id`; a report with a missing claim id, or the id of an earlier claim of the same task, gets `409 not_claim_holder`; a report whose `agent_name` differs from the claimer's is accepted with the right claim id.
- Read-only token and read-only board refused. A free board is accepted.
- Length, count and rate limits with `Retry-After`.
- `*_result` payloads on claim, complete and mark_reviewed record a `result_payload` outcome when no live event exists for that hook and attempt, do not duplicate a live one, and store none of the output they carry.
- Claim extension behaviour, if adopted.
- `claimed_by_agent` set on claim, cleared on unclaim and on `ClaimRelease`.
- Docs coverage for every new route.

### 22.3 LiveView tests

- Cards show step, strip, last hook outcome and signal; ordering by state.
- A broadcast updates one card without re-running the roster query.
- The hooks list shows each attempt with its state and duration, and a failed one's command, to any member who can see the board, read-only members included. No hook output appears anywhere on the page.
- Release task by owner; refused for others.
- Wall view layout and ordering; phone width shows one column, with Latest activity below the cards.
- The wall's stat cards show the roster's numbers for the same boards. A status pill changes the cards and the idle strip and leaves the counts and Latest activity alone; the board filter changes them all.
- Latest activity lists steps, hooks, claims, moves to Review and completions, newest first, at most 10, and never a heartbeat or a task on a board the viewer cannot see.
- A session between tasks has a card, and an idle agent that is not dormant is in the idle strip.
- Legacy agent shows the "No live reporting" label and the old stuck rule.
- Locale rendering and telemetry events.
- `/agents` renders no delivery trends, delivery health, at-risk explainer, cycle time or time-range menu, and no longer loads them. A roster card still names its task's target, and the roster is in the live ordering.
- The target page shows an at-risk target's stalled goals, the agents stalling them, its estimate past the date and its predecessor. A target that is not at risk shows no such section. Reassign and Reprioritize work there for a permitted viewer and render for no one else.

### 22.4 Plugin tests

Hermetic tests in each port: a stub server receives activity posts, hook outcomes included, in the right order, and never a command's output; a heartbeat goes out between the commands of a long hook; a failing or slow server never fails or slows the hook beyond the timeout; `409` responses reach the agent as a stop message; `STRIDE_LIVE_REPORTING=0` sends nothing; `.sh` and `.ps1` produce identical requests.

### 22.5 Exploratory checks

- Explore a hook retried several times while two viewers watch, to find attempts shown out of order, duplicated or stuck as running.
- Explore failing commands holding tokens, ANSI codes, very long arguments and non-UTF-8 bytes, to find leaks or broken rendering.
- Explore an agent losing network mid-hook, to find hooks left showing as running and how Silent appears.
- Explore releasing a task while its agent is in `after_doing`, to find how quickly and clearly the agent stops.

### 22.6 Roster and contract tests

- A task in Doing counts for its claimer, not its creator; a task with no `claimed_by_agent` keeps today's rule.
- Two tasks claimed under one name and owner count as two working and give one agent two current tasks.
- A subagent's claim and completions roll up to the base name, and no row is dropped for having a parenthesised name.
- The app's Now count, the app's Agents tab and the web header agree for the same scope.
- A task two hours in Review sets neither Stuck nor Silent.
- With only the early heartbeat shipped, a task that has sent a heartbeat for its current claim sets `stuck` after 30 minutes of silence, not after 60 minutes of age. A task with no heartbeat keeps the 60-minute rule. `GET /api/me/agents` reflects both through its existing `stuck` and `last_active_at` keys.
- A three-hour task with heartbeats is never Stuck or Silent; without them a live-capable agent turns Silent at the threshold and a legacy one Stuck at 60 minutes.
- Last active follows the last signal.
- A session signal with no claim makes its agent Between tasks and counted as Working, not Idle and not in `Kanban.Agents.Idle`. Past the Silent threshold it is Idle again. A claim by the same token ends it at once. Two session keys under one token are two sessions. The raw session id never reaches the server, and the session key never reaches the apps.
- The "As the apps see it" section shows the same values `GET /api/me/agents` returns for the viewer, for an agent with two current tasks, a subagent's claim and a session between tasks.
- A heartbeat leaves the task's `updated_at` alone and sends no board broadcast.
- `GET /api/me/agents` keeps every existing key (`open_api_contract_test.exs`) and never returns two entries with one owner and name.

---

## 23. Phased delivery

Re-sequenced on 2026-12-10 (decisions 20 and 21). The work is cut into thirteen phases. Each one is a thin slice through the server, the Stride plugin and the screen where it needs them, and each is **released to every user as soon as it is complete**. There are no feature flags: a phase is not finished until it is useful on its own.

**Every phase includes** its tests, its strings in every locale, both themes, its docs (API pages, the user docs and Resources how-tos it changes), its telemetry and its `CHANGELOG.md` entry under `[Unreleased]`, mirrored in `priv/changelog/body.html`. There is no separate docs phase.

**Order.** Phases 1 and 3 can be built side by side. Then 2, 4, 5, 6, 7, 8 and 9 in that order. Phases 10 to 13 follow 9 in any order, except that 11 and 12 need 10.

**Server before plugin.** In a phase that needs the plugin, the server part is released first. A plugin that reaches a server without the endpoint gets a `404`, which is never fatal ([§12](#12-plugin-changes)). Users must update the plugin for each plugin release, so the plugin work of Phases 5 and 6 goes out as one stride release, and that of Phases 7 and 8 as another.

| Phase | Users get | Needs |
|---|---|---|
| 1. Correct roster | The right agent on each task, subagents under their parent's name, Working counted by claim, Review never Stuck; the web page and both apps agree | Server only |
| 2. As the apps see it | The agent's entry as the apps receive it, in the agent panel | 1 |
| 3. Why a target is at risk | The at-risk reasons and the interventions on the target page | None |
| 4. A page about agents | `/agents` without the delivery sections, in the live ordering | 3 |
| 5. Heartbeat | A healthy agent on a long task is no longer Stuck; releasing a task stops its agent | 1, plugin |
| 6. Between tasks | A session running `after_review`, `after_goal` or a retro shows as working | 5, plugin |
| 7. Current step | Each card shows the workflow step and time in it | 6, plugin |
| 8. Hook outcomes | A Failed state and the last hook outcome on each card | 7, plugin |
| 9. Live agent panel | Step tracker, hooks list, activity log, full page and replay | 8 |
| 10. Quiet and Silent | The signal light; Stuck becomes Silent on the web | 9 |
| 11. Mobile | Step, signal and Between tasks in both apps | 10, app releases |
| 12. Wall view | A page for a second screen: a grid of tiles first, then the counts, pills, activity and idle agents of [§8](#8-the-wall-view) | 9, 10 |
| 13. Actions | Release task, comment, follow an agent | 9 |

### Phase 1 — Correct roster

Server only; no plugin or app release. It fixes the first two rows of [§3.4](#34-observed-on-2026-12-09), and the apps pick it up because they render what the server sends ([§13.4](#134-the-mobile-apps)).

1. Add `claimed_by_agent` and `last_signal_at` ([§14.1](#141-claimed_by_agent-on-tasks)); set `claimed_by_agent` on claim, clear it on unclaim and claim release; return the claim's `task_claims` id as `claim_id`.
2. Use `claimed_by_agent` in the roster, feed and detail panel.
3. Roll subagent names up to their base name and stop hiding them ([§13.3](#133-roster-rules)).
4. Count Working by claim, through one function for the web header, the app's Now count and the app's Agents tab; add `current_tasks` and `via` to `GET /api/me/agents` ([§13.4](#134-the-mobile-apps)).
5. Stop counting a task in Review toward Stuck; Last active includes `last_signal_at`.

### Phase 2 — As the apps see it

Asked for to diagnose the wrong agent states found in the apps (question G of [§4.3](#43-open-questions-for-the-redesign)).

6. The "As the apps see it" section ([§7.6](#76-as-the-apps-see-it)) in the agent detail panel `/agents` has today. It moves into the live agent panel in Phase 9.

### Phase 3 — Why a target is at risk

Decided on 2026-12-10 ([§4.1](#41-what-leaves-the-page)). Independent of the reporting channel; it can be built alongside Phase 1. The target page gains the at-risk reasons before `/agents` loses them, so no release shows them on neither page.

7. The target page's "Why this target is at risk" section, for one target. It shows the stalled goals, the agents stalling them, an estimate past the date and the predecessor. It carries Reassign and Reprioritize with their dialogs and undo.
8. "Planning With Targets" in the Resources how-tos gains the section.

### Phase 4 — A page about agents

Released after Phase 3.

9. `/agents` without the trends band, health band, explainer, cycle time and time-range menu, and without their loads. The page keeps the agent counts and today's tiles. A roster card names its task's target from the goal. The roster takes the live ordering of [§6](#6-live-roster-cards), with the states that exist by then.
10. "Watching your agents" in the Resources how-tos loses the three sections. The success rate is dropped, not moved (question A).

### Phase 5 — Heartbeat

Brought forward on 2026-12-10. The mobile apps are where wrong agent states are being found ([§3.4](#34-observed-on-2026-12-09)). The heartbeat fixes the one Phase 1 cannot: an agent shown as Stuck while it works on a task longer than an hour. It needs `claim_id` and `last_signal_at` from Phase 1, and none of the tables or screens.

11. `POST /api/tasks/:id/activity` accepting `heartbeat` only. It applies:
    - the claim-holder rules of [§11.1](#111-common-rules);
    - a new rate-limit surface;
    - writing `last_signal_at` as [§14.1](#141-claimed_by_agent-on-tasks) says, with no event rows.

    The response carries `directive: null` (decision 5). Any other step is refused with `422 invalid_event` until Phase 7. The endpoint is documented in its API page, the API README table, the OpenAPI file and `EndpointDocs`.
12. The claim extension, with `409 claim_released` and `409 claim_expired` (decision 4).
13. The liveness rule. A task whose current claim has sent a heartbeat sets the existing `stuck` flag after 30 minutes without a signal, the Silent threshold of [§10.1](#101-signal-states), instead of 60 minutes after its newest timestamp. A task with no heartbeat keeps the 60-minute rule.

    Every reader of the flag follows with no screen or app change: the web header and roster, the target page's at-risk section, `GET /api/me/agents` and both apps. The names Silent and Quiet and the signal light come in Phase 10 (decision 14).
14. The stride plugin (Claude Code). It adds:
    - the heartbeat, with its all-tool registration ([§12](#12-plugin-changes));
    - the claim id, read from the claim response;
    - `409` surfaced to the agent as a stop message;
    - `STRIDE_LIVE_REPORTING=0`.

    The `.sh` and `.ps1` hooks change in lockstep, with hermetic tests. The heartbeat part of `stride/docs/porting-live-reporting.md` is written here.
15. The `[:kanban, :api, :agent_activity_recorded]` telemetry event ([§20](#20-telemetry)), and the heartbeat and `409` handling in `docs/AI-WORKFLOW.md` and `docs/AGENT-HOOK-EXECUTION-GUIDE.md`.

### Phase 6 — Between tasks

Added on 2026-12-10 (decision 10). A session running `after_review`, `after_goal` or a retro stops showing as Idle ([§11.5](#115-session-signals)).

16. The `agent_sessions` table ([§14.4](#144-agent_sessions)), `POST /api/agent_sessions/signal` with its rate limit, and its API page, README row, OpenAPI entry and `EndpointDocs`. Also the `agent_session_signal_recorded` telemetry event (named for the catalog's past-tense rule), and an Oban cron job that deletes stale rows. The job becomes part of the retention worker in Phase 7.
17. The roster rules: Between tasks counted with Working and not Idle, including in `Kanban.Agents.Idle`. On `GET /api/me/agents` this adds `between_tasks`, and `agents_working` counts these sessions.
    - On `/agents`: the session's card and "of which N between tasks" in the header.
    - In the apps: the count changes with no release. Showing the session itself comes with Phase 11.
18. The stride plugin's session signal, in `.sh` and `.ps1`, with hermetic tests. Phases 5 and 6 go out in one stride release.

### Phase 7 — Current step

19. The `agent_activity_events` table ([§14.2](#142-agent_activity_events)) with `attempt`, `failed_command` and `source` from the start, the `Kanban.AgentActivity` context and `Steps`.
20. The activity endpoint widened from heartbeats to the workflow steps, storing events.
21. The retention worker: activity events after 30 days, and the stale session rows of Phase 6.
22. Each live roster card shows the current step and time in it ([§6](#6-live-roster-cards)); an agent that sends no events shows "No live reporting — update the Stride plugin" ([§19](#19-agents-on-older-plugins)).
23. The stride plugin's step events ([§12](#12-plugin-changes)), and the dispatcher's name passed to the task runner. The step part of `stride/docs/porting-live-reporting.md`.

### Phase 8 — Hook outcomes

24. Hook outcomes in activity events: the hook steps, `attempt`, `failed_command` and `timed_out`, with the `Redactor` ([§11.3](#113-hook-runs), [§16.2](#162-redaction)).
25. Record the `*_result` payloads and the stored `after_goal` result as outcomes, without their output.
26. The Failed state and the last hook outcome on each card ([§6](#6-live-roster-cards)).
27. The stride plugin's hook outcomes, with a heartbeat between hook commands. Phases 7 and 8 go out in one stride release.

### Phase 9 — Live agent panel

28. The live agent panel ([§7](#7-the-live-agent-panel)): header, task card, step tracker, hooks list and activity log, inline from the roster and as the full page `/agents/live/:agent_key` ([§5](#5-where-it-lives)), with the replay of earlier tasks.
29. The `{:agent_activity, payload}` broadcast and stream updates ([§15](#15-live-delivery-to-the-browser)).
30. "As the apps see it" moves into this panel.
31. The user page `docs/live-agent-view.md` and the Resources how-to "Watch your agents work" ([§21](#21-translations-dark-mode-and-docs)).

### Phase 10 — Quiet and Silent

32. The signal light, the names Active, Quiet and Silent, Silent replacing Stuck on the web ([§10](#10-signals-and-liveness)), the 15-second tick, the header counts and the status filter.

### Phase 11 — Mobile

33. The signal, step and between-tasks fields in the contract and on `me:agents`, both apps' Agents screens, and their strings in all seven locales ([§13.4](#134-the-mobile-apps)). Released with an app release of each app.

Moved on 2026-12-16 to the mobile 1.1 release stream: it is not built as part of this effort. Its details are in [§21.1 of the mobile design](NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md#211-the-live-agent-view-in-the-apps-11).

### Phase 12 — Wall view

34. `/agents?view=wall`: one tile per claimed task ([§8](#8-the-wall-view)).

Follow-up decided on 2026-12-22, to match the approved visual design. It needs no plugin release, and each part is useful on its own:

- the title row, with the board filter and the Roster / Wall toggle at the upper right;
- the status pills;
- the fleet card and the Today card;
- the Latest activity panel, and the query it reads;
- a card for each session between tasks;
- the idle strip;
- the goal and target on each tile;
- the user page, the how-to and the changelog.

### Phase 13 — Actions

35. Release task, Comment on task and Follow an agent, with its notifications ([§9](#9-what-a-user-can-do)).

### Alongside: the other plugins

36. stride-gemini, stride-copilot, stride-codex, stride-opencode and stride-pi, two releases each:
    - after Phase 6: the heartbeat, session signal, claim id and `409` handling;
    - after Phase 8: the workflow steps and hook outcomes.

    Until a port sends heartbeats, its agents keep the 60-minute rule. Each port's release is useful to its own users as soon as it ships.

### Alongside: the Stop switch

The Stop switch stays its own roadmap item ([§18](#18-relationship-to-the-stop-switch)). The plugins handle its `directive` field from Phase 5.

Questions A to H of [§4.3](#43-open-questions-for-the-redesign) are answered. Any requirement still found for the page may add, change or drop items in Phases 7 to 13 before they are decomposed.

---

## 24. Decisions needed

Every decision below was made by the product owner on 2026-12-10.

| # | Decision | Answer |
|---|---|---|
| 1 | Plan: Organization only, or free? | **Free on every plan**, the whole live view included ([§17](#17-permissions-and-plans)). |
| 2 | Who sees hook output? | **No one: it is not sent** (decision 19). The earlier answer, board owners and members with modify access, no longer applies. Hook outcomes are visible to anyone who can see the board ([§17](#17-permissions-and-plans)). |
| 3 | Retention | Activity events, hook outcomes included, 30 days, excluded from exports. There are no hook runs to keep (decision 19). |
| 4 | Should activity extend the 60-minute claim? | **Yes, and enforce it:** expiry becomes "60 minutes without a signal", answered with `409 claim_expired` ([§11.2](#112-activity-events)). |
| 5 | Build the Stop switch's `directive` channel now? | **Yes:** ship the field as always-`null` now so plugins handle it; build the switch as its own item. |
| 6 | Signal thresholds | Active under 2 minutes, **Quiet 2–30, Silent over 30**; configurable. 30 rather than 20, so simulator and emulator test runs outside a hook do not flag a healthy agent ([§10.1](#101-signal-states)). |
| 7 | Subagents: hidden (W3046) or rolled up? | **Rolled up** to the base name, with "via …" beside the task. |
| 8 | Does a task in Review count toward Stuck? | **No.** The wait is the reviewer's. |
| 9 | One card per name, or per claim? | **One agent per name and owner, one live card per claimed task**, Working counted by claim. Session keys exist only for sessions between tasks (decision 10). |
| 10 | Show a session between tasks as working? | **Yes, in this design:** a session signal ([§11.5](#115-session-signals)), shown as **Between tasks** and counted with Working, not Idle. |
| 11 | Stored output size per run | **Not applicable:** no output is stored (decision 19). |
| 12 | Per-project opt-out for reporting | **Yes**, `STRIDE_LIVE_REPORTING=0`. |
| 13 | Live panel as a full page or inline only | **Both:** inline from the roster, full page at `/agents/live/:agent_key` for sharing. |
| 14 | Does the early heartbeat rename Stuck to Silent? | **No.** It changes the rule behind the existing `stuck` flag, so the web page and both apps are right with no screen or app release. The names change in Phase 10. |
| 15 | Delivery trends and delivery health on `/agents`? | **Removed.** Trends are on the Metrics page; target health and the reasons a target is at risk move to the target page ([§4.1](#41-what-leaves-the-page)). |
| 16 | When does the heartbeat ship? | **Phase 5**, after the roster fixes, the apps' view and the move of the delivery sections, and before the rest of the live view ([§23](#23-phased-delivery)). |
| 17 | The rest of the page redesign | Questions A to H of [§4.3](#43-open-questions-for-the-redesign) are all answered. |
| 18 | Is the heartbeat free? | **Yes**, like attribution: it corrects what the page and apps already show (and decision 1 later made everything free). |
| 19 | Send hook output? | **No; outcomes only** (question H of [§4.3](#43-open-questions-for-the-redesign)). Each team's hooks differ, so the output is rarely useful to anyone but the agent, and it risks leaking secrets. The plugins send each hook's attempt, result, duration and failing command ([§11.3](#113-hook-runs)). |
| 20 | Feature flags? | **None.** Each phase is released to every user as soon as it is complete ([§23](#23-phased-delivery)). |
| 21 | How is the work sequenced? | **Thirteen phases, each a release with value of its own** ([§23](#23-phased-delivery)), replacing the server, screens and plugins phases. |
