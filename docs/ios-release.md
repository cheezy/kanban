# iOS Release

This document is for whoever sends a build of the iOS and iPadOS app to
TestFlight, sets up what that needs, or reads a failed release run. One
workflow does it,
[ios-release.yml](../.github/workflows/ios-release.yml), with the lanes in
[mobile/ios/fastlane/Fastfile](../mobile/ios/fastlane/Fastfile). The design is
sections 15.2 and 15.3 of
[the phase 1 design](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md), and
[iOS CI](ios-ci.md) describes the workflows that test the app.

The first build, version 1.0.0 build 1, reached TestFlight on 2026-12-06
from the tag `ios-v1.0.0-beta.1`, so both lanes, match and the upload have
run.
[What is not done yet](#what-is-not-done-yet) lists what a person still has
to do, and [Release run history](#release-run-history) records every run.

## What a release does

A release starts when a tag is pushed whose name is `ios-v` and the app's
version, such as `ios-v1.0.0`. A label may follow the version, such as
`ios-v1.0.0-beta.2`, so that several builds of one version can each have a
tag. The job runs on a macOS runner and does this, in order:

1. Checks the tag. Its version must be the `MARKETING_VERSION` in
   [project.yml](../mobile/ios/project.yml), the tagged commit must be on
   `main`, and `mobile/ios/Gemfile.lock` must exist
   ([release_check.sh](../mobile/ios/scripts/release_check.sh)).
2. Checks that every secret it reads is set, and names each one that is not
   ([release_preflight.sh](../mobile/ios/scripts/release_preflight.sh)).
3. Selects the Xcode that `ios.yml` tests with and generates the Xcode
   project from `project.yml`.
4. Installs fastlane from `Gemfile.lock`.
5. Runs the `beta` lane, which:
   - asks App Store Connect for the newest build number of this version and
     adds one, so the first build of a version is 1;
   - reads the distribution certificate and the three provisioning profiles
     from the match repository, without changing them;
   - builds the Release configuration, signed with those profiles;
   - uploads the build to TestFlight.

The lane does not wait for App Store Connect to finish processing the build.
Apple writes to the team by email when processing refuses a build.

A release uploads one binary. The build that testers try on TestFlight is the
same one a person later submits to the App Store in App Store Connect, so
there is no second lane for the App Store.

## What signs the build

The build is signed with [fastlane match](https://docs.fastlane.tools/actions/match/).
match keeps one distribution certificate and one App Store provisioning
profile for each of the app's three bundle ids, encrypted, in a private git
repository. A release reads them; it never creates or changes one.

Xcode's own cloud-managed signing was the other choice the design allows. It
was not used because a build on a fresh runner asks Apple for a new
development certificate each time, and later runs then fail when the
account's certificate has no private key on the new machine. Apple's
developer forums describe the failure in
[thread 695759](https://developer.apple.com/forums/thread/695759) and
[thread 764554](https://developer.apple.com/forums/thread/764554).

The three bundle ids come from `project.yml`: the app's `STRIDE_BUNDLE_ID`,
and the same with `.widgets` and `.notification-service` for the two
extensions. The Fastfile reads them from there, so no identifier is written
twice. `project.yml` itself names no team and no profile: the lane sets them
on the generated project, which is never committed.

## Set up once

Only a person with access to the Apple developer account and to this
repository's settings can do these. Nothing in the repository creates an App
Store Connect record.

**At Apple**

1. Register the three bundle ids as App IDs. The app needs App Groups, Push
   Notifications and Associated Domains; each extension needs App Groups.
   Register the app group `group.` followed by the app's bundle id, and add it
   to all three.
2. Create the app's record in App Store Connect, with the app's bundle id.
3. Create an App Store Connect API key for the team (Users and Access,
   Integrations). The App Manager role is enough to upload a build and to
   create certificates and profiles. Note the key id and the issuer id, and
   download the `.p8` file, which Apple offers once.
4. Answer the App Privacy questions to match
   [the privacy manifest](#the-privacy-manifest-and-the-encryption-flag).
5. Add the internal testers who should receive each build.

**On GitHub**

1. Create a private repository for match. It starts empty.
2. Create a token that can read and write that one repository.
3. In this repository, create an environment named `testflight`. Limit it to
   the `main` branch and to tags that match `ios-v*`, and add the six secrets
   of [the next section](#the-secrets) to the environment rather than to the
   repository.
   Add the people who release as its **required reviewers**, so each run waits
   for one of them before it can read a secret.
4. Add a tag ruleset for `ios-v*` that restricts creations, updates and
   deletions, with only the people who release on its bypass list.

The workflow checks the tag and the commit, and those checks stop a mistake.
They cannot stop misuse, because whoever pushes a tag pushes the workflow file
with it, and whoever can push to `main` can change the file a manual run uses.
The required reviewers control who can use the secrets, for a tag and for a
manual run alike, and the tag ruleset keeps everyone else from starting a
release with a tag.

**In the repository**

1. Commit `mobile/ios/Gemfile.lock`. On a Mac with Ruby 3.1 or later, run
   `bundle lock` in `mobile/ios`, then
   `bundle lock --add-platform arm64-darwin` so the runner's platform is in
   it, and commit the file. It was first made on 2026-12-05 with Homebrew's
   keg-only `ruby@3.4` (Ruby 3.4.13, Bundler 4.1.0), called by its path
   `/opt/homebrew/opt/ruby@3.4/bin` with `GEM_HOME` and `GEM_PATH` unset, so
   the gems of an rvm Ruby on the Mac stay out of it. Make it the same way
   after changing the `Gemfile`. It records Bundler 4.1.0, which the runner
   installs for itself before the gems.
2. Give the app an icon. App Store Connect refuses a build with no icon, and
   the first step of a release warns when `project.yml` sets
   `ASSETCATALOG_COMPILER_APPICON_NAME` to nothing, then goes on. The icon is
   the `AppIcon` set in `mobile/ios/Stride/Resources/Images.xcassets`: the
   web's Apple touch icon (`priv/static/images/apple-touch-icon.svg`) drawn
   at 1024 pixels on white with
   `rsvg-convert -w 1024 -h 1024 -b white`, with no alpha channel. Draw it
   again the same way when the touch icon changes.

**Create the certificate and the profiles**

Run the workflow by hand: Actions, iOS release, Run workflow, on `main`. A
manual run uploads nothing. It runs the `signing` lane, which creates the
distribution certificate and the three profiles at Apple and stores them,
encrypted, in the match repository. Then it reads them back, read-only, from
a new clone, as a release will, and fails when they are not there: match goes
on when its push to the repository fails, and only prints that it could not.
Run it again when a certificate or a profile has expired, or after adding an
extension.

## The secrets

The release reads six secrets, all from the `testflight` environment. None is
in the repository. Five are never written to a log. The sixth, the match
repository's address, is printed by fastlane and masked by GitHub, as
[What fastlane prints](#what-fastlane-prints) says.

| Secret | What it holds |
|---|---|
| `APP_STORE_CONNECT_KEY_ID` | The API key's id. |
| `APP_STORE_CONNECT_ISSUER_ID` | The issuer id shown above the list of API keys. |
| `APP_STORE_CONNECT_KEY_BASE64` | The `.p8` file in base64, on one line: the output of `base64 -i AuthKey_<id>.p8`. |
| `MATCH_GIT_URL` | The https address of the match repository, alone: no user name, token or query in it. |
| `MATCH_PASSWORD` | A passphrase you choose. match encrypts the repository's files with it. |
| `MATCH_GIT_BASIC_AUTHORIZATION` | What reads and writes the match repository: `<user>:<token>` in base64, on one line with no line break at its end. On a Mac, `read -rs T && printf '<user>:%s' "$T" \| base64 \| tr -d '\n' \| pbcopy; unset T` puts it on the clipboard without showing the token; `base64` alone ends its output with a line break. |

How each one is handled:

- The step that checks them is told only whether each is set, never its
  value.
- The three App Store Connect values are written to one file outside the
  checkout, which only the runner's user can read, and the file is removed
  when the job ends, whether it passed or failed. In that file the key stays
  in base64. The upload is the one place it is decoded: Apple's upload tool
  reads the key from a file, so fastlane writes it to one that only the
  runner's user can read, in a temporary directory of its own, and removes it
  when the upload ends. A run cancelled or timed out during the upload can
  leave that file, and GitHub discards the runner with it.
- The three match values reach only the step that runs the lane, through its
  environment. The workflow puts no secret on a command line.
- The Fastfile hands no secret to an action as a value. It reads two, the
  match repository's address and its authorization, only to check their
  shape, and prints none of either.
- The job keeps no artifact. Xcode's build log names the team and the
  profiles, and the build itself is signed.
- The job runs on a runner GitHub hosts and discards when the job ends. That
  is what removes the temporary keychain with the certificate in it, the
  installed profiles, the signed build and Xcode's logs: the job's last step
  removes only the App Store Connect key file. Never move the release to a
  runner that outlives the job, or one `ios.yml` also uses, without adding
  steps that remove all of those whatever happened.

### What fastlane prints

fastlane prints the match repository's address in three places, read from
the source of fastlane 2.242.0:

- match starts with a summary table of its options, and the address is one
  of them. The authorization is marked sensitive there, and the table shows a
  label in place of it. The password is not one of match's options, so the
  table never holds it. On CI the table does not wrap a
  long value onto several lines, so the address is printed whole.
- When the clone fails, fastlane prints what git answered, and git names the
  address it could not reach.
- When the clone leaves no directory, fastlane's own message quotes the
  address.

GitHub masks a secret's exact value in the log, so the address shows as
`***`. That masking is the only thing that hides it, and it hides only the
exact value. So the address must be one that would give nothing away if it
showed: the Fastfile stops, before match runs, unless `MATCH_GIT_URL` is an
https address with no user name, token or query in it.

What reads the repository, `MATCH_GIT_BASIC_AUTHORIZATION`, never reaches a
command line or the log: fastlane hands it to git through git's environment.
git gets the address as an argument of `git clone`. git sends the
authorization as an HTTP header, character for character, so a line break
left in it ends the request's headers early: the clone, a GET, still worked,
and every push, a POST, was refused with HTTP 400. The Fastfile stops before
match runs unless the value is one line of base64.

Run with `--verbose`, fastlane also prints each command match runs and all
of git's output, so the Fastfile stops when it is run that way.

All of this holds for the fastlane the `Gemfile` pins. Before changing that
pin, read `match/lib/match/runner.rb`, `match/lib/match/storage/git_storage.rb`,
`fastlane_core/lib/fastlane_core/print_table.rb` and
`fastlane_core/lib/fastlane_core/command_executor.rb` again at the new
version: fastlane has in the past put the authorization on git's command line
and printed that command when a clone failed. Whatever the version, give the
token in `MATCH_GIT_BASIC_AUTHORIZATION` access to the match repository
alone, so that a leak of it reaches nothing else.

## Cut a release

1. Set `MARKETING_VERSION` in `mobile/ios/project.yml` when the version
   changes, and merge that to `main`.
2. Run the whole scheme with its audits on a Mac, once:
   `MIX_ENV=test mix ios.test --audits` ([iOS Mix Tasks](ios-mix-tasks.md)).
   The release itself runs no test.

   A quick follow-up beta may rely on one whole-scheme pass on the iPhone
   plus the CI full suite, started by hand, which covers the iPad, instead of a second
   whole-scheme pass on the iPad, when each of its changes ran its changed
   suites and the iPad ones ran on the iPad (the user's call, 2026-12-07).
   1.0.0 beta 2 was checked this way: the iPhone pass with the audits was the
   one made before beta 1, and every change since ran its changed suites.
3. Tag a commit on `main` and push the tag:

   ```bash
   git tag ios-v1.0.0-beta.1
   ```

   ```bash
   git push origin ios-v1.0.0-beta.1
   ```

4. Watch the run under Actions, iOS release. When it passes, the build shows
   in App Store Connect under TestFlight once Apple has processed it.

Only one release runs at a time. A second tag waits for the first run to end.
GitHub keeps only one run waiting: a third run started while the second
waits takes its place and the second is cancelled. A manual run counts as a
run here too. So push one tag at a time, and run a cancelled run again from
its page under Actions.

## What to Test in 1.0.0 beta 2

App Store Connect shows testers a build's What to Test text in TestFlight.
Paste the text below into that field for the second beta build of 1.0.0. It
names no task, host or account, since testers and Apple read it, and it stays
well under the field's limit of 4000 characters.

```text
What's new since the first beta

- Goals on the board: in the Boards tab, each goal now shows as a small violet card at the head of its tasks in each column, with how far along it is.
- Moving a goal to Ready: in "Choose what agents can pick up", picking a goal moves all of that goal's Backlog tasks to Ready at once. Tasks you pick along with their goal are marked "Picked with its goal". If the goals and tasks you pick come to more than 100 tasks, nothing moves and the app says why.
- Column counts: the number at the top of each column now matches the cards in it.
- Reviews on iPad: after you decide the last review waiting for you, the review workspace clears and says "No reviews are waiting for you."
- German: the Review title and the empty screens now break long words cleanly.

What to try

- Open a board with goals and look at each column, in light and dark mode and at a large text size.
- Pick a goal with tasks in Backlog and move it to Ready. Then try a goal together with one of its own tasks, and a goal with nothing left in Backlog.
- Compare each column's count with the cards you see, before and after moving tasks.
- On an iPad, held upright and on its side, approve or request changes on the last review in your queue, and check the workspace empties.
- If anything looks wrong, send feedback with a screenshot from TestFlight.
```

## When a release fails

| What the run shows | Why | What to do |
|---|---|---|
| "The secret … is not set", once for each | The secret is missing from the `testflight` environment. A run in a fork has none, so it lists all six and stops. | Add the secret. In a fork, nothing: a fork cannot release. |
| "A release tag is ios-v and a version" | The tag's name is not `ios-v`, three numbers and an optional label. | Delete the tag and push one with the right name. |
| "The tag is for version …, but MARKETING_VERSION … is …" | The tag and `project.yml` disagree. | Change the version on `main`, or tag with the version it has. |
| "This commit is not on main" | The tag points at a commit of another branch. | Merge first, then tag the commit on `main`. |
| "A manual run renews the signing, and runs from main only" | The workflow was run by hand on another branch, or on a tag, a release tag included. | Run it again and pick `main`. |
| "mobile/ios/project.yml is missing", or "mobile/ios/project.yml must set MARKETING_VERSION once" | The first step cannot read the version: the file is gone, its `MARKETING_VERSION` is not three numbers in quotes, or a second line sets it, in a target or a configuration, where Xcode would build that version and not the one the tag was checked against. | Set it as `MARKETING_VERSION: "1.0.0"`, on one line only, in the `base` of the file's top-level `settings`. |
| The run is cancelled before its first step | Another run was started while this one waited, and GitHub keeps one waiting. | Run it again from its page under Actions. |
| "Run the release lanes without --verbose" | Someone added `--verbose` to the lane's command. It prints the match repository's address. | Take it out. |
| "MATCH_GIT_URL must be an https address with no user name or token in it" | The secret is not a plain https address: it has a user name, a token or a query in it, or is an ssh address. fastlane prints the address, so the lane stops before match runs. | Set the secret to the address alone, such as `https://github.com/<owner>/<repository>.git`. What reads the repository belongs in `MATCH_GIT_BASIC_AUTHORIZATION`. If the old value held a token, revoke that token. |
| "MATCH_GIT_BASIC_AUTHORIZATION must be base64 on one line, with no space or line break in it" | The secret holds a space or a line break, most often the line break `base64` ends its output with, or is not base64 at all. git sends the value as a header, and a line break ends the headers early, so the clone works and every push is refused with HTTP 400. | Make the value again with `tr -d '\n'`, as [The secrets](#the-secrets) shows, and paste it over the secret. |
| "match did not store the certificate and the profiles in its repository" | The signing lane created or renewed them at Apple, but reading them back from the match repository found them missing. match's push failed: look above for "Couldn't commit or push changes back to git..." and what git answered. HTTP 400 there was a line break in the authorization (run 47572616721); 403 is a token that cannot write the repository. The words in brackets are match's own. | Fix what git answered. A certificate match made in this run has no private key anywhere now, and its profiles take the names match wants: revoke the certificate and delete the profiles it named at developer.apple.com (Certificates, Identifiers & Profiles; the certificate's id ends the address of its page), then run the workflow by hand again. |
| "mobile/ios/Gemfile.lock is missing or names no fastlane" | fastlane's gems are not pinned: the lock file is not committed, or it is empty or was made without the `Gemfile`. | Commit the lock file, as [Set up once](#set-up-once) says. |
| "The release needs Ruby 3.1 or later" | The runner's own Ruby is too old. | Add a pinned Ruby setup step to the workflow, and its pin to `test/kanban/ios_release_test.exs`. |
| The lane stops at the build number with an authentication error | The API key is wrong, expired or revoked. This is the lane's first call to Apple, so it fails before the build. A manual run has no build number step and stops inside match instead, whose own message advises its read-only mode: ignore that advice. | Create a new key and replace the three App Store Connect secrets. |
| "The newest build number on App Store Connect is not a whole number of at most nine digits" | The newest build Apple lists for this version has a number the lane will not count from: one with a dot in it, or 999999999 or more. It came from outside the workflow. The server reads at most nine digits of a build number. | Raise `MARKETING_VERSION`, whose builds are counted from 1 again, and tag that version. |
| "Your certificate … is not valid", or "No code signing identity found" | The distribution certificate has expired (Apple's last a year), or the match repository holds none yet. | Run the workflow by hand to create or renew it, then push a new tag. |
| match passes, and the build or the upload fails on the signature | The certificate was revoked at Apple before its end date. match checks only the date. | Untried: remove the certificate's files from the match repository, run the workflow by hand, then push a new tag. |
| match stops with "Could not find App ID with bundle identifier" and lists the available apps | An App ID that the lane signs is not registered for the API key's team. match checks all three bundle ids before it creates anything, stops at the first missing one, and lists only the ids it found. The first manual run, on 2026-12-05, stopped on `com.stridelikeaboss.app.widgets`. | Register every missing App ID with its capabilities, as [Set up once](#set-up-once) says, then run the workflow by hand again. Nothing was created at Apple or in the match repository. |
| match finds no profile, or the build fails on a profile or an entitlement | A profile is missing or expired, or an App ID lacks a capability the entitlements ask for. A profile holds the capabilities its App ID had when it was made, so "Provisioning profile … doesn't support the group.… App Group" means the App ID had no App Group then (run 47691183181). | Fix the App ID at Apple: each of the three needs App Groups with the app group assigned, as [Set up once](#set-up-once) says. Then delete the profiles made before the fix at developer.apple.com, so match makes them again, run the workflow by hand, and push a new tag. |
| The upload is refused because the build number is in use | Two uploads used one number of one version: an upload from outside the workflow, or a run that asked for its number before Apple listed the upload of the run before it. | Run the job again: it asks for the number again. |
| The upload is refused for a missing icon | `project.yml` no longer names the `AppIcon` set, or the set lost its 1024-pixel image. | Restore it, as [Set up once](#set-up-once) says. |
| The run passes, and Apple's email reports a problem | App Store Connect found it while processing, such as an API whose reason the privacy manifest lacks. | Fix it and release again. |

Run a failed job again only after its cause is fixed. A second run of the same
tag asks App Store Connect for the build number again. The number is the
newest one Apple lists for the version, plus one, and the lane keeps no count
of its own. The upload does not wait for Apple to process the build, so a run
that asks before Apple lists the upload before it gets that upload's number,
and Apple refuses its upload. Nothing is lost: run it again.

## The privacy manifest and the encryption flag

Each of the three bundles carries a privacy manifest, `PrivacyInfo.xcprivacy`,
in [Stride](../mobile/ios/Stride/PrivacyInfo.xcprivacy),
[StrideWidgets](../mobile/ios/StrideWidgets/PrivacyInfo.xcprivacy) and
[StrideNotificationService](../mobile/ios/StrideNotificationService/PrivacyInfo.xcprivacy).

- **No tracking.** `NSPrivacyTracking` is false, and no tracking domain is
  listed.
- **What the app collects.** The app's manifest lists the name, the email
  address, the user id, the device id, other user content and other data
  types. Each is linked to the person and used only to run the app. The
  design's section 15.3 says "account data and identifiers only"; two are
  added to that. Other user content is what the person types: new tasks,
  replies and requests for changes. Other data types are what sign-in sends
  about the device (its name and class, its model, its OS and app version,
  its language and time zone) and the notification settings, which the
  server keeps with the person's account and devices. The App Privacy
  answers in App Store Connect must say the same, and a person confirms the
  list when answering them: Apple names no data type for a device's model or
  time zone, so whether to declare them is that person's call, and the
  manifest declares them to be safe. The server also records the address a
  sign-in came from, which the app does not send as data.
- **Keeping the list true.** No test can tell that the app has started to
  send a new kind of data. `ReleaseConfigTests` pins the list as written, so
  whoever adds a field about the person or the device to a request adds its
  type to the manifest and to that test in the same change.
- **What the extensions collect.** Nothing: neither sends anything itself.
- **Required-reason APIs.** All three declare `UserDefaults` with the reason
  `CA92.1`, which covers defaults that only the app itself reads and writes.
  The app keeps the last board picked and whether the notifications prompt
  was answered there, and StrideKit, which both extensions link, keeps the
  push token's digest.

`ITSAppUsesNonExemptEncryption` is false in the app's
[Info.plist](../mobile/ios/Stride/Info.plist). The app uses HTTPS, the
Keychain, the approval signature and SHA-256 hashing (the sign-in challenge
and the push token's digest), each of which is exempt, so App Store Connect
asks no export question for a build.

`ReleaseConfigTests` reads the built app and both extensions and fails when a
manifest declares tracking, collects something else or loses its reason, or
when the flag is missing or true.
[test/kanban/ios_privacy_manifests_test.exs](../test/kanban/ios_privacy_manifests_test.exs)
fails when the Swift names a required-reason API that the manifests do not declare.
It reads the app's own Swift by name, from Apple's list of those APIs as it
stood in December 2026. It does not read the Swift packages the app links,
none of which ships a manifest or names such an API today, and it does not
inspect the Release build that App Store Connect inspects: Apple's email
after an upload is the last check.

## What the tests cover

[test/kanban/ios_release_test.exs](../test/kanban/ios_release_test.exs) pins
the workflow,
[test/kanban/ios_release_fastfile_test.exs](../test/kanban/ios_release_fastfile_test.exs)
reads the Fastfile and the Gemfile, and
[test/kanban/ios_release_scripts_test.exs](../test/kanban/ios_release_scripts_test.exs)
runs both scripts:

- The workflow starts only for an `ios-v*` tag or a manual run, grants read
  access only, runs one release at a time and uses the `testflight`
  environment.
- A manual run is refused anywhere but on `main`, a release tag included. The
  test runs the step's own check with each event and ref.
- Every secret is named only as an expression in a step's environment, the
  values reach two steps only, and no script holds an expression.
- The key file is written outside the checkout and removed whatever happened,
  and the workflow prints nothing and keeps no artifact.
- The workflow builds with the Xcode and XcodeGen that `ios.yml` pins.
- `release_check.sh` accepts and refuses the right tags, refuses a
  `project.yml` that sets the version twice or outside its base settings and
  a lock file that names no fastlane, and `release_preflight.sh` names each
  missing secret without printing a value.
- The Fastfile holds no secret, bundle id or team, reads the signed targets
  from `project.yml`, and only its `signing` lane changes the certificate and
  the profiles.
- The Fastfile stops before either lane when it is run verbose, when the
  match repository's address is not a plain https one, and when the
  authorization is not one line of base64. The tests read the Fastfile's own
  patterns and try addresses with a user name, a token and a query, and
  authorizations with a trailing line break or a space, against them.
- The `signing` lane reads the certificate and the profiles back, read-only,
  after storing them, and stops with a message of its own when match cannot.
- Every message a release stops with, in the workflow, the two scripts and
  the Fastfile, has a row in [When a release fails](#when-a-release-fails)
  that quotes its first words. Give a new message its row in the same change.

Those tests look for lines that must be there, and none of them can see a
line that is added: a step that prints its environment passes every one. So
the test also holds the SHA-256 of the code of `ios-release.yml` and of the
Fastfile, with comment lines left out, as `@reviewed`. Any change to the code
of either fails the test, whose message prints the new digest. When it fails
on your change, read the change against [The secrets](#the-secrets): no step
or lane may print, store or send a secret, no new step may be given one, and
nothing may start the workflow but an `ios-v*` tag or a manual run. Then
record the new digest in `@reviewed`, in the same commit. The digest proves
only that someone was stopped and told to look, so the look is the check. A
change to a comment needs no new digest.

The Fastfile itself has never run. The Macs this repository is written on
have no fastlane installed, so it is checked for syntax only, with
`/usr/bin/ruby -c mobile/ios/fastlane/Fastfile`, and its option names were
read from fastlane 2.242.0's source. Keep it to Ruby 2.6 syntax so that check
still works.

## The 1.0.0 App Store release

Version 1.0.0 build 2, the build tagged `ios-v1.0.0-beta.2`, was submitted,
approved by App Review and released by hand in December 2026. Before that, the
app was opened to every plan, so it shows no locked screen and no link to the
pricing page, and App Review's rule on links to buy outside the app does not
arise.

- **The listing** was written in App Store Connect by hand. English (Canada)
  is the primary language, with no separate U.S. or U.K. English page, and
  each other language has its own page. The drafts are kept out of the
  repository.
- **The screenshots** were taken in the Simulator from a Release build signed
  in as the demo account, with the status bar set to 9:41 through
  `xcrun simctl status_bar`. The version page took the iPhone 6.3-inch size,
  1206 by 2622 (an iPhone 17 Pro), and the iPad 13-inch size, 2064 by 2752
  (an iPad Pro 13-inch). They are in English only, and every language uses
  them. The Header and Search Results artwork is optional and was left empty.
- **The demo account** for App Review is made and reset on production with
  `./app_review_demo.sh`. Reset it just before each submission, so its times
  are fresh. Its sign-in goes only into App Store Connect's App Review
  Information, never into the repository, a task or a log.
- **After the release**, `:mobile_app_preview` was turned on for everyone,
  and W2913 then removed the flag
  ([The mobile app preview](feature-flags.md#the-mobile-app-preview)).

## What is not done yet

- External testers, Apple's beta review and the App Store submission stay
  manual, in App Store Connect.
- The listing is not in the repository, and there is no fastlane lane that
  uploads it; it is edited in App Store Connect.
- No UI test or script makes the store screenshots; they were taken by hand.
- The exploratory charters of the design's section 19.4 have not been run.
- The web has no `/support` page; the Support URL is
  `https://www.stridelikeaboss.com/resources`.

## Release run history

Record each run here, with its run id, what failed and what was changed.

- **2026-12-05, run 47571057794, manual (`signing`), at 581afded: failed.**
  match stopped on "Could not find App ID with bundle identifier" for
  `com.stridelikeaboss.app.widgets`: the two extensions' App IDs were not
  registered. Nothing was created. The App IDs were registered, and the
  failure table gained its row.
- **2026-12-05, run 47572616721, manual (`signing`), at 581afded: passed,
  but stored nothing.** match created certificate SA8PCMJ593 and the three
  profiles at Apple, then both of its pushes to the match repository were
  refused with HTTP 400, which it only printed. The repository stayed empty
  and the certificate's private key went with the runner. The cause was a
  line break at the end of `MATCH_GIT_BASIC_AUTHORIZATION`, left by
  `base64`. The secret was made again without it, the certificate was
  revoked at Apple on 2026-12-16, which leaves its profiles unusable, and the Fastfile now
  refuses such a secret and makes the `signing` lane read back what it
  stored.
- **2026-12-05, run 47575456656, manual (`signing`), at b8a594ea: passed.**
  match created distribution certificate 9L97637Q94 and the App Store
  profiles for `com.stridelikeaboss.app`, `.widgets` and
  `.notification-service`, stored them in the match repository, and the
  lane's read-back found all of them. Nothing was changed.
- **2026-12-06, run 47691183181, tag `ios-v1.0.0-beta.1`, at 52c9c762:
  failed.** The first run of the `beta` lane. The App Store Connect key, the
  app's record (version 1.0.0, no build yet) and match's read-only fetch all
  worked. The archive failed on `StrideWidgets`: its profile, "match AppStore
  com.stridelikeaboss.app.widgets", does not support the
  `group.com.stridelikeaboss.app` App Group, because the widgets App ID had
  no App Group when match made the profile. Nothing was uploaded. The App
  IDs were changed at Apple, the old profiles deleted, and manual run
  47692822928 made three new ones, but attempt 2 of the same run failed on
  the same error with the new widgets profile (3a50bd8f), so the widgets
  App ID still had no `group.com.stridelikeaboss.app` when it was made.
  Apple's App Group assignment is saved inside its Configure dialog, and
  only that change marked the widgets profile Invalid. That profile was
  deleted and manual run 47694546444 made a new one (def56ce6).
- **2026-12-06, run 47691183181 attempt 3, tag `ios-v1.0.0-beta.1`, at
  52c9c762: passed.** The first build reached App Store Connect: version
  1.0.0, build 1. The archive, the export of the signed ipa and the upload
  all worked.
- **2026-12-07, run 47892872566, tag `ios-v1.0.0-beta.2`, at fc6e72d9:
  passed.** The second beta, and the first tag run to pass at its first
  attempt. App Store Connect's newest build of 1.0.0 was build 1, so the lane
  built and uploaded build 2. Nothing was changed. The tag was pushed, at the
  call of the person releasing, before the iOS CI gate on that commit had
  finished: the gate's iPad (A16) job passed after the release had ended,
  and its iPhone 17 job was cancelled before its first step on the first
  attempt, having got no runner, and passed when it was run again. Production had been
  deployed with the server changes the build reads before the tag was pushed.
  Build 2 was installed from TestFlight on an iPhone and an iPad, where
  signing in to production and receiving a push both worked: the first build
  checked on a device. Production lists the app in its app site association
  (`STRIDE_IOS_TEAM_ID` and `STRIDE_IOS_BUNDLE_ID`,
  [Universal links](universal-links.md)) and has the four `APNS_*` settings
  ([Push notifications](push-notifications.md)), which sign-in on iOS 17.4
  and later and pushes to a TestFlight build need.
  The tester notes are in
  [What to Test in 1.0.0 beta 2](#what-to-test-in-100-beta-2).
