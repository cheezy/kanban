# Claude Code Skill Gate

This document is for anyone who works on this repository with Claude Code, or
who changes the gate. The project's skills (`stride-ios` and its four topic
skills, `stride-android` and its three topic skills,
`stride-development-guidelines`, `phoenix-framework`) and the plugin skills
(the Swift skills, `android-skills`, `elixir-phoenix-guide`) hold rules that earlier
tasks learned the hard way. Writing "load the skill first" in a rules file did
not make an agent load it: W2796's skill review found more than twenty issues
that loading the skills while writing would have prevented, and later tasks
kept skipping the review. The skill gate turns the rule into a mechanism. It is
a set of Claude Code hooks that warn on an edit made before the skills the
edited file needs are loaded in the current context, and refuse the task
review until they are. Until 2026-12-03 they refused the edit itself; that
cost whole rounds of reloads in every task, so an edit now goes through with
the warning.

The parts:

- [.claude/skill-map.json](../.claude/skill-map.json) says which skills each
  path needs.
- [.claude/hooks/skill-gate.sh](../.claude/hooks/skill-gate.sh) is the hook
  command. It runs
  [.claude/hooks/skill_gate.py](../.claude/hooks/skill_gate.py) with
  `python3 -I`.
- [.claude/settings.json](../.claude/settings.json) registers the hooks.
- Four project agents carry the work that kept being skipped:
  [stride-ios-reviewer](../.claude/agents/stride-ios-reviewer.md),
  [stride-ios-ci-triage](../.claude/agents/stride-ios-ci-triage.md),
  [stride-android-ci-triage](../.claude/agents/stride-android-ci-triage.md) and
  [stride-android-retro](../.claude/agents/stride-android-retro.md).
- [test/kanban/claude_skill_gate_test.exs](../test/kanban/claude_skill_gate_test.exs)
  tests the gate.

## What it checks

| Hook | Tools | What happens |
|---|---|---|
| `PreToolUse` | `Write`, `Edit`, `MultiEdit`, `NotebookEdit` | Refused when the file needs a skill that is not loaded. |
| `PreToolUse` | `Bash` | Refused when the command writes such a file (see Bash writes), sources a file that reads the API token, or calls the Stride API through a variable it never assigns (see Commands that print the token). A task claim is checked against the last Android task (see The improvement gate). |
| `PreToolUse` | `Agent`, `Task` | A `stride:task-reviewer` dispatch is checked against the whole branch (see The review gate); other agents pass. |
| `PostToolUse` | `Write`, `Edit`, `MultiEdit` | After an edit under `.claude/skills/<name>/`, a note asks to load that skill again. |
| `SessionStart` | all | Names the skills the branch's changed files need. After a compaction, it adds that earlier loads no longer count. |

A refusal goes back to the agent as the tool's error, so the agent loads the
skills and retries. The user sees no prompt.

## The map

Each rule in `.claude/skill-map.json` has `paths` (globs) and `skills`, and
may have `when_text`, a regular expression. A file needs every skill of every
rule whose paths match it. For a rule with `when_text`, the file's current text
or the new text must also match: `swiftdata-pro` is needed only for Swift that
uses SwiftData, and `android-skills:compose` only for Kotlin that uses Compose.

In the globs:

- `**/` spans any number of folders.
- `*` and `?` stay within one folder.
- `{a,b}` matches either word.

Paths matching an `exempt` glob need nothing: Markdown, `docs/`, `.stride/`,
`.claude/`, `mobile/ios/build/`, and the Android build output (every `build/`
folder under `mobile/android/`, `mobile/android/.gradle/` and
`mobile/android/.kotlin/`).

The rules map:

- `mobile/ios/` to `stride-ios`, its topic skills and the Swift skills, the
  same split `~/.claude/rules/skill-routing.md` describes.
- `mobile/android/` to `stride-android`, its topic skills and the
  `android-skills` plugin's skills: `android-dev` everywhere, then Compose,
  coroutines, flows and DataStore by the file's text, the testing skill for the
  test source sets, the Gradle and modularization skills for the build, the UX
  skill for screens, and the data-layer skill for the core data modules.
- Elixir code to `stride-development-guidelines` and the `elixir-phoenix-guide`
  skills.

