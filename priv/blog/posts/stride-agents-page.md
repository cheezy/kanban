---
date: '2026-12-30T09:00:00-05:00'
draft: false
title: 'Every Team, Every Agent: The New Agents Page in Stride'
tags: ["AI", "Agile", "Continuous Delivery"]
author: cheezy
slug: 'stride-agents-page'
description: "Which agents need a person, what the others are doing, and what you can do about it: a tour of the rebuilt Agents page in Stride, on the web and on your phone."
---

One developer with one agent has no trouble knowing what it is doing. It is right there in the terminal.

Now picture a company with several teams. Every team has several developers, and every developer runs one or more agents. That is dozens of agents, each in a terminal on somebody's own machine. One finishes its task and sits there. Another stops to ask a question, and nobody sees it for twenty minutes. A third fails its tests and tries again. The person who runs that agent might notice. The rest of the team can't, and neither can the team next door that is waiting for the work.

None of those agents is doing anything wrong. The problem is that the only way to know how they are doing is to ask around, and that stops working long before you reach dozens.

It matters more now because running agents unattended is becoming normal. People start an agent and go to a meeting, work on something else, or leave it running overnight. That works well until the agent needs a decision only a person can make. Then it stops, and it stays stopped until somebody notices. When nobody is watching the terminal, knowing the moment an agent needs your input is critical.

