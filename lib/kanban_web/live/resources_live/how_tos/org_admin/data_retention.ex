defmodule KanbanWeb.ResourcesLive.HowTos.OrgAdmin.DataRetention do
  @moduledoc """
  The *Keeping and Holding Your Organization's Data* guide: archived task
  retention and legal holds, for org-admins.

  `KanbanWeb.ResourcesLive.HowTos.OrgAdmin` places it in its group right after
  the security-policy guide. It lives in its own module only to keep
  `HowTos.OrgAdmin` a readable size; it is not a group of its own, so it sits
  in a subdirectory where the group contract test does not look for groups.

  It follows `OrgLive.ArchivedRetentionCard`, `OrgLive.LegalHolds`,
  `OrgLive.LegalHoldForm`, `OrgLive.LegalHoldDetail` and
  `OrgLive.LegalHoldExports`. `docs/retention-and-legal-hold.md` is the
  technical reference behind it; the guide links only to other Resources
  guides.
  """

  @doc "The guide, as one entry of `HowTos.OrgAdmin.how_tos/0`."
  def how_to do
    %{
      id: "keeping-and-holding-your-organizations-data",
      title: "Keeping and Holding Your Organization's Data",
      description:
        "For org-admins: choose how long archived tasks are kept, place legal holds that stop deleting, release them and export what they keep.",
      tags: ["organizations", "admin"],
      content_type: "guide",
      reading_time: 9,
      created_at: ~D[2026-12-09],
      steps: steps()
    }
  end

  defp steps do
    [
      %{
        title: "Who This Guide Is For",
        content:
          "This guide is for org-admins. It covers two things: how long your Organization keeps archived tasks before they are deleted, and legal holds, which stop anything on the boards a matter needs from being deleted until you release them.\n\nBoth are on pages only org-admins can open, from the **Organization** console. [Administering Your Organization](/resources/administering-your-organization) shows the console, and [Setting Your Organization's Security Policy](/resources/organization-security-policy) covers the rest of the security page.",
        image: nil
      },
      %{
        title: "Choosing How Long Archived Tasks Are Kept",
        content:
          "In the console, click **Security** and find the **Archived task retention** card. **Keep archived tasks** has three choices:\n\n- **Follow the site setting**: keep archived tasks as long as this Stride site does. The card says what that is. If the site sets no period, nothing is deleted.\n- **Forever**: never delete an archived task.\n- **A number of days**: delete archived tasks once they have been archived that long, from 30 to 3650 days.\n\nThe card is saved on its own, with **Save archived task retention**. A job deletes archived tasks past the period every night, together with their attached files, and they can't be recovered.",
        images: [
          %{
            url:
              "/images/resources/guides/keeping-and-holding-your-organizations-data-step-2-light.png",
            alt:
              "The Archived task retention card in light mode, with Keep archived tasks set to Follow the site setting",
            width: 792,
            height: 305
          },
          %{
            url:
              "/images/resources/guides/keeping-and-holding-your-organizations-data-step-2-dark.png",
            alt:
              "The Archived task retention card in dark mode, with Keep archived tasks set to Follow the site setting",
            width: 792,
            height: 305
          }
        ]
      },
      %{
        title: "A Shorter Period Waits Seven Days",
        content:
          "A period that keeps as much as the current one, or more, applies as soon as you save it. A shorter one doesn't: saving it asks **Schedule a shorter period?**, with an estimate of how many archived tasks it would delete, and **Schedule change** sets it to apply 7 days later.\n\nUntil then the card shows **A shorter period is waiting**, with the **New period**, who it was **Asked by** and the date it **Applies from**, and the current period stays in force. Any org-admin can click **Cancel change**. Only one change waits at a time: saving another shorter period replaces it and starts the 7 days again, and saving one that isn't shorter cancels it and applies at once.\n\nEvery org-admin is emailed when a shorter period is scheduled, replaced or cancelled, and when it takes effect. These are security emails, so they can't be turned off.",
        images: [
          %{
            url:
              "/images/resources/guides/keeping-and-holding-your-organizations-data-step-3-light.png",
            alt:
              "The Archived task retention card in light mode, showing A shorter period is waiting with Cancel change",
            width: 792,
            height: 486
          },
          %{
            url:
              "/images/resources/guides/keeping-and-holding-your-organizations-data-step-3-dark.png",
            alt:
              "The Archived task retention card in dark mode, showing A shorter period is waiting with Cancel change",
            width: 792,
            height: 486
          }
        ]
      },
      %{
        title: "What Members See",
        content:
          "On a board's **Archive** page, an archived task that a legal hold keeps shows **On hold**, and its **Delete forever** button is turned off.\n\nOn a board a hold covers, members see only \"Deleting is turned off on this board by your Organization.\" They never see the matter or why it is held.",
        image: nil
      },
      %{
        title: "Placing a Hold",
        content:
          "In the console, click **Legal holds**, then **Place a hold**. On **Place a legal hold**:\n\n- **Matter name**: what the hold is for, up to 120 characters. Org-admins see it, and it is in the emails.\n- **Reason**: up to 2000 characters. Only org-admins see it, on the hold's own page, and it is never exported.\n- **Hold**: the whole Organization, one workspace or one board.\n\nClick **Review** to check it, then **Place hold** on **Place this hold?**, or **Back to the form** to change it. Every org-admin is emailed when a hold is placed.\n\nA hold covers deletes that start after it is saved; anything deleted before then is gone. A hold can't be edited: to change one, release it and place a new one. An Organization can have up to 100 active holds.",
        images: [
          %{
            url:
              "/images/resources/guides/keeping-and-holding-your-organizations-data-step-5-light.png",
            alt: "The Place a legal hold page in light mode, filled in for an example matter",
            width: 792,
            height: 771
          },
          %{
            url:
              "/images/resources/guides/keeping-and-holding-your-organizations-data-step-5-dark.png",
            alt: "The Place a legal hold page in dark mode, filled in for an example matter",
            width: 792,
            height: 771
          }
        ]
      },
      %{
        title: "Pausing Audit Log Retention",
        content:
          "A hold on the whole Organization can also stop audit events from being deleted. **Pause audit log retention** is ticked for that kind of hold, and a workspace or board hold can't have it.\n\nWhile it is paused, no audit event is deleted, however old, and the **Audit log retention** card on **Security** says \"Audit log retention is paused by a legal hold\". Once the last hold that pauses it is released, the next nightly run deletes the events older than your audit retention period.",
        image: nil
      },
      %{
        title: "What a Hold Stops and What Keeps Working",
        content:
          "On the boards a hold covers, nobody can delete:\n\n- a task, from the board or with **Delete forever** on the Archive page, or a goal's last child;\n- a comment or an attached file;\n- a label that a task carries, or a column that holds any task (empty columns and unused labels can still go);\n- the board itself.\n\nArchived task retention deletes nothing there either. Each refused delete is recorded in the audit log, without the matter.\n\nEverything else keeps working: creating, editing, moving, claiming, completing, reviewing, archiving and unarchiving tasks, comments, uploads, labels and assignments. When something is edited, the earlier version is kept. It isn't shown on the board, but it is in the hold's export, and it is deleted 30 days after the last hold that kept it is released.",
        image: nil
      },
      %{
        title: "Releasing a Hold",
        content:
          "Open the hold from **Legal holds**. On its **Release** card, write a **Note** saying why and click **Release**. The page first estimates how many archived tasks past the retention period will be deleted once the hold is gone.\n\nA release waits 7 days, and the hold applies in full until then. The hold's page shows **Release pending** with the date, and any org-admin can click **Cancel release** to keep the hold. A hold has one open release at a time, and **Release requests** keeps every request and its note. Every org-admin is emailed when a release is requested, cancelled and takes effect.\n\nExport what you need before the release takes effect: archived tasks past the period go at the next nightly run after it.",
        images: [
          %{
            url:
              "/images/resources/guides/keeping-and-holding-your-organizations-data-step-8-light.png",
            alt: "A hold's Release card in light mode, with a note written",
            width: 792,
            height: 403
          },
          %{
            url:
              "/images/resources/guides/keeping-and-holding-your-organizations-data-step-8-dark.png",
            alt: "A hold's Release card in dark mode, with a note written",
            width: 792,
            height: 403
          }
        ]
      },
      %{
        title: "Exporting Held Data",
        content:
          "On the hold's page, click **Export held data**. Stride builds one zip archive for each workspace the hold covers: every board in the workspace, or only the held board for a board hold. It holds the boards' data, the earlier versions the hold kept, and the hold's record and release requests, but never the reason.\n\nWhen it is ready it appears under **Exports of this hold**, where any org-admin can **Download** it for 7 days. A released hold can still be exported.\n\nWhen your Stride site signs exports, the page names the key, and the archive carries a `README.txt` that explains how whoever receives it can check nobody changed it. Otherwise the page says \"Unsigned: this archive can't be verified.\"",
        images: [
          %{
            url:
              "/images/resources/guides/keeping-and-holding-your-organizations-data-step-9-light.png",
            alt:
              "The Export held data and Exports of this hold cards in light mode, with a signed archive ready to download",
            width: 792,
            height: 432
          },
          %{
            url:
              "/images/resources/guides/keeping-and-holding-your-organizations-data-step-9-dark.png",
            alt:
              "The Export held data and Exports of this hold cards in dark mode, with a signed archive ready to download",
            width: 792,
            height: 432
          }
        ]
      },
      %{
        title: "What a Hold Can't Do",
        content:
          "A hold guards against mistakes and against every way of deleting through Stride. It doesn't guard against whoever runs Stride's database:\n\n- Stride's own database account could switch off the checks that refuse a held delete.\n- A delete that was already running when the hold was placed may still finish.\n- Whoever hosts Stride can always change the database.\n\nA hold never stops someone from deleting their own account. Their tasks and comments stay, without their name. And an org-admin could remove every other org-admin before releasing a hold, so nobody else gets the emails.\n\nThe audit log records every hold, release and refused delete, so if your Organization relies on holds, send it out of Stride with **Audit streaming**, where nobody in the Organization can delete it. [Streaming Your Audit Log to a Security Tool](/resources/streaming-your-audit-log-to-a-security-tool) shows how.",
        image: nil
      }
    ]
  end
end