The `## Skill map` sections of
[the stride-ios skill](../.claude/skills/stride-ios/SKILL.md) and
[the stride-android skill](../.claude/skills/stride-android/SKILL.md) show the
map as tables. Each holds its own app's rows and the shared Phoenix rows, never
the other app's, and its exempt line leaves out the other app's build folders.
The gate test fails until both tables match the map, so change them together.

## When a load counts

A skill counts as loaded when the transcript of the current context holds:

- a successful `Skill` tool result for it (`"toolUseResult": {"success": true,
  "commandName": "<name>"}`), or
- a slash command the user typed (`<command-name>/<name></command-name>`).

A failed load does not count, and neither do built-in commands such as
`/compact`.

A `Skill` call whose result has a shape the gate does not recognise still
counts, as long as the result is not an error. The gate then adds a note that
names the skill and says Claude Code may have changed its transcript format,
so an update of Claude Code never refuses every edit at once. A call with no
result yet, or with an error result, does not count.

A load stops counting:

- **after a compaction.** The summary keeps the conversation but not the
  skill's text, so loads before the last `compact_boundary` entry do not count.
- **after a task claim.** Loads before the last claim do not count, so each
  Stride task loads its skills afresh. A claim is a `Bash` call whose simple
  command, after any `VAR=value` words, is `curl` with a word holding
  `/api/tasks/claim`. A command that only mentions the endpoint (a `grep`, a
  string in a `python3 -c` script, a line in a here-document) is not a claim;
  during W2971 a here-document that quoted it reset every load.
- **after an edit of the skill.** A project skill whose `SKILL.md` changed
  after its load must be loaded again. The `PostToolUse` note says so.

How names are matched:

- `swiftui-pro` and `swiftui-pro:swiftui-pro` are the same skill.
- A skill that is not installed (no project `SKILL.md`, no
  `~/.claude/skills/<name>`, no plugin cache entry) is never demanded, so a
  machine without the Swift plugins can still edit Elixir.
- A subagent is checked against its own transcript
  (`<session>/subagents/agent-<id>.jsonl`), since a skill the main context
  loaded is not in the subagent's context. A subagent that writes code loads
  its skills itself, as `~/.claude/rules/skill-routing.md` asks.

## Bash writes

The `Bash` hook splits the command into simple commands at `;`, `&&`, `||`,
`|` and line ends. A backslash at a line end joins the two lines. A
here-document's body is text, not commands, unless it is fed to `bash`, `sh`
or `zsh`; a `<<<` here-string is not a here-document. A plain `cd <dir>` moves the
targets of the commands after it, so `cd mobile/ios && sed -i ... App.swift`
is checked as `mobile/ios/App.swift`. A path through a symbolic link is
checked at the place the link points to. In each simple command it looks for:

- redirections (`>`, `>>`, `&>`; never `/dev/...`);
- `tee`;
- `sed -i` and `perl -i`;
- `cp`, `mv`, `rsync`, `install`, `ln`, `touch`, `rm` and `truncate`;
- an interpreter or a heredoc whose text writes a file (`open(..., 'w')`,
  `write_text`, `File.write`), with every path-like word in the command taken
  as a possible target, unless every file the command writes is named
  literally and lies in scratch space: the project's `.stride/`, or `/tmp` and
  `/private/tmp`, where the session scratchpad is. A script that builds a
  completion payload in `.stride/` names the task's Kotlin files in its
  strings, and those are data, not edits (W2966). A write to a variable path,
  or to any path outside scratch space, keeps the whole rule.

Reads and runs pass. These include `git`, `mix`, `xcodebuild`, `grep`, `cat`,
`sed -n`, and a script with no write in its text. This is a heuristic that
catches the usual ways of writing a file. It does not try to stop a command
built to get past it, and it reads only the command, not a script file the
command runs.

Because every path-like word of a writing script is a possible target, a
script that writes this doc but mentions a Swift path is refused until the
Swift skills are loaded, as one was while this section was written (W2971).
Edit a mapped file with the `Edit` or `Write` tool, which the gate checks by
its one path, and keep scripted edits for files the map exempts. The possible
targets come from the whole command, not only the script: a script that edits
the exempt `docs/README.md` was refused because a `mix test` of three test
files was chained after it with `&&` (W2971). Run the tests as a call of
their own.