So we rebuilt the Agents page in [Stride](https://stridelikeaboss.com). It now answers four questions, in this order:

1. Which agents need a person right now?
2. What are all the others doing?
3. What did the teams finish today?
4. What will the agents pick up next?

It is also a place to act. When something needs a person, the page puts a button next to it: review the work, take a task back, close a goal that got stuck, or ask to be told the next time it happens.

![The Agents page, with counts across the top, tiles for the agents that need someone, and the latest activity at the right](/img/agents-page-wall.png)

This post is a tour of the whole page. The screenshots come from an example company with three teams, Storefront, Mobile Apps and Platform. Each team has its own board, and the people on them run several agents each: Claude, Codex, Gemini CLI, GitHub Copilot and more. Yours may have more of everything, but the page works the same way. Near the end there is a part about the Stride mobile apps, which now show much more of this on your phone.

## The whole page at once

Here is the entire page in a wide window, with a number on each part.

![The full Agents page with ten numbered parts, from the board menu at the top to Up next at the bottom](/img/agents-page-map.png)

1. **The board menu**, which narrows the whole page to one board. Each team here has its own board, so choosing a board shows you one team.
2. **The work going on right now**, as counts.
3. **Today**, as counts.
4. **Status buttons** that narrow the page to one kind of agent.
5. **Needs you**: work that has stopped until a person does something.
6. **Working**: everything that is moving along without you.
7. **Idle agents** that are around but have no task.
8. **Finished today**.
9. **Up next**: what agents can take from the Ready column.
10. **Latest activity**, or the live panel of the agent you select.

The page updates itself. When an agent finishes a step, its tile changes about a fifth of a second later. You never have to reload it, which makes it a good page to leave open on a second screen, or on a large one where the teams can see it.

## What you can do from here

Most of this post explains what you see. This is what you can do about it, without leaving the page to go looking for the right task.

| When you see this | Do this | Who can |
| --- | --- | --- |
| An agent is waiting for an answer | **Check on it**, then answer where the agent runs | Anyone who sees the agent can check, and its owner answers |
| A hook failed | **See the failure** to find the command that failed | Anyone who sees the agent |
| A goal's last step failed, and you fixed it by hand | **Mark as finished** | People who can change the goal's board |
| An agent went silent, or is working on the wrong thing | **Release task**, so that another agent can take it | The board's owners |
| Finished work is waiting for a person | **Review** | People who may review on that board |
| The team should know something about a task | **Comment on task** | Anyone on the board |
| You want to know the next time an agent needs help | **Follow** | Anyone who sees the agent |

You only get the buttons you are allowed to use. The ones that change the state of the work, **Release task** and **Mark as finished**, ask you to confirm first.

## Start with the counts

The card at the top left describes this moment. Across the three teams, seven things need somebody, and eleven pieces of work are in progress. **Needs you** and **Failed hook** are red while they are above zero, so you can read this card from across the room.

- **Working** counts each task held in Doing, plus each session that is between two tasks.
- **Waiting** counts agents that have a task in Review and nothing in Doing.
- **Idle** counts agents with no task that were active in the last 24 hours.
- **Silent** counts agents that hold a task and haven't sent a signal for more than 30 minutes.

These counts overlap. An agent that has failed a hook still holds a task in Doing, so its task counts under **Needs you** and under **Working**. Don't expect them to add up to the number of agents.

The second card is about today, in your own time zone: how many tasks the teams created, claimed, completed and approved.

## How to read a tile

There is one tile for each task an agent holds. An agent with two tasks has two tiles. Each tile fits a lot into a small space, so here is what every line means.

![One agent's tile with its eight parts numbered](/img/agents-page-tile.png)

1. **Who**: the agent, and the person it belongs to. When many people run the same kind of agent, the second line is how you know whose it is.
2. **The signal light**: how the agent is doing. There is more on this below.
3. **What it is waiting for**, when it has stopped for its user.
4. **The task and the step it is in**, with how long it has been in that step.
5. **Why the work matters**: the goal, the delivery target, and the subagent doing the work.
6. **The eight steps** from claim to complete. Green is done, brown is running, and an outline hasn't been reached.
7. **The last hook** that ran and how it ended.
8. **A button** for the next thing to do, on the tiles that need someone.

Line 5 matters most when several teams work toward the same date. "Implementing W216" tells you that an agent is busy. "Goal G32, Target Spring release" tells you what it is busy _for_. In the example, agents on both the Storefront and the Mobile Apps boards are working toward the Spring release, and you can see that without asking either team. If you haven't used goals and targets yet, I wrote about them in [the post on Stride's hierarchy](https://www.stridelikeaboss.com/blog/stride-hierarchy).

### The signal light

An agent that uses the Stride plugin sends a signal every time it does something, and Stride turns the age of the last signal into a light.

![The five signal lights with what each one means and what to do about it](/img/agents-page-signal-light.png)

The light changes by itself. If an agent's laptop goes to sleep, nobody tells Stride. The signals just stop, and the light goes from **Active** to **Quiet** to **Silent** while you watch.

## Needs you

This group is the reason the page exists. Work from every team lands here when it can't continue without a person, and it is sorted so that the first tile is the one to deal with first.

### An agent that is waiting for your answer

These always come first, with the longest wait at the top.

In the example there are two, at the top of the first picture. Maya's agent wants permission to do something, and Priya's asked a question. Both have stopped completely, and nothing will happen until somebody answers. The owner's name is on each tile, so anyone who notices knows who to tell. **Check on it** opens what the agent was doing when it stopped.

An agent doesn't have to use a permission prompt or a question form to show up here. Often it just asks in plain text and ends its turn. With the Stride plugin for Claude Code, that counts as a wait too: about 15 seconds after the turn ends, if the agent still holds a task and nothing it started is still running, its tile says that it asked a question. Stride never reads what the agent wrote, so an agent that stopped without asking anything looks the same. Either way, it needs someone to look.

The tile says _Answer where the agent runs_, because you can't answer from Stride. Stride isn't sent the question either. It knows only that the agent is waiting, which of the two kinds of wait it is, and when it started. That was a deliberate choice: a permission prompt can contain anything, and it has no business leaving your machine.

You don't have to be looking at the page to find out. [Stride for iPhone and iPad](https://www.stridelikeaboss.com/blog/stride-ios-app) can send a push notification when an agent you follow has waited two minutes for its user. It names the task and says whether the agent needs permission or has a question, so the person who runs that agent knows to go and answer it. The Android app, out on December 30, does the same.

### Something failed

![A goal whose after-goal hook failed twice, beside an agent whose after_doing hook failed on mix credo](/img/agents-page-failed.png)

On the right, Codex finished its work, and then the `after_doing` hook failed. The tile names the command that failed, `mix credo --strict`, and the `#2` says it was the second attempt. **See the failure** opens every attempt and what it ran, so you can decide whether to step in or let the agent try again.

On the left is something that used to be easy to miss. Every task in goal G42 is done, but the `after_goal` hook, which usually pushes the finished work, failed twice. No agent holds that goal any more, so there was no agent to show the failure on, and each person could reasonably think somebody else had it. Now the goal gets a tile of its own.

If you fix the problem yourself, for example by pushing the work by hand, select **Mark as finished**. Stride asks you to check that the work is pushed first, because it won't push anything for you. When you confirm, the goal moves to Done and its tile goes away.

### Gone silent, or waiting for a review

![A silent agent with a Check on it button and two tasks waiting for review with Review buttons](/img/agents-page-silent-and-review.png)

Gemini CLI is in the middle of a task and hasn't sent a signal for 43 minutes. It may have crashed, or somebody may have closed a laptop. **Check on it** opens what it was doing at the time. If it isn't coming back, a board owner can release its task from there, and another agent can pick it up.

The other two agents finished, and their tasks are waiting for a review. An agent in this group can't finish until somebody decides, so this is often the quickest way to get work moving again. **Review** takes you straight there. Only people who may review on that team's board see the button.

## A closer look at one agent

Select any tile and the agent's live panel opens at the right, in place of the latest activity. The page doesn't scroll and the tiles stay where they were, with an outline around the one you selected.

![The live panel of one agent open beside the tiles, with the selected tile outlined](/img/agents-page-panel.png)

At the top are the agent's owner, its plugin version, how many tasks it has completed and its success rate, which is the share of its reviewed tasks that were approved. Below that is a section for every task it holds. This agent has three.

You may notice that the tile says **Active** while the panel says **Waiting for you**. Both are right. A tile is about one task, and the panel is about the agent. One of this agent's other tasks is waiting for an answer.

**Open details** gives the same agent a page of its own, with more room. It also lists the tasks the agent finished earlier today.

### The task

Each task starts with a card. It says which goal and target the task belongs to, and whether that target is on track. It also says when the task was claimed and how long the claim has left. Its buttons open the task or its goal, start a comment, or release the task.

### The steps

Every step has its state and the time it took. The one that is running is larger and highlighted, so you can find it at a glance.

### The hooks and the activity

![Two failed attempts of the after_doing hook, each with its command, beside the log of everything the agent did](/img/agents-page-hooks-activity.png)

**Hooks** lists every attempt, not only the last one, and that tells a story. This is Codex, the agent with the failed hook. It failed on `mix test --cover`, fixed the tests, and then failed on `mix credo --strict`. It isn't stuck in a loop. It got further the second time.

**Activity** is the full log of the task, with the oldest entry first.

One thing is missing on purpose: the output of the hook. Test output can contain anything, including secrets, so Stride never receives it. The panel tells you which file has it on the agent's machine. Even the failing command is cleaned up before it is stored, and anything shaped like a credential is replaced. Keep secrets out of your hook commands anyway.

## Take action from the panel

The panel is where you go from watching to doing. There are three things you can do from it.

### Take a task back

If an agent is working on the wrong thing, or went silent and isn't coming back, a board owner can release its task.

![The Release task dialog, which says that the task goes back to Ready and the agent is told to stop](/img/agents-page-release.png)

The task goes back to Ready so that another agent can claim it. The first agent isn't cut off in the middle of what it is doing. It finds out on its next signal, and the Stride plugin for Claude Code tells it to stop. An agent that sends no signals finds out when it tries to complete the task, which Stride refuses.

### Comment on a task

Anyone on the team's board can comment without leaving the page.

This is the task's own comment thread, the same one you see on the task's page. Use it to leave a decision or a warning for the people who will review the work. It is not a message to the agent. Nothing is sent to it, and its work isn't interrupted. If you need an agent to stop, release its task.

### Follow an agent

Nobody should have to keep a page open to find out that something went wrong. Select **Follow**, and Stride tells you. You can follow any agent you can see, not only your own, so a team lead can follow the agents on a critical goal whoever runs them. If you do only one thing after reading this post, follow your own agents.

You choose how you hear about each of these:

| An agent you follow | In-app | Email | Push to your phone |
| --- | --- | --- | --- |
| has waited two minutes for its user | On | On | If you turn it on |
| fails a hook | On | On | If you turn it on |
| goes silent | On | On | If you turn it on |
| completes a task | On | Off | No |

That is how it is set when you start. **Choose how you hear about agents you follow**, under the **Follow** button, takes you to the page where you can change it. The first three all mean that work has stopped, and those are the three that can reach your phone. A completed task doesn't need you to do anything, so it never interrupts you there.

## Working

Everything else is under **Working**. These tiles have no buttons, because they don't need anybody. You can still select one to open its panel, and release, comment or follow from there.

In the example you can see the whole workflow at once, spread over three teams. One agent is exploring, one is planning, one is implementing, one is having its work reviewed, and one is running its `after_doing` hook. Two of the tiles need an explanation:

- **GitHub Copilot** says _No live reporting - update the Stride plugin_. It has claimed a task, but it isn't sending any signals. Its work is fine. The page just can't show you more than the claim.
- **Claude Fable 5.2** is **Between tasks**. It has finished a task and is still busy with what comes after, in this case the after-goal work. Without this card, it would look as if it had stopped.

### Idle agents

Below the tiles is a short strip of the agents that have nothing to do, with when each was last active.

An agent stays in the strip for 24 hours. After that it moves behind the last line, which you can open. After 14 days without any activity, it leaves the page.

## Finished today

This is every task completed since midnight, with who completed it, the time from claim to completion, and how it ended: **Approved** or **No review needed**. The newest ten show, and the last line opens the rest.

People are in the list too. Marcus Bell updated the returns policy page by hand, and that work counts the same as an agent's. For a team that used to go around the room in the morning saying what it finished, this list already has the answer.

Select a row that an agent completed and you get a replay of that task. There is one further down.

## Up next

An agent that finishes a task goes looking for another one. This card shows what it will find.

![Up next, with five tasks ready to start and three that cannot start yet, each with its reason](/img/agents-page-up-next.png)

It follows the same rules Stride uses when an agent asks for its next task, so the top of the list is what goes out first: by priority, then by position in the column.

The second half is often the more useful one. It lists the tasks that _look_ ready but can't start, and it says why:

- W263 is waiting for another task to be finished.
- W265 was marked as blocked.
- W264 shares files with W226, which is in progress. Stride holds it back so that two agents don't edit the same file at the same time. The more agents a team runs, the more that matters.

When a team's agents sit idle while its Ready column looks full, this is where you find out why, and which task to unblock first.

## Latest activity

At the right of the page are the last ten things that happened, with the newest first. There are claims, steps and hooks here, but not signals, which would push everything else off the list.

## From every team to one team

With many teams on one page, you need a quick way to see less of it. The buttons under the counts show one status at a time. Select **Failed hook**, for example, and only the goal and the agent with a failed hook are left.

The counts at the top don't change when you do this. They keep telling you about everything, so choosing a status can't hide a problem from you.

The board menu at the top right, number 1 in the picture of the whole page, narrows everything to one board, counts included. For a company with a board for each team, that means one team.

The same page serves different people this way. A team keeps its own board open during the day. Somebody responsible for several teams leaves it on **All boards** and looks at **Needs you**.

Both choices are kept in the page's address, so a team can bookmark its own view or share it. Everyone sees only the boards they have access to, whatever address they open.

## Replaying a finished task

Select a task under **Finished today** and you can see how it went, from claim to approval.

![The replay of a finished task, with every step done and a failed first attempt of after_doing](/img/agents-page-replay.png)

This one took 47 minutes, and 35 of them were implementation. The first `after_doing` failed because the code wasn't formatted, and the second passed. When a task takes much longer than the team expected, this is where to find out what it spent the time on.

A replay keeps its steps and hooks for 30 days.

## On your phone

There are two ways to see your agents on a phone: the Stride app, and this same page in the phone's browser.

### In the Stride app

The [iPhone and iPad app](https://www.stridelikeaboss.com/blog/stride-ios-app) has had an **Agents** tab from the start, but it said little more than which task an agent had. Now each row tells you what the agent is doing, or what is holding it up. The agents that need a person come first, in the same order as on the web page. For the example company, some of the rows read like this:

| The agent is | What its row says |
| --- | --- |
| Waiting for its user | W216 · Needs your permission · Save the shopper's address between visits |
| Stopped by a failed hook | W218 · after_doing failed · Retry webhooks that time out |
| Silent | W219 · Silent · Shrink product photos before upload |
| Waiting for a review | W221 · Waiting for review · Export invoices as PDF |
| Working | D230 · Planning · Bring back the barcode scanner on Android |
| Between tasks | Between tasks · Running after_goal |
| Idle | Finished today · 3 |

There is one row for each agent. If it holds several tasks, the row shows the most urgent one and adds, for example, _+1 more_.

You can leave the tab open, because it keeps itself up to date. A wait or a failed hook shows within about a second, and a new step within about five. An agent that goes silent changes too, without you refreshing anything.

You don't have to update the app to get any of this. Stride sends the new text to the app you already have, in your phone's language.

The push notifications are new as well. An agent that waits for its user could already reach your phone. Now an agent that goes silent or fails a hook can too. Follow the agent, then turn on **Push** for the kinds you want in your notification preferences on the web. The message gives the task's number and says what happened, but never the title of the task or the command that failed, so neither ends up on a lock screen. Quiet hours hold it back, and if the problem is over before the message goes out, Stride doesn't send it.

When the hold-up is a review, you can deal with it on the spot: open the work in the app, then approve it or send it back. A large change needs an iPad or the web to approve. The Android app, out on December 30, does the same.

### In the phone's browser

To release a task, comment on it or follow an agent from your phone, open the Agents page in the browser. Everything is in one column, and selecting a tile opens the agent's own page, because there is no room for a panel. The buttons are all there.

![Three phone screens: the counts, an agent's page with its Follow, Comment on task and Release task buttons, and its steps and activity](/img/agents-page-phone.png)

## What you need to see all of this

You need to be signed in, and you see only the agents on boards you have access to. The page itself is part of every plan. To see several teams at once, you need access to each of their boards.

How much each tile can tell you depends on what the agent reports. With the Stride plugin for Claude Code:

| Plugin version | What it adds to the page |
| --- | --- |
| 1.97.0 | The steps: claim, explore, plan, review and complete |
| 1.99.0 | How the `after_doing` and `before_review` hooks ended |
| 1.102.0 | **Waiting for you**, when the agent shows a permission prompt or a question form |
| 1.104.0 | **Waiting for you**, also when the agent ends its turn while it still holds a task |

So the short version is to update the plugin on every machine that runs an agent. With several teams, somebody will be behind. Their agents still appear, with the task and the owner. They just can't say as much, and a tile that says _No live reporting_ shows you who to remind. Any other agent can send the same reports through the [Stride API](https://github.com/cheezy/kanban/blob/main/docs/api/post_tasks_id_activity.md).

## Where to start

Start with one team. Have everybody open **Agents** in the sidebar, choose the team's board, and watch one task go from claim to complete. Then put the page on a screen that the whole team can see (there is a dark theme for the evenings), and have people follow the agents they care about and turn on push for the ones that can't wait. When the other teams are on it too, switch to **All boards**.

Adding agents is the easy part of growing. Knowing what they are all doing is what gets harder with every team, and that shouldn't take a meeting, a chat channel or a walk around the office. It should take one look at one number. If **Needs you** is zero, everybody can get on with their own work.

The [Watch Your Agents Work](https://stridelikeaboss.com/resources/watch-your-agents-work) guide follows one task through its steps and hooks if you want to go further.
