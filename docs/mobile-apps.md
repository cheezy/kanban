# The Stride Mobile Apps

> **In the App Store.** The Stride app for iPhone and iPad is in the App
> Store as version 1.0.0, released in December 2026, and every plan can use
> it. The Android app is still to come and is not on Google Play. This guide
> describes the iPhone and iPad app. From version 1.1 it needs iOS or iPadOS
> 17.4, which every device that runs version 1.0 can install.

The Stride apps are for the people who own, work on and review boards: they
let you act on what your agents are waiting for from your phone or tablet.
They are not for agents. Agents keep using the API with their API token, and
the apps never use one. The design behind the apps is in
[Native Mobile Apps, Phase 1](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md).

## What the apps do

The app has four tabs, **Now**, **Review**, **Boards** and **Agents**. On a
phone they sit in a tab bar. In a wide window, as on an iPad used full screen,
they are the rows of a sidebar; a narrow iPad window, such as Slide Over or a
narrow split view, keeps the tab bar.

- **Now** lists the decisions waiting on you, ordered by how much each one
  holds up: reviews, tasks an agent released, claims that expired, goals whose
  `after_goal` hook failed, and Ready columns that are empty while an agent is
  idle. Its tab shows how many are waiting.
- **Review** shows a task's review verdicts first, then the acceptance
  criteria, the security review, the behaviour matrix and the changed files,
  with the flagged ones first. You approve or request changes from there.
- **Boards** shows each board's column counts and idle agents, and lets you
  move several Backlog tasks to Ready in one step.
- **Agents** shows what each agent is doing and how its goals are moving. The
  agents that need someone come first. In front of the task's title is the
  agent's state, in your device's language: the step it is in, as in
  *Implementing · Add the member table*, *Needs your permission* or *Has a
  question for you* when your own agent waits for you, *after_doing failed*, or
  *Silent*. An agent on an older plugin that does not report live has the plain
  title. With several tasks in Doing the row shows the most urgent one and
  *+2 more*. An agent with none shows the task that waits for a review,
  *Between tasks*, or how many tasks it finished today. While the tab is open
  it follows the agents by itself. From version 1.1 on an iPhone or iPad the
  state is a signal light beside the agent's name instead: **Active**,
  **Quiet**, **Silent**, **Failed** or **Waiting for you**, as on the web. An
  agent that stops sending signals turns Quiet and then Silent by itself. An
  agent that does not report live keeps a pill such as **Doing** or **Stuck**,
  and its row says **No live reporting**. Under its name stands every task it
  holds, each with the step it is in and for how long, such as *Implementing ·
  8 min*, or the name of a hook that failed. Tap a task to open it. An agent
  that runs something between two tasks has a row of its own, **Between
  tasks**, and counts as busy. An idle agent not seen in 24 hours stands under
  one line at the end of the list, *Show 3 not seen in 24 hours*, which opens
  and closes a list of those agents.
- **New task** adds a work task or a defect to a board's Backlog. It sits in
  the top corner of Now with the tab bar, and above the sidebar in a wide
  window.
- **Targets and Goals**, on the Agents tab, show whether your delivery targets
  are on track and how each goal's tasks are moving.
- **The Home Screen widget** shows how many decisions wait on you, and in its
  medium size the first three of them. It never shows a task's title
  ([iOS Widget](ios-widget.md)).

What you have opened stays readable when you lose your connection, marked as a
saved copy, and is wiped when you sign out ([iOS Cache](ios-cache.md)).

