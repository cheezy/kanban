defmodule KanbanWeb.ImportLive.ReportSection do
  @moduledoc """
  The run page's import report (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  section 21.3): the links that download it
  (`KanbanWeb.ImportReportController`), how many fetched issues ended in each
  outcome, the destination boards with links, the work left in Jira with
  the reason, who chose it and when, the restricted issues not sent to the
  agent, the issues held out of a rewrite or dropped with a reason, the
  boards that failed with their issues, the issues not written, where each
  Jira file ended (`KanbanWeb.ImportLive.FilesSection`), a note on restricted
  issues, and, while the fetched issues are kept, the people they name who
  match no Stride user.

  Rendering only: `KanbanWeb.ImportLive.Show` loads the report
  (`Kanban.Imports.run_report/2`, a `t:Kanban.Imports.Report.t/0`). Keys,
  titles, reasons and names are untrusted text and are only ever rendered
  escaped.
  """
  use KanbanWeb, :html

  alias Kanban.Imports.Report
  alias KanbanWeb.ImportLive.FilesSection
  alias KanbanWeb.ImportLive.Paths
  alias KanbanWeb.ImportLive.RewriteList
  alias KanbanWeb.ImportLive.RunProgress

  @list_style "list-style: none; margin: 8px 0 0; padding: 0;"
  @row_style "display: flex; flex-wrap: wrap; align-items: baseline; gap: 4px 12px; padding: 8px 0; border-top: 1px solid var(--line); font-size: 13px; line-height: 1.5;"
  @h3_style "margin: 16px 0 0; font-size: 13px; font-weight: 600; color: var(--ink);"
  @note_style "margin: 4px 0 0; font-size: 13px; color: var(--ink-2); line-height: 1.55;"
  @keys_style "list-style: none; margin: 6px 0 0; padding: 0; max-height: 160px; overflow-y: auto; flex-basis: 100%; display: flex; flex-wrap: wrap; gap: 4px 12px; font-size: 12.5px; color: var(--ink); font-variant-numeric: tabular-nums;"

  @doc "The report section. `report` is a `t:Kanban.Imports.Report.t/0`."
  attr :report, :map, required: true

  def report(assigns) do
    counts = for outcome <- Report.outcomes(), assigns.report.counts[outcome] > 0, do: outcome

    assigns =
      assign(assigns,
        shown_counts: counts,
        list_style: @list_style,
        row_style: @row_style,
        h3_style: @h3_style,
        note_style: @note_style
      )

    ~H"""
    <section
      id="import-report"
      aria-labelledby="import-report-title"
      style="margin-top: 16px; background: var(--surface); border: 1px solid var(--line); border-radius: 10px; padding: 16px 18px; max-width: 720px;"
    >
      <h2
        id="import-report-title"
        style="margin: 0; font-size: 15px; font-weight: 600; color: var(--ink);"
      >
        {gettext("Import report")}
      </h2>

      <p
        id="import-report-total"
        style="margin: 6px 0 0; font-size: 13px; color: var(--ink); font-variant-numeric: tabular-nums;"
      >
        {ngettext(
          "%{count} fetched issue, each counted once below",
          "%{count} fetched issues, each counted once below",
          @report.total
        )}
      </p>
      <div style="display: flex; flex-wrap: wrap; gap: 8px; margin-top: 10px;">
        <.button
          id="import-report-json"
          href={~p"/imports/#{@report.run_id}/report.json"}
          aria-describedby={
            if @report.counted?, do: "import-report-download-note", else: "import-report-purged"
          }
        >
          {gettext("Download as JSON")}
        </.button>
        <%!-- The CSV has only issues and files, so without them it would be empty. --%>
        <.button
          :if={@report.counted?}
          id="import-report-csv"
          href={~p"/imports/#{@report.run_id}/report.csv"}
          aria-describedby="import-report-download-note"
        >
          {gettext("Download as CSV")}
        </.button>
      </div>
      <p :if={@report.counted?} id="import-report-download-note" style={@note_style}>
        {gettext("The file lists every issue and every file, with where it ended up and why.")}
      </p>
      <p :if={@report.counted? and !@report.staged?} id="import-report-kept" style={@note_style}>
        {gettext(
          "Stride's working copy of what was fetched from Jira has been deleted. This list was kept, but the people who matched no Stride user are no longer listed, and files that failed can no longer be tried again."
        )}
      </p>
      <p :if={!@report.counted?} id="import-report-purged" style={@note_style}>
        {gettext(
          "The fetched issues are no longer kept, so they and their files are not counted one by one. The boards and the work left in Jira are still listed."
        )}
      </p>
      <p
        :if={!@report.counted? and @report.restricted?}
        id="import-report-restricted-purged"
        style={@note_style}
      >
        {gettext(
          "Restricted issues that were kept from the agent, if there were any, are no longer listed. They stay in Jira."
        )}
      </p>

      <ul
        :if={@shown_counts != []}
        id="import-report-counts"
        aria-label={gettext("Issues by outcome")}
        style={@list_style}
      >
        <li
          :for={outcome <- @shown_counts}
          :key={outcome}
          id={"import-report-count-#{outcome}"}
          data-count={@report.counts[outcome]}
          style={@row_style}
        >
          <span style="color: var(--ink);">{outcome_label(outcome)}</span>
          <span style="margin-left: auto; font-weight: 600; color: var(--ink); font-variant-numeric: tabular-nums;">
            {@report.counts[outcome]}
          </span>
        </li>
      </ul>

      <div :if={@report.boards != []} id="import-report-boards">
        <h3 style={@h3_style}>{gettext("Boards")}</h3>
        <ul style={@list_style}>
          <li
            :for={board <- @report.boards}
            :key={board.key}
            id={"import-report-board-#{Paths.dom_id(board.key)}"}
            data-status={board.status}
            style={@row_style}
          >
            <span style="font-weight: 600; color: var(--ink); overflow-wrap: anywhere;">
              {board.key}
            </span>
            <span style="color: var(--ink-2);">{RunProgress.board_status_label(board.status)}</span>
            <.link
              :if={board.status == :written and is_integer(board.board_id)}
              navigate={~p"/boards/#{board.board_id}"}
              id={"import-report-open-board-#{board.board_id}"}
              style="margin-left: auto; color: var(--color-primary); overflow-wrap: anywhere;"
            >
              {board.board_name || gettext("Open board")}
            </.link>
          </li>
        </ul>
      </div>

      <div
        :if={@report.left_in_jira != [] or @report.restricted_not_sent != []}
        id="import-report-left"
      >
        <h3 style={@h3_style}>{gettext("Left in Jira")}</h3>
        <p :if={@report.left_in_jira != []} style={@note_style}>
          {gettext("Nothing was written for these issues. They stay in Jira.")}
        </p>
        <ul :if={@report.left_in_jira != []} style={@list_style}>
          <li
            :for={left <- @report.left_in_jira}
            :key={left.group_key}
            id={"import-report-left-#{Paths.dom_id(left.group_key)}"}
            style={@row_style}
          >
            <span style="font-weight: 600; color: var(--ink); overflow-wrap: anywhere;">
              {RewriteList.rewrite_name(left)}
            </span>
            <span
              class="left-reason"
              style="flex-basis: 100%; color: var(--ink); overflow-wrap: anywhere;"
            >
              {gettext("Reason: %{reason}", reason: left.reason || "")}
            </span>
            <span class="left-by" style="color: var(--ink-2);">
              {if left.by_name,
                do: gettext("Left by %{name}", name: left.by_name),
                else: gettext("Left by someone no longer in Stride")}
            </span>
            <span :if={left.at} class="left-at" style="color: var(--ink-2);">
              <.local_time value={left.at} />
            </span>
            <.keys :if={left.keys != []} keys={left.keys} label={gettext("Issues left in Jira")} />
          </li>
        </ul>
        <div :if={@report.restricted_not_sent != []} id="import-report-restricted-not-sent">
          <h4 style={@h3_style}>{outcome_label(:restricted_not_sent)}</h4>
          <p style={@note_style}>
            {gettext(
              "These issues are restricted in Jira and had not started. Nothing was written for them. They stay in Jira."
            )}
          </p>
          <.keys
            keys={@report.restricted_not_sent}
            label={gettext("Restricted issues not sent")}
          />
        </div>
      </div>

      <div :if={@report.held_out != []} id="import-report-held-out">
        <h3 style={@h3_style}>{gettext("Held out of a rewrite")}</h3>
        <p style={@note_style}>
          {gettext(
            "These issues hold text that looks like a credential, so the agent never saw them. Each must be dropped with a reason before its epic is signed off."
          )}
        </p>
        <.keys keys={Enum.map(@report.held_out, & &1.key)} label={gettext("Issues held out")} />
      </div>

      <div :if={@report.dropped != []} id="import-report-dropped">
        <h3 style={@h3_style}>{gettext("Dropped with a reason")}</h3>
        <ul style={@list_style}>
          <li
            :for={drop <- @report.dropped}
            :key={drop.key}
            id={"import-report-dropped-#{Paths.dom_id(drop.key)}"}
            style={@row_style}
          >
            <span style="font-weight: 600; color: var(--ink);">{drop.key}</span>
            <span style="color: var(--ink-2);">{dropped_by(drop.by)}</span>
            <span style="flex-basis: 100%; color: var(--ink); overflow-wrap: anywhere;">
              {drop.reason}
            </span>
          </li>
        </ul>
      </div>

      <div :if={@report.failures != []} id="import-report-failures">
        <h3 style={@h3_style}>{gettext("Boards that failed")}</h3>
        <ul style={@list_style}>
          <li
            :for={failure <- @report.failures}
            :key={failure.board}
            id={"import-report-failure-#{Paths.dom_id(failure.board)}"}
            style={@row_style}
          >
            <span style="font-weight: 600; color: var(--ink); overflow-wrap: anywhere;">
              {failure.board}
            </span>
            <span style="flex-basis: 100%; color: var(--ink);">
              {RunProgress.board_error_message(failure.error)}
            </span>
            <.keys
              :if={failure.keys != []}
              keys={failure.keys}
              label={gettext("Issues on this board")}
            />
          </li>
        </ul>
      </div>

      <div :if={@report.not_written != []} id="import-report-not-written">
        <h3 style={@h3_style}>{gettext("Not written")}</h3>
        <p style={@note_style}>
          {gettext("No task was written for these issues. They stay in Jira.")}
        </p>
        <.keys keys={@report.not_written} label={gettext("Issues not written")} />
      </div>

      <FilesSection.files
        :if={@report.files.total > 0}
        files={@report.files}
        retry?={@report.status in [:importing, :imported]}
      />

      <div id="import-report-restricted">
        <h3 style={@h3_style}>{gettext("Restricted issues")}</h3>
        <p style={@note_style}>
          {if @report.restricted?,
            do:
              gettext(
                "This import was set to include issues with a Jira security level. Restricted comments were skipped."
              ),
            else:
              gettext(
                "Issues with a Jira security level were not fetched. They stay in Jira and are not counted here."
              )}
        </p>
      </div>

      <div :if={@report.staged?} id="import-report-people">
        <h3 style={@h3_style}>{gettext("People not matched")}</h3>
        <p :if={@report.unmatched_people == []} id="import-report-people-none" style={@note_style}>
          {gettext("Everyone the issues name was matched to a Stride user.")}
        </p>
        <p :if={@report.unmatched_people != []} style={@note_style}>
          {gettext(
            "These people are named on the issues but matched no Stride user here when the boards were written. Issues assigned to them in Jira were imported unassigned."
          )}
        </p>
        <ul :if={@report.unmatched_people != []} id="import-report-people-list" style={@list_style}>
          <li :for={person <- @report.unmatched_people} style={@row_style}>
            <span style="color: var(--ink); overflow-wrap: anywhere;">
              {person.name || gettext("A Jira person with no name")}
            </span>
            <span style="margin-left: auto; color: var(--ink-2); font-variant-numeric: tabular-nums;">
              {ngettext("%{count} issue", "%{count} issues", person.issues)}
            </span>
          </li>
        </ul>
      </div>
    </section>
    """
  end

  attr :keys, :list, required: true
  attr :label, :string, required: true

  defp keys(assigns) do
    assigns = assign(assigns, :keys_style, @keys_style)

    ~H"""
    <ul aria-label={@label} style={@keys_style}>
      <li :for={key <- @keys} :key={key}>{key}</li>
    </ul>
    """
  end

  @doc "An outcome as the report names it."
  @spec outcome_label(atom()) :: String.t()
  def outcome_label(:imported), do: gettext("Imported")
  def outcome_label(:rewritten), do: gettext("Rewritten into tasks")
  def outcome_label(:awaiting_review), do: gettext("Waiting for a rewrite")
  def outcome_label(:held_out), do: gettext("Held out of a rewrite")
  def outcome_label(:dropped), do: gettext("Dropped with a reason")
  def outcome_label(:left_in_jira), do: gettext("Left in Jira")
  def outcome_label(:restricted_not_sent), do: gettext("Restricted, not sent to the agent")
  def outcome_label(:failed), do: gettext("On a board that failed")
  def outcome_label(:board_deleted), do: gettext("On a board deleted since")
  def outcome_label(:writing), do: gettext("Being written")
  def outcome_label(:not_written), do: gettext("Not written")

  @doc "Who dropped an issue."
  @spec dropped_by(atom()) :: String.t()
  def dropped_by(:agent), do: gettext("Dropped by the agent")
  def dropped_by(_person), do: gettext("Dropped by the person signing off")
end
