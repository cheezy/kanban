defmodule Kanban.Telemetry.Catalog.ImportEvents do
  @moduledoc """
  The Jira import events in `Kanban.Telemetry.Catalog`
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 21.1).

  `[:kanban, :import, :fetch]` is the span of one attempt of
  `Kanban.Imports.Workers.FetchWorker`. Its stop event measures the issues
  and comments staged, the requests sent to Jira and the `429`s met, and
  carries the `source` (`:jira_cloud`), the `run_id` and the `outcome`:
  `:fetched`, `:failed`, `:cancelled`, `:snoozed`, `:retry` or `:skipped`
  (the run was no longer fetching). It never carries a site, an account, an
  issue key, a title, a field name or a value. `source` and `outcome` are its
  tags, never the run id. It is not persisted: it is counted live.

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
        "One attempt of the Jira import fetch job. items and comments count what it staged, api_calls the requests it sent and rate_limited the 429s it met; outcome is :fetched, :failed, :cancelled, :snoozed, :retry or :skipped.",
      legacy: false,
      metrics: [summary: :duration],
      persist: false,
      tags: [:source, :outcome]
    }
  ]

  @doc "The Jira import entries, in declaration order."
  def events, do: @events
end
