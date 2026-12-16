---
date: '2026-12-16T09:00:00-05:00'
draft: false
title: 'Stride for iPhone and iPad: Keep Your Agents Working From Anywhere'
tags: ["AI", "Stride", "Continuous Delivery", "iOS"]
author: cheezy
slug: 'stride-ios-app'
description: "The Stride app for iPhone and iPad is in the App Store. It tells you when an agent is waiting on you, lets you review its work and approve it with Face ID, and keeps your Ready column full. With continuous mode, your agents keep working while you're away from your desk."
---

The Stride app for iPhone and iPad is in the App Store. For me this is the biggest release since Stride began, because it changes where I need to be for my agents to keep working.

A [Stride](https://stridelikeaboss.com) agent doesn't need much from me. It claims a task, builds it, runs the project's checks, has its work reviewed and completes it. With [continuous mode](/post/stride-continuous-mode/), it doesn't even stop when the Ready column is empty or a task needs my review. It waits, and picks up again within seconds of me adding a task, and within a minute of me deciding a review.

That left one thing tying me to my desk: the decisions only a person can make. An agent waiting on my review was waiting on me getting back to my laptop. An agent that gave a task back with a question sat idle until I saw it. A Ready column that ran dry at four in the afternoon stayed empty until I opened the board.

The app takes those decisions to wherever I am. An agent running in continuous mode on my machine or in the cloud, and the app in my pocket, together keep the work moving all day.

## What the app is for

The app is for the people who own, work on and review boards. It isn't for agents: they keep using the API with their own tokens, and the app never uses one.

It does three things:

- tells you when an agent is waiting on you;
- lets you review an agent's work and approve it with Face ID, or send it back with changes;
- keeps each board's Ready column full, so idle agents always have work.

It doesn't try to be the whole of Stride on a small screen. You still write tasks up, edit them and manage your Organization on the web. The app covers the moments when an agent is held up until a person acts.

## Now: what is waiting on you

The first tab, **Now**, lists every decision an agent is waiting for, sorted by how much each one holds up. The header says how many decisions wait on you, how many tasks they hold up and how many agents are working.

![The Now tab in light and dark appearance. A review card for W2701 shows the agent and its four reviewer verdicts, and a Claim expired card sits below it](/img/ios-app-now.png)

Each card is one kind of decision:

- **Review**: an agent finished a task that needs your review. The card shows the reviewer's four verdicts (Acceptance, Tests, Patterns and Security) and the first failed verdict's note.
- **Released by agent**: an agent gave a task back, with its reason. You can reply right there.
- **Claim expired**: an agent held a task for an hour with no update, and the task went back to Ready.
- **Goal hook failed**: every task in a goal is done, but its `after_goal` hook failed.
- **Ready is empty**: a board has no work in Ready while an agent is idle.

A card leaves by itself when its cause clears, for example when another reviewer approves the task or an agent claims the released one. When nothing is waiting, Now says so: "Nothing is waiting on you. Your agents have what they need." That's my favourite screen in the app.

## Reviewing an agent's work

Review is the reason I wanted the app in the first place. In continuous mode, a task that needs review waits in Review until I decide. Every minute it waits, the tasks that depend on it wait too.

The review screen shows what Stride's reviewer found before it shows any code: what the agent says it did, the reviewer's verdicts, the results of the project's checks, the security review and exploratory testing, and then the changed files, flagged files first. Tap a file to read its diff, with the reviewer's notes on the lines they're about.

![Three review screens: the review for W2701 with three of four verdicts passed and a Patterns finding, the diff of a flagged file with the reviewer's notes inline, and the Face ID prompt over the review](/img/ios-app-review.png)

When I'm happy, I tap **Approve** and the app asks for Face ID, Touch ID or my passcode. The device then signs the approval with a key it keeps only for approvals, and Stride checks that signature. So an approval needs that device's key as well as my sign-in. There's no swipe to approve and no Approve button on a notification. Approving always goes through the review screen.

A phone is a good place to approve a focused change, and a poor place to read a big one. So a phone can approve a change of up to 10 files and 500 changed lines. A larger change asks you to approve it on an iPad or on the web. You can still request changes on any change from a phone. Stride enforces the limit on the server, so the app can't get it wrong.

Within a minute of my approval, the agent sees the decision, finishes the task, runs the `after_review` hook and goes back to Ready for its next one.

## Talking back to an agent

Not every review ends in an approval. **Request changes** opens a note to the agent. **Add the Patterns finding** copies a failed verdict's note into it, and you can dictate the rest. In continuous mode, the agent picks the note up within a minute, reworks the task and sends it back for review.

![The Request changes sheet with a note about moving a query into the context module, and the Reply sheet answering an agent's question on a released task](/img/ios-app-talk-back.png)

The same goes for a released task. When an agent gives a task back because it needs an answer from a person, **Reply** answers it with a comment on the task. Most of the time that answer is a sentence, and it's the difference between an agent sitting idle until tomorrow and the task being done before I'm home.

## Keeping Ready full

An agent in continuous mode is only as busy as the Ready column. The **Boards** tab shows one board at a time, with how many agents are idle and whether Ready is empty. Tick the Backlog tasks you want agents to pick up, choose whether a person should review each one before it's done, and move them to Ready.

![The Boards tab on a board's Backlog with tasks ticked and a Move to Ready button, and the New task sheet with a board, Work or Defect, a title and one sentence about it](/img/ios-app-boards.png)

The **+** button captures a new idea as a task in a board's Backlog: a title and one sentence about it. It lands in the Backlog on purpose, where agents can't pick it up. I write ideas down when I have them, and write them up properly on the web later.

## Watching the work

The **Agents** tab shows what each agent is doing right now: reviewing, running a hook such as `after_doing`, working, or idle and why. Below that, every open goal shows its progress, one bar per task, coloured by column.

![The Agents tab with four agents and three goals, the Targets list with an at-risk and an on-track target, and a goal's tasks grouped by column](/img/ios-app-agents.png)

The same tab switches to **Targets** and **Goals**. A target shows the same status and estimated finish as on the web, and when it's at risk, **Why it's at risk** says whether the estimate slipped past the date or some of its goals have stuck or dormant agents.

## Notifications that respect your evenings

Notifications are what make the app work away from a desk. When you sign in, the app offers two choices. **Only when it blocks something** is the one I recommend: a push for a review, a released task, an expired claim or a failed goal hook, the moments an agent is held up until you act. **Every event** adds finished reviews and goals, target changes and mentions.

![The notifications prompt with Only when it blocks something chosen and quiet hours on, beside a review notification, a goal hook failed notification and the small and medium Home Screen widgets](/img/ios-app-notifications.png)

Quiet hours hold pushes back overnight. A decision due during quiet hours isn't sent; if decisions are still waiting when quiet hours end, one push tells you how many, such as "3 things waited overnight". So I can leave an agent running in continuous mode at night without my phone waking me up.

A notification only ever shows the kind of event, the task's identifier and title, and counts. It never shows review notes, hook output, code or comment text. An Organization admin can hide titles too, so a locked phone shows "W2701 is ready for review" and nothing more. The Home Screen widget never shows titles at all: it shows how many decisions wait, and the first three by identifier.

## On iPad

On an iPad, Review becomes a workspace: the queue down the side, the task's spec on the left and the changed file on the right. After you decide, **Next** opens the next review in the queue.

![The iPad review workspace: the sidebar, the review queue, the task's spec with its acceptance criteria and verdicts, and a flagged file's diff side by side](/img/ios-app-ipad-review.png)

An iPad can approve a change of any size. With a hardware keyboard, **J** and **K** move through the queue, **F** goes to the next file, **A** approves (still with Face ID) and **R** requests changes. I've found I can get through a morning's reviews on the iPad faster than at my desk.

## Built to be trusted

Approving an agent's work is the decision that lets code reach your main branch, so the app was built with security in mind:

- **The app never sees your password.** You sign in on Stride's own page in a secure browser window, with your Organization's single sign-on and two-step check, and then confirm the device on the web.
- **Every approval needs Face ID, Touch ID or your passcode,** and is signed with a key that never leaves the device.
- **Stride checks your access on every request.** A board outside your Organization never appears in the app.
- **Devices can be revoked.** You can sign a device out from the app or the web, and an Organization admin can revoke a member's device. Revoking signs it out at once and wipes what it kept for reading offline.
- **Every decision is audited.** Each approval and request for changes, from the app or the web, is written to your Organization's audit log with where it was made and the size of the change.

The app follows your iOS appearance, text size and language. It's in English, French, German, Spanish, Portuguese, Japanese and Chinese, like the rest of Stride.

## Getting started

The app works on iOS and iPadOS 17 or later, and it's open to every Stride plan.

1. Install **Stride** from the App Store.
2. Tap **Sign in**, sign in on Stride's page, and choose **Allow** on the confirmation page.
3. Turn on notifications with **Only when it blocks something**, and set quiet hours if you want them.
4. Start your agent with `/stride:work-continuously`.

Then go and do something else. When an agent needs you, your phone will tell you, and you can decide from wherever you are.
