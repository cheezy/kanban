# The Live Agent View

The live agent view shows one AI agent's work as it happens: the tasks it holds, the step each is in, the hooks it has run and what it has just done. From it you can also comment on a task, follow the agent and, on a board you own, release a task. See [Actions](#actions). The Agents page itself shows every held task at once: see [Wall view](#wall-view).

This page is for people who run agents. For what an agent sends to feed it, read:

- [Reporting Your Workflow Steps](AI-WORKFLOW.md#reporting-your-workflow-steps)
- [Step Events While a Task Is Claimed](AGENT-HOOK-EXECUTION-GUIDE.md#step-events-while-a-task-is-claimed)
- [POST /api/tasks/:id/activity](api/post_tasks_id_activity.md)

The Resources guide *Watch Your Agents Work* walks through the same screen with fewer details.

## What it shows

For each task the agent holds, the view shows a task card, its **Steps**, its **Hooks** and its **Activity**. Above them is a header with the agent's name and its last signal. Below them are the tasks the agent finished earlier today and, on the agent's own page, a closed section called **As the apps see it**.

## Where it opens

There are three ways to open it.

- On the Agents page. Select a tile, a card or an idle agent on `/agents`. The panel opens at the right of the tiles, in place of the latest activity. Where the page has no room for that, such as on a phone, it opens the agent's own page, `/agents/live/:agent_key`, in the same tab. Only an agent on the page can be opened this way: a subagent has no tile of its own, and a dormant agent is not on the page. See [An agent's panel](#an-agents-panel).
- On a page of its own. **Open details** in the panel's header opens `/agents/live/:agent_key`. The page is called *Live agent view*, and its breadcrumbs read Workspace / Agents / Live agent view. ← **Agents** at the top goes back to the Agents page, and it is there while the page loads. While it loads it says *Loading the agent's activity…*. The agent key is the agent's owner and name, encoded for use in a web address. It is neither a secret nor a permission: whoever opens the address needs access of their own.
- As a replay. Each task under **Earlier today**, and each one an agent completed under [Finished today](#finished-today) on the Agents page, opens `/agents/live/:agent_key/tasks/:task_id`. The page is called *Earlier task* and says *Worked on by* and the agent's name. It has the same ← **Agents** link at the top. It shows that one task's card, **Steps**, **Hooks** and **Activity**. It is read-only and follows nothing live.

## Who can see it

Anyone who is signed in, on every plan. You see only the agents and tasks on boards you can see.

In all of these cases you land on `/agents` with the message *Agent activity not found*:

- The address is not a valid agent key.
- The agent works only on boards you cannot see.
- The agent is dormant (live page only) or the name is a subagent's.
- The agent never held the task in a replay address.

A dormant agent's past tasks can still be replayed. If you lose access to a board while its panel is open, the agent's own page drops that board at once, and the panel beside the wall drops it with the rest of the wall, about a quarter of a second later. If you can see none of the agent's other boards, it closes and you go to `/agents`. **As the apps see it** also needs a plan with access to the Stride apps.

## Wall view

The Agents page, `/agents`, is laid out for watching many tasks at once, for example on a second screen. This page calls that layout the wall. From top to bottom it has a title row, two cards of counts, a row of status buttons, and then a card for each piece of work with the idle agents, the tasks finished today and the tasks that are up next below them and the latest activity at their right. On a phone everything is in one column, in the same order, with the latest activity last.

The board and the status you choose are kept in the page address, as `?board_id=…&status=…`, so you can reload or share a filtered page. A status the page does not know, or a board you cannot see, is ignored. The page once had a second layout, and a link saved then, with a `view` in its address, opens the wall with the same board and status. For who sees what, read [Who can see it](#who-can-see-it).

### The title row

At the left are the heading **Agents** and *live*, with how many viewers have the Agents page open, as in *2 connected*. Two tabs of yours count as two. At the right is the board menu, which starts on **All boards** and changes the whole wall.

### The counts

The first card counts the work going on:

- **Needs you**: the tasks and goals [under that heading](#the-tiles-and-cards) on the boards the wall shows, whatever status you choose. The number is red while it is above 0.
- **Working**: each task held in Doing and each session between tasks. When there are such sessions, a line says how many, as in *of which 1 between tasks*.
- **Waiting**: agents with a task in Review and none in Doing.
- **Idle**: agents with no task and no session between tasks that were active in the last 24 hours. An older one is not counted, and is behind the last line of [the idle agents](#the-idle-agents). A dormant agent, one with no activity for 14 days, is not on the wall at all.
- **Silent**: agents whose light is **Silent**. The line under it gives the limit, 30 minutes by default.
- **Failed hook**: agents whose light is **Failed**. An agent that waits for you is not in it: its tasks count under **Needs you**. A goal whose after-goal step failed is no agent's, so it is counted under **Needs you** only.
- **Stuck**: agents without live reporting that are stuck. It shows only when there are any. See [Failed and Stuck](#failed-and-stuck).

The second card, **Today**, counts the tasks **Created**, **Claimed**, **Completed** and **Approved** today, in your timezone. [Finished today](#finished-today) lists the completed ones.

### The status buttons

The wall has one button for each status: **All**, **Waiting for you**, **Active**, **Quiet**, **Silent**, **Failed hook**, **Between tasks**, **Waiting** and **Idle**. One is chosen at a time, and it has a check mark. A status shows every tile and card of the agents in it, except for two: **Between tasks** shows only the cards of sessions between tasks, and **Idle** shows only the idle agents. **Waiting for you** shows the agents that have stopped to wait for an answer from their user, and **Waiting** the ones whose task waits for a review. The tile of a goal whose after-goal step failed shows with **All** and **Failed hook** only.

The buttons change the cards and the idle agents, never the counts, the tasks finished today, the tasks that are up next or the latest activity. The status is kept in the page address, so you can reload or share the wall as you see it. When there is nothing to show, the wall says *No task is claimed right now.*, or names the status you chose.

### The tiles and cards

There is one tile for each task an agent holds in Doing or Review, so an agent with two tasks has two tiles. Each tile shows:

- The agent's name and the owner.
- The [signal light](#the-signal-light) and how long ago the last signal came, when the task has one.
- What the agent waits for, when it has stopped to wait for its user: **Needs permission** or **Asked a question**, with how long ago the wait started, as in *Needs permission · 4m ago*, and *Answer where the agent runs.* See [An agent that waits for you](#an-agent-that-waits-for-you).
- The task's identifier with the step the agent is in and the time in it, or **Waiting for review** and how long it has waited. When no step is running, such as after a failed hook, it says **Working** and counts from the claim. A task in Doing whose claim has sent no signal and no step, such as one from an older plugin, shows *No live reporting - update the Stride plugin* instead, with no step or time.
- The task's title.
- One line with the identifier of the task's goal, the name of its delivery target, and the subagent that does the work, as in *Goal G12 · Target Spring release · via stride:task-runner*. A part Stride does not know is left out: a goal is named only when it has a target that is not archived. A target you rename or archive changes here the next time the page reads the data. A long target name is cut to fit.
- A strip of eight steps: **Claim**, `before_doing`, **Explore**, **Plan**, **Implement**, **Review**, `after_doing` and **Complete**, each **Done**, **Running**, **Skipped**, **Failed** or **Not reached**.
- The last hook outcome, with the command that failed. Hook output is never shown.

There is also one card for each session between tasks, so an agent that has finished a task and goes on working stays on the wall. It appears with the session's next signal, usually within a minute of the task reaching Done. While an agent holds a task in Doing, Stride does not record the signals of its other sessions on the same board, so they get no card; a subagent and its parent count as one agent here. A card such a session already has goes with its next signal, or after 30 minutes without one. The agent has both a tile and a card when the task waits in Review, or when the other session is on another board. The card has no task, step or strip. It shows the agent's name and the owner, **Between tasks**, what the session is running, **After review** or **After goal**, when the plugin reported it, and how long ago its last signal came. That age counts from the last signal the page has read. A session's repeated signals do not make the page read again, so the age can be older than the session's newest signal.

A goal has a tile when its after-goal step failed: the `after_goal` hook, which usually pushes the goal's work once its last task is done. No agent holds the goal then, so the failure is on no agent's tile. The goal's tile shows:

- The goal's identifier and title, and **Failed**.
- The agent of the last attempt with its owner, the one **Latest activity** names for it: the agent that reported the attempt or, when the report named none, the one that finished the goal's last task. The line says *Last task finished by* when that agent also finished the last task, and *Last attempt by* when it did not, as when the goal got more work after the failure. An attempt that names no agent, as after a person finished the last task or from before Stride stored the name, is *Unknown* in **Latest activity**; the tile then says who finished the last task, an agent or a person. The line is left out when Stride does not know, as when someone moved the last task to Done by hand.
- The hook and its attempt, as in `after_goal #2 failed`, with the command that failed when the report named one. The Stride API takes no command with an after-goal result, so there usually is none. Hook output is never shown.
- How many attempts there were and when the last one was.

Its button **Open goal** opens the goal's page. If you may change the goal's board, a second button, [Mark as finished](#mark-as-finished), closes the goal. The tile itself does not open an agent's panel. It stays until a later attempt succeeds, or until someone marks the goal as finished, archives it or deletes it, however long that takes.

They are in two groups, each under its own heading. A task has one tile, in one group, whoever its agent is and whoever looks at the wall. A group with nothing in it has no heading.

**Needs you** holds the tasks and goals that wait for someone, in this order:

1. Tasks whose agent waits for its user, the longest waiting first, since nothing goes on until you answer. Their button is **Check on it**.
2. Tasks whose latest hook failed, also when they are in Review, and goals whose after-goal step failed, the oldest first. A task counts from the start of its step, or from the claim, and a goal from its last attempt. The button of a task is **See the failure**. A goal has **Open goal** and, if you may change its board, **Mark as finished**.
3. **Silent** tasks, and **Stuck** tasks of agents without live reporting. Their button is **Check on it**.
4. Tasks waiting for review, the longest waiting first. Their button is **Review**.

**Working** holds the rest, in this order:

1. The other tasks in Doing, the longest in the current step first, counted from the claim when there is no step.
2. Sessions between tasks, the newest signal first.
3. Tasks still in Review whose reviewer asked for changes, until the agent moves them back to Doing, and any other task in Review that waits for no decision.

**See the failure** and **Check on it** open [the agent's panel](#an-agents-panel), as selecting the tile does. While the panel is open they move the keyboard focus to it and don't close it. **Review** opens the task on the Review page. Only someone who may review on the task's board sees it: anyone else sees the same tile without a button.

### An agent that waits for you

An agent sometimes stops until its user answers: it needs permission to do something, or it has asked a question. When its plugin [reports the wait](api/post_tasks_id_activity.md#waiting-for-the-user), the light of the task's tile turns to **Waiting for you** and the tile moves to the top of **Needs you**, without a reload. It moves back when the agent reports that you have answered.

Stride knows only that the agent waits, for which of the two and since when. It is never sent what was asked, so read the question and answer it where the agent runs: you cannot answer it here. The card of the task in [the agent's panel](#an-agents-panel) says the same as the tile. When the agent reports a kind of wait this version does not know, both show the light and the time without a reason.

Only the task that waits moves. When its agent holds another task and goes on with it, that tile stays under **Working**. A wait stops showing when the task's claim runs out, up to four hours after the wait started.

Two minutes into a wait that is still on, Stride notifies the people who [follow](#follow) the agent.

### The idle agents

Below the tiles, a strip gives the number of idle agents, the one the first card shows as **Idle**, and then each one's name, its owner and when it was last active, the most recently active first. It shows only when you choose **All** or **Idle**. With no idle agent there is no strip.

An idle agent stays in the strip and in the count for 24 hours after its last activity. After that it moves, within 15 seconds and without a reload, behind the strip's last line, as in *Show 4 not seen in 24 hours*. Select that line, or press Enter or Space on it, to open a list of those agents with the same details, and again to close it. It stays open while the page updates. An agent that holds a task or has a session between tasks never moves there, however old its last activity is, and one that is dormant leaves the list. With no older agent there is no such line, and with only older ones the strip is that line alone.

An older agent's own page still opens, and the Stride apps still list it, until it is dormant. From version 1.1 the app for iPhone and iPad lists it behind the same line, at the end of *Working now*; the Android app lists it with the other agents. Whoever runs the Stride server can change the 24 hours: `idle_hours` under `config :kanban, Kanban.Agents`.

### Finished today

**Finished today** lists the tasks that **Completed** counts on the second card, the newest first, so it holds the tasks completed since midnight in your timezone. Each row has:

- The task's identifier and title.
- Who completed it. A row completed by an agent opens the [replay](#where-it-opens) of that task. A row completed by a person names the person and opens nothing. It says *A person* when the task was moved to Done by hand, as the completion then records nobody. That includes a task an agent had completed before and someone reopened: the task's history names that agent and its review, and the row no longer does. It also includes a task that a review sent back and its agent then released.
- The time from the claim to the completion. For a task that was reviewed, that includes the wait for the review. It is left out when the task has no claim time, or one that is not before its completion.
- How it ended: **Approved**, **No review needed** or **Waiting for review**. It is left out when the last review asked for changes or rejected the work.

The newest 10 show. When there are more, a line below them, as in *Show 1 more finished task*, opens the rest, and closes them again. It stays open while the page updates. With nothing to list the card says *No task has been completed today.*

A task in Review usually isn't listed, because its completion time is set when the review is approved. **Waiting for review** shows for a task that has a completion time without an approval, such as one saved with the status Completed in the task form. A completed task that is sent back for changes leaves the list and the count when it returns to Doing.

### Up next

**Up next** shows what agents can take from the Ready column of the boards the wall shows, by the same rules Stride uses when an agent asks for its next task. Only AI optimized boards count, because agents cannot connect to any other board: tasks on another board are neither listed nor counted, and choosing such a board in the board menu shows an empty card. A task that nobody's agents can take is left out in the same way. That is a task assigned to a person whose account is disabled or who may no longer change the board: assign it to someone else, or to nobody, to bring it back. It is also an unassigned task on a board where nobody with an enabled account may change tasks: it comes back once someone may. When an account is disabled or enabled, an open page shows it the next time it reads the card. Goals and tasks marked for a person are never on it, and neither are archived tasks.

First it says how many tasks are ready to start, as in *4 tasks are ready to start*, and lists the next 3 in the order agents take them: by priority, then by position in the column. An agent asks for a task on one board, so on **All boards** the tasks of several boards share one list in that order, and of two with the same priority and position the older one comes first. A task that was claimed counts as ready again once its claim has expired while it is still in Ready. The list doesn't look at what an agent can do: an agent without a capability the task requires is given the next one.

When tasks are ready and **Working** is 0, it says *No agent is working.*

Then it says how many tasks in Ready cannot start yet, as in *2 tasks in Ready cannot start yet*, and lists the first 3 with the reason:

- *Waiting for* and the task it waits for. When it waits for several, the first one that isn't done is named.
- *Waiting for* and the task it waits for, *which is archived*, when that task was archived before it was done. Nobody will finish it there, so restore it from the archive, or remove the dependency to let the task start. An archived task that was completed counts as done and holds nothing up.
- *Waiting for a task that is no longer on the board*, when the task it waits for was deleted. Remove that dependency to let the task start. A task that waits for several tasks can give up to three of these reasons: one for the first that isn't done, one for the first that is archived and one for those that were deleted.
- *Marked as blocked*, when its status is Blocked and it waits for no other task.
- *Marked as in progress*, when someone saved it with the status In Progress but no agent has claimed it, or *Marked as completed*, when someone saved it with the status Completed. This is the reason even if the task waits for another one too, because finishing that one would not help. Agents never take such a task: set its status to Open in the task form, or move the task to the column it belongs in.
- *Shares files with* a task in Doing or Review, *which is in progress*. It can start when that task is done. A claimed task that someone saves as Open or Blocked still counts as in progress until its claim expires. A goal holds no files, whatever column it is in, since agents work on its tasks and not on the goal.

Each row has the task's identifier, title and priority, and names the person it is assigned to, if any. It opens the task's page, or the board with the task found on it if you may only read that board. With nothing in Ready the card says *Nothing is ready to start.* When every task there has to wait, it says *No task can start yet.*

### The latest activity

**Latest activity** lists the last 10 things the agents did, newest first:

- A task claimed, moved to Review or completed. A task that is claimed or moved to Review again shows only its latest claim and its latest move.
- A step that started, finished or failed.
- A hook that started, passed, failed or timed out.

Each entry has its time, the agent and the task, or the goal for `after_goal`, how long it took when that is known, and the command that failed. With nothing to list the panel says *No activity yet.*

### How the wall updates

The wall updates live. A step or hook event changes its tile without a reload, can move it to the other group, and joins the latest activity. It shows about a fifth of a second after it arrives, together with every other one that arrived in that time, so the page keeps up when many agents report at once. The times on that agent's other tiles move on with it. A claim, a move to Review, a completion, a claimed task that someone archives, restores, deletes or moves to another column, a finished task that someone reopens by moving it, a session that starts or ends, and an after-goal attempt of a goal make the page read the data again. So does the start or the end of a wait for the user, and any later change to a goal whose after-goal step was tried, such as archiving or deleting it, or to a task of a goal that has a tile, so the goal's tile comes and goes without a reload. A change that can alter [Up next](#up-next) does too: one to a task in Ready or to the order of the tasks there, to a task that one waits for or shares files with, or to the board's columns. So does a status saved in a task's edit form that puts the task on [Finished today](#finished-today) or takes it off, and any edit that changes what the page shows of a task an agent holds, or of one on **Finished today**: its title, its goal, its status or who it is assigned to, for example. A task an agent finished earlier does the same when its edit form reopens it. An edit of what the page does not show, such as the description or the priority of a task in Doing, does not, unless a task is in Ready: **Up next** then depends on every task an agent holds. The tiles, the counts, the idle agents, the tasks finished today, the tasks that are up next and the latest activity then follow together. While you have one board chosen in the board menu, what agents do on your other boards does not make the page read the data again. A claim that expires while its task is still in Ready changes nothing by itself, so that task joins **Up next** the next time the page reads the data. The card of a session between tasks goes when the session claims a task, ends or sends no signal for as long as makes a claim **Silent**.

Every 15 seconds the signal lights, the counts, the idle agents, the tasks finished today and every elapsed time on the tiles move on from what the page has already read, so a light can turn without a new event. Before a light turns **Quiet** or **Silent**, the page asks for that agent's last signal, so an agent that sends only heartbeats stays **Active**. The panel's times move on too, among them how long an agent has waited for you. A task that goes **Silent** moves to **Needs you** then.

On a very large board the page does not read every task there ever was. It always reads the tasks agents hold, those finished in the last 8 days, those created, claimed or approved today, and each agent's latest task from the last 14 days, up to 5,000 of each kind. So archiving or moving thousands of other tasks changes none of the counts and hides no idle agent. Beside those it reads the 5,000 tasks that changed last. What looks further back than that covers only the tasks it read: an agent's success rate, older entries in the latest activity, and the last completed task and subagent names an agent shows from work more than 14 days old.

When the page cannot read the data, it says *Agent data could not be refreshed just now. Showing the last available data.* and keeps what it showed, without anything of a board you no longer have access to. It then tries again by itself: 2 to 3 seconds after the first failure, and about twice as long after each further one in a row, up to 60 to 90 seconds. A change on one of your boards still makes it read a quarter of a second later, without waiting for the next try. The message goes once a read works, and you don't have to reload the page. An agent you select before then opens no panel, so select it again afterwards.

### An agent's panel

Select a tile, a card or an idle agent, one of the older ones included, to open that agent's live panel at the right of the tiles, in place of the latest activity. Only what you selected is marked. An agent has one panel for all its tasks, so an agent with two tasks has two tiles that open the same panel. Selecting its other tile moves the mark there and leaves the panel open. The panel has the same header, tasks and [actions](#actions) as the agent's own page, and follows each step and hook together with the tile. **As the apps see it** is not in it: **Open details** in its header opens the agent's own page, which has it.

Opening a panel does not scroll the page: what you selected stays where it is. The panel stays in view while you scroll the tiles, and scrolls by itself when it is longer than the window. In a window less than 700 pixels high it scrolls with the page.

**Close** shows the latest activity again and puts the keyboard focus back on what opened the panel. Selecting the marked tile again also closes it, and selecting another one shows that agent instead.

The panel stays open while the page updates and when you choose another status, even one that hides the agent's tiles. When the agent's last task is released, or its session between tasks ends, the panel stays and says **Not working on a task**. It closes when you choose a board the agent has no work on, and when you lose access to the agent's boards. The choice is not in the page address, so reloading the page closes it too.

What decides is the room the wall has, not the size of the window. Where the tiles and the right column do not fit beside each other, selecting a tile, a card or an idle agent opens the agent's own page instead, and so do **See the failure** and **Check on it**. A panel that is already open when the window gets narrower moves below the tiles.

## The header

The header shows the agent's avatar and name. Under the name is a short line, for example `owner Dana · plugin stride 1.99.0 · 2 tasks held`. A part is left out when Stride does not know it. An agent that sent only heartbeats has no plugin part.

Beside the name there can be three markers:

- **Last signal**, with the time and how long ago it was, beside the agent's signal light: **Waiting for you**, **Active**, **Quiet**, **Silent** or **Failed**. See [The signal light](#the-signal-light).
- **Stuck**, only for an agent that does not report live. See [Failed and Stuck](#failed-and-stuck).
- **Failed**, when a hook failed. See [Failed and Stuck](#failed-and-stuck).

The header also has the **Follow** button, with a link to your notification preferences under it. See [Follow](#follow). In the panel on `/agents` there is also the **Open details** button.

A line under that gives how many tasks the agent completed today, how many in the last 7 days and its success rate, as in `Completed today: 3 · Last 7 days: 14 · Success rate: 88%`. They count only tasks on the boards you can see, or on the one you chose in the board menu. The success rate is the share of its reviewed tasks that were approved, and shows once one of them has been reviewed.

Heartbeats do not update the page. Every 15 seconds the page moves **Last signal**, the signal light and every elapsed time on from what it has already read. It does not read the data again, so the new age is counted from the last signal the page knows. Only an agent that is about to look **Quiet** or **Silent**, waits for you or has no light yet has its last signal read again first, so one that still sends heartbeats stays **Active**. An **Active** agent that stops reporting turns **Quiet** after 2 minutes and **Silent** after 30 (by default), without a reload. When it sends a heartbeat again, it is **Active** within 15 seconds. The replay of a past task does not tick.

## A task the agent holds

Each task in Doing comes first, then each task in Review. An agent that holds several tasks gets one full section for each, and the header says how many it holds.

The task card shows:

- The task's identifier and title, as a link to the task.
- The goal it belongs to, as *Goal* and the goal's identifier, and the goal's target, as *Target* and its name with **Complete**, **On-track**, **At-risk** or **Missed**. If you cannot see the goal, neither shows.

When the task's agent waits for its user, the light **Waiting for you** comes next, with **Needs permission** or **Asked a question**, how long ago the wait started and *Answer where the agent runs.* See [An agent that waits for you](#an-agent-that-waits-for-you).

Under them is one line of facts. Each fact shows only when it is known, in this order:

- When the task was claimed, with how long ago.
- When it started waiting for review, for a task in Review.
- How long the claim has left, such as *claim expires in 22m*, or that it has already expired. A task in Review shows neither.
- The task's complexity.
- How many key files it has.
- The subagent that did the work, as *via* and its name.

The card has an **Open task** button and, when there is a goal, an **Open goal** button. Beside them is **Comment on task** and, on a task in Doing on a board you own, **Release task**. See [Actions](#actions).

An agent that holds no task shows **Not working on a task**, and under it the last task it completed, if there is one.

## Actions

You can do three things from the live panel, on `/agents` and on the agent's own page. The replay of a past task and the wall's tiles have none of them. The tile of a goal whose after-goal step failed has an action of its own, [Mark as finished](#mark-as-finished).

| Action | Who can use it | Where it is |
| --- | --- | --- |
| **Release task** | An owner of the task's board. An org-admin of the board's Organization counts as an owner. | On the card of a task in Doing, also one that is Blocked |
| **Comment on task** | Any member of the task's board, read-only members included, and an org-admin of the board's Organization | On the card of a task in Doing or Review |
| **Follow** | Anyone who can see the panel, on every plan | In the header |

### Release task

Use it to take a task back from an agent, for example one that is **Silent** or working on the wrong thing. **Release task** asks you to confirm first. It names the task and the agent and says *The task goes back to Ready and the agent is told to stop on its next signal.* **Cancel** changes nothing.

When you confirm:

- The task goes back to Ready with nobody assigned, so it can be claimed again. A task that waits for an unfinished task is Blocked there and can be claimed once that task is completed. One that somebody set to Blocked by hand stays Blocked until its status is changed. A task that is no longer held in Doing is not released, and neither is one that was claimed again, or whose assignee was changed, while the confirmation was open. On `/agents`, the task's tile then shows who has it now. A message says that it was not released, and why it may not have been.
- The task's goal leaves Doing too, unless another of its tasks is in progress there. It goes to the leftmost column that holds one of its tasks.
- The agent is not interrupted. Its next signal is answered `409` with the code `claim_released`, which tells it that it no longer holds the task. If the task has already been claimed again, the code is `not_claim_holder`. The Stride plugin for Claude Code then tells the agent to stop work on the task.
- An agent that sends no signals, such as one on an older plugin, is not told. It finds out when it tries to complete the task, which Stride refuses once the task is back in Ready.

When you release a claim that belongs to another member, Stride writes an entry in the audit log, which holds ids and no task text, and notifies that member as their notification preferences and the board's plan allow. Releasing the claim of your own agent writes no audit entry.

### Comment on task

**Comment on task** opens the task's own comment thread, the same one the task's page shows. Your comment appears on both. If you close it with a comment you have not added, it asks before it discards your text.

When the task is deleted while you write, the comment cannot be sent. The dialog stays open, says that the task was deleted, and shows your text so that you can copy it, with the names of the files you had chosen. The new text of a comment you were editing is kept in the same way, also when only that comment was deleted. If you lose access to the task's board, the dialog closes.

A comment is not a message to the agent. Nothing is sent to it and its work is not interrupted. An agent sees comments only when its workflow reads them, through [GET /api/tasks/:id/comments](api/get_tasks_id_comments.md). To stop an agent, release its task.

### Mark as finished

Use it when you have fixed what the after-goal step could not do, for example by pushing the goal's work yourself. Otherwise the goal stays open until an agent reports a successful attempt.

**Mark as finished** is on the tile of a goal whose after-goal step failed, for people with owner or modify access to the goal's board. An org-admin of the board's Organization counts as an owner. Read-only members see the tile without it.

It asks you to confirm first, and says *Stride will not push anything itself. Check that the goal's work is pushed first.* **Cancel** changes nothing.

When you confirm:

- The goal moves to Done and its tile goes. A goal that someone already moved to Done by hand stays where it is, and its tile goes too.
- The goal's list of after-goal attempts gets an entry with your user id and the time. It has no exit code and no duration, because no hook ran. The failed attempts stay in the list.

Stride checks your access and the goal again at that moment. It changes nothing, and a message says so, when you may no longer change the board, when the goal no longer waits on a failed attempt because an agent or someone else has finished it, or when the goal has a task that is not done. The same goes when, while the confirmation was open, the after-goal step was reported again or another of the goal's tasks was finished: check that work too, then press the button again.

### Follow

**Follow** tells you about an agent without keeping its panel open. The button then says **Following**. Press it again to stop. You follow the agent, not one task or one board: its name together with its owner. You can follow up to 100 agents, your own included.

The agent must hold a task, or have finished one lately, on a board you can see. If you release its only task and it has finished none, **Follow** stays on the open panel but Stride refuses it and says so. Follow the agent first.

You are notified when an agent you follow:

- Fails a hook and reports it. A hook that timed out counts, and each failed attempt is its own notification, up to 5 for one hook of one claim. A new claim starts a new count. Stride cannot tell you about a failure the agent does not report: see [What the plugin reports](#what-the-plugin-reports).
- Finishes a goal whose after-goal step then fails. The agent is the one that completed the goal's last task, also when the goal's tile names another agent for the attempt (see [The tiles and cards](#the-tiles-and-cards)), and the notification opens the goal. Several failures in a row notify you once. A failure after a success, or after someone marked the goal as finished, notifies you again. You are not told about a goal whose last task a person completed. The goal's creator and the person it is assigned to have a notification of their own for this, *After-goal hook failures* on the notification preferences page, and whoever gets that one does not get this one as well.
- Goes **Silent** on a task in Doing. Stride looks every five minutes, so the notification can come a few minutes after the agent has sent nothing for 30 minutes (by default). When its last hook failed too, the light says **Failed** rather than **Silent**, and you still get this notification. An agent that sends no signals is never **Silent**, so you hear nothing about its silence.
- Completes a task. For a task that needs review, that is when it moves to Review. The approval does not notify you again.
- Has waited two minutes for its user. The notification says that it needs permission or asked a question, never what was asked, and opens the agent's details. An agent that is answered sooner notifies nobody. One wait notifies you once, and a later wait notifies you again. See [An agent that waits for you](#an-agent-that-waits-for-you).

You hear only about tasks and goals on boards you are a member of. If you leave a board you stop hearing about them. An org-admin who can see a board without being a member of it can follow an agent there, but is not notified about that board's tasks.

Set how you hear about failed hooks, **Silent**, completed tasks and waiting agents on the notification preferences page, `/users/notifications`. An after-goal step counts as a hook there. **Choose how you hear about agents you follow**, under the button, opens it. All four start with in-app notifications on. Email starts on for a failed hook, for **Silent** and for a waiting agent, and off for a completed task. When Stride's plans are switched on, you need to belong to an Organization to read your notifications, get email and change these preferences.

An agent that waits for you can also push to the Stride apps for iPhone and Android. That starts off: turn *Agent waiting* on in the app's Settings, or the push switch of *Followed agent waiting for you* on the preferences page. A tap opens the app's **Agents** tab, since the apps have no screen for one agent.

A failed hook and **Silent** can push to the Stride apps too. Both start off: turn on the push switches of *Followed agent hook failures* and *Followed agent silent* on the preferences page, or *Hook failed* and *Agent silent* in the iPhone and iPad app's Settings from version 1.1. The push names the task by its identifier and the hook that failed, never the task's title or the command. One that is over before it is sent, because the agent is back or the hook has run again, is not sent. A tap opens the **Agents** tab in the iPhone and iPad app from version 1.1. The 1.0 apps and the Android app have no switch for these two, and there a tap opens *Now*. A completed task does not push.

## Steps

**Steps** lists the workflow steps and the four hooks in the order they happen: **Claim**, `before_doing`, **Explore**, **Plan**, **Implement**, **Review**, `after_doing`, **Complete**, `before_review`, **Review gate** and `after_review`. A hook keeps its own name. **Review gate** shows only for a task that needs review. For any other task `after_review` shows only once it has been reported.

Each step is in one state:

| State | What it means |
| --- | --- |
| **Done** | The step finished. Its time is shown. |
| **Running** | The step has started and not finished. It shows when it started and how long ago. |
| **Skipped** | The agent skipped the step. Its reason is shown. |
| **Failed** | The step failed. Its reason is shown. |
| **Not reached** | The agent has not got to the step yet. |

The step that is **Running** stands out from the others: it has a tinted background and a solid border, a larger and bolder name, and the word **Running** in a filled badge. No other step has these, and when nothing is running no step is highlighted.

A time is written as *<1s*, *41s* or *3m 12s*. A dash means Stride does not know it. A reason is the text the agent sent, with anything shaped like a credential replaced, and is at most 200 characters long.

Stride works out **Implement** for itself: it starts when **Plan** or **Explore** ends and ends when the next step starts. The time it shows is worked out from those two, not sent by the agent. A step that starts again after it ended, such as a second review, is **Running** again from its new start, as long as no step after it is running. When a later step reports something, or the task is completed, it goes back to its last result. Once it has ended again, its time runs from its first start to its last end. A hook that ran more than once shows only its latest attempt here. **Hooks** lists them all. When nothing has been recorded it says *No steps recorded yet.*

A task that goes back from Review to Doing, by a review that asks for changes or by a move on the board, starts a new round of work under the same claim, which lasts a fresh 60 minutes from then. The step shown as **Running** is always one of the latest round, with its own time. Until the agent reports a step in that round nothing is running, and the task's tile says **Working** with the time since the claim. A step the new round has not reached keeps its result from the round before, until the task is completed again: the steps the agent names in that completion then replace those results. A `before_review` that is still running when the task goes back belongs to the round before. An event counts in the round of the time the agent gave it. One sent without a time counts from when Stride received it, so a late one of those counts in the new round.

## Hooks

**Hooks** lists every run of the four hooks: `before_doing`, `after_doing`, `before_review` and `after_review`. Each row has the hook's name and its attempt, such as `after_doing #2`, its state and how long it took.

| State | What it means |
| --- | --- |
| **Running** | The hook has started and not ended. |
| **Passed** | The hook finished with no error. |
| **Failed** | A command in the hook failed. |
| **Timed out** | The hook ran out of time. |
| **Skipped** | The hook was skipped. |
| **No result reported** | The hook started and never reported an end. |

Rows are in the order the hooks ran, oldest first. Each attempt is its own row. The plugin counts attempts for each claim, so a hook that you fix and run again is `#2`. A result that came from the claim or completion itself has no `#`. A task that went back to Doing for changes lists the hooks of every round. When there are none it says *No hooks have run yet.*

## The failing command

A row that is **Failed** or **Timed out** shows the command that failed, on a line of its own in a monospace font. For example:

```text
mix credo --strict
```

The command is shown as plain text. It was redacted when Stride stored it, and the text is at most 200 characters long. What is replaced: the key formats of the common providers, private keys, the user and password of a URL, `Authorization` headers, the value of a variable, a JSON field or a label named like a password, a token or a key (`DB_PASS=…`, `"password": "…"`, `X-Api-Key: …`), a password given as an argument of its own (`--password …`, `mysql -p…`, `sshpass -p …`, `docker login -p …`) and the password of `curl -u user:…`. The name, the flag or the host stays readable. This is a safety net, not a guarantee: a secret written in another way still shows to everyone on the board. Keep secrets out of your hook commands.

The task's tile on `/agents` shows the same command on one line, such as `after_doing #1 failed: mix credo --strict`.

## The signal light

On `/agents`, each tile shows the signal light of its task beside the agent's name, with how long ago the last signal came. The panel's header shows the light beside its last signal.

- **Waiting for you**: the agent has stopped to wait for its user, whatever its last signal or hook says. It shows only while the task is in Doing and its claim lasts. The tile then gives the time of the wait in place of the last signal's. See [An agent that waits for you](#an-agent-that-waits-for-you).
- **Active**: the last signal came less than 2 minutes ago.
- **Quiet**: the last signal came 2 to 30 minutes ago.
- **Silent**: the last signal came more than 30 minutes ago. It shows only while the task is in Doing.
- **Failed**: the task's latest hook failed or timed out and no newer attempt has started. Only an agent that reports live has this light.

A task in Review is never **Silent**, and nor is a task whose agent waits for its user: however old its last signal gets, it is **Waiting for you** for as long as the wait is on, up to four hours, and its followers get no silence notice. A failed hook on that task shows on its tile and as **Failed** in the panel's header, and the light turns to **Failed** when the wait ends, unless a newer hook run has started. When a task goes back from Review to Doing, by a review that asks for changes or by a move on the board, its agent gets the same 30 minutes from that move before it is **Silent**, however long the task waited for review. An agent whose plugin sends no signals has no light, so it is never **Silent** or **Failed** here. A failed hook on such an agent still shows on its tile and as **Failed** in the panel's header, without a light. See [Failed and Stuck](#failed-and-stuck).

The 2 and 30 minutes are the defaults of `active_minutes` and `silent_minutes`, and the 60 minutes of **Stuck** is the default of `stuck_minutes`, under `config :kanban, Kanban.Agents` in `config/config.exs`. They can be changed there.

The light turns by itself when signals stop. Every 15 seconds `/agents` and the agent's page work out each light again, so an agent that goes quiet moves from **Active** to **Quiet** and then to **Silent** without a reload. The last signals of the agents that are about to look **Quiet** or **Silent**, or have no light yet, are read first, in one small read, so heartbeats the page did not hear of count too. A session between tasks is asked for its last signal in the same way before it goes **Silent** and leaves the page. When a read fails, the page keeps what it shows and tries again 15 seconds later.

The [first card](#the-counts) of `/agents` counts each agent that reports live once, under its worst light, as Silent and Failed hook. **Waiting for you** is the worst, then **Failed**, **Silent**, **Quiet** and **Active**, so an agent that waits for you is in neither count. An agent without live reporting has no light, so it is in neither count, and the card adds **Stuck** when at least one such agent is stuck. A target page names a stalled agent **Silent** when it reports live, and **Stuck** when it does not.

The [status buttons](#the-status-buttons) narrow `/agents` to one status. Waiting for you, Active, Quiet, Silent and Failed hook show only agents that report live.

## Failed and Stuck

**Failed** shows when the newest hook run of the agent's current claim failed or timed out and no newer run has started. It is a mark, not a status: an agent that is **Failed** and holds a task in Doing still counts as Working. It goes away when any newer run of any hook starts, when the task goes back from Review to Doing, or when the claim ends because the task is completed, released or claimed again. On `/agents`, the task's tile moves to **Needs you**, before every task but the ones whose agents wait for you.

The signal light and the Failed hook count and status of `/agents` need an agent that reports live. A hook that failed on an agent without live reporting still shows on its tile and as **Failed** in the panel's header, and the tile still moves to **Needs you**, but the agent has no light and is not in the Failed hook count or status.

An agent that reports live and has gone quiet for over 30 minutes (by default) is **Silent**, not **Stuck**. See [The signal light](#the-signal-light).

**Stuck** shows for an agent without live reporting that holds a task in Doing, after 60 minutes (by default) with no activity on the task. A move from Review back to Doing counts as activity. That is an agent on an older plugin, or one that has turned live reporting off before its claim. Its tile says *No live reporting - update the Stride plugin*.

A task in Review is never **Stuck**, nor is one whose agent reports that it waits for its user. The mark goes away with the next signal, or when the task moves.

## Activity

**Activity** has one row for each step or hook event the agent reported, oldest first, so the newest is at the bottom. A row shows the date and time, an icon, what happened and how long it took. What happened reads like *Explore started*, *Explore finished*, *after_doing #2 started*, *after_doing #2 passed*, *after_doing #2 failed*, *after_doing #2 timed out* or *after_doing #2 skipped*.

A failed row also shows its reason and the failing command under it. Heartbeats are not in the log. When there is nothing it says *No activity yet.*

## Earlier today

**Earlier today** lists the tasks the agent completed today, in your time zone, newest first. Each row has the task's identifier, *done*, the time and how long the agent spent, such as `done 9:58 AM, 47m`. A task the agent still holds is never in it. Each row opens the replay of that task.

The list is read from the most recent tasks on your boards, so a very old task can be missing from it.

## As the apps see it

**As the apps see it** is closed until you open it. When you open it, Stride loads the agent as the iPhone and Android apps get it, and keeps it fresh while it is open. It reads it again at least every 15 seconds, so it also follows what only time or your own devices change. It is a labelled list:

- **Name**, **Owner**, **Status** (Working, Waiting for review or Idle), **Stuck** and **Dormant**. **Stuck** here is the apps' own value, which an agent that reports live shows after 30 minutes (by default) without a signal.
- **Current task** and **Current tasks**, with each task's column and when it was claimed.
- **Via**, the subagents it works through.
- **Today** and **Last 7 days**, its task counts.
- **Last active** and **Agents working**.

Each time is in your time zone with its UTC time beside it. It is built the same way as the answer of `GET /api/me/agents`, which the apps use. The signal, step, failed hook and wait of that answer are left out, as the page shows them itself.

A line above the list says which version of the app the list is for. Stride takes the app on your most recently used signed-in device: its version, its language, and its time zone for what counts as today. If you are signed in to the app on no device, the list is what the released app gets, in the language and time zone of this page.

The apps differ from the web in what they show of an agent's state. Version 1.0 has no signal light and no steps, so Stride puts the state in front of the current task's title, as in *Implementing · Add the member table*. An agent on an older plugin that does not report live keeps the plain title. For an agent with no task in Doing it shows the task that has waited longest for review, *Between tasks* with what it runs, or how many tasks it finished today, and an agent between tasks has the status Working. The text is in the device's language, which can differ from the language of this page. An app from version 1.1 on gets the plain title, and the iPhone and iPad app shows the signal light itself, aged by the same limits, with every task the agent holds, each task's step and the time in it, a failed hook by name, and a row for a session between tasks. Its row keeps the **Review** pill for an agent whose only tasks are in Review, unless one of them failed or waits for you, so its light can differ from the web's there. **Current tasks** always has the plain titles.

If your plan does not include the apps it says *Your plan doesn't include the Stride apps, so they show nothing for this agent.* If the apps do not list the agent it says *The Stride apps don't list this agent.*

## Why hook output is never shown

The activity endpoint has no field for a hook's `stdout`, `stderr` or `output`, and it ignores keys it does not know. It stores the attempt, the result, how long the hook took and the failing command, and nothing else. The result an agent sends when it claims or completes a task is read the same way: its output is dropped.

The panel says where the output is: *The hook's output stays on the agent's machine, in .stride/.hook-result-<hook>.json.* The Stride plugin writes that file on the agent's machine, in the project's `.stride/` folder, one for each hook, such as `.stride/.hook-result-after_doing.json`. It holds the result, how long the hook took and what its commands printed, and the plugin clears it when the agent claims the next task. If a hook had nothing to run, there is no file.

## What the plugin reports

The Stride plugin for Claude Code reports the `after_doing` hook, and the `before_review` hook for a task that needs review. It does not report `before_doing` or `after_review`. Stride accepts all four from any agent, and it records the `before_doing` and `after_review` results that arrive with the claim and the review.

| Plugin version | What it sends |
| --- | --- |
| 1.97.0 | Step events: claim, complete, skipped steps, and explorer, planner and reviewer as they start and finish. |
| 1.99.0 | The `after_doing` hook outcome, and the `before_review` outcome for a task that needs review. |

## Agents on an older plugin

An agent on an older plugin, or one that has turned live reporting off, shows less:

- The header has no plugin part.
- **Steps** shows **Claim** as **Done** and every other step as **Not reached**, or *No steps recorded yet.*
- **Hooks** shows *No hooks have run yet.* until the claim or the completion brings a result.
- **Activity** shows *No activity yet.*
- Once the task is completed, **Steps** is filled in from the task's own workflow steps.

The panel does not tell you to update the plugin. The tile on `/agents` does.

## Live updates

Both pages follow every board you can see. A step or hook event adds its row without a reload, about a fifth of a second after it arrives. Those that arrive in that time are added together. A claim or a completion makes the page read the agent again after a quarter of a second. So does a claimed task that someone archives, restores, deletes or moves to another column, and an edit that changes what the page shows of a task, such as a new title. So do a new name of an agent's owner, a goal's new or changed target, on `/agents` a new board name, a changed column and the archive of old completed tasks. A change to your board access does the same on `/agents`, so a board you lost leaves it about a quarter of a second later, while the agent's own page reads again at once. When you become an org-admin, **Release task** appears on both pages without a reload, and it goes when you stop being one. An agent whose only task is taken away by hand stays on its own page, and in the panel beside the wall, without the task. A replay follows nothing. Heartbeats do not move the panel. Every 15 seconds `/agents` and the agent's page move the light, the last signal and the elapsed times on, and `/agents` moves its counts, without reading the page again. A replay does not tick. The [Wall view](#wall-view) follows the same events and the same 15-second timer. Both pages ask for the last signals again 15 seconds after they could not be read. Only `/agents` tries any other failed read again by itself: see [How the wall updates](#how-the-wall-updates).

## How long it is kept

Stride stores at most 2,000 step and hook events for one claim. An agent that reports more keeps its claim and its light, but the later steps and hooks are not shown and a hook that fails among them notifies nobody. A new claim starts from zero.

Stride deletes an agent's step and hook events 30 days after it stored them. After that, **Activity** and **Hooks** are empty for that task. **Steps** is filled in from the task's own workflow steps if the task was completed. The task, its card and the replay address stay.

A legal hold does not keep the events. They are not in an export, and they are deleted with their task or board.

## Related

[AI-WORKFLOW.md](AI-WORKFLOW.md#reporting-your-workflow-steps) describes what any agent can report.

[AGENT-HOOK-EXECUTION-GUIDE.md](AGENT-HOOK-EXECUTION-GUIDE.md#step-events-while-a-task-is-claimed) describes what the plugin sends.

[POST /api/tasks/:id/activity](api/post_tasks_id_activity.md) is the endpoint.

[The design](plans/LIVE-AGENT-VIEW-DESIGN.md) records why the view works this way.
