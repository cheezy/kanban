---
date: '2026-12-01T09:00:00-05:00'
draft: false
title: 'From Tasks to Programs: How Stride Organizes Work'
tags: ["AI", "Agile", "Continuous Delivery"]
author: cheezy
slug: 'stride-hierarchy'
description: "Tasks, Goals, Boards, Workspaces, Targets and Programs: how Stride organizes work from one task up to a launch across teams, with estimates from finished work."
---

When I started building [Stride](https://stridelikeaboss.com) it was a kanban board, and the only thing on the board was a Task. That was enough while I was one developer working with a couple of AI agents. It stopped being enough the moment the questions changed from "what is the agent working on?" to "will the web release be ready by the middle of January?" and then "will the whole launch land on time?"

Answering those questions took a few more levels. This post walks through every level, from the bottom to the top, and explains what each one is for.

![The Stride hierarchy: Tasks inside Goals, Goals on team Boards, Boards in a Workspace, Goals grouped into Targets, and Targets grouped into a Program](/img/stride-hierarchy.png)

There are really two stacks in that picture. The first is about _where work lives_: Tasks belong to Goals, Goals sit on Boards, and Boards live in a Workspace. The second is about _when work needs to be done_: Targets gather Goals toward a date, and Programs gather Targets. The two stacks meet at the Goal.

## Tasks

A Task is one unit of work. It is the thing an agent claims, implements and hands back for review. I have written about [what goes into a Task](/post/what-is-a-task/) before, so I won't repeat it all here. The short version is that a Stride Task carries much more than a title: the key files to change, the patterns to follow, the pitfalls to avoid, acceptance criteria, and a testing strategy. That detail is what lets an agent start working with context instead of spending hours rediscovering it.

A Task is either _work_ (something new) or a _defect_ (something broken). Either way, it should be small enough to finish in one sitting.

## Goals

A single Task rarely delivers anything a customer would notice. That is the job of a Goal.

**A Goal is a deliverable made up of Tasks.** It describes an outcome, something you could demo or ship, and its Tasks are the steps it takes to get there. "Ship web onboarding" is a Goal. "Add the welcome screen", "Send the confirmation email" and "Track the first sign-in" are its Tasks.

Goals are how most work arrives in Stride. When I finish a brainstorming session with my agent using the [Stride Ideation Plugin](https://github.com/cheezy/stride-ideation), I ask it to break the plan into Goals and Tasks and upload them in one batch. The agent can set dependencies between the Tasks at the same time, so Stride knows the order they have to happen in.

A Goal's progress is simply how many of its Tasks are done. Open a Goal and you see each of its Tasks, grouped by the column it is in, along with who is working on it.

![A Goal page showing six of eight Tasks complete](/img/hierarchy-goal.png)

## Boards

A Board is where a team does its work, and **I think of each Board as one team**. It holds that team's Goals and Tasks and moves them through Backlog, Ready, Doing, Review and Done. The people on the team and the agents they control all work from the same Board.

Across the top of the Board, Stride shows every active Goal with a progress bar, so the team can see at a glance which deliverables are nearly done and which have barely started.

![A team Board with its active Goals across the top and Tasks moving through the columns](/img/hierarchy-board.png)

A Board answers the team's questions well: what is ready, what is in progress, and what is waiting for review. It does not answer questions about anything bigger than the team.

## Workspaces

Most software isn't built by one team. A product might have a web team, an iOS team and an Android team, each with its own Board.

**A Workspace is a group of Boards whose teams are working on the same software.** It gives those teams a shared home: the people who manage the Workspace decide who belongs to it, and metrics can be viewed across all of its Boards rather than one at a time.

Workspaces are part of the Organization plan. An Organization can have as many Workspaces as it needs, usually one per product or product area, and everyone in the Organization switches between the Workspaces they belong to from the side navigation.

## Targets

Now we get to the question that started all this: _will it be done on time?_

**A Target is a group of Goals that you want to complete by a specific date.** You give it a name and a date, then add the Goals that have to be finished by then. The Goals don't have to come from the same Board. "Web Release" might need Goals from the web team's Board and from the team that owns the shared sign-in service, and the Target follows them all.

Every Target has one of four statuses:

- **Complete**: every Goal is done.
- **Missed**: the date has passed and it isn't complete.
- **At-risk**: the work is falling behind, or the estimate lands after the date.
- **On-track**: anything else.

![The Web Release Target: due January 15, estimated to finish December 7, and on track](/img/hierarchy-target.png)

### Estimates that come from real work

The part of Targets I'm most pleased with is the estimate, because nobody has to guess it.

Stride already knows how much work its teams finish. Every night it counts how many Tasks were completed on each Board that day. To estimate a Target, it takes the Boards behind the Target's Goals and their daily counts for the last 90 days, and runs a **Monte Carlo simulation**. The simulation plays out the future one day at a time. For each simulated day, it picks one of those 90 real days at random and assumes the teams finish that many Tasks again. When the simulated work runs out, that simulated future has a finish date.

One possible future isn't a forecast, so Stride plays out 1,000 of them. Some are lucky and some aren't. The estimate is the date by which **50 of every 100** simulated futures are finished: the middle of the range, with half of the futures finishing earlier and half later. That is the estimated completion date.

Working from real days keeps the real variation in: the days nobody finished anything, and the days three agents finished at once. And because Stride counts Tasks finished per day rather than how long each one took, it sees work done in parallel. A Board where many agents work at the same time gets a forecast that reflects that.

Here is how it works with some numbers. Suppose that over the last 90 days these teams finished nothing on 45 days, one Task on 30 days, two on 12 and three on 3. That is 63 Tasks in 90 days, about 0.7 a day.

- **Web Release** has 3 Tasks left. Starting from December 1, 50 of every 100 simulated futures finish by **December 7**, well before its January 15 date. It is on track.
- **Partner API v2** has 12 Tasks left. 50 of every 100 simulated futures finish by **December 23**. Its date is December 20, so Stride marks the estimate **Slipped** and the Target **At-risk**.

Nobody typed in an estimate, a velocity or a story point. Stride runs the forecast again a minute after a Task in the Target is finished, and every hour in any case. If the team speeds up, the estimate gets earlier. If new Tasks are added to a Goal, it gets later. And if the Boards haven't finished any Tasks in the last 90 days, Stride shows no estimate at all rather than inventing one.

A Target can also be **At-risk** before the estimate slips. Stride compares the share of work that is done with the share of time that has passed since the Target was created. If the work trails the calendar by more than 15 percentage points, the Target is at risk even when the estimate still looks fine.

## Programs

The last level is for the biggest efforts. A launch often needs several Targets to land together: the web release, the iPhone release and the Android release all have their own dates, but what the business really cares about is whether _the launch_ happens.

**A Program is a group of Targets.** It has its own name and date, and it shows one status, one progress bar and one estimate for everything inside it.

![The Mobile Launch Program with its three Targets and a pooled estimate of January 2](/img/hierarchy-program.png)

A Program doesn't hold Goals or Tasks of its own. Its numbers come from every Goal of every Target in it, pooled together as if they were one large Target: each Board's daily counts are used once, and all the remaining work is added up. That pooling matters. Take the Mobile Launch Program, whose three releases are built by the same teams, with the same history as above. On their own, Web Release estimates December 7, Android Release December 11 and iOS Release December 16. But each of those forecasts assumes the teams work on that release alone. Together the three have 16 Tasks left, and 50 of every 100 simulated futures finish them by **December 30**. That isn't a bug. Each Target on its own looks fine, but the releases compete for the same people. A Program shows you the total you would otherwise have to work out in your head.

A Target can be in only one Program at a time, so its work is never counted twice. And Programs don't nest: a Program holds Targets and nothing else, which keeps the hierarchy easy to reason about.

## Seeing it all in one place

All of this comes together on the Boards page. Programs are at the top, Targets are below them, and the team Boards are underneath. Each Program and Target shows its date, its estimate, its status and its progress.

![The Boards page with Programs, Targets and team Boards](/img/hierarchy-boards-page.png)

On the Organization plan, Stride also emails the owner of a Target or Program when it becomes at risk or misses its date, so nobody has to keep checking this page to find out.

## Why it is built this way

Each level answers a different question for a different person:

| Level | Question it answers | Who usually asks |
| --- | --- | --- |
| Task | What exactly needs to be done? | The agent doing the work |
| Goal | Is this deliverable finished? | The team |
| Board | What is the team working on right now? | The team |
| Workspace | How are all the teams on this product doing? | Engineering leadership |
| Target | Will these Goals be done by the date? | Product owners |
| Program | Will the whole launch land on time? | Everyone |

The important thing is that only the bottom level takes any effort to maintain. Teams and agents create Tasks and finish them, exactly as they would anyway. Everything above that, the progress, the statuses and the estimates, is calculated from that work. Nobody has to fill in a status report, because the work _is_ the status report.

If you want to try this yourself, the [Planning With Targets](https://stridelikeaboss.com/resources/planning-with-targets) and [Planning With Programs](https://stridelikeaboss.com/resources/planning-with-programs) guides walk through setting up each level step by step.