You never approve anything straight from a notification: a tap on it opens
the app on the decision. On an iPhone or iPad you can answer a review's
notification with **Request changes**: type what needs to change and send it
without opening the app, once the phone is unlocked. If it could not be sent, a
notification says why and, where the text can still be used, opens Request
changes with it filled in. The app does not create accounts, so you sign up on
the web first. Six kinds of Stride link open the app instead of the browser
once it is installed
([which links open the app](universal-links.md#which-links-open-the-app)).

## Signing in

**Sign in** in the app opens a secure browser window on Stride's own
sign-in page, so the app never sees your password. The window shares Safari's
sign-ins, and your Organization's single sign-on and two-factor rules apply
exactly as they do on the web. On an iPhone or iPad, set a passcode first: the
app keeps a key for your approvals that needs one.

After you sign in, Stride shows a confirmation that names the device and the
email you are signed in as, with **Allow** and **Cancel**. Choose **Allow** only
if you just started signing in from the Stride app on that device. If the page
says "This sign-in request isn't valid", go back to the app and start signing
in again.

A device stays signed in while you use it. One you have not used for 30 days
will ask you to sign in again, and every device signs in again at least every
90 days. Developers can read the whole flow in
[Device sign-in: the OAuth flow](api/oauth.md).

## Notifications and quiet hours

The app sends push notifications for the events you choose, once you allow
them when it asks after your first sign-in. If you chose **Not now** then, tap
**Turn on notifications** in the iPhone or iPad app's Settings:

- **Decisions only**, the default, pushes when a review is requested, a task is
  released, a claim expires or a goal's hook fails.
- **Every event** adds a review being recorded, a goal being completed, a
  target's status changing, being mentioned and an agent you follow having
  waited two minutes for its user. In the iPhone and iPad app from version 1.1,
  and on the web, it also adds an agent you follow failing a hook or going
  **Silent**.

Each of them can also be switched on or off on its own, in the Push
column of your notification preferences on the web, and in the app's
Settings, which your avatar opens, or the last row of the sidebar in a wide
window ([iOS Settings](ios-settings.md)).

The last two, **Hook failed** and **Agent silent** in the iPhone and iPad app's
Settings, start off for everyone, a person who chose **Every event** before they
were added included. That person sees **Custom** until both are on. The Android
app and version 1.0 on an iPhone have no switch for them, and nothing you choose
there changes them: turn them on or off in that column on the web. If they are
on, they still push after you choose **Decisions only** there.

A tap on a waiting agent's push opens the Agents tab, and so does a tap on
either of those two in the iPhone and iPad app from version 1.1. If you chose
**Every event** before the waiting agent's push was added, it is off until you
turn it on.

A push shows only the kind of event, the task's identifier and title, the name
of the hook that failed, a target's name and date, and counts. It never shows review notes, hook output,
code, comment text or who acted. Your Organization can also hide task titles
from pushes, so they read, for example, "W2701 is ready for review"
([the settings page](organization-security-policies.md#the-settings-page)).

**Quiet hours** are off until you turn them on. Then they run from 22:00 to
07:00 unless you choose other times. They follow the time zone in your push
settings, which is set from your first device and does not move when you
travel. A decision push due during quiet hours is held, not sent later, and
if decisions are still waiting when quiet hours end, one summary push tells you
how many. An update push, such as a review being recorded or a mention, waits
and is sent once quiet hours are over
([quiet hours](push-notifications.md#quiet-hours)).

## Reviewing on a phone

A review shows what the reviewer found before the code: the summary, the
verdicts, the acceptance criteria, the security review, the behaviour matrix,
and the changed files with the flagged ones first. Opening a file shows its
diff with the reviewer's notes on the lines they are about. You only see
reviews on boards you can change.

Approving needs Face ID, a fingerprint or your device passcode. The device
signs the approval with a key it keeps for that, and Stride checks the
signature, so an approval needs that device's key as well as your sign-in. A
retried approval or change request, such as one sent again on a poor
connection, is only recorded once.

### The size limit

A phone can approve a change of up to 10 files and 500 changed lines. A larger
change, or one whose size Stride cannot tell, is a large change: the app asks
you to approve it on a tablet or on the web. You can still request changes
on the phone, whatever the size, and a tablet can approve any change. Stride
decides this on the server, not in the app
([size and approvable_here](api/me_reviews.md#size-and-approvable_here)).

These are the limits where an Organization has set none. An Organization can
set its own for its boards, for phones and for tablets, down to not letting one
of them approve at all. It can also let phones approve larger changes, which
counts only on a phone whose app has proved that it is the real Stride app. An
org-admin sets the limits on the Organization's security page
([Approval limits](organization-security-policies.md#approval-limits)). A board
that belongs to no Organization keeps the limits above.

Every approval and change request, on the web or in the app, is written to your
Organization's audit log as **Review approved** or **Review changes
requested**, with where it was made and the size of the change, never the notes
or the title.

## The status screens

The status screens are on the Agents tab, beside the agents.

- **Targets** lists every delivery target you can see, with its status (on
  track, at risk, missed or complete), its target date, its estimated
  completion, its task counts and whether you own it. The status is the web's,
  worked out in your phone's time zone.
- **A target** shows its goals and, when it is at risk, why: an estimate
  that slipped past the target date, or goals whose agents are stuck or dormant.
- **A goal** shows its tasks grouped by column, with the agent on each and
  how long it has been in its column.
- **Goals** lists every goal on your boards, filtered to open, done or no
  target, with how many of its reviews are waiting on you and whether its hook
  failed.

### Why only a target's owner opens it

A target opens for the same people in the app as on the web: its owner and,
read only, anyone who can reach the board of every one of its goals, archived
goals included. A colleague who opens your target sees its goals and its risk,
but none of the owner's actions: editing, archiving and assigning goals stay
with the owner, on the web. If even one of a target's goals is on a board you
cannot reach, the target answers "not found", which does not even say that it
exists, and you reach the goals you can see through the Goals list instead
([who may open a target](api/me_targets.md#owner-only)). The Targets list says
which rows open for you; an app version from before this change still opens
only the targets you own.

## Devices and revoking

Each phone or tablet you sign in is a device, named on the confirmation page.
You see the device you are using in the app's Settings, and all your devices
on the web in the Devices section of your account settings, which says so
when you have none.
Revoke a device there if you lose it or stop using it. Signing out in the app
revokes that device too.

Your Organization's admins can see and revoke a member's devices from the
member's **Devices** button on the Organization page. Revoking a device signs
it out at once and closes its live connection. Each revocation is written to the
audit log as **Device revoked**, with whether you signed out, you or an admin
revoked it, or Stride revoked it because a token was used twice
([what a revocation records](api/me_devices.md#what-a-revocation-records)).

## The Organization plan

The apps are part of the Organization plan
([plans](organizations.md#plans)). Anyone with a Stride account can sign in.
Without the plan, the app shows what it does, that it is part of the
Organization plan, and a link to the pricing page. Stride checks the plan on
every request, and a board outside your Organization never appears in the app.
You can always see your devices and sign out, with or without the plan.

Where plans are not enforced, as on a self-hosted Stride, everything in the app
is unlocked.

## For operators and developers

- [The person API: /api/me](api/me.md) and
  [Device sign-in: the OAuth flow](api/oauth.md) describe what the apps call.
- [iOS Sign-in](ios-sign-in.md) covers how the iOS app signs a device in.
- [iOS Approval Signer](ios-approval-signer.md) covers how the iOS app signs an approval.
- [iOS App Shell](ios-app-shell.md) covers the iOS app's tabs, corner buttons and Now badge.
- [iOS Cache](ios-cache.md) covers what the iOS app keeps for reading offline and when it is wiped.
- [iOS Widget](ios-widget.md) covers the iOS Home Screen widget and what it reads.
- [iOS Settings](ios-settings.md) covers the iOS app's Settings sheet and how it
  saves a change.
- [iOS Push Registration](ios-push-registration.md) covers how the iOS app asks
  to send notifications and registers the device for them.
- [iOS Live Channel](ios-live-channel.md) covers how the iOS app gets live
  updates.
- [iOS Mix Tasks](ios-mix-tasks.md) covers building, testing and starting the
  iOS app from the repository.
- [iOS Release](ios-release.md) covers how the iOS app is signed and uploaded
  to TestFlight.
- [Android Release](android-release.md) covers how the Android app is signed and
  uploaded to Google Play.
- [Push Notifications](push-notifications.md) covers the push senders and the
  settings that turn each platform on.
- [Universal Links and App Links](universal-links.md) covers the files that
  let Stride links open the app.
- [The mobile app preview](feature-flags.md#the-mobile-app-preview) is the
  feature flag that hid the web's app controls until the iOS app shipped, and
  how it was removed.
