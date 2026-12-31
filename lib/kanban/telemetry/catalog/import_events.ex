defmodule Kanban.Telemetry.Catalog.ImportEvents do
  @moduledoc """
  The Jira import events in `Kanban.Telemetry.Catalog`
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 21.1).

  `[:kanban, :import, :fetch]` is the span of one attempt of
  `Kanban.Imports.Workers.FetchWorker`. Its stop event measures the issues
  and comments staged, the requests sent to Jira and the `429`s met, and
  carries the `source` (`:jira_cloud`), the `run_id` and the `outcome`:
  `:fetched`, `:failed`, `:cancelled`, `:snoozed` (Jira answered `429`),
  `:queued` (another fetch of the workspace was running or had waited longer),
  `:retry` or `:skipped` (the run was no longer fetching). It never carries a
  site, an account, an issue key, a title, a field name or a value. `source` and `outcome` are its
  tags, never the run id. It is not persisted: it is counted live.

  `[:kanban, :import, :write]` is the span of one attempt of
  `Kanban.Imports.Workers.ImportWorker` for one destination board. Its stop
  event measures the tasks and comments written and the comments shortened
  or skipped (`warnings`), and carries the `source`, the `run_id`, the
  written `board_id` and the `outcome`: `:written`, `:already_written`,
  `:failed` or `:skipped`. Like the fetch span it never carries the board's
  Jira key, a title or a refusal's changeset, has `source` and `outcome` as
  its tags, and is not persisted.

  `[:kanban, :import, :attachments]` is the span of one attempt of
  `Kanban.Imports.Workers.RewriteFileWorker` at the files of one rewrite's
  issues. Its stop event measures the files copied and their `bytes`, and,
  when the attempt froze the bundle, the files left as links because a rule
  refused them (`linked`), those that could not be copied (`failed`) and
  those a restricted comment points at, or may (`restricted`). It carries the
  `source`, the `run_id`, the `rewrite_id`, the `board_id` and the `outcome`:
  `:frozen`, `:retry`, `:snoozed`, `:failed` (the staged issues could not be
  read) or `:skipped`. `Kanban.Imports.Workers.AttachmentWorker` emits the
  same span for each attempt at the files of one imported board's issues, with
  no `rewrite_id`, with what the attempt itself recorded in `linked` and
  `failed`, and with `:settled` in place of `:frozen`. It never carries a file name, an issue key, a URL or a
  person, has `source` and `outcome` as its tags, and is not persisted.

  The Phase 3 `resync` and `run_finished` events wait for re-sync and
  Finish migration.

  `[:kanban, :import, :rewrite_drafted]` and
  `[:kanban, :import, :rewrite_decided]` are emitted by
  `Kanban.Imports.RewriteEvents`: one for each draft an agent submits
  (`:accepted` or `:refused`), one for each decision a person makes on a
  rewrite (`:signed_off`, `:sent_back`, `:discarded` or `:left_in_jira`). They
  carry ids, the source and the outcome, never a Jira key, a title, a note or
  a reason, and are persisted because they are rare. The design's `attempt`
  measurement is not sent: nothing stored counts a rewrite's drafts.

  `[:kanban, :import, :run_undone]` is emitted by `Kanban.Imports.Undo` once
  an Undo import commits: the boards and tasks it deleted, the source and the
  run id, never a board name, a Jira key or a title. It is persisted because
  it is rare.

  `Kanban.Telemetry.Catalog` appends these entries to its own list; nothing
  else should call this module.
  """

  @events [
    %{
      name: [:kanban, :import, :fetch],
      kind: :span,
      domain: :import,
      measurements: [:items, :comments, :api_calls, :rate_limited],
      metadata: [:source, :run_id, :outcome],
      description:
        "One attempt of the Jira import fetch job. items and comments count what it staged, api_calls the requests it sent and rate_limited the 429s it met; outcome is :fetched, :failed, :cancelled, :snoozed (a 429), :queued (another fetch of the workspace was running or had waited longer), :retry or :skipped.",
      legacy: false,
      metrics: [summary: :duration],
      persist: false,
      tags: [:source, :outcome]
    },
    %{
      name: [:kanban, :import, :write],
      kind: :span,
      domain: :import,
      measurements: [:tasks, :comments, :warnings],
      metadata: [:source, :run_id, :board_id, :outcome],
      description:
        "One attempt of the Jira import job for one destination board. tasks counts the goals and tasks it wrote and comments the comments, warnings the comments it shortened or skipped (restricted or blank); outcome is :written, :already_written (an earlier attempt committed the board), :failed (the re-check or the writer refused it) or :skipped (the run was no longer importing or the board was already recorded), every count 0 but for :written; board_id is set only when this attempt wrote the board. No board name, Jira key or title is sent.",
      legacy: false,
      metrics: [summary: :duration],
      persist: false,
      tags: [:source, :outcome]
    },
    %{
      name: [:kanban, :import, :attachments],
      kind: :span,
      domain: :import,
      measurements: [:copied, :linked, :failed, :restricted, :bytes],
      metadata: [:source, :run_id, :rewrite_id, :board_id, :outcome],
      description:
        "One attempt of the job that copies the source files of one Jira import rewrite, or of the job that copies the files of one imported board's issues, which has no rewrite_id. copied and bytes count the files this attempt stored; linked (a rule refused the file, or the import was set to leave its files in Jira, so it stays a link to Jira), failed (it could not be copied) and restricted (a restricted comment points at it, or may) count, for a rewrite, every such file and only on the attempt that froze the bundle, and for a board the files this attempt recorded, with restricted 0 until its files are settled; outcome is :frozen (a rewrite), :settled (a board), :retry, :snoozed (Jira's 429, or ten minutes of work), :failed (the staged issues could not be read) or :skipped (the rewrite or the run had moved on). No file name, Jira key or URL is sent.",
      legacy: false,
      metrics: [summary: :duration],
      persist: false,
      tags: [:source, :outcome]
    },
    %{
      name: [:kanban, :import, :rewrite_drafted],
      kind: :event,
      domain: :import,
      measurements: [:count, :tasks, :issues, :uncovered, :warnings],
      metadata: [:source, :run_id, :rewrite_id, :outcome],
      description:
        "An agent submitted a draft of a Jira import rewrite through POST /api/import_rewrites/:id/draft. outcome is :accepted (the rewrite moved to drafted) or :refused (every count but count is 0); tasks, issues, uncovered and warnings count the draft's tasks, the Jira issues its coverage report names, the uncovered keys and source ids, and the computed warnings. No Jira key, title or draft text is sent.",
      legacy: false,
      metrics: [counter: :count],
      persist: true,
      tags: [:outcome]
    },
    %{
      name: [:kanban, :import, :rewrite_decided],
      kind: :event,
      domain: :import,
      measurements: [:count, :tasks, :dropped, :left_out, :hours_since_draft],
      metadata: [:source, :run_id, :rewrite_id, :outcome],
      description:
        "An org-admin decided on a Jira import rewrite. outcome is :signed_off (its tasks were written to the board's Backlog), :sent_back (back to the agent with a note), :discarded (its draft deleted, back to the agent) or :left_in_jira; tasks counts the draft's tasks, dropped the keys and source ids marked dropped, left_out the tasks left out, and hours_since_draft the hours since the draft arrived (absent when there was none). No Jira key, title, note or reason is sent.",
      legacy: false,
      metrics: [counter: :count],
      persist: true,
      tags: [:outcome]
    },
    %{
      name: [:kanban, :import, :run_undone],
      kind: :event,
      domain: :import,
      measurements: [:count, :boards, :tasks],
      metadata: [:source, :run_id],
      description:
        "An org-admin undid an imported Jira run (Undo import on its run page): the boards it created were deleted with everything on them, and its import links went with them. boards counts the boards deleted and tasks the tasks on them. No board name, Jira key or title is sent.",
      legacy: false,
      metrics: [counter: :count],
      persist: true,
      tags: [:source]
    }
  ]

  @doc "The Jira import entries, in declaration order."
  def events, do: @events
end
