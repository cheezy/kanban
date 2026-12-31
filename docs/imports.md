# Importing from Jira (pilot)

This guide is for the org-admins of an Organization taking part in the Jira
import pilot, and for the Stride operators who set the pilot up for them. It
covers who can import, each step from connecting a Jira Cloud site to
**Undo import**, how not-started epics are rewritten by your team's agent,
and, plainly, what the pilot does not do yet.

The import is hidden behind the `jira_import` feature flag while it is a pilot
(see The feature flag below). Nothing about it shows for anyone the flag is
off for.

## Who can use it

- **An org-admin of an Organization** imports, into one of that
  Organization's workspaces. Select the workspace in the workspace switcher
  first: the import writes its boards into the workspace you are in.
- **A member** of the Organization sees the Imports page, but only a note
  naming the org-admins who run imports. A member cannot connect Jira, start
  or see a run, review a rewrite or undo an import.
- **Nobody** can import into a personal workspace, its owner included,
  whether or not the server enforces paid plans. The Imports page says
  imports run into an Organization workspace, or shows the plan prompt to
  someone without paid access where plans are enforced. On a self-hosted
  Stride, a site admin can
  [create an Organization](organizations.md#creating-an-organization), and
  its org-admins can then import into one of its workspaces.
- Every action re-checks the flag and the role, so an org-admin who is
  demoted while a page is open is refused on their next click.

## The feature flag

The pilot is turned on per person with the `jira_import` flag. A site admin
turns it on for each org-admin of a pilot Organization on the feature flags
page (`/admin/feature-flags`), by email. The flag has no gate for a whole
Organization, so turning the pilot on for an Organization means turning it on
for each of its org-admins. How flags work, and how to turn one off, is in
[Feature Flags](feature-flags.md).

With the flag off for a person:

- the Imports entry is not in their sidebar, and every import page redirects
  to their boards with "Imports are not available.";
- the rewrite API answers `404` to every API token they created, exactly as
  for a rewrite that does not exist. It also checks that the token's creator
  is still an enabled org-admin of the destination Organization;
- a fetch or import job queued for one of their runs stops without calling
  Jira, and the run ends **failed**.

Do not mention the import to people outside the pilot.

## What it imports

The pilot brings a Jira Cloud site's open work, and as much of its done work as
you choose, into new boards, one board per Jira project, named after the
project's key, such as "ABC (from Jira)". Work is sorted by where it stands in
Jira:

| Work in Jira | What happens |
|---|---|
| Started (an In Progress or review-like status) | Imported directly into Doing or Review, with its Jira key on the task |
| A not-started sub-task of a started story | Imported directly into Backlog |
| A not-started epic, or the not-started part of a started epic | Rewritten by an agent into a goal and tasks, which land in Backlog once you sign them off. Or left in Jira, if you choose |
| Issues with no epic | Grouped per project: the started ones imported directly, the rest rewritten or left in Jira |
| Done work the scope includes | Imported directly into Done, with the date it was resolved in Jira. Never rewritten |
| Work closed as won't do, cancelled or duplicate | Imported into Done and archived there with the reason, when you import **all** done work. Otherwise it stays in Jira |
| Work in a status named Blocked, or flagged in Jira | Imported like other work in its state, with the label `blocked` |
| Done work the scope leaves out | Stays in Jira |
| Restricted issues, those with a Jira security level or restricted to some roles | Never fetched, unless you [choose to import them](#restricted-issues) |

Nothing the import writes goes into Ready. Moving work to Ready stays a
person's decision.

An issue or epic imported directly keeps its assignee when Jira gives an email
address that belongs to a member of the Organization whose account is not
disabled, in any capitals. The import adds that person to the new board with
modify access, without telling them. Everybody else's work comes unassigned.

An epic with both started and not-started work is **split**: its started
work is imported as a goal now, and its not-started work is rewritten later
under that same goal.

## Before you start

- A Jira Cloud site at `<your-site>.atlassian.net`. Jira Data Center is not
  supported.
- A **classic** Jira API token for an account that can see the projects you
  want to import. Create it on Atlassian's API tokens page (the Connect page
  links to it) with a short expiry. Tokens with scopes are not accepted.
- An Organization workspace for the boards, selected in the workspace
  switcher.
- For the rewrites: one of these agents with its import plugin installed, in
  a project whose `.gitignore` lists `.stride_auth.md` and `.stride/`. The
  plugin's own README has the install steps.
  - Claude Code: `stride-import`
  - Codex CLI: `stride-codex-import`
  - GitHub Copilot CLI: `stride-copilot-import`
  - Gemini CLI: `stride-gemini-import`. It also needs a few lines in the
    project's `.geminiignore`, which its README gives.
  - OpenCode: `stride-opencode-import`
  - Pi: `stride-pi-import`. A separate review of the draft also needs the
    `stride-pi` plugin and your model provider's API key in an environment
    variable; the README has the version and the details. Without them one
    session drafts and reviews, and the draft says so.

## Step by step

### 1. Connect to Jira

Open **Imports** in the sidebar and choose **New import**. On the **Connect to
Jira** page, enter the Jira site address, the account email and the API
token, then choose **Test connection**. It says which site and account
answered. Choose **Save**.

The token is stored encrypted and is never shown again; the page only says
whether a token is saved. **Delete stored credential** removes it. A token
not used for 30 days is deleted for you.

### 2. Start a run

In the pilot no page starts a run yet: the Imports page says "No imports
yet. Starting one arrives in a later release." and does not list runs. A
Stride operator starts the run for you from a console on the server, with
the connection saved in step 1:

```elixir
user = Kanban.Accounts.get_user_by_email("<org-admin email>")
workspace = Kanban.Repo.get!(Kanban.Workspaces.Workspace, <workspace id>)
scope = user |> Kanban.Accounts.Scope.for_user() |> Kanban.Accounts.Scope.put_workspace(workspace)
{:ok, run} = Kanban.Imports.create_run(scope, %{connection_id: <connection id>})
```

The operator then sends you the run's address, `/imports/<run id>/scope`.
Keep it: in the pilot the run's pages are reached by their address only.

### 3. Choose the scope

On **Choose what to import**, choose the work in one of four tabs. Only the
open tab's choice is saved and fetched.

| Tab | What is imported |
|---|---|
| **Projects** | Everything in the chosen projects, or only some of their epics and the issues under them |
| **Boards** | Everything the chosen Jira boards' saved filters match. That can be more than a board shows: a sub-filter a Kanban board may have is not used. The board's columns are not copied |
| **Filters** | Everything the chosen saved filters match |
| **JQL** | Everything a query you type matches |

Projects, boards and filters show their open issue counts. A board or filter
the import cannot use is listed apart with the reason, such as a filter the
Jira account cannot see. Jira is asked about each board and filter in turn, so
a site with many takes a while to list. A filter is read again when the fetch
runs, so changing it in Jira before then changes what is imported. Which filter
a board uses is read when the boards are listed, and checked each time the
choice is counted. If the board has another filter in Jira by then, nothing is
fetched, the page loads the boards again and asks you to save again.

When you open the page again, a chosen project, board or filter that Jira no
longer lists is unticked, and a message names it. It stays in the saved choice
until you save.

Jira checks a typed query when you leave the box, and again when you save it. If
Jira cannot run it, its message appears under the box, in your language when Jira
has it, and the query is not saved. A warning from Jira about a query it can
still run, such as a value that does not exist, is shown there too. The query is
put in parentheses and the done
work choice below is added to it, so it cannot bring in work that choice leaves
out. An `ORDER BY` is dropped, and a query may have up to 10,000 characters. The query is sent only to your Jira site and kept
with the run.

#### Restricted issues

An issue with a security level in Jira, or one restricted to some roles with
**Restrict to** in a team-managed project, is skipped, whichever tab is used.
To import such issues, tick **Import issues with a security level too**. When
you save, the page says about how many there are and asks you to confirm,
because everyone on the destination board will be able to read them, whoever
can see them in Jira. A confirmation holds for the choice you saved: change it
and save again, and you are asked again. Untick the box and save to skip them
again, until the fetch starts.

The number comes from a Jira query on the security level, which may leave out
issues restricted with **Restrict to**, so more can be imported than it says.
Only issues that the Jira account you connected with can see are imported.
Restricted comments are always skipped.

This does not send any of their text to an agent. Restricted issues that are
started or done are imported directly, and so is a not-started sub-task of a
started story. For the rest there is a second choice, in
[Rewrite or import](#4-rewrite-or-import).

#### How much is fetched

The page shows about how many issues the choice fetches, the done work
included. One import can fetch at most 20,000. Above that the page warns you and
does not start the fetch: choose less, by project, epic or date, and import the
rest separately. Saving counts the choice again, and **Save and fetch** starts
only after that new count. If you change the choice while it counts, or someone
saves another choice for the same import, nothing is fetched and the page says
so.

A chosen epic that Jira does not list, because it was deleted or moved since
or because the list did not load, stays chosen and is shown apart. Untick it to
leave it out. When it was the only epic chosen in its project, the whole
project is then chosen. Untick an epic that was deleted before you fetch: Jira
can refuse a search that names an issue it no longer has, and the fetch then
fails.

**Done work to import** says how much finished work comes too:

| Choice | What is imported |
|---|---|
| None: leave done work in Jira | Open work only |
| Done in the last 90 days (the default) | Open work, and work resolved in the 90 days before the fetch starts. An issue your workflow closes without a resolution date counts from when it moved to a done status |
| All done work | Everything in the chosen work, with the issues closed without being done archived |

The 90 days are fixed when the fetch starts. Jira reads the date in your Jira
profile's time zone, so work done up to about two days earlier can come too.
When Jira has no resolution date for a done issue, its task takes the date of
its last move to a done status. So does an issue that was reopened after its
resolution date and then closed again. When the [mapping](#check-the-mapping)
moves a status into or out of Done, a task is completed on the day its issue
entered a status that counts as Done, if that was after Jira's date.

An issue counts as closed without being done when its Jira resolution is
Won't Do, Won't Fix, Declined, Cannot Reproduce, Cancelled or Duplicate; any
other resolution, or none, is work that was done. Only **All done work**
imports such issues. Each is archived when it is imported, with the
resolution as its note, or, for a duplicate, the issue it duplicates. It is
completed on the day Jira closed it, but the
[archived task retention period](retention-and-legal-hold.md#how-long-archived-tasks-are-kept)
starts at the import, however long ago that day was. An epic
closed this way that still holds other imported work, or work that has not
started, stays on the board when the fetch brings it: always under **All done
work**, and under the default when it was closed in those 90 days. Otherwise
the epic is not fetched, and its open issues come without a goal. A
not-started epic whose finished issues were all closed this way does not
become an empty goal: it is rewritten, or left in Jira. An issue that Jira
reopened, and that the mapping counts as done all the same, was finished later,
so its old resolution is ignored.

Metrics and forecasts count imported done work on the day it was completed in
Jira. Metrics show it at once, in the period they are set to. Forecasts use
the work completed in the last 90 days, shortly after the import ends; work
completed on the day of the import counts from the next day on.

Choose **Save and fetch**. The run page shows the fetch as it goes; when it
ends, everything chosen has been fetched and the run is ready for the next
step.

One fetch runs in a workspace at a time, so that two imports of the workspace
never fetch their issues from your Jira at once. While another import of the
workspace is being fetched, the run page says **Queued**, and the run goes on by
itself within about a minute of its turn coming. Runs that wait go one after
another, in the order they began to wait. If a server stops in the middle of a
fetch, the next run may wait up to half an hour; cancel the run that stopped to
let it go on sooner. Fetches in different workspaces do not wait for each other.

### 4. Rewrite or import

The **Rewrite or import** page lists each epic, and each project's issues
with no epic, with how many issues are started and not started. For each one
whose not-started work would be rewritten, you can choose **Leave in Jira**
instead and say why. The issues to rewrite are then not imported, and the
report lists them with your reason. **Put back** undoes the choice until you
import. A not-started sub-task of a started story is not one of them: it is
imported with the story either way, so an epic can show more issues as not
started than it has to rewrite.

An epic or group whose issues were all closed in Jira as won't do, cancelled or
duplicate, the epic included, says **Not imported: closed in Jira without being
done**, unless you chose to import all closed work.

To help you choose, the page counts, for each epic or group, the issues to
rewrite that need the most care. The epic itself is counted only when it has no
not-started issues, and the page then says that the counts are about the epic:

- they have no description, or one under 100 characters. Pictures, attached
  files, web addresses and the lines of a table do not count towards the 100;
- their description has no acceptance criteria: no checklist, and no
  *Acceptance criteria*, *AC* or *Definition of done* heading. Stride looks for
  those English headings only, so criteria under a heading in another language,
  or in a Jira field of their own, are not found;
- they had not been updated in Jira for 180 days or more when they were
  fetched;
- they have no story points and no time estimate;
- their title has the same words and numbers as an issue in another epic or
  group;
- they have five sub-tasks or more, so the work is already split up in Jira.

Where these counts are high, read the rewrite with more care, or leave the work
in Jira. An epic with none of them shows no such list, and the lists go away
once you press Import.

After Import, Stride copies the attached files of the issues to rewrite, so
they stay with the rewrite, unless you choose
[**Link to Jira only**](#5-preview-and-import) in the next step. A file it cannot store (its type is not one
Stride stores, it is too large, the Organization's storage is full, or Jira
refused it or kept failing to send it) is listed for the agent as a link to
Jira instead. A file that a restricted Jira comment embeds, links to or names
is left out altogether; a comment that only describes a file, without its name
or its number, is not enough. That holds for another issue's file too, when
the comment links to it, gives its number, or gives its full name with the
extension. A name one of the comment's own issue's files has is taken to mean
that file; any other name leaves out every file of that name in the import, so
a file you expected can be missing. When Stride cannot tell which file an embed
or a link means (its name is no file's, or two different files are embedded
under a name only one file has), or could not read all of an issue's comments
and worklogs, it leaves out every file of that issue. It can only know of restricted comments
that the Jira account you connected with can read, on issues the import keeps:
the comments of a restricted issue that is not imported hide nothing on others. The text to be rewritten
goes to your team's agent and its model provider.

When you imported [restricted issues](#restricted-issues), those to be
rewritten are kept from the agent. They are not imported, and the report lists
them under **Left in Jira**. To have them rewritten, choose **Let the agent
rewrite them** and confirm: their text and files then go to the agent and its
model provider, and everyone on the board can read the tasks written from
them. The choice covers the issues the confirmation counts: one that joins
them later, as when you change the mapping, is kept from the agent until you
choose again. **Take back** undoes the whole choice until you import.
Restricted issues that are started or done are never sent, not even as
background to an epic. An issue that is sent can still name the key of a
restricted one, as its link, its sub-task or in another field, but not its
title.

### Check the mapping

**Mapping**, linked from the run page and from the preview, shows what each
Jira value of the work imported directly becomes. Every value starts with a
default, so you can skip the page when the preview looks right. It has five
tabs:

- **Status**: the column each status goes to, Backlog, Doing, Review or Done.
  Ready is not offered, because an agent could claim the work before anyone
  has looked at it.
- **Types**: whether each issue type becomes work, a defect or a goal. Epics
  always become goals. A type can become a goal only when none of its issues
  is a sub-task or under an epic, since a goal cannot be inside another.
  **Stories with sub-tasks become goals** turns each issue that has imported
  sub-tasks and no epic above it into a goal holding them.
- **Priority**: the Stride priority each Jira priority becomes.
- **Labels**: each label's name and color. Give a label the name of another
  one to merge the two. **Separate** undoes the merge: the label has the name,
  the color and the labels merged into it that it had before. A label that looks
  like it holds a credential is hidden, though Import writes it as it stands
  unless you give it another name.
- **People**: the people the fetched issues name who match nobody in your
  Organization. See [Invite unmatched people](#invite-unmatched-people).

A status whose name is not its column's brings a label with that name, such as
`jira-status: QA Testing`, so moving a status can add or remove a label. A move
that would undo a merge you made, or bring a second label of one name, is
refused until you change the label.

Choose **Save** on each of the first three tabs you change; a label is saved
when you save its editor, and inviting somebody needs no save. A change that is
refused says why, and nothing of it is saved. An open preview shows a saved
change at once. When somebody else saves the mapping while you have picks you
have not saved, the page says so and does not overwrite their change. The
mapping can be changed until **Import** is chosen. It applies to the work
imported directly, not to the work being rewritten.

### Invite unmatched people

Import assigns work to a person only when their Jira email address belongs to
an enabled member of your Organization. The **People** tab of the Mapping page
lists everybody else the fetched issues name, with **Invite** beside each
address Jira shows. Jira can hide a person's address; that person cannot be
invited from here. Nobody is listed only for a restricted comment, or only for a
change of a comment, a file or logged time.

**Invite** sends a workspace invitation, the same one the workspace settings
send. Whoever accepts takes a seat in your Organization as a guest of the
workspace, and is on no board until Import adds them. The address comes from
Jira and is not verified, so whoever holds that mailbox can accept.

- Somebody who accepts before **Import** is chosen is matched, and gets their
  work. Import matches people as it writes each board, so somebody who accepts
  later gets their work only on boards not written yet. On the others it stays
  unassigned.
- Only so many invitations go out an hour for each person who invites. The
  others show as **Waiting to be sent** and are sent as the limit allows, also
  after Import. One that waits is not sent when the import fails, is cancelled
  or is undone, when the person who chose Invite is no longer an org-admin, or
  when, in the meantime, the person is removed from your Organization, deletes
  their account while a member of it, or has an invitation revoked.
- If the email does not arrive, choose **Resend** beside the invitation in the
  workspace settings. The People tab shows a person as **Invited** once their
  invitation is made, whether or not the email got through.

### 5. Preview and Import

**Preview** shows, per board, the goals and tasks Import will write, the
columns they land in, how many of them Import archives, the epics rewritten and
left in Jira with how many issues that is in each, the Jira links that cannot
become dependencies, and any text that looks like a credential. Work imported
directly brings that text along. An issue to be rewritten is kept from the agent
because of it (see [step 6](#6-rewrite-with-claude-code)), so
remove the text in Jira and fetch again before you import. Anything listed under **Fix
these before Import** must be fixed first. Choose **Import**. Each board is
written whole or not at all, and the run page updates as they finish. If
somebody changes the mapping or what is left in Jira while your preview is open,
the page says that it is outdated and builds a new one, and you can choose
**Import** once that is shown. Nothing is imported from an outdated preview.

Each board also shows up to twelve **sample cards**: the first task of each type
in each column, goals included, drawn as the board will draw them and each
linked to its Jira issue. Work to be rewritten has none, since its tasks are
not written yet. Use the cards to check that your
[mapping](#check-the-mapping) does what you meant. A sample card shows no
assignee, because Import matches people when it writes the board, and a goal's
card leaves its description out. A title or a label that looks like it holds a
credential is hidden on the card, though Import writes it as it stands. The
title of such an epic is hidden on the other import pages too. A task
whose epic becomes a goal on another board has no goal, and its card says so.

Import copies the files attached in Jira. To copy none, tick **Link to Jira
only** before you choose **Import**. The choice is saved as you tick it, holds
for the whole run and cannot be changed after Import. Every file then stays in
Jira, and each task lists its own as links under **Jira data not mapped to
Stride**. The files of the issues to rewrite stay in Jira too: the agent gets
their names and links, but cannot open them. Such a link needs a Jira login and
stops working when the team leaves Jira. A description or comment that shows
an image still names it as attached.

Once a board is written, Stride copies the files attached to its imported
issues from Jira onto their tasks, with their Jira upload time and, where the
uploader's email matches a member, their uploader. The board can be used
meanwhile; the files appear when the copying is done, usually after a few
minutes. A file whose name an image or file embedded in a comment carries goes
on that comment, when no other file of the issue has the same name (capitals
make no difference) and nothing else of the issue that the import shows embeds
it. Every other file goes on the
task itself. A file follows the same rules as an upload: its type, its contents,
its size, the number of files a task can hold (the oldest are kept) and the
Organization's storage. A file that breaks one, or that Jira refused or kept
failing to send, is not copied: the task lists it under **Jira data not mapped
to Stride** with the reason and a link to it in Jira. A file that a restricted
Jira comment embeds, links to or names is left out, by the same rules as for
the issues to rewrite, and is not listed. If the copying was cut off, by a
restart for one, a daily job starts it again for the files still missing.
The [report](#8-read-the-report) counts every file and can try the failed ones
again.

### 6. Rewrite with Claude Code

The step is for every supported agent, not only Claude Code.

When the import has finished, the run page lists each rewrite. One whose
issues have files shows **Preparing** until they are copied, usually a few
minutes; when Jira is slow or limits requests it can take longer. The page
updates by itself, and then shows the command to run. Choose your agent in the
tabs above the list: Claude Code, Codex CLI, GitHub Copilot CLI, Gemini CLI,
OpenCode or Pi. The page then shows the command for that agent. The rest of this
step is the same for each of them, with two exceptions: in Pi the second agent
below needs more setup (see [Before you start](#before-you-start)), and in Codex
CLI, GitHub Copilot CLI and Pi the agent does not read PDF files. In Claude Code,
for example:

```
/stride-import:rewrite-epic 41 42
```

In a project with a `.stride_auth.md` holding the Stride API address and a
**workspace token** for the destination workspace (an org-admin creates one
in the Tokens section of the workspace settings, `/workspace/settings`), run
that command in your agent. Add `--dry-run`
the first time to see a draft without sending it. Add `--with-files` to have
the plugin download the files copied for each rewrite, so the agent reads the
screenshots and documents and names the tasks each one belongs to; without it,
no file is copied onto the tasks at sign-off. When your agent does not read PDF
files, check the drafted tasks against each PDF yourself. For each rewrite the
plugin fetches the epic's frozen bundle, drafts a goal and its tasks, has a
second agent check the draft's coverage, and sends the draft to Stride. Nothing
reaches a board until you sign it off.

An issue whose text looks like it holds a credential is **held out** of the
bundle: the agent never sees it, and the rewrite counts it as uncovered until
someone drops it with a reason. The preview lists these issues before you
import, each with the field to look at.

A rewrite marked **Rebuild needed** has a bundle built with an earlier mapping.
In the pilot the mapping cannot be changed after **Import**, so you should not
meet this mark yet. **Rebuild bundle** builds the bundle again from the issues
already fetched, with the mapping as it is now; the rewrite shows **Preparing**
until it is ready. A draft is kept, but when the issues read differently every
tick is cleared, and the run page and the review page say that the draft was
written before the bundle was rebuilt. The review page names, under each task
and under the goal, the issues it was written from that the new bundle does not
have. A goal written from an epic that is gone cannot be signed off: send the
draft back or discard it. If the plugin sends a draft of the earlier bundle, Stride
refuses it, and the plugin fetches the new bundle and drafts again, once.
Stride keeps the fetched issues for 14 days after the import; after that the
bundle cannot be rebuilt, and the one it has still works. If the issues go while
the bundle is being built, an open page says that it could not be built again.

### 7. Review and sign off

Open a drafted rewrite from the run page. **Review the draft** shows the
draft's goal and tasks beside the Jira issues they were written from, the
coverage report, and the agent's own findings. For each Jira issue:

- tick it once you have checked the tasks that cover it;
- **Mark dropped**, with a reason, for an issue that should not become work,
  such as one held out for a credential;
- or leave a task out.

**Send back** returns the draft to the agent with a note. The plugin gives the
agent your note as a description of what to change; a note cannot change the
agent's rules. **Discard draft**, on the run page, deletes the draft with every
tick, drop and note on it, and the rewrite waits for the agent again. **Leave in
Jira** closes the rewrite, writes nothing and deletes the files copied for it.
**Sign off** is possible only once every issue is covered or dropped and every
issue is ticked; it writes the goal and tasks into Backlog, each task with a
**Written from** panel linking to the Jira issues it cites. For a split epic,
the tasks go under the goal the import already wrote.

The files a task cites are copied onto it shortly after the sign-off, one
copy per task, with the person who uploaded each to Jira and the time they
did, and an open task shows them as they arrive. The board's plan and the
storage quota are checked then, and a file on two tasks counts twice. A file
they refuse is tried again every day while its rewrite holds it, and the
rewrite's page lists it under **Files not on their tasks yet** until then.
**Retry files** below that list tries them at once instead of waiting for the
next day, under the board's plan and limits as they are now: press it after
freeing storage, deleting files from a full task or changing the plan. Only an
org-admin can press it. The list updates by itself as files reach their tasks;
a file refused again stays listed, and is still tried every day. Deleting the
rewrite's board ends this: a file still waiting then stays in Jira, even for a
task you moved to another board.
Three kinds of file are not copied, and the coverage report warns about each
by its name in Jira before you sign off: a file a task cites but the agent
never downloaded, a file no task cites that the agent did not mark as not
needed, and a file cited only by tasks you left out. Signing off deletes
Stride's copy of each; the file stays in Jira.

### 8. Read the report

The run page's **Import report** counts every fetched issue once, under one
of these outcomes:

| Outcome | Meaning |
|---|---|
| Imported | Written directly to a board, even if its task was deleted since |
| Rewritten into tasks | Covered by a rewrite that was signed off, even if its task was deleted since |
| Waiting for a rewrite | In a rewrite still waiting for the agent or for review |
| Held out of a rewrite | Held out of an open rewrite for text that looks like a credential |
| Dropped with a reason | Dropped whole in a signed-off rewrite, by the agent or by the person signing off, with the reason |
| Left in Jira | In an epic or rewrite left in Jira |
| Restricted, not sent to the agent | A restricted issue that had not started, in an import that did not let the agent have it. Nothing was written for it |
| On a board that failed | On a board that could not be written. An issue is counted by its own project's board, even when its epic is in another project |
| On a board deleted since | Its board was deleted after the import. A task moved to another board before then is still there |
| Being written | On a board that is still being written |
| Not written | Neither written nor accounted for otherwise, such as an issue a signed-off rewrite neither cites nor drops, or one closed as won't do, cancelled or duplicate when the run did not import all done work |

The report also lists the work
left in Jira with the reason, who chose it and when, and the people the
issues name who match no Stride user, by display name only. Nobody is listed for a
restricted comment, or for a change of a comment, a file or logged time. Somebody whose
Jira issues were imported unassigned stays on that list after joining, since
Import does not assign them afterwards. Restricted issues are not fetched unless
you chose to import them, so the report notes them rather than counting them.
When you did, they are counted like any other, and those not sent to the agent
are listed by key.

When the issues have files, **Files** counts each one once too:

| Outcome | Meaning |
|---|---|
| Copied to Stride | Copied onto its task, even if it was removed there since |
| Left as links to Jira | Not stored, for the reason listed with it, or on an issue whose rewritten tasks do not use it |
| Could not be copied | Jira refused it, or kept failing to send it |
| Waiting to be copied | The copying has not come to it yet, or the plan or a limit refused it onto a rewritten task, which is tried again every day, or at once with **Retry files** on the rewrite's page |
| Waiting for a rewrite | On an issue whose rewrite is not signed off yet |
| On issues of a board deleted since | Its issue's board was deleted after the import. A task moved to another board before then keeps the files it already had |
| On issues with no task in Stride | Its issue was left in Jira, dropped, held out or never written, or its tasks were deleted |
| On restricted comments, never copied or listed | Only counted; its name is not shown |

The files left as links and those that failed are listed with their issue, the
reason and a link to Jira, the first 200 of each. **Retry failed files** starts
the copying again for the failed ones only: they show as waiting, and the
counts update by themselves. The copying asks Jira with the saved connection
and the rights of the person who started the import, so when either is gone,
or the workspace is archived, the button says so and changes nothing. Until a
file is copied, its task still lists it as not copied. A failed file on an
issue being rewritten, or on a task deleted since, cannot be tried again.

What was fetched from Jira is deleted 14 days after the import, and at once
when every board failed. The report still counts every issue and file after
that, from a list Stride keeps for it: each issue's key, title, status and epic,
and its files' names and Jira addresses. It no longer lists the people who
match no Stride user, and failed files can no longer be retried. A file still
waiting to be copied by then counts as one that could not be copied. A run whose
fetched data was deleted before Stride kept that list shows its boards and the
work left in Jira, and counts nothing. **Undo import** deletes the list. An
import that failed on every board has nothing to undo, so its list is deleted
14 days later.

#### Download the report

**Download as JSON** and **Download as CSV**, at the top of the report, send it
as a file, `stride-jira-import-report-<run>.json` or `.csv`. They appear once
you press **Import**, and also on an import that failed. The file is complete:
it has every issue and every file of the run, where the page lists the first 200
files. Only an org-admin can download it, and each download is in the audit log.
When the report counts no issues, only the JSON is offered, with the boards and
the work left in Jira; an address you saved for the CSV then sends its header row
alone.

The CSV is one table, with a row for each issue and then a row for each file:

| Column | What is in it |
|---|---|
| `kind` | `issue` or `file` |
| `issue_key` | The issue's Jira key; for a file, the key of its issue |
| `title` | The issue's title; empty for a file |
| `file_name` | The file's name; empty for an issue |
| `outcome` | Where it ended up, as below |
| `reason_code` | Why, as a fixed word, when the outcome does not say it |
| `reason` | The reason a person or the agent gave for dropping an issue or leaving it in Jira |
| `board` | The Jira project whose board the issue belongs to |
| `jira_url` | The issue or file in Jira |

The codes are the same in every language. The `outcome` of an issue is
`imported`, `rewritten`, `awaiting_review` (waiting for a rewrite), `held_out`,
`dropped`, `left_in_jira`, `restricted_not_sent`, `failed` (on a board that
failed), `board_deleted`, `writing` (being written) or `not_written`. The
`outcome` of a file is `copied`, `linked` (left as a link to Jira), `failed`,
`waiting`, `in_rewrite` (waiting for a rewrite), `board_deleted`,
`not_imported` (on an issue with no task in Stride) or `restricted`.

An issue's `reason_code` is empty or one of these:

| `reason_code` | Why |
|---|---|
| `dropped_by_person`, `dropped_by_agent` | Who dropped it; `reason` says why |
| `left_by_person` | An org-admin left it in Jira; `reason` says why |
| `credential_shaped_text` | It holds text that looks like a credential, so the agent was not sent it |
| `restricted_in_jira` | It is restricted in Jira, so the agent was not sent it |
| `closed_without_being_done` | It was closed in Jira without being done, and the import left such issues out |
| `not_covered_by_rewrite` | Its rewrite was signed off and no task came from it |
| `not_allowed` | Its board failed: the person who started the import can no longer import into the workspace |
| `workspace_refused` | Its board failed: the workspace was archived or left |
| `connection_missing` | Its board failed: the Jira connection was deleted |
| `not_importable` | Its board failed: an issue cannot be written as a task |
| `nothing_to_write` | Its board failed: nothing was left to write |
| `invalid_row` | Its board failed: an issue was refused when it was written |
| `write_failed` | Its board failed for another reason |

A file's `reason_code` is empty or one of these:

| `reason_code` | Why |
|---|---|
| `restricted_comment` | A restricted comment points at it |
| `restricted` | A restricted comment points at it, or may |
| `not_used` | No task from the rewrite uses it |
| `bad_name` | It has no name Stride can store |
| `empty` | It has no bytes |
| `type_not_stored` | Stride does not store files of its type |
| `type_mismatch` | Its name or contents do not match its type |
| `too_large` | It is over the size limit, or larger than Jira said |
| `too_many_files` | Its task already has as many files as a task may have |
| `link_only` | The import was set to leave its files in Jira |
| `plan` | The workspace's plan does not include attachments |
| `quota` | Storage ran out while the files were being copied. Copying stops at the first file that does not fit, and freeing space later does not start it again |
| `failed` | Jira refused it, it could not be read or stored, or it was still waiting when the fetched data was deleted |

A cell that starts with `=`, `+`, `-`, `@` or another character a spreadsheet
reads as a formula has a `'` put before it, so a Jira title cannot run as one.
So has such a character after a semicolon, a vertical bar, a tab or a line break
inside a cell, where some spreadsheets start a new one. A comma inside a cell is
safe because the cell is quoted, so keep the quote setting on when you import
the file into a spreadsheet by hand.

The JSON file has the text as it is. `issues` and `files` have the same entries
as the CSV, under the same names, and the file adds:

| Key | What is in it |
|---|---|
| `schema` | `stride.jira_import_report.v1` |
| `generated_at` | When the file was made |
| `run_id`, `status` | The import and its status |
| `counted` | `false` when the report counts no issues |
| `restricted_issues_included` | Whether the import was set to include restricted issues |
| `totals`, `issue_counts`, `file_counts` | How many issues and files there are, in all and for each `outcome` |
| `boards` | The boards, with the error of one that failed |
| `left_in_jira` | The work left in Jira, by epic, with the reason, who left it and when |
| `dropped` | The dropped issues, with the reason and whether a person or the agent dropped it |
| `unmatched_people` | The people who match no Stride user; `null` once what was fetched is deleted |

The file leaves out the title of an issue that is restricted in Jira or was ever
held out of a rewrite, with its files' names and addresses. A reason can repeat
what such an issue says, so the file also leaves out every reason given for
dropping an issue of the same epic or leaving it in Jira. The same goes for the
issues of one project that have no epic. The run page still shows those reasons.
Once a board is deleted, Stride no longer knows which issues of an epic rewritten
for it were held out, so none of that epic's issues has a title in the file, even
one on another board. The name and address of a file on a restricted comment are
left out too, and so is any title, reason or file name that looks like a
credential. The row is still there, so the counts add up.

### Download all Jira data

When the fetch ends, Stride stores one file with every issue it fetched. **Download
all Jira data** on the run page sends it from then on, also after the 14 days
above. It is deleted when the import is cancelled, is undone or fails: an import
fails when none of its boards could be written, so download the file before you
press **Import** if you cannot do without it. Only an org-admin can download
it, and each download is in the audit log.

Cancel an import you have fetched but not imported before you archive its
workspace. Archiving keeps the file and the fetched issues, but nobody can open
the import after that, to download them or to delete them.

The file is `stride-jira-data-<run>.jsonl.gz`: gzip-compressed JSON lines, one
issue per line, with its fields, comments, history and links, and the names and
Jira addresses of its files but not the files themselves. It also holds the
email addresses and account ids Jira gave for people, so treat it as you would
a Jira export. It never holds the Jira API token, but it keeps the text of every
issue as Jira has it, credentials that someone pasted there included.

Long lists are cut as in the import itself: an issue keeps its newest 500
comments, and of its work log only the entries Jira sends with a search, the
first 20.

A comment, work log entry or file restricted in Jira is only a mark that
something was there. So is every change of a comment in the history, because
Jira does not say there whether the comment was restricted. On an issue with a
restricted work log entry, or with more than the 20 that were sent, every change
of logged time in the history is a mark too. Issues the run did not fetch, such
as restricted issues you did not choose to import, are not in it.

The file counts towards the Organization's storage, though a full quota does not
stop it. A run fetched before Stride kept this file has no button; start a new
run to get one. If Stride cannot store the file, the fetch tries again for a
while, then fails and says so.

### 9. Undo import

**Undo import** on the run page deletes every board the run created and
everything on them, the files copied from Jira included, and the run's links
to Jira. The file behind **Download all Jira data** and the list the report
counts are deleted too, so download both first if you want to keep them. Copying that is still going on stops. Before it runs, the
confirmation lists the boards and anything that has changed on them since the
import, such as added tasks, comments or tokens; if anything has, you type
the first board's name to confirm. An imported task you moved to another board
is one of those changes: it stays on that board with the files it already has,
but files still to be copied onto it stay in Jira. The saved connection is kept.
An undone run cannot be imported again.

A legal hold on a board the run created, on its workspace or on the
Organization stops the whole undo: no job is cancelled and nothing is deleted.
The run stays imported, its page says when and why the undo was refused, and
the refusal is in the audit log as `import_undo_refused`. Once the
[hold is released](retention-and-legal-hold.md), you can undo the import.

## Importing again

To import again, start a **new** run (step 2): an undone run stays undone.
Choices do not carry over, so make the Rewrite or import choices again. You
can make different ones, for example leaving a different epic in Jira.

After Import you can still leave a pending rewrite in Jira from the run
page. The work already imported for that epic stays.

## Privacy and notifications

- Importing, signing off and undoing send nothing: no email, push
  notification, webhook, notification or decision is created. Board pages
  that are open reload, and that is all. **Invite** is the exception: it sends
  one email to the address you chose.
- Every step is recorded in the Organization audit log as an `import_` event:
  the connection saved or deleted, the run started, imported or undone, each of
  the two choices about restricted issues when it is allowed, with the number of
  issues, all the Jira data or the report downloaded, the bundle fetched or
  rebuilt, a source
  file downloaded, the draft
  submitted, sent back or discarded, each rewrite signed off or left in Jira,
  an undo refused because of a legal hold,
  and every action refused because the person is not an org-admin. A
  background job uses the rights of the person who created the import, so when
  they stop being an org-admin the refusal names them, whoever pressed the
  button; `surface` is then `oban`. A choice about restricted issues that
  cannot be recorded is not saved.
- The Jira token is stored encrypted and never returned by any page or API.
- Import only data you are allowed to move into Stride. The pilot is meant
  for Organizations that have agreed to it.

## Limits of the pilot

The pilot is the first step of the
[phased delivery](plans/IMPORT-FROM-JIRA-DESIGN.md#23-phased-delivery). It
does not yet:

- start a run or list runs from the Imports page (an operator starts it);
- rewrite with an agent other than Claude Code, Codex CLI, GitHub Copilot CLI,
  Gemini CLI, OpenCode and Pi;
- connect to Jira Data Center or sign in with OAuth: Jira Cloud with a
  classic API token only;
- offer custom field mapping, or matching a person to a Stride user by hand;
- change the mapping after **Import**;
- re-sync with Jira, finish a migration or mark issues moved to Stride.

Two rules are not limits of the pilot and will stay: an import goes only into
an Organization workspace, and only the Organization's org-admins run it (see
[Who can use it](#who-can-use-it)).

A run is limited to 20,000 issues, by Jira's approximate count when the fetch
is started from the Scope page, to 500 MB of fetched data, and to 500 comments
per issue. Older comments are only checked for restricted ones that point at a
file. An operator can change the issue limit with `config :kanban,
Kanban.Imports, max_issues:`.

## For developers

- [Import from Jira: Implementation Design](plans/IMPORT-FROM-JIRA-DESIGN.md) — the whole design, its phases and its decisions.
- [Jira import test site](plans/jira-import-test-site.md) — the purpose-made Jira Cloud site the import and the pilot demo are tested against.
- [GET /api/import_rewrites/:id](api/get_import_rewrites_id.md), [GET /api/import_rewrites/:id/bundle](api/get_import_rewrites_id_bundle.md), [GET /api/import_rewrites/:id/files/:file_id](api/get_import_rewrites_id_files_file_id.md) and [POST /api/import_rewrites/:id/draft](api/post_import_rewrites_id_draft.md) — the rewrite API the plugin calls.
- [Telemetry](telemetry.md) — the import events, `[:kanban, :import, ...]` in its event reference.
