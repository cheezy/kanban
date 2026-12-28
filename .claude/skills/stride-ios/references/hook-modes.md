# Stride iOS: hook modes

How the iOS hook mode runs, what the Elixir checks cost, and how earlier tasks lost or recovered a completion.

## Hook modes

- `./ios_dev.sh` switches the Stride hooks to the iOS set and `./stride_dev.sh`
  switches back. In iOS mode `.stride.md` shows as modified; that is expected,
  so never commit or "fix" it.
- In iOS mode `after_doing` runs `bash test/ios_elixir_checks.sh`, then the
  task commit. It runs no iOS test and checks no record of one (since W3012;
  from W2817 it ran `mix ios.recorded`, and before that `mix ios.test` itself,
  which overran the hook limit). The changed suites you ran on the iPhone, and
  on the iPad where a screen differs, are the evidence: run them before
  completing. `mix ios.recorded` still checks the record by hand.
- `ios_elixir_checks.sh` stays fast only while every file changed against main is
  under `mobile/` (or is `ios.yml`, `ios-rerun.yml`, `ios-release.yml` or, since
  W3049, `android.yml`, `android-rerun.yml` or `android-release.yml`, this skill or one of its topic skills,
  `.claude/skills/stride-ios/` since W2798 and `.claude/skills/stride-ios-*/`
  since W2803) or is one of the app's string files:
  `lib/kanban/mobile/strings/msgids.ex`, a screen's
  `lib/kanban/mobile/strings/*_msgids.ex`, `priv/gettext/mobile.pot`, a locale's
  `mobile.po` and `test/kanban/mobile/strings_test.exs`. Those add only
  `format --check-formatted` and `credo --strict` on the Elixir files among
  them (W2797). A guard test the script lists counts too, with the same format
  check and credo; `docs/**/*.md`, `README.md` and the tests that read them
  add the script's doc tests (W2966). Any other file, including `strings.ex`, a
  doc that is not markdown or a web `.po`,
  runs the whole partitioned Elixir suite plus `mix format --check-formatted`,
  `credo --strict` and sobelow, about 280 seconds. So keep an iOS task inside
  `mobile/` and the string files when it can be, and when it cannot, write
  Elixir that passes credo the first time: no nested calls
  (pipe instead), and functions under credo's ABC size limit of 20 (split a
  render function into helpers early). W2787 and W2788 each lost a completion
  attempt to credo, and so did W2789: each `dpgettext_noop` call in a msgid list
  counts one toward the ABC size, so keep each list in `strings/msgids.ex` to about 15
  strings, and rerun `MIX_ENV=test mix gettext.extract --merge` and
  `mix mobile.strings` after moving one, since the `.pot` records line numbers.
  The nested-call rule covers tests too: write `stats(1, 1, nil) |> Subtitle.text()`,
  never `Subtitle.text(stats(1, 1, nil))`. When `after_doing` overruns, credo
  never runs on the task, so `after_goal` is the first to see such a call and
  stops before its push (W2801).
- `before_doing` fails on `mix hex.outdated` even when the update is "not
  possible" because another dependency caps it. igniter 0.9.0 was capped below
  0.9 by oidcc 3.9.2; the user chose an `override: true` in `mix.exs`, committed
  to main before the task branch (W2797). Ask before overriding another cap.
- `after_doing` commits with `git add -A`, so any untracked file not in
  `.gitignore` lands in the task commit. Keep scratch copies and notes in the
  session scratchpad.
- A completion the server refuses with a 422 has already run `after_doing`, so
  the task commit is made, merged into main and its branch deleted. Fix the
  payload and send it again from main; build every required field (the
  reviewer's integers, `actual_files_changed` from the commit range) before the
  first send (W2794). Every `workflow_steps` entry needs `name`, `dispatched`
  and `duration_ms` (or `reason` when skipped); take the durations from the
  subagent transcripts' first and last timestamps and the hook results.
  W2971's first send left them out and was refused. The second send's
  `before_review` then fails with "not something we can merge", because the
  first send already merged the branch and deleted it; that failure is harmless.
- `after_doing` has an 890-second budget (the plugin's clamp, set in
  `.claude/settings.local.json`), and an overrun is a kill, not a refusal: the
  complete call goes through and the task is Done with nothing committed. On
  W2797 `mix ios.test` alone took 13 minutes on the iPhone, so the Elixir
  checks and the commit never ran, and `after_goal` refused to push the dirty
  tree. After every completion, check `git log -1` and `git status`; if the
  commit is missing, make it with the hook's own `git add -A` and commit
  command, run the skipped checks by hand, then finish `after_goal`. On W2798
  (12 minutes) `before_review` still ran after the kill: it switched to main
  with the work uncommitted and deleted the unchanged task branch, so the
  recovery commit is made on main. Run `bash test/ios_elixir_checks.sh` by hand
  before that commit. No `.hook-result-after_doing.json` is written for a
  killed run; `mobile/ios/build/ios.test.log` shows how far it got.
- Hook results are in `.stride/.hook-result-after_doing.json`. A failure that
  names a test outside `mobile/` may be a known flake: rerun that file alone with
  the hook's seed before changing anything. `inbox_channel_test.exs:315` (an
  unexpected telemetry message) and `forwarded_headers_rate_limit_test.exs:63`
  (requests across a minute boundary) have flaked.

## Run after_doing yourself before the completion (W2817)

On W2817 the completion call went out at 18:21:56 and came back at 18:37:04,
about 908 seconds later: Claude Code killed the hook that runs `after_doing`
at its 900-second limit, and a killed hook does not block the call. The task
went to Done with nothing committed while the suite had not finished, and
`before_review` deleted the task branch. W2797 had shown the same on
2026-11-29. From then until W3012 `after_doing` ran `mix ios.recorded`, which
checks for the record line of a whole-scheme pass on an iPhone for the code as
it is now, instead of running the suite. Since W3012 the hook runs no iOS
check at all, and no task runs the whole scheme (the user, 2026-12-03): run
the changed suites yourself on the finished code, in the background, and send
the completion after they pass. `mix ios.test` still refuses a run that
repeats one already made on the same code and simulator (docs/ios-ci.md).

## A draft worktree on main (W2976)

While W2976 ran its tests, a subagent drafted W2968 in a scratch worktree
that was checked out on `main` itself, not on a branch of its own. Its two
commits, "W2976 (scratch)" and "Draft W2968", moved the local `main` ref. The
stride-ios-reviewer saw `main` ahead of the task branch with an author named
`tmp`. The commits went to a new branch, `w2968-draft`, and `main` went back
to the last task commit before any hook merged or pushed it. `before_review`
merges into `main` and `after_goal` pushes it, so the scratch work would have
shipped. Make every draft worktree with `git worktree add -b <name> <path> main`
and check `git worktree list` for a stray `[main]`.
