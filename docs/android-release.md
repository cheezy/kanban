# Android Release

This document is for whoever sends a build of the Android app to Google Play,
sets up what that needs, or reads a failed release run. One workflow does it,
[android-release.yml](../.github/workflows/android-release.yml), with the
signing and the upload in
[StrideRelease.kt](../mobile/android/build-logic/convention/src/main/kotlin/com/stridelikeaboss/buildlogic/StrideRelease.kt).
The design is sections 15.2 and 15.3 of
[the phase 1 design](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md).
[Android CI](android-ci.md) describes the workflows that test the app, and
[iOS Release](ios-release.md) is the iOS app's twin of this page.

No release has run yet: the Google Play records and the secrets do not exist
until a person makes them. Work through [Set up once](#set-up-once) in order,
then [cut a release](#cut-a-release).

## What a release does

A release starts when a tag is pushed whose name is `android-v` and the app's
version, such as `android-v1.0.0`. A label may follow the version, such as
`android-v1.0.0-beta.2`, so that several builds of one version can each have a
tag. The job runs on a Linux runner and does this, in order:

1. Checks the tag. Its version must be the `versionName` in
   [app/build.gradle.kts](../mobile/android/app/build.gradle.kts), and the
   tagged commit must be on `main`
   ([release_check.sh](../mobile/android/scripts/release_check.sh)).
2. Checks that every secret it reads is set, and names each one that is not
   ([release_preflight.sh](../mobile/android/scripts/release_preflight.sh)).
3. Installs the JDK that `android.yml` tests with.
4. Writes the upload keystore and the service account's key outside the
   checkout, and checks that the keystore opens and that the key is one.
5. Asks Google Play for the next version code, builds the release bundle,
   signs it with the upload key and uploads it to the internal testing track
   as a draft release, with Gradle Play Publisher.
6. Removes the two key files, whether the steps before passed or failed.

A manual run, from `main` only, is a rehearsal: it does all of this but the
upload.

**The version code.** `versionCode` comes from Gradle Play Publisher's `AUTO`
strategy: one more than the highest code on any track, or the `versionCode` in
`app/build.gradle.kts` when that is higher. It never comes from the run's
number, which a rerun repeats, so running a release again uploads the next
code. One release runs at a time, so two never ask for the same one.

**The release build** is minified with R8, not debuggable and speaks HTTPS
only, and its token store stays out of every backup and device transfer.
`ReleaseConfigTest` checks the last three in the merged release manifest.

**Two keys.** Google Play holds the app signing key, which signs what people
install. The upload key only proves that a bundle came from you: alone it
cannot publish to anyone, and Google can replace it
([if it is lost](#if-the-upload-key-is-lost)).

## Set up once

Only a person can do these. Nothing in the repository creates a Google Play
app, a service account or a key. Never put a password, a key or your personal
details in the repository: it is public.

### 1. Open the Google Play developer account

Stride for Android is released from a personal account.

1. Register at the [Play Console](https://play.google.com/console/signup) as
   an individual. It asks for a one-time registration fee, your legal name and
   address from a Google payments profile, and a contact email address and
   phone number, which it checks with a code.
2. Choose the developer name and the developer email address with care:
   Google Play shows both. It also shows a personal account's legal name and
   country, and its full address if the app ever takes money
   ([Google's list](https://support.google.com/googleplay/android-developer/answer/13628312)).
   The trader question matters too: from 1 March 2027 Google shows a personal
   trader's address and phone number to everyone
   ([Google's page](https://support.google.com/googleplay/android-developer/answer/17594752)).
3. On a real Android phone with Android 10 or later that is not rooted,
   install the Play Console app, sign in as the account's owner and confirm
   the phone. An emulator does not do. Until this is done the app cannot be
   made available on Google Play
   ([Google's page](https://support.google.com/googleplay/android-developer/answer/14316361)).

A personal account created after 13 November 2023 must also run a closed test
before the app can go to production.
[Before production](#before-production-the-closed-test) says how. Internal
testing needs none of it, so it can start at once.

### 2. Make the upload key

On your own Mac, outside the repository:

```bash
mkdir -p ~/stride-android-keys && chmod 700 ~/stride-android-keys
keytool -genkeypair -keystore ~/stride-android-keys/upload.jks -storetype PKCS12 \
  -alias upload -keyalg RSA -keysize 4096 -validity 10000
```

`keytool` asks for a password without showing it, then for a name, which only
Google Play sees. A PKCS12 keystore has one password for the store and the
key. Keep the file and the password in a password manager, with a second copy
somewhere this Mac cannot take with it.

### 3. Create the app and upload the first bundle by hand

Google Play's API cannot create an app, and it does not know the package until
a first bundle has been uploaded in the Play Console. So a person builds and
uploads that one.

1. In the Play Console, choose **Create app**: the name "Stride: Kanban for AI
   Agents", as in the App Store, the package `com.stridelikeaboss.app` if it
   asks, English (Canada), an app, free. The package can never change.
2. Register the release build's own Firebase project, production's, if it has
   no Android app yet: in the [Firebase console](https://console.firebase.google.com)
   add an Android app with the package `com.stridelikeaboss.app`. Project
   settings then shows the project id, the app id, the API key and the project
   number, which is the sender id. These four ship inside every copy of the
   app. Add no `google-services.json` to the repository.
3. Build the bundle from an up-to-date `main`, at the top of the repository.
   The parentheses keep everything it sets out of your shell, and the password
   is typed at a prompt, never on a command line:

   ```bash
   (
     set -e
     export STRIDE_UPLOAD_STORE_FILE="$HOME/stride-android-keys/upload.jks"
     export STRIDE_UPLOAD_KEY_ALIAS=upload
     printf 'Keystore password: '
     read -rs STRIDE_UPLOAD_STORE_PASSWORD
     echo
     export STRIDE_UPLOAD_STORE_PASSWORD
     export STRIDE_UPLOAD_KEY_PASSWORD="$STRIDE_UPLOAD_STORE_PASSWORD"
     export STRIDE_FIREBASE_RELEASE_PROJECT_ID='<project id>'
     export STRIDE_FIREBASE_RELEASE_APP_ID='<app id>'
     export STRIDE_FIREBASE_RELEASE_API_KEY='<API key>'
     export STRIDE_FIREBASE_RELEASE_SENDER_ID='<project number>'
     cd mobile/android
     ./gradlew :app:bundleRelease --no-daemon --no-configuration-cache
   )
   ```

   It needs JDK 17 and the Android SDK, as every build of the app does. The
   bundle is `mobile/android/app/build/outputs/bundle/release/app-release.aab`,
   which git ignores.
4. In the Play Console, open **Testing**, **Internal testing**, create a
   release and upload that file. Leave the app signing key as Google offers
   it, generated and held by Google. Save the release.
5. Add the people who may install it: an email list of up to 100 testers.

### 4. Make the service account

The workflow uploads as a service account, which can do only what you allow it.

1. In the [Google Cloud console](https://console.cloud.google.com), pick or
   create a project, and enable the **Google Play Android Developer API**.
2. Under **IAM and admin**, **Service accounts**, create one. It needs no role
   in the Cloud project.
3. Under its **Keys**, add a JSON key. The browser downloads the file once,
   under a name git does not ignore. Move it out of the downloads folder at
   once, to the folder the upload key is in and a name git ignores everywhere:

   ```bash
   mv <the downloaded file> ~/stride-android-keys/play-service-account.json
   chmod 600 ~/stride-android-keys/play-service-account.json
   ```

4. In the Play Console, under **Users and permissions**, invite the service
   account's email address. Give it access to the Stride app alone, with only
   the permissions to view app information and to release to testing tracks.
   Never give it the production permission.

### 5. Set up GitHub

1. In this repository's settings, create an environment named `google-play`.
   Limit it to the `main` branch and to tags that match `android-v*`, and add
   the people who release as its **required reviewers**. Each run then waits,
   before it can read a secret, until one of them approves it on the run's page.
2. Add the nine secrets of [the next section](#the-secrets) to the
   environment, not to the repository.
3. Add a tag ruleset for `android-v*` that restricts creations, updates and
   deletions, with only the people who release on its bypass list. Without the
   updates, anyone who can push could move an existing tag to another commit.
4. Delete `~/stride-android-keys/play-service-account.json` once its secret is
   set. A new one can always be made.

The workflow checks the tag and the commit, and those checks stop a mistake.
They cannot stop misuse, because whoever pushes a tag pushes the workflow file
with it, and whoever can push to `main` can change the file a manual run uses.
The required reviewers control who can use the secrets, for a tag and for a
manual run alike. Before you approve a run, look at what its commit changed in
`.github/workflows/`, `mobile/android/build-logic/` and
`mobile/android/scripts/`. The tag ruleset keeps everyone else from starting a
release with a tag.

### 6. Set up the server

These go on the production app, with `fly secrets set`. They make links open
the app, and pushes reach it.

| Variable | Value |
|---|---|
| `STRIDE_ANDROID_PACKAGE` | `com.stridelikeaboss.app` |
| `STRIDE_ANDROID_CERT_FINGERPRINTS` | The app signing certificate's SHA-256 fingerprint |
| `FCM_PROJECT_ID` | The Firebase project id the release build uses |
| `FCM_SERVICE_ACCOUNT_JSON` | The JSON key of a service account in that project that may send messages |
| `PLAY_INTEGRITY_SERVICE_ACCOUNT_JSON` | The JSON key of the service account that checks devices. Set it in [step 7](#7-turn-on-play-integrity); without it that check is off |

**Where the fingerprint is.** After the first bundle is uploaded, the Play
Console shows it under **Protected with Play**, **Play Store protection**,
**Manage Play app signing**, in the section **App signing key**. Take the
SHA-256 there, not the upload key's. A new app has three app signing keys: a
classical and a post-quantum one for Android 17 and later, and a classical one
for older versions. Set the fingerprint of each, with a comma between them. Set
the first two variables together: with only one of them the server does not
start.
[Universal Links and App Links](universal-links.md#environment-variables) has
the format, and [Push Notifications](push-notifications.md) the two `FCM_`
variables.

**The Firebase key.** Move the downloaded file to the folder of the other keys
at once, and set the secret from the file, so that the key itself is never
typed or kept in your shell's history. The command sets both `FCM_` variables:
with only one of them the server does not start. Delete the file when the
secrets are set:

```bash
mv ~/Downloads/<the downloaded file>.json ~/stride-android-keys/firebase-service-account.json
chmod 600 ~/stride-android-keys/firebase-service-account.json
fly secrets set -a <the production app> \
  FCM_PROJECT_ID="$(jq -er .project_id ~/stride-android-keys/firebase-service-account.json)" \
  FCM_SERVICE_ACCOUNT_JSON="$(cat ~/stride-android-keys/firebase-service-account.json)"
rm ~/stride-android-keys/firebase-service-account.json
```

Without the fingerprint the installed app cannot take the sign-in callback, so
set it before anyone tests signing in.

### 7. Turn on Play Integrity

From version 1.1, an Android device can prove that it runs the real Stride app,
with Google's Play Integrity
([the device routes](api/me_devices.md#check-a-device)). The server asks Google,
and needs a service account for it. Until you do these steps the check is off,
the app is told so, and signing in and approving work as before.

1. Finish [step 6](#6-set-up-the-server) first. The check compares the app with
   `STRIDE_ANDROID_PACKAGE` and `STRIDE_ANDROID_CERT_FINGERPRINTS`, and the
   server does not start with a service account and without those two.
2. In the Play Console, open the app, then **Protected with Play**, **Play
   Integrity API**, **Get started**, and choose **Link Cloud project**. Pick a
   Google Cloud project of yours. Google then turns the API on in that project.
   Leave the response encryption managed by Google.
3. In the [Google Cloud console](https://console.cloud.google.com), open **that
   same project**. Under **IAM and admin**, **Service accounts**, create an
   account only for this, such as `stride-play-integrity`. Give it **no role**:
   Google's setup steps ask for none, and the server asks only for the right to
   use Play Integrity. Do not reuse the account that uploads releases or the one
   that sends pushes.
4. Under its **Keys**, add a JSON key. Move the downloaded file at once, set the
   secret from it, and delete it:

   ```bash
   mv ~/Downloads/<the downloaded file>.json ~/stride-android-keys/play-integrity-service-account.json
   chmod 600 ~/stride-android-keys/play-integrity-service-account.json
   fly secrets set -a <the production app> \
     PLAY_INTEGRITY_SERVICE_ACCOUNT_JSON="$(cat ~/stride-android-keys/play-integrity-service-account.json)"
   rm ~/stride-android-keys/play-integrity-service-account.json
   ```

To turn the check off again, run `fly secrets unset` with that name. Devices
that passed keep their check.

**What the log says.** A device that is refused writes
`Play Integrity refused:` and the reason, such as `app`, `certificate` or
`device`. When Google gives no answer about a device, the line is
`Play Integrity unavailable:` and one of these:

| Reason | What to do |
|---|---|
| `decode_status_401`, `decode_status_403`, `decode_status_404` | Most likely this setup: check that the account is in the project the Play Console links, and that the API is on there |
| `decode_status_429` | The day's quota is used up. See below |
| `access_token`, `access_token_status_400`, `access_token_status_401` | The account's key is damaged, deleted or turned off: make a new one |
| `unreachable`, `unreadable`, any status from 500 | Google has an outage. Nothing to do |

**The quota.** Google decodes 10,000 tokens a day for one app unless you ask for
more in the Play Console. A device uses one for each sign-in, and one person's
devices can use at most 20 a day together. Past the quota no device can be
checked until the next day, and everything else goes on.

**Not confirmed yet.** Google's pages do not say which status an account without
the right setup gets, or whether an app installed from the internal or closed
testing track counts as known to Google Play. Look at the log after the first
check from a testing track. `Play Integrity refused: app` there means that it
does not.

## The secrets

The release reads nine secrets, all from the `google-play` environment. None
is in the repository, and no password or key is ever written to a log.

| Secret | What it holds |
|---|---|
| `STRIDE_UPLOAD_KEYSTORE_BASE64` | The upload keystore in base64. |
| `STRIDE_UPLOAD_STORE_PASSWORD` | The keystore's password. |
| `STRIDE_UPLOAD_KEY_ALIAS` | The key's alias, `upload` if made as above. |
| `STRIDE_UPLOAD_KEY_PASSWORD` | The key's password: for a PKCS12 keystore, the same as the keystore's. |
| `STRIDE_PLAY_CREDENTIALS_JSON` | The service account's JSON key, the whole file. |
| `STRIDE_FIREBASE_RELEASE_PROJECT_ID` | The production Firebase project's id. |
| `STRIDE_FIREBASE_RELEASE_APP_ID` | Its Android app's id. |
| `STRIDE_FIREBASE_RELEASE_API_KEY` | Its Android app's API key. |
| `STRIDE_FIREBASE_RELEASE_SENDER_ID` | Its project number. |

The `gh` command line sets each without showing it. The first two read a file,
and the rest ask at a prompt:

```bash
base64 -i ~/stride-android-keys/upload.jks | gh secret set STRIDE_UPLOAD_KEYSTORE_BASE64 --env google-play
gh secret set STRIDE_PLAY_CREDENTIALS_JSON --env google-play < ~/stride-android-keys/play-service-account.json
gh secret set STRIDE_UPLOAD_STORE_PASSWORD --env google-play
```

How each one is handled:

- The step that checks them is told only whether each is set, never its value.
- The keystore and the service account's key are written outside the checkout,
  where only the runner's user can read them, and removed when the job ends,
  whether it passed or failed. The build is told where the files are.
- The passwords, the alias and the Firebase values reach the build through its
  environment. The workflow puts no secret on a command line, and no Gradle
  message holds a password or a key. A signing failure can name the key's
  alias, which GitHub masks in the log.
- The build runs without Gradle's configuration cache, which would write the
  environment it read to disk, and the job keeps no cache and no artifact.
- The job runs on a runner GitHub hosts and discards when the job ends. That
  is what removes the signed bundle and Gradle's own files. Never move the
  release to a runner that outlives the job.

`android.yml` reads no secret, so it tests a pull request from a fork. Never
add one to it.

## Cut a release

1. Set `versionName` in `mobile/android/app/build.gradle.kts` if this is a new
   version. Leave `versionCode` alone.
2. Run the full suite with the accessibility checks before a release: with
   both emulators running, run `./audit.sh --all` in `mobile/android`
   ([Android Accessibility](android-accessibility.md)).
3. Merge to `main`, and wait for `android.yml` to pass on that commit.
4. For the first release, or after a change to the signing, rehearse it: start
   the workflow by hand on `main`, or run
   `gh workflow run android-release.yml --ref main`, and approve the run.
5. Tag that commit and push the tag:

   ```bash
   git tag android-v1.0.0-beta.1
   git push origin android-v1.0.0-beta.1
   ```

   The run waits for a required reviewer. Approve it on its page.
6. In the Play Console, open the draft under **Internal testing**, review it
   and roll it out. The upload is always a draft, because Google Play accepts
   nothing else from an app it has not reviewed yet.
7. Install it from the testers' link on a real phone. Sign in, approve a
   review, and get a push. This is the first time the minified build meets the
   real server, so check that Now changes by itself when a task moves.
8. Add the run to [Release run history](#release-run-history).

Once Google has reviewed the app, `releaseStatus` in `StrideRelease.kt` can
become `COMPLETED`, which rolls each upload out to the internal testers by
itself. The person making that change records the file's new digest in
`test/kanban/android_release_test.exs`.

## Before production: the closed test

A personal account created after 13 November 2023 cannot publish to production
until it has run a closed test
([Google's page](https://support.google.com/googleplay/android-developer/answer/14151465)):

1. Finish the app's setup in the Play Console: the store listing, the privacy
   policy, the Data safety form, the content rating and the target audience.
   Closed testing needs them, and internal testing does not.
   The privacy policy is `https://www.stridelikeaboss.com/privacy`, and the
   account deletion link the Data safety form asks for is
   `https://www.stridelikeaboss.com/privacy#privacy-account-deletion`. Both
   read without signing in, and the app's Settings leads to the policy and to
   Delete account.
2. Promote a build from internal testing to a **closed testing** track.
3. Have at least 12 testers opted in for 14 days in a row. A tester who opts
   out and in again starts over, so invite more than 12.
4. On the Dashboard, choose **Apply for production** and answer the questions
   about the test and the app. Google usually answers within seven days.

Internal testing does not count towards the 12 testers or the 14 days. Start
the closed test early, since nothing shortens it.

## If the upload key is lost

A lost or leaked upload key loses no app and no user: Google holds the key that
signs what people install. Replace the upload key:

1. Make a new keystore as in [Make the upload key](#2-make-the-upload-key),
   under another file name.
2. Export its certificate, which is not secret:

   ```bash
   keytool -export -rfc -keystore ~/stride-android-keys/upload-2.jks -alias upload \
     -file ~/stride-android-keys/upload_certificate.pem
   ```

3. In the Play Console, as the account's owner, open **Manage Play app
   signing** and, under **Upload key certificate**, choose
   **Request upload key reset**. Upload the `.pem` file. Google says when the new key starts to
   work, and refuses bundles signed with it until then.
4. Set `STRIDE_UPLOAD_KEYSTORE_BASE64`, `STRIDE_UPLOAD_STORE_PASSWORD`,
   `STRIDE_UPLOAD_KEY_ALIAS` and `STRIDE_UPLOAD_KEY_PASSWORD` again.

`STRIDE_ANDROID_CERT_FINGERPRINTS` does not change, since the app signing key
did not. If the service account's key leaked instead, delete it in the Google
Cloud console, add a new one and set `STRIDE_PLAY_CREDENTIALS_JSON`.

## When a release fails

Read the failed step's last lines first. After a fix, a failed run can be run
again: it asks for the version code afresh.

| The run says | What it means and what to do |
|---|---|
| "A manual run rehearses the release" | The workflow was started by hand on another branch or on a tag. Start it on `main`. |
| "A release tag is android-v and a version" | The tag's name is misspelt. Delete it and push one such as `android-v1.0.0`. |
| "The tag is for version" | The tag and `versionName` differ. Tag the version the app has, or change `versionName`, merge and tag that commit. |
| "mobile/android/app/build.gradle.kts is missing" | The tagged commit is from before the Android app. Tag a later one. |
| "mobile/android/app/build.gradle.kts must set versionName once" | The version is not three numbers in quotes in `defaultConfig`, or a build type or a suffix changes it. Leave the one line. |
| "This commit is not on main" | Merge the commit first, then tag the commit on `main`. |
| "The secret" and a name, "is not set" | The `google-play` environment lacks that secret. A fork has none of them and stops here, as it should. |
| "The upload keystore is not base64" | Set `STRIDE_UPLOAD_KEYSTORE_BASE64` again from the file with `base64 -i`. |
| "The upload keystore does not open with its password" | `STRIDE_UPLOAD_STORE_PASSWORD` is not this keystore's, or the file was cut short. Set both again. |
| "The Google Play credentials are not a service account's JSON key" | `STRIDE_PLAY_CREDENTIALS_JSON` holds something else. Set it from the whole downloaded file. |
| "The release signing also needs" and names | A build by hand was given some of the signing variables. Set the ones it names. |
| "is set, but the release signing is not" | A build by hand was given the Play credentials alone. Unset them, or set the signing too. |
| "names no file" | A build by hand was pointed at a file that is not there. Check the path. |
| A message that starts `stride.firebase` or "Set all four of" | A Firebase value has the wrong shape or belongs to another project. [Android Push Registration](android-push-registration.md#the-firebase-project) has the rules. |
| "No key with alias" | `STRIDE_UPLOAD_KEY_ALIAS` is not in the keystore. `keytool -list` on the file shows its aliases. |
| "Failed to read key", then "Get Key failed" | `STRIDE_UPLOAD_KEY_PASSWORD` is wrong. For a PKCS12 keystore it is the keystore's password. |
| Nothing: the run is waiting | It needs a required reviewer's approval on its page. |
| "Package not found" | The app has no bundle in the Play Console yet. [Upload the first by hand](#3-create-the-app-and-upload-the-first-bundle-by-hand). |
| "The caller does not have permission" | The service account is not invited in the Play Console, or lacks the permission to release to testing tracks. A new invitation can take a day to work. The Google Play Android Developer API must also be enabled in the service account's own Cloud project. |
| "Version code" and a number, "has already been used" | A bundle with that code was uploaded and is on no track, so `AUTO` does not see it, such as one from a discarded draft. Set `versionCode` in `app/build.gradle.kts` to the next number, merge and tag again. |
| "signed with the wrong key" | The bundle was signed with another key than the upload key Google knows. Set the keystore again, or [reset the key](#if-the-upload-key-is-lost). |
| "Only releases with status draft may be created on draft app" | `releaseStatus` was changed from `DRAFT` before Google reviewed the app. Change it back. |
| `minifyReleaseWithR8` failed | A library needs a rule. `app/build/outputs/mapping/release/missing_rules.txt` suggests it; add it to [proguard-rules.pro](../mobile/android/app/proguard-rules.pro) with its reason. |

A release that uploads and then crashes only when minified has usually lost a
class R8 thought unused. Build it as in
[the first bundle](#3-create-the-app-and-upload-the-first-bundle-by-hand) with
`:app:assembleRelease`, install it and read Logcat.

## What the tests cover

- `test/kanban/android_release_test.exs` reads the workflow: what starts it,
  its environment, the order of its steps, which step gets which secret, and
  that nothing prints or keeps one. It also holds the version code to `AUTO`,
  R8 to on with its two rules, and the failure table to every message the
  workflow, its scripts and `StrideRelease.kt` stop with. The code of the
  workflow and of `StrideRelease.kt` is pinned by a digest, so any change to
  either fails until someone has read it against [the secrets](#the-secrets)
  and recorded the new one.
- `test/kanban/android_release_scripts_test.exs` runs the two scripts and the
  step that writes the key files, with made-up values.
- `ReleaseSerializersTest` in `mobile/android/core/network` checks that
  kotlinx.serialization still ships the R8 rules that keep a serializer, and
  that each generated model carries the mark they look for.
- `ReleaseConfigTest` and `ReleaseManifestTest` in `mobile/android/app` read
  the merged release manifest, in every Android CI run.

No test can reach Google Play. The upload itself, the draft and the version
code Google Play answers with are first seen in a real run.

On 28 December 2026 a minified release build signed with a throwaway key
opened on Sign in on a phone and a tablet emulator. A debug build minified the
same way signed in with the stub and showed Now, Review, Boards and Agents
from the shared fixtures. No minified build has met the real server.

## Release run history

Record each run here, with what failed and what was changed.

| Run | Tag | Result |
|---|---|---|
| None yet | | |

## What is not done yet

- Everything in [Set up once](#set-up-once): the account, the upload key, the
  Play Console app, the service account, the environment, its secrets, the tag
  ruleset, the server's variables and Play Integrity. No check has been made
  with a real token yet: version 1.0 of the app sends none.
- The store listing, with its screenshots and a 512 by 512 pixel icon, which
  can be drawn from `priv/static/images/apple-touch-icon.svg`, and the Data
  safety form. Closed testing needs both.
- The closed test and the application for production.
