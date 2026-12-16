# Feature Flags

Stride hides unreleased work behind feature flags, so it can ship to
production switched off and be turned on for a few people before everyone.
This guide covers the flag registry, how to add and check a flag, the admin
page that switches a flag, what each change records, and how a flag is
rolled out and then removed, with `:mobile_app_preview` as the worked
example.

## The registry

`Kanban.FeatureFlags` (`lib/kanban/feature_flags.ex`) is the only module that
calls the fun_with_flags library. Every screen, context or job that hides
unreleased work asks it, through `Kanban.FeatureFlags.enabled?/2`.

The `@flags` list in that module is the whole registry. Today it holds five
flags:

| Flag | What it shows |
|---|---|
| `:google_ads_conversion` | The Google Ads tag and its sign-up conversion (`KanbanWeb.GoogleAds`), only when `GOOGLE_ADS_TAG_ID` and `GOOGLE_ADS_SIGNUP_CONVERSION_LABEL` are both set. It turns on the consent prompt, the tag and the CSP widening on the five landing pages (`KanbanWeb.Plugs.PutGoogleAds`), the conversion and the Google Ads wording on `/privacy`; turning it off for everyone is the rollback. See [Google Ads Conversion Tracking](google-ads.md) |
| `:meta_pixel_conversion` | The Meta Pixel and its sign-up conversion, Meta's standard `CompleteRegistration` event (`KanbanWeb.MetaPixel`), only when `META_PIXEL_ID` (10 to 20 digits) is set. It may load only on `/`, `/pricing`, the `/resources` index and the sign-up pages `/users/register` and `/users/confirmation-pending`, and it turns on the CSP widening on those five pages (`KanbanWeb.Plugs.PutGoogleAds`), and the shared ad measurement consent prompt covers the Meta Pixel on those pages (and, hidden until a live navigation reaches one of them, on the other pages of their live_sessions; see [The Meta Pixel tag](analytics.md#the-meta-pixel-tag)), in wording that names no vendor. It renders the pixel tag on those five pages, which loads `fbevents.js` only after the visitor accepts, and the `CompleteRegistration` conversion on `/users/confirmation-pending` right after a registration. It also turns on the Meta wording on `/privacy`, with its own last-updated date. It switches on and rolls back on its own, apart from `:google_ads_conversion`. Before turning it on, check that Automatic Advanced Matching is off in Meta Events Manager, or Meta would hash the register form's email; see [The Meta Pixel tag](analytics.md#the-meta-pixel-tag) and [Meta Pixel Conversion Tracking](meta-pixel.md) |
| `:comparison_pages` | The comparison pages at `/compare` and `/compare/<competitor>` (`KanbanWeb.Comparisons.enabled?/1`). While it is off they answer 404; a user gate shows them to that user only; on for everyone, they are served to every visitor and listed in the sitemap. See [Comparison Pages](compare-pages.md#the-feature-flag) |
| `:target_dependencies` | Dependencies between targets and how they change a target's estimates on the target, program, board-strip, `/agents` and API surfaces. Every surface the target dependencies goal adds checks `Kanban.FeatureFlags.enabled?(scope, :target_dependencies)`; it stays off until that whole goal ships |
| `:jira_import` | The Jira import ([design](plans/IMPORT-FROM-JIRA-DESIGN.md)): the Imports page and its sidebar entry, import runs, their workers and the rewrite API. Pages and events check `Kanban.FeatureFlags.enabled?(scope, :jira_import)`; workers and the rewrite API, which have no signed-in user, check it for the run's creator, as [Checking a flag](#checking-a-flag) describes. The pilot is turned on per org-admin with a user gate, then for everyone. It only hides: the plan gate and the import policy still run when it is on |

To add a flag:

1. Add the atom to `@flags` and to the `@type flag` union in the same module.
   Every function in the module raises `ArgumentError` for a flag that is not
   listed, so a misspelt flag fails the tests.
2. Add a `flag_label/1` and a `flag_description/1` clause for it in
   `KanbanWeb.Admin.FeatureFlagLive.Index`, so the admin page can name it.
3. Run `MIX_ENV=test mix gettext.extract --merge` and translate the new
   strings in every locale.
4. Check it with the scope where the screen is built, as
   [Checking a flag](#checking-a-flag) describes, and test both states.
5. Add it to the registry pin in `test/kanban/feature_flags_test.exs`, which
   asserts the exact `flags/0` list.

Nothing checks `@type flag` against `@flags`, so keep the two in step by hand.

Only `lib/kanban/feature_flags.ex`, the files under `lib/kanban/feature_flags/`
(today only its actor), and `FunWithFlags.Supervisor` in `Kanban.Application`
may call the library; `test/kanban/feature_flags_test.exs` scans `lib/` and
fails otherwise. The
flags are stored in the `fun_with_flags_toggles` table, so turning one on or
off needs no deploy.

## Checking a flag

Call `Kanban.FeatureFlags.enabled?(scope, flag)`, with the current scope
first, as every context function takes it. A `nil` scope, or one with no
user, sees only the everyone gate. A flag name always comes from the
compiled list; never build one from request input.

- **Read the flag at mount.** A change then applies the next time the person
  loads a page.
- **Put the decision in one context function** when it also depends on data,
  so every screen that shows the same thing asks the same question.
- **Refuse a hidden control's events on the server too.** A hidden control
  can still be sent by a crafted request, so the event handler checks the
  same rule as the template and writes nothing while the control is hidden.
- **With no signed-in user, check for the person the work belongs to.** An
  Oban worker or an API call made with a token has no user scope, and a `nil`
  scope sees only the everyone gate, so a flag turned on for one user would
  stay off there. Build the scope for the user whose work it is instead: the
  Jira import's workers and rewrite API call
  `Kanban.FeatureFlags.enabled?(Scope.for_user(run_creator), :jira_import)`,
  where `run_creator` is the org-admin who started the import run, so a run
  stops with its creator's gate. Never fall back to `nil` there.
- **Keep people out of logs.** Never put a user id, email address or token
  in a log line, telemetry metadata or an error message about a flag.
  [Telemetry Events](telemetry.md#privacy-rule) has the rule.

## Gates

A flag is decided by two kinds of gate:

- A **user gate** turns the flag on for one user.
- The **everyone gate** turns the flag on for every user, and for visitors
  who are not signed in.

A flag with no gates is off for everyone. Removing a user's gate never stores
them as forced off; they simply follow the everyone gate again. Turning the
everyone gate off leaves every user gate in place, so those users keep the
flag.

## The admin page

Site admins switch flags at `/admin/feature-flags`. The route is in the same
`live_session :admin` as `/admin/users`, so nobody else can reach it, and the
page re-checks that the viewer is still an enabled site admin on every
action. Like `/admin/messages`, the page has no link in the app yet; open it
by its address.

For each flag the page shows:

- its name and a one-line description of what it shows, from
  `flag_label/1` and `flag_description/1`;
- its state: **Off**, **On for N users**, or **On for everyone**;
- the users who have their own gate, with a **Disabled** badge for a disabled
  account and **Deleted account (#id)** for a gate whose account was deleted;
- a form that turns the flag on for one user by email address. The address is
  trimmed and matched without regard to case. An unknown address, a disabled
  account, or a user who already has the gate is refused, and nothing changes;
- a **Remove** button for each user, which removes that user's gate;
- **Turn on for everyone** or **Turn off for everyone**, which acts only after
  the confirmation the page shows next to it.

A change applies to the affected users the next time they load a page; no
restart is needed. Each server keeps an in-memory copy of the flags, and every
change tells every server to drop its copy and read the database again.

Every open copy of the page updates at once: each change is broadcast as
`{:feature_flag_changed, flag}` on the `"feature_flags"` topic of
`Kanban.PubSub` (`Kanban.FeatureFlags.subscribe/0`). The message names only
the flag. An admin who has been demoted or disabled while the page is open is
sent away at the next change, and can make no change in the meantime.

## Audit events

Every change made on the page is written to the audit log, where
`/admin/audit-log` shows it:

| Action | Label | Recorded when |
|---|---|---|
| `feature_flag_enabled` | Feature flag turned on | A user's gate is added, or the everyone gate is turned on |
| `feature_flag_disabled` | Feature flag turned off | A user's gate is removed, or the everyone gate is turned off |

Each event records `user_id` (the admin who made the change), `flag` (the
flag's name), `scope` (`user` or `everyone`) and, for scope `user`,
`target_user_id` (whose gate changed). It never records an email address.
[Telemetry Events](telemetry.md) lists both events with their metadata.

The unaudited `enable_for_user/2`, `disable_for_user/2`,
`enable_for_everyone/1` and `disable_for_everyone/1` functions remain for
tests and the console. A change made through them writes no audit event and
does not refresh an open admin page.

## The mobile app preview

`:mobile_app_preview` hid the web screens that only made sense once the
Stride app shipped (goal G532): the push settings on `/users/notifications`,
the Devices section of `/users/settings`, and the **Notification privacy**
card on `/org/security`. It was turned on for everyone when the iPhone and
iPad app was released in December 2026, and W2913 removed it. Those three
screens now show for everyone, `Kanban.Devices` no longer has
`show_devices?/1` or `show_push?/1`, and the migration
`20261216120000_delete_mobile_preview_feature_flag_toggles` schedules
`Kanban.FeatureFlags.RetiredTogglesWorker` to delete the flag's rows from
`fun_with_flags_toggles` an hour later.

Migrations run before the new release takes traffic, and a server still on
the old release reads the flag until the deploy ends. Deleting the rows in
the migration would make those servers read it as off for the rest of the
deploy, so the rows stay until the job runs, when every server runs code
that no longer reads them. A rollback inside that hour finds them still
there.

## Rollout and removal

1. **Testers.** Turn the flag on for each tester by email address at
   `/admin/feature-flags`.
2. **Everyone.** When the work is released, click **Turn on for everyone**.
   User gates stay in place and no longer matter.
3. **Removal.** Once the flag has been on for everyone through a release,
   remove it in one change, as W2913 did for `:mobile_app_preview`:
   - Delete every `Kanban.FeatureFlags.enabled?/2` call for it, and the
     branches, assigns, attributes and event refusals that exist only for
     it, so the code reads as if they were never there.
   - Drop the atom from `@flags` and `@type flag`, drop its `flag_label/1`
     and `flag_description/1` clauses, and run
     `MIX_ENV=test mix gettext.extract --merge`.
   - Delete its stored rows from `fun_with_flags_toggles` after the deploy,
     never in the migration itself: add a migration that calls
     `Kanban.FeatureFlags.RetiredTogglesWorker.insert_cleanup(repo(), "<flag>")`,
     which schedules the deletion an hour later, with a test, as
     `test/kanban/feature_flags/delete_mobile_preview_toggles_migration_test.exs`
     does. The job refuses a flag that is still registered. A test that
     used the flag as a sample flag switches to another registered one.
   - Update the tests, docs and Resources guides that name the flag or
     describe what it hid; `grep -rn <flag> lib test docs` lists them.
   - If it is the last flag, removing it empties the `@type flag` union, which
     does not compile. Remove it in the same change that adds the next flag,
     or keep the atom registered, with nothing reading it, until then.

Keep `Kanban.FeatureFlags`, its table and the admin page for the next flag.