A Bash command that edits a mapped file in place gets a warning even when its
skills are loaded. That covers `sed -i`, `perl -i`, `cat >` and a script that
writes a path it names as a whole quoted string (`'lib/x.ex'`, not a path
inside a sentence). The warning names the Edit tool, which edits the file the
gate can check. A break-it in the tree passes without one when the same
command puts the file back: it checks with `cmp` or `git diff --exit-code`,
copies the file back with `cp`, `mv`, `install` or `rsync`, or calls
`shutil.copy` (W2826). A script in scratch space whose notes mention `lib/`
paths gets no warning, since those paths are data.

### The iOS test record and run log

`mobile/ios/build/ios.test.record` (the passing runs of `mix ios.test`) and
`mobile/ios/build/ios.test.runs` (the run log `mix ios.test` kept until W3012)
are refused to every `Edit`, `Write` and `Bash` write, whatever skills are
loaded, and so is removing `mobile/ios/build` with them
([iOS CI](ios-ci.md#the-local-gates-record)). Unlike a missing skill, this
still refuses. Only the user changes or clears them. A script that writes another file but names either path is
refused too, as above; edit that file with the `Edit` tool (W2817). A path a
script only mentions is checked against these two files, not their folders, so
a completion payload whose notes say "outside mobile/" passes (W2826).

## Commands that print the token

W2845's runner sourced a helper that read `.stride_auth.md` and printed the
token into the transcript, and its `/complete` curl then failed with "No host
part", because the URL variable had been set in an earlier Bash call and a
shell keeps nothing between calls. W2859's runner printed `.stride_auth.md`
through a mask that missed the end of both tokens. The `Bash` hook refuses three
things, whatever skills are loaded:

- **`source <file>` or `. <file>`** on `.stride_auth.md`, or on a file whose
  text mentions `.stride_auth.md`. The file's own code can print the token. A
  path the gate cannot resolve (it holds `$`, a backtick or a glob) passes, and
  so does `bash <file>`, which runs the helper in a shell of its own and prints
  only what it is written to print.
- **A command that prints `.stride_auth.md`**, masked or not: `cat`, `sed`,
  `grep`, `awk`, `head`, `tail`, `cut`, `less` and the like with the file among
  their arguments, a pipe after it included. A read inside `$(...)`, a redirect
  to a file, and `grep -c`, `-q` or `-l` pass, since none prints a line of it,
  and so does a search for the file's name.
- **A Stride API curl whose URL begins with a variable the same command never
  assigns.** The gate looks at a `curl` with `$VAR/api/tasks...` or
  `${VAR}/api/tasks...` and looks for `VAR=` (also after `export`, `declare` or
  `local`) or `read VAR` in the command. `${VAR:-default}` passes, since it has
  a value of its own, and so does a literal URL.

Each refusal says to assign the values first, in the one command, from scripts
that print only the one value: `U=$(bash url.sh); T=$(bash tok.sh)`, then
`curl "$U/api/tasks/..." -H "Authorization: Bearer $T"`. A test uses a fake
token that does not start with `stride_dev_` or `stride_prod_`, which the
catalog scan flags.

## The review gate

A dispatch of `stride:task-reviewer` is refused until each of these holds:

- **The branch's skills were loaded since the last task claim.** The branch is
  `git diff main...HEAD` plus uncommitted and untracked files, without
  `.stride.md`. Loads in any of the session's transcripts count, the main one
  and every subagent's, and a compaction does not reset them here.
- **On a branch that changes Swift files, a `stride-ios-reviewer` dispatch
  started after the newest Swift file's modification time.** The
  `stride-ios-reviewer` agent loads the stride-ios and Swift skills itself,
  reviews every changed Swift file against them, runs `mix ios.lessons`, and
  returns one bounded JSON block of findings. It replaces the hand skill review
  the stride-ios skill used to ask for.
- **On an Android branch, no separate Android review.** The task review is
  the one review of a branch that changes Kotlin or Gradle under
  `mobile/android/`: its dispatcher loads the stride-android skills and the
  `android-skills` the change needs, as the rows of the map say, and the
  checks below run before it. The `stride-android-reviewer` agent and its
  round cap were retired: W2841's one-line test edit cost a whole extra round,
  and the task review reads those lines anyway (the user, 2026-12-16).
- **On an Android branch, a break-it record proves every test it adds or
  changes (W2826).** The check runs on a branch that changes Kotlin or Gradle
  under `mobile/android/`. It also runs when the Android hook set is on
  (`.stride.md` runs `test/android_checks.sh`) and the branch changes a mobile
  ExUnit test (`test/kanban/mobile/`, `test/mix/tasks/mobile/`,
  `test/mix/tasks/android/`, `test/kanban/android_*`). The tests counted are
  the branch's changed Kotlin `@Test` functions and its changed ExUnit `test`
  blocks: a test counts when a line in it differs from `main`, and every test
  in an untracked file counts. A `test` inside a module-level `for` needs one
  entry for each value the `for` runs over. The record is
  `.stride/.break-it-<task>.json`. The task id comes from a branch named for
  the task (`W1234`), or else the first id in the dispatch's description or
  prompt. The record is a JSON list with one entry per test:
  `{"test": "<file>:<line>", "break": ..., "command": ...,
  "failing_line": ..., "failed_when_broken": true,
  "passes_when_restored": true}`. The line can be any line of the test, and
  a `[row]` suffix (`File.kt:42[3]`) names a row of a parameterised test and
  counts for its line (W2827). An entry that carries a `digest` (as
  `break_it.py` writes) counts only when the digest matches the test's own
  lines, never by its line alone, which an edit can hand to another test
  (W2836). An entry for a test that cannot be broken
  gives a `not_broken_reason` instead; a reason that tells of a break made by
  hand proves nothing (W2864). The refusal names each test without a
  proven entry, with its file and line, and the record's path. It began as a
  warning (W2827); W2828 dispatched past the warning twice, and those rounds
  went on the records it had listed (W2828). A branch of iOS or
  Phoenix tests only never gets this check. `break_it.py` uses the same
  detection and digests: its `--dry-run`, and the end of each run, list every
  test the branch adds or changes that neither its data file nor the record
  names, and exit 1 while one is left, so the dispatch is not the first to
  find it (W2844).
- **On an Android branch, a test for each edge case of the task (W2845).** The
  check runs on a branch that changes Kotlin or Gradle under
  `mobile/android/`. When `.stride/.task-<task>.json` lists
  `testing_strategy.edge_cases`, the dispatch is refused until
  `.stride/.edge-cases-<task>.md` has a row for each item. A row quotes the
  item, matched by its text in any case, with its whitespace collapsed and
  without its closing full stop, and names the test that covers it as
  `<file>:<line>`; that test file, by its path or its end, must have an entry in
  `.stride/.break-it-<task>.json`. The refusal names each item with what is
  missing: no row quotes it, its row names no `file:line`, or its test file
  has no break-it entry. A missing or unparsable task file, or no `edge_cases`,
  refuses nothing. W2845's first task review raised two edge cases that no
  test covered, and the second round it forced found nothing else (W2845).
- **The design boards, before the task review.** When the branch changes
  Kotlin that draws (any under `core/designsystem`, a `feature/` module or
  `widget`, and one under `app` that names `@Composable` or
  `androidx.compose`, in `src/main`), the task review is refused
  until its prompt names each board the branch builds as
  `project/Android<Name>.dc.html`, and until the dispatching agent's own
  transcript has an `mcp__claude-artifacts__read_file` call for each named
  board, through `path` or `paths`, since its last task claim. A shared
  `<Name>.dc.html` board or `stride-mobile.css` does not count for its
  Android board. W2832 mapped its components from the stylesheet and the iOS
  code, and 13 of its 26 round-1 findings were artboard mismatches (W2832);
  W2833 read the shared Main and Capture boards, never `AndroidMain` or
  `AndroidCapture`, and rounds 2 to 5 each found one more value from the
  board it had not read (W2833). W2835 changed only a view model and a Hilt
  module in `app`, which draw nothing, and was asked for a board (W2835).
  The same dispatch is refused until `.stride/.design-<task>.md` exists with
  a heading naming each board the dispatch names and, under it, a Markdown
  table with a header and at least one rule row. W2837 read its boards
  between two compactions, built its sheets from memory, and round 1 found
  five or more medium sheet mismatches; a table on disk outlives a
  compaction (W2837). It is refused too while a row of that table, the
  header rows aside, says `Departure`, `Not built` or `follow-up` (in any
  case) and names neither a task criterion (`criterion N`) nor the user's
  dated waiver (`user, YYYY-MM-DD`). The refusal names each such row and
  says to build the missing string, token or slot in the task, or to cite
  the criterion or the waiver. W2838 left "All 4" and the Acc/Tst/Pat/Sec
  abbreviations as follow-ups when the strings could have been added in
  the task (W2838). A cited criterion counts only when its text in
  `.stride/.task-<task>.json` names no board (`.dc.html`, a board or an
  artboard): W2839 excused two departures from AndroidReview with
  criterion 1, which asks for the screen to match AndroidReview (W2839).
  With the table in place, the dispatch is refused while a class used in
  the markup of a named board, or of the board its `dc-import` names, and
  restyled by `stride-mobile.css` under `[data-platform="android"]` (the
  first class of each such selector) has no `.<class>` in the table, or
  while an imported board was not read since the claim. Only the text the
  artifact tools returned since the claim counts, so with no stylesheet
  read the check passes. The Android boards only place a shared board, and
  W2839's rounds found values of classes its table never named (W2839).
- **The task's size, before the task review.** The task review of an
  Android branch is refused when the branch outgrew the task in
  `.stride/.task-<task>.json`: its changed files, screenshot PNGs and
  `.stride/` records not counted, are more than twice the upper bound of
  `estimated_files` (`"3-5"` is 5), or they span more Android modules
  (`mobile/android/app/` or `mobile/android/<a>/<b>/`) than the `key_files`
  name. It stays refused until `.stride/.size-<task>.md` exists, naming the
  modules, the file count and the new size: W2839 grew to about 83 files and
  the user heard after three hours (W2839). A
  missing or unparsable task file, `estimated_files` or `key_files` refuses
  nothing. W2838 was estimated at 3 to 5 files in `feature/review` and its
  commit changed 53 files, PNGs aside, in four modules (W2838). The size note
  also marks the task as one that went wrong for the improvement gate below,
  unless it was written before the claim and already held the user's go-on.
- **A core:data call through `apiCall(` needs a status test (W2850).** The task
  review is refused when the branch adds or changes a Kotlin file under
  `mobile/android/core/data/src/main/` whose text calls `apiCall(`, and adds or
  changes no file under `mobile/android/core/data/src/test/` whose text holds
  `ApiClient.create`. The refusal names the main file and asks for a
  MockWebServer status test that drives `ApiClient.create` through every status
  the contract names, modelled on `ReviewQueueStatusTest`: W2850's task review
  found those statuses untested.
- **A size note needs a go-on line.** While
  `.stride/.size-<task>.md` exists without a line `go on (user, YYYY-MM-DD)`
  (any case), the gate refuses, on a branch named for the task, every Edit,
  Write and Bash write of a path under `mobile/android/`, `lib/kanban/mobile/`
  or `priv/gettext/` (the map's exempt paths, such as build output, pass), and
  the task review. The user's word is standing: putting a task in Ready means
  build it, whatever its size. Whoever does the work adds
  `go on (user, YYYY-MM-DD, standing rule: Ready means build it)` to the
  record and carries on, and never stops, asks or hands the task back for its
  size (the user, 2026-12-22). The record keeps the growth in view: the
  completion notes name it.
- **A bug an exploratory session found is fixed in the task (W2864).** The task
  review and the completion (`curl` to `/api/tasks/<id>/complete`) are refused
  while a bug in `.stride/.exploratory-<task>-r<n>.json` is still open. Each bug
  needs one row in `.stride/.defects-<task>.md` that quotes its summary and
  names the test of the fix as `<file>:<line>`, in a test file the branch
  changes. A plugin task's test counts when the task changes it in a plugin
  repository nested in this checkout, on that repository's branch named for the
  task: a `test-*.sh` or `test-*.ps1` script, a `*.test.*` file or a script in
  `test/`, named from the checkout's root
  (`stride/hooks/test-stride-hook.sh:120`, W3346). Only the user can leave a
  bug open: the row then quotes their word with its date (`user, YYYY-MM-DD`).
  This holds for any task, not only Android ones; the completion check needs a
  branch named for the task, and a report that does not parse refuses nothing.
  W2864's sessions found five server bugs,
  and the task handed them back as older code.
- **A test that lists what a changed module holds has run (W3449).** The task
  review and the completion are refused while such a test has not run since the
  change. For a schema under `lib/` whose fields the branch adds or removes, it
  is every test that reads `<Schema>.__schema__(:fields)`, such as the one that
  holds the privacy policy to the device columns. For a file of
  `Kanban.Telemetry.Catalog`, it is `test/kanban/telemetry/`,
  `telemetry_test.exs` and `telemetry_docs_test.exs`. A `mix test` in any of
  the session's transcripts counts when it is later than the changed file and
  names the test, a folder above it or no path at all; a single line of a file,
  `--only`, `--failed` and `--stale` do not. The refusal prints the command.
  W3448 and W3449 each lost about ten minutes to a full hook run that failed on
  one of these tests, which take seconds.
- **A new database constraint is named in a test (W3449).** The task review is
  refused while a migration the branch adds makes a constraint
  (`create constraint(:table, :name`) whose name is in no `_test.exs` file. A
  break-it record holds a break per test, so it cannot show a constraint that
  has none: W3449's review found one.
- **A request has one deadline, and a key that cannot be read stays secret
  (W3450).** The task review is refused for three things in the lines the
  branch adds to `lib/` and `config/`. A `receive_timeout:` or
  `request_timeout:` in a file that does not run the whole call in
  `Task.Supervisor.async_nolink` with `Task.yield`: those options bound each
  wait, not their sum. A `Task.async(` in a file that ends its tasks early,
  because a crash in a linked task ends the caller too. A `pem_decode(` with no
  `rescue` after it in its function, because it raises on a key that is cut
  short, with the key's lines in the error. Where another caller holds the
  deadline, or the key is a public one, write `# deadline-ok: <reason>` or
  `# pem-ok: <reason>` on the line or directly above it.
- **Generated Swift needs no iOS review.** `mobile/ios/Stride/DesignSystem/L10n.swift`,
  which `mix mobile.strings` writes and its staleness test checks, does not
  count as a Swift change for the `stride-ios-reviewer` rule: W2842 lost 13
  minutes and two refused dispatches to it.

`stride-ios-ci-triage` and `stride-android-ci-triage` are not gated. Dispatch
one with a run id when its app's CI run fails. It reads the logs into the
scratchpad and returns a classification, so megabytes of log never enter the
main context.

## The improvement gate

The user's loop for Android work: after a task that went wrong, find what
went wrong and how to do better, change the skills, agents, hooks or checks
so the next task does better, and use the changed ones on it. It is a
self-improvement loop, not a log, so the gate checks for the changes
themselves. A task that went cleanly owes nothing (the user, 2026-12-16).

A Bash command that runs a task claim (`curl` to `/api/tasks/claim`, not a
heredoc or a search that only names it) is refused when all four of these hold:

- **The last task was an Android task.** The newest commit whose subject
  starts `Completed task <id>:`, the commit `after_doing` makes, touched
  `mobile/android/`, `android.yml`, the stride-android skills or agents,
  `lib/mix/android/` or `test/android_checks.sh`; or it touched other mobile
  work (`mobile/`, `lib/kanban/mobile/`, the `mobile` tasks and tests or a
  `mobile.po`) and `.stride.md` holds the Android hook set (it runs
  `test/android_checks.sh`). The hook set alone does not count: it is the one in
  use now, and `./android_dev.sh` runs before the next Android claim, so a
  Phoenix task would read as Android. The Android copy of the
  API contract, `mobile/android/core/network/openapi.json`, does not count: a
  Phoenix task that changes the API rewrites it, and that is not Android work.
- **It went wrong.** It outgrew its size (`.stride/.size-<task>.md`
  exists), or more than one task review of it returned since the claim. A size
  record the user approved before the claim is the task's new estimate, not a
  sign it outgrew it (W2845): when the record held the `go on (user,
  YYYY-MM-DD)` line and was last written before the session's latest claim of
  the task, it does not count. The task still went wrong if it needed a second
  task review, or if its `Completed task` commit changed more than twice the
  record's file count (screenshot PNGs and `.stride/` records not counted),
  when the record states one. The count is the upper number of the first
  figure after "about", a colon or a tilde on a line about files, units of
  modules, minutes and hours aside: "about 22-26 source files" is 26. Where the
  claim time cannot be told, a record always counts, as before.
- **No commit since it changed what the next task runs on:** the
  stride-android skills or agents, `.claude/hooks/`, `.claude/skill-map.json`,
  `lib/mix/lessons.ex`, `lib/mix/android/lessons.ex`, `test/android_checks.sh`
  or `mobile/android/CLAUDE.md`. Only committed changes count, since
  `before_doing` refuses a dirty tree anyway.
- **This session owes the retro.** The checkout runs the Android hook set,
  or a claim call in this session's transcripts (its subagents' included)
  returned that task. Another session on the same branch, such as one working
  Phoenix tasks while the Android app is built elsewhere, claims freely.

Once such a commit exists, the gate also checks the Elixir it brought (W3039):
the `.ex` and `.exs` files that the commits since the `Completed task` commit
changed, and that still exist, must pass `MIX_ENV=test mix format
--check-formatted` and `MIX_ENV=test mix credo --strict`, run from the
repository root and ended 8 seconds after the gate started, inside the hook's
10-second limit. When either fails, the claim is refused with the files and the
first ten lines of the output, and the fix goes in a new commit. A timeout, a
missing `mix` or a commit with no Elixir lets the claim through. `SKILL_GATE_ELIXIR_CHECK` names one program to run on the files
in place of the two commands, which the tests use because their repositories
have no mix project.

The refusal comes before the claim reaches the server, so no task is claimed
and `before_doing` does not run. To pass it, dispatch the
[stride-android-retro](../.claude/agents/stride-android-retro.md) agent with
the task id and the session transcript. It reads the transcript from the
task's claim to its completion and returns what failed, what was redone and
what cost time, each with the file to change. Make those changes as
instructions at the point they apply, or as a mechanism where one can catch
the mistake. Load the changed skills again, commit, and claim.
The `## After each task: improve` section of the stride-android skill holds
the steps.

## The stale key_files check

A task's text can be older than the code it names. W2827, W2828, W2836,
W2838, W2841, W2842 and W2844 carried `key_files` under
`com/stridelikeaboss/app/<module>/`, a package that does not exist (the real
ones are like `com.stridelikeaboss.feature.review`), and
W2839, W2840, W2842, W2843 and W2844 each stopped for size after the claim. A
Bash command that runs a task claim is refused when all of these hold:

- **The claim names its task.** The request body, inline or in the `@file`
  a `-d`, `--data`, `--data-binary`, `--data-raw` or `--json` option sends,
  holds `"identifier": "<id>"`.
- **The task's JSON was saved before the claim.** `.stride/.task-<id>.json`,
  or else `.stride/.last-api-response.json`, holds the task with that
  identifier (the response, its `data`, its `task`, or an item of a list).
  With neither, the claim goes through: the check fails open.
- **A key file under `mobile/android/` sits in a folder that does not
  exist** in the repository.
- **`.stride/.size-<id>.md` has no `go on (user, YYYY-MM-DD)` line**, the
  same line the size stop reads.

The refusal names the missing folders and says the task's text is older than
the code. To pass it, dispatch the explorer (`stride:task-explorer`) on the
task to find where the work lands, write `.stride/.size-<id>.md` from the
acceptance criteria (the modules, the file count and the new size, counting
`:app` when a feature screen needs a host callback, route or Custom Tab), add
the go-on line yourself, and claim. A record written before the claim with the go-on
is the task's new estimate and does not make it count as one that went wrong
for the improvement gate below (W2845); the task still does when it grows past
twice the file count the record states.

The go-on line may carry a note after the date, after a comma or semicolon:
`go on (user, 2026-12-17, standing rule)` (W2848). At any claim whose size
record holds the go-on, the gate copies the record to
`.stride/.size-<id>.approved`, and the improvement gate below judges the task by
that copy, so a count added to the record later does not turn the estimate into
growth. The copy is made before the claim's other checks run, so a refusal
from them, or the hook running out of time while the improvement gate's Elixir
check runs, cannot lose it (W3040). The same claim is refused while the record's `Modules:` line names a `feature:`
module but not `app` (or `:app`), unless the record says `no :app wiring`, and
while it names a `feature:` module but not `core:designsystem`, unless the record
says `no core:designsystem`. The refusal names the missing module and why: a
feature screen needs its Hilt module, the debug stub and the route in `:app`, and
a screen usually needs a designsystem component, style or string (W2850). The same claim is refused while the record's file-count line does not
say it counts tests and docs: state it as `about N files, tests, docs and skill
references included, screenshots left out`, the basis the improvement gate
compares it with.

## Reading a refusal

```text
Skill gate: mobile/ios/Stride/Features/Review/ReviewView.swift needs these skills
loaded in this context first: stride-ios-design (not loaded), stride-ios-data
(edited since it was loaded). Call the Skill tool for each (Skill with skill:
"stride-ios-design"; Skill with skill: "stride-ios-data"), apply what they say to
this change, then retry. Loads from before the last compaction do not count. ...
```

An edit warning reads the same, ends with "This is a warning only: the edit
went through.", and comes back as the hook's note (`additionalContext`); load
each named skill with the Skill tool and apply it to the change. A Bash
warning names `(Bash write)`. A review refusal starts
`Skill gate, before the task review:`; load the skills and dispatch again.

## Failing open

A broken gate must never stop work. The gate allows the call with a note
(`additionalContext`) when:

- `python3` is missing;
- `skill_gate.py` is not next to `skill-gate.sh`;
- the transcript cannot be read;
- the script raises an error.

`skill-gate.sh` always exits 0. Claude Code treats a hook's exit code 2 as a
refusal, so a wrapper that let `python3`'s own exit code through would refuse
every call when the script failed to start.

The hooks exit 0 and time out after 10 to 15 seconds. The script never prints
transcript text, only skill names and paths.

A hook that runs out of time is cancelled and the call goes ahead unchecked, so
the checks before a claim and before a task review must stay fast on a long
session: one here has a 1 GB main transcript and 690 subagent transcripts of 2 GB
together. The script searches a transcript from its end, in blocks, for a few byte
markers and parses only the lines that hold them. It leaves out every transcript
last written before the claim it looks at, since a file is written after the
entries in it are made. Inside a file it never stops at an older entry: a
compaction writes kept entries again, hours out of order. On that session the
claim check takes 2 to 6 seconds, where it took 47 before.

If Claude Code changes how it writes a skill load into the transcript, the
fallback in When a load counts still finds the `Skill` call and adds its note.
When that note appears, update the markers in `skill_gate.py` and the entry
shapes in the test.

## Turning it off

Only the user turns the gate off. An agent that is warned or refused loads the
skills the message names; it never sets the variable below, and the message
says so.

Set `STRIDE_SKILL_GATE=off` in the environment Claude Code runs hooks in. For
one machine, use the `env` block of `.claude/settings.local.json`, which is not
committed:

```json
{ "env": { "STRIDE_SKILL_GATE": "off" } }
```

`skill-gate.sh` then exits at once. Claude Code reads hook settings when a
session starts, so the change applies to new sessions. The hooks added during
W2971 started running in the same session after its next compaction.

## Changing the gate

- Add or change a rule in `.claude/skill-map.json`, then regenerate the tables
  in the `## Skill map` sections of the stride-ios and stride-android skills.
- Run `MIX_ENV=test mix test test/kanban/claude_skill_gate_test.exs`. It runs
  the script against throwaway project roots, homes and transcripts, and is
  skipped when `python3` is missing. Its tests are in several modules, so they
  run side by side, and their shared setup and helpers are in
  `test/support/claude_skill_gate_case.ex` and
  `test/support/claude_skill_gate_transcripts.ex`. The test file is in the
  fast-path list of `test/ios_elixir_checks.sh`, because it reads
  `mobile/ios/` and `mobile/android/` paths.
- The test covers the map and its globs, every hook event, the load rules
  (compaction, claim, edited skill, failed load, unknown result shape), the
  Bash write and read commands, the subagent and review gates, the wrapper's
  off switch and its fail-open cases, the `settings.json` registrations, and
  the time on a large transcript.
- Change `skill-gate.sh` in one write, never in steps. It runs on every
  `Edit`, `Write` and `Bash` call, including the ones that edit it: during
  W2971 a half-edited wrapper exited 2 and refused the edit that would have
  finished it, in this session and in another session on the same checkout.
  Tools from an MCP server, such as the filesystem server's `write_file`, are
  not hooked and can repair it.
- Compiling `skill_gate.py` by hand makes a `__pycache__/` folder;
  `.gitignore` keeps it out of the `after_doing` commit.
