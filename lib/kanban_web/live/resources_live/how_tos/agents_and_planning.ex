defmodule KanbanWeb.ResourcesLive.HowTos.AgentsAndPlanning do
  @moduledoc """
  Guides for keeping track of work across boards: the Agents page, My Work,
  planning with delivery targets and goal pages, and grouping targets into
  programs.

  One of the data modules `KanbanWeb.ResourcesLive.HowToData` concatenates,
  in order, into the Resources catalog. It sits after
  `HowTos.TaskDetails` and before `HowTos.NotificationsAndIntegrations`.

  - `watching-your-agents` leads with `ai-agents`, so it ends that chain:
    writing tasks for AI → watching your agents.
  - `watch-your-agents-work` leads with `monitoring`, a tag no other guide
    leads with, so it forms a chain with the guides that carry `monitoring`
    and is not in `ai-agents`.
  - The other three lead with `planning`, a tag only they carry, so they
    form a chain of their own: your work across boards → planning with
    targets → planning with programs.

  The guides follow `AgentsLive` and its components, `MyWorkLive`, the
  `TargetLive` and `ProgramLive` LiveViews and `GoalLive.Show`.
  `Kanban.Tasks.Interventions`, `Kanban.Tasks.MyWork`, `Kanban.Targets` and
  `Kanban.Programs` are the rules behind them; `docs/programs.md` describes
  programs in full.
  """

  @doc "The guides in this group, in display order."
  def how_tos do
    [
      %{
        id: "watching-your-agents",
        title: "Watching Your Agents",
        description:
          "See what every agent is doing across your boards, spot stuck work, and see which delivery target each agent is advancing.",
        tags: ["ai-agents", "monitoring"],
        content_type: "guide",
        reading_time: 4,
        created_at: ~D[2026-10-24],
        steps: [
          %{
            title: "Opening the Agents Page",
            content:
              "Click **Agents** in the sidebar. Everyone signed in has it, on every plan.\n\nThe page covers tasks on the boards you belong to, whatever your access, plus the boards an org-admin manages. A shared board you never joined isn't included, and goals aren't counted as agent work. A goal shows only when its after-goal step failed.\n\nIt shows all the work going on at once, so you can leave it open on a second screen. From top to bottom:\n\n- The title row: how many viewers are connected and the board menu.\n- Two cards of counts. The first has **Needs you**, the number of tasks and goals under that heading whatever status you choose, then **Working**, **Waiting**, **Idle**, **Silent** and **Failed hook**, and **Stuck** when an agent is stuck. The second has the tasks **Created**, **Claimed**, **Completed** and **Approved** today.\n- A button for each status: **All**, **Waiting for you**, **Active**, **Quiet**, **Silent**, **Failed hook**, **Between tasks**, **Waiting** and **Idle**. They change the tiles and the idle agents, not the counts, the finished tasks, the tasks that are up next or the latest activity.\n- One tile for each task an agent holds in Doing or Review: the agent and its owner, its signal light, its step and the time in it, the task's title, its goal and delivery target when it has them, a strip of the steps and the last hook outcome. A task in Doing whose claim has sent no signal and no step shows *No live reporting - update the Stride plugin* instead of a step and time.\n- One **Between tasks** card for each session that is working between tasks.\n- A strip of the idle agents below the tiles, with each one's owner and when it was last active. Its last line, as in *Show 4 not seen in 24 hours*, opens a list of the older ones.\n- **Finished today**: the tasks completed today, the same ones **Completed** counts, with who completed each, the time from claim to completion and how it ended: **Approved**, **No review needed** or **Waiting for review**. Select one that an agent completed to replay it. The newest 10 show, and a line as in *Show 1 more finished task* opens the rest.\n- **Up next**: how many tasks are ready to start and the next 3 in the order agents take them, then the tasks in Ready that cannot start yet, with the reason. When tasks are ready and nobody takes them, it says *No agent is working.*\n- **Latest activity**: the last 10 claims, steps, hooks, moves to Review and completions, beside the tiles or below them on a narrow screen.\n\nThe tiles are in two groups. **Needs you** comes first: tasks whose agent waits for its user, the longest waiting first, then tasks with a failed hook and goals whose after-goal step failed, then silent or stuck tasks, then tasks waiting for review, the longest waiting first. A task's tile has one button: **See the failure** and **Check on it** open the agent's live panel, and **Review** opens the task on the Review page, if you may review on its board. On a goal's tile, **Open goal** opens the goal's page. If you may change the goal's board, it also has **Mark as finished**: when you have pushed the goal's work yourself, it closes the goal. Stride asks first and doesn't push anything itself. A goal's tile stays until a later attempt succeeds or someone marks the goal as finished, and shows with **All** and **Failed hook** only. **Working** has the other tasks in Doing, then the sessions between tasks. A tile moves to the other group by itself when its task changes.\n\nSelecting a tile, a card or an idle agent opens that agent's live panel at the right of the tiles, in place of the latest activity, until you press **Close**. On a narrow screen it opens the agent's own page instead.\n\nAn agent here is the name an AI agent puts on the tasks it creates, claims or completes, together with the person running it. The same agent run by two people shows up twice. A task in Doing or Review is the work of the agent that claimed it, not the one that wrote it.",
            image: nil
          },
          %{
            title: "The Counts",
            content:
              "Choose one board or **All boards**, which is where the page starts, in the menu at the top. It changes the whole page. The status buttons change the tiles and the idle agents, not the counts. Both choices are kept in the page address, so a filtered page can be reloaded or shared.\n\nThe first card counts the work going on:\n\n- **Needs you**: the tasks and goals that wait for someone. They are the tiles under the heading of the same name.\n- **Working**: each task an agent holds in Doing, and each agent session working between tasks. An agent holding two tasks in Doing counts two, so Working can be higher than the number of agents.\n- **Waiting**: agents with a task in Review and none in Doing.\n- **Idle**: agents with no task and no session between tasks that were active in the last 24 hours. An older one is not counted.\n- **Silent**: agents with a Doing task that has gone quiet. An agent on the current Stride plugin for Claude Code sends a signal about once a minute while it works. Once its claim has sent one, it is Silent after 30 minutes without another.\n- **Failed hook**: agents that report live whose latest hook failed or timed out, with no newer attempt started.\n- **Stuck**: agents without live reporting, such as one on an older plugin, on another runtime's plugin or with the signal turned off, whose Doing task hasn't moved for over an hour. A task waiting in Review is never Silent or Stuck. The 30 minutes and the hour are the defaults, and whoever runs the Stride server can change them.\n\nA session is **Between tasks** when it holds no claim but is still working, such as running the `after_review` or `after_goal` hook or a retro after completing a task. The current Stride plugin for Claude Code sends a session signal about once a minute while it holds no claim, and a session stays Between tasks until it claims a task or 30 minutes pass without a signal. It counts toward Working, never Idle. When at least one session is between tasks, a line under Working says how many, as in *of which 1 between tasks*. Silent and Failed hook always show, and Stuck shows only when an agent without live reporting is stuck. Each agent counts once, under its worst light. In the Stride apps only the working count changes.\n\nAn archived task never makes an agent Working, Waiting, Silent or Stuck, even if it was archived while still in Doing or Review. It still counts toward what the agent completed and when it was last active.\n\nThe second card, **Today**, counts what was created, claimed, completed and approved today. Completions over time and cycle time are on **Metrics**.",
            image: nil
          },
          %{
            title: "The Tiles",
            content:
              "Each task an agent holds has a tile of its own, so an agent holding two tasks has two tiles. A tile names the task by its identifier and shows the step the agent is in and how long it has been in it, as in *Implementing · 14m*. The steps are **Claimed**, **Exploring**, **Planning**, **Implementing**, **Reviewing**, **Completing** and **Review gate**. A task in Review shows **Waiting for review** and how long it has waited. The time moves on by itself every 15 seconds. A Doing task whose agent sends signals but has not reported a step shows **Working**, timed from its claim. A Doing task whose claim has sent no signal and no step, such as one from an older plugin, shows **No live reporting - update the Stride plugin** instead: updating the agent's Stride plugin is what turns its steps on.\n\nBeside the agent's name, a signal light shows how long ago the task's last signal came. **Active** means under 2 minutes, **Quiet** 2 to 30 minutes, and **Silent** over 30 minutes, by default and only while the task is in Doing. **Failed** means the task's latest hook failed or timed out and no newer attempt has started, for an agent that reports live. An agent whose plugin sends no signals has no light.\n\n**Waiting for you** means the agent has stopped until its user answers. The tile then says **Needs permission** or **Asked a question** and how long ago the wait started, and moves to the top of **Needs you**. Stride doesn't know what was asked, so answer it where the agent runs. The tile moves back when the wait ends.\n\nEvery 15 seconds the page moves the lights, ages and counts on, so an agent that stops signalling turns Quiet and then Silent without a reload.\n\nAt its foot, each tile shows the task's last hook outcome: the hook, its attempt and its state, as in *after_doing #2 running* or *after_doing #2 passed · 48s*. A hook that failed or timed out shows the command that failed in a monospace font, as in *after_doing #1 failed:* `mix credo --strict` or *after_doing #1 timed out:* `mix test`, and the tile moves to the top of **Needs you** until a newer attempt of a hook starts, below only the tasks whose agents wait for you. Hook output is never shown, only the command, and a task whose agent has reported no hook shows no line. Everyone who can see the board sees the outcome, read-only members included.\n\nWhen the task is under a goal in a delivery target you can see, its tile names the goal and the target, as in *Goal G12 · Target Spring release*. The name carries no status: a target's status, why it's at risk and the buttons to step in are on the target's page, as [Planning With Targets](/resources/planning-with-targets) explains.\n\nEach session between tasks gets a **Between tasks** card of its own. It shows **After review** or **After goal** when the plugin reported one, and how long ago its last signal came. The card goes away when the session claims a task or stops signalling.\n\nA subagent is named after the agent that started it, with its own name in brackets, as in *Claude Opus 5.5 (stride:task-runner)*. It is not an agent of its own here: its work is rolled up into its parent's, and the tile names the parent, with the subagent on the line of the goal, as in *via stride:task-runner*. A task they both worked on counts once. Agents run by different people are never rolled together.\n\nAn idle agent leaves the strip below the tiles 24 hours after its last activity, for the list behind the strip's last line, and comes back when it works again. The list and the Stride apps still have it until it has had no activity for 14 days.\n\nWhile a task is **Waiting for review**, it can hold a diff of the code the agent changed, if the agent sent one. Stride keeps a diff only for a task that needs review, deletes it once the review is decided and never puts it in a workspace export, and an Organization can refuse diffs altogether. [Reading a Task's Details](/resources/reading-a-tasks-details) shows where to read the diff.",
            image: nil
          },
          %{
            title: "Looking at One Agent",
            content:
              "Select an agent's tile, its **Between tasks** card or its name among the idle agents to open its live panel:\n\n- At the top: its owner, its plugin, how many tasks it holds and its last signal beside its light (**Waiting for you**, **Active**, **Quiet**, **Silent** or **Failed**), with **Stuck** only for an agent without live reporting. Under them is how many tasks it completed today and in the last 7 days, and its success rate once one of its tasks has been reviewed.\n- For each task it holds: what the agent waits for and since when, if it waits for its user, its goal and target, when it was claimed, how long the claim has left, or how long it has waited for review, with **Open task** and **Open goal**, then its **Steps**, **Hooks** and **Activity**. A failed hook shows its command, and the hook's output stays on the agent's machine, in a file such as `.stride/.hook-result-after_doing.json`. When it holds no task, the panel says **Not working on a task** and shows the last one it completed.\n- **Earlier today**: the tasks it completed today. Each one opens a read-only replay.\n\nSelect the same agent again, or press **Close**, to see the latest activity again. **Open details** opens the agent on a page of its own, whose address you can share with anyone who can see the agent's board. That page also has **As the apps see it**, closed until you open it. It shows the agent exactly as the Stride apps for iPhone and Android see it: its owner, status, current tasks, the subagents it works through, its counts for today and the last 7 days, when it was last active, and how many agents are working. Each time shows in your time zone with its UTC time beside it. If your plan has no app access, or the apps don't list the agent, it says so.\n\nIn the panel you can also comment on a task, follow the agent and, on a board you own, release a task. An agent on an older plugin shows less, and its steps and hook runs are kept for 30 days. [Watch Your Agents Work](/resources/watch-your-agents-work) follows one task through its steps and hooks.",
            image: nil
          }
        ]
      },
      %{
        id: "watch-your-agents-work",
        title: "Watch Your Agents Work",
        description:
          "Follow one agent's task through its steps and hooks, see the command that failed, and learn when an agent shows as Failed, Silent or Stuck.",
        tags: ["monitoring"],
        content_type: "guide",
        reading_time: 4,
        created_at: ~D[2026-12-19],
        steps: [
          %{
            title: "Opening an Agent's Live Panel",
            content:
              "Click **Agents** in the sidebar, then select a tile, a **Between tasks** card or an idle agent. That agent's live panel opens at the right of the tiles, in place of **Latest activity**, and the tile you selected is marked. **Close** brings **Latest activity** back, and so does selecting that tile again. On a narrow screen, selecting one opens the agent's own page instead.\n\nThere are three more ways to look at an agent's work:\n\n- **Open details** in the panel's header opens it on a page of its own. Share its address with anyone who can see the agent's board.\n- Each task under **Earlier today** opens a read-only replay of that task. A replay follows nothing live.\n- On the Agents page, a task that an agent completed opens the same replay from **Finished today**.\n\nA tile shows the agent and its owner, its signal light, the step and the time in it, the task's title, its goal and delivery target, a strip of the steps and the last hook outcome with any failed command. A task in Doing whose claim has sent no signal and no step, such as one from an older plugin, shows *No live reporting - update the Stride plugin* instead of a step and time. The tasks that wait for you are together under **Needs you**, each with a button to **See the failure**, **Check on it** or **Review**. The page also has the counts, the sessions between tasks, the idle agents of the last 24 hours, with the older ones behind one line, the tasks **Finished today**, and the latest activity of all your agents: [Watching Your Agents](/resources/watching-your-agents) describes each part.\n\n**As the apps see it** is on the agent's own page, closed until you open it. It shows the agent the way the Stride apps list it.",
            image: nil
          },
          %{
            title: "Following the Steps",
            content:
              "Each task the agent holds has its own **Steps** list: **Claim**, **Explore**, **Plan**, **Implement**, **Review**, **Complete** and **Review gate**. **Review gate** shows only for a task that needs review. The hooks appear between the steps, each showing its latest attempt.\n\nEach step is **Done**, **Running**, **Skipped**, **Failed** or **Not reached**. The step that is **Running** stands out, with a tinted background, a border, a larger name and a filled badge, and shows when it started and how long ago. A step that is **Done** shows how long it took. A step that was skipped or failed shows the reason the agent gave.\n\nStride works out **Implement** for itself: its time runs from the end of the step before it to the start of the next one.",
            image: nil
          },
          %{
            title: "Reading the Hooks",
            content:
              "**Hooks** lists every run of the agent's hooks, oldest first. Each row has the hook's name and its attempt, as in `after_doing #2`. A hook you fix and run again is the next attempt, on a row of its own.\n\nA run is **Running**, **Passed**, **Failed**, **Timed out**, **Skipped** or **No result reported**. A run that is **Failed** or **Timed out** shows the command that failed, such as `mix credo --strict`.\n\nThe hook's output stays on the agent's machine, in a file named `.stride/.hook-result-` and the hook's name, such as `.stride/.hook-result-after_doing.json`. Stride doesn't store it.\n\nThe Stride plugin for Claude Code reports `after_doing`, and `before_review` for a task that needs review. The other two hooks show a row when their result comes with a claim or a review, or when an agent reports them itself.",
            image: nil
          },
          %{
            title: "When an Agent Is Failed or Stuck",
            content:
              "**Failed** shows in the header when the newest hook run failed or timed out and no newer run has started. It goes away when any hook starts again, or when the claim ends.\n\n**Silent** shows for an agent with a task in Doing that reports live and has sent no signal for 30 minutes. Before that it is **Active**, under 2 minutes since its last signal, or **Quiet**, 2 to 30 minutes. **Stuck** shows only for an agent that sends no signal, after 60 minutes without activity. A task in Review is never Silent or Stuck, and nor is one whose agent waits for its user: that agent is **Waiting for you**, also when a hook failed. Those minutes are the defaults, and whoever runs the Stride server can change them.\n\nAn agent on an older plugin, or one with live reporting turned off, shows less: **Claim** is **Done**, the other steps are **Not reached**, and **Hooks** says no hooks have run yet.\n\nStride keeps the steps and hook runs of a task for 30 days. After that, **Hooks** and **Activity** are empty for it. `docs/live-agent-view.md` in the Stride repository describes every part of the panel.",
            image: nil
          },
          %{
            title: "Acting on an Agent's Work",
            content:
              "The live panel has three actions, wherever you open it. The tiles on the Agents page and the replay of a past task don't have them: the button on a tile under **Needs you** only opens the panel, the Review page or a goal's page.\n\n- **Release task**, on a task in Doing, takes the task back. Only a board owner sees it, and an org-admin counts as an owner of the Organization's boards. Once you confirm, the task goes back to Ready with nobody assigned. An agent that reports live is told on its next signal that it no longer holds the task. One that sends no signals finds out only when it tries to complete it. Releasing a task another member holds is recorded in the audit log.\n- **Comment on task**, on a task in Doing or Review, opens the task's own comments. Any board member can use it, read-only members included. It is not a message to the agent: an agent sees comments only when its workflow reads them.\n- **Follow**, at the top of the panel, notifies you when the agent reports a failed hook, goes Silent, completes a task or has waited two minutes for its user. You are also told when the after-goal step of a goal it finished fails. Anyone who can see the panel can use it, and you hear only about tasks and goals on boards you are a member of. The button then says **Following**. Press it again to stop. If you mean to release an agent's only task, follow the agent first: Stride can't follow one with no work you can see.\n\n**Choose how you hear about agents you follow**, under the button, opens your notification preferences, where each of the four has its own in-app and email switches. [Staying Informed With Notifications](/resources/staying-informed-with-notifications) explains them. A waiting agent, a failed hook and **Silent** can push to the Stride apps too, once you turn on their push switches there. The apps themselves get switches for the last two in version 1.1. A completed task doesn't push.",
            image: nil
          }
        ]
      },
      %{
        id: "your-work-across-boards",
        title: "Your Work Across Boards",
        description:
          "See every open task assigned to you, across all your boards, in one list with the most urgent first.",
        tags: ["planning", "workflow"],
        content_type: "guide",
        reading_time: 3,
        created_at: ~D[2026-10-24],
        steps: [
          %{
            title: "Opening My Work",
            content:
              "Click **My Work** in the sidebar. Everyone signed in has it, on every plan.",
            image: nil
          },
          %{
            title: "What's Listed",
            content:
              "My Work lists the tasks assigned to you that aren't completed or archived, including goals, defects and blocked tasks. Anything in a Done column is left out.\n\nOnly boards you belong to count, including the boards you manage as an org-admin. A shared board you never joined, or a board you've been removed from, doesn't appear.",
            image: "/images/resources/guides/your-work-across-boards-step-2.png",
            image_width: 1198,
            image_height: 306
          },
          %{
            title: "How It's Ordered",
            content:
              "Tasks are grouped into one card per board, with the boards in alphabetical order. Inside a board they run **Critical**, **High**, **Medium**, **Low**, then by ID. Each row shows the task's ID, title, up to three labels, priority and board.\n\nTasks have no due dates of their own. Dates come from delivery targets, as [Planning With Targets](/resources/planning-with-targets) explains.",
            image: nil
          },
          %{
            title: "Opening a Task",
            content:
              "- Click the board's name to open the board.\n- Click a goal to open its goal page.\n- Click a task to open it for editing.\n- On a board where you're read-only, a task opens the board searched for that task's ID instead.",
            image: nil
          },
          %{
            title: "Keeping It Current",
            content:
              "The list is loaded when you open the page and doesn't update by itself, so reload it to see new work. When nothing is assigned to you, it says **Nothing assigned to you**. To learn how work gets assigned, see [Using Stride With a Team](/resources/using-stride-with-a-team).",
            image: nil
          }
        ]
      },
      %{
        id: "planning-with-targets",
        title: "Planning With Targets",
        description:
          "Group goals from any of your boards under a dated target, follow its progress and status, and archive it when it's done.",
        tags: ["planning", "workflow"],
        content_type: "guide",
        reading_time: 7,
        created_at: ~D[2026-10-24],
        steps: [
          %{
            title: "What a Target Is",
            content:
              "A delivery target groups goals toward a date. Its goals can come from several boards, and the target doesn't belong to any one board.\n\nTargets live on the **Boards** page. **New Target** and **Archived targets** are in the header, and the **Targets** strip shows the targets you can see, with their date, estimate, status and progress. You see a target through its goals on the boards you belong to.\n\nTo give several targets one shared date and status, put them in a program, as [Planning With Programs](/resources/planning-with-programs) explains.",
            image: "/images/resources/guides/planning-with-targets-step-1.png",
            image_width: 1179,
            image_height: 160
          },
          %{
            title: "Creating a Target",
            content:
              "Click **New Target**. **Name** and **Target Date** are required, and **Description** is optional. Anyone signed in can create a target, and **Owner** shows that it's yours.\n\nClick **Create Target**. Stride opens the target's edit page so you can add goals.",
            image: "/images/resources/guides/planning-with-targets-step-2.png",
            image_width: 666,
            image_height: 485
          },
          %{
            title: "Adding Goals",
            content:
              "The edit page lists **Assigned Goals** and **Available Goals**. Click **Assign** to add a goal, or **Unassign** to take it off.\n\nAvailable goals are goals on boards you can open that aren't in a target yet. A goal belongs to one target at a time, so the other target's owner has to unassign it first. **Hide archived goals** starts ticked.\n\nTo assign a goal you need owner or modify access on its board, otherwise Stride says **Could not assign goal**. Who works on a goal is set on the goal itself, as [Using Stride With a Team](/resources/using-stride-with-a-team) explains.",
            image: "/images/resources/guides/planning-with-targets-step-3.png",
            image_width: 872,
            image_height: 253
          },
          %{
            title: "Editing a Target",
            content:
              "Click **Edit target** on the target's page, change its details, and click **Save Target**, which takes you back to the Boards page. Only the target's owner can edit it. Anyone else sees **Only the target owner can edit this target**.",
            image: nil
          },
          %{
            title: "The Target Page",
            content:
              "Click a target in the strip to open its page. It shows the date and status, the estimated completion date, and a bar of the goals' tasks by **Backlog**, **Ready**, **Doing**, **Review** and **Done**. Under **Goals**, each goal shows its own progress, and clicking it opens the goal page.\n\nThe owner can always open a target's page. A colleague can open it too when they can reach every board its goals are on, and reads it only: they see no **Edit target** or **Archive target**. Anyone missing one of those boards sees **Target not found**, even though the target is in their strip.\n\nWhen the target is in a program, its owner also sees **Remove from program**.",
            image: "/images/resources/guides/planning-with-targets-step-5.png",
            image_width: 1194,
            image_height: 328
          },
          %{
            title: "Progress and Status",
            content:
              "Progress counts the tasks under the target's goals. An archived task counts only if it was completed.\n\n- **Complete**: every goal is done.\n- **Missed**: the date has passed.\n- **At-risk**: the estimated completion is after the date. The estimate comes from how long tasks have been taking on those boards, so an estimate on or before the date reads **On-track** even when the work started slowly. Only when there's no estimate does Stride fall back to the calendar: the target is at risk when the share of work done trails the share of time gone by more than 15 points.\n- **On-track**: anything else, including a target with no goals.",
            image: nil
          },
          %{
            title: "Why This Target Is at Risk",
            content:
              "When a target is **At-risk**, its page shows **Why this target is at risk** under the header, with each reason that applies:\n\n- The estimate is after the date: finishing at the current pace would land after the target date. Reduce the remaining work or move the date.\n- It waits on another target: when the estimate is after the date because the target waits on another one, it also names the target it waits on and when that one is estimated to finish, since this target's own work is counted from that date. If you can't see that target, it's called another target. Dependencies between targets aren't turned on for everyone yet, so you may not see this reason.\n- There's no forecast yet: with no estimate, the target's completed work trails the time gone by since it was created by more than 15 points. Finish more of its work or move the date.\n- A goal has stalled: each stalled goal is listed with the agents holding it up, marked **Silent** or **Dormant** when the agent reports live, and **Stuck** or **Dormant** when it doesn't.\n\nOnly goals you can see are listed. A target that isn't at risk, an archived target, or one with no goal you can see shows no section.",
            image: nil
          },
          %{
            title: "Stepping In From the Target Page",
            content:
              "Next to each stalled goal, **Reassign** and **Reprioritize** let you get it moving again, without leaving the target page. They appear only for:\n\n- the target's owner, if they also belong to the goal's board, with any access, or\n- the board's owner. An org-admin counts as the owner of their Organization's boards.\n\nEveryone else who can open the page reads the reasons but sees no buttons, and Stride checks again when you confirm. No paid plan is needed. The section reloads after each change.",
            image: nil
          },
          %{
            title: "Reassigning or Reprioritizing a Goal",
            content:
              "The dialog lists the goal and the tasks under it that haven't started yet and that no one has claimed. Tasks in Doing, Review or Done are never changed.\n\n- **Reassign**: pick someone in **New owner**. Only the board's owner, members with modify access and org-admins are offered.\n- **Reprioritize**: pick a **New priority**: **Low**, **Medium**, **High** or **Critical**.\n\nClick **Reassign** or **Reprioritize** to apply it, or **Cancel**. A task that has moved on by the time you confirm is left alone, and the message names any task it skipped as already claimed.\n\nThe new owner gets one notification, for the goal, unless the goal was already theirs or you picked yourself. Reprioritizing sends none. While plans are on, notifications only come from paid boards, as [Free and Paid Boards](/resources/free-and-paid-boards) explains. Each changed task records the change in its history.\n\nThis is narrower than changing the goal's owner on its edit form, which moves all of its unfinished tasks. [Using Stride With a Team](/resources/using-stride-with-a-team) covers that.",
            image: nil
          },
          %{
            title: "Undo",
            content:
              "After a change, a message at the bottom of the page says **Goal reassigned.** or **Goal reprioritized.** and offers **Undo** for 8 seconds. Undo puts each task back the way it was, except a task that has been claimed or has moved on since. If the person a task was assigned to can no longer work on the board, the task comes back unassigned.\n\nYou can't undo a change once the 8 seconds are up, after you make another change, or after you reload or leave the page. If you've lost the right to step in, Stride says **You are no longer allowed to undo this change.**",
            image: nil
          },
          %{
            title: "Archiving a Finished Target",
            content:
              "Once a target is **Complete**, its owner sees **Archive target** on its page. Confirm, and the target leaves the strip. Only a complete target can be archived, so a target with no goals never can.",
            image: nil
          },
          %{
            title: "Archived Targets",
            content:
              "**Archived targets** in the Boards header lists them. Click **Unarchive** to bring one back. The owner can do this at any time. The list also shows colleagues' archived targets with goals on your boards, but only a target's owner can unarchive it. Anyone else gets **Target not found**. When there are none, the page says **No archived targets.**",
            image: nil
          },
          %{
            title: "The Goal Page",
            content:
              "Open a goal from its card on a board, from the target page, or from My Work. Members of the board can open it.\n\n- The header shows the goal's progress by column, and **Working on it** shows the people and agents involved.\n- **Hierarchy** lists the goal's tasks by column. Clicking one opens it for editing, which needs owner or modify access. A read-only member is sent back to the board with a message saying they don't have permission.\n- **Progress** and **Time** on the right sum up how it's going.\n- **History** records changes to the goal itself, such as **Assigned to**, **Reassigned** and **Priority changed**.\n\n**Back to Board** returns to the board. To create a goal and add its tasks, see [Working With Goals](/resources/working-with-goals).",
            image: "/images/resources/guides/planning-with-targets-step-9.png",
            image_width: 1219,
            image_height: 666
          }
        ]
      },
      %{
        id: "planning-with-programs",
        title: "Planning With Programs",
        description:
          "Group delivery targets that have to land together under one program, with one date, one status and one estimate for the whole effort.",
        tags: ["planning", "workflow"],
        content_type: "guide",
        reading_time: 6,
        created_at: ~D[2026-12-01],
        steps: [
          %{
            title: "What a Program Is",
            content:
              "A program groups delivery targets the way a target groups goals. Use one when several targets have to land together, such as a launch that needs a web release and two mobile releases, and you want one date and one status for all of it. [Planning With Targets](/resources/planning-with-targets) explains targets.\n\nA program holds targets and nothing else. It has no goals or tasks of its own, and programs never contain other programs. Everything it shows comes from its targets' goals, counted together.\n\nPrograms live on the **Boards** page. **New Program** and **Archived programs** are in the header, and when you can see a program, a **Programs** strip appears above the **Targets** strip.",
            image: "/images/resources/guides/planning-with-programs-step-1.png",
            image_width: 1195,
            image_height: 238
          },
          %{
            title: "Creating a Program",
            content:
              "Click **New Program**. **Name** and **Target Date** are required, and **Description** is optional. Anyone signed in can create a program, and the person who creates it is its owner.\n\nClick **Create Program**. Stride opens the program's page. To add targets, click **Edit Program**.",
            image: "/images/resources/guides/planning-with-programs-step-2.png",
            image_width: 911,
            image_height: 594
          },
          %{
            title: "Adding Targets",
            content:
              "The edit page lists **Member Targets**, **Available Targets** and, when there are any, **Unavailable Targets**. Click **Add** to put a target in the program, or **Remove** to take it out.\n\nAvailable targets are targets you can change that aren't archived and aren't in a program yet. You can change a target you own, or one with a goal on a board where you have owner or modify access. Read-only access isn't enough.\n\nA target is in one program at a time. Unavailable targets are already in another program, which the list names, and Stride never moves a target for you: it has to be removed from that program first.\n\nA member you can no longer see shows as **A target you can no longer see**, so you can still remove it. A member that's archived after it joins stays in the program and keeps counting.",
            image: "/images/resources/guides/planning-with-programs-step-3.png",
            image_width: 1174,
            image_height: 652
          },
          %{
            title: "Editing a Program",
            content:
              "Click **Edit Program** on the program's page, change its details, and click **Save Program**, which takes you back to the program's page. Only the program's owner can edit it. Anyone else sees **Only the program owner can edit this program**.",
            image: nil
          },
          %{
            title: "The Programs Strip",
            content:
              "Each card in the **Programs** strip shows the program's name, its target date, its estimated completion, its status, how many of its targets you can see, and a progress bar. The soonest target date comes first.\n\nYour own programs are always in the strip, even one with no targets yet. The strip also shows programs other people own when you can see one of their targets, but only the owner's cards open the program's page. For anyone else the card is plain text.",
            image: nil
          },
          %{
            title: "The Program Page",
            content:
              "Click your program in the strip to open its page. It shows the program's date and status, its estimated completion and how much of its work is complete. Under **Targets**, each member target has a row with its own date, status and progress, and clicking it opens the target's page.\n\nOnly the program's owner can open its page. Anyone else sees **Program not found**.",
            image: "/images/resources/guides/planning-with-programs-step-6.png",
            image_width: 1230,
            image_height: 557
          },
          %{
            title: "Progress and Status",
            content:
              "A program's numbers pool every goal of every member target, as if they were one big target. Progress counts the completed tasks under those goals out of all of them. The estimate multiplies the tasks still to do by how long tasks have been taking on those boards over the last 90 days. There's no estimate when nothing is left to do, or when no task on those boards was completed in the last 90 days.\n\nOnly goals on boards you can access are counted, so two people can see different numbers for the same program.\n\n- **Complete**: every goal is done.\n- **Missed**: the date has passed.\n- **At-risk**: the estimated completion is after the date, marked **Slipped**. An estimate on or before the date reads **On-track** even when the work started slowly. Only when there's no estimate does Stride fall back to the calendar: the program is at risk when the share of work done trails the share of time gone by more than 15 points.\n- **On-track**: anything else, including a program with no goals.\n\nThese are the same rules a target uses, measured from the day the program was created to its own target date. So two targets that each look fine can still add up to an at-risk program.",
            image: nil
          },
          %{
            title: "Taking a Target Out of a Program",
            content:
              "The program's owner removes a target from the edit page. A target's own owner can also take it out of any program, whoever owns the program: while the target is in one, its page shows them **Remove from program**. So a target is never kept in a program its owner doesn't want it in.",
            image: nil
          },
          %{
            title: "Archiving a Finished Program",
            content:
              "Once a program is **Complete**, its owner sees **Archive program** on its page. Confirm, and the program leaves the Boards page. Only a complete program can be archived.\n\n**Archived programs** in the Boards header lists them, newest first. Click **Unarchive** to bring one back to the Boards page. The owner can do this at any time. The list also shows colleagues' archived programs when you can see one of their targets, but only the owner can open or unarchive them. When there are none, the page says **No archived programs.**",
            image: "/images/resources/guides/planning-with-programs-step-9.png",
            image_width: 1230,
            image_height: 314
          },
          %{
            title: "Program Status Emails",
            content:
              "Stride checks every active program once an hour. When one of yours becomes **At-risk** or **Missed**, you get a **Program status changed** email that links to the program's page. Nothing is sent when a program gets back on track, and an unchanged status never emails twice. The owners of its member targets aren't told.\n\nThe email is on by default. Turn it off with **Program status** in your notification settings, as [Staying Informed With Notifications](/resources/staying-informed-with-notifications) explains. While paid plans apply, only an owner with paid access gets it.",
            image: nil
          }
        ]
      }
    ]
  end
end
