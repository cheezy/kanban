# Push Notifications

This document is for operators and developers. It covers how Stride sends
native push notifications to the iOS and Android apps, the environment
variables that turn each platform on, and how the senders are kept away from
Apple and Google in development and tests. The design behind it is in
[Native Mobile Apps, Phase 1](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md),
sections 7.8 and 15.2.

This page covers the senders, the message that carries a followed goal's
progress, the push worker that decides which notifications push, and quiet hours
with the summary push that follows them.
Each person's settings are described in
[GET and PUT /api/me/notification_settings](api/me_notification_settings.md).

The web controls for those settings, the **Push** switches, the push mode and
quiet hours on `/users/notifications`, show for everyone. Until the app
shipped they were behind the `:mobile_app_preview` feature flag, which W2913
removed ([The mobile app preview](feature-flags.md#the-mobile-app-preview)).

## The senders

Stride sends one message to one device through the `Kanban.Push.Adapter`
behaviour. It has two callbacks: `send(device, payload)` for a push, and
`send_progress(follower, payload)` for the progress of a goal the device follows
([A goal's progress](#a-goals-progress)). There is one adapter per platform, and
both use the [Pigeon](https://hex.pm/packages/pigeon) library:

| Platform | Adapter | Service | Auth |
|---|---|---|---|
| iOS, iPadOS | `Kanban.Push.APNs` | Apple Push Notification service | Token-based, with a `.p8` auth key |
| Android | `Kanban.Push.FCM` | Firebase Cloud Messaging HTTP v1 | A Google service account |

`Kanban.Push.send/2` and `Kanban.Push.send_progress/2` look at the device's
platform and call the adapter configured for it under
`config :kanban, Kanban.Push, adapters:`. A push's payload is a
`Kanban.Push.Payload`: a collapse id, an optional title, body and badge, and
string data for the app.

A push's collapse id is the decision id for a decision event, such as
`review:task:4812`, or `event_type:subject_id` for an update, such as
`goal_completed:977`. APNs sends it as the `apns-collapse-id` header. FCM sends
it as the `collapse_key` and as `collapse_id` in the data, which the Android app
uses as its notification tag. A newer push then replaces an older one for the
same subject. A payload with no title and no body is a silent push: APNs gets
`content-available`, and FCM gets a message with no `title` and no `body` in its
data. A silent APNs push never carries the badge, because Apple allows only
`content-available` in a background push. On a visible APNs push the badge is
any whole number, and `0` clears the count on the app icon.

### The Android message

Every Android push is a data-only FCM message, and the app builds the
notification itself (decided on 2026-12-22). The message has no `notification`
block, neither at the top nor under `android`. Android shows a message with such
a block by itself while the app is in the background and never calls the app's
`onMessageReceived`, so the app's channel for the event, its count and its
private lock-screen version would not apply. A goal's progress is data-only too,
with keys of its own, which [A goal's progress](#a-goals-progress) lists; the
rest of this section is about pushes.

The app draws each one in core:push's `PushNotifier`
([Android Push Registration](android-push-registration.md#a-push-that-arrives)).

The text the app shows travels in the data. Every value is a string, as FCM
requires, and a key with nothing to say is left out:

| Data key | Value |
|---|---|
| `kind` | The event type, such as `review_requested`, or `quiet_hours_summary` |
| `route` | Where a tap opens |
| `notification_id`, `board_id`, `task_id`, `decision_id`, `target_id`, `comment_id` | The ids the route needs |
| `review_requested_at` | Only in a `review_requested` push: the submission its notification was made for, such as `2026-11-18T09:30:00Z` |
| `collapse_id` | The collapse id, which the app uses as its notification tag |
| `title`, `body` | The text the server built for the push, in the device's locale and with hide titles already applied |
| `count` | The person's decisions count, whenever the payload has a badge. `"0"` means nothing waits, and the notification has no number |

- **The submission of a review.** `review_requested_at` is stored on the
  notification when it is made, so a push that goes out late names the version it
  was about. Each submission makes its own notification, even one a second after
  the last. An app sends it back unchanged to
  `POST /api/me/reviews/:task_id/request_changes`, which answers `409` with
  `resubmitted` when the task was submitted again meanwhile. The value gives no
  right by itself: the endpoint still checks who may decide. A notification made
  before the time was stored sends no such key, so an app opens the review
  instead. The quiet-hours summary never has it, and opens Now. An iPhone push
  carries the same key and value.
- **Silent or visible.** A message with neither `title` nor `body` is silent: the
  app shows nothing for it. It still carries `count` when the payload has a
  badge, since Apple's rule for background pushes does not apply here.
- **The payload's own fields win.** `title`, `body` and `count` come only from
  the payload's title, body and badge. A key of the same name in the payload's
  extra data is dropped, so it can never show text that hide titles left out.
- **Priority.** A visible message is sent with the Android priority `high`,
  because FCM sends a data message at normal priority unless told otherwise, and
  a normal one can wait until a sleeping device wakes. A silent message stays at
  normal priority. FCM can lower an app install's `high` messages to normal when
  its last 7 days of them led to no visible notification, so expect that on a
  device whose person muted most channels.
- **Channels.** The server names no channel. The app picks one from `kind`.

### A goal's progress

A device can follow a goal and show its progress outside the app
([Follow a goal's progress](api/me_goals.md#follow-a-goals-progress)): an iPhone
in a Live Activity, an Android device in one notification that updates in place.
`Kanban.Push.send_progress/2` sends one message about it to one follower, and
`Kanban.Push.GoalProgressWorker` decides [when](#when-progress-is-sent).

The message is a `Kanban.Push.ProgressPayload`. `update/3` builds one for a goal
that goes on, and `finish/3` the last one of a follow. An iPhone gets the values
as numbers, text and booleans, Android gets every one as a string:

| Key | Value |
|---|---|
| `goal_id` | The goal's id |
| `identifier` | The goal's identifier, such as `G679`, or `#` and its id when it has none |
| `title` | The goal's title. Left out when the Organization hides titles |
| `total` | The goal's tasks, counted as on the app's Goals list |
| `completed`, `doing`, `review`, `blocked` | How many of them are done, in progress, in review and blocked |
| `finished` | Whether the goal is finished. It is `false` for a goal with no tasks, so `0` of `0` never reads as done, and for an open goal whose follow ends for another reason |
| `at` | When the counts were read, in whole seconds since 1970 (UNIX time) |
| `kind` | Android only: always `goal_progress` |
| `event` | `update` or `end`. For an iPhone it is beside the state, not in it |
| `collapse_id` | Android only: `goal_progress:<goal id>`, for the notification's tag |

- **What it may carry.** The message passes through Apple and Google, so it holds
  the counts, the ids and the goal's title only, never a task's title or a note.
- **Hidden titles.** The setting is applied when the message is built, so build it
  right before it is sent. The caller has to say whether titles are hidden, and
  leaving that out raises an error instead of sending the title.
- **A long title.** The title and the identifier are made safe and capped as in
  [What a push shows](#the-push-worker), and a title that was cut ends with `…`.
  The longest title a goal can have stays well under the 4 KB both services
  accept.
- **Reading `at` in Swift.** ActivityKit decodes the state with the default JSON
  settings, which read a `Date` as seconds since 2001. Declare `at` as an `Int`
  and make the date from it with `Date(timeIntervalSince1970:)`.

**On Android** the message goes to the device's push token, data-only. The
collapse id is also the `collapse_key`, so FCM keeps only the newest message
about a goal for a device that is offline. FCM keeps at most four collapse keys
for one device, and pushes use them too, so once messages with more than four
different ones wait for a device, it can miss a goal's last message or a push.
FCM drops a message after 12 hours (`ttl`). An update has normal priority, so it
can wait until a sleeping device wakes, and the end has the priority `high`. An
app that does not know `goal_progress` must not show it as a push, since it can
have a `title`.

**A dead token.** `:unregistered` names the token the message was sent to. For
Android that is the device's own push token. For an iPhone it is the activity's:
end that follow, and never clear the device's push token for it. Apple says a Live
Activity's token is dead in four ways, and all four are `:unregistered` here:
`410 Unregistered`, `410 ExpiredToken`, `400 BadDeviceToken` (also the answer for a
sandbox token sent to production) and `400 DeviceTokenNotForTopic`. A wrong
`APNS_TOPIC` gives the last one for every activity, so look at that variable when
all of them end at once. Every other answer means what it means for a push.

### When progress is sent

A follow's first message goes out within 30 seconds after it starts. After that a
change of the goal's tasks sends one, when it changes a count: a task that is
added, removed, moved, finished, reopened, archived, deleted, blocked or
unblocked, by a person or an agent, one at a time or many at once. A task that
moves to another goal updates both goals.

- **In the request.** Every change goes through `Kanban.Push.GoalProgressQueue`:
  `tasks_changed/1`, which `Kanban.Tasks.Broadcaster` calls for every change it
  hears of, `goals_changed/1`, or `column_changed/1` for a renamed column. They
  look up which of the goals are followed and queue one job for each. Nothing is
  counted there, and a goal nobody follows queues nothing. Code that changes tasks
  without the broadcaster has to call one of them.
- **Joined changes.** One device gets at most one message about a goal every
  30 seconds. The first change sets a time 25 seconds ahead, or 30 seconds after
  the last message if that is later, and every change until then is part of it. The
  counts are read when the message is sent, so it always has the newest. Counts
  that are the same as in the last message are not sent. A change that arrives
  while a message is being sent gets a message of its own.
- **Checked again.** The device, the person's access to the board, both plans and
  the setting that hides titles are read right before each message. While a plan
  is locked nothing is sent, and the next change after it is unlocked is.
- **Slow down.** When Apple or Google asks to slow down, or is unavailable, the
  message waits 30 seconds, then twice as long each time and at most ten minutes,
  and is counted again. After eight waits, about 45 minutes, it is given up, and the
  next change of the goal is sent as usual. A message that got no answer may have
  arrived all the same, so the next one is sent even if its counts are those of the
  message before.

The last message of a follow does not wait for the 30 seconds:

| The follow ends because | Its last message |
|---|---|
| the goal is finished | The last counts. The iPhone keeps them for four hours |
| the goal is archived, or the follow is 12 hours old | The last counts, removed from the iPhone at once |
| the goal is deleted, or the person lost the board | Only that it is over: every count is `0`, there is no title, the identifier is `#` and the goal's id, and the iPhone removes it at once |
| the app stopped it, the device was signed out or revoked, its push token moved to another device, or Apple said the activity's token is dead | None |

When the person's plan, or the board's, is locked by the time the last message is sent,
it is the one of a lost board. The follow is over as soon as it ends, so no update
follows. The activity's token is kept until the last message is sent or given up on,
and then deleted.

A sweep runs every five minutes from the Oban crontab. It ends the follows that are
12 hours old and those of goals that went with their board, and closes a follow whose
last message could not be sent for two hours.

### The Live Activity message

A goal's progress goes to an iPhone as an ActivityKit push: to the Live
Activity's own token, through the APNs endpoint of the follow's own environment.
The device's push token and its `push_environment` are not used.

| Header or field | Value |
|---|---|
| `apns-push-type` | `liveactivity` |
| `apns-topic` | The app's bundle id with `.push-type.liveactivity` after it |
| `apns-priority` | `5` for an update, which does not count toward the activity's hourly budget, and `10` for the end, so it arrives at once |
| `apns-expiration` | 12 hours after `at`, as long as a follow lasts |
| `aps.timestamp` | The same time as `at` |
| `aps.event` | `update` or `end` |
| `aps.content-state` | The keys of [A goal's progress](#a-goals-progress), without `event` and the two that only Android gets |
| `aps.dismissal-date` | On an end only: when the activity leaves the lock screen. Four hours after `at` unless the caller gives another time, and at once for a time that has passed |

It has no alert, sound or badge, so an update changes the activity and alerts
nobody, and no `apns-collapse-id`.

### Results

| Result | Meaning |
|---|---|
| `:ok` | The service accepted the push |
| `:unregistered` | APNs answered `410 Unregistered` or FCM answered `UNREGISTERED`: the token is dead, and the caller clears the device's push token. For a Live Activity it is the activity's token that is dead, after any of the four answers in [A goal's progress](#a-goals-progress), and the device's push token is kept |
| `{:error, :not_configured}` | No credentials are set for this platform, so nothing was sent |
| `{:error, :no_push_token}` | The device has no push token, or an iPhone's follow has no activity token |
| `{:error, :no_push_environment}` | An iOS device has no `push_environment`, or an iPhone's follow no environment, so the APNs endpoint is unknown |
| `{:error, :unsupported_platform}` | No adapter is configured for the device's platform |
| `{:error, :rate_limited}` | APNs answered `429 TooManyRequests` or FCM answered `QUOTA_EXCEEDED` |
| `{:error, reason}` | Any other answer, as the atom Pigeon gives it, such as `:expired_provider_token`, `:bad_device_token` or `:timeout` |

Only the `:unregistered` result clears a token. For a push, a malformed token
(`:bad_device_token`) is reported as an error and the token is kept. A token with
anything but letters, digits, `-` and `_` gets that answer from
`Kanban.Push.APNs` itself and is never sent, because Pigeon would log it.

## The push worker

`Kanban.Push.PushWorker` is the third delivery channel beside in-app and
email (design sections 7.8, 9.4 and 10).

**Enqueueing.** `Kanban.Notifications.notify/3` enqueues one job per new
notification, in the same transaction that inserts the rows and enqueues the
emails, so a rolled-back notification never pushes and `notify/3` never
sends. A recipient gets a job only when all three hold:

- push is on for the event type: their saved switch, else the default (on
  for the four decision events, off for the seven updates; the other six
  event types never push);
- they have at least one device that is not revoked and has a push token;
- they have paid access (`Kanban.Plans.unlocked_user_ids/1`).

The other six are `task_assigned`, `board_access_changed`,
`weekly_digest`, `comment_added`, `program_status_changed` and one of the
four follow types, `agent_task_completed`, which asks nothing of anyone.

The other three follow types push because the agent has stopped and a person
may have to act: `agent_waiting` ([A waiting agent](#a-waiting-agent)),
`agent_silent` and `agent_hook_failed`
([A silent agent or a failed hook](#a-silent-agent-or-a-failed-hook)).

A recipient with in-app and email off but push on gets a hidden row
(`in_app: false`) only when a push can reach them.

### A waiting agent

`agent_waiting` tells the followers of an agent that it has waited two minutes
for its user. `Kanban.Notifications.AgentWaitingWorker` sends it: the report
that starts a wait schedules one job for two minutes after the start, and the
job notifies only when that same wait is still on. An agent answered sooner
sends nothing.

- **What it says.** The title is `"<identifier> is waiting for you"`,
  `"<identifier> needs your permission"` or `"<identifier> has a question for
  you"`. There is no body, and nothing an agent wrote is in the push:
  Stride never gets the question. The task's identifier is the only name in it.
- **What it opens.** `route` is `agents`, so a tap opens the Agents tab: the
  apps have no screen for one agent. In Stride itself and in the email the
  notification opens the agent's details.
- **It ends with the wait.** A push held by quiet hours, or sent again after a
  failure, is dropped with reason `:resolved` when the agent has been answered.
- **On a free board** it is sent too, like the other follow types, to a
  follower with paid access.
- **It starts off for everyone**, as every update does. A person who chose
  *Every event* before this type existed has no switch saved for it, so it is
  off for them too, and their settings show *Custom* on the web until every
  switch is on, which choosing *Every event* there does.
- **An app installed before this type** ignores the switch it does not know in
  `GET /api/me/notification_settings`. If its person turns the push on from
  the web, iOS opens Now for it, and Android shows it in its *Other* channel.

### A silent agent or a failed hook

`agent_silent` tells the followers of an agent that it went Silent on a task,
and `agent_hook_failed` that a hook of its task failed. They push since W3417.

- **What they say.** The titles are `"No signal from the agent on
  <identifier>"` and `"The <hook> hook failed on <identifier>"`. There is no
  body: never the task's title, the failed command, the hook's output or who runs
  the agent.
- **What they open.** `route` is `agents`, as for a waiting agent.
- **How many.** One for each silence and one for each failed attempt, up to [5 for one hook of one claim](api/post_tasks_id_activity.md#limits-for-one-claim), each with
  its own collapse id per task, so a newer one replaces the one before it on the
  device.
- **They end with what they tell.** A push that was held by quiet hours, was sent
  again after a failure or waited in the queue is dropped with reason `:resolved`
  when it is over (`Kanban.Push.FollowCheck`). A silence is over once the agent
  signals, waits for its user or no longer has the task in Doing. A failed hook is
  over once that attempt is no longer the claim's latest hook outcome: a newer
  attempt has started or passed, a later hook has run, the task was sent back to
  Doing or was claimed again. `before_doing` and `after_doing` are also over when
  the task leaves Doing.
- **A goal's failed after-goal step** already pushes as the decision
  `after_goal_failed`. A follower who has that notification gets no
  `agent_hook_failed` for it, with its push switched off too. Any other follower
  gets this one, which is over when a later attempt succeeds or a person closes
  the goal.
- **They start off for everyone**, a person who chose *Every event* before they
  existed included, whose settings show *Custom* on the web. A mode saved on its
  own does not change the two, since the 1.0 apps do not know them: only a request
  that names a switch does. Picking *Every event* on the web turns them on with
  the others, and *Decisions only* there turns them off.
- **In the apps.** The iPhone and iPad app has a switch for each from 1.1
  (W3454), names both when a mode is chosen, as the web does, and opens the
  Agents tab when one is tapped. The 1.0 apps and the Android app have no switch
  for the two, so they are turned on from the web. The 1.0 iPhone app opens Now
  for them, and Android shows them in its *Other* channel. Android's switches
  come with its own 1.1.

**Sending.** Jobs run on the `:push` Oban queue, unique per notification, with
5 attempts. Each job reads everything again and, in order:

1. checks the plan, for the recipient and for the board when there is one. A
   follow type checks only the recipient's, since followers on a free board
   are told;
2. checks the push switch; one turned off since the enqueue holds the push
   with reason `:mode`. Then it checks quiet hours: a decision push due
   inside them is held with reason `:quiet_hours`, and an update push waits
   until they end (see [Quiet hours](#quiet-hours) below);
3. for `review_requested`, `task_unclaimed`, `claim_expired` and
   `after_goal_failed`, checks that the decision is still open in
   `Kanban.Decisions`; one that is not holds the push with reason
   `:resolved`. A released or expired-claim decision is checked on its own
   row, so it is judged the same with in-app on or off; a review or failed
   hook ranked below the first 100 decisions is sent without its counts. For
   `agent_waiting`, `agent_silent` and `agent_hook_failed` it checks that the
   wait, the silence or the failure is still on instead;
4. builds the payload in each device's locale (`Kanban.Push.PayloadBuilder`),
   mapped by `Kanban.Locales.resolve/1`: a locale Stride is translated into
   is used as it is, else the tag's base language (`de-AT` is German, `pt-BR`
   Portuguese, `zh-Hant-TW` Chinese), else English (`ko`). The match ignores
   case and accepts `_` separators;
5. sends it to each device that is still active with a push token, reading
   each device again just before its send, so one revoked while the job runs
   gets nothing.

A missing notification, a disabled or unconfirmed recipient, one no longer on
the board, a lost plan or no device left sends nothing: the job logs the
notification id and the reason and ends, with no telemetry. The device list
is read right after the plan, so a job with no device left never emits
`held`.

**What a push shows.** Only the event kind, the identifier, the name of the
hook that failed, the task or goal title, a target's name and date, and the
checks passed and failed and tasks held up for a decision. A line break in a title or name becomes a space, so
free text never adds a line to the body. Format characters (bidi overrides
and isolates, zero-width spaces, direction marks) are removed, so a title
cannot read differently from what it is. What text needs is kept: the
zero-width joiner and non-joiner, emoji tag sequences such as the England
flag, and the visible marks some scripts write with a format character. Where
a removal would fuse two characters into one, such as a skin tone onto an
emoji, a space keeps them apart. A title or name with nothing visible left,
variation selectors and fillers included, is left out, as an empty one is.
Each is also capped by bytes, because a character has none: one letter can
carry thousands of combining marks, and APNs and FCM reject a payload over
4 KB. A title or name keeps at most 160 characters and 512 bytes, an
identifier at most 64 characters and 128 bytes, so the encoded payload stays
under the limit whatever a title holds. The cut falls between whole
characters, never inside one, and a single character bigger than the cap is
dropped; invalid UTF-8 is replaced with U+FFFD first. Never review notes, an
unclaim reason, hook output, code, comment text or the name of the person who
acted. When the recipient's
Organization turns on **Hide task titles in push notifications**, the title
is left out and the push reads, for example, "W2701 is ready for review"; a
target's name is replaced too ("A target is at risk"). The iOS badge and the
Android `count` are the person's decisions count, and the data says where a tap
opens (`route`) plus the ids it needs. On Android the data carries the title and
body too, as [The Android message](#the-android-message) describes.

**Results.** A dead token (`:unregistered`) is cleared and the job carries on
with the other devices. When a device was rate limited or the service was
unavailable, the job fails so Oban retries it. Delivery is at least once: a
retry sends again to the devices that already got the push, and the collapse
id lets the device replace the duplicate. The worker emits
`[:kanban, :push, :sent]`, `[:kanban, :push, :failed]` and
`[:kanban, :push, :held]`; see [Telemetry](telemetry.md#push-events). It never
logs a token, a title or a body.

## Quiet hours

A person can turn on quiet hours, 22:00 to 07:00 unless they choose other
times (design section 7.9 and decision 5). They are read in the time zone in
the person's push settings, `user_push_settings.time_zone`, and never in a
device's zone, so someone travelling with the phone keeps the quiet hours of
the zone they set until they change it (`Kanban.Push.QuietHours`). The hourly
check behind the target status push uses the same zone, for
[the day a status is judged on](dates-and-times.md#the-day-a-status-is-judged-on).

- **What counts as inside.** A quiet period starts the first time the clock in
  that zone reads the start time and ends the first time after it that the
  clock reads the end time. A start later than the end crosses midnight. The
  end is excluded: 07:00 is outside 22:00 to 07:00, and 06:59 is inside.
- **Daylight saving.** A start or end the clock skips in spring resolves to
  the end of the gap. One the clock reads twice in autumn resolves to its
  first reading, so a period ends once and the repeated hour is outside it.
- **Decisions are held, not dropped.** A decision push (`review_requested`,
  `task_unclaimed`, `claim_expired`, `after_goal_failed`) due inside quiet
  hours is held (`reason: :quiet_hours`) and never sent later on its own, so
  the end of the night is not a burst of decisions. The notification stays in
  Now, and [the summary push](#the-summary-push) counts what still waits.
- **Updates are sent afterwards.** An update push (`task_reviewed`,
  `goal_completed`, `target_status_changed`, `mentioned`, `agent_waiting`,
  `agent_hook_failed`, `agent_silent`) due inside quiet hours is not held. Its
  job is snoozed (Oban's `{:snooze, seconds}`) until the quiet period ends,
  then runs every check again, so each one is sent once quiet hours are over
  unless something since stops it: what it tells is over, its switch turned
  off, the plan or the board lost, or no device left. Quiet hours
  moved later in the meantime snooze it again. Each is still one job per
  notification, so it is sent at most once.
- **A switch turned off wins.** That push is held with reason `:mode`, in or
  out of quiet hours.

### The summary push

`Kanban.Push.SummaryWorker` runs every 15 minutes from the Oban crontab, on
the `:push` queue. For each person with quiet hours on, it takes the latest
quiet period that has ended, when it ended less than two hours ago and no
summary has been taken since (`last_summary_at`). If decisions are still
waiting it sends one push with their count, such as "3 things waited
overnight", in each device's locale. The push opens Now, its badge (on
Android, its `count`) is the count, and it carries no task title, identifier or
name, so it reads the same when the Organization hides titles.

- **Exactly once.** The worker takes a period with a conditional update of
  `last_summary_at` before it sends, and only one run can win it, so two runs
  at once send one summary. A period with nothing to send is still taken.
- **The same checks as the push worker.** After taking a period it reads
  again that the person is enabled and confirmed, has paid access, has at
  least one decision event's push switch on and has a device with a push
  token, and it reads each device again just before its send.
- **Failures.** A dead token is cleared. When no device got the summary
  because one was rate limited or the service was unavailable, the period is
  given back and the next run sends it. A run that stops between taking and
  sending loses that summary rather than sending it twice.
- **Settings changes.** A change to quiet hours made outside them sets
  `last_summary_at` to now, so turning them on after a period has ended sends
  no summary for it. A change that ends quiet hours while they hold, such as
  turning them off at night or moving to a zone where they are over, enqueues
  the summary for that period at once, and so does a change made while a
  period's summary is due, so a change never cancels one. A change made while
  such a one-person summary is still queued, retrying or being sent leaves it
  to that job, with no second job and no new `last_summary_at`, so it is sent
  once. A change that leaves them holding changes nothing.
- **Short gaps.** When the next quiet period starts less than 30 minutes
  after one ends, the 15-minute run may fall in neither gap, so the summary
  goes at the first run after the period ended, inside the next one.

The worker emits `[:kanban, :push, :summarized]` with its `outcome` once per
period it takes, and `sent` and `failed` per device with
`event_type: :quiet_hours_summary`; see [Telemetry](telemetry.md#push-events).

## Environment variables

`config/runtime.exs` reads these variables in production only. Each platform
stays off until its variables are set, and then it needs all of them. Each
value is trimmed, and a value that is empty or only whitespace counts as unset.
These cases stop the boot with an error that names the variable and never
prints its value:

- Only some of a platform's variables are set.
- A value does not parse.

| Variable | Platform | Value |
|---|---|---|
| `APNS_KEY` | iOS | The contents of the APNs `.p8` auth key file. A value pasted on one line may use `\n` for each line break |
| `APNS_KEY_ID` | iOS | The 10-character key id of that key |
| `APNS_TEAM_ID` | iOS | The 10-character Apple team id |
| `APNS_TOPIC` | iOS | The iOS app's bundle id. A Live Activity's topic is made from it |
| `FCM_PROJECT_ID` | Android | The Firebase project id |
| `FCM_SERVICE_ACCOUNT_JSON` | Android | The JSON key file of a service account that may send FCM messages for that project |

No team id, key id, bundle id or project id is written in the code; each comes
from these variables. On Fly, set them as secrets. The review app uses its own
Firebase project and the APNs sandbox. The Android app takes the matching
client values at build time
([Android Push Registration](android-push-registration.md#the-firebase-project)):
a debug build the review app's project, a release build production's.

### Which APNs endpoint a device uses

APNs has two endpoints, and the way a build is signed decides which one its
device token belongs to. A build signed for development, such as one run from
Xcode, uses the sandbox. A build signed for distribution uses production, and
that includes TestFlight builds as well as App Store ones. A token sent to the
wrong endpoint is refused (`:bad_device_token`), so the app must report the
environment of the build it is running, not whether it is a beta.

Each iOS device records its environment in `push_environment`: `sandbox` or
`production`. An Android device records one too, but FCM has one endpoint, so
nothing chooses by it. With APNs configured, Stride runs
one connection to each endpoint: `Kanban.Push.APNs.SandboxDispatcher` and
`Kanban.Push.APNs.ProductionDispatcher`. It sends each push through the one
that matches the device, and each Live Activity message through the one that
matches the follow's own environment. One `.p8` key works for both endpoints.

## What starts at boot

`Kanban.Push.Supervisor` starts a Pigeon dispatcher only for a platform whose
credentials are configured. For FCM it first starts a `Goth` token server,
which fetches an access token for the service account. With nothing
configured it starts no children, and no connection to Apple or Google is
opened.

## Keeping the keys out of the log

Pigeon and Goth keep the APNs key and the service account's private key in
their own processes and start arguments, and OTP can print those in crash and
supervisor reports. `Kanban.Push.LogRedaction` adds a `:logger` filter at boot
that replaces each line of either key's body with
`[REDACTED credential]` in every warning-or-worse log event. It does the same
for the key of the service account that
[checks Android devices](android-release.md#7-turn-on-play-integrity). A body
line shorter than 16 characters, such as the short last line of an Apple
`.p8` key, is too short to redact wherever it appears, since ordinary text
could hold it, so it is replaced together with the line next to it, joined
by a line break, an escaped `\n` or nothing; wherever the key itself is
logged, that line is redacted too. It adds nothing when none of these keys
is configured. `Kanban.Push.Supervisor`'s
own child specs never hold a credential: each child reads the credentials when
it starts.

The device's token and the message stay out of the log too. A Pigeon worker that
crashes has the notification it was sending printed in its crash report, so both
notification structs show only their response when inspected
(`lib/kanban/push/notification_inspect.ex`). And Pigeon logs a request path that
is refused, which has the token in it, so `Kanban.Push.APNs` never hands it a
token that cannot be in a path.

## Development and tests

Development and tests never contact APNs or FCM:

- **Development.** `config/runtime.exs` reads the push variables only in
  production, so they are never set in development, even if your shell
  exports them. Both adapters answer `{:error, :not_configured}`, and the
  supervisor starts nothing.
- **Tests.** `config/test.exs` points both platforms at the Mox doubles
  `Kanban.Push.APNsMock` and `Kanban.Push.FCMMock`, defined in
  `test/test_helper.exs`. A test that needs a push result sets one with
  `Mox.expect/3`. Mapping an APNs or FCM answer is a pure function
  (`map_response/1` on each adapter, and `map_progress_response/1` for a Live
  Activity) and is tested without a network. The tests that send through the real
  adapters, `Kanban.Push.AdapterProgressSendTest`, set stand-in credentials and
  start dispatchers that answer in the test itself.
  `test/kanban/push/runtime_config_test.exs` evaluates the production block of
  `config/runtime.exs` on its own, with generated keys.

Never configure real credentials in `config/dev.exs` or `config/test.exs`, and
never send a real push from a test.
