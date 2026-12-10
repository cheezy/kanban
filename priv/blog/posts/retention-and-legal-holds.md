---
title: "Decide How Long Archived Tasks Stay, and Hold What a Matter Needs"
date: '2026-12-10T09:00:00-05:00'
draft: false
tags: ["AI", "Continuous Delivery", "Stride"]
author: cheezy
slug: 'retention-and-legal-holds'
description: "Org-admins can now set how long archived tasks are kept and place legal holds that stop held boards from being deleted until a matter is over and released."
---

*Archived task retention and legal holds are part of every Organization.*

Every team ends up with a long tail of archived tasks. Some companies want to keep all of them forever. Others have a policy that says project records go after a year, and they need a tool that actually follows it. Then, now and then, a lawyer calls and says "keep everything about this project until we tell you otherwise", and the policy has to stop for that work while it carries on for everything else.

[Stride](https://www.stridelikeaboss.com) now handles both. **Archived task retention** lets an Organization decide how long its archived tasks are kept. **Legal holds** keep everything on the boards a matter needs from being deleted, by a person or by retention, until the hold is released.

## How long archived tasks are kept

Org-admins find the **Archived task retention** card on the Organization's security policy page. **Keep archived tasks** has three choices:

- **Follow the site setting**: keep whatever the Stride instance keeps. The card says what that is today, and it is the choice for an Organization that has never saved one.
- **Forever**: keep every archived task.
- **A number of days**, from 30 to 3650: keep tasks archived within that many days.

A job runs every night and deletes the archived tasks older than the period, along with their attached files. Deleted archived tasks can't be recovered, which is why the card has its own **Save archived task retention** button, apart from the other policies on the page.

### A shorter period waits 7 days

Keeping more, or the same, applies as soon as you save it. Keeping **less** doesn't. When you save a shorter period, Stride asks **Schedule a shorter period?** and estimates how many archived tasks it would delete. Once you confirm, the card shows the change waiting, who asked for it and the date it applies from, a week later:

![The Archived task retention card showing "A shorter period is waiting": a new period of 90 days, asked by Dana Okafor, applying from December 16, 2026, with a Cancel change button](/img/retention-shorter-waiting.png)

Until that date any org-admin can **Cancel change**, and the current period stays in force. Every org-admin is emailed when a shorter period is scheduled, replaced or cancelled, and again when it takes effect. These are security emails, so notification preferences don't turn them off. Every step is in the audit log.

The week matters because one org-admin, or one stolen org-admin account, could otherwise wipe years of history overnight just by typing a small number. Now the rest of the admins get a week's warning and a button to stop it.

The same idea covers boards moved into the Organization. For its first 7 days a moved board keeps whichever of the site setting and the Organization's period is longer, so moving a board in is never a faster way to delete its archived tasks.

## Legal holds

When a matter needs records kept, an org-admin opens **Legal holds** on the Organization console and chooses **Place a hold**:

![The Place a legal hold form, with the matter name "Example v. Sample", a reason, the whole Organization chosen as what it covers, and Pause audit log retention ticked](/img/legal-hold-place.png)

- **Matter name** is what the hold is for. Org-admins see it, and so do the emails.
- **Reason** is seen only by org-admins, on the hold's own page. It is stored encrypted, and it is never logged, put in an audit event or exported.
- **Hold** is what it covers: the whole Organization, one workspace or one board. A board moved into a held workspace later is held from then on.
- **Pause audit log retention** is only for a hold on the whole Organization. More on that below.

Every org-admin is emailed when a hold is placed. A hold can't be edited. To change one, release it and place a new one. Holds and their release requests are never deleted.

### What a hold stops, and what keeps working

While a hold is active, on the boards it covers nobody can delete a task, a comment, an attachment, a label a task carries, a column with tasks in it, or the board itself. Retention deletes none of their archived tasks. The database refuses too: a cascade, a bulk delete or a move that would take a held row away is refused below the application, so a missed code path can't get past it.

Everything else keeps working. People still create, edit, move, claim, complete, archive and unarchive tasks, add comments, upload files and change labels. A hold doesn't freeze the team's work. It only stops things being destroyed.

When something on a held board is changed, such as a task's description, a comment, or an assignment that is cleared, the database keeps the earlier version. The board doesn't show them, but they go into the hold's export.

A member of a held board sees only "Deleting is turned off on this board by your Organization." If they try to delete something, they're told "This can't be deleted: deleting is turned off on this board by your Organization." They never see the matter or the reason, and agents get no hold information through the API. Each refused delete is recorded in the audit log as `legal_hold_deletion_refused`, naming who tried what and where, so an attempt to destroy held data leaves a trace.

### Pausing the audit log

A hold on the whole Organization can also pause audit log retention, and it does by default. While it is active, no audit event of the Organization is deleted, however old, and the security policy page says so:

![The Audit log retention card with the notice "Audit log retention is paused by a legal hold"](/img/retention-audit-paused.png)

## The hold's page: export and release

Each hold has its own page with its details, what it covers, how many earlier versions it has kept, and the two things you'll do when the matter moves on:

![A legal hold's page for the matter "Harbour Logistics contract review", showing its details, the Export held data button, a signed export ready to download, the Release section with an estimate and a note, and the hold's release requests](/img/legal-hold-detail.png)

**Export held data** builds one zip archive for each workspace the hold covers. It contains the boards' data, the earlier versions the hold kept, and the hold's record and release requests, but never the reason. If your Stride instance has an audit signing key, the archive is signed with it, so whoever receives it can check that nobody changed it. Only the Organization's org-admins can download an archive, and archives are kept for 7 days.

**Release** takes a short note on why, and first estimates how many archived tasks past the retention period will be deleted once the hold is gone. Like a shorter retention period, **a release waits 7 days**. The hold applies in full until then, any org-admin can **Cancel release**, and every org-admin is emailed at each step. When the date comes, the nightly job releases the hold first and then applies retention to what is no longer held. The earlier versions the hold kept stay for another 30 days, so the matter has a month to export after its hold ends.

So export what you need before the release takes effect.

## People who delete their account

A hold never stops someone from deleting their account. Their tasks, comments and files on held boards stay, without their name on them. So the matter can still tell who wrote what, Stride first writes a `legal_hold_custodian_removed` audit event with their name and email, in the same transaction as the deletion.

## What a hold can't do

A hold guards against bugs, mistakes and every path through the application. It doesn't guard against whoever controls the application or its database. Someone who owns the database could still remove the guards, a delete already running when a hold is placed may still finish, and a self-hosting operator can always change their own database.

What a hold does give you is evidence. Every hold, release, cancelled release and refused delete is an audit event. If your Organization relies on holds, send that audit log out of Stride with [audit log streaming](/post/audit-log-streaming/), where nobody in the Organization can delete it.

## Try it

If you're an org-admin, open the Organization console. The **Archived task retention** card is on the security policy page, and **Legal holds** has its own page. The [Keeping and Holding Your Organization's Data](https://www.stridelikeaboss.com/resources/keeping-and-holding-your-organizations-data) guide walks through both, step by step.
