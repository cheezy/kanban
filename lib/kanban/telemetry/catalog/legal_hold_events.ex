defmodule Kanban.Telemetry.Catalog.LegalHoldEvents do
  @moduledoc """
  The legal hold events in `Kanban.Telemetry.Catalog`
  (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §12.1).

  `Kanban.LegalHolds` emits `placed` once a hold's transaction commits. The
  nightly retention job emits `released` when it applies a due release
  request. Both carry a count and the hold's `scope_type` only, never the
  Organization id, the matter name or the reason; the audit actions recorded
  beside them name the hold by its id and scope.

  `Kanban.Telemetry.Catalog` appends these entries to its own list; nothing
  else should call this module.
  """

  @events [
    %{
      name: [:kanban, :legal_hold, :placed],
      kind: :event,
      domain: :legal_hold,
      measurements: [:count],
      metadata: [:scope_type],
      description:
        "An org-admin placed a legal hold. scope_type is :organization, :workspace or :board. The Organization, matter name and reason are never sent.",
      legacy: false,
      metrics: [counter: :count],
      persist: true
    },
    %{
      name: [:kanban, :legal_hold, :released],
      kind: :event,
      domain: :legal_hold,
      measurements: [:count, :duration_days],
      metadata: [:scope_type],
      description:
        "The nightly retention job released a legal hold once its release request's 7 days were up. duration_days is how long the hold was in place. The Organization, matter name and reason are never sent.",
      legacy: false,
      metrics: [counter: :count],
      persist: true
    }
  ]

  @doc "The legal hold entries, in declaration order."
  def events, do: @events
end
