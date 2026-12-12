# Jira import test site

This note describes the Jira Cloud site built for the Jira import work
(goal G580, task W3050). Every later import task, the recorded adapter
fixtures and the MVP exit demo test against the same known data, so the
projects, issues and settings below are the reference: when a test needs a
case, look here first, and when the site changes, change this note in the
same commit.

The site is the "real Jira Cloud site made for the purpose" that the End to
end row of the design's
[testing strategy](IMPORT-FROM-JIRA-DESIGN.md#22-testing-strategy) asks for.
It holds made-up data only: no customer data and no personal Jira site.

- **Built:** 2026-12-11, through the Jira REST API with a site admin account
- **Plan:** Jira Software Standard trial (issue security levels need a paid
  plan). When the trial ends the site drops to Free and the security level
  stops working; start a new trial or rebuild on a fresh site
- **Site address:** `<test-site>.atlassian.net`. The real address is not
  written here (the fixtures scrub it too); it is kept with the API token

## Access and the API token

The site has one human account, its admin. Ask the person who owns the site
for access rather than sharing their account.

To call the API, create a token for your own account on the site:

1. Sign in to the site, then open `https://id.atlassian.com/manage-profile/security/api-tokens`.
2. Choose **Create API token**, give it a name that says what it is for and
   an expiry of 90 days or less, and copy it once.
3. For a read-only check of scoped tokens, also choose **Create API token
   with scopes**, app **Jira**, scope type **Classic**, scopes
   `read:jira-work` and `read:jira-user`.

Keep the token in your password manager. To use it from a shell, put it in a
file outside the repository that only you can read (for example
`~/.config/stride/jira-test-site.env`, mode 600), never in the repository,
a fixture, a task or a comment. Classic tokens authenticate with Basic auth
(email and token) against `https://<test-site>.atlassian.net/rest/api/3/...`.
Scoped tokens are refused there with `401`; they work only through
`https://api.atlassian.com/ex/jira/<cloudId>/rest/api/3/...`, where the
cloud id comes from `https://<test-site>.atlassian.net/_edge/tenant_info`.

## Site settings

| Setting | Value | Why it matters |
|---|---|---|
| Account profile time zone | UTC-5, not UTC | JQL date literals are read in it (Appendix A question 3, design §13.5) |
| Time tracking | On; 8 hours a day, 5 days a week; an original estimate of `3d` is stored as 86,400 seconds | Appendix A question 8 and complexity from estimates (design §10.5) |
| Attachments | On | Attachment copy (design §14.3) |
| Comment visibility | Project roles only; group visibility is turned off on this site | Restricted comments (design §14.2) |
| Resolutions | Done, Won't Do, Duplicate, Cannot Reproduce | Done-path resolutions (design §10.3) |
| Priorities | Highest, High, Medium, Low, Lowest (the default scheme) | Priority mapping (design §10.4) |
| Link types | Blocks, Cloners, Duplicate, Relates | Dependencies (design §10.7) |
| Security | Scheme `STRA security` on STRA with one level, `Restricted` (members: the `jira-admins` group). The `Set issue security` and `Administer projects` permissions were granted to that group in STRA's permission scheme, and the admin account was added to STRA's Administrators role | Restricted issues are skipped (design §9.2, §20) |
| STRA edit screen | `resolution` was added to the default edit screen so the Won't Do and Duplicate resolutions could be set; the workflow's Done transition has no screen | How the done cases were made |

### Custom fields

All are global fields on STRA's screens. STRB is team-managed, so they do not
apply there.

| Field | Type | Set on |
|---|---|---|
| Acceptance Criteria | Paragraph (multi-line text) | STRA-17 |
| Customer Tier | Single select: Gold, Silver, Bronze | STRA-17 |
| Platforms | Multi select: Web, iOS, Android | STRA-17 |
| Target Date | Date | STRA-17 |
| Severity Score | Number | STRA-17 |
| Notes | Short text | STRA-17 |
| Notes | Paragraph; a second field with the same name (design §11.1) | STRA-9 (holds the fake token) |
| Region | Cascading select: Americas (Canada, Brazil), EMEA (Germany) | STRA-17 |
| Reviewer | User picker | STRA-17 |
| Docs URL | URL | STRA-17 |
| Flags | Checkboxes: Regulated, Customer-facing | STRA-17 |

Story points use the site's `Story Points` field on STRA. STRB's
`Story point estimate` field is not set on any issue.

## Projects

| Key | Name | Style | Holds |
|---|---|---|---|
| STRA | Stride Import A | Company-managed Scrum (board `STRA board`) | Six epics, their children, issues with no epic, sprints, versions, components, the security level and the custom fields |
| STRB | Stride Import B | Team-managed Kanban | Two epics, a review-like status (`In Review`) and the cross-project links |

The site also has two starter projects that Jira created with it, `KAN` and
`SAM1`. They are not part of the test data; leave them out of a run's scope.

Statuses: STRA has To Do, In Progress and Done. STRB adds In Review (In
Progress category).

## Epics and what each exercises

The status category decides the path (design
[§6A.2](IMPORT-FROM-JIRA-DESIGN.md#6a2-the-choice-and-the-recommendation)):
To Do is not started, In Progress is started, Done is done.

| Epic | Status | Children | Exercises |
|---|---|---|---|
| STRA-1 Card vault (not started) | To Do | STRA-7 story (To Do, 6 points, sub-task STRA-8, two attachments, future sprint); STRA-9 task holding the fake token | A whole epic that is rewritten; an issue held out of the bundle by the token scan |
| STRA-2 Search filters (split) | In Progress | STRA-10 story (In Progress, 2.5 points, 1d estimate, worklog) with sub-tasks STRA-11 (To Do) and STRA-12 (In Progress); STRA-13 story (To Do, 7 points, rich description) with sub-task STRA-14 (To Do); STRA-15 task (Done, 8 points); STRA-16 bug (In Progress, unassigned) | A split epic; a not-started sub-task of a started story (STRA-11, straight to Backlog); a not-started sub-task of a not-started story (STRA-14, rewritten) |
| STRA-3 Onboarding emails (started) | In Progress | STRA-17 story (In Progress, every custom field, comments, worklogs, 12 attachments); STRA-18 task (Done) | An epic imported as it is |
| STRA-4 Legacy export (done) | Done | STRA-19 (Done, resolution Done, fix version 1.0); STRA-20 (Done, Won't Do); STRA-21 (Done, Duplicate of STRA-19) | Done work for phase 1b and the End to end row |
| STRA-5 Billing reports (leave in Jira) | To Do | STRA-22, STRA-23 (both To Do; STRA-23 ranked above STRA-22 and clones it) | An epic the run leaves in Jira; rank order |
| STRA-6 Audit log (closed epic with an open child) | Done | STRA-24 (To Do) | A Done epic with an open child (design §6.2, §13.2) |
| STRB-1 Mobile settings (not started) | To Do | STRB-2 story (To Do) with sub-task STRB-3 | A team-managed epic that is rewritten |
| STRB-4 Notifications inbox (split) | In Progress | STRB-5 story (In Review, assigned); STRB-6 task (To Do); STRB-7 task (Done) | A team-managed split epic; a review-like status mapping to the Review column (design [§10.3](IMPORT-FROM-JIRA-DESIGN.md#103-status-to-column)) |

## Special issues

| Issue | What it holds |
|---|---|
| STRA-9 | A string shaped like an Atlassian API token (it starts `ATATT3x` and is about 200 characters long; it is made up and spells out that it is not real) in the description, in a comment and in the second `Notes` field. The string is not copied here so that secret scanners don't flag this file |
| STRA-13 | A description using about half the ADF nodes in the design's Appendix B (the rest are under Not covered yet): headings, strong, em, code, strike and link marks, a bare issue key in the text, nested bullet and ordered lists, a task list, a code block containing a backtick run, a blockquote, a warning panel, a table with a merged cell, a mention, an emoji, a status lozenge, a date, an inline card to another issue, a block card, an expand, a decision list, and sections headed "Acceptance criteria" and "Steps to reproduce" |
| STRA-16 | A bug with an environment, affects-version 1.0, nobody assigned while In Progress, and a priority change from Low to Lowest in its history (a priority scheme tried and removed for W3051 added the history entries Lowest to Low and Low to Lowest) |
| STRA-17 | All the custom fields, a due date, a reviewer, four comments (one with a mention, one of about 10,500 characters, one restricted to the Administrators project role), two worklogs, a 3d original estimate, and 12 attachments (see below) |
| STRA-25, STRA-26 | No epic; STRA-25 has a description under 100 characters; the two block each other (a cycle); STRA-26 is In Progress and was assigned then unassigned |
| STRA-27 | A Done bug with no epic and an environment |
| STRA-28 | Meant to be Done with no resolution; Jira set the resolution to Done (see Found while building) |
| STRA-29 | No description at all; 60 comments and over 100 history entries (summary edits), added for W3051, so both embedded lists are cut short in `search/jql` (20 comments, 40 histories) and the changelog is cut short in a single-issue GET (100) |
| STRA-30, STRA-31 | A story with the `Restricted` security level and its sub-task, which took the same level |
| STRA-32 | Labels `Backend` and `backend`, and one label longer than 40 characters; an open issue that duplicates STRB-6 in the other project |
| STRB-8 | A team-managed bug, In Progress, no epic and nobody assigned; STRA-16 blocks it from the other project |

### Attachments

STRA-17 holds one file of each kind the design treats differently: a PNG,
a PDF, plain text, Markdown, CSV and JSON (all allowed); a ZIP and an SVG
(refused types); `not-really-an-image.png`, text with an image extension (a
type mismatch); an empty file; a file whose name has an accent, spaces,
brackets and `#`; and `restricted-only.txt`, named only in the restricted
comment. STRA-7 has a PNG and a PDF on a not-started story.

### Links

| Link | Exercises |
|---|---|
| STRA-10 blocks STRA-13 | Started work blocking not-started work (the bundle path) |
| STRA-13 blocks STRA-22 | A chain into the epic left in Jira |
| STRA-25 blocks STRA-26, STRA-26 blocks STRA-25 | A cycle |
| STRA-3 blocks STRA-5 | Epic to epic |
| STRA-16 blocks STRB-8 | Across projects |
| STRA-21 duplicates STRA-19 | A resolved duplicate whose original is on the same board |
| STRA-32 duplicates STRB-6 | An open duplicate whose original is in the other project |
| STRA-17 relates to STRA-7 | Relates |
| STRA-23 clones STRA-22 | Cloners |

### Sprints, versions and components

| Item | Value |
|---|---|
| STRA Sprint 1 | Closed; held STRA-15, STRA-18, STRA-19, STRA-20, STRA-21 and STRA-27 |
| STRA Sprint 2 | Active; holds STRA-10, STRA-11, STRA-12, STRA-16, STRA-17 and STRA-26 |
| STRA Sprint 3 | Future; holds STRA-7, STRA-8, STRA-13 and STRA-14 |
| Versions | 1.0 (released 2026-11-02), 1.1 (unreleased, due 2027-01-15), 2.0 (unreleased, no date) |
| Components | API (on STRA-7), Web UI |

## Found while building

These came up while the site was built. W3051 records them properly against
[Appendix A](IMPORT-FROM-JIRA-DESIGN.md#appendix-a-jira-api-reference).

- **Done always gets a resolution.** The default company-managed workflow set
  the resolution to Done on every move to Done, and the API refused to clear
  it (`resolution: null` returns `400`). A Done issue with no resolution
  (question 2) needs a custom workflow whose Done transition sets none.
- **Link direction is easy to invert.** In `POST /rest/api/3/issueLink`, the
  `inwardIssue` is the one that "blocks" or "duplicates" and the
  `outwardIssue` is the one blocked or duplicated. Reading an issue's links,
  an entry with `outwardIssue` means "this issue `type.outward` that one".
- **Scoped tokens need the gateway URL.** See Access and the API token.
- **Group comment visibility can be off.** Restricting a comment to a group
  returned `GROUP_VISIBILITY_SETTING_NOT_ENABLED`; restricting to a project
  role worked.
- **Sub-tasks take their parent's security level.**
- **Setting a security level needs a permission, not only the level.** Being
  a member of the level was not enough; `Set issue security` had to be
  granted in the project's permission scheme.

## Not covered yet

These cases are in the design but not on the site. Add them when the task
that needs them starts, and update the tables above.

- **Other people.** The site has one user, so there are no other assignees,
  hidden emails, disabled users or app accounts (design §15.1).
- **More statuses.** No `Backlog`, `Blocked`, `Ready for QA` or `QA Done`
  status in STRA's workflow (design §10.3).
- **Media nodes.** No description or comment holds an image node, with or
  without a file name (Appendix A question 1). Pasting an image into STRA-17's
  description in the Jira editor makes one.
- **More done cases (design §13.2).** No Done issue without a resolution (see
  Found while building), no Cancelled or Cannot Reproduce resolution, no
  resolved duplicate whose original is on another board, and no Flagged
  issue.
- **More hierarchy shapes (design §10.2).** The only story with a sub-task
  and no epic is STRA-30, which is restricted and skipped by default; no epic
  has children in both projects; no bug-type sub-task.
- **More mapping values.** Only the five default priorities (no Major,
  Blocker, unlisted value or issue without a priority); no epic with a fix
  version or dates for the delivery target (design §9.2, §11.2); STRB's
  `Story point estimate` is set on no issue.
- **More ADF.** No rule, hard break, info, note, error, success or custom
  panel, underline, text or background colour, sub or superscript, layout
  section, extension, placeholder, embed card, nested expand, or table wider
  than 10 columns.
- **More secrets and scope.** Only the Atlassian token shape; no text
  attachment holding a token (design §20); no saved filter, no board whose
  filter spans both projects, and no component on a not-started issue with
  no epic (design §6A.4 per-component grouping).
- **Limits.** No issue with more than 20 attachments, more than 500 comments,
  or a file over 25 MiB (STRA-29 covers cut-short comments and changelog);
  the 2,000-issue run is a later task. With about 40 issues, a second page of
  `search/jql` results only appears with a small `maxResults`.
- **Cases this site can't record.** A site that is not Cloud, a host outside
  `*.atlassian.net` and an attachment redirect can't be produced here; the
  adapter tests stub them by hand. A `429` has to be provoked with a burst of
  requests (W3052 records one).
- **Others.** A custom issue type, a per-project priority scheme, a custom
  link type, and issues not updated for 180 days (a new site can't age).
  Done issues that never passed through In Progress are covered: STRA-27 and
  STRA-28 went straight from To Do to Done.

## Rebuilding the site

On a new site with a Standard trial, as a site admin:

1. Create STRA from the company-managed Scrum template and STRB from the
   team-managed Kanban template.
2. Create the custom fields, add them and `Story Points`, `timetracking`,
   `security`, `versions`, `environment` and `resolution` to STRA's screens.
3. Create the security scheme, attach it to STRA, grant `Set issue
   security` and `Administer projects` to the admins group in STRA's
   permission scheme, and add the admin account to STRA's Administrators
   role (the restricted comment needs it).
4. Create the versions, components and three sprints.
5. Create the issues in key order (STRA-1 to STRA-32, then STRB-1 to
   STRB-8) so the keys match, then move them to their statuses, run the
   sprints, and add the comments, worklogs, links and attachments.

If the keys come out different, update every table in this note in the same
commit.
